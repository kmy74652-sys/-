import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/theme.dart';
import 'app_customizer.dart';
import 'organization_branding.dart';

/// Removes characters that cannot be rendered safely in a PDF text stream
/// without filtering valid Unicode punctuation. Arabic and general Unicode
/// punctuation such as (، ؛ ؟ … — « ») must remain intact.
String reportPdfSafeText(String value) => value
    .replaceAll('\uFFFD', '')
    .replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F-\u009F]'), ' ')
    .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
    .trim();

List<Map<String, dynamic>> reportPdfAttachmentItems(Object? raw) {
  Object? value = raw;
  if (value is String) {
    try {
      value = jsonDecode(value);
    } catch (_) {
      return const [];
    }
  }
  if (value is Map) value = [value];
  if (value is! List) return const [];
  final items = <Map<String, dynamic>>[];
  for (final item in value) {
    if (item is! Map) continue;
    final map = Map<String, dynamic>.from(item);
    if (map['path'] != null || map['id'] != null || map['name'] != null) {
      items.add(map);
    }
  }
  return items;
}

bool reportPdfIsAttachment(Object? raw) =>
    reportPdfAttachmentItems(raw).isNotEmpty;

String reportPdfAttachmentText(Object? raw) {
  final items = reportPdfAttachmentItems(raw);
  if (items.isEmpty) return 'لا يوجد';
  final names = <String>[];
  for (var index = 0; index < items.length; index++) {
    final item = items[index];
    final name = '${item['name'] ?? ''}'.trim();
    names.add(name.isEmpty ? 'مرفق ${index + 1}' : reportPdfSafeText(name));
  }
  return names.join('، ');
}

Map<String, dynamic> _reportPdfSignatureMap(Object? raw) {
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is String) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
  }
  return <String, dynamic>{};
}

bool reportPdfIsSignature(Object? raw) {
  final value = _reportPdfSignatureMap(raw);
  return value['strokes'] is List ||
      value['signature_attachment_id'] != null ||
      value['signed_at'] != null ||
      value['acknowledged'] != null;
}

String? _reportPdfSignatureSvg(Object? raw) {
  final value = _reportPdfSignatureMap(raw);
  final paths = <String>[];
  final strokes = value['strokes'];
  if (strokes is List) {
    for (final stroke in strokes.whereType<String>()) {
      final commands = RegExp(r'([ML])\s*(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)')
          .allMatches(stroke)
          .map((match) => '${match.group(1)} ${match.group(2)} ${match.group(3)}')
          .join(' ');
      if (commands.isNotEmpty) paths.add(commands);
    }
  }
  if (paths.isEmpty) return null;
  return '<svg xmlns="http://www.w3.org/2000/svg" width="600" height="170" viewBox="0 0 600 170">'
      '<g fill="none" stroke="#111111" stroke-width="3" stroke-linecap="round" stroke-linejoin="round">'
      '${paths.map((path) => '<path d="$path"/>').join()}'
      '</g></svg>';
}

pw.Widget reportPdfSignatureWidget(Object? raw) {
  final svg = _reportPdfSignatureSvg(raw);
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      if (svg != null)
        pw.SvgImage(svg: svg, width: 105, height: 32, fit: pw.BoxFit.contain)
      else if (!reportPdfIsSignature(raw))
        pw.Text(
          'لم يتم التوقيع',
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          style: const pw.TextStyle(fontSize: 8),
        ),
    ],
  );
}

class ReportPdfTheme {
  ReportPdfTheme(this.settings, {this.logo, required this.latinRegular, required this.latinBold});

  final AppCustomizer settings;
  final pw.ImageProvider? logo;
  final pw.Font latinRegular;
  final pw.Font latinBold;

