import 'package:alshaeri_mobile/features/tasks/task_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('مسح التوقيع يزيل المسارات من لوحة الرسم', (tester) async {
    var strokes = <String>[];
    late StateSetter updateParent;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            updateParent = setState;
            return Scaffold(
              body: Column(
                children: [
                  SizedBox(
                    width: 300,
                    height: 170,
                    child: SignatureCapture(
                      strokes: strokes,
                      enabled: true,
                      onChanged: (value) => updateParent(() => strokes = value),
                    ),
                  ),
                  TextButton(
                    onPressed: () => updateParent(() => strokes = []),
                    child: const Text('مسح التوقيع'),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );

    SignaturePainter currentPainter() => tester
        .widget<CustomPaint>(
          find.descendant(
            of: find.byType(SignatureCapture),
            matching: find.byType(CustomPaint),
          ),
        )
        .painter! as SignaturePainter;

    await tester.drag(find.byType(SignatureCapture), const Offset(70, 30));
    await tester.pump();
    expect(strokes, isNotEmpty);
    expect(currentPainter().paths, isNotEmpty);

    await tester.tap(find.text('مسح التوقيع'));
    await tester.pump();
    expect(strokes, isEmpty);
    expect(currentPainter().paths, isEmpty);
  });
}
