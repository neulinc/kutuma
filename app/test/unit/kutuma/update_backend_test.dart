// Added by Neulinc
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/kutuma/update/update_backend.dart';
import 'package:localsend_app/kutuma/update/update_transport.dart';

const _name = 'Kutuma-0.1.1-windows-x86-64-setup.exe';

/// Stands in for Ed25519, which is part of the native library (tested in packages/core).
List<int> _sign(String message) => [...sha256.convert(utf8.encode(message)).bytes, ...sha256.convert(utf8.encode(message)).bytes];

Future<void> _verifySignature(List<int> publicKey, String message, List<int> signature) async {
  if (signature.join(',') != _sign(message).join(',')) {
    throw StateError('bad signature');
  }
}

class _DartTransport implements UpdateTransport {
  @override
  Future<(int, List<int>)> fetch(Uri url, {String? accept, required int maxBytes}) async {
    final response = await (await HttpClient().getUrl(url)).close();
    final body = await response.expand((chunk) => chunk).toList();
    if (body.length > maxBytes) {
      throw const HttpException('too large');
    }
    return (response.statusCode, body);
  }

  @override
  Stream<int> download(Uri url, String path, {required int maxBytes}) async* {
    final (_, body) = await fetch(url, maxBytes: maxBytes);
    await File(path).writeAsBytes(body);
    yield body.length;
  }
}

void main() {
  late HttpServer server;
  late String base;
  late List<int> served;
  late Map<String, dynamic> release;
  late List<int>? signature;
  int status = HttpStatus.ok;

  GitHubUpdateBackend backend() => GitHubUpdateBackend(
    latestReleaseUrl: Uri.parse('$base/latest'),
    downloadPrefix: '$base/download/',
    publicKey: const [],
    verifySignature: _verifySignature,
    transport: _DartTransport(),
  );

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
        <String, dynamic>{'name': '$_name.sig', 'browser_download_url': '$base/download/$_name.sig'},
      ],
    };
    signature = _sign('kutuma-update-v1\n$_name\n${served.length}\n${sha256.convert(served)}\n');
    server.listen((request) async {
      if (request.uri.path == '/latest') {
        request.response.statusCode = status;
        request.response.write(jsonEncode(release));
      } else if (request.uri.path.endsWith('.sig')) {
        if (signature == null) {
          request.response.statusCode = HttpStatus.notFound;
        } else {
          request.response.add(signature!);
        }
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
    final asset = (release['assets'] as List).first as Map<String, dynamic>;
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

  test('refuses a newer release without a signature file', () async {
    (release['assets'] as List).removeLast();
    await expectLater(backend().check('0.1.0'), throwsFormatException);
  });

  test('refuses a download whose signature is missing or wrong', () async {
    final found = (await backend().check('0.1.0'))!;
    for (final bad in [null, <int>[], List.filled(64, 0), List.filled(65, 0)]) {
      signature = bad;
      await expectLater(backend().download(found, (_) {}), throwsException, reason: '$bad');
    }
  });

  test('refuses an installer that was signed as another version', () async {
    signature = _sign('kutuma-update-v1\nKutuma-0.1.0-windows-x86-64-setup.exe\n${served.length}\n${sha256.convert(served)}\n');
    final found = (await backend().check('0.1.0'))!;
    await expectLater(backend().download(found, (_) {}), throwsA(isA<UpdateVerificationException>()));
  });

  test('does not install when a transfer has started meanwhile', () async {
    final found = (await backend().check('0.1.0'))!;
    final file = await backend().download(found, (_) {});
    await expectLater(backend().install(found, file, isBusy: () => true), throwsA(isA<UpdateBusyException>()));
    await file.parent.delete(recursive: true);
  });

  test('refuses to run an installer that changed after the download', () async {
    final found = (await backend().check('0.1.0'))!;
    final file = await backend().download(found, (_) {});
    await file.writeAsString('something bad');
    await expectLater(backend().install(found, file, isBusy: () => false), throwsA(isA<UpdateVerificationException>()));
    await file.parent.delete(recursive: true);
  });
}
