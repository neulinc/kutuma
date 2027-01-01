// Added by Neulinc
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/widgets/kutuma_sidebar.dart';
import 'package:localsend_app/pages/home_page.dart';
import 'package:localsend_app/provider/tv_provider.dart';
import 'package:refena_flutter/refena_flutter.dart';

void main() {
  Future<void> pump(WidgetTester tester, {required bool compact, double textScale = 1}) async {
    await tester.pumpWidget(
      RefenaScope(
        overrides: [tvProvider.overrideWithValue(false)],
        child: TranslationProvider(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: Scaffold(
              body: Row(
                children: [
                  KutumaSidebar(
                    tabs: HomeTab.visible,
                    selected: HomeTab.receive,
                    onSelected: (_) {},
                    compact: compact,
                    autofocusTab: HomeTab.receive,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // The test font is much wider than Segoe UI, so the text is scaled down to stand for labels that fit.
  testWidgets('is 164 wide and has no tooltips when the labels fit', (tester) async {
    await pump(tester, compact: false, textScale: 0.7);

    expect(tester.getSize(find.byType(KutumaSidebar)).width, 164);
    expect(find.byType(Tooltip), findsNothing);
  });

  testWidgets('a label that does not fit is cut off and has a tooltip', (tester) async {
    await pump(tester, compact: false, textScale: 2);

    expect(tester.getSize(find.byType(KutumaSidebar)).width, 164);
    expect(find.byTooltip('Settings'), findsOneWidget);
    expect(tester.takeException(), null);
  });

  testWidgets('the compact sidebar keeps its width and tooltips', (tester) async {
    await pump(tester, compact: true);

    expect(tester.getSize(find.byType(KutumaSidebar)).width, 72);
    expect(find.byType(Tooltip), findsNWidgets(HomeTab.visible.length));
  });
}
