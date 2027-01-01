// Added by Neulinc
import 'dart:io';

import 'package:localsend_app/kutuma/update/update_config.dart';
import 'package:localsend_app/kutuma/update/update_proxy.dart';

/// A small file with what the update check did, to find out why it fails on a PC.
const _maxLength = 64 * 1024;

/// `%APPDATA%\Kutuma\update.log`
File? updateLogFile() {
  final appData = Platform.environment['APPDATA'];
  return appData == null ? null : File('$appData\\Kutuma\\update.log');
}

/// Appends a line, and starts over when the file has grown large. Never throws.
void writeUpdateLog(File file, String message) {
  try {
    file.parent.createSync(recursive: true);
    final startOver = file.existsSync() && file.lengthSync() > _maxLength;
    file.writeAsStringSync('${DateTime.now().toIso8601String()} $message\n', mode: startOver ? FileMode.write : FileMode.append, flush: true);
  } catch (_) {
    // The log must not get in the way of the update.
  }
}

/// How the update server is reached, without a password a proxy address may hold.
String describeConnection() {
  try {
    final proxy = findUpdateProxy(updateFeedUrl)?.replaceFirst(RegExp(r'//[^/@]*@'), '//');
    final script = readWindowsProxySettings().setupScript;
    return 'proxy: ${proxy ?? 'none'}${script == null ? '' : ', a proxy setup script is set but not used'}';
  } catch (e) {
    return 'proxy: unknown ($e)';
  }
}
