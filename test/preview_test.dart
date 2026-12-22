import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hostel_finalized/preview.dart' as preview;
void main() {
  testWidgets('offline meal simulation can verify and reset', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    preview.main();
    await tester.pump();
    await tester.pump();
    await tester.ensureVisible(find.text('Generate QR'));
    await tester.tap(find.text('Generate QR'));
    await tester.pump();
    expect(find.byKey(const ValueKey('live-qr')), findsOneWidget);
    await tester.tap(find.text('Simulate scan'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Already Verified'), findsOneWidget);
    await tester.tap(find.text('Reset demo'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Generate QR'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
