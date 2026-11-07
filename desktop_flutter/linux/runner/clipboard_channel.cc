#include "clipboard_channel.h"

#include <gtk/gtk.h>
#include <malloc.h>

#include <algorithm>
#include <cstring>

namespace {

constexpr int kThumbMax = 320;

FlMethodChannel* channel = nullptr;
// Owner object for everything Clippy writes: while the clipboard's owner is
// this object, the data is ours (Review Focus 1: never capture our own writes).
GObject* owner = nullptr;

GtkClipboard* clipboard() { return gtk_clipboard_get(GDK_SELECTION_CLIPBOARD); }

bool owned_by_us() { return gtk_clipboard_get_owner(clipboard()) == owner; }

void respond(FlMethodCall* call, FlValue* value) {
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond_success(call, value, &error)) {
    g_warning("clipboard channel: respond failed: %s", error->message);
  }
}

// ── Change events ──

void targets_for_change(GtkClipboard*, GdkAtom* atoms, gint n, gpointer data) {
  gboolean owned = GPOINTER_TO_INT(data);
  g_autoptr(FlValue) names = fl_value_new_list();
  for (gint i = 0; i < n; i++) {
    g_autofree gchar* name = gdk_atom_name(atoms[i]);
    fl_value_append_take(names, fl_value_new_string(name));
  }
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "targets", fl_value_ref(names));
  fl_value_set_string_take(args, "ownedByUs", fl_value_new_bool(owned));
  fl_method_channel_invoke_method(channel, "onChange", args, nullptr, nullptr, nullptr);
}

void owner_changed(GtkClipboard* cb, GdkEvent*, gpointer) {
  // Ownership is decided now; the target list arrives asynchronously.
  gtk_clipboard_request_targets(cb, targets_for_change, GINT_TO_POINTER(owned_by_us()));
}

// ── Reads ──

// Capture's reads ask for foreign data only (plan 8 Call 2): while Clippy owns
// the clipboard they answer nothing, checked when asked and again when the
// data arrives. The flag is the call's argument (a bool, or hasTarget's
// [target, foreign]); other readers leave it off and read Clippy's own writes.
bool foreign_read(FlMethodCall* call) {
  FlValue* args = fl_method_call_get_args(call);
  if (args == nullptr) return false;
  if (fl_value_get_type(args) == FL_VALUE_TYPE_BOOL) return fl_value_get_bool(args);
  if (fl_value_get_type(args) == FL_VALUE_TYPE_LIST && fl_value_get_length(args) > 1) {
    FlValue* f = fl_value_get_list_value(args, 1);
    return fl_value_get_type(f) == FL_VALUE_TYPE_BOOL && fl_value_get_bool(f);
  }
  return false;
}

bool refused(FlMethodCall* call) { return foreign_read(call) && owned_by_us(); }

void respond_null(FlMethodCall* call) {
  g_autoptr(FlValue) none = fl_value_new_null();
  respond(call, none);
}

// Runs once the read callback has returned, so GTK has already freed the
// pixbuf and the selection data, and our response map is gone: only then does
// malloc_trim have the freed pages to hand back (final review, Important 3).
gboolean trim_when_idle(gpointer) {
  malloc_trim(0);
  return G_SOURCE_REMOVE;
}

void text_received(GtkClipboard*, const gchar* text, gpointer data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  g_autoptr(FlValue) value = text && !refused(call) ? fl_value_new_string(text) : fl_value_new_null();
  respond(call, value);
}

FlValue* png_bytes(GdkPixbuf* pixbuf) {
  gchar* buffer = nullptr;
  gsize length = 0;
  if (!gdk_pixbuf_save_to_buffer(pixbuf, &buffer, &length, "png", nullptr, nullptr)) return nullptr;
  FlValue* value = fl_value_new_uint8_list(reinterpret_cast<const uint8_t*>(buffer), length);
  g_free(buffer);
  return value;
}

// An image read (plan 6 Call 9): the main thread only fetches the raw
// target (image/png when offered, else the first type gdk-pixbuf reads); a
// worker decodes it, re-encodes the PNG (v0.4.2's toPNG, for parity), cuts
// the thumbnail and hashes the PNG once. The reply goes out on the main
// thread, and the pages are trimmed after.
struct ImageJob {
  GBytes* raw = nullptr;
  GBytes* png = nullptr;
  GBytes* thumb = nullptr;
  gchar* sha256 = nullptr;
  int width = 0, height = 0;
};

