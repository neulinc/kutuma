// Added by Neulinc
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/kutuma/update/update_backend.dart';

const _name = 'Kutuma-0.1.1-windows-x86-64-setup.exe';

void main() {
  late HttpServer server;
  late String base;
  late List<int> served;
  late Map<String, dynamic> release;
  int status = HttpStatus.ok;

  GitHubUpdateBackend backend() => GitHubUpdateBackend(latestReleaseUrl: Uri.parse('$base/latest'), downloadPrefix: '$base/download/');

  setUp(() async {
    status = HttpStatus.ok;
    served = utf8.encode('the installer');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    release = <String, dynamic>{
      'tag_name': 'v0.1.1',
      'assets': [
        <String, dynamic>{
          'name': _name,
          'browser_download_url': '$base/download/$_name',
          'size': served.length,
          'digest': 'sha256:${sha256.convert(served)}',
        },
      ],
    };
    server.listen((request) async {
      if (request.uri.path == '/latest') {
        request.response.statusCode = status;
        request.response.write(jsonEncode(release));
      } else {
        request.response.add(served);
      }
      await request.response.close();
    });
  });

  tearDown(() => server.close(force: true));

  test('compares versions by number', () {
    expect(isNewerVersion('0.1.1', '0.1.0'), true);
    expect(isNewerVersion('0.10.0', '0.9.9'), true);
    expect(isNewerVersion('0.1.0', '0.1.0'), false);
    expect(isNewerVersion('0.1.0', '0.2.0'), false);
    expect(() => isNewerVersion('../0.1.0', '0.1.0'), throwsFormatException);
  });

  test('finds a newer release, downloads and verifies it', () async {
    final found = (await backend().check('0.1.0'))!;
    expect(found.version, '0.1.1');

    final progress = <double>[];
    final file = await backend().download(found, progress.add);
    expect(await file.readAsBytes(), served);
    expect(progress.last, 1);
    await file.parent.delete(recursive: true);
  });

  test('reports no update for the same version, and when nothing is published', () async {
    expect(await backend().check('0.1.1'), null);
    status = HttpStatus.notFound;
    expect(await backend().check('0.1.0'), null);
  });

  test('fails the check on a server error', () async {
    status = HttpStatus.forbidden;
    await expectLater(backend().check('0.1.0'), throwsA(isA<HttpException>()));
  });

  test('refuses a release without a checksum or with a download from elsewhere', () async {
    final asset = (release['assets'] as List).single as Map<String, dynamic>;
    asset['digest'] = null;
    await expectLater(backend().check('0.1.0'), throwsFormatException);
    asset['digest'] = 'sha256:${sha256.convert(served)}';
    asset['browser_download_url'] = 'https://example.com/$_name';
    await expectLater(backend().check('0.1.0'), throwsFormatException);
  });

  test('refuses a file that differs from the release', () async {
    final found = (await backend().check('0.1.0'))!;
    served = utf8.encode('something bad');
    expect(served.length, found.size);
    await expectLater(backend().download(found, (_) {}), throwsA(isA<UpdateVerificationException>()));
  });

  test('refuses to run an installer that changed after the download', () async {
    final found = (await backend().check('0.1.0'))!;
    final file = await backend().download(found, (_) {});
    await file.writeAsString('something bad');
    await expectLater(backend().install(found, file), throwsA(isA<UpdateVerificationException>()));
    await file.parent.delete(recursive: true);
  });
}
