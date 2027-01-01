// Added by Neulinc
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/update/update_backend.dart';
import 'package:localsend_app/kutuma/update/update_controller.dart';
import 'package:localsend_app/kutuma/update/update_line.dart';

final _release = UpdateRelease(
  version: '0.1.1',
  url: Uri.parse('https://example.com'),
  size: 1,
  sha256: '',
  signatureUrl: Uri.parse('https://example.com'),
);

class _FakeBackend implements UpdateBackend {
  late Completer<UpdateRelease?> checking;
  late Completer<File> downloading;
  late void Function(double) progress;
  int installs = 0;

  @override
  Future<UpdateRelease?> check(String currentVersion) {
    checking = Completer();
    return checking.future;
  }

  @override
  Future<File> download(UpdateRelease release, void Function(double progress) onProgress) {
    progress = onProgress;
    downloading = Completer();
    return downloading.future;
  }

  @override
  Future<void> install(UpdateRelease release, File installer, {required bool Function() isBusy}) async => installs++;
}

void main() {
  late _FakeBackend backend;
  late bool transferRunning;

  Future<void> pump(WidgetTester tester, {bool busy = false}) async {
    backend = _FakeBackend();
    transferRunning = busy;
    final controller = UpdateController(backend, isBusy: () => transferRunning);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: UpdateLine(controller: controller, version: '0.1.0', busy: busy),
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pump();
  }

  testWidgets('goes from the check to the installation in the same line', (tester) async {
    await pump(tester);
    expect(find.text(' • v0.1.0'), findsOneWidget);

    await tap(tester, 'Check for updates');
    expect(find.text('Checking for updates…'), findsOneWidget);

    backend.checking.complete(_release);
    await tester.pump();
    await tap(tester, 'Update to v0.1.1');
    backend.progress(0.42);
    await tester.pump();
    expect(find.text('42%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    backend.downloading.complete(File('installer.exe'));
    await tester.pump();
    await tester.pump();
    await tap(tester, 'Install and restart');
    expect(backend.installs, 1);
  });

  Future<void> downloadUpdate(WidgetTester tester) async {
    await tap(tester, 'Check for updates');
    backend.checking.complete(_release);
    await tester.pump();
    await tap(tester, 'Update to v0.1.1');
    backend.downloading.complete(File('installer.exe'));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('installing is disabled while a transfer runs', (tester) async {
    await pump(tester, busy: true);
    await downloadUpdate(tester);

    expect(find.byTooltip('Available when the transfer is done'), findsOneWidget);
    await tester.tap(find.text('Install and restart'), warnIfMissed: false);
    expect(backend.installs, 0);
  });

  testWidgets('does not install if a transfer started since the line was drawn', (tester) async {
    await pump(tester);
    await downloadUpdate(tester);
    transferRunning = true;

    await tap(tester, 'Install and restart');
    expect(backend.installs, 0);
  });

  testWidgets('says "Up to date" and then returns to the normal line', (tester) async {
    await pump(tester);
    await tap(tester, 'Check for updates');
    backend.checking.complete(null);
    await tester.pump();
    expect(find.text('Up to date'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Check for updates'), findsOneWidget);
  });

  testWidgets('a failed check or download can be retried', (tester) async {
    await pump(tester);
    await tap(tester, 'Check for updates');
    backend.checking.completeError(const SocketException('offline'));
    await tester.pump();

    await tap(tester, 'Update check failed');
    backend.checking.complete(_release);
    await tester.pump();

    await tap(tester, 'Update to v0.1.1');
    backend.downloading.completeError(const SocketException('offline'));
    await tester.pump();

    await tap(tester, 'Download failed');
    expect(find.text('0%'), findsOneWidget);
  });
}
