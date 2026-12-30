import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/neusend/widgets/neusend_device_row.dart';
import 'package:localsend_app/provider/tv_provider.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:refena_flutter/refena_flutter.dart';

void main() {
  const device = Device(
    signalingId: null,
    ip: '192.168.0.2',
    version: '2.2',
    port: 53317,
    https: true,
    fingerprint: 'fingerprint',
    alias: 'Office PC',
    deviceModel: 'Windows',
    deviceType: DeviceType.desktop,
    download: false,
    channels: [],
  );

  Future<void> pumpRows(WidgetTester tester, {required bool isFavorite, int count = 1}) async {
    await tester.pumpWidget(
      RefenaScope(
        overrides: [tvProvider.overrideWithValue(false)],
        child: TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  for (var i = 0; i < count; i++) NeuSendDeviceRow(device: device, isFavorite: isFavorite, onTap: () {}, onDetailsTap: () {}),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('every paired device has the primary Send button', (tester) async {
    await pumpRows(tester, isFavorite: true, count: 2);

    expect(find.widgetWithText(FilledButton, 'Send'), findsNWidgets(2));
    expect(find.text('Pair'), findsNothing);
  });

  testWidgets('a device that is not paired has a secondary Pair button', (tester) async {
    await pumpRows(tester, isFavorite: false);

    expect(find.widgetWithText(OutlinedButton, 'Pair'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });
}