void image_job_free(gpointer p) {
  auto* job = static_cast<ImageJob*>(p);
  if (job->raw) g_bytes_unref(job->raw);
  if (job->png) g_bytes_unref(job->png);
  if (job->thumb) g_bytes_unref(job->thumb);
  g_free(job->sha256);
  delete job;
}

GBytes* png_buffer(GdkPixbuf* pixbuf) {
  gchar* buffer = nullptr;
  gsize length = 0;
  if (!gdk_pixbuf_save_to_buffer(pixbuf, &buffer, &length, "png", nullptr, nullptr)) return nullptr;
  return g_bytes_new_take(buffer, length);
}

void decode_in_thread(GTask* task, gpointer, gpointer data, GCancellable*) {
  auto* job = static_cast<ImageJob*>(data);
  gsize n = 0;
  const guchar* bytes = static_cast<const guchar*>(g_bytes_get_data(job->raw, &n));
  {
    g_autoptr(GdkPixbufLoader) loader = gdk_pixbuf_loader_new();
    const gboolean ok = gdk_pixbuf_loader_write(loader, bytes, n, nullptr) && gdk_pixbuf_loader_close(loader, nullptr);
    GdkPixbuf* pixbuf = ok ? gdk_pixbuf_loader_get_pixbuf(loader) : nullptr;  // owned by the loader
    if (pixbuf != nullptr) {
      const int w = gdk_pixbuf_get_width(pixbuf), h = gdk_pixbuf_get_height(pixbuf);
      const double scale = std::min(1.0, static_cast<double>(kThumbMax) / std::max(w, h));
      g_autoptr(GdkPixbuf) thumb = gdk_pixbuf_scale_simple(
          pixbuf, std::max(1, static_cast<int>(w * scale + 0.5)), std::max(1, static_cast<int>(h * scale + 0.5)),
          GDK_INTERP_BILINEAR);
      job->png = png_buffer(pixbuf);
      job->thumb = thumb ? png_buffer(thumb) : nullptr;
      job->width = w;
      job->height = h;
      if (job->png != nullptr) {
        gsize len = 0;
        const guchar* png = static_cast<const guchar*>(g_bytes_get_data(job->png, &len));
        job->sha256 = g_compute_checksum_for_data(G_CHECKSUM_SHA256, png, len);  // lowercase hex, as Dart's
      }
    }
  }
  g_bytes_unref(job->raw);  // the raw target isn't needed any more
  job->raw = nullptr;
  g_task_return_boolean(task, job->png != nullptr && job->thumb != nullptr);
}

FlValue* bytes_value(GBytes* b) {
  gsize len = 0;
  const uint8_t* data = static_cast<const uint8_t*>(g_bytes_get_data(b, &len));
  return fl_value_new_uint8_list(data, len);
}

void image_decoded(GObject*, GAsyncResult* result, gpointer data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  GTask* task = G_TASK(result);
  auto* job = static_cast<ImageJob*>(g_task_get_task_data(task));
  if (!g_task_propagate_boolean(task, nullptr)) {
    g_autoptr(FlValue) none = fl_value_new_null();
    respond(call, none);
  } else {
    g_autoptr(FlValue) map = fl_value_new_map();
    fl_value_set_string_take(map, "png", bytes_value(job->png));
    fl_value_set_string_take(map, "thumb", bytes_value(job->thumb));
    fl_value_set_string_take(map, "width", fl_value_new_int(job->width));
    fl_value_set_string_take(map, "height", fl_value_new_int(job->height));
    fl_value_set_string_take(map, "sha256", fl_value_new_string(job->sha256));
    respond(call, map);
  }
  // Hand the decode's pages back once everything holding them is freed
  // (spec §5.5 rule 4): the task (and its job) goes when this returns.
  g_idle_add(trim_when_idle, nullptr);
}

void contents_received(GtkClipboard*, GtkSelectionData* selection, gpointer data) {
  const gint length = selection ? gtk_selection_data_get_length(selection) : -1;
  if (length <= 0 || refused(FL_METHOD_CALL(data))) {
    g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
    respond_null(call);
    return;
  }
  auto* job = new ImageJob();
  job->raw = g_bytes_new(gtk_selection_data_get_data(selection), length);
  GTask* task = g_task_new(nullptr, nullptr, image_decoded, data);  // `data` is the call's ref
  g_task_set_task_data(task, job, image_job_free);
  g_task_run_in_thread(task, decode_in_thread);
  g_object_unref(task);
}

