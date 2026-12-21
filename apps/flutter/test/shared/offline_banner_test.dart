import 'package:alshaeri_mobile/shared/offline_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows offline label and calls retry when tapped', (tester) async {
    var retried = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OfflineBanner(onRetry: () => retried = true),
        ),
      ),
    );

    expect(find.text('غير متصل'), findsOneWidget);
    await tester.tap(find.text('إعادة المحاولة'));
    expect(retried, isTrue);
  });
}
