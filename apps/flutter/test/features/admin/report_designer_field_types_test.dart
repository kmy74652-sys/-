import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/features/admin/report_designer_field_types.dart';
import 'package:alshaeri_mobile/features/admin/report_field_config_editors.dart';

void main() {
  test('uses the approved field list and maps legacy types to it', () {
    expect(reportDesignerFieldTypes.keys.toList(), [
      'short_text',
      'long_text',
      'number',
      'date',
      'select',
      'multiselect',
      'boolean',
      'table',
      'image',
      'file',
      'signature',
      'decision_notes',
    ]);
    expect(canonicalTaskReportDesignerFieldType('textarea'), 'long_text');
    expect(canonicalTaskReportDesignerFieldType('quantity'), 'number');
    expect(canonicalTaskReportDesignerFieldType('checkbox'), 'boolean');
    expect(canonicalTaskReportDesignerFieldType('attachment'), 'file');
    expect(canonicalTaskReportDesignerFieldType('unknown_type'), 'short_text');
  });

  test('preserves database-compatible numeric type for table column storage', () {
    expect(canonicalReportDesignerTableColumnType('money'), 'number');
    expect(storedReportDesignerTableColumnType('number'), 'quantity');
  });

  testWidgets('table editor exposes column settings and choice options',
      (tester) async {
    var columns = <Map<String, dynamic>>[
      {
        'key': 'status',
        'label': 'الحالة',
        'type': 'select',
        'required': true,
        'options': <String>['منجز', 'مؤجل'],
      },
    ];

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => SingleChildScrollView(
            child: ReportTableColumnsEditor(
              keyPrefix: 'test-table',
              columns: columns,
              onChanged: (value) => setState(() => columns = value),
            ),
          ),
        ),
      ),
    ));

    expect(find.text('أعمدة الجدول'), findsOneWidget);
    expect(find.text('اسم العمود'), findsOneWidget);
    expect(find.text('المفتاح (إنجليزي)'), findsOneWidget);
    expect(find.text('نوع العمود'), findsOneWidget);
    expect(find.text('عمود مطلوب'), findsOneWidget);
    expect(find.text('إضافة عمود'), findsOneWidget);
    expect(find.text('خيارات العمود'), findsOneWidget);
    expect(find.text('منجز'), findsOneWidget);

    await tester.ensureVisible(find.text('إضافة عمود'));
    await tester.tap(find.text('إضافة عمود'));
    await tester.pumpAndSettle();
    expect(columns, hasLength(2));
    expect(columns.last['key'], 'column_1');
  });

  testWidgets('options editor provides add and remove controls', (tester) async {
    var options = <String>['أول'];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => ReportFieldOptionsEditor(
            keyPrefix: 'test-options',
            options: options,
            onChanged: (value) => setState(() => options = value),
          ),
        ),
      ),
    ));

    expect(find.text('خيارات القائمة'), findsOneWidget);
    expect(find.text('إضافة خيار'), findsOneWidget);
    await tester.tap(find.text('إضافة خيار'));
    await tester.pumpAndSettle();
    expect(options, hasLength(2));
    expect(find.byTooltip('إزالة الخيار'), findsNWidgets(2));
  });
}