  static Future<ReportPdfTheme> load() async {
    await loadAppFontFamilyPreference();
    final settings = AppCustomizer.instance;
    await settings.load();
    final organizationBranding = await OrganizationBrandingStore.instance.forSession();
    if (settings.reportCompanyName.trim().isEmpty || settings.reportCompanyName == 'مؤسسة الشاعري للتجارة العامة') {
      settings.reportCompanyName = organizationBranding.name;
    }
    if (organizationBranding.englishName.trim().isNotEmpty) {
      settings.reportEnglishCompanyName = organizationBranding.englishName;
    }
    if (organizationBranding.phone.trim().isNotEmpty) {
      settings.reportPhone = organizationBranding.phone;
    }
    if (organizationBranding.address.trim().isNotEmpty) {
      settings.reportAddress = organizationBranding.address;
    }
    pw.ImageProvider? logo;
    // الشعار اختياري صراحةً. لا نستخدم شعار المؤسسة المشترك كـ fallback؛
    // حتى يبقى حذف الشعار من إعدادات الهوية محترمًا في ملفات PDF الجديدة.
    final url = (organizationBranding.logoUrl ?? '').trim();
    if (url.isNotEmpty) {
      try {
        final response = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 8));
        if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
          logo = pw.MemoryImage(response.bodyBytes);
        }
      } catch (_) {}
    }
    final latinRegular = await ReportPdfTheme.latinRegularFont();
    final latinBold = await ReportPdfTheme.latinBoldFont();
    return ReportPdfTheme(settings, logo: logo, latinRegular: latinRegular, latinBold: latinBold);
  }

  static final officialNavy = PdfColor.fromHex('#004A87');
  static final officialLightBlue = PdfColor.fromHex('#E5F2FF');
  static final officialGold = PdfColor.fromHex('#D9A52B');
  static final officialBorder = PdfColor.fromHex('#6EA6D8');

  static const double pdfMetadataFontSize = 9.5;
  static const double pdfFieldLabelFontSize = 9.5;
  static const double pdfFieldValueFontSize = 10;
  static const double pdfTableCellFontSize = 9.5;
  static const double pdfTableSmallFontSize = 9;
  static const double pdfSectionTitleFontSize = 10;
  static const double pdfFooterFontSize = 8;

  PdfColor get primary => officialNavy;
  PdfColor get heading => officialNavy;
  double get fontSize => settings.reportFontSize;

  pw.Widget header(
    String title, {
    String? employee,
    String? branch,
    String? status,
    String? number,
    String? department,
    String? period,
    String? createdAt,
    List<List<String>>? metadataOverride,
  }) => officialHeader(
    title,
    employee: employee,
    branch: branch,
    status: status,
    number: number,
    department: department,
    period: period,
    createdAt: createdAt,
    metadataOverride: metadataOverride,
  );

  pw.Widget officialHeader(
    String title, {
    String? employee,
    String? branch,
    String? status,
    String? number,
    String? department,
    String? period,
    String? createdAt,
    String? arabicOrganization,
    String? englishOrganization,
    List<List<String>>? metadataOverride,
  }) {
    final organization = reportPdfSafeText(arabicOrganization ?? settings.reportCompanyName);
    final englishName = reportPdfSafeText(englishOrganization ?? settings.reportEnglishCompanyName);
    final metadata = (metadataOverride ?? <List<String>>[
      ['القسم', department ?? settings.reportBranchName],
      ['الموظف', employee ?? ''],
      ['الفرع', branch ?? ''],
      ['الحالة', status ?? ''],
      ['التاريخ', createdAt ?? (settings.reportShowExportDate ? DateTime.now().toLocal().toString().split('.').first : '')],
      ['الفترة', period ?? ''],
    ]).where((item) => item.length >= 2 && item[1].trim().isNotEmpty).toList();
    final metadataRows = <pw.TableRow>[];
    for (var index = 0; index < metadata.length; index += 2) {
      final right = metadata[index];
      final left = index + 1 < metadata.length ? metadata[index + 1] : const ['', ''];
      metadataRows.add(pw.TableRow(children: [_metadataCell(right[0], right[1]), _metadataCell(left[0], left[1])]));
    }
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 12),
      padding: const pw.EdgeInsets.all(8),
      decoration: pw.BoxDecoration(border: pw.Border.all(color: officialBorder, width: .8), borderRadius: pw.BorderRadius.circular(8)),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Container(height: 5, color: officialNavy),
          pw.Container(height: 2, margin: const pw.EdgeInsets.only(top: 2, bottom: 8), color: officialGold),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              if (logo != null) pw.Padding(padding: const pw.EdgeInsets.symmetric(horizontal: 10), child: pw.Image(logo!, width: 58, height: 58, fit: pw.BoxFit.contain)) else pw.SizedBox(width: 78),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                  children: [
                    pw.Text(
                      organization,
                      textDirection: pw.TextDirection.rtl,
                      textAlign: pw.TextAlign.right,
                      style: pw.TextStyle(
                        fontSize: 15.5,
                        fontWeight: pw.FontWeight.bold,
                        color: officialNavy,
                      ),
                    ),
                    if (settings.reportHeaderText.trim().isNotEmpty)
                      pw.Text(
                        reportPdfSafeText(settings.reportHeaderText),
                        textDirection: pw.TextDirection.rtl,
                        textAlign: pw.TextAlign.right,
                        style: pw.TextStyle(fontSize: 8, color: officialNavy),
                      ),
                  ],
                ),
              ),
              pw.Expanded(
                child: pw.Text(
                  englishName,
                  textDirection: pw.TextDirection.ltr,
                  textAlign: pw.TextAlign.right,
                  style: pw.TextStyle(
                    font: latinBold,
                    fontSize: 11,
                    fontWeight: pw.FontWeight.bold,
                    color: officialNavy,
                  ),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Container(color: officialNavy, padding: const pw.EdgeInsets.symmetric(vertical: 7, horizontal: 8), child: pw.Text(reportPdfSafeText(title), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: PdfColors.white))),
          if (metadataRows.isNotEmpty) pw.Padding(padding: const pw.EdgeInsets.only(top: 8), child: pw.Table(border: pw.TableBorder.all(color: officialBorder, width: .5), children: metadataRows)),
        ],
      ),
    );
  }

  pw.Widget employeeReportsHeader({
    required String title,
    required List<List<String>> metadata,
    required pw.Font arabicFont,
  }) {
    final companyName = reportPdfSafeText(
      settings.reportCompanyName.isEmpty
          ? 'مؤسسة الشاعري للتجارة العامة'
          : settings.reportCompanyName,
    );
    final englishCompanyName = reportPdfSafeText(
      settings.reportEnglishCompanyName,
    );

    pw.Widget metadataCell(String label, String value) {
      if (label.trim().isEmpty && value.trim().isEmpty) {
        return pw.SizedBox();
      }
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: pw.RichText(
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          text: pw.TextSpan(
            children: [
              pw.TextSpan(
                text: '${reportPdfSafeText(label)}: ',
                style: pw.TextStyle(
                  font: arabicFont,
                  fontSize: pdfMetadataFontSize,
                  fontWeight: pw.FontWeight.bold,
                  color: officialNavy,
                ),
              ),
              pw.TextSpan(
                text: reportPdfSafeText(value),
                style: pw.TextStyle(font: arabicFont, fontSize: pdfMetadataFontSize),
              ),
            ],
          ),
        ),
      );
    }

    final metadataRows = <pw.TableRow>[];
    for (var index = 0; index < metadata.length; index += 3) {
      final cells = metadata.skip(index).take(3).toList();
      while (cells.length < 3) {
        cells.add(const ['', '']);
      }
      metadataRows.add(
        pw.TableRow(
          children: [
            for (final cell in cells) metadataCell(cell[0], cell[1]),
          ],
        ),
      );
    }

    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 10),
      padding: const pw.EdgeInsets.all(9),
      decoration: pw.BoxDecoration(
        color: PdfColors.white,
        border: pw.Border.all(color: officialBorder, width: .8),
        borderRadius: pw.BorderRadius.circular(7),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Container(width: 2.5, height: 54, color: officialNavy),
              pw.SizedBox(width: 10),
              pw.SizedBox(
                width: 56,
                height: 56,
                child: logo == null ? null : pw.Image(logo!, fit: pw.BoxFit.contain),
              ),
              pw.SizedBox(width: 12),
              pw.Expanded(flex: 2, child: pw.SizedBox()),
              pw.Expanded(
                flex: 5,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      companyName,
                      textDirection: pw.TextDirection.rtl,
                      textAlign: pw.TextAlign.right,
                      style: pw.TextStyle(
                        font: arabicFont,
                        fontSize: 15.5,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColor.fromHex('#003B67'),
                      ),
                    ),
                    if (englishCompanyName.isNotEmpty) ...[
                      pw.SizedBox(height: 2),
                      pw.Text(
                        englishCompanyName,
                        textDirection: pw.TextDirection.ltr,
                        textAlign: pw.TextAlign.right,
                        style: pw.TextStyle(
                          font: latinBold,
                          fontSize: 11,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromHex('#003B67'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: pw.BoxDecoration(
              color: officialNavy,
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Text(
              reportPdfSafeText(title),
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                font: arabicFont,
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
            ),
          ),
          if (metadataRows.isNotEmpty) ...[
            pw.SizedBox(height: 5),
            pw.Table(
              border: pw.TableBorder.all(color: officialBorder, width: .5),
              children: metadataRows,
            ),
          ],
        ],
      ),
    );
  }

  /// Compact administrative header used by every PDF exported from the task
  /// screen. It keeps employee/date details on the left, the document title
  /// centered, and the live organization identity and logo on the right.
  pw.Widget taskScreenHeader({
    required String title,
    required List<List<String>> metadata,
    required pw.Font arabicFont,
    double titleFontSize = 11,
    double titleHorizontalPadding = 9,
    double titleVerticalPadding = 6,
    bool showGoldRules = true,
    bool blueRuleAtBottom = false,
  }) {
    final companyName = reportPdfSafeText(
      settings.reportCompanyName.isEmpty
          ? 'مؤسسة الشاعري للتجارة العامة'
          : settings.reportCompanyName,
    );
    final englishCompanyName = reportPdfSafeText(
      settings.reportEnglishCompanyName,
    );
    final visibleMetadata = metadata
        .where((item) => item.length >= 2 && item[1].trim().isNotEmpty)
        .toList();

    pw.Widget metadataLine(List<String> item) => pw.RichText(
      textDirection: pw.TextDirection.rtl,
      textAlign: pw.TextAlign.right,
      text: pw.TextSpan(
        children: [
          pw.TextSpan(
            text: '${reportPdfSafeText(item[0])}: ',
            style: pw.TextStyle(
              font: arabicFont,
              fontSize: 8.5,
              fontWeight: pw.FontWeight.bold,
              color: officialNavy,
            ),
          ),
          pw.TextSpan(
            text: reportPdfSafeText(item[1]),
            style: pw.TextStyle(
              font: arabicFont,
              fontSize: 8.5,
              color: PdfColor.fromHex('#263746'),
            ),
          ),
        ],
      ),
    );

    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 10),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          if (!blueRuleAtBottom)
            pw.Container(height: 3, color: officialNavy),
          if (showGoldRules)
            pw.Container(
              height: 1.2,
              margin: const pw.EdgeInsets.only(top: 2, bottom: 7),
              color: officialGold,
            ),
          pw.Directionality(
            textDirection: pw.TextDirection.ltr,
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Expanded(
                  flex: 3,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    mainAxisSize: pw.MainAxisSize.min,
                    children: [
                      for (final item in visibleMetadata) metadataLine(item),
                    ],
                  ),
                ),
                pw.SizedBox(width: 8),
                pw.Expanded(
                  flex: 3,
                  child: pw.Align(
                    alignment: pw.Alignment.center,
                    child: pw.Container(
                      padding: pw.EdgeInsets.symmetric(
                        horizontal: titleHorizontalPadding,
                        vertical: titleVerticalPadding,
                      ),
                      decoration: pw.BoxDecoration(
                        color: officialNavy,
                        borderRadius: pw.BorderRadius.circular(5),
                      ),
                      child: pw.Text(
                        reportPdfSafeText(title),
                        textDirection: pw.TextDirection.rtl,
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(
                          font: arabicFont,
                          fontSize: titleFontSize,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white,
                        ),
                      ),
                    ),
                  ),
                ),
                pw.SizedBox(width: 8),
                pw.Expanded(
                  flex: 4,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    mainAxisSize: pw.MainAxisSize.min,
                    children: [
                      pw.Text(
                        companyName,
                        textDirection: pw.TextDirection.rtl,
                        textAlign: pw.TextAlign.right,
                        style: pw.TextStyle(
                          font: arabicFont,
                          fontSize: 13,
                          fontWeight: pw.FontWeight.bold,
                          color: officialNavy,
                        ),
                      ),
                      if (englishCompanyName.isNotEmpty)
                        pw.Text(
                          englishCompanyName,
                          textDirection: pw.TextDirection.ltr,
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                            font: latinBold,
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                            color: officialNavy,
                          ),
                        ),
                    ],
                  ),
                ),
                pw.SizedBox(width: 6),
                if (logo != null)
                  pw.SizedBox(
                    width: 48,
                    height: 48,
                    child: pw.Image(logo!, fit: pw.BoxFit.contain),
                  )
                else
                  pw.SizedBox(width: 6),
              ],
            ),
          ),
          if (showGoldRules)
            pw.Container(
              height: .8,
              margin: const pw.EdgeInsets.only(top: 7),
              color: officialGold,
            ),
          if (blueRuleAtBottom)
            pw.Container(
              height: 3,
              margin: const pw.EdgeInsets.only(top: 7),
              color: officialNavy,
            ),
        ],
      ),
    );
  }

  pw.Widget _metadataCell(String label, String value) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 5),
    child: pw.Text(
      reportPdfSafeText('$label: ${value.trim().isEmpty ? '—' : value}'),
      textDirection: pw.TextDirection.rtl,
      textAlign: pw.TextAlign.right,
      style: const pw.TextStyle(fontSize: pdfMetadataFontSize),
    ),
  );

  pw.Widget sectionHeader(String title) => pw.Container(
    width: double.infinity,
    margin: const pw.EdgeInsets.only(top: 5, bottom: 6),
    padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    decoration: pw.BoxDecoration(color: officialNavy, borderRadius: pw.BorderRadius.circular(5)),
    child: pw.Text(reportPdfSafeText(title), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: PdfColors.white)),
  );

  static pw.Widget employeeReportFieldLabel(
    String label, {
    required pw.Font font,
  }) => pw.Container(
    padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    decoration: pw.BoxDecoration(
      color: PdfColor.fromHex('#EAF3FA'),
      border: pw.Border.all(color: PdfColor.fromHex('#C8D8E7'), width: .5),
      borderRadius: pw.BorderRadius.circular(3),
    ),
    child: pw.Text(
      reportPdfSafeText(label),
      textDirection: pw.TextDirection.rtl,
      textAlign: pw.TextAlign.right,
      style: pw.TextStyle(
        font: font,
        fontSize: pdfFieldLabelFontSize,
        fontWeight: pw.FontWeight.bold,
        color: officialNavy,
      ),
    ),
  );

  static pw.Widget employeeReportAnswer({
    required String label,
    required pw.Widget value,
    required pw.Font font,
    bool showLabel = true,
  }) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 2),
    child: pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.all(4),
      decoration: pw.BoxDecoration(
        color: PdfColor.fromHex('#FBFCFD'),
        border: pw.Border.all(color: PdfColor.fromHex('#D7E1EC'), width: .5),
        borderRadius: pw.BorderRadius.circular(4),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          if (showLabel) employeeReportFieldLabel(label, font: font),
          if (showLabel) pw.SizedBox(height: 3),
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 3),
            child: value,
          ),
        ],
      ),
    ),
  );

  static pw.Widget employeeReportSectionTitle(
    String title, {
    required pw.Font font,
    PdfColor? textColor,
  }) => pw.Align(
    alignment: pw.Alignment.centerRight,
    child: pw.Container(
      margin: const pw.EdgeInsets.only(top: 4, bottom: 5),
      padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: pw.BoxDecoration(
        color: PdfColor.fromHex('#EAF3FA'),
        border: pw.Border.all(color: PdfColor.fromHex('#B8D0E3'), width: .6),
        borderRadius: pw.BorderRadius.circular(4),
      ),
      child: pw.Text(
        reportPdfSafeText(title),
        textDirection: pw.TextDirection.rtl,
        textAlign: pw.TextAlign.right,
        style: pw.TextStyle(
          font: font,
          fontSize: pdfSectionTitleFontSize,
          fontWeight: pw.FontWeight.bold,
          color: textColor ?? officialNavy,
        ),
      ),
    ),
  );

  pw.TableBorder get tableBorder => pw.TableBorder.all(color: officialBorder, width: .7);
  pw.BoxDecoration get tableHeaderDecoration => pw.BoxDecoration(color: officialLightBlue);

  pw.Widget footer([pw.Context? context, String? footerText]) => pw.Container(
    padding: const pw.EdgeInsets.only(top: 8),
    decoration: pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: officialGold, width: .8))),
    child: pw.Row(
      children: [
        pw.Expanded(child: _contactBlock()),
        pw.Expanded(child: pw.Column(children: [pw.Text('${context == null ? '' : 'صفحة ${context.pageNumber} من ${context.pagesCount}'}', textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: pdfFooterFontSize, color: officialNavy)), pw.Text(reportPdfSafeText(footerText ?? settings.reportFooterText), textDirection: pw.TextDirection.ltr, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: pdfFooterFontSize, color: officialNavy))])),
        pw.Expanded(child: pw.Text(reportPdfSafeText(settings.reportCompanyName), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: pdfFooterFontSize, color: officialNavy))),
      ],
    ),
  );

  pw.Widget _contactBlock() {
    final phone = settings.reportPhone.trim();
    final address = settings.reportAddress.trim();
    if (phone.isEmpty && address.isEmpty) return pw.SizedBox();
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        if (phone.isNotEmpty)
          pw.Text(
            reportPdfSafeText('الهاتف: $phone'),
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.left,
            style: const pw.TextStyle(fontSize: pdfFooterFontSize),
          ),
        if (address.isNotEmpty)
          pw.Text(
            reportPdfSafeText('العنوان: $address'),
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.left,
            maxLines: 2,
            style: const pw.TextStyle(fontSize: pdfFooterFontSize),
          ),
      ],
    );
  }

  Future<Uint8List> buildDesignerPreviewPdf() async {
    final regular = await regularFont();
    final boldFontValue = await boldFont();
    final latin = await latinRegularFont();
    final latinBold = await latinBoldFont();
    final document = pw.Document(
      theme: pw.ThemeData.withFont(
        base: regular,
        bold: boldFontValue,
        fontFallback: [latin, latinBold],
      ),
    );
    final pageWidth = PdfPageFormat.a4.width;
    final pageHeight = PdfPageFormat.a4.height;
    final keys = <String>[
      'logo',
      ...settings.reportHeaderOrder,
      'signature',
      'footer',
      ...settings.reportCustomElements.keys,
    ];

    Map<String, double> positionFor(String key, int index) {
      if (settings.reportCustomElements.containsKey(key) || settings.reportElementPositions.containsKey(key)) {
        return settings.reportElementPosition(key);
      }
      if (key == 'logo') return {'left': .06, 'top': .04, 'width': .18, 'height': .11};
      return {'left': .08, 'top': (.04 + ((index + 1) * .055)).clamp(.02, .72).toDouble(), 'width': .84, 'height': .045};
    }

    String valueFor(String key) {
      final custom = settings.reportCustomElements[key];
      if (custom != null) return '${custom['text'] ?? ''}';
      switch (key) {
        case 'company': return settings.reportCompanyName;
        case 'branchName': return settings.reportBranchName;
        case 'phone': return settings.reportPhone.isEmpty ? '' : 'الهاتف: ${settings.reportPhone}';
        case 'email': return settings.reportEmail.isEmpty ? '' : 'البريد الإلكتروني: ${settings.reportEmail}';
        case 'address': return settings.reportAddress.isEmpty ? '' : 'العنوان: ${settings.reportAddress}';
        case 'headerText': return settings.reportHeaderText;
        case 'title': return 'تقرير المهمة';
        case 'employee': return settings.reportShowEmployee ? 'الموظف: أحمد محمد' : '';
        case 'taskBranch': return settings.reportShowBranch ? 'الفرع: الفرع الرئيسي' : '';
        case 'status': return settings.reportShowStatus ? 'الحالة: مكتملة' : '';
        case 'number': return settings.reportShowNumber ? 'رقم التقرير: 0001' : '';
        case 'exportDate': return settings.reportShowExportDate ? 'تاريخ التصدير: ${DateTime.now().toLocal().toString().split('.').first}' : '';
        case 'signature': return settings.reportShowSignature ? 'التوقيع: __________________' : '';
        case 'footer': return settings.reportShowFooter ? settings.reportFooterText : '';
        default: return '';
      }
    }

    pw.Widget textElement(String key, int index) {
      final custom = settings.reportCustomElements[key];
      if (custom?['visible'] == false) return pw.SizedBox();
      final position = positionFor(key, index);
      final layout = settings.reportHeaderLayout(key);
      final size = custom != null
          ? (custom['size'] is num ? (custom['size'] as num).toDouble() : 12.0)
          : (layout['size'] is num ? (layout['size'] as num).toDouble() : 12.0);
      final colorValue = custom?['color'] is num
          ? (custom!['color'] as num).toInt()
          : layout['color'] is num
              ? (layout['color'] as num).toInt()
              : key == 'title'
                  ? settings.reportHeadingColor
                  : settings.reportPrimaryColor;
      final alignValue = custom?['align'] ?? layout['align'];
      final textAlign = alignValue == 'left' ? pw.TextAlign.left : alignValue == 'center' ? pw.TextAlign.center : pw.TextAlign.right;
      final isBold = custom?['bold'] is bool ? custom!['bold'] as bool : layout['bold'] is bool ? layout['bold'] as bool : key == 'company' || key == 'title';
      final value = reportPdfSafeText(valueFor(key)).trim();
      if (value.isEmpty) return pw.SizedBox();
      return pw.Positioned(
        left: (position['left']! * pageWidth).toDouble(),
        top: (position['top']! * pageHeight).toDouble(),
        child: pw.SizedBox(
          width: (position['width']! * pageWidth).toDouble(),
          height: (position['height']! * pageHeight).toDouble(),
          child: pw.Container(
            alignment: alignValue == 'left' ? pw.Alignment.centerLeft : alignValue == 'center' ? pw.Alignment.center : pw.Alignment.centerRight,
            child: pw.Text(value, textDirection: pw.TextDirection.rtl, textAlign: textAlign, style: pw.TextStyle(font: isBold ? boldFontValue : regular, fontSize: size, color: PdfColor.fromInt(colorValue))),
          ),
        ),
      );
    }

    document.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(
          children: [
            pw.Positioned.fill(
              child: pw.Container(
                color: PdfColors.white,
                child: pw.Container(
                  margin: const pw.EdgeInsets.all(18),
                  decoration: pw.BoxDecoration(
                    color: settings.reportHeaderStyle == 'minimal' ? PdfColors.white : PdfColor.fromHex('#EAF4F0'),
                    border: settings.reportHeaderStyle == 'boxed' ? pw.Border.all(color: primary, width: .8) : null,
                  ),
                ),
              ),
            ),
            for (var index = 0; index < keys.length; index++)
              if (keys[index] == 'logo' && logo != null)
                pw.Positioned(
                  left: (positionFor(keys[index], index)['left']! * pageWidth).toDouble(),
                  top: (positionFor(keys[index], index)['top']! * pageHeight).toDouble(),
                  child: pw.SizedBox(
                    width: (positionFor(keys[index], index)['width']! * pageWidth).toDouble(),
                    height: (positionFor(keys[index], index)['height']! * pageHeight).toDouble(),
                    child: pw.Image(logo!, fit: pw.BoxFit.contain),
                  ),
                )
              else if (keys[index] != 'logo')
                textElement(keys[index], index),
            pw.Positioned(
              left: (.06 * pageWidth).toDouble(),
              top: (.56 * pageHeight).toDouble(),
              child: pw.SizedBox(
                width: (.88 * pageWidth).toDouble(),
                height: (.30 * pageHeight).toDouble(),
                child: pw.Table.fromTextArray(
                headers: const ['الوقت', 'المهمة والبيان', 'المخرج المطلوب', 'الحالة'],
                data: const [
                  ['08:00', 'مهمة حالية', 'لا يوجد', 'جديدة'],
                  ['—', 'مهمة استثنائية', 'لا يوجد', 'جديدة'],
                ],
                headerStyle: pw.TextStyle(font: boldFontValue, fontSize: pdfTableCellFontSize, color: primary),
                cellStyle: pw.TextStyle(font: regular, fontSize: pdfTableSmallFontSize),
                headerDecoration: pw.BoxDecoration(color: PdfColor.fromHex('#EAF1EF')),
                border: tableBorder,
                cellAlignment: pw.Alignment.centerRight,
                cellPadding: const pw.EdgeInsets.all(5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return document.save();
  }

  static String _fontAsset(bool bold) {
    final family = switch (appFontFamily.value) {
      'NotoSansArabic' => 'NotoSansArabic',
      'Amiri' => 'Amiri',
      _ => 'Cairo',
    };
    return 'assets/fonts/$family-${bold ? 'Bold' : 'Regular'}.ttf';
  }

  static Future<pw.Font> regularFont() async =>
      pw.Font.ttf(await rootBundle.load(_fontAsset(false)));
  static Future<pw.Font> boldFont() async =>
      pw.Font.ttf(await rootBundle.load(_fontAsset(true)));

  /// الخط العربي المحدد في إعدادات التطبيق، ويستخدم في ملفات PDF.
  static Future<pw.Font> naskhFont() async => regularFont();
  static Future<pw.Font> latinRegularFont() async => regularFont();
  static Future<pw.Font> latinBoldFont() async => boldFont();

  static Future<pw.ThemeData> pdfTheme({pw.Font? base, pw.Font? bold}) async {
    final regular = base ?? await regularFont();
    final arabicBold = bold ?? await ReportPdfTheme.boldFont();
    final latin = await latinRegularFont();
    final latinBold = await latinBoldFont();
    return pw.ThemeData.withFont(base: regular, bold: arabicBold, fontFallback: [latin, latinBold]);
  }
}
