#include "screen_channel.h"

#include <gdk/gdkx.h>
#include <gtk/gtk.h>

#include <cstring>

namespace {

FlMethodChannel* channel = nullptr;
GtkWindow* panel = nullptr;

FlValue* monitors() {
  GdkDisplay* display = gdk_display_get_default();
  FlValue* list = fl_value_new_list();
  const int n = gdk_display_get_n_monitors(display);
  for (int i = 0; i < n; i++) {
    GdkMonitor* monitor = gdk_display_get_monitor(display, i);
    GdkRectangle r;
    gdk_monitor_get_geometry(monitor, &r);
    FlValue* m = fl_value_new_map();
    g_autofree gchar* id = g_strdup_printf("%d", i);
    fl_value_set_string_take(m, "id", fl_value_new_string(id));
    fl_value_set_string_take(m, "x", fl_value_new_int(r.x));
    fl_value_set_string_take(m, "y", fl_value_new_int(r.y));
    fl_value_set_string_take(m, "width", fl_value_new_int(r.width));
    fl_value_set_string_take(m, "height", fl_value_new_int(r.height));
    fl_value_set_string_take(m, "primary", fl_value_new_bool(gdk_monitor_is_primary(monitor)));
    fl_value_append_take(list, m);
  }
  return list;
}

FlValue* cursor() {
  GdkSeat* seat = gdk_display_get_default_seat(gdk_display_get_default());
  GdkDevice* pointer = seat ? gdk_seat_get_pointer(seat) : nullptr;
  if (pointer == nullptr) return fl_value_new_null();
  gint x = 0, y = 0;
  gdk_device_get_position(pointer, nullptr, &x, &y);
  FlValue* p = fl_value_new_map();
  fl_value_set_string_take(p, "x", fl_value_new_int(x));
  fl_value_set_string_take(p, "y", fl_value_new_int(y));
  return p;
}

// Shows the window in front, with focus. GTK stamps a window with the time of
// the last key it got, and asks with that time (or none). Once the panel has
// had a key and the person has typed in another X11 app since, the stamp is
// older than that app's, so mutter's focus-stealing prevention maps the panel
// behind it, unfocused (the owner, 2026-11-12; tool/it/focus.sh). The X
// server's time now is newer than any input so far, as Electron's was.
void activate() {
  GtkWidget* w = GTK_WIDGET(panel);
  gtk_widget_realize(w);
  GdkWindow* gw = gtk_widget_get_window(w);
  guint32 now = GDK_CURRENT_TIME;
  if (gw != nullptr && GDK_IS_X11_WINDOW(gw)) {
    now = gdk_x11_get_server_time(gw);
    gdk_x11_window_set_user_time(gw, now);  // read by mutter when the window maps
  }
  gtk_window_present_with_time(panel, now);  // maps it if hidden, raises, focuses
}

void method_call_cb(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* method = fl_method_call_get_name(call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "monitors") == 0) {
    g_autoptr(FlValue) value = monitors();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  } else if (strcmp(method, "cursor") == 0) {
    g_autoptr(FlValue) value = cursor();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  } else if (strcmp(method, "activate") == 0 && panel != nullptr) {
    activate();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(call, response, &error)) g_warning("screen channel: %s", error->message);
}

}  // namespace

void screen_channel_register(FlBinaryMessenger* messenger, GtkWindow* window) {
  panel = window;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel = fl_method_channel_new(messenger, "clippy/screen", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, nullptr, nullptr);
}
