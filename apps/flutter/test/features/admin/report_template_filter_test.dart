import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/features/admin/report_template_filter.dart';

void main() {
  final templates = [
    {'id': 'accountant-a', 'role_code': 'accountant'},
    {'id': 'manager-a', 'role_code': 'admin_followup'},
    {'id': 'accountant-b', 'role_code': 'accountant'},
  ];

  test('all-role filter preserves every template in order', () {
    final result = filterReportTemplatesByRole(templates, 'all');

    expect(result.map((template) => template['id']), [
      'accountant-a',
      'manager-a',
      'accountant-b',
    ]);
  });

  test('selected role shows only matching templates', () {
    final result = filterReportTemplatesByRole(templates, 'accountant');

    expect(result.map((template) => template['id']), [
      'accountant-a',
      'accountant-b',
    ]);
  });
}
