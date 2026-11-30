// Puts the Windows media engine (media_engine.h) on the channel
// `uwmedia/media_engine`, the one the phones' and the Mac's engines answer
// on (lib/engine/mobile_engine.dart).
#ifndef RUNNER_MEDIA_ENGINE_CHANNEL_H_
#define RUNNER_MEDIA_ENGINE_CHANNEL_H_

#include <flutter/binary_messenger.h>

void RegisterMediaEngineChannel(flutter::BinaryMessenger* messenger);

#endif  // RUNNER_MEDIA_ENGINE_CHANNEL_H_