bool pixbuf_reads(const gchar* mime) {
  static GHashTable* mimes = nullptr;
  if (mimes == nullptr) {
    mimes = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, nullptr);
    GSList* formats = gdk_pixbuf_get_formats();
    for (GSList* f = formats; f != nullptr; f = f->next) {
      gchar** types = gdk_pixbuf_format_get_mime_types(static_cast<GdkPixbufFormat*>(f->data));
      for (gchar** t = types; t && *t; t++) g_hash_table_add(mimes, g_strdup(*t));
      g_strfreev(types);
    }
    g_slist_free(formats);
  }
  return g_hash_table_contains(mimes, mime);
}

void image_targets(GtkClipboard* cb, GdkAtom* atoms, gint n, gpointer data) {
  if (refused(FL_METHOD_CALL(data))) {
    g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
    respond_null(call);
    return;
  }
  GdkAtom chosen = GDK_NONE;
  for (gint i = 0; i < n; i++) {
    g_autofree gchar* name = gdk_atom_name(atoms[i]);
    if (g_strcmp0(name, "image/png") == 0) {
      chosen = atoms[i];
      break;
    }
    if (chosen == GDK_NONE && pixbuf_reads(name)) chosen = atoms[i];
  }
  if (chosen == GDK_NONE) {
    g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
    respond_null(call);
    return;
  }
  // Asked from an idle callback, never from inside this one: once GTK has the
  // owner's targets cached it calls back synchronously, and a contents request
  // made then fails at once (length -1), so the second image from the same
  // owner was never read (tool/it/dbus.sh, ClipboardChanged; M6 final checks).
  struct Deferred {
    GtkClipboard* cb;
    GdkAtom target;
    gpointer call;
  };
  g_idle_add(
      [](gpointer p) -> gboolean {
        auto* d = static_cast<Deferred*>(p);
        gtk_clipboard_request_contents(d->cb, d->target, contents_received, d->call);
        delete d;
        return G_SOURCE_REMOVE;
      },
      new Deferred{cb, chosen, data});
}

void targets_for_has(GtkClipboard*, GdkAtom* atoms, gint n, gpointer data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  FlValue* args = fl_method_call_get_args(call);
  if (fl_value_get_type(args) == FL_VALUE_TYPE_LIST) args = fl_value_get_list_value(args, 0);
  const gchar* wanted = fl_value_get_type(args) == FL_VALUE_TYPE_STRING ? fl_value_get_string(args) : "";
  gboolean found = FALSE;
  if (refused(call)) n = 0;
  for (gint i = 0; i < n && !found; i++) {
    g_autofree gchar* name = gdk_atom_name(atoms[i]);
    found = g_strcmp0(name, wanted) == 0;
  }
  g_autoptr(FlValue) value = fl_value_new_bool(found);
  respond(call, value);
}

// ── Writes (owned by `owner`) ──

void text_get(GtkClipboard*, GtkSelectionData* selection, guint, gpointer data) {
  gtk_selection_data_set_text(selection, static_cast<const gchar*>(data), -1);
}

void png_get(GtkClipboard*, GtkSelectionData* selection, guint, gpointer data) {
  GBytes* bytes = static_cast<GBytes*>(data);
  gsize length = 0;
  const guchar* raw = static_cast<const guchar*>(g_bytes_get_data(bytes, &length));
  gtk_selection_data_set(selection, gdk_atom_intern_static_string("image/png"), 8, raw, length);
}

// gtk_clipboard_set_with_owner passes the owner as user data, so the payload
// rides on the owner object instead.
void owned_get(GtkClipboard* cb, GtkSelectionData* selection, guint info, gpointer) {
  gpointer payload = g_object_get_data(owner, "clippy-payload");
  if (payload == nullptr) return;
  if (info == 1) png_get(cb, selection, info, payload); else text_get(cb, selection, info, payload);
}

void owned_clear(GtkClipboard*, gpointer) {
  // Drops the payload (its destroy notify frees it).
  g_object_set_data(owner, "clippy-payload", nullptr);
}

