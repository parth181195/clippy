#include <malloc.h>

#include "my_application.h"

int main(int argc, char** argv) {
  // Two malloc arenas, set before any thread starts. With glibc's default
  // (8 per core), memory freed on the raster, IO, llvmpipe and worker threads
  // stays mapped in their own arenas, and malloc_trim can't hand fragmented
  // pages back: 16 screenshot editor sessions held ~90 MB there on Mesa
  // (plan 6 Task 9; tool/mem/run.sh --shots, CLIPPY_MEM_SHOTS_MODE=enter).
  mallopt(M_ARENA_MAX, 2);
  // And a fixed mmap threshold: glibc otherwise raises it to the size of each
  // large block freed, so texture-sized blocks (a 1176x661 preview is 3 MB)
  // move into the heap and fragment it instead of being unmapped on free.
  mallopt(M_MMAP_THRESHOLD, 128 * 1024);
  // Run under XWayland: GNOME doesn't let native Wayland clients place their
  // own windows, and the panel must sit flush on the pointer's monitor
  // (spec §5.3).
  gdk_set_allowed_backends("x11");
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
