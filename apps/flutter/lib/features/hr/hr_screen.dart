import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/app_shell.dart';
import '../../shared/form_widgets.dart';
import '../../shared/report_pdf_theme.dart';
import '../../shared/ui_labels.dart';
import '../../shared/user_error_messages.dart';
import '../../core/theme.dart';

class HrScreen extends StatefulWidget {
  const HrScreen({super.key});
  @override
  State<HrScreen> createState() => _HrScreenState();
}

class _HrScreenState extends State<HrScreen> {
  final _client = Supabase.instance.client;
  bool _loading = true, _busy = false, _canManage = false;
  String? _error, _notice, _organizationId;
  List<Map<String, dynamic>> _members = [],
      _contracts = [],
      _schedules = [],
      _attendance = [],
      _periods = [];
  String? _agreementMemberId, _attendanceMemberId;
  final Map<String, TextEditingController> _c = {};
  TextEditingController field(String key, String initial) =>
      _c.putIfAbsent(key, () => TextEditingController(text: initial));

  @override
  void initState() {
    super.initState();
    for (final e in {
      'contractNo': '',
      'contractType': 'عقد عمل',
      'startDate': DateTime.now().toIso8601String().substring(0, 10),
      'endDate': '',
      'salary': '',
      'salaryCurrency': 'YER',
      'duties': '',
      'scheduleName': 'الدوام الأساسي',
      'startTime': '08:00',
      'endTime': '17:00',
      'breakMinutes': '60',
      'workDate': DateTime.now().toIso8601String().substring(0, 10),
      'attendanceStatus': 'present',
      'checkIn': '08:00',
      'checkOut': '17:00',
      'attendanceNote': '',
      'payrollNote': '',
      'periodStart': '${DateTime.now().toIso8601String().substring(0, 7)}-01',
      'periodEnd': DateTime.now().toIso8601String().substring(0, 10),
      'additions': '0',
      'deductions': '0',
    }.entries) {
      field(e.key, e.value);
    }
    _load();
  }