// A thumbnail cut from PNG bytes: the upgrade backfill for Electron's
// full-size "thumbnails". Decoded and scaled here, freed, then trimmed.
FlMethodResponse* thumbnail(FlValue* args) {
  if (fl_value_get_type(args) != FL_VALUE_TYPE_UINT8_LIST) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new("bad-args", "expected PNG bytes", nullptr));
  }
  FlValue* small = nullptr;
  {
    g_autoptr(GdkPixbufLoader) loader = gdk_pixbuf_loader_new();
    const gboolean ok = gdk_pixbuf_loader_write(loader, fl_value_get_uint8_list(args), fl_value_get_length(args), nullptr) &&
                        gdk_pixbuf_loader_close(loader, nullptr);
    GdkPixbuf* full = ok ? gdk_pixbuf_loader_get_pixbuf(loader) : nullptr;  // owned by the loader
    if (full != nullptr) {
      const int w = gdk_pixbuf_get_width(full), h = gdk_pixbuf_get_height(full);
      const double scale = std::min(1.0, static_cast<double>(kThumbMax) / std::max(w, h));
      g_autoptr(GdkPixbuf) thumb = gdk_pixbuf_scale_simple(
          full, std::max(1, static_cast<int>(w * scale + 0.5)), std::max(1, static_cast<int>(h * scale + 0.5)),
          GDK_INTERP_BILINEAR);
      if (thumb) small = png_bytes(thumb);
    }
  }
  g_idle_add(trim_when_idle, nullptr);
  g_autoptr(FlValue) result = small ? small : fl_value_new_null();
  return FL_METHOD_RESPONSE(fl_method_success_response_new(result));
}

FlMethodResponse* write_text(FlValue* args) {
  if (fl_value_get_type(args) != FL_VALUE_TYPE_STRING) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new("bad-args", "expected a string", nullptr));
  }
  GtkTargetList* list = gtk_target_list_new(nullptr, 0);
  gtk_target_list_add_text_targets(list, 0);
  gint n = 0;
  GtkTargetEntry* table = gtk_target_table_new_from_list(list, &n);
  // Ownership first, then the payload. Re-owning with the same owner object
  // doesn't run the clear callback (GTK3 keeps its user data), so the new
  // payload simply replaces the old one, whose destroy notify frees it.
  const gboolean ok = gtk_clipboard_set_with_owner(clipboard(), table, n, owned_get, owned_clear, owner);
  if (ok) g_object_set_data_full(owner, "clippy-payload", g_strdup(fl_value_get_string(args)), g_free);
  gtk_target_table_free(table, n);
  gtk_target_list_unref(list);
  g_autoptr(FlValue) result = fl_value_new_bool(ok);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(result));
}

FlMethodResponse* write_image(FlValue* args) {
  if (fl_value_get_type(args) != FL_VALUE_TYPE_UINT8_LIST) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new("bad-args", "expected PNG bytes", nullptr));
  }
  // Encoded PNG bytes go straight to the clipboard; nothing is decoded.
  GtkTargetEntry target = {const_cast<gchar*>("image/png"), 0, 1};
  const gboolean ok = gtk_clipboard_set_with_owner(clipboard(), &target, 1, owned_get, owned_clear, owner);
  if (ok) {
    g_object_set_data_full(owner, "clippy-payload",
                           g_bytes_new(fl_value_get_uint8_list(args), fl_value_get_length(args)),
                           reinterpret_cast<GDestroyNotify>(g_bytes_unref));
  }
  g_autoptr(FlValue) result = fl_value_new_bool(ok);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(result));
}

void method_call_cb(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  const bool read = strcmp(method, "readText") == 0 || strcmp(method, "readImage") == 0;
  if (read && refused(call)) {
    respond_null(call);
    return;
  }
  if (strcmp(method, "readText") == 0) {
    gtk_clipboard_request_text(clipboard(), text_received, g_object_ref(call));
    return;
  }
  if (strcmp(method, "readImage") == 0) {
    gtk_clipboard_request_targets(clipboard(), image_targets, g_object_ref(call));
    return;
  }
  if (strcmp(method, "hasTarget") == 0) {
    if (refused(call)) {
      g_autoptr(FlValue) no = fl_value_new_bool(FALSE);
      respond(call, no);
      return;
    }
    gtk_clipboard_request_targets(clipboard(), targets_for_has, g_object_ref(call));
    return;
  }
  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "isOwnedByUs") == 0) {
    g_autoptr(FlValue) value = fl_value_new_bool(owned_by_us());
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  } else if (strcmp(method, "writeText") == 0) {
    response = write_text(args);
  } else if (strcmp(method, "writeImage") == 0) {
    response = write_image(args);
  } else if (strcmp(method, "thumbnail") == 0) {
    response = thumbnail(args);
  } else if (strcmp(method, "trim") == 0) {
    malloc_trim(0);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(call, response, &error)) {
    g_warning("clipboard channel: respond failed: %s", error->message);
  }
}

}  // namespace

void clipboard_channel_register(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel = fl_method_channel_new(messenger, "clippy/clipboard", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, nullptr, nullptr);
  owner = G_OBJECT(g_object_new(G_TYPE_OBJECT, nullptr));
  g_signal_connect(clipboard(), "owner-change", G_CALLBACK(owner_changed), nullptr);
}
