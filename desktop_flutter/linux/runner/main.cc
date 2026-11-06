#include "my_application.h"

int main(int argc, char** argv) {
  // Run under XWayland: GNOME doesn't let native Wayland clients place their
  // own windows, and the panel must sit flush on the pointer's monitor
  // (spec §5.3).
  gdk_set_allowed_backends("x11");
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
