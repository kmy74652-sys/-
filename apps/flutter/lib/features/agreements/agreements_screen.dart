import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/app_shell.dart';
import '../../core/theme.dart';
import '../../shared/report_pdf_theme.dart';

class AgreementsScreen extends StatefulWidget {
  const AgreementsScreen({super.key});
  @override
  State<AgreementsScreen> createState() => _AgreementsScreenState();
}

class _AgreementsScreenState extends State<AgreementsScreen> {
  final _db = Supabase.instance.client;
  bool _busy = true;
  bool _saving = false;
  String? _error;
  String? _notice;
  Map<String, dynamic>? _profile;
  List<Map<String, dynamic>> _rows = [];
  List<Map<String, dynamic>> _members = [];
  final Map<String, TextEditingController> _notes = {};
  final _formKey = GlobalKey<FormState>();
  final _no = TextEditingController();
  final _title = TextEditingController(text: 'اتفاقية عمل موظف');
  final _from = TextEditingController(
    text: DateTime.now().toIso8601String().substring(0, 10),
  );
  final _to = TextEditingController();
  final _duties = TextEditingController();
  final _duration = TextEditingController();
  final _salaryAmount = TextEditingController();
  String _currencyCode = 'YER';
  String _paymentCycle = 'monthly';
  final _workingDays = TextEditingController();
  final _attendanceTime = TextEditingController();
  final _breakTime = TextEditingController();
  final _departureTime = TextEditingController();
  final _custody = TextEditingController();
  final _terminationNotice = TextEditingController();
  final _allowances = TextEditingController();
  final _bonuses = TextEditingController();
  final _annualLeave = TextEditingController();
  final _seasonalTerms = TextEditingController();
  final _additionalConditions = TextEditingController();
  String? _membershipId;
  bool _loadingAgreementNumber = false;
  bool _printingAgreement = false;

  bool _has(String permission) =>
      ((_profile?['permissions'] as List?) ?? []).contains(permission);
  String? _value(Map map, String camel, String snake) =>
      (map[camel] ?? map[snake])?.toString();

  String _currencyName(String code) => switch (code.trim().toUpperCase()) {
    'YER' || 'ر.ي' || 'ريال يمني' => 'ريال يمني',
    'SAR' || 'ر.س' || 'ريال سعودي' => 'ريال سعودي',
    'USD' || '\$' || 'دولار' || 'دولار أمريكي' => 'دولار أمريكي',
    _ => code,
  };

  String _currencyShort(String code) => switch (code.trim().toUpperCase()) {
    'YER' || 'ر.ي' || 'ريال يمني' => 'ر.ي',
    'SAR' || 'ر.س' || 'ريال سعودي' => 'ر.س',
    'USD' || '\$' || 'دولار' || 'دولار أمريكي' => 'USD',
    _ => code,
  };

  String _paymentCycleName(String cycle) => switch (cycle.trim()) {
    'monthly' || 'شهري' || 'شهر' => 'شهرياً',
    'weekly' || 'أسبوعي' || 'أسبوع' => 'أسبوعياً',
    'per_task' || 'مهمة' || 'لكل مهمة' => 'عن كل مهمة',
    _ => cycle,
  };

