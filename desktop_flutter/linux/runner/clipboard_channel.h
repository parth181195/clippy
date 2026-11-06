#ifndef RUNNER_CLIPBOARD_CHANNEL_H_
#define RUNNER_CLIPBOARD_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>

// Registers the "clippy/clipboard" method channel: change events, text and
// image reads (images decoded and thumbnailed here, so Dart never holds
// full-size pixels; spec §5.5), and writes that Clippy owns.
void clipboard_channel_register(FlBinaryMessenger* messenger);

#endif  // RUNNER_CLIPBOARD_CHANNEL_H_
