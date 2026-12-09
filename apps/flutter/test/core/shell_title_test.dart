import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/core/shell_title.dart';

void main() {
  group('shellTitleForUri', () {
    test('uses the title of each requested home card', () {
      expect(
        shellTitleForUri(Uri.parse('/admin/performance')),
        'تحليلات أداء الموظفين والفروع',
      );
      expect(
        shellTitleForUri(Uri.parse('/admin?section=employees')),
        'الموظفون',
      );
      expect(
        shellTitleForUri(Uri.parse('/admin?section=activity')),
        'سجل النشاط',
      );
      expect(
        shellTitleForUri(Uri.parse('/admin/report-designer')),
        'مصمم التقارير',
      );
    });

    test('keeps the home title for the home route and unrelated sections', () {
      expect(shellTitleForUri(Uri.parse('/')), 'الرئيسية');
      expect(
        shellTitleForUri(Uri.parse('/admin?section=overview')),
        'الرئيسية',
      );
    });
  });
}
