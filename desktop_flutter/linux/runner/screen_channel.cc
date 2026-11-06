#include "screen_channel.h"

#include <gtk/gtk.h>

#include <cstring>

namespace {

FlMethodChannel* channel = nullptr;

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

void method_call_cb(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* method = fl_method_call_get_name(call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "monitors") == 0) {
    g_autoptr(FlValue) value = monitors();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  } else if (strcmp(method, "cursor") == 0) {
    g_autoptr(FlValue) value = cursor();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(call, response, &error)) g_warning("screen channel: %s", error->message);
}

}  // namespace

void screen_channel_register(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel = fl_method_channel_new(messenger, "clippy/screen", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, nullptr, nullptr);
}
