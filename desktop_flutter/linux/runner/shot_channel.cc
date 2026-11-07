#include "shot_channel.h"

#include <cairo.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <malloc.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

namespace {

constexpr int kThumbMax = 320;
constexpr int kMaxSide = 32767;           // cairo's limit
constexpr double kMaxPixels = 100e6;      // 100 MP
constexpr double kHighlighterAlpha = 0.38;  // highlighterAlpha in lib/shot/stroke.dart

FlMethodChannel* channel = nullptr;

gboolean trim_when_idle(gpointer) {
  malloc_trim(0);
  return G_SOURCE_REMOVE;
}

// The PNG's size from its IHDR, without decoding.
bool png_size(const guint8* b, gsize n, int* w, int* h) {
  static const guint8 sig[8] = {0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a};
  if (n < 24 || memcmp(b, sig, 8) != 0 || memcmp(b + 12, "IHDR", 4) != 0) return false;
  // Unsigned: a width of 2^31 or more must not come out negative (M6 review).
  const guint32 uw = (guint32{b[16]} << 24) | (guint32{b[17]} << 16) | (guint32{b[18]} << 8) | b[19];
  const guint32 uh = (guint32{b[20]} << 24) | (guint32{b[21]} << 16) | (guint32{b[22]} << 8) | b[23];
  if (uw == 0 || uh == 0 || uw > G_MAXINT || uh > G_MAXINT) return false;
  *w = static_cast<int>(uw);
  *h = static_cast<int>(uh);
  return true;
}

bool too_large(int w, int h) { return w > kMaxSide || h > kMaxSide || static_cast<double>(w) * h > kMaxPixels; }

struct Stroke {
  int tool = 0;  // 0 pen, 1 highlighter
  guint32 argb = 0;
  double width = 1;
  std::vector<float> points;
};

struct Job {
  bool render = false;
  GBytes* png = nullptr;
  int max_w = 0, max_h = 0;
  std::vector<Stroke> strokes;
  // Out.
  const gchar* error = nullptr;
  GBytes* out = nullptr;
  GBytes* thumb = nullptr;
  gchar* sha256 = nullptr;
  int width = 0, height = 0;
};

void job_free(gpointer p) {
  auto* j = static_cast<Job*>(p);
  if (j->png) g_bytes_unref(j->png);
  if (j->out) g_bytes_unref(j->out);
  if (j->thumb) g_bytes_unref(j->thumb);
  g_free(j->sha256);
  delete j;
}

struct Reader {
  const guint8* data;
  gsize length, at;
};

cairo_status_t read_png(void* closure, unsigned char* data, unsigned int length) {
  auto* r = static_cast<Reader*>(closure);
  if (r->at + length > r->length) return CAIRO_STATUS_READ_ERROR;
  memcpy(data, r->data + r->at, length);
  r->at += length;
  return CAIRO_STATUS_SUCCESS;
}

cairo_status_t write_png(void* closure, const unsigned char* data, unsigned int length) {
  g_byte_array_append(static_cast<GByteArray*>(closure), data, length);
  return CAIRO_STATUS_SUCCESS;
}

GBytes* surface_png(cairo_surface_t* s) {
  GByteArray* a = g_byte_array_new();
  if (cairo_surface_write_to_png_stream(s, write_png, a) != CAIRO_STATUS_SUCCESS) {
    g_byte_array_unref(a);
    return nullptr;
  }
  return g_byte_array_free_to_bytes(a);
}

// A copy of [src] scaled by [scale] (never up), as PNG.
GBytes* scaled_png(cairo_surface_t* src, int w, int h, double scale) {
  const int tw = std::max(1, static_cast<int>(w * scale + 0.5)), th = std::max(1, static_cast<int>(h * scale + 0.5));
  cairo_surface_t* small = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, tw, th);
  cairo_t* cr = cairo_create(small);
  cairo_scale(cr, static_cast<double>(tw) / w, static_cast<double>(th) / h);
  cairo_set_source_surface(cr, src, 0, 0);
  cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
  cairo_paint(cr);
  cairo_destroy(cr);
  GBytes* out = surface_png(small);
  cairo_surface_destroy(small);
  return out;
}

