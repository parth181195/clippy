#ifndef RUNNER_SCREEN_CHANNEL_H_
#define RUNNER_SCREEN_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>

// Registers the "clippy/screen" method channel: the monitors (full bounds and
// which is primary) and the pointer position, in XWayland's global
// coordinates, so the panel can open on the pointer's monitor (spec §5.3).
void screen_channel_register(FlBinaryMessenger* messenger);

#endif  // RUNNER_SCREEN_CHANNEL_H_
