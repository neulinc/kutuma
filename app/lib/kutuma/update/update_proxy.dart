// Added by Neulinc
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:win32_registry/win32_registry.dart';

final _logger = Logger('Update');

/// The proxy setting of the signed-in user, as a browser reads it. Setup scripts (PAC) are not supported.
typedef WindowsProxySettings = ({bool enabled, String? server, String? setupScript});

/// The proxy to reach [url] through, or `null` for a direct connection. The environment variables
/// HTTPS_PROXY, HTTP_PROXY and NO_PROXY come first, then the Windows setting.
String? findUpdateProxy(Uri url, {Map<String, String>? environment, WindowsProxySettings Function() windowsSettings = readWindowsProxySettings}) {
  final variables = environment ?? Platform.environment;
  final fromVariables = HttpClient.findProxyFromEnvironment(url, environment: variables);
  if (fromVariables.startsWith('PROXY ')) {
    return 'http://${fromVariables.substring('PROXY '.length)}';
  }
  // Loopback is never sent through a proxy.
  if (url.host == '127.0.0.1' || url.host == 'localhost') {
    return null;
  }

  final settings = windowsSettings();
  var server = settings.server?.trim() ?? '';
  if (!settings.enabled || server.isEmpty) {
    return null;
  }
  // Either one proxy for everything, or "http=host:port;https=host:port".
  if (server.contains('=')) {
    final entry = server.split(';').map((e) => e.trim()).where((e) => e.startsWith('${url.scheme}='));
    if (entry.isEmpty) {
      return null;
    }
    server = entry.first.substring(url.scheme.length + 1);
  }
  return server.contains('://') ? server : 'http://$server';
}

WindowsProxySettings readWindowsProxySettings() {
  if (!Platform.isWindows) {
    return (enabled: false, server: null, setupScript: null);
  }
  try {
    final key = Registry.openPath(RegistryHive.currentUser, path: r'Software\Microsoft\Windows\CurrentVersion\Internet Settings');
    try {
      return (
        enabled: key.getIntValue('ProxyEnable') == 1,
        server: key.getStringValue('ProxyServer'),
        setupScript: key.getStringValue('AutoConfigURL'),
      );
    } finally {
      key.close();
    }
  } catch (e) {
    _logger.warning('Could not read the proxy setting', e);
    return (enabled: false, server: null, setupScript: null);
  }
}
