import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/shared/report_number_input.dart';

void main() {
  group('parseReportNumberInput', () {
    test('accepts grouping, decimal point, percent and negative values', () {
      expect(parseReportNumberInput('1,234.56'), 1234.56);
      expect(parseReportNumberInput('15%'), 15);
      expect(parseReportNumberInput('-42'), -42);
      expect(parseReportNumberInput('(2,400.5)'), -2400.5);
    });

    test('accepts Arabic digits and decimal separator', () {
      expect(parseReportNumberInput('١٢٣٫٥'), 123.5);
      expect(parseReportNumberInput('۱۲'), 12);
    });

    test('rejects malformed numeric strings', () {
      expect(parseReportNumberInput(''), isNull);
      expect(parseReportNumberInput('12abc'), isNull);
      expect(parseReportNumberInput('(12'), isNull);
    });
  });
}