void draw(cairo_t* cr, const Stroke& s) {
  const size_t n = s.points.size() / 2;
  if (n == 0) return;
  const double a = s.tool == 1 ? kHighlighterAlpha : 1.0;
  cairo_set_source_rgba(cr, ((s.argb >> 16) & 0xff) / 255.0, ((s.argb >> 8) & 0xff) / 255.0, (s.argb & 0xff) / 255.0, a);
  cairo_set_line_width(cr, s.width);
  // The pen: round caps and joins. The highlighter: square caps, round
  // joins. One path per stroke, so a stroke crossing itself doesn't darken.
  cairo_set_line_cap(cr, s.tool == 1 ? CAIRO_LINE_CAP_SQUARE : CAIRO_LINE_CAP_ROUND);
  cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
  cairo_new_path(cr);
  cairo_move_to(cr, s.points[0], s.points[1]);
  if (n == 1) {
    cairo_line_to(cr, s.points[0], s.points[1]);  // one point: a dot (the cap)
  } else {
    for (size_t i = 1; i < n; i++) cairo_line_to(cr, s.points[2 * i], s.points[2 * i + 1]);
  }
  cairo_stroke(cr);
}

void work(GTask* task, gpointer, gpointer data, GCancellable*) {
  auto* j = static_cast<Job*>(data);
  gsize n = 0;
  const guint8* bytes = static_cast<const guint8*>(g_bytes_get_data(j->png, &n));
  int w = 0, h = 0;
  if (!png_size(bytes, n, &w, &h)) {
    j->error = "unreadable";
  } else if (too_large(w, h)) {
    j->error = "too-large";
  } else if (!j->render) {
    // The preview: decoded here, scaled to fit (never up), PNG at compression 1.
    g_autoptr(GdkPixbufLoader) loader = gdk_pixbuf_loader_new();
    const gboolean ok = gdk_pixbuf_loader_write(loader, bytes, n, nullptr) && gdk_pixbuf_loader_close(loader, nullptr);
    GdkPixbuf* full = ok ? gdk_pixbuf_loader_get_pixbuf(loader) : nullptr;
    if (full == nullptr) {
      j->error = "unreadable";
    } else {
      const double scale = std::min({1.0, static_cast<double>(j->max_w) / w, static_cast<double>(j->max_h) / h});
      const int pw = std::max(1, static_cast<int>(std::floor(w * scale))), ph = std::max(1, static_cast<int>(std::floor(h * scale)));
      g_autoptr(GdkPixbuf) small = scale >= 1.0 ? GDK_PIXBUF(g_object_ref(full)) : gdk_pixbuf_scale_simple(full, pw, ph, GDK_INTERP_BILINEAR);
      gchar* buffer = nullptr;
      gsize length = 0;
      // And the 320 px thumbnail, from the same decode: keeping the plain
      // shot as a clip then needs no second decode (M6 review m4).
      const double ts = std::min(1.0, static_cast<double>(kThumbMax) / std::max(w, h));
      g_autoptr(GdkPixbuf) tiny = gdk_pixbuf_scale_simple(full, std::max(1, static_cast<int>(w * ts + 0.5)),
                                                          std::max(1, static_cast<int>(h * ts + 0.5)), GDK_INTERP_BILINEAR);
      gchar* tbuf = nullptr;
      gsize tlen = 0;
      if (small && tiny && gdk_pixbuf_save_to_buffer(small, &buffer, &length, "png", nullptr, "compression", "1", nullptr) &&
          gdk_pixbuf_save_to_buffer(tiny, &tbuf, &tlen, "png", nullptr, nullptr)) {
        j->out = g_bytes_new_take(buffer, length);
        j->thumb = g_bytes_new_take(tbuf, tlen);
        j->width = w;
        j->height = h;
      } else {
        g_free(buffer);
        j->error = "unreadable";
      }
    }
  } else {
    // The render: the strokes on the full-size shot, in image pixels.
    Reader r{bytes, n, 0};
    cairo_surface_t* surface = cairo_image_surface_create_from_png_stream(read_png, &r);
    if (cairo_surface_status(surface) != CAIRO_STATUS_SUCCESS) {
      j->error = "unreadable";
    } else {
      cairo_t* cr = cairo_create(surface);
      for (const auto& s : j->strokes) draw(cr, s);
      cairo_destroy(cr);
      cairo_surface_flush(surface);
      j->out = surface_png(surface);
      j->thumb = scaled_png(surface, w, h, std::min(1.0, static_cast<double>(kThumbMax) / std::max(w, h)));
      j->width = w;
      j->height = h;
      if (j->out) {
        gsize len = 0;
        const guint8* png = static_cast<const guint8*>(g_bytes_get_data(j->out, &len));
        j->sha256 = g_compute_checksum_for_data(G_CHECKSUM_SHA256, png, len);
      }
      if (!j->out || !j->thumb) j->error = "unreadable";
    }
    cairo_surface_destroy(surface);
  }
  g_bytes_unref(j->png);  // the input goes as soon as it's used
  j->png = nullptr;
  g_task_return_boolean(task, TRUE);
}

