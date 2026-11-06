/* Test helper: own CLIPBOARD the way a GTK app does, then quit after <seconds>.
 *
 *   clip_offer <seconds> <text> [extra-target…]
 *       offers <text> as UTF8_STRING and text/plain;charset=utf-8, plus each
 *       extra target (value "1"), e.g. x-kde-passwordManagerHint;
 *   clip_offer <seconds> --file <mime> <path>
 *       offers <path>'s bytes under <mime> (e.g. a large image/png);
 *   clip_offer <seconds> --file-live <mime> <path>
 *       the same, but re-reads <path> on every request: replacing the file
 *       changes what's on the clipboard with no owner change, the event-less
 *       change only the extension's ClipboardChanged reports.
 *
 * xclip can't do either: it offers one target, and its large (INCR) transfers
 * fail when read right after it takes the clipboard, which real apps don't do.
 */
#include <gtk/gtk.h>
#include <string.h>

static const gchar *text;
static GBytes *file_bytes;
static const gchar *file_mime;
static const gchar *live_path;

static void get(GtkClipboard *cb, GtkSelectionData *sel, guint info, gpointer d) {
  if (live_path) {
    gchar *data;
    gsize n;
    if (g_file_get_contents(live_path, &data, &n, NULL)) {
      gtk_selection_data_set(sel, gdk_atom_intern(file_mime, FALSE), 8, (const guchar *)data, n);
      g_free(data);
    }
    return;
  }
  if (file_bytes) {
    gsize n;
    const guchar *p = g_bytes_get_data(file_bytes, &n);
    gtk_selection_data_set(sel, gdk_atom_intern(file_mime, FALSE), 8, p, n);
    return;
  }
  const gchar *v = info < 2 ? text : "1";
  gtk_selection_data_set(sel, gtk_selection_data_get_target(sel), 8, (const guchar *)v, strlen(v));
}
static void clear(GtkClipboard *cb, gpointer d) {}
static gboolean quit(gpointer d) { gtk_main_quit(); return G_SOURCE_REMOVE; }

int main(int argc, char **argv) {
  gtk_init(&argc, &argv);
  if (argc < 3) return 2;
  GtkClipboard *cb = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  if (strcmp(argv[2], "--file") == 0 || strcmp(argv[2], "--file-live") == 0) {
    if (argc != 5) return 2;
    file_mime = argv[3];
    if (argv[2][6] == '-') {
      live_path = argv[4];
    } else {
      gchar *data;
      gsize n;
      if (!g_file_get_contents(argv[4], &data, &n, NULL)) return 2;
      file_bytes = g_bytes_new_take(data, n);
    }
    GtkTargetEntry t = {(gchar *)file_mime, 0, 0};
    gtk_clipboard_set_with_data(cb, &t, 1, get, clear, NULL);
  } else {
    text = argv[2];
    int n = 2 + (argc - 3);
    GtkTargetEntry *t = g_new0(GtkTargetEntry, n);
    t[0].target = "UTF8_STRING"; t[0].info = 0;
    t[1].target = "text/plain;charset=utf-8"; t[1].info = 1;
    for (int i = 3; i < argc; i++) { t[i - 1].target = argv[i]; t[i - 1].info = 2; }
    gtk_clipboard_set_with_data(cb, t, n, get, clear, NULL);
  }
  g_timeout_add_seconds(atoi(argv[1]), quit, NULL);
  gtk_main();
  return 0;
}
