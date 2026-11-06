/* clip_offer <seconds> <text> [extra-target...]: own CLIPBOARD, offering <text> as
   UTF8_STRING and text/plain;charset=utf-8, plus each extra target (value "1"). */
#include <gtk/gtk.h>
static gchar *text;
static void get(GtkClipboard *cb, GtkSelectionData *sel, guint info, gpointer d) {
  const gchar *v = info < 2 ? text : "1";
  gtk_selection_data_set(sel, gtk_selection_data_get_target(sel), 8, (const guchar *)v, strlen(v));
}
static void clear(GtkClipboard *cb, gpointer d) {}
static gboolean quit(gpointer d) { gtk_main_quit(); return G_SOURCE_REMOVE; }
int main(int argc, char **argv) {
  gtk_init(&argc, &argv);
  text = argv[2];
  int n = 2 + (argc - 3);
  GtkTargetEntry *t = g_new0(GtkTargetEntry, n);
  t[0].target = "UTF8_STRING"; t[0].info = 0;
  t[1].target = "text/plain;charset=utf-8"; t[1].info = 1;
  for (int i = 3; i < argc; i++) { t[i - 1].target = argv[i]; t[i - 1].info = 2; }
  gtk_clipboard_set_with_data(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD), t, n, get, clear, NULL);
  g_timeout_add_seconds(atoi(argv[1]), quit, NULL);
  gtk_main();
  return 0;
}
