// Added by Neulinc
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/flow/flow_tracker.dart';
import 'package:localsend_app/kutuma/flow/session_flow.dart';
import 'package:localsend_app/kutuma/flow/transfer_flow.dart';
import 'package:localsend_isolates/model/file_status.dart';
import 'package:localsend_isolates/model/session_status.dart';

void main() {
  final start = DateTime.utc(2027);
  DateTime at(int millis) => start.add(Duration(milliseconds: millis));

  group('the phase', () {
    FlowPhase phase(FlowTracker tracker, int millis, {SessionStatus status = SessionStatus.sending, bool checking = false}) =>
        tracker.phase(status: status, checking: checking, now: at(millis));

    test('moves only while bytes do', () {
      final tracker = FlowTracker()..update(0, at(0));
      expect(phase(tracker, 0), FlowPhase.idle);
      tracker.update(1000, at(500));
      expect(phase(tracker, 600), FlowPhase.moving);
      tracker.update(1000, at(2600));
      expect(phase(tracker, 2600), FlowPhase.stalled);
      tracker.update(2000, at(5000));
      expect(phase(tracker, 5000), FlowPhase.moving);
    });

    test('stalls when nothing ever arrives', () {
      final tracker = FlowTracker()..update(0, at(0));
      expect(phase(tracker, 1900), FlowPhase.idle);
      expect(phase(tracker, 2000), FlowPhase.stalled);
    });

    test('does not count what an earlier attempt sent as movement', () {
      final tracker = FlowTracker()..update(5000, at(0));
      expect(phase(tracker, 100), FlowPhase.idle);
      expect(tracker.speed(at(100)), null);
    });

    test('verifies once the bytes have stopped, not between files', () {
      final tracker = FlowTracker()
        ..update(0, at(0))
        ..update(1000, at(100));
      expect(phase(tracker, 200, checking: true), FlowPhase.moving);
      expect(phase(tracker, 500, checking: true), FlowPhase.verifying);
      // A long check is not a stall.
      expect(phase(tracker, 60000, checking: true), FlowPhase.verifying);
    });

    test('ends done or broken', () {
      final tracker = FlowTracker()..update(0, at(0));
      expect(phase(tracker, 0, status: SessionStatus.finished), FlowPhase.done);
      for (final status in [SessionStatus.finishedWithErrors, SessionStatus.canceledBySender, SessionStatus.canceledByReceiver]) {
        expect(phase(tracker, 0, status: status), FlowPhase.broken);
      }
    });

    test('gives the speed of the last seconds', () {
      final tracker = FlowTracker()..update(0, at(0));
      // Slow at first, then 1000 bytes every 100 ms.
      tracker.update(10, at(1000));
      var bytes = 10;
      for (var millis = 1100; millis <= 8000; millis += 100) {
        tracker.update(bytes += 1000, at(millis));
      }
      expect(tracker.speed(at(8000)), 10000);
      expect(tracker.speed(at(10100)), null);
    });
  });

  test('checking means no file is moving', () {
    ({FileStatus status, double progress, bool resumed}) file(double progress, {FileStatus status = FileStatus.sending, bool resumed = false}) =>
        (status: status, progress: progress, resumed: resumed);
    expect(isChecking([file(1), file(0, status: FileStatus.queue)]), true);
    expect(isChecking([file(1), file(0.5)]), false);
    expect(isChecking([file(0)]), false);
    expect(isChecking([file(0, resumed: true)]), true);
    expect(isChecking([file(1, status: FileStatus.finished)]), false);
  });

  group('the animation', () {
    var now = start;

    Widget app({
      SessionStatus status = SessionStatus.sending,
      int bytes = 0,
      bool checking = false,
      bool animate = true,
      bool disableAnimations = false,
      Brightness brightness = Brightness.light,
    }) => TranslationProvider(
      child: MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: disableAnimations),
          child: Scaffold(
            body: TransferFlow(
              sender: const FlowDevice(name: 'Office PC', icon: Icons.computer, thisPc: true),
              receiver: const FlowDevice(name: 'Laptop', icon: Icons.computer),
              status: status,
              bytes: bytes,
              checking: checking,
              animate: animate,
              now: () => now,
            ),
          ),
        ),
      ),
    );

    TransferFlowState state(WidgetTester tester) => tester.state(find.byType(TransferFlow));

    /// Fake time for the timers and for the widget's clock alike.
    Future<void> wait(WidgetTester tester, int millis) async {
      for (var passed = 0; passed < millis; passed += 100) {
        now = now.add(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> move(WidgetTester tester, {bool animate = true, bool disableAnimations = false}) async {
      for (var i = 0; i <= 10; i++) {
        await tester.pumpWidget(app(bytes: i * 100000, animate: animate, disableAnimations: disableAnimations));
        await wait(tester, 100);
      }
    }

    testWidgets('names both PCs, flows while bytes move and stops when they stall', (tester) async {
      now = start;
      await tester.pumpWidget(app());
      expect(find.text('Office PC'), findsOneWidget);
      expect(find.text('Laptop'), findsOneWidget);
      expect(find.text('This PC'), findsOneWidget);

      await move(tester);
      expect(state(tester).phase, FlowPhase.moving);
      expect(find.textContaining('/s'), findsOneWidget);
      final moved = state(tester).motion.value;
      expect(moved, greaterThan(0));

      await wait(tester, 2500);
      expect(state(tester).phase, FlowPhase.stalled);
      expect(find.text('Stalled'), findsOneWidget);
      final stopped = state(tester).motion.value;
      await wait(tester, 1000);
      expect(state(tester).motion.value, stopped);
    });

    testWidgets('verifies with a pulsing shield, then shows the end', (tester) async {
      now = start;
      await tester.pumpWidget(app(bytes: 100, checking: true));
      await wait(tester, 500);
      expect(find.text('Verifying file…'), findsOneWidget);
      expect(find.byIcon(Icons.shield_outlined), findsOneWidget);
      expect(find.byType(Opacity), findsWidgets);

      await tester.pumpWidget(app(bytes: 100, status: SessionStatus.finished, brightness: Brightness.dark));
      await tester.pump();
      expect(state(tester).phase, FlowPhase.done);
      expect(find.byType(CustomPaint), findsWidgets);

      await tester.pumpWidget(app(bytes: 100, status: SessionStatus.canceledByReceiver));
      expect(state(tester).phase, FlowPhase.broken);
      expect(find.text('Not completed'), findsOneWidget);
    });

    for (final (name, animate, disableAnimations, windowsOff) in [
      ('the app setting', false, false, false),
      ('reduced motion', true, true, false),
      ('Windows animation effects', true, false, true),
    ]) {
      testWidgets('holds still with $name off', (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('com.neulinc.kutuma/titlebar'),
          (call) async => call.method == 'animationsEnabled' ? !windowsOff : null,
        );
        now = start;
        await move(tester, animate: animate, disableAnimations: disableAnimations);
        // The phase and the speed are still told.
        expect(state(tester).phase, FlowPhase.moving);
        expect(state(tester).motion.value, 0);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });

  testWidgets('is left out when the window is too short or the list too long', (tester) async {
    Future<void> pump(double window, double list) async {
      tester.view.physicalSize = Size(800, window);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          home: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: list)),
              const SliverFreeSpace(height: transferFlowHeight, reserved: 150, child: Text('flow')),
              const SliverToBoxAdapter(child: SizedBox(height: 150)),
            ],
          ),
        ),
      );
    }

    addTearDown(tester.view.reset);
    await pump(600, 200);
    expect(find.text('flow'), findsOneWidget);
    // Fills the gap and no more: nothing to scroll.
    expect(tester.state<ScrollableState>(find.byType(Scrollable)).position.maxScrollExtent, 0);
    await pump(400, 200);
    expect(find.text('flow'), findsNothing);
    await pump(600, 500);
    expect(find.text('flow'), findsNothing);
  });
}
