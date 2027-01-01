// Added by Neulinc
import 'package:flutter/services.dart';
import 'package:localsend_app/util/native/platform_check.dart';

const _channel = MethodChannel('com.neulinc.kutuma/titlebar');

/// Whether Windows "Animation effects" (Accessibility, Visual effects) is turned off. Flutter does not report it there.
/// `false` elsewhere, where Flutter's own flag is enough, and if Windows cannot be asked.
Future<bool> windowsAnimationsOff() async {
  if (!checkPlatform(const [TargetPlatform.windows])) {
    return false;
  }
  try {
    return await _channel.invokeMethod<bool>('animationsEnabled') == false;
  } catch (_) {
    return false;
  }
}
