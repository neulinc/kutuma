// Added by Neulinc
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/resume/changed_dialog.dart';
import 'package:routerino/routerino.dart';

void main() {
  late ChangedFilesQuestion question;

  Future<void> pump(WidgetTester tester) async {
    question = ChangedFilesQuestion();
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(navigatorKey: Routerino.navigatorKey, home: const Scaffold()),
      ),
    );
  }

  Future<Set<String>?> ask(List<ChangedFile> files) => question.ask(sessionId: 's', sender: 'Office PC', files: files);

  const report = ChangedFile(id: '1', name: 'report.pdf', oldSize: 2048, size: 4096);
  const notes = ChangedFile(id: '2', name: 'notes.txt', oldSize: 10, size: 10);

  testWidgets('shows the name and both sizes, and takes the answer', (tester) async {
    await pump(tester);
    final answer = ask([report]);
    await tester.pumpAndSettle();

    expect(find.text('report.pdf'), findsOneWidget);
    expect(find.text(changedSizeText(2048, 4096)), findsOneWidget);
    expect(changedSizeText(2048, 4096), allOf(contains('Changed'), contains('2.0 KB'), contains('4.1 KB')));

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(await answer, {'1'});
  });

  testWidgets('declines', (tester) async {
    await pump(tester);
    final answer = ask([report]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Decline'));
    await tester.pumpAndSettle();
    expect(await answer, isEmpty);
  });

  testWidgets('accepts only the ticked files, and stays open otherwise', (tester) async {
    await pump(tester);
    final answer = ask([report, notes]);
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(5, 5));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ChangedFilesDialog), findsOneWidget);

    await tester.tap(find.text('notes.txt'));
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(await answer, {'1'});
  });

  testWidgets('is withdrawn when the sender gives up', (tester) async {
    await pump(tester);
    final answer = ask([report]);
    await tester.pumpAndSettle();

    expect(question.abort('another'), false);
    expect(question.abort('s'), true);
    await tester.pumpAndSettle();
    expect(find.byType(ChangedFilesDialog), findsNothing);
    expect(await answer, null);
  });

  test('tells a small change apart', () {
    expect(changedSizeText(10, 10), contains('different content'));
    expect(changedSizeText(2000000, 2000001), allOf(contains('2000000 B'), contains('2000001 B')));
  });
}
