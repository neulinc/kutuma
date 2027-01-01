// Added by Neulinc
// Another app opens Kutuma with `kutuma.exe "<full path>"`.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/provider/app_arguments_provider.dart';
import 'package:localsend_app/provider/network/send_provider.dart';
import 'package:localsend_app/provider/selection/selected_sending_files_provider.dart';
import 'package:localsend_isolates/model/session_status.dart';
import 'package:localsend_isolates/model/stored_security_context.dart';
import 'package:localsend_isolates/rust/api/model.dart';
import 'package:localsend_isolates/rust/frb_generated.dart';
import 'package:localsend_isolates/util/show_instance.dart';
import 'package:refena_flutter/refena_flutter.dart';

/// The selection reads file times through Rust, which is not loaded in unit tests.
class _RustLibApi extends Fake implements RustLibApi {
  @override
  Future<FileMetadata?> crateApiMetadataReadFileMetadata({required String path}) async => null;
}

void main() {
  late Directory temp;

  setUpAll(() => RustLib.initMock(api: _RustLibApi()));

  setUp(() async => temp = await Directory.systemTemp.createTemp('kutuma open'));
  tearDown(() async => temp.delete(recursive: true));

  File create(String name, [String content = 'abc']) => File('${temp.path}${Platform.pathSeparator}$name')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  const names = ['my report.pdf', 'Übersicht für Kunden.txt', 'отчёт 2027.txt', '見積書 (最終版).txt', 'a & b 100% [1] 😀.txt'];

  test('selects a file whose path has spaces and non-English characters, and sends nothing', () async {
    final container = RefenaContainer();
    for (final name in names) {
      final file = create(name);
      expect(isExistingPath(file.path), true, reason: name);
      expect(await container.redux(selectedSendingFilesProvider).dispatchAsyncTakeResult(LoadSelectionFromArgsAction([file.path])), true);
    }

    final selected = container.read(selectedSendingFilesProvider);
    expect(selected.map((f) => f.name), names);
    expect(selected.every((f) => File(f.path!).existsSync()), true);
    expect(container.read(sendProvider), isEmpty);
  });

  test('replaces the entry of a file that is handed over again', () async {
    final container = RefenaContainer();
    Future<void> open(String path) => container.redux(selectedSendingFilesProvider).dispatchAsyncTakeResult(LoadSelectionFromArgsAction([path]));

    final file = create('export.csv');
    await open(create('other.txt').path);
    await open(file.path);
    file.writeAsStringSync('now longer');
    await open(file.path);

    final selected = container.read(selectedSendingFilesProvider);
    expect(selected.map((f) => (f.name, f.size)), [('other.txt', 3), ('export.csv', 10)]);
  });

  test('ignores flags and what does not exist', () {
    expect(isExistingPath('--hidden'), false);
    expect(isExistingPath('${temp.path}${Platform.pathSeparator}gone.txt'), false);
    expect(isExistingPath(temp.path), true);
  });

  test('leaves a transfer that is running or asking on the screen', () {
    expect(isTransferOnScreen(null, const []), false);
    expect(isTransferOnScreen(SessionStatus.finished, const []), false);
    expect(isTransferOnScreen(SessionStatus.waiting, const []), true);
    expect(isTransferOnScreen(SessionStatus.sending, const []), true);
    expect(isTransferOnScreen(null, [(status: SessionStatus.sending, background: false)]), true);
    // In the background there is no page to keep.
    expect(isTransferOnScreen(null, [(status: SessionStatus.sending, background: true)]), false);
    expect(isTransferOnScreen(null, [(status: SessionStatus.declined, background: false)]), false);
  });

  test('hands the paths to the running instance unchanged', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final received = server.first.then((request) async {
      final body = jsonDecode(await utf8.decodeStream(request)) as Map<String, dynamic>;
      await request.response.close();
      return (body['args'] as List).cast<String>();
    });

    final args = [for (final name in names) 'C:\\Users\\Jürgen Smith\\$name'];
    final handedOver = await notifyRunningInstance(
      securityContext: const StoredSecurityContext(privateKey: '', publicKey: '', certificate: '', certificateHash: ''),
      port: server.port,
      https: false,
      showToken: 'token',
      args: args,
      responseTimeout: const Duration(seconds: 5),
    );

    expect(handedOver, true);
    expect(await received, args);
  });
}
