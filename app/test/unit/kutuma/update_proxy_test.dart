// Added by Neulinc
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/kutuma/update/update_log.dart';
import 'package:localsend_app/kutuma/update/update_proxy.dart';

void main() {
  final url = Uri.parse('https://api.github.com/x');

  String? find({Map<String, String> environment = const {}, bool enabled = true, String? server}) => findUpdateProxy(
    url,
    environment: environment,
    windowsSettings: () => (enabled: enabled, server: server, setupScript: null),
  );

  test('uses the Windows proxy setting', () {
    expect(find(server: 'proxy:8080'), 'http://proxy:8080');
    expect(find(server: 'http=a:1;https=b:2'), 'http://b:2');
    expect(find(server: 'http=a:1'), null);
    expect(find(server: 'proxy:8080', enabled: false), null);
    expect(find(), null);
  });

  test('environment variables come first', () {
    expect(find(environment: {'https_proxy': 'env:3128'}, server: 'proxy:8080'), 'http://env:3128');
  });

  test('appends to the log and starts over when it has grown large', () {
    final directory = Directory.systemTemp.createTempSync('kutuma-log-test');
    final file = File('${directory.path}/Kutuma/update.log');
    writeUpdateLog(file, 'first');
    writeUpdateLog(file, 'second');
    expect(file.readAsLinesSync(), hasLength(2));

    file.writeAsStringSync('x' * 70000);
    writeUpdateLog(file, 'third');
    expect(file.readAsStringSync(), endsWith(' third\n'));
    expect(file.lengthSync(), lessThan(100));
    directory.deleteSync(recursive: true);
  });
}