FlValue* bytes_value(GBytes* b) {
  gsize len = 0;
  const uint8_t* d = static_cast<const uint8_t*>(g_bytes_get_data(b, &len));
  return fl_value_new_uint8_list(d, len);
}

void done(GObject*, GAsyncResult* result, gpointer data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
  auto* j = static_cast<Job*>(g_task_get_task_data(G_TASK(result)));
  g_autoptr(GError) error = nullptr;
  if (j->error != nullptr) {
    fl_method_call_respond_error(call, j->error, nullptr, nullptr, &error);
  } else {
    g_autoptr(FlValue) map = fl_value_new_map();
    fl_value_set_string_take(map, "png", bytes_value(j->out));
    if (j->thumb) fl_value_set_string_take(map, "thumb", bytes_value(j->thumb));
    if (j->sha256) fl_value_set_string_take(map, "sha256", fl_value_new_string(j->sha256));
    fl_value_set_string_take(map, "width", fl_value_new_int(j->width));
    fl_value_set_string_take(map, "height", fl_value_new_int(j->height));
    fl_method_call_respond_success(call, map, &error);
  }
  // Freed with the task when this returns; the pages go back after
  // (spec §5.5 rule 4).
  g_idle_add(trim_when_idle, nullptr);
}

void run(FlMethodCall* call, Job* job) {
  GTask* task = g_task_new(nullptr, nullptr, done, g_object_ref(call));
  g_task_set_task_data(task, job, job_free);
  g_task_run_in_thread(task, work);
  g_object_unref(task);
}

FlValue* field(FlValue* map, const char* key) {
  return fl_value_get_type(map) == FL_VALUE_TYPE_MAP ? fl_value_lookup_string(map, key) : nullptr;
}

void method_call_cb(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  FlValue* png = field(args, "png");
  const bool preview = strcmp(method, "preview") == 0, render = strcmp(method, "render") == 0;
  if (!preview && !render) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  if (png == nullptr || fl_value_get_type(png) != FL_VALUE_TYPE_UINT8_LIST) {
    fl_method_call_respond_error(call, "bad-args", "expected png bytes", nullptr, nullptr);
    return;
  }
  auto* job = new Job();
  job->png = g_bytes_new(fl_value_get_uint8_list(png), fl_value_get_length(png));
  job->render = render;
  if (preview) {
    FlValue* mw = field(args, "maxWidth");
    FlValue* mh = field(args, "maxHeight");
    job->max_w = mw ? static_cast<int>(fl_value_get_int(mw)) : 1;
    job->max_h = mh ? static_cast<int>(fl_value_get_int(mh)) : 1;
  } else if (FlValue* list = field(args, "strokes"); list && fl_value_get_type(list) == FL_VALUE_TYPE_LIST) {
    for (size_t i = 0; i < fl_value_get_length(list); i++) {
      FlValue* m = fl_value_get_list_value(list, i);
      FlValue* pts = field(m, "points");
      if (pts == nullptr || fl_value_get_type(pts) != FL_VALUE_TYPE_FLOAT32_LIST) continue;
      Stroke s;
      if (FlValue* t = field(m, "tool")) s.tool = static_cast<int>(fl_value_get_int(t));
      if (FlValue* c = field(m, "argb")) s.argb = static_cast<guint32>(fl_value_get_int(c));
      if (FlValue* wv = field(m, "width")) s.width = fl_value_get_float(wv);
      const float* p = fl_value_get_float32_list(pts);
      s.points.assign(p, p + fl_value_get_length(pts));
      job->strokes.push_back(std::move(s));
    }
  }
  run(call, job);
}

}  // namespace

void shot_channel_register(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel = fl_method_channel_new(messenger, "clippy/shot", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, nullptr, nullptr);
}