  @override
  void dispose() {
    for (final item in _c.values) {
      item.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted)
      setState(() {
        _loading = true;
        _error = null;
      });
    try {
      final result = await _client.rpc('mobile_my_profile');
      final root = result is Map ? result : const <dynamic, dynamic>{};
      final employee = root['employee'];
      if (employee is! Map)
        throw Exception(
          'الحساب غير مرتبط بملف موظف نشط. تواصل مع مسؤول النظام.',
        );
      final org = employee['institutionId'] ?? employee['institution_id'];
      if (org == null || org.toString().isEmpty)
        throw Exception('ملف الموظف لا يتضمن المؤسسة.');
      final permissions = employee['permissions'];
      _organizationId = org.toString();
      _canManage =
          permissions is List &&
          permissions.map((e) => e.toString()).contains('employee_hr.manage');
      final results = await Future.wait([
        _client
            .from('organization_memberships')
            .select('id,display_name,employee_no')
            .eq('organization_id', _organizationId!)
            .eq('is_active', true)
            .order('display_name')
            .limit(500),
        _client
            .from('employee_contracts')
            .select(
              'id,membership_id,contract_no,contract_type,status,start_date,end_date,base_salary,salary_currency,pay_frequency,duties',
            )
            .eq('organization_id', _organizationId!)
            .order('start_date', ascending: false)
            .limit(100),
        _client
            .from('employee_work_schedules')
            .select(
              'id,membership_id,name,timezone,work_days,start_time,end_time,break_minutes,effective_from,effective_to,is_active',
            )
            .eq('organization_id', _organizationId!)
            .order('effective_from', ascending: false)
            .limit(100),
        _client
            .from('employee_attendance_records')
            .select(
              'id,membership_id,work_date,status,check_in_at,check_out_at,note',
            )
            .eq('organization_id', _organizationId!)
            .order('work_date', ascending: false)
            .limit(100),
        _client
            .from('employee_payroll_periods')
            .select('id,period_start,period_end,status')
            .eq('organization_id', _organizationId!)
            .order('period_start', ascending: false)
            .limit(50),
      ]);
      _members = _mapRows(results[0]);
      _contracts = _mapRows(results[1]);
      _schedules = _mapRows(results[2]);
      _attendance = _mapRows(results[3]);
      _periods = _mapRows(results[4]);
      final ids = _periods.map((p) => p['id'].toString()).toList();
      if (ids.isNotEmpty) {
        final entries = await _client
            .from('employee_payroll_entries')
            .select(
              'period_id,membership_id,base_amount,additions,deductions,net_amount,currency',
            )
            .inFilter('period_id', ids)
            .limit(500);
        for (final p in _periods) {
          p['entries'] = _mapRows(entries)
              .where((e) => e['period_id'] == p['id'])
              .toList();
        }
      } else {
        for (final p in _periods) {
          p['entries'] = [];
        }
      }
      final memberIds = _members.map((m) => m['id'].toString()).toSet();
      final defaultMemberId = _members.isEmpty
          ? null
          : _members.first['id'].toString();
      if (!memberIds.contains(_agreementMemberId))
        _agreementMemberId = defaultMemberId;
      if (!memberIds.contains(_attendanceMemberId))
        _attendanceMemberId = defaultMemberId;
    } catch (e) {
      _error = userErrorMessage(e, fallback: 'تعذر تحميل بيانات الموارد البشرية. تحقق من الاتصال والصلاحيات.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> _mapRows(dynamic value) =>
      (value as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  String _value(dynamic value) =>
      value == null || value.toString().isEmpty ? '—' : value.toString();
  String _statusLabel(dynamic value) {
    final status = _value(value);
    return const {
          'processing': 'قيد المعالجة',
          'paid': 'مدفوعة',
          'closed': 'مغلقة',
          'suspended': 'معلّقة',
        }[status] ??
        uiStatusLabel(status);
  }
  String _memberName(dynamic id) {
    for (final m in _members) {
      if (m['id'] == id) return _value(m['display_name']);
    }
    return 'موظف غير محدد';
  }

  String _text(String key) => _c[key]!.text.trim();
  double? _number(String key) {
    final v = _text(key);
    return v.isEmpty ? null : double.tryParse(v);
  }

  bool _validDate(String s) {
    final d = DateTime.tryParse(s);
    return d != null && d.toIso8601String().substring(0, 10) == s;
  }

  Future<void> _run(String success, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await action();
      if (mounted) {
        setState(() => _notice = success);
      }
      await _load();
    } catch (e) {
      if (mounted)
        setState(() => _error = userErrorMessage(e, fallback: 'تعذر تنفيذ العملية. تحقق من البيانات والصلاحيات ثم حاول مرة أخرى.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _storedContractType(String value) =>
      value.trim() == 'عقد عمل' ? 'employment' : value.trim();

  String _contractTypeLabel(dynamic value) {
    final type = _value(value);
    return type == 'employment' ? 'عقد عمل' : type;
  }

  Future<String> _ensurePayrollPeriod(String start, String end) async {
    Future<String?> findPeriod() async {
      final row = await _client
          .from('employee_payroll_periods')
          .select('id')
          .eq('organization_id', _organizationId!)
          .eq('period_start', start)
          .eq('period_end', end)
          .maybeSingle();
      if (row == null) return null;
      final id = row['id'];
      return id == null ? null : id.toString();
    }

    final existing = await findPeriod();
    if (existing != null) return existing;
    try {
      final created = await _client.rpc(
        'create_employee_payroll_period',
        params: {
          'p_organization_id': _organizationId,
          'p_period_start': start,
          'p_period_end': end,
        },
      );
      if (created == null || created.toString().isEmpty) {
        throw Exception('تعذر الحصول على معرّف فترة الرواتب.');
      }
      return created.toString();
    } catch (_) {
      // In case another request created the same unique period concurrently.
      final concurrent = await findPeriod();
      if (concurrent != null) return concurrent;
      rethrow;
    }
  }

  Future<void> _saveAgreement() async {
    final id = _agreementMemberId;
    final start = _text('startDate'), end = _text('endDate');
    final periodStart = _text('periodStart'), periodEnd = _text('periodEnd');
    final salary = _number('salary');
    final additions = _number('additions'), deductions = _number('deductions');
    final breakMinutes = int.tryParse(_text('breakMinutes'));
    final startMinutes = _timeMinutes(_text('startTime'));
    final endMinutes = _timeMinutes(_text('endTime'));
    if (id == null ||
        _text('contractNo').isEmpty ||
        !_validDate(start) ||
        (end.isNotEmpty && (!_validDate(end) || end.compareTo(start) < 0)) ||
        !_validDate(periodStart) ||
        !_validDate(periodEnd) ||
        periodStart.compareTo(periodEnd) > 0 ||
        salary == null ||
        salary < 0 ||
        additions == null ||
        additions < 0 ||
        deductions == null ||
        deductions < 0 ||
        _text('scheduleName').isEmpty ||
        breakMinutes == null ||
        breakMinutes < 0 ||
        breakMinutes > 720 ||
        startMinutes == null ||
        endMinutes == null ||
        endMinutes <= startMinutes) {
      setState(
        () => _error =
            'تحقق من الموظف ورقم العقد وتواريخ الاتفاقية وفترة الراتب والمبلغ وبيانات الدوام.',
      );
      return;
    }
    if (_busy) return;
    final completed = <String>[];
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _client.rpc(
        'create_employee_contract',
        params: {
          'p_organization_id': _organizationId,
          'p_membership_id': id,
          'p_contract_no': _text('contractNo'),
          'p_contract_type': _storedContractType(_text('contractType')),
          'p_start_date': start,
          'p_end_date': end.isEmpty ? null : end,
          'p_base_salary': salary,
          'p_currency': _text('salaryCurrency'),
          'p_pay_frequency': 'monthly',
          'p_duties': _text('duties')
              .split('\n')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList(),
        },
      );
      completed.add('العقد');
      await _client.rpc(
        'create_employee_work_schedule',
        params: {
          'p_organization_id': _organizationId,
          'p_membership_id': id,
          'p_name': _text('scheduleName'),
          'p_timezone': 'Asia/Aden',
          'p_work_days': [6, 0, 1, 2, 3, 4],
          'p_start_time': _text('startTime'),
          'p_end_time': _text('endTime'),
          'p_break_minutes': breakMinutes,
          'p_effective_from': start,
          'p_effective_to': end.isEmpty ? null : end,
        },
      );
      completed.add('الدوام');
      final periodId = await _ensurePayrollPeriod(periodStart, periodEnd);
      completed.add('فترة الرواتب');
      await _client.rpc(
        'upsert_employee_payroll_entry',
        params: {
          'p_organization_id': _organizationId,
          'p_period_id': periodId,
          'p_membership_id': id,
          'p_base_amount': salary,
          'p_additions': additions,
          'p_deductions': deductions,
          'p_currency': _text('salaryCurrency'),
          'p_note': _text('payrollNote'),
        },
      );
      completed.add('قيد الراتب');
      if (mounted) {
        setState(() => _notice = 'تم حفظ اتفاقية العمل وبياناتها بنجاح.');
      }
      await _load();
    } catch (e) {
      final reason = userErrorMessage(
        e,
        fallback: 'تعذر إكمال حفظ اتفاقية العمل. تحقق من البيانات والصلاحيات.',
      );
      if (mounted) {
        setState(() {
          _error = completed.isEmpty
              ? reason
              : 'تعذر إكمال الحفظ. تم حفظ ${completed.join('، ')} بالفعل؛ راجع السجلات قبل إعادة المحاولة لتجنب تكرارها.\n$reason';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportAgreementPdf({required bool print}) async {
    final memberId = _agreementMemberId;
    if (memberId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر موظفًا قبل طباعة الاتفاقية أو مشاركتها.')),
      );
      return;
    }
    try {
      final reportTheme = await ReportPdfTheme.load();
      final arabicFont = await ReportPdfTheme.naskhFont();
      final document = pw.Document(theme: await ReportPdfTheme.pdfTheme());
      final savedContracts = _contracts
          .where((row) => row['membership_id']?.toString() == memberId)
          .toList();
      final savedSchedules = _schedules
          .where((row) => row['membership_id']?.toString() == memberId)
          .toList();
      Map<String, dynamic>? savedPayrollPeriod;
      Map<String, dynamic>? savedPayrollEntry;
      for (final period in _periods) {
        final entries = period['entries'];
        if (entries is! List) continue;
        for (final entry in entries) {
          if (entry is Map && entry['membership_id']?.toString() == memberId) {
            savedPayrollPeriod = period;
            savedPayrollEntry = Map<String, dynamic>.from(entry);
            break;
          }
        }
        if (savedPayrollEntry != null) break;
      }
      final useDraft = _text('contractNo').isNotEmpty;
      final savedContract = savedContracts.isEmpty ? null : savedContracts.first;
      final savedSchedule = savedSchedules.isEmpty ? null : savedSchedules.first;
      String value(String key, [dynamic saved]) {
        final draft = useDraft ? _text(key) : '';
        final text = draft.isNotEmpty ? draft : (saved?.toString() ?? '');
        return text.isEmpty ? '—' : reportPdfSafeText(text);
      }

      String timeValue(String key, dynamic saved) {
        final text = value(key, saved);
        return text.length > 5 ? text.substring(0, 5) : text;
      }

      String dutiesValue() {
        if (useDraft) return value('duties');
        final saved = savedContract?['duties'];
        if (saved is List) {
          final duties = saved.map((item) => item.toString().trim()).where((item) => item.isNotEmpty).toList();
          return duties.isEmpty ? '—' : reportPdfSafeText(duties.join('\n'));
        }
        return value('duties', saved);
      }

      pw.Widget cell(String text, {bool label = false}) => pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        decoration: label ? reportTheme.tableHeaderDecoration : null,
        child: pw.Text(
          reportPdfSafeText(text),
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          style: pw.TextStyle(
            font: arabicFont,
            fontSize: 9.5,
            fontWeight: label ? pw.FontWeight.bold : pw.FontWeight.normal,
            color: PdfColor.fromHex('#17344D'),
          ),
        ),
      );

      pw.Widget section(String title, List<List<String>> rows) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          reportTheme.sectionHeader(title),
          pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Table(
              border: reportTheme.tableBorder,
              columnWidths: const {
                0: pw.FlexColumnWidth(2.9),
                1: pw.FlexColumnWidth(1.1),
              },
              children: rows
                  .map(
                    (row) => pw.TableRow(
                      children: [cell(row[1]), cell(row[0], label: true)],
                    ),
                  )
                  .toList(),
            ),
          ),
          pw.SizedBox(height: 8),
        ],
      );

      final employeeName = _memberName(memberId);
      final currency = useDraft
          ? _text('salaryCurrency')
          : '${savedContract?['salary_currency'] ?? savedPayrollEntry?['currency'] ?? 'YER'}';
      final salaryLabel = '${value('salary', savedContract?['base_salary'] ?? savedPayrollEntry?['base_amount'])} ${uiCurrencyLabel(currency)}';
      final savedPeriodStart = savedPayrollPeriod?['period_start'];
      final savedPeriodEnd = savedPayrollPeriod?['period_end'];
      final exportedAt = DateTime.now().toLocal().toIso8601String().substring(0, 10);
      document.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.fromLTRB(28, 24, 28, 30),
          build: (_) => [
            reportTheme.employeeReportsHeader(
              title: 'اتفاقية العمل',
              metadata: [
                ['فترة الاتفاقية', '${value('startDate', savedContract?['start_date'])} إلى ${value('endDate', savedContract?['end_date'])}'],
                ['رقم العقد', value('contractNo', savedContract?['contract_no'])],
                ['الموظف', employeeName],
                ['التاريخ', exportedAt],
              ],
              arabicFont: arabicFont,
            ),
            section('بيانات العقد', [
              ['نوع العقد', _contractTypeLabel(useDraft ? _text('contractType') : savedContract?['contract_type'] ?? 'عقد عمل')],
              ['مبلغ الراتب', salaryLabel],
              ['المهام والمسؤوليات', dutiesValue()],
            ]),
            section('بيانات الدوام', [
              ['اسم الجدول', value('scheduleName', savedSchedule?['name'])],
              ['وقت الدوام', '${timeValue('startTime', savedSchedule?['start_time'])} إلى ${timeValue('endTime', savedSchedule?['end_time'])}'],
              ['دقائق الاستراحة', value('breakMinutes', savedSchedule?['break_minutes'])],
            ]),
            section('بيانات الراتب', [
              ['فترة الرواتب', '${value('periodStart', savedPeriodStart)} إلى ${value('periodEnd', savedPeriodEnd)}'],
              ['الإضافات', '${value('additions', savedPayrollEntry?['additions'])} ${uiCurrencyLabel(currency)}'],
              ['الاستقطاعات', '${value('deductions', savedPayrollEntry?['deductions'])} ${uiCurrencyLabel(currency)}'],
              ['ملاحظة', value('payrollNote')],
            ]),
          ],
          footer: (context) => reportTheme.footer(context),
        ),
      );
      final bytes = await document.save();
      const fileName = 'اتفاقية_العمل.pdf';
      if (print) {
        await Printing.layoutPdf(
          name: fileName,
          onLayout: (_) async => bytes,
        );
      } else {
        await Printing.sharePdf(bytes: bytes, filename: fileName);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            userErrorMessage(e, fallback: 'تعذر إعداد ملف اتفاقية العمل. تحقق من إعدادات الطباعة والمشاركة.'),
          ),
        ),
      );
    }
  }

  bool _time(String v) => RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(v);
  String _adenUtc(String date, String time) {
    final parts = time.split(':');
    final local = DateTime.utc(
      int.parse(date.substring(0, 4)),
      int.parse(date.substring(5, 7)),
      int.parse(date.substring(8, 10)),
      int.parse(parts[0]),
      int.parse(parts[1]),
    );
    return local.subtract(const Duration(hours: 3)).toIso8601String();
  }
  int? _timeMinutes(String v) {
    if (!_time(v)) return null;
    final parts = v.split(':');
    return int.parse(parts[0]) * 60 + int.parse(parts[1]);
  }

  Future<void> _recordAttendance() async {
    final id = _attendanceMemberId;
    final date = _text('workDate');
    final status = _text('attendanceStatus');
    final ci = _text('checkIn'), co = _text('checkOut');
    if (id == null ||
        !_validDate(date) ||
        ![
          'present',
          'absent',
          'late',
          'leave',
          'holiday',
          'incomplete',
        ].contains(status) ||
        (ci.isNotEmpty && !_time(ci)) ||
        (co.isNotEmpty && !_time(co)) ||
        (ci.isNotEmpty &&
            co.isNotEmpty &&
            _timeMinutes(co)! < _timeMinutes(ci)!)) {
      setState(
        () => _error = 'تحقق من تاريخ الدوام والحالة وأوقات الدخول والخروج.',
      );
      return;
    }
    await _run('تم تسجيل الحضور.', () async {
      await _client.rpc(
        'record_employee_attendance',
        params: {
          'p_organization_id': _organizationId,
          'p_membership_id': id,
          'p_work_date': date,
          'p_status': status,
          'p_check_in_at': ci.isEmpty
              ? null
              : _adenUtc(date, ci),
          'p_check_out_at': co.isEmpty
              ? null
              : _adenUtc(date, co),
          'p_note': _text('attendanceNote'),
        },
      );
    });
  }

  Widget _field(
    String key,
    String label, {
    String? hint,
    TextInputType? type,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: TextField(
      controller: field(key, ''),
      keyboardType: type,
      maxLines: lines,
      textDirection: TextDirection.rtl,
      decoration: _hrInputDecoration(label, hint: hint),
    ),
  );

  InputDecoration _hrInputDecoration(
    String label, {
    String? hint,
    Widget? prefixIcon,
    Widget? suffixIcon,
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: AppColors.border),
    );
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      filled: true,
      fillColor: Colors.white,
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: const BorderSide(color: AppColors.green, width: 1.5),
      ),
    );
  }

