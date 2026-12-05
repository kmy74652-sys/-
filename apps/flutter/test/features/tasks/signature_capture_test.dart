import 'dart:ui' as ui;

import 'package:alshaeri_mobile/features/tasks/task_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('مسح التوقيع يزيل الخط المرسوم من لوحة التوقيع', (tester) async {
    final boundaryKey = GlobalKey();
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
                  RepaintBoundary(
                    key: boundaryKey,
                    child: ColoredBox(
                      color: Colors.white,
                      child: SizedBox(
                        width: 300,
                        height: 170,
                        child: SignatureCapture(
                          strokes: strokes,
                          enabled: true,
                          onChanged: (value) =>
                              updateParent(() => strokes = value),
                        ),
                      ),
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

    Future<int> pixelBrightnessAt(int x, int y) async {
      final boundary = boundaryKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      final bytes = data!;
      final offset = (y * 300 + x) * 4;
      return bytes.getUint8(offset) +
          bytes.getUint8(offset + 1) +
          bytes.getUint8(offset + 2);
    }

    await tester.drag(find.byType(SignatureCapture), const Offset(70, 30));
    await tester.pumpAndSettle();
    expect(strokes, isNotEmpty);
    expect(await pixelBrightnessAt(185, 100), lessThan(150));

    await tester.tap(find.text('مسح التوقيع'));
    await tester.pumpAndSettle();
    expect(strokes, isEmpty);
    expect(await pixelBrightnessAt(185, 100), greaterThan(600));
  });
}