  String _workScheduleText() {
    final parts = <String>[
      if (_workingDays.text.trim().isNotEmpty)
        'الأيام: ${_workingDays.text.trim()}',
      if (_attendanceTime.text.trim().isNotEmpty)
        'الحضور: ${_attendanceTime.text.trim()}',
      if (_breakTime.text.trim().isNotEmpty)
        'الراحة: ${_breakTime.text.trim()}',
      if (_departureTime.text.trim().isNotEmpty)
        'الانصراف: ${_departureTime.text.trim()}',
    ];
    return parts.join('، ');
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted)
      setState(() {
        _busy = true;
        _error = null;
      });
    try {
      final result = await _db.rpc('mobile_my_profile');
      final root = result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{};
      final p = root['employee'] is Map
          ? Map<String, dynamic>.from(root['employee'])
          : null;
      if (p == null || (p['status']?.toString() != 'active'))
        throw Exception('employee_not_active');
      final org = _value(p, 'institutionId', 'institution_id');
      final memberId = p['id']?.toString();
      if (org == null || memberId == null)
        throw Exception('employee_not_active');
      final rowsResponse = await _db
          .from('employee_agreements')
          .select(
            'id,membership_id,agreement_no,title,status,effective_from,effective_to,current_version_id,current_version_no',
          )
          .eq('organization_id', org)
          .order('updated_at', ascending: false)
          .limit(100);
      final rows = List<Map<String, dynamic>>.from(rowsResponse);
      final ids = rows.map((e) => e['id'].toString()).toList();
      final versionIds = rows
          .map((e) => e['current_version_id'])
          .whereType<String>()
          .toList();
      List<Map<String, dynamic>> versions = [], responses = [], approvals = [];
      if (versionIds.isNotEmpty) {
        versions = List<Map<String, dynamic>>.from(
          await _db
              .from('employee_agreement_versions')
              .select(
                'id,agreement_id,version_no,title,terms,responsibilities,content_hash,status,published_at',
              )
              .inFilter('id', versionIds)
              .limit(100),
        );
      }
      if (ids.isNotEmpty) {
        responses = List<Map<String, dynamic>>.from(
          await _db
              .from('employee_agreement_responses')
              .select('agreement_id,version_id,response,note,responded_at')
              .inFilter('agreement_id', ids)
              .eq('membership_id', memberId)
              .limit(100),
        );
        approvals = List<Map<String, dynamic>>.from(
          await _db
              .from('employee_agreement_approvals')
              .select(
                'agreement_id,version_id,employee_status,manager_status,employee_note,manager_note,employee_approved_at,manager_approved_at',
              )
              .inFilter('agreement_id', ids)
              .limit(100),
        );
      }
      final byVersion = {for (final v in versions) v['id'].toString(): v};
      final responseByVersion = {
        for (final r in responses) r['version_id'].toString(): r,
      };
      final approvalByVersion = {
        for (final a in approvals) a['version_id'].toString(): a,
      };
      for (final row in rows) {
        final v = byVersion[row['current_version_id']];
        row['version'] = v;
        row['response'] = v == null
            ? null
            : responseByVersion[v['id'].toString()];
        row['approval'] = v == null
            ? null
            : approvalByVersion[v['id'].toString()];
      }
      List<Map<String, dynamic>> members = [];
      if ((p['permissions'] as List? ?? []).contains(
        'employee_agreements.manage',
      )) {
        members = List<Map<String, dynamic>>.from(
          await _db
              .from('organization_memberships')
              .select('id,display_name,employee_no')
              .eq('organization_id', org)
              .eq('is_active', true)
              .order('display_name')
              .limit(500),
        );
      }
      if (!mounted) return;
      setState(() {
        _profile = p;
        _rows = rows;
        _members = members;
        if (_membershipId == null ||
            !members.any((m) => m['id'].toString() == _membershipId)) {
          _membershipId = members.isEmpty
              ? null
              : members.first['id'].toString();
        }
      });
      if ((p['permissions'] as List? ?? []).contains(
        'employee_agreements.manage',
      )) {
        _prepareAgreementNumber();
      }
    } catch (e) {
      if (mounted)
        setState(
          () => _error = e.toString().contains('employee_not_active')
              ? 'هذا الحساب غير مرتبط بملف موظف نشط.'
              : 'تعذر تحميل اتفاقيات العمل. تحقق من الصلاحية والاتصال.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _action(String success, Future<void> Function() task) async {
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      await task();
      if (mounted) setState(() => _notice = success);
      await _load();
    } catch (_) {
      if (mounted)
        setState(
          () => _error = 'تعذر تنفيذ العملية. تحقق من الصلاحية والاتصال.',
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _create() async {
    if (!_formKey.currentState!.validate() ||
        _membershipId == null ||
        _profile == null)
      return;
    final responsibilities = _duties.text
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    await _action(
      'تم إنشاء مسودة الاتفاقية. أرسلها للاعتماد ثم انشرها.',
      () async {
        await _db.rpc(
          'create_employee_agreement',
          params: {
            'p_organization_id': _value(
              _profile!,
              'institutionId',
              'institution_id',
            ),
            'p_membership_id': _membershipId,
            'p_agreement_no': _no.text.trim(),
            'p_title': _title.text.trim(),
            'p_terms': {
              'clauses': <String>[],
              'responsibilities': responsibilities,
              'agreement_details': {
                'duration': _duration.text.trim(),
                'salary_amount': _salaryAmount.text.trim(),
                'currency': _currencyCode,
                'payment_cycle': _paymentCycle,
                'working_hours': _workScheduleText(),
                'working_days': _workingDays.text.trim(),
                'attendance_time': _attendanceTime.text.trim(),
                'break_time': _breakTime.text.trim(),
                'departure_time': _departureTime.text.trim(),
                'custody': _custody.text.trim(),
                'termination_notice': _terminationNotice.text.trim(),
                'allowances': _allowances.text.trim(),
                'bonuses': _bonuses.text.trim(),
                'annual_leave': _annualLeave.text.trim(),
                'seasonal_terms': _seasonalTerms.text.trim(),
                'additional_conditions': _additionalConditions.text.trim(),
              },
            },
            'p_effective_from': _from.text.trim(),
            'p_effective_to': _to.text.trim().isEmpty ? null : _to.text.trim(),
          },
        );
        _no.clear();
        _duties.clear();
        _duration.clear();
        _salaryAmount.clear();
        _currencyCode = 'YER';
        _paymentCycle = 'monthly';
        _workingDays.clear();
        _attendanceTime.clear();
        _breakTime.clear();
        _departureTime.clear();
        _custody.clear();
        _terminationNotice.clear();
        _allowances.clear();
        _bonuses.clear();
        _annualLeave.clear();
        _seasonalTerms.clear();
        _additionalConditions.clear();
        _from.text = DateTime.now().toIso8601String().substring(0, 10);
        _to.clear();
      },
    );
  }

  Future<void> _managerDecision(String id, String decision) async {
    final note = _notes.putIfAbsent(id, TextEditingController.new).text;
    await _action(
      decision == 'approved'
          ? 'تم اعتماد الاتفاقية من المدير.'
          : 'تم رفض الاتفاقية من المدير.',
      () async {
        await _db.rpc(
          'approve_employee_agreement',
          params: {
            'p_agreement_id': id,
            'p_decision': decision,
            'p_note': note.isEmpty ? null : note,
          },
        );
      },
    );
  }

  Future<void> _employeeResponse(
    String versionId,
    String decision,
    String id,
  ) async {
    final note = _notes.putIfAbsent(id, TextEditingController.new).text;
    await _action(
      decision == 'accepted'
          ? 'تم قبول الاتفاقية وتسجيل القبول.'
          : 'تم تسجيل رفض الاتفاقية وإبلاغ الإدارة.',
      () async {
        await _db.rpc(
          'respond_employee_agreement',
          params: {
            'p_version_id': versionId,
            'p_response': decision,
            'p_note': note.isEmpty ? null : note,
          },
        );
      },
    );
  }

  String _status(String s) =>
      const {
        'draft': 'مسودة',
        'pending_approval': 'بانتظار اعتماد المالك',
        'published': 'بانتظار قبول الموظف',
        'accepted': 'مقبولة',
        'rejected': 'مرفوضة',
        'superseded': 'مستبدلة',
        'expired': 'منتهية',
        'revoked': 'مسحوبة',
      }[s] ??
      s;
  String _date(dynamic raw) {
    if (raw == null) return 'غير محدد';
    try {
      final d = DateTime.parse(raw.toString());
      return '${d.year}/${d.month}/${d.day}';
    } catch (_) {
      return raw.toString();
    }
  }

  String? _dateFieldValidator(String? value, {String? after}) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return after == null ? 'أدخل التاريخ' : null;
    final parsed = DateTime.tryParse(text);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != text) {
      return 'استخدم الصيغة YYYY-MM-DD';
    }
    if (after != null && text.compareTo(after) < 0) {
      return 'لا يمكن أن يسبق تاريخ النهاية تاريخ البداية';
    }
    return null;
  }

  Future<void> _printAgreement(Map<String, dynamic> agreement) async {
    if (_printingAgreement) return;
    setState(() => _printingAgreement = true);
    try {
      final version = agreement['version'] is Map
          ? Map<String, dynamic>.from(agreement['version'])
          : <String, dynamic>{};
      final rawTerms = version['terms'];
      final terms = rawTerms is Map
          ? Map<String, dynamic>.from(rawTerms)
          : <String, dynamic>{};
      final rawDetails = terms['agreement_details'];
      final details = rawDetails is Map
          ? Map<String, dynamic>.from(rawDetails)
          : <String, dynamic>{};
      String detail(String key, [String fallback = 'غير محدد']) {
        final value = details[key]?.toString().trim() ?? '';
        return value.isEmpty ? fallback : value;
      }
      final scheduleParts = <String>[
        for (final entry in [
          ('working_days', 'الأيام'),
          ('attendance_time', 'الحضور'),
          ('break_time', 'الراحة'),
          ('departure_time', 'الانصراف'),
        ])
          if (detail(entry.$1, '').isNotEmpty)
            '${entry.$2}: ${detail(entry.$1, '')}',
      ];
      final workSchedule = scheduleParts.isEmpty
          ? detail('working_hours', 'وفق جدول العمل المعتمد')
          : scheduleParts.join('، ');
      final currency = _currencyName(detail('currency'));
      final paymentCycle = _paymentCycleName(detail('payment_cycle'));
      var employeeName = _profile == null
          ? ''
          : _value(_profile!, 'displayName', 'display_name') ?? '';
      final memberId = agreement['membership_id']?.toString();
      for (final member in _members) {
        if (member['id']?.toString() == memberId) {
          employeeName = member['display_name']?.toString() ?? employeeName;
          break;
        }
      }
      final rawResponsibilities = terms['responsibilities'] ??
          version['responsibilities'];
      final responsibilities = rawResponsibilities is List
          ? rawResponsibilities
                .map((item) => item.toString().trim())
                .where((item) => item.isNotEmpty)
                .toList()
          : <String>[];
      final arabicFont = await ReportPdfTheme.naskhFont();
      final theme = await ReportPdfTheme.load();
      final pdf = pw.Document(theme: await ReportPdfTheme.pdfTheme());
      final agreementNo = agreement['agreement_no']?.toString() ?? '';
      final agreementTitle =
          version['title']?.toString() ??
          agreement['title']?.toString() ??
          'اتفاقية عمل';
      final effectiveFrom = _pdfDate(agreement['effective_from']);
      final effectiveTo = agreement['effective_to'] == null
          ? null
          : _pdfDate(agreement['effective_to']);
      String ltr(String value) => '\u2066$value\u2069';

      pw.Widget paragraph(String text) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 3),
        child: pw.Text(
          text,
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          style: pw.TextStyle(font: arabicFont, fontSize: 9.5, lineSpacing: 1.5),
        ),
      );
      pw.Widget sectionTitle(String title) => pw.Container(
        alignment: pw.Alignment.centerRight,
        margin: const pw.EdgeInsets.only(top: 4, bottom: 3),
        padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: pw.BoxDecoration(
          color: ReportPdfTheme.officialLightBlue,
          borderRadius: pw.BorderRadius.circular(3),
          border: pw.Border(
            right: pw.BorderSide(color: ReportPdfTheme.officialNavy, width: 2),
          ),
        ),
        child: pw.Text(
          title,
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          style: pw.TextStyle(
            font: arabicFont,
            fontSize: 10,
            fontWeight: pw.FontWeight.bold,
            color: ReportPdfTheme.officialNavy,
          ),
        ),
      );
      pw.Widget section(String title, String body) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [sectionTitle(title), paragraph(body)],
      );
      pw.Widget responsibilityLine(int index, String text) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 2),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Container(
              width: 15,
              alignment: pw.Alignment.topRight,
              child: pw.Text(
                '${index + 1}.',
                textDirection: pw.TextDirection.ltr,
                style: pw.TextStyle(
                  font: arabicFont,
                  fontSize: 9.5,
                  fontWeight: pw.FontWeight.bold,
                  color: ReportPdfTheme.officialNavy,
                ),
              ),
            ),
            pw.SizedBox(width: 4),
            pw.Expanded(
              child: pw.Text(
                text,
                textDirection: pw.TextDirection.rtl,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(font: arabicFont, fontSize: 9.5, lineSpacing: 1.3),
              ),
            ),
          ],
        ),
      );
      pw.Widget signatureBlock(String party, String name) => pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text(
              party,
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                font: arabicFont,
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: ReportPdfTheme.officialNavy,
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Text(
              name,
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(font: arabicFont, fontSize: 9.5),
            ),
            pw.SizedBox(height: 18),
            pw.Container(height: .7, color: ReportPdfTheme.officialBorder),
            pw.SizedBox(height: 3),
            pw.Text(
              'التوقيع والتاريخ',
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(font: arabicFont, fontSize: 8.5),
            ),
          ],
        ),
      );

      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          textDirection: pw.TextDirection.rtl,
          margin: const pw.EdgeInsets.fromLTRB(30, 24, 30, 30),
          header: (_) => theme.taskScreenHeader(
            title: 'اتفاقية عمل',
            titleFontSize: 13,
            titleHorizontalPadding: 11,
            titleVerticalPadding: 7,
            showGoldRules: false,
            blueRuleAtBottom: true,
            arabicFont: arabicFont,
            metadata: [
              ['الموظف', employeeName],
              ['رقم الاتفاقية', ltr(agreementNo)],
              ['تاريخ الطباعة', ltr(_pdfDate(DateTime.now().toIso8601String()))],
            ],
          ),
          footer: (context) => pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            children: [
              pw.Container(height: .7, color: ReportPdfTheme.officialBorder),
              pw.SizedBox(height: 4),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'اتفاقية رقم ${ltr(agreementNo)}',
                    textDirection: pw.TextDirection.rtl,
                    style: pw.TextStyle(font: arabicFont, fontSize: 8),
                  ),
                  pw.Text(
                    'صفحة ${_arabicDigits(context.pageNumber.toString())} من ${_arabicDigits(context.pagesCount.toString())}',
                    textDirection: pw.TextDirection.rtl,
                    style: pw.TextStyle(font: arabicFont, fontSize: 8),
                  ),
                ],
              ),
            ],
          ),
          build: (_) => [
            paragraph(
              'أُبرمت هذه الاتفاقية بين إدارة المنشأة بصفتها الطرف الأول، والموظف ${employeeName.isEmpty ? 'الموضح اسمه في بيانات الاتفاقية' : employeeName} بصفته الطرف الثاني، للعمل وفق الشروط الآتية:',
            ),
            sectionTitle('أولاً: المسمى الوظيفي والمهام'),
            paragraph('المسمى الوظيفي: $agreementTitle.'),
            if (responsibilities.isEmpty)
              paragraph('ينفذ الطرف الثاني المهام التي تكلفه بها الإدارة ضمن طبيعة عمله.')
            else
              for (var index = 0; index < responsibilities.length; index++)
                responsibilityLine(index, responsibilities[index]),
            sectionTitle('ثانياً: مدة الاتفاقية'),
            paragraph(
              'تسري الاتفاقية اعتباراً من ${ltr(effectiveFrom)}${effectiveTo == null ? '' : ' وحتى ${ltr(effectiveTo)}'}، والمدة المتفق عليها: ${detail('duration', 'غير محددة')}. ولا تجدد إلا بموافقة الطرفين وفق الإجراءات المعتمدة.',
            ),
            section('ثالثاً: أيام وأوقات العمل',
                'أيام وأوقات العمل المتفق عليها: $workSchedule. ويلتزم الطرف الثاني بالحضور والانصراف وفق الجدول والتعليمات الرسمية المعتمدة من الإدارة.'),
            section('رابعاً: الأجر والبدلات والمكافآت',
                'يستحق الطرف الثاني أجراً أساسياً قدره ${ltr(detail('salary_amount'))} $currency، ويصرف $paymentCycle. البدلات والمزايا: ${detail('allowances', 'لا توجد بدلات محددة')}. المكافآت والحوافز: ${detail('bonuses', 'وفق سياسة المنشأة إن وجدت')}.'),
            section('خامساً: الإجازة السنوية والمواسم',
                'الإجازة السنوية واستحقاقها: ${detail('annual_leave', 'وفق الأنظمة والسياسات المعتمدة')}. أحكام العمل في المواسم والعطل: ${detail('seasonal_terms', 'وفق جدول العمل والأنظمة المعتمدة')}.'),
            section('سادساً: السرية وأمن المعلومات',
                'يتعهد الطرف الثاني بالمحافظة على سرية معلومات المنشأة والعملاء والبيانات التي يطلع عليها بحكم عمله، وعدم إفشائها أو استخدامها لغير أغراض العمل أثناء سريان الاتفاقية وبعد انتهائها.'),
            section('سابعاً: العهد والأدوات',
                'العهد والأدوات المسلّمة للطرف الثاني: ${detail('custody', 'لا توجد عهد مسلّمة')}. ويلتزم بالمحافظة عليها وإعادتها عند الطلب أو عند انتهاء العلاقة، مع مراعاة الاستهلاك المعتاد.'),
            section('ثامناً: الإنهاء والإخطار',
                'يجوز لأي من الطرفين إنهاء الاتفاقية وفق الأنظمة والإجراءات المعمول بها، مع إخطار الطرف الآخر قبل مدة ${detail('termination_notice', 'وفق الأنظمة المعمول بها')}، ما لم تقتضِ الأنظمة خلاف ذلك.'),
            section('تاسعاً: الشروط الإضافية والأحكام العامة',
                '${detail('additional_conditions', 'يخضع الطرف الثاني للوائح والسياسات والتعليمات الداخلية المعتمدة لدى الطرف الأول.')}. وتعد بيانات هذه الاتفاقية ومرفقاتها جزءاً مكملاً لها، ويُرجع في كل ما لم يرد فيه نص إلى الأنظمة النافذة.'),
            pw.SizedBox(height: 8),
            pw.Container(
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: ReportPdfTheme.officialBorder, width: .7),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  signatureBlock('الطرف الثاني: الموظف', employeeName),
                  pw.SizedBox(width: 18),
                  pw.Container(width: .7, height: 63, color: ReportPdfTheme.officialBorder),
                  pw.SizedBox(width: 18),
                  signatureBlock('الطرف الأول: الإدارة', 'ممثل المنشأة'),
                ],
              ),
            ),
          ],
        ),
      );
      await Printing.layoutPdf(
        name: 'agreement-${agreementNo.isEmpty ? agreement['id'] : agreementNo}.pdf',
        onLayout: (_) async => pdf.save(),
      );
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذرت طباعة الاتفاقية.');
    } finally {
      if (mounted) setState(() => _printingAgreement = false);
    }
  }

  String _pdfDate(Object? value) {
    if (value == null) return 'غير محدد';
    try {
      final date = DateTime.parse(value.toString());
      return '${date.year.toString().padLeft(4, '0')}-'
          '${date.month.toString().padLeft(2, '0')}-'
          '${date.day.toString().padLeft(2, '0')}';
    } catch (_) {
      return value.toString();
    }
  }

  String _arabicDigits(String value) => value.replaceAllMapped(
    RegExp(r'[0-9]'),
    (match) => '٠١٢٣٤٥٦٧٨٩'[int.parse(match.group(0)!)],
  );

  Future<String> _nextAgreementNumber() async {
    final organizationId = _value(
      _profile!,
      'institutionId',
      'institution_id',
    );
    final used = <int>{};
    const pageSize = 500;
    var offset = 0;
    while (true) {
      final page = await _db
          .from('employee_agreements')
          .select('agreement_no')
          .eq('organization_id', organizationId!)
          .order('agreement_no')
          .range(offset, offset + pageSize - 1);
      for (final row in page) {
        final value = int.tryParse(row['agreement_no']?.toString() ?? '');
        if (value != null && value > 0) used.add(value);
      }
      if (page.length < pageSize) break;
      offset += pageSize;
    }
    var next = 1;
    while (used.contains(next)) {
      next++;
    }
    return next.toString().padLeft(2, '0');
  }

  Future<void> _prepareAgreementNumber() async {
    if (_loadingAgreementNumber || _profile == null) return;
    setState(() {
      _loadingAgreementNumber = true;
      _error = null;
    });
    try {
      final number = await _nextAgreementNumber();
      if (!mounted) return;
      setState(() => _no.text = number);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'تعذر إنشاء رقم الاتفاقية تلقائيًا. حاول مرة أخرى.',
        );
      }
    } finally {
      if (mounted) setState(() => _loadingAgreementNumber = false);
    }
  }

  Future<void> _pickDate(
    TextEditingController controller, {
    DateTime? earliest,
  }) async {
    final parsed = DateTime.tryParse(controller.text);
    final today = DateTime.now();
    final initial =
        earliest != null && parsed != null && parsed.isBefore(earliest)
        ? earliest
        : parsed ??
              (earliest != null && today.isBefore(earliest) ? earliest : today);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: earliest ?? DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'اختر التاريخ',
      cancelText: 'إلغاء',
      confirmText: 'تأكيد',
    );
    if (picked == null || !mounted) return;
    setState(() {
      controller.text =
          '${picked.year}-${picked.month.toString().padLeft(2, '0')}-'
          '${picked.day.toString().padLeft(2, '0')}';
    });
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: AppShell(
      title: 'اتفاقيات الموظفين',
      subtitle: 'العقود والاتفاقيات والردود',
      child: RefreshIndicator(
        onRefresh: _load,
        child: _busy
              ? ListView(
                  children: [
                    SizedBox(height: 220),
                    Center(child: CircularProgressIndicator()),
                  ],
                )
              : ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (_error != null) _message(_error!, Colors.red),
                  if (_notice != null) _message(_notice!, Colors.green),
                  if (_has('employee_agreements.manage'))
                    _createForm(),
                  if (_rows.where((e) => e['status'] != 'superseded').isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(18),
                        child: Text(
                          'لا توجد اتفاقية عمل',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ..._rows
                      .where((e) => e['status'] != 'superseded')
                      .map(_agreementCard),
                ],
              ),
      ),
    ),
  );

  Widget _message(String text, Color color) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(
      text,
      textAlign: TextAlign.right,
      style: TextStyle(color: color),
    ),
  );
  Widget _createForm() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Form(
        key: _formKey,
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: DropdownButtonFormField<String>(
                    value: _membershipId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'الموظف'),
                    items: _members
                        .map(
                          (m) => DropdownMenuItem(
                            value: m['id'].toString(),
                            child: Text(
                              '${m['display_name']}${m['employee_no'] == null ? '' : ' · ${m['employee_no']}'}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setState(() => _membershipId = v),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: _field(
                    _no,
                    'الرقم',
                    required: true,
                    minLength: 2,
                    readOnly: true,
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
            _field(_title, 'عنوان الاتفاقية', required: true),
            Row(
              children: [
                Expanded(
                  child: _dateField(
                    _from,
                    'تاريخ السريان',
                    required: true,
                    validator: (v) => _dateFieldValidator(v),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _dateField(
                    _to,
                    'تاريخ نهاية السريان',
                    validator: (v) =>
                        _dateFieldValidator(v, after: _from.text),
                    earliest: DateTime.tryParse(_from.text),
                  ),
                ),
              ],
            ),
            _field(
              _duties,
              'المهام والمسؤوليات (كل مهمة في سطر)',
              maxLines: 3,
            ),
            _field(_duration, 'المدة والتجديد', maxLines: 2),
            Row(
              children: [
                Expanded(flex: 2,
                  child: _field(
                    _salaryAmount,
                    'الراتب',
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _currencyCode,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'العملة',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 9, vertical: 11),
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'YER', child: Text('ر.ي')),
                      DropdownMenuItem(value: 'SAR', child: Text('ر.س')),
                      DropdownMenuItem(value: 'USD', child: Text('USD')),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _currencyCode = value);
                    },
                  ),
                ),
              ],
            ),
            DropdownButtonFormField<String>(
              value: _paymentCycle,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'الصرف',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'monthly', child: Text('شهري')),
                DropdownMenuItem(value: 'weekly', child: Text('أسبوعي')),
                DropdownMenuItem(value: 'per_task', child: Text('للمهمة')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _paymentCycle = value);
              },
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(child: _compactField(_workingDays, 'الأيام', 'أحد-خميس')),
                const SizedBox(width: 5),
                Expanded(child: _compactField(_attendanceTime, 'حضور', '08:00')),
                const SizedBox(width: 5),
                Expanded(child: _compactField(_breakTime, 'راحة', '12:00')),
                const SizedBox(width: 5),
                Expanded(child: _compactField(_departureTime, 'انصراف', '16:00')),
              ],
            ),
            _field(_allowances, 'البدلات والمزايا', maxLines: 2),
            _field(_bonuses, 'المكافآت والحوافز', maxLines: 2),
            _field(_annualLeave, 'الإجازة السنوية', maxLines: 2),
            _field(_seasonalTerms, 'العمل في المواسم والعطل', maxLines: 2),
            _field(_custody, 'العهد والأدوات المسلّمة', maxLines: 2),
            _field(_terminationNotice, 'الإخطار بالإنهاء'),
            _field(_additionalConditions, 'شروط إضافية متفق عليها', maxLines: 2),
            FilledButton(
              onPressed: _saving || _loadingAgreementNumber ? null : _create,
              child: const Text('حفظ كمسودة'),
            ),
          ],
        ),
    ),
  );
  Widget _field(
    TextEditingController c,
    String label, {
    bool required = false,
    int minLength = 2,
    int maxLines = 1,
    bool readOnly = false,
    TextAlign textAlign = TextAlign.right,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: TextFormField(
      controller: c,
      maxLines: maxLines,
      readOnly: readOnly,
      textAlign: textAlign,
      keyboardType: keyboardType,
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        labelStyle: const TextStyle(fontSize: 12),
        border: const OutlineInputBorder(),
      ),
      validator:
          validator ??
          (s) => required && (s == null || s.trim().length < minLength)
              ? 'أدخل بيانات صحيحة'
              : null,
    ),
  );

  Widget _compactField(
    TextEditingController controller,
    String label,
    String hint,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: TextFormField(
      controller: controller,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 11),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 5, vertical: 11),
        labelStyle: const TextStyle(fontSize: 10),
        hintStyle: const TextStyle(fontSize: 9),
        border: const OutlineInputBorder(),
      ),
    ),
  );

  Widget _dateField(
    TextEditingController controller,
    String label, {
    bool required = false,
    DateTime? earliest,
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: TextFormField(
      controller: controller,
      readOnly: true,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 14),
      onTap: () => _pickDate(
        controller,
        earliest: earliest,
      ),
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 10),
        border: const OutlineInputBorder(),
        labelStyle: const TextStyle(fontSize: 12),
        suffixIcon: IconButton(
          tooltip: 'اختيار التاريخ',
          onPressed: () => _pickDate(
            controller,
            earliest: earliest,
          ),
          icon: const Icon(Icons.calendar_month_outlined),
        ),
      ),
      validator: validator ??
          (value) => required && (value == null || value.trim().isEmpty)
              ? 'أدخل التاريخ'
              : null,
    ),
  );

  Widget _agreementCard(Map<String, dynamic> a) {
    final id = a['id'].toString(), status = a['status'].toString();
    final version = a['version'] is Map
        ? Map<String, dynamic>.from(a['version'])
        : null;
    final approval = a['approval'] is Map
        ? Map<String, dynamic>.from(a['approval'])
        : null;
    final own = a['membership_id']?.toString() == _profile?['id']?.toString();
    final terms = version?['terms'] is Map
        ? Map<String, dynamic>.from(version!['terms'])
        : <String, dynamic>{};
    final clauses = terms['clauses'] is List
        ? (terms['clauses'] as List).map((e) => e.toString()).toList()
        : <String>[];
    final duties = version?['responsibilities'] is List
        ? (version!['responsibilities'] as List)
              .map((e) => e.toString())
              .toList()
        : <String>[];
    final agreementDetails = terms['agreement_details'] is Map
        ? Map<String, dynamic>.from(terms['agreement_details'])
        : <String, dynamic>{};
    const agreementDetailLabels = {
      'duration': 'مدة الاتفاقية',
      'salary_amount': 'مبلغ الراتب',
      'currency': 'العملة',
      'payment_cycle': 'دورية الصرف',
      'working_hours': 'أوقات الدوام',
      'working_days': 'أيام العمل',
      'attendance_time': 'وقت الحضور',
      'break_time': 'وقت الراحة',
      'departure_time': 'وقت الانصراف',
      'custody': 'العهد والأدوات',
      'termination_notice': 'مدة الإخطار بالإنهاء المسبق',
      'allowances': 'البدلات والمزايا',
      'bonuses': 'المكافآت والحوافز',
      'annual_leave': 'الإجازة السنوية',
      'seasonal_terms': 'العمل في المواسم والعطل',
      'additional_conditions': 'الشروط الإضافية',
    };
    final hasStructuredSchedule = const [
      'working_days',
      'attendance_time',
      'break_time',
      'departure_time',
    ].any((key) => agreementDetails[key]?.toString().trim().isNotEmpty ?? false);
    final visibleAgreementDetails = agreementDetailLabels.entries
        .where(
          (entry) =>
              !(entry.key == 'working_hours' && hasStructuredSchedule) &&
              (agreementDetails[entry.key]?.toString().trim().isNotEmpty ??
                  false),
        )
        .toList();
    String displayAgreementDetail(String key, Object? value) => switch (key) {
      'currency' => _currencyShort(value?.toString() ?? ''),
      'payment_cycle' => _paymentCycleName(value?.toString() ?? ''),
      _ => value?.toString() ?? '',
    };
    final note = _notes.putIfAbsent(id, TextEditingController.new);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              a['title']?.toString() ?? 'اتفاقية',
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppColors.navy,
              ),
            ),
            Text(
              'الحالة: ${_status(status)} · رقم الاتفاقية: ${a['agreement_no']} · الإصدار ${a['current_version_no']}',
              textAlign: TextAlign.right,
            ),
            Text(
              'سارية من ${_date(a['effective_from'])}${a['effective_to'] == null ? '' : ' إلى ${_date(a['effective_to'])}'}',
              textAlign: TextAlign.right,
            ),
            if (version != null)
              OutlinedButton.icon(
                onPressed: _printingAgreement ? null : () => _printAgreement(a),
                icon: const Icon(Icons.print_outlined),
                label: Text(_printingAgreement ? 'جارٍ تجهيز الاتفاقية' : 'طباعة الاتفاقية'),
              ),
            if (version != null) ...[
              if (duties.isNotEmpty)
                const Text(
                  'المهام والمسؤوليات',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ...duties.asMap().entries.map(
                (e) => Text(
                  '${e.key + 1}. ${e.value}',
                  textAlign: TextAlign.right,
                ),
              ),
              if (visibleAgreementDetails.isNotEmpty) ...[
                const Text(
                  'بيانات وشروط العمل',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                ...visibleAgreementDetails.map(
                  (entry) => Text(
                  '${entry.value}: ${displayAgreementDetail(entry.key, agreementDetails[entry.key])}',
                    textAlign: TextAlign.right,
                  ),
                ),
              ],
              if (clauses.isNotEmpty) ...[
                const Text(
                  'بنود وشروط الاتفاقية',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                ...clauses.asMap().entries.map(
                  (e) => Text(
                    '${e.key + 1}. ${e.value}',
                    textAlign: TextAlign.right,
                  ),
                ),
              ] else if (visibleAgreementDetails.isEmpty)
                const Text('لا توجد بنود معروضة.'),
            ],
            if (approval != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'اعتماد الموظف: ${_status(approval['employee_status']?.toString() ?? 'pending')} · اعتماد المدير: ${_status(approval['manager_status']?.toString() ?? 'pending')}',
                    textAlign: TextAlign.right,
                  ),
                  if (approval['employee_note'] != null)
                    Text(
                      'ملاحظة الموظف: ${approval['employee_note']}',
                      textAlign: TextAlign.right,
                    ),
                  if (approval['manager_note'] != null)
                    Text(
                      'ملاحظة المدير: ${approval['manager_note']}',
                      textAlign: TextAlign.right,
                    ),
                  if (approval['employee_approved_at'] != null)
                    Text(
                      'وقت قرار الموظف: ${_date(approval['employee_approved_at'])}',
                      textAlign: TextAlign.right,
                    ),
                  if (approval['manager_approved_at'] != null)
                    Text(
                      'وقت قرار المدير: ${_date(approval['manager_approved_at'])}',
                      textAlign: TextAlign.right,
                    ),
                ],
              ),
            if (own &&
                status == 'published' &&
                version != null &&
                approval?['employee_status'] == 'pending') ...[
              _field(note, 'ملاحظة اختيارية عند الرفض'),
              FilledButton(
                onPressed: _saving
                    ? null
                    : () => _employeeResponse(
                        version['id'].toString(),
                        'accepted',
                        id,
                      ),
                child: const Text('أوافق على الاتفاقية'),
              ),
              OutlinedButton(
                onPressed: _saving
                    ? null
                    : () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (c) => AlertDialog(
                            title: const Text('رفض الاتفاقية'),
                            content: const Text(
                              'سيتم تسجيل رفضك مع الملاحظة المدخلة. هل تريد المتابعة؟',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(c, false),
                                child: const Text('إلغاء'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(c, true),
                                child: const Text('تأكيد الرفض'),
                              ),
                            ],
                          ),
                        );
                        if (ok == true)
                          await _employeeResponse(
                            version['id'].toString(),
                            'rejected',
                            id,
                          );
                      },
                child: const Text('رفض مع ملاحظة'),
              ),
            ],
            if (_has('employee_agreements.manage') && status == 'draft')
              OutlinedButton(
                onPressed: _saving
                    ? null
                    : () => _action('تم إرسال الاتفاقية للاعتماد.', () async {
                        await _db.rpc(
                          'submit_employee_agreement_for_approval',
                          params: {'p_agreement_id': id},
                        );
                      }),
                child: const Text('إرسال للاعتماد'),
              ),
            if (_has('employee_agreements.publish') &&
                status == 'pending_approval')
              FilledButton(
                onPressed: _saving
                    ? null
                    : () => _action('تم نشر الاتفاقية للموظف.', () async {
                        await _db.rpc(
                          'publish_employee_agreement',
                          params: {'p_agreement_id': id},
                        );
                      }),
                child: const Text('نشر الاتفاقية'),
              ),
            if (_has('employee_agreements.approve') &&
                status == 'published' &&
                approval?['manager_status'] == 'pending') ...[
              _field(note, 'ملاحظة اعتماد المدير (اختياري)'),
              FilledButton(
                onPressed: _saving
                    ? null
                    : () => _managerDecision(id, 'approved'),
                child: const Text('اعتماد المدير'),
              ),
              OutlinedButton(
                onPressed: _saving
                    ? null
                    : () => _managerDecision(id, 'rejected'),
                child: const Text('رفض الاتفاقية'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    for (final c in _notes.values) {
      c.dispose();
    }
    _no.dispose();
    _title.dispose();
    _from.dispose();
    _to.dispose();
    _duties.dispose();
    _duration.dispose();
    _salaryAmount.dispose();
    _workingDays.dispose();
    _attendanceTime.dispose();
    _breakTime.dispose();
    _departureTime.dispose();
    _custody.dispose();
    _terminationNotice.dispose();
    _allowances.dispose();
    _bonuses.dispose();
    _annualLeave.dispose();
    _seasonalTerms.dispose();
    _additionalConditions.dispose();
    super.dispose();
  }
}
