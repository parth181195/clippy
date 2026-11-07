#ifndef RUNNER_SHOT_CHANNEL_H_
#define RUNNER_SHOT_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>

// `clippy/shot`: the screenshot editor's native preview and final render
// (plan 6 Call 4, spec §5.5 rules 1 and 4). Dart only ever holds PNG bytes.
void shot_channel_register(FlBinaryMessenger* messenger);

#endif  // RUNNER_SHOT_CHANNEL_H_
