import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/features/tasks/task_report_display.dart';

void main() {
  group('employeeReportFormsFromDetails', () {
    test('uses the task snapshot schema and submitted answers', () {
      final forms = employeeReportFormsFromDetails({
        'task': {'id': 'task-1', 'report_flow': 'multi_form'},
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
      expect(forms.single.title, 'تقرير الزيارة');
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

    test('shows attachment metadata without dumping binary payloads', () {
      final display = formatEmployeeReportValue({
        'file_name': 'صورة.jpg',
        'path': 'reports/photo.jpg',
        'data': List.filled(2000, 'QUJD').join(),
      });
      expect(display, contains('صورة.jpg'));
      expect(display, contains('reports/photo.jpg'));
      expect(display, isNot(contains('QUJD')));
      final inlineImage = formatEmployeeReportValue(
        'data:image/png;base64,${List.filled(100, 'QUJD').join()}',
      );
      expect(inlineImage, contains('مرفق محفوظ'));
    });
  });
}
