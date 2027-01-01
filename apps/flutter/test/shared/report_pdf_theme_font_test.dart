import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../lib/core/theme.dart';
import '../../lib/shared/report_pdf_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalFamily = appFontFamily.value;

  tearDown(() => appFontFamily.value = originalFamily);

  for (final family in appFontFamilyOptions.keys) {
    test('PDF generation loads the selected $family font', () async {
      appFontFamily.value = family;
      final regular = await ReportPdfTheme.regularFont();
      final bold = await ReportPdfTheme.boldFont();
      final document = pw.Document(
        theme: pw.ThemeData.withFont(base: regular, bold: bold),
      )..addPage(
          pw.Page(
            build: (_) => pw.Text(
              'اختبار الخط selected PDF font',
              style: pw.TextStyle(font: regular),
            ),
          ),
        );

      expect((await document.save()).isNotEmpty, isTrue);
    });
  }
}
