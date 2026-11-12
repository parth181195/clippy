#include "my_application.h"

#include "clipboard_channel.h"
#include "shot_channel.h"
#include "screen_channel.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Translucency (plan 2b Call 10) is chosen before the window exists: Dart
// keeps a marker beside the database when it's on, and the window asks for an
// RGBA visual only then. A change applies at the next start, as in v0.4.2.
static gboolean wants_translucency() {
  const gchar* xdg = g_getenv("XDG_CONFIG_HOME");
  g_autofree gchar* base =
      xdg != nullptr && *xdg != '\0' ? g_strdup(xdg) : g_build_filename(g_get_home_dir(), ".config", nullptr);
  g_autofree gchar* marker = g_build_filename(base, "clippy", "clippy", "translucent", nullptr);
  return g_file_test(marker, G_FILE_TEST_EXISTS);
}

// Gives the window an RGBA visual when the screen is composited.
static gboolean use_rgba_visual(GtkWindow* window) {
  GdkScreen* screen = gtk_window_get_screen(window);
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (visual == nullptr || !gdk_screen_is_composited(screen)) return FALSE;
  gtk_widget_set_visual(GTK_WIDGET(window), visual);
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
  return TRUE;
}

// argv plus one more argument.
static char** append_arg(char** argv, const char* arg) {
  const guint n = argv == nullptr ? 0 : g_strv_length(argv);
  char** out = g_new0(char*, n + 2);
  for (guint i = 0; i < n; i++) out[i] = g_strdup(argv[i]);
  out[n] = g_strdup(arg);
  return out;
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // The panel: a frameless strip or column, titled like Electron's ("Clippy").
  // Dart places and shows it (spec §5.3); it never shows itself, so a hidden
  // start (autostart) never flashes.
  gtk_window_set_title(window, "Clippy");
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_resizable(window, FALSE);
  // Dart sizes the window before every show. A non-resizable GTK window keeps
  // its default size as a minimum, so the default is the smallest there is:
  // at 1280 the 420-wide column stayed 1280 wide, and the hidden window never
  // shrank below 1280 × 380 (plan 2b final checks).
  gtk_window_set_default_size(window, 1, 1);

  const gboolean rgba = wants_translucency() && use_rgba_visual(window);
  if (rgba) {
    char** args = append_arg(self->dart_entrypoint_arguments, "--rgba");
    g_strfreev(self->dart_entrypoint_arguments);
    self->dart_entrypoint_arguments = args;
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Black, or clear when the window is translucent: Dart draws the panel's
  // background itself, at 92% then.
  gdk_rgba_parse(&background_color, rgba ? "#00000000" : "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Realized so Flutter can render while hidden.
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(fl_view_get_engine(view));
  clipboard_channel_register(messenger);
  shot_channel_register(messenger);
  screen_channel_register(messenger, window);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
