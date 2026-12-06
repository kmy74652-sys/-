import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/features/tasks/task_report_coverage.dart';

void main() {
  test('uses listed task rows when an older report has no links', () {
    const description = '''
تقرير واحد موحد يغطي جميع مهام الجدول للموظف.

المهام المشمولة في التقرير:
1. دوام | الموعد: 2026-12-02 | الوقت: 08:00 - 09:00 | المخرج: التزام
2. مبيعات | الموعد: 2026-12-02 | الوقت: 09:00 - 10:00 | المخرج: مبيعات
3. مشتريات | الموعد: 2026-12-02 | الوقت: 14:05 - 15:05 | المخرج: مشتريات

تعليمات التقرير: أرسل تقريرًا واحدًا.
''';

    expect(
      consolidatedReportCoveredTaskCount(
        description: description,
        linkedTaskCount: 0,
      ),
      3,
    );
  });

  test('does not undercount if some database links remain', () {
    const description = '''
المهام المشمولة في التقرير:
1. مهمة أولى
2. مهمة ثانية
''';

    expect(
      consolidatedReportCoveredTaskCount(
        description: description,
        linkedTaskCount: 4,
      ),
      4,
    );
  });

  test('preserves link-based coverage for reports without a stored task list', () {
    expect(
      consolidatedReportCoveredTaskCount(
        description: 'تقرير موحد',
        linkedTaskCount: 5,
      ),
      5,
    );
  });
}