  String _shortDate(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

  Widget _datePickerField(
    String key,
    String label, {
    bool optional = false,
  }) {
    final selected = DateTime.tryParse(_text(key));
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: _busy
          ? null
          : () async {
              final now = DateTime.now();
              final picked = await showDatePicker(
                context: context,
                initialDate: selected ?? now,
                firstDate: DateTime(1900),
                lastDate: DateTime(2100, 12, 31),
                helpText: label,
                confirmText: 'تأكيد',
                cancelText: 'إلغاء',
              );
              if (picked != null && mounted) {
                setState(() {
                  _c[key]!.text = picked.toIso8601String().substring(0, 10);
                });
              }
            },
      child: InputDecorator(
        decoration: _hrInputDecoration(
          label,
          hint: optional ? 'اختياري' : null,
          prefixIcon: const Icon(Icons.calendar_month_outlined),
          suffixIcon: optional && selected != null
              ? IconButton(
                  tooltip: 'مسح التاريخ',
                  onPressed: _busy
                      ? null
                      : () => setState(() => _c[key]!.clear()),
                  icon: const Icon(Icons.close_rounded),
                )
              : null,
        ),
        child: Text(
          selected == null
              ? (optional ? 'غير محدد' : 'اختر التاريخ')
              : _shortDate(selected),
          textAlign: TextAlign.right,
          style: const TextStyle(color: AppColors.navy, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _timePickerField(String key, String label) {
    final parts = _text(key).split(':');
    final initial = parts.length == 2
        ? TimeOfDay(
            hour: int.tryParse(parts[0]) ?? 8,
            minute: int.tryParse(parts[1]) ?? 0,
          )
        : const TimeOfDay(hour: 8, minute: 0);
    final display = _text(key).isEmpty
        ? 'اختر الوقت'
        : formatArabicTime(DateTime(2020, 1, 1, initial.hour, initial.minute));
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: _busy
          ? null
          : () async {
              final picked = await showTimePicker(
                context: context,
                initialTime: initial,
                helpText: label,
                confirmText: 'تأكيد',
                cancelText: 'إلغاء',
              );
              if (picked != null && mounted) {
                setState(() {
                  _c[key]!.text =
                      '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                });
              }
            },
      child: InputDecorator(
        decoration: _hrInputDecoration(
          label,
          prefixIcon: const Icon(Icons.schedule_outlined),
        ),
        child: Text(
          display,
          textAlign: TextAlign.right,
          style: const TextStyle(color: AppColors.navy, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _salaryCurrencyField() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: DropdownButtonFormField<String>(
      initialValue: _text('salaryCurrency'),
      decoration: _hrInputDecoration('العملة'),
      items: const ['YER', 'SAR', 'USD', 'EUR']
          .map(
            (code) => DropdownMenuItem(
              value: code,
              child: Text(uiCurrencyLabel(code), textDirection: TextDirection.rtl),
            ),
          )
          .toList(),
      onChanged: _busy
          ? null
          : (value) {
              if (value != null) {
                setState(() => _c['salaryCurrency']!.text = value);
              }
            },
    ),
  );

  Widget _attendanceStatusField() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: DropdownButtonFormField<String>(
      initialValue: _text('attendanceStatus'),
      decoration: _hrInputDecoration('حالة الدوام'),
      items: const {
        'present': 'حاضر',
        'absent': 'غائب',
        'late': 'متأخر',
        'leave': 'إجازة',
        'holiday': 'عطلة',
        'incomplete': 'غير مكتمل',
      }.entries
          .map(
            (entry) => DropdownMenuItem(
              value: entry.key,
              child: Text(entry.value, textDirection: TextDirection.rtl),
            ),
          )
          .toList(),
      onChanged: _busy
          ? null
          : (value) {
              if (value != null) {
                setState(() => _c['attendanceStatus']!.text = value);
              }
            },
    ),
  );

  Widget _action(String label, VoidCallback onTap) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      onPressed: _busy ? null : onTap,
      child: _busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(label),
    ),
  );

  Widget _agreementSaveButton() => SizedBox(
    width: double.infinity,
    child: FilledButton.icon(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        backgroundColor: AppColors.navy,
      ),
      onPressed: _busy ? null : _saveAgreement,
      icon: _busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.save_outlined),
      label: const Text('حفظ اتفاقية العمل'),
    ),
  );
  Widget _memberPicker(
    String? value,
    ValueChanged<String?> onChanged,
  ) => DropdownButtonFormField<String>(
    initialValue: value,
    isExpanded: true,
    decoration: _hrInputDecoration('الموظف'),
    items: _members
        .map(
          (m) => DropdownMenuItem(
            value: m['id'].toString(),
            child: Text(
              '${_value(m['display_name'])}${m['employee_no'] == null ? '' : ' · ${m['employee_no']}'}',
              textDirection: TextDirection.rtl,
            ),
          ),
        )
        .toList(),
    onChanged: _busy ? null : onChanged,
  );
  Widget _card(String title, List<Widget> children) => SectionCard(
    title: title,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
  Widget _hrSection(
    String title, {
    required Widget? form,
    required List<Widget> records,
    bool initiallyExpanded = false,
  }) => Card(
    margin: const EdgeInsets.symmetric(vertical: 6),
    clipBehavior: Clip.antiAlias,
    child: ExpansionTile(
      initiallyExpanded: initiallyExpanded,
      title: Text(
        title,
        textAlign: TextAlign.right,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text('السجلات: ${records.length}', textAlign: TextAlign.right),
      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      children: [
        if (form != null) form,
        if (records.isEmpty)
          _card('لا توجد سجلات', [
            Text('لا توجد سجلات في قسم $title', textAlign: TextAlign.right),
          ]),
        ...records,
      ],
    ),
  );
  Widget _entry(String title, String detail) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        textDirection: TextDirection.rtl,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.navy.withAlpha(22),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.description_outlined, color: AppColors.navy),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(detail, textAlign: TextAlign.right, textDirection: TextDirection.rtl),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  Widget _groupHeading(String title) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: Text(
      title,
      textAlign: TextAlign.right,
      style: const TextStyle(fontWeight: FontWeight.w700),
    ),
  );
  Widget _recordsGroup(String title, List<Widget> records) => ExpansionTile(
    title: Text(title, textAlign: TextAlign.right),
    childrenPadding: const EdgeInsets.symmetric(horizontal: 8),
    children: records.isEmpty
        ? [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('لا توجد سجلات', textAlign: TextAlign.right),
            ),
          ]
        : records,
  );
  Widget _agreementSection(bool canEdit) => _card('اتفاقية العمل', [
    if (canEdit) ...[
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.navy,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          textDirection: TextDirection.rtl,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: Colors.white.withAlpha(28),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.assignment_outlined, color: Colors.white),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'نموذج اتفاقية عمل',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 16,
                    ),
                  ),
                  SizedBox(height: 3),
                  Text(
                    'بيانات وظيفية موثقة للموظف المحدد',
                    textAlign: TextAlign.right,
                    style: TextStyle(color: Colors.white70, fontSize: 11.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      FormSection(
        title: 'بيانات الموظف والاتفاقية',
        icon: Icons.badge_outlined,
        note: 'حدد الموظف ومدة الاتفاقية ورقمها.',
        children: [
          _memberPicker(
            _agreementMemberId,
            (v) => setState(() => _agreementMemberId = v),
          ),
          Row(
            textDirection: TextDirection.rtl,
            children: [
              Expanded(child: _datePickerField('startDate', 'تاريخ البداية')),
              const SizedBox(width: 10),
              Expanded(
                child: _datePickerField(
                  'endDate',
                  'تاريخ النهاية (اختياري)',
                  optional: true,
                ),
              ),
            ],
          ),
          Row(
            textDirection: TextDirection.rtl,
            children: [
              Expanded(child: _field('contractNo', 'رقم العقد')),
              const SizedBox(width: 10),
              Expanded(
                child: _field('contractType', 'نوع العقد', hint: 'عقد عمل'),
              ),
            ],
          ),
        ],
      ),
      FormSection(
        title: 'الأجر والمسؤوليات',
        icon: Icons.payments_outlined,
        note: 'حدد مبلغ الراتب وعملته والمهام المطلوبة من الموظف.',
        children: [
          Row(
            textDirection: TextDirection.rtl,
            children: [
              Expanded(
                flex: 3,
                child: _field(
                  'salary',
                  'مبلغ الراتب',
                  type: const TextInputType.numberWithOptions(decimal: true),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(flex: 2, child: _salaryCurrencyField()),
            ],
          ),
          _field('duties', 'المهام والمسؤوليات', lines: 3),
        ],
      ),
      FormSection(
        title: 'تنظيم الدوام',
        icon: Icons.schedule_outlined,
        note: 'تحدد هذه البيانات ساعات العمل اليومية والاستراحة.',
        children: [
          _field('scheduleName', 'اسم جدول الدوام'),
          Row(
            textDirection: TextDirection.rtl,
            children: [
              Expanded(child: _timePickerField('startTime', 'بداية الدوام')),
              const SizedBox(width: 10),
              Expanded(child: _timePickerField('endTime', 'نهاية الدوام')),
            ],
          ),
          _field(
            'breakMinutes',
            'مدة الاستراحة بالدقائق',
            type: TextInputType.number,
          ),
        ],
      ),
      FormSection(
        title: 'فترة الرواتب والاستحقاقات',
        icon: Icons.receipt_long_outlined,
        note: 'الفترة المحاسبية مستقلة عن مدة اتفاقية العمل.',
        children: [
          Row(
            textDirection: TextDirection.rtl,
            children: [
              Expanded(
                child: _datePickerField('periodStart', 'بداية فترة الرواتب'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _datePickerField('periodEnd', 'نهاية فترة الرواتب'),
              ),
            ],
          ),
          Row(
            textDirection: TextDirection.rtl,
            children: [
              Expanded(
                child: _field(
                  'additions',
                  'الإضافات',
                  type: const TextInputType.numberWithOptions(decimal: true),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _field(
                  'deductions',
                  'الاستقطاعات',
                  type: const TextInputType.numberWithOptions(decimal: true),
                ),
              ),
            ],
          ),
          _field('payrollNote', 'ملاحظة الراتب', lines: 2),
        ],
      ),
      _agreementSaveButton(),
    ] else if (_agreementMemberId != null) ...[
      Text(
        'الموظف: ${_memberName(_agreementMemberId)}',
        textAlign: TextAlign.right,
      ),
    ],
    if (_agreementMemberId != null) ...[
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _busy ? null : () => _exportAgreementPdf(print: true),
              icon: const Icon(Icons.print_outlined),
              label: const Text('طباعة'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _busy ? null : () => _exportAgreementPdf(print: false),
              icon: const Icon(Icons.share_outlined),
              label: const Text('مشاركة'),
            ),
          ),
        ],
      ),
    ],
    _groupHeading('السجلات المحفوظة'),
    _recordsGroup(
      'العقود',
      _contracts
          .map(
            (r) => _entry(
              '${_value(r['contract_no'])} — ${_memberName(r['membership_id'])}',
              '${_value(r['start_date'])} إلى ${_value(r['end_date'])} · ${_statusLabel(r['status'])} · ${_value(r['base_salary'])} ${uiCurrencyLabel(_value(r['salary_currency']))}',
            ),
          )
          .toList(),
    ),
    _recordsGroup(
      'جداول الدوام',
      _schedules
          .map(
            (r) => _entry(
              '${_value(r['name'])} — ${_memberName(r['membership_id'])}',
              '${_value(r['start_time'])} إلى ${_value(r['end_time'])} · استراحة ${_value(r['break_minutes'])} دقيقة · ${_value(r['effective_from'])}',
            ),
          )
          .toList(),
    ),
    _recordsGroup(
      'فترات الرواتب',
      _periods.map((r) {
        final entries = (r['entries'] as List? ?? []);
        return Card(
          child: ExpansionTile(
            title: Text(
              '${_value(r['period_start'])} إلى ${_value(r['period_end'])} · ${_statusLabel(r['status'])}',
              textAlign: TextAlign.right,
            ),
            subtitle: Text(
              'عدد القيود: ${entries.length}',
              textAlign: TextAlign.right,
            ),
            children: entries
                .map<Widget>(
                  (e) => ListTile(
                    title: Text(
                      _memberName(e['membership_id']),
                      textAlign: TextAlign.right,
                    ),
                    subtitle: Text(
                      'صافي ${_value(e['net_amount'])} ${uiCurrencyLabel(_value(e['currency']))}',
                      textAlign: TextAlign.right,
                    ),
                  ),
                )
                .toList(),
          ),
        );
      }).toList(),
    ),
  ]);

  List<Widget> _sections() {
    final canEdit = _canManage && _members.isNotEmpty;
    final sections = <Widget>[];
    if (!_canManage) {
      sections.add(
        _card('عرض فقط', [
          const Text(
            'ليست لديك صلاحية إدارة بيانات الموارد البشرية. يمكنك الاطلاع على السجلات التي تسمح بها سياسات الوصول.',
            textAlign: TextAlign.right,
          ),
        ]),
      );
    } else if (_members.isEmpty) {
      sections.add(
        _card('لا يوجد موظفون نشطون', [
          const Text(
            'تعذر تقديم نماذج الموارد البشرية دون عضو نشط في المؤسسة.',
            textAlign: TextAlign.right,
          ),
        ]),
      );
    }

    sections.add(_agreementSection(canEdit));
    sections.add(
      _hrSection(
        'الحضور',
        form: canEdit
            ? _card('تسجيل حضور أو انصراف', [
                _memberPicker(
                  _attendanceMemberId,
                  (v) => setState(() => _attendanceMemberId = v),
                ),
                _field('workDate', 'تاريخ الدوام', hint: 'مثال: 2026-12-14'),
                _attendanceStatusField(),
                _field('checkIn', 'وقت الدخول (اختياري)', hint: '08:00'),
                _field('checkOut', 'وقت الخروج (اختياري)', hint: '17:00'),
                _field('attendanceNote', 'ملاحظة', lines: 2),
                _action('حفظ سجل الحضور', _recordAttendance),
              ])
            : null,
        records: _attendance
            .map(
              (r) => _entry(
                '${_value(r['work_date'])} — ${_memberName(r['membership_id'])}',
                '${_statusLabel(r['status'])} · دخول ${_value(r['check_in_at'])} · خروج ${_value(r['check_out_at'])} · ${_value(r['note'])}',
              ),
            )
            .toList(),
      ),
    );
    return sections;
  }
  @override
  Widget build(BuildContext context) => AppShell(
    title: 'الموارد البشرية',
    subtitle: 'العقود والدوام والحضور والرواتب',
    child: Directionality(
      textDirection: TextDirection.rtl,
      child: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (_error != null)
                    _card('تعذر إتمام العملية', [
                      Text(_error!, textAlign: TextAlign.right),
                      TextButton(
                        onPressed: _load,
                        child: const Text('إعادة المحاولة'),
                      ),
                    ]),
                  if (_notice != null)
                    _card('تمت العملية', [
                      Text(_notice!, textAlign: TextAlign.right),
                    ]),
                  ..._sections(),
                ],
              ),
      ),
    ),
  );
}
