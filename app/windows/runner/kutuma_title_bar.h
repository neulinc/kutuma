#ifndef RUNNER_KUTUMA_TITLE_BAR_H_
#define RUNNER_KUTUMA_TITLE_BAR_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Lets the app color the title bar of |window| through a method channel.
void RegisterTitleBarChannel(flutter::BinaryMessenger* messenger, HWND window);

#endif  // RUNNER_KUTUMA_TITLE_BAR_H_
