import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/features/tasks/task_report_display.dart';

void main() {
  group('employeeReportFormsFromDetails', () {
    test('uses task title while preserving snapshot report name and answers', () {
      final forms = employeeReportFormsFromDetails({
        'task': {
          'id': 'task-1',
          'title': 'عنوان المهمة الفعلي',
          'report_flow': 'multi_form',
        },
        'snapshots': [
          {
            'id': 'snapshot-1',
            'task_id': 'task-1',
            'title': 'تقرير الزيارة',
            'schema': [
              {'key': 'result', 'label': 'النتيجة', 'type': 'long_text'},
              {'key': 'count', 'label': 'العدد', 'type': 'integer'},
              {'key': 'flag', 'label': 'حقل منطقي', 'type': 'boolean'},
            ],
          },
          {
            'id': 'other-task-snapshot',
            'task_id': 'task-2',
            'title': 'لا يجب عرضه',
            'schema': [],
          },
        ],
        'reports': [
          {
            'report_form_snapshot_id': 'snapshot-1',
            'status': 'approved',
            'submitted_at': '2026-12-07T10:00:00Z',
            'values': {'result': 'تمت الزيارة', 'count': 4, 'flag': 0.75},
          },
        ],
        'drafts': [
          {
            'snapshot_id': 'snapshot-1',
            'updated_at': '2026-12-07T09:00:00Z',
            'values': {'result': 'مسودة أقدم', 'count': 3},
          },
        ],
      });

      expect(forms, hasLength(1));
      expect(forms.single.title, 'عنوان المهمة الفعلي');
      expect(forms.single.snapshot['title'], 'تقرير الزيارة');
      expect(forms.single.schema, hasLength(3));
      expect(forms.single.values['result'], 'تمت الزيارة');
      expect(forms.single.values['count'], 4);
      expect(forms.single.values['flag'], 0.75);
      expect(formatEmployeeReportValue(forms.single.values['flag']), '0.75');
      expect(forms.single.status, 'approved');
      expect(forms.single.isDraft, isFalse);
    });

    test('uses saved draft values when the report has not been submitted', () {
      final forms = employeeReportFormsFromDetails({
        'task': {'id': 'task-1', 'report_flow': 'multi_form'},
        'snapshots': [
          {
            'id': 'snapshot-1',
            'task_id': 'task-1',
            'schema': [
              {'key': 'answer', 'label': 'الإجابة', 'type': 'text'},
            ],
          },
        ],
        'reports': [],
        'drafts': [
          {
            'snapshot_id': 'snapshot-1',
            'updated_at': '2026-12-07T09:00:00Z',
            'values': {'answer': 'قيد الإعداد'},
          },
        ],
      });

      expect(forms.single.isDraft, isTrue);
      expect(forms.single.status, 'draft');
      expect(forms.single.values['answer'], 'قيد الإعداد');
    });

    test('shows the attached snapshot on a legacy-flow task', () {
      final forms = employeeReportFormsFromDetails({
        'task': {
          'id': 'legacy-task',
          'report_flow': 'legacy',
          'report_form_snapshot_id': 'snapshot-legacy',
        },
        'snapshots': [
          {
            'id': 'snapshot-legacy',
            'task_id': 'legacy-task',
            'title': 'تقرير المهمة المختار',
            'schema': [
              {'key': 'result', 'label': 'النتيجة', 'type': 'long_text'},
            ],
          },
        ],
        'reports': [
          {
            'report_form_snapshot_id': 'snapshot-legacy',
            'status': 'submitted',
            'submitted_at': '2026-12-09T13:26:00Z',
            'values': {'result': 'تم التنفيذ'},
          },
        ],
      });

      expect(forms, hasLength(1));
      expect(forms.single.title, 'تقرير المهمة المختار');
      expect(forms.single.values['result'], 'تم التنفيذ');
      expect(forms.single.status, 'submitted');
    });

    test('ignores malformed payloads and non-independent task reports', () {
      expect(employeeReportFormsFromDetails(null), isEmpty);
      expect(
        employeeReportFormsFromDetails({
          'task': {'id': 'task-1', 'report_flow': 'legacy'},
        }),
        isEmpty,
      );
    });
  });

  group('approved employee report aggregation', () {
    test('creates a stable cache key for the same task ID set', () {
      expect(
        employeeReportTaskSetKey(['task-2', '', 'task-1', 'task-2']),
        employeeReportTaskSetKey(['task-1', 'task-2']),
      );
      expect(
        employeeReportTaskSetKey(['task-1', 'task-2']),
        isNot(employeeReportTaskSetKey(['task-1', 'task-3'])),
      );
    });

    test(
      'identifies consolidated report rows without hiding ordinary tasks',
      () {
        expect(
          isConsolidatedReportTaskRecord(
            {'id': 'report-1', 'title': 'أي عنوان'},
            linkedReportTaskIds: {'report-1'},
          ),
          isTrue,
        );
        expect(
          isConsolidatedReportTaskRecord({
            'id': 'report-2',
            'title': 'التقرير الموحد لمهام عامل تحميل',
          }),
          isTrue,
        );
        expect(
          isConsolidatedReportTaskRecord({
            'id': 'task-1',
            'title': 'الجدول الموحد - تحميل',
            'description': 'الجدول الموحد الرسمي: تحميل',
          }),
          isFalse,
        );
      },
    );

    test('excludes a new task with no submitted report', () {
      expect(
        isApprovedIndependentEmployeeReportTask({
          'status': 'new',
          'report_flow': 'multi_form',
        }, null),
        isFalse,
      );
    });

    test('chunks large histories at the RPC limit without dropping IDs', () {
      final ids = List.generate(51, (index) => 'task-$index');
      final chunks = employeeReportTaskIdChunks(ids);

      expect(chunks.map((chunk) => chunk.length), [50, 1]);
      expect(chunks.expand((chunk) => chunk).toList(), ids);
    });

    test('excludes returned reports even when the task is approved', () {
      expect(
        isApprovedIndependentEmployeeReportTask(
          {'status': 'completed_approved', 'report_flow': 'multi_form'},
          {'status': 'returned'},
        ),
        isFalse,
      );
      expect(
        isApprovedIndependentEmployeeReportTask(
          {'status': 'new', 'report_flow': 'multi_form'},
          {'status': 'approved'},
        ),
        isFalse,
      );
    });

    test('includes only independently approved task reports', () {
      expect(
        isApprovedIndependentEmployeeReportTask(
          {'status': 'completed_approved', 'report_flow': 'multi_form'},
          {'status': 'approved'},
        ),
        isTrue,
      );
      expect(
        isApprovedIndependentEmployeeReportTask(
          {'status': 'completed_approved', 'report_flow': 'multi_form'},
          {'status': 'approved'},
          isUnifiedReportTask: true,
        ),
        isFalse,
      );
      expect(
        isApprovedIndependentEmployeeReportTask(
          {
            'status': 'completed_approved',
            'report_flow': 'legacy',
            'report_form_snapshot_id': 'snapshot-legacy',
          },
          {'status': 'approved'},
        ),
        isTrue,
      );
    });

    test('counts all four approved form rows for an employee', () {
      final forms = employeeReportFormsFromApprovedBatch([
        for (var index = 1; index <= 4; index++)
          {
            'title': 'تقرير $index',
            'schema': [],
            'values': {'result': 'معتمد'},
            'status': 'approved',
          },
      ]);

      expect(forms, hasLength(4));
    });

    test('uses the task title and falls back when it is not returned', () {
      final forms = employeeReportFormsFromApprovedBatch([
        {
          'title': 'تقرير الزيارة',
          'task_title': 'جرد المخزون',
          'schema': [
            {'key': 'result', 'label': 'النتيجة'},
          ],
          'values': {'result': 'مكتمل'},
          'status': 'approved',
          'submitted_at': '2026-12-07T10:00:00Z',
        },
        {
          'title': 'تقرير الصيانة',
          'schema': [
            {'key': 'hours', 'label': 'الساعات'},
          ],
          'values': {'hours': 3},
          'status': 'approved',
        },
        {
          'title': 'لا يعرض',
          'schema': [],
          'values': {'secret': 'غير معتمد'},
          'status': 'returned',
        },
      ]);

      expect(forms, hasLength(2));
      expect(forms[0].title, 'جرد المخزون');
      expect(forms[0].schema.single['label'], 'النتيجة');
      expect(forms[0].values, {'result': 'مكتمل'});
      expect(forms[0].isDraft, isFalse);
      expect(forms[1].title, 'تقرير الصيانة');
      expect(forms[1].values, {'hours': 3});
    });
  });

  group('employee report table display', () {
    test('parses table rows and uses schema column labels', () {
      final rawRows =
          '[{"column_1":"لا إله إلا الله",'
          '"column_2":"الله أكبر","column_3":"100"}]';
      final rows = employeeReportTableRows(rawRows);
      final columns = employeeReportTableColumns({
        'config': {
          'columns': [
            {'key': 'column_1', 'label': 'الذكر'},
            {'key': 'column_2', 'label': 'الملاحظة'},
            {'key': 'column_3', 'label': 'العدد'},
          ],
        },
      }, rows);

      expect(rows, hasLength(1));
      expect(columns, hasLength(3));
      expect(employeeReportTableColumnLabel(columns[0], 0), 'الذكر');
      expect(rows.single['column_3'], '100');
    });

    test('replaces generated column keys with readable labels', () {
      expect(
        employeeReportTableColumnLabel({
          'key': 'column_2',
          'label': 'column_2',
        }, 1),
        'عمود 2',
      );
      expect(employeeReportTableRows({'column_1': 'قيمة'}), [
        {'column_1': 'قيمة'},
      ]);
    });

    test('date columns display the date without the stored time', () {
      expect(
        formatEmployeeReportTableCellValue(
          {'key': 'report_date', 'label': 'التاريخ', 'type': 'date'},
          '2026-12-25T00:00:00',
        ),
        '2026/12/25',
      );
      expect(
        formatEmployeeReportTableCellValue(
          {'key': 'report_date', 'label': 'التاريخ', 'type': 'date'},
          DateTime(2026, 12, 25),
        ),
        '2026/12/25',
      );
      expect(
        formatEmployeeReportTableCellValue(
          {
            'key': 'report_date',
            'label': 'التاريخ',
            'type': 'short_text',
            'input_type': 'date',
          },
          '2026-12-25T00:00:00.000Z',
        ),
        '2026/12/25',
      );
    });

    test('replaces English column labels and technical values', () {
      expect(
        employeeReportTableColumnLabel({
          'key': 'internal_code',
          'label': 'internal_code',
        }, 0),
        'عمود 1',
      );
      expect(formatEmployeeReportValue('internal_code_42'), 'قيمة محفوظة');
    });
  });

  group('employee report safe labels and dates', () {
    test('removes the prohibited phrase from visible report titles', () {
      expect(
        employeeReportSafeText('عنوان الجدول الموحد المحاسب للتقرير'),
        'عنوان للتقرير',
      );
    });

    test('uses Arabic labels instead of technical field keys', () {
      expect(
        employeeReportFieldLabel({
          'key': 'employee_name',
          'label': 'employee_name',
        }, 0),
        'اسم الموظف',
      );
      expect(
        employeeReportFieldLabel({
          'key': 'api_status',
          'label': 'status_code',
        }, 1),
        'حقل 2',
      );
      expect(employeeReportExtraFieldLabel('new_field', 0), 'حقل إضافي 1');
    });

    test('filters timestamps inclusively by the selected local dates', () {
      final start = DateTime(2026, 12, 1);
      final end = DateTime(2026, 12, 7);
      expect(
        employeeReportTimestampWithinRange('2026-12-01T00:00:00', start, end),
        isTrue,
      );
      expect(
        employeeReportTimestampWithinRange('2026-12-07T23:59:59', start, end),
        isTrue,
      );
      expect(
        employeeReportTimestampWithinRange('2026-11-30T23:59:59', start, end),
        isFalse,
      );
      expect(employeeReportTimestampWithinRange(null, start, end), isFalse);
    });
  });

  group('formatEmployeeReportValue', () {
    test('formats booleans and retains numeric values without bool casts', () {
      expect(formatEmployeeReportValue(true), 'نعم');
      expect(formatEmployeeReportValue(false), 'لا');
      expect(formatEmployeeReportValue(0.75), '0.75');
    });

    test('keeps compound table and list answers readable', () {
      final table = [
        {'item': 'صنف أ', 'quantity': 2.5},
        {'item': 'صنف ب', 'quantity': 1},
      ];
      final display = formatEmployeeReportValue(table);
      expect(display, contains('صنف أ'));
      expect(display, contains('2.5'));
      expect(display, contains('صنف ب'));
    });

    test('puts sequential numbered long-text items on separate lines', () {
      const answer = '1. البند الأول. 2. البند الثاني. 3. البند الثالث';
      expect(
        formatEmployeeReportValue(answer),
        '1. البند الأول.\n2. البند الثاني.\n3. البند الثالث',
      );
    });

    test('shows attachment metadata without dumping binary payloads', () {
      final display = formatEmployeeReportValue({
        'file_name': 'صورة.jpg',
        'path': 'reports/photo.jpg',
        'data': List.filled(2000, 'QUJD').join(),
      });
      expect(display, 'مرفق محفوظ');
      expect(display, isNot(contains('reports/photo.jpg')));
      expect(display, isNot(contains('QUJD')));
      final inlineImage = formatEmployeeReportValue(
        'data:image/png;base64,${List.filled(100, 'QUJD').join()}',
      );
      expect(inlineImage, contains('مرفق محفوظ'));
    });
  });

  test('renders every final designer field type without raw English codes', () {
    final cases = <Map<String, dynamic>>[
      {'field_type': 'short_text', 'value': 'نص عربي'},
      {'field_type': 'long_text', 'value': 'تفاصيل عربية'},
      {'field_type': 'number', 'value': -12.5},
      {'field_type': 'date', 'value': '2026-12-09'},
      {
        'field_type': 'select',
        'options': [
          {'value': 'choice_code', 'label': 'خيار عربي'},
        ],
        'value': 'choice_code',
      },
      {
        'field_type': 'multiselect',
        'options': [
          {'value': 'one_code', 'label': 'اختيار أول'},
          {'value': 'two_code', 'label': 'اختيار ثان'},
        ],
        'value': '["one_code","two_code"]',
      },
      {'field_type': 'boolean', 'value': true},
      {
        'field_type': 'table',
        'value': [
          {'item': 'صنف عربي', 'quantity': 3},
        ],
      },
      {'field_type': 'image', 'value': 'https://cdn.example/image.png'},
      {'field_type': 'file', 'value': 'https://cdn.example/file.pdf'},
      {
        'field_type': 'signature',
        'value': {
          'strokes': ['M 1 2'],
        },
      },
      {'field_type': 'decision_notes', 'value': 'ملاحظات عربية'},
    ];

    for (final item in cases) {
      final rendered = formatEmployeeReportFieldValue({
        'field_type': item['field_type'],
        'options': item['options'],
      }, item['value']);
      expect(
        rendered,
        isNot(matches(RegExp(r'[A-Za-z]'))),
        reason: 'raw English leaked for ${item['field_type']}',
      );
      expect(rendered, isNotEmpty);
    }
    expect(
      formatEmployeeReportFieldValue({
        'field_type': 'select',
        'options': [
          {'value': 'choice_code', 'label': 'خيار عربي'},
        ],
      }, 'choice_code'),
      'خيار عربي',
    );
    expect(
      formatEmployeeReportFieldValue({
        'field_type': 'multiselect',
        'options': [
          {'value': 'one_code', 'label': 'اختيار أول'},
          {'value': 'two_code', 'label': 'اختيار ثان'},
        ],
      }, '["one_code","two_code"]'),
      'اختيار أول، اختيار ثان',
    );
  });

  test('matches a choice by its stored value or displayed label', () {
    final field = {
      'options': [
        {'value': 'completed', 'label': 'مكتملة'},
        'مؤجلة',
      ],
    };

    expect(employeeReportChoiceValue(field, 'completed'), 'completed');
    expect(employeeReportChoiceValue(field, 'مكتملة'), 'completed');
    expect(employeeReportChoiceValue(field, ' مؤجلة '), 'مؤجلة');
    expect(employeeReportChoiceValue(field, 'غير موجودة'), isNull);
  });

  test('restores exact stored option including trailing whitespace', () {
    final field = {
      'options': ['مكتملة ', 'غير مكتملة '],
    };

    expect(employeeReportChoiceOptions(field).first['value'], 'مكتملة');
    expect(employeeReportStoredChoiceValue(field, 'مكتملة'), 'مكتملة ');
    expect(
      employeeReportStoredChoiceValue(field, 'غير مكتملة'),
      'غير مكتملة ',
    );
  });
}
