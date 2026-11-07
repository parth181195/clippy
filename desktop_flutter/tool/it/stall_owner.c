// A clipboard owner that never hands its data over, as a stuck INCR transfer
// does (plan 8, Task 2). It owns CLIPBOARD, answers TARGETS with UTF8_STRING,
// ignores every data request, and lets go after <seconds>.
//
//   stall_owner <seconds>
//
// Runs only inside tool/it/session.sh: CLIPPY_ISOLATED=1 and the session's
// own XDG_RUNTIME_DIR, so it can never take the owner's real clipboard.
#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <time.h>

static double now(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec + ts.tv_nsec / 1e9;
}

int main(int argc, char** argv) {
  const char* isolated = getenv("CLIPPY_ISOLATED");
  const char* runtime = getenv("XDG_RUNTIME_DIR");
  if (isolated == NULL || strcmp(isolated, "1") != 0 || runtime == NULL || strstr(runtime, "/clippy-it.") == NULL) {
    fprintf(stderr, "stall_owner: only inside tool/it/session.sh\n");
    return 2;
  }
  const double seconds = argc > 1 ? atof(argv[1]) : 10;
  Display* dpy = XOpenDisplay(NULL);
  if (dpy == NULL) {
    fprintf(stderr, "stall_owner: no display\n");
    return 2;
  }
  const Atom clipboard = XInternAtom(dpy, "CLIPBOARD", False);
  const Atom targets = XInternAtom(dpy, "TARGETS", False);
  const Atom utf8 = XInternAtom(dpy, "UTF8_STRING", False);
  const Window win = XCreateSimpleWindow(dpy, DefaultRootWindow(dpy), 0, 0, 1, 1, 0, 0, 0);
  XSetSelectionOwner(dpy, clipboard, win, CurrentTime);
  if (XGetSelectionOwner(dpy, clipboard) != win) {
    fprintf(stderr, "stall_owner: couldn't own the clipboard\n");
    return 1;
  }
  printf("stall_owner: owning the clipboard for %.0f s\n", seconds);
  fflush(stdout);
  const double end = now() + seconds;
  const int fd = ConnectionNumber(dpy);
  while (now() < end) {
    while (XPending(dpy) > 0) {
      XEvent e;
      XNextEvent(dpy, &e);
      if (e.type == SelectionClear) {
        printf("stall_owner: lost the clipboard\n");
        XCloseDisplay(dpy);
        return 0;
      }
      if (e.type != SelectionRequest) continue;
      XSelectionRequestEvent* r = &e.xselectionrequest;
      if (r->target != targets) {
        char* name = XGetAtomName(dpy, r->target);
        printf("stall_owner: never answering %s\n", name ? name : "?");
        fflush(stdout);
        XFree(name);
        continue;
      }
      const Atom offered[] = {targets, utf8};
      XChangeProperty(dpy, r->requestor, r->property, XA_ATOM, 32, PropModeReplace,
                      (const unsigned char*)offered, 2);
      XEvent reply = {0};
      reply.xselection.type = SelectionNotify;
      reply.xselection.requestor = r->requestor;
      reply.xselection.selection = r->selection;
      reply.xselection.target = r->target;
      reply.xselection.property = r->property;
      reply.xselection.time = r->time;
      XSendEvent(dpy, r->requestor, False, 0, &reply);
      XFlush(dpy);
    }
    fd_set fds;
    FD_ZERO(&fds);
    FD_SET(fd, &fds);
    struct timeval tv = {0, 100000};
    select(fd + 1, &fds, NULL, NULL, &tv);
  }
  printf("stall_owner: letting go\n");
  XCloseDisplay(dpy);
  return 0;
}
