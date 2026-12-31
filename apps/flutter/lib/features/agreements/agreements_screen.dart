import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  final Map<String, TextEditingController> _extra = {
    'employer_name': TextEditingController(),
    'employer_registration': TextEditingController(),
    'employer_address': TextEditingController(),
    'representative_name': TextEditingController(),
    'representative_title': TextEditingController(),
    'employer_phone': TextEditingController(),
    'employer_email': TextEditingController(),
    'employee_nationality': TextEditingController(),
    'employee_card_number': TextEditingController(),
    'employee_qualification': TextEditingController(),
    'employee_address': TextEditingController(),
    'employee_phone': TextEditingController(),
    'employee_email': TextEditingController(),
    'agreement_city': TextEditingController(),
    'job_title': TextEditingController(text: 'محاسب'),
    'department': TextEditingController(),
    'supervisor': TextEditingController(),
    'workplace': TextEditingController(),
    'accounting_permissions': TextEditingController(),
    'renewal_notice_days': TextEditingController(),
    'probation_months': TextEditingController(),
    'probation_notice_days': TextEditingController(),
    'housing_allowance': TextEditingController(),
    'transport_allowance': TextEditingController(),
    'phone_allowance': TextEditingController(),
    'pay_day': TextEditingController(),
    'bonus_name': TextEditingController(),
    'bonus_amount': TextEditingController(),
    'daily_work_hours': TextEditingController(),
    'work_start_time': TextEditingController(),
    'work_end_time': TextEditingController(),
    'overtime_rate': TextEditingController(),
    'confidentiality_years': TextEditingController(),
    'non_compete_years': TextEditingController(),
    'non_compete_scope': TextEditingController(),
    'non_compete_compensation': TextEditingController(),
    'evaluation_months': TextEditingController(),
    'training_retention': TextEditingController(),
    'mutual_notice_days': TextEditingController(),
    'settlement_days': TextEditingController(),
    'amicable_days': TextEditingController(),
    'jurisdiction': TextEditingController(),
    'copies_count': TextEditingController(text: '2'),
  };
  final _dateOfBirth = TextEditingController();
  final _documentDate = TextEditingController(
    text: DateTime.now().toIso8601String().substring(0, 10),
  );
  final _employerSignatureDate = TextEditingController(
    text: DateTime.now().toIso8601String().substring(0, 10),
  );
  final _employeeSignatureDate = TextEditingController(
    text: DateTime.now().toIso8601String().substring(0, 10),
  );
  final _newTask = TextEditingController();
  final List<String> _tasks = [];
  final List<Map<String, TextEditingController>> _otherAllowances = [];
  final List<Map<String, TextEditingController>> _otherLeaves = [];
  final List<Map<String, TextEditingController>> _custodyItems = [];
  final List<Map<String, TextEditingController>> _amendments = [];
  final Set<String> _restDays = {};
  String _contractType = 'fixed';
  String _paymentMethod = 'bank';
  String _salaryReviewCycle = 'annual';
  String? _nationality = 'يمني';
  bool? _socialInsurance;
  bool _nonCompeteEnabled = false;
  bool? _trainingCovered;
  bool? _experienceCertificate;
  Uint8List? _employerSignature;
  Uint8List? _employeeSignature;
  String? _signatureError;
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

  String? _timeValidator(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'أدخل الوقت';
    return RegExp(r'^(0?[1-9]|1[0-2]):[0-5][0-9]\s*(ص|م)$').hasMatch(text)
        ? null
        : 'استخدم صيغة 12 ساعة مثل 08:30 ص أو 04:15 م';
  }

  Future<void> _pickWorkTime(TextEditingController controller) async {
    final match = RegExp(r'^(0?[1-9]|1[0-2]):([0-5][0-9])\s*(ص|م)$')
        .firstMatch(controller.text.trim());
    final pickedHour = match == null ? null : int.parse(match.group(1)!);
    final pickedMinute = match == null ? null : int.parse(match.group(2)!);
    final isPm = match?.group(3) == 'م';
    final initialTime = match == null
        ? TimeOfDay.now()
        : TimeOfDay(
            hour: (pickedHour! % 12) + (isPm ? 12 : 0),
            minute: pickedMinute!,
          );
    final selected = await showTimePicker(
      context: context,
      initialTime: initialTime,
      helpText: 'اختر وقت الدوام',
      cancelText: 'إلغاء',
      confirmText: 'تأكيد',
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: false),
        child: child!,
      ),
    );
    if (selected == null || !mounted) return;
    final hour12 = selected.hourOfPeriod == 0 ? 12 : selected.hourOfPeriod;
    final hour = hour12.toString().padLeft(2, '0');
    final minute = selected.minute.toString().padLeft(2, '0');
    setState(() {
      controller.text = '$hour:$minute ${selected.period == DayPeriod.am ? 'ص' : 'م'}';
    });
  }

  String? _numberValidator(
    String? value, {
    bool required = false,
    bool integer = false,
    double? minimum,
    double? maximum,
  }) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return required ? 'هذا الحقل مطلوب' : null;
    final number = double.tryParse(text);
    if (number == null || (integer && number != number.truncateToDouble())) {
      return integer ? 'أدخل رقمًا صحيحًا' : 'أدخل رقمًا صالحًا';
    }
    if (minimum != null && number < minimum) return 'القيمة أقل من الحد المسموح';
    if (maximum != null && number > maximum) return 'القيمة أكبر من الحد المسموح';
    return null;
  }

  String? _emailValidator(String? value, {bool required = false}) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return required ? 'البريد الإلكتروني مطلوب' : null;
    return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(text)
        ? null
        : 'أدخل بريدًا إلكترونيًا صحيحًا';
  }

  Widget _extraField(
    String key,
    String label, {
    bool required = false,
    bool number = false,
    bool integer = false,
    double? minimum,
    double? maximum,
    int maxLines = 1,
    String? Function(String?)? validator,
    TextInputType? keyboardType,
  }) => _field(
    _extra[key]!,
    label,
    required: required && !number,
    minLength: 1,
    maxLines: maxLines,
    keyboardType:
        keyboardType ??
        (number
            ? const TextInputType.numberWithOptions(decimal: true)
            : null),
    validator:
        validator ??
        (number
            ? (value) => _numberValidator(
                value,
                required: required,
                integer: integer,
                minimum: minimum,
                maximum: maximum,
              )
            : null),
  );

  Widget _sectionTitle(String title) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 3),
    child: Row(
      children: [
        Container(
          width: 4,
          height: 22,
          decoration: BoxDecoration(
            color: AppColors.navy,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: AppColors.navy,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _choiceField(
    String label,
    String value,
    List<(String, String)> options,
    ValueChanged<String> onChanged,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: DropdownButtonFormField<String>(
      value: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        border: const OutlineInputBorder(),
        labelStyle: const TextStyle(fontSize: 12),
      ),
      items: options
          .map((option) => DropdownMenuItem(
                value: option.$1,
                child: Text(option.$2, overflow: TextOverflow.ellipsis),
              ))
          .toList(),
      onChanged: (selected) {
        if (selected != null) onChanged(selected);
      },
    ),
  );

  Widget _requiredChoiceField(
    String label,
    String? value,
    List<(String, String)> options,
    ValueChanged<String?> onChanged,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: DropdownButtonFormField<String>(
      value: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        border: const OutlineInputBorder(),
        labelStyle: const TextStyle(fontSize: 12),
      ),
      items: options
          .map((option) => DropdownMenuItem(
                value: option.$1,
                child: Text(option.$2, overflow: TextOverflow.ellipsis),
              ))
          .toList(),
      validator: (selected) => selected == null ? 'اختر $label' : null,
      onChanged: onChanged,
    ),
  );

  Widget _yesNoField(
    String label,
    bool? value,
    ValueChanged<bool?> onChanged,
  ) => _requiredChoiceField(
    label,
    value == null ? null : (value ? 'yes' : 'no'),
    const [('yes', 'نعم'), ('no', 'لا')],
    (selected) => onChanged(selected == null ? null : selected == 'yes'),
  );

  Widget _restDayPicker() => FormField<Set<String>>(
    validator: (_) => _restDays.isEmpty ? 'حدد يوم راحة أسبوعيًا على الأقل' : null,
    builder: (state) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          border: Border.all(
            color: state.hasError
                ? Theme.of(context).colorScheme.error
                : Theme.of(context).colorScheme.outline,
          ),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 3),
              child: Text(
                'أيام الأسبوع *',
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 11),
              ),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 3,
              runSpacing: -8,
              children: const [
                ('السبت', 'السبت'),
                ('الأحد', 'الأحد'),
                ('الاثنين', 'الاثنين'),
                ('الثلاثاء', 'الثلاثاء'),
                ('الأربعاء', 'الأربعاء'),
                ('الخميس', 'الخميس'),
                ('الجمعة', 'الجمعة'),
              ].map((day) => FilterChip(
                label: Text(day.$2, style: const TextStyle(fontSize: 10)),
                selected: _restDays.contains(day.$1),
                visualDensity: const VisualDensity(horizontal: -3, vertical: -3),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: EdgeInsets.zero,
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                onSelected: (selected) => setState(() {
                  selected ? _restDays.add(day.$1) : _restDays.remove(day.$1);
                  state.didChange(_restDays);
                }),
              )).toList(),
            ),
            if (state.hasError)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  state.errorText!,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 10,
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _dateChoice(
    TextEditingController controller,
    String label, {
    bool required = false,
    DateTime? earliest,
    DateTime? firstDate,
    String? Function(String?)? validator,
  }) => _dateField(
    controller,
    label,
    required: required,
    earliest: earliest,
    firstDate: firstDate,
    validator: validator,
  );

  void _addTask() {
    final task = _newTask.text.trim();
    if (task.isEmpty || _tasks.contains(task)) return;
    setState(() {
      _tasks.add(task);
      _newTask.clear();
    });
  }

  Widget _taskListEditor() => FormField<List<String>>(
    builder: (state) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: _newTask,
                textAlign: TextAlign.right,
                decoration: const InputDecoration(
                  labelText: 'إضافة مهمة',
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                  border: OutlineInputBorder(),
                ),
                onFieldSubmitted: (_) => _addTask(),
              ),
            ),
            IconButton(
              tooltip: 'إضافة المهمة',
              onPressed: _addTask,
              icon: const Icon(Icons.add_circle_outline),
            ),
          ],
        ),
        if (_tasks.isNotEmpty)
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 4,
            children: _tasks.map((task) => InputChip(
              label: Text(task),
              onDeleted: () => setState(() {
                _tasks.remove(task);
                state.didChange(_tasks);
              }),
            )).toList(),
          ),
        if (state.hasError)
          Text(state.errorText!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 11)),
      ],
    ),
  );

  Map<String, TextEditingController> _newDataRow(List<String> keys) => {
    for (final key in keys) key: TextEditingController(),
  };

  Widget _dataRows(
    String title,
    List<Map<String, TextEditingController>> rows,
    List<(String, String)> fields,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: Text(title, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w600))),
          TextButton.icon(
            onPressed: () => setState(() => rows.add(_newDataRow(fields.map((field) => field.$1).toList()))),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('إضافة'),
          ),
        ],
      ),
      ...rows.asMap().entries.map((rowEntry) {
        final rowIndex = rowEntry.key;
        final row = rowEntry.value;
        final children = <Widget>[];
        for (var i = 0; i < fields.length; i += 2) {
          final first = fields[i];
          final pair = <Widget>[
            Expanded(child: _field(row[first.$1]!, first.$2, maxLines: first.$1 == 'text' ? 2 : 1)),
          ];
          if (i + 1 < fields.length) {
            final second = fields[i + 1];
            pair.add(const SizedBox(width: 6));
            pair.add(Expanded(child: _field(row[second.$1]!, second.$2)));
          }
          children.add(Row(children: pair));
        }
        return Column(
          children: [
            Row(
              children: [
                Expanded(child: Text('سطر ${rowIndex + 1}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 11, color: AppColors.navy))),
                IconButton(
                  tooltip: 'حذف السطر',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() {
                    rows.removeAt(rowIndex);
                    for (final controller in row.values) {
                      controller.dispose();
                    }
                  }),
                  icon: const Icon(Icons.delete_outline, size: 18),
                ),
              ],
            ),
            ...children,
          ],
        );
      }),
    ],
  );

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
    if (_employerSignature == null || _employeeSignature == null) {
      setState(() => _signatureError = 'أكمل توقيع الطرفين قبل حفظ الاتفاقية.');
      return;
    }
    setState(() => _signatureError = null);
    final employee = _members.firstWhere(
      (member) => member['id'].toString() == _membershipId,
      orElse: () => <String, dynamic>{},
    );
    List<Map<String, String>> rowsJson(
      List<Map<String, TextEditingController>> rows,
    ) => rows
        .map((row) => {
          for (final entry in row.entries) entry.key: entry.value.text.trim(),
        })
        .where((row) => row.values.any((value) => value.isNotEmpty))
        .toList();
    final duties = List<String>.from(_tasks);
    final workSchedule = <String, dynamic>{
      'daily_hours': _extra['daily_work_hours']!.text.trim(),
      'start_time': _extra['work_start_time']!.text.trim(),
      'end_time': _extra['work_end_time']!.text.trim(),
      'weekly_rest_days': _restDays.toList()..sort(),
      'overtime_rate': _extra['overtime_rate']!.text.trim(),
      'annual_leave_days': _annualLeave.text.trim(),
      'other_leaves': rowsJson(_otherLeaves),
    };
    final compensation = <String, dynamic>{
      'base_salary': _salaryAmount.text.trim(),
      'currency': _currencyCode,
      'housing_allowance': _extra['housing_allowance']!.text.trim(),
      'transport_allowance': _extra['transport_allowance']!.text.trim(),
      'phone_allowance': _extra['phone_allowance']!.text.trim(),
      'other_allowances': rowsJson(_otherAllowances),
      'monthly_pay_day': _extra['pay_day']!.text.trim(),
      'payment_method': _paymentMethod,
      'bonus_name': _extra['bonus_name']!.text.trim(),
      'bonus_amount': _extra['bonus_amount']!.text.trim(),
      'salary_review_cycle': _salaryReviewCycle,
      'social_insurance': _socialInsurance,
    };
    await _action(
      'تم حفظ مسودة الاتفاقية الشاملة. أرسلها للاعتماد ثم انشرها.',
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
            'p_title': _extra['job_title']!.text.trim(),
            'p_terms': {
              'clauses': <String>[],
              'responsibilities': duties,
              'employer': {
                'name': _extra['employer_name']!.text.trim(),
                'commercial_registration': _extra['employer_registration']!.text.trim(),
                'address': _extra['employer_address']!.text.trim(),
                'representative_name': _extra['representative_name']!.text.trim(),
                'representative_title': _extra['representative_title']!.text.trim(),
                'phone': _extra['employer_phone']!.text.trim(),
                'email': _extra['employer_email']!.text.trim(),
              },
              'employee': {
                'name': employee['display_name']?.toString() ?? '',
                'nationality': _nationality == 'أخرى'
                    ? _extra['employee_nationality']!.text.trim()
                    : _nationality,
                'identity_number': _extra['employee_card_number']!.text.trim(),
                'birth_date': _dateOfBirth.text.trim(),
                'qualification': _extra['employee_qualification']!.text.trim(),
                'address': _extra['employee_address']!.text.trim(),
                'phone': _extra['employee_phone']!.text.trim(),
                'email': _extra['employee_email']!.text.trim(),
              },
              'document': {
                'document_date': _documentDate.text.trim(),
                'city': _extra['agreement_city']!.text.trim(),
                'workflow_status_at_creation': 'draft',
                'copies_count': _extra['copies_count']!.text.trim(),
              },
              'job': {
                'title': _extra['job_title']!.text.trim(),
                'department': _extra['department']!.text.trim(),
                'direct_supervisor': _extra['supervisor']!.text.trim(),
                'workplace': _extra['workplace']!.text.trim(),
                'accounting_system_permissions': _extra['accounting_permissions']!.text.trim(),
                'duties': duties,
              },
              'term': {
                'contract_type': _contractType,
                'start_date': _from.text.trim(),
                'end_date': _to.text.trim(),
                'renewal_notice_days': _extra['renewal_notice_days']!.text.trim(),
                'probation_months': _extra['probation_months']!.text.trim(),
                'probation_termination_notice_days': _extra['probation_notice_days']!.text.trim(),
              },
              'compensation': compensation,
              'schedule': workSchedule,
              'confidentiality': {
                'duration_years': _extra['confidentiality_years']!.text.trim(),
                'non_compete_enabled': _nonCompeteEnabled,
                'non_compete_years': _nonCompeteEnabled ? _extra['non_compete_years']!.text.trim() : '',
                'non_compete_scope': _nonCompeteEnabled ? _extra['non_compete_scope']!.text.trim() : '',
                'non_compete_compensation': _nonCompeteEnabled ? _extra['non_compete_compensation']!.text.trim() : '',
              },
              'performance_training': {
                'evaluation_cycle_months': _extra['evaluation_months']!.text.trim(),
                'training_cost_covered_by_employer': _trainingCovered,
                'post_training_retention': _extra['training_retention']!.text.trim(),
              },
              'termination': {
                'mutual_notice_days': _extra['mutual_notice_days']!.text.trim(),
                'settlement_days': _extra['settlement_days']!.text.trim(),
                'experience_certificate': _experienceCertificate,
              },
              'disputes': {
                'amicable_settlement_days': _extra['amicable_days']!.text.trim(),
                'competent_authority_and_city': _extra['jurisdiction']!.text.trim(),
              },
              'appendices': {
                'job_data': {
                  'title': _extra['job_title']!.text.trim(),
                  'department': _extra['department']!.text.trim(),
                  'workplace': _extra['workplace']!.text.trim(),
                  'duties': duties,
                  'accounting_system_permissions': _extra['accounting_permissions']!.text.trim(),
                },
                'custody_items': rowsJson(_custodyItems),
                'amendments': rowsJson(_amendments),
              },
              'signatures': {
                'employer': {
                  'png_base64': base64Encode(_employerSignature!),
                  'date': _employerSignatureDate.text.trim(),
                },
                'employee': {
                  'png_base64': base64Encode(_employeeSignature!),
                  'date': _employeeSignatureDate.text.trim(),
                },
              },
              // Keep established keys for existing screens and older PDFs.
              'agreement_details': {
                'duration': _duration.text.trim(),
                'salary_amount': _salaryAmount.text.trim(),
                'currency': _currencyCode,
                'payment_cycle': _paymentCycle,
                'working_hours': 'ساعات يومية ${_extra['daily_work_hours']!.text.trim()}؛ ${_extra['work_start_time']!.text.trim()}–${_extra['work_end_time']!.text.trim()}',
                'working_days': _restDays.join('، '),
                'attendance_time': _extra['work_start_time']!.text.trim(),
                'break_time': _breakTime.text.trim(),
                'departure_time': _extra['work_end_time']!.text.trim(),
                'custody': _custody.text.trim(),
                'termination_notice': _extra['mutual_notice_days']!.text.trim(),
                'allowances': 'سكن ${_extra['housing_allowance']!.text.trim()}؛ نقل ${_extra['transport_allowance']!.text.trim()}؛ اتصال ${_extra['phone_allowance']!.text.trim()}',
                'bonuses': '${_extra['bonus_name']!.text.trim()} ${_extra['bonus_amount']!.text.trim()} ${_currencyShort(_currencyCode)}',
                'annual_leave': _annualLeave.text.trim(),
                'seasonal_terms': _seasonalTerms.text.trim(),
                'additional_conditions': _additionalConditions.text.trim(),
              },
            },
            'p_effective_from': _from.text.trim(),
            'p_effective_to': _contractType == 'fixed' ? _to.text.trim() : null,
          },
        );
        _no.clear();
        _duties.clear();
        _tasks.clear();
        _newTask.clear();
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
        for (final controller in _extra.values) {
          controller.clear();
        }
        _extra['job_title']!.text = 'محاسب';
        _extra['copies_count']!.text = '2';
        _nationality = 'يمني';
        _contractType = 'fixed';
        _paymentMethod = 'bank';
        _salaryReviewCycle = 'annual';
        _socialInsurance = null;
        _nonCompeteEnabled = false;
        _trainingCovered = null;
        _experienceCertificate = null;
        _restDays.clear();
        _employerSignature = null;
        _employeeSignature = null;
        _dateOfBirth.clear();
        _documentDate.text = DateTime.now().toIso8601String().substring(0, 10);
        _employerSignatureDate.text = DateTime.now().toIso8601String().substring(0, 10);
        _employeeSignatureDate.text = DateTime.now().toIso8601String().substring(0, 10);
        for (final rows in [_otherAllowances, _otherLeaves, _custodyItems, _amendments]) {
          for (final row in rows) {
            for (final controller in row.values) {
              controller.dispose();
            }
          }
          rows.clear();
        }
      },
    );
  }

  bool _hasAgreementInput() {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final extraInput = _extra.entries.any((entry) {
      final defaultValue = switch (entry.key) {
        'job_title' => 'محاسب',
        'copies_count' => '2',
        _ => '',
      };
      return entry.value.text.trim() != defaultValue;
    });
    final otherInput = [
      _to,
      _duties,
      _duration,
      _salaryAmount,
      _workingDays,
      _attendanceTime,
      _breakTime,
      _departureTime,
      _custody,
      _terminationNotice,
      _allowances,
      _bonuses,
      _annualLeave,
      _seasonalTerms,
      _additionalConditions,
      _dateOfBirth,
    ].any((controller) => controller.text.trim().isNotEmpty);
    final changedDate = [
      _from,
      _documentDate,
      _employerSignatureDate,
      _employeeSignatureDate,
    ].any((controller) => controller.text.trim() != today);
    final hasRows = [
      _otherAllowances,
      _otherLeaves,
      _custodyItems,
      _amendments,
    ].any((rows) => rows.any(
      (row) => row.values.any((controller) => controller.text.trim().isNotEmpty),
    ));
    return extraInput ||
        otherInput ||
        changedDate ||
        hasRows ||
        _tasks.isNotEmpty ||
        _newTask.text.trim().isNotEmpty ||
        _restDays.isNotEmpty ||
        _socialInsurance != null ||
        _trainingCovered != null ||
        _experienceCertificate != null ||
        _nonCompeteEnabled ||
        _employerSignature != null ||
        _employeeSignature != null;
  }

  void _replaceSampleRows(
    List<Map<String, TextEditingController>> rows,
    Map<String, String> values,
  ) {
    for (final row in rows) {
      for (final controller in row.values) {
        controller.dispose();
      }
    }
    rows
      ..clear()
      ..add({
        for (final entry in values.entries)
          entry.key: TextEditingController(text: entry.value),
      });
  }

  Future<void> _fillSampleAgreement() async {
    if (_hasAgreementInput()) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('تعبئة نموذج تجريبي'),
          content: const Text(
            'سيتم استبدال البيانات الحالية ببيانات تجريبية للمعاينة. '
            'لن تُحفظ في النظام بمجرد تعبئتها. هل تريد المتابعة؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('متابعة'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    String dateText(DateTime date) =>
        '${date.year}-${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day);
    final end = DateTime(today.year + 1, today.month, today.day);
    final todayText = dateText(start);

    setState(() {
      const sampleFields = <String, String>{
        'employer_name': 'شركة نموذج تجريبية',
        'employer_registration': '1234567890',
        'employer_address': 'صنعاء، الجمهورية اليمنية',
        'representative_name': 'أحمد محمد صالح',
        'representative_title': 'المدير التنفيذي',
        'employer_phone': '777000000',
        'employer_email': 'demo@example.com',
        'employee_nationality': '',
        'employee_card_number': '00000000000',
        'employee_qualification': 'بكالوريوس محاسبة',
        'employee_address': 'صنعاء، الجمهورية اليمنية',
        'employee_phone': '777000001',
        'employee_email': 'employee@example.com',
        'agreement_city': 'صنعاء',
        'job_title': 'محاسب',
        'department': 'الإدارة المالية',
        'supervisor': 'مدير الإدارة المالية',
        'workplace': 'المقر الرئيسي - صنعاء',
        'accounting_permissions': 'إدخال القيود وإعداد التقارير المالية',
        'renewal_notice_days': '30',
        'probation_months': '3',
        'probation_notice_days': '7',
        'housing_allowance': '50000',
        'transport_allowance': '20000',
        'phone_allowance': '5000',
        'pay_day': '30',
        'bonus_name': 'مكافأة أداء',
        'bonus_amount': '25000',
        'daily_work_hours': '8',
        'work_start_time': '08:00 ص',
        'work_end_time': '04:00 م',
        'overtime_rate': '150',
        'confidentiality_years': '3',
        'non_compete_years': '',
        'non_compete_scope': '',
        'non_compete_compensation': '',
        'evaluation_months': '6',
        'training_retention': 'الاستمرار لمدة ستة أشهر بعد التدريب',
        'mutual_notice_days': '30',
        'settlement_days': '15',
        'amicable_days': '30',
        'jurisdiction': 'المحكمة المختصة في صنعاء',
        'copies_count': '2',
      };
      for (final entry in sampleFields.entries) {
        _extra[entry.key]!.text = entry.value;
      }
      _title.text = 'نموذج اتفاقية عمل تجريبي';
      _from.text = todayText;
      _to.text = dateText(end);
      _documentDate.text = todayText;
      _dateOfBirth.text = '1990-05-14';
      _employerSignatureDate.text = todayText;
      _employeeSignatureDate.text = todayText;
      _salaryAmount.text = '250000';
      _currencyCode = 'YER';
      _paymentCycle = 'monthly';
      _contractType = 'fixed';
      _paymentMethod = 'bank';
      _salaryReviewCycle = 'annual';
      _annualLeave.text = '30';
      _workingDays.text = 'الأحد - الخميس';
      _breakTime.text = '12:00 م - 01:00 م';
      _duration.text = '12 شهرًا';
      _duties.text = 'إعداد القيود المحاسبية وإعداد التقارير المالية';
      _seasonalTerms.text = 'تطبق ترتيبات العمل المعتمدة خلال المواسم والعطل.';
      _additionalConditions.text = 'تُحفظ سرية بيانات المنشأة والعملاء.';
      _nationality = 'يمني';
      _socialInsurance = true;
      _trainingCovered = true;
      _experienceCertificate = true;
      _nonCompeteEnabled = false;
      _restDays
        ..clear()
        ..add('الجمعة');
      _tasks
        ..clear()
        ..addAll(['إعداد القيود المحاسبية', 'إعداد التقارير المالية']);
      _newTask.clear();
      _employerSignature = null;
      _employeeSignature = null;
      _signatureError = null;
      _replaceSampleRows(_otherAllowances, {
        'name': 'بدل طبيعة عمل',
        'amount': '15000',
      });
      _replaceSampleRows(_otherLeaves, {'type': 'إجازة مرضية', 'days': '10'});
      _replaceSampleRows(_custodyItems, {
        'item': 'حاسوب محمول',
        'condition': 'جديد',
        'delivery_date': todayText,
        'receiver_signature': 'الموظف - توقيع تجريبي',
      });
      _replaceSampleRows(_amendments, {
        'text': 'نموذج توضيحي؛ لا يوجد تعديل فعلي.',
        'date': todayText,
        'party_one_signature': 'توقيع تجريبي',
        'party_two_signature': 'توقيع تجريبي',
      });
      _error = null;
      _notice =
          'عُبئت الحقول ببيانات تجريبية للمعاينة فقط؛ لن تُحفظ إلا عند الضغط على «حفظ الاتفاقية كمسودة». ';
    });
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
    if (after != null && text.compareTo(after) <= 0) {
      return 'يجب أن يكون التاريخ بعد التاريخ السابق';
    }
    return null;
  }

  String? _signatureDateValidator(String? value) {
    final error = _dateFieldValidator(value);
    if (error != null) return error;
    final signatureDate = DateTime.tryParse(value!.trim());
    final documentDate = DateTime.tryParse(_documentDate.text.trim());
    if (signatureDate != null &&
        documentDate != null &&
        signatureDate.isBefore(documentDate)) {
      return 'لا يمكن أن يسبق تاريخ التوقيع تاريخ تحرير الاتفاقية';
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
      Map<String, dynamic> group(String key) {
        final value = terms[key];
        return value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
      }
      final employer = group('employer');
      final employee = group('employee');
      final document = group('document');
      final job = group('job');
      final term = group('term');
      final compensation = group('compensation');
      final schedule = group('schedule');
      final confidentiality = group('confidentiality');
      final performance = group('performance_training');
      final termination = group('termination');
      final disputes = group('disputes');
      final appendices = group('appendices');
      final signatures = group('signatures');
      Map<String, dynamic> signature(String party) {
        final raw = signatures[party];
        return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
      }
      final employerSignature = signature('employer');
      final employeeSignature = signature('employee');
      List<Map<String, dynamic>> mapList(Object? raw) => raw is List
          ? raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : <Map<String, dynamic>>[];
      String value(Map<String, dynamic> map, String key, [String fallback = 'غير محدد']) {
        final text = map[key]?.toString().trim() ?? '';
        return text.isEmpty ? fallback : text;
      }
      String currentStatus(String? status) => switch (status) {
        'draft' => 'مسودة',
        'pending_approval' => 'بانتظار اعتماد المالك',
        'published' => 'بانتظار قبول الموظف',
        'accepted' => 'مقبولة وفق سجل الاعتماد',
        'expired' => 'منتهية',
        'rejected' => 'مرفوضة',
        'superseded' => 'مستبدلة',
        'revoked' => 'مسحوبة',
        _ => status == null ? 'غير محددة' : _status(status),
      };
      String salaryReviewCycleLabel(String raw) => switch (raw.trim().toLowerCase()) {
        'annual' => 'سنوياً',
        'semiannual' => 'نصف سنوية',
        'quarterly' => 'ربع سنوية',
        'none' => 'لا يوجد',
        '' => 'غير محددة',
        _ => raw,
      };
      Uint8List? decodeSignature(Map<String, dynamic> map) {
        final encoded = map['png_base64']?.toString() ?? '';
        if (encoded.isEmpty) return null;
        try {
          return base64Decode(encoded);
        } catch (_) {
          return null;
        }
      }
      String detail(String key, [String fallback = 'غير محدد']) {
        final value = details[key]?.toString().trim() ?? '';
        return value.isEmpty ? fallback : value;
      }
      final rawResponsibilities = terms['responsibilities'] ??
          job['duties'] ??
          version['responsibilities'];
      final responsibilities = rawResponsibilities is List
          ? rawResponsibilities
                .map((item) => item.toString().trim())
                .where((item) => item.isNotEmpty)
                .toList()
          : <String>[];
      final arabicFont = pw.Font.ttf(
        await rootBundle.load('assets/fonts/Amiri-Regular.ttf'),
      );
      final arabicBoldFont = pw.Font.ttf(
        await rootBundle.load('assets/fonts/Amiri-Bold.ttf'),
      );
      final theme = await ReportPdfTheme.load();
      final pdfTheme = await ReportPdfTheme.pdfTheme(
        base: arabicFont,
        bold: arabicBoldFont,
      );
      final pdf = pw.Document(theme: pdfTheme);
      final legalNavy = PdfColor.fromHex('#1E3A5F');
      final legalInk = PdfColor.fromHex('#263445');
      final legalMuted = PdfColor.fromHex('#5B6675');
      final legalLight = PdfColor.fromHex('#F4F6F8');
      final legalBorder = PdfColor.fromHex('#A7B0BB');
      final agreementNo = agreement['agreement_no']?.toString() ?? '';
      final agreementTitle = value(job, 'title', version['title']?.toString() ?? agreement['title']?.toString() ?? 'اتفاقية عمل');
      final effectiveFrom = _pdfDate(term['start_date'] ?? agreement['effective_from']);
      final effectiveToRaw = term['end_date'] ?? agreement['effective_to'];
      final effectiveTo = effectiveToRaw == null || effectiveToRaw.toString().isEmpty
          ? null
          : _pdfDate(effectiveToRaw);
      var employeeName = value(employee, 'name', '');
      final memberId = agreement['membership_id']?.toString();
      if (employeeName.isEmpty) {
        for (final member in _members) {
          if (member['id']?.toString() == memberId) {
            employeeName = member['display_name']?.toString() ?? '';
            break;
          }
        }
      }
      if (employeeName.isEmpty && _profile != null) {
        employeeName = _value(_profile!, 'displayName', 'display_name') ?? '';
      }
      final currency = _currencyName(value(compensation, 'currency', detail('currency')));
      final paymentCycle = _paymentCycleName(
        value(compensation, 'payment_cycle', detail('payment_cycle', 'غير محددة')),
      );
      final otherAllowances = mapList(compensation['other_allowances']);
      final otherLeaves = mapList(schedule['other_leaves']);
      final custodyItems = mapList(appendices['custody_items']);
      final amendments = mapList(appendices['amendments']);
      final restDays = schedule['weekly_rest_days'] is List
          ? (schedule['weekly_rest_days'] as List).map((day) => day.toString()).join('، ')
          : detail('working_days', 'غير محددة');
      final contractTypeLabel = value(term, 'contract_type', '') == 'indefinite'
          ? 'غير محدد المدة'
          : 'محدد المدة';
      final agreementState = currentStatus(agreement['status']?.toString());
      final employerSignatureBytes = decodeSignature(employerSignature);
      final employeeSignatureBytes = decodeSignature(employeeSignature);
      // Keep mixed Arabic/numeric text in the PDF's RTL flow; isolates caused
      // punctuation and date fragments to be reordered in print previews.
      String ltr(String value) => value;

      pw.Widget paragraph(String text) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 5),
        child: pw.Text(
          text,
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          style: pw.TextStyle(
            font: arabicFont,
            fontSize: 9.5,
            lineSpacing: 1.35,
            color: legalInk,
          ),
        ),
      );
      pw.Widget sectionTitle(String title) => pw.Container(
        alignment: pw.Alignment.centerRight,
        margin: const pw.EdgeInsets.only(top: 10, bottom: 5),
        padding: const pw.EdgeInsets.fromLTRB(5, 5, 9, 5),
        decoration: pw.BoxDecoration(
          color: legalLight,
          border: pw.Border(
            right: pw.BorderSide(color: legalNavy, width: 2),
            bottom: pw.BorderSide(color: legalBorder, width: .35),
          ),
        ),
        child: pw.Text(
          title,
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          style: pw.TextStyle(
            font: arabicBoldFont,
            fontSize: 10.5,
            color: legalNavy,
          ),
        ),
      );
      pw.Widget section(String title, String body) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [sectionTitle(title), paragraph(body)],
      );
      pw.Widget factCell(String label, String value) {
        final text = value.trim().isEmpty ? '—' : value.trim();
        return pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 4),
          child: pw.RichText(
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.right,
            text: pw.TextSpan(
              children: [
                pw.TextSpan(
                  text: '$label: ',
                  style: pw.TextStyle(
                    font: arabicBoldFont,
                    fontSize: 9,
                    color: legalNavy,
                  ),
                ),
                pw.TextSpan(
                  text: text,
                  style: pw.TextStyle(
                    font: arabicFont,
                    fontSize: 9,
                    color: legalInk,
                  ),
                ),
              ],
            ),
          ),
        );
      }
      pw.Widget factsSection(String title, List<(String, String)> fields) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          sectionTitle(title),
          for (final field in fields) factCell(field.$1, field.$2),
          pw.SizedBox(height: 3),
        ],
      );
      pw.Widget responsibilityLine(int index, String text) {
        final cleanText = text
            .replaceFirst(RegExp(r'^\s*[0-9٠-٩]+[.)\-ـ:：]\s*'), '')
            .trim();
        return pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 1),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Container(
              width: 24,
              alignment: pw.Alignment.topRight,
              child: pw.Text(
                '${index + 1}. ',
                textDirection: pw.TextDirection.ltr,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: arabicBoldFont,
                  fontSize: 9,
                  color: legalNavy,
                ),
              ),
            ),
            pw.SizedBox(width: 4),
            pw.Expanded(
              child: pw.Text(
                cleanText,
                textDirection: pw.TextDirection.rtl,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(
                  font: arabicFont,
                  fontSize: 9,
                  lineSpacing: 1.2,
                  color: legalInk,
                ),
              ),
            ),
          ],
        ),
      );
      }
      pw.Widget permissionDetails(String raw) {
        final entries = raw
            .split(RegExp(r'[,،;؛]+'))
            .map((entry) => entry.trim())
            .where((entry) => entry.isNotEmpty)
            .toList();
        return pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 2),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.RichText(
                textDirection: pw.TextDirection.rtl,
                textAlign: pw.TextAlign.right,
                text: pw.TextSpan(
                  children: [
                    pw.TextSpan(
                      text: 'الصلاحيات في النظام المحاسبي: ',
                      style: pw.TextStyle(
                        font: arabicBoldFont,
                        fontSize: 9,
                        color: legalNavy,
                      ),
                    ),
                    if (entries.isNotEmpty)
                      pw.TextSpan(
                        text: entries.first,
                        style: pw.TextStyle(
                          font: arabicFont,
                          fontSize: 9,
                          color: legalInk,
                        ),
                      ),
                  ],
                ),
              ),
              for (final entry in entries.skip(1))
                pw.Padding(
                  padding: const pw.EdgeInsets.only(right: 8, top: 1),
                  child: pw.Text(
                    '– $entry',
                    textDirection: pw.TextDirection.rtl,
                    textAlign: pw.TextAlign.right,
                    style: pw.TextStyle(
                      font: arabicFont,
                      fontSize: 9,
                      color: legalInk,
                    ),
                  ),
                ),
            ],
          ),
        );
      }
      pw.Widget dataTable(
        String title,
        List<String> headers,
        List<Map<String, dynamic>> rows,
        List<String> keys,
      ) {
        String fieldValue(Map<String, dynamic> row, String key) {
          final raw = row[key]?.toString().trim() ?? '';
          if (raw.isEmpty) return '—';
          return key == 'date' || key.endsWith('_date') ? _pdfDate(raw) : raw;
        }

        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            sectionTitle(title),
            if (rows.isEmpty)
              paragraph('لا توجد بيانات مدخلة لهذا البند.')
            else
              for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) ...[
                if (rows.length > 1)
                  paragraph('البند رقم ${_arabicDigits('${rowIndex + 1}')}'),
                pw.Container(
                  margin: const pw.EdgeInsets.only(bottom: 5),
                  padding: const pw.EdgeInsets.only(bottom: 5),
                  decoration: pw.BoxDecoration(
                    border: pw.Border(
                      bottom: pw.BorderSide(color: legalBorder, width: .35),
                    ),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                    children: [
                      for (var index = 0; index < keys.length; index++)
                        factCell(
                          headers[index],
                          fieldValue(rows[rowIndex], keys[index]),
                        ),
                    ],
                  ),
                ),
              ],
          ],
        );
      }
      pw.Widget custodyTable() {
        pw.Widget cell(String text, {bool heading = false}) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: pw.Text(
            text,
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              font: heading ? arabicBoldFont : arabicFont,
              fontSize: heading ? 8.5 : 8,
              color: heading ? legalNavy : legalInk,
            ),
          ),
        );
        String fieldValue(Map<String, dynamic> row, String key) {
          final raw = row[key]?.toString().trim() ?? '';
          if (raw.isEmpty) return '—';
          return key.endsWith('_date') ? _pdfDate(raw) : raw;
        }

        final rows = <pw.TableRow>[
          pw.TableRow(
            decoration: pw.BoxDecoration(color: legalLight),
            children: [
              cell('تاريخ التسليم', heading: true),
              cell('اسم/توقيع المستلم', heading: true),
              cell('الحالة', heading: true),
              cell('البند', heading: true),
            ],
          ),
          if (custodyItems.isEmpty)
            pw.TableRow(
              children: [
                cell(''),
                cell(''),
                cell(''),
                cell('لا توجد بيانات مدخلة.'),
              ],
            )
          else
            for (final item in custodyItems)
              pw.TableRow(
                children: [
                  cell(fieldValue(item, 'delivery_date')),
                  cell(fieldValue(item, 'receiver_signature')),
                  cell(fieldValue(item, 'condition')),
                  cell(fieldValue(item, 'item')),
                ],
              ),
        ];
        return pw.Inseparable(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              sectionTitle('عاشراً: الملاحق'),
              sectionTitle('جدول العهدة'),
              pw.Table(
                border: pw.TableBorder.all(color: legalBorder, width: .45),
                defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
                columnWidths: const {
                  0: pw.FlexColumnWidth(.95),
                  1: pw.FlexColumnWidth(1.3),
                  2: pw.FlexColumnWidth(.8),
                  3: pw.FlexColumnWidth(1.0),
                },
                children: rows,
              ),
            ],
          ),
        );
      }
      pw.Widget signatureBlock(
        String party,
        String name,
        Uint8List? imageBytes,
        String signatureDate,
        {bool includeStamp = false}
      ) => pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text(
              party,
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                font: arabicBoldFont,
                fontSize: 10,
                color: legalNavy,
              ),
            ),
            pw.SizedBox(height: 4),
            factCell('الاسم', name),
            pw.Text(
              'التوقيع',
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                font: arabicBoldFont,
                fontSize: 9,
                color: legalNavy,
              ),
            ),
            if (imageBytes != null)
              pw.Container(
                height: 34,
                alignment: pw.Alignment.center,
                child: pw.Image(pw.MemoryImage(imageBytes), fit: pw.BoxFit.contain),
              )
            else
              pw.Container(
                height: 34,
                decoration: pw.BoxDecoration(
                  border: pw.Border(
                    bottom: pw.BorderSide(color: legalBorder, width: .55),
                  ),
                ),
              ),
            if (includeStamp) ...[
              pw.SizedBox(height: 4),
              pw.Text(
                'الختم',
                textDirection: pw.TextDirection.rtl,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(
                  font: arabicBoldFont,
                  fontSize: 9,
                  color: legalNavy,
                ),
              ),
              pw.Container(
                height: 24,
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: legalBorder, width: .5),
                ),
              ),
            ],
            pw.SizedBox(height: 4),
            pw.Text(
              'التاريخ: ${signatureDate.isEmpty ? 'غير محدد' : _pdfDate(signatureDate)}',
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(font: arabicFont, fontSize: 9, color: legalInk),
            ),
          ],
        ),
      );

      const brandName = 'مؤسسة الشاعري للتجارة العامة';
      const englishBrandName = 'Al-Shaeri General Trading Est.';
      pw.Widget headerMetadata(String label, String text) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 2),
        child: pw.RichText(
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.left,
          text: pw.TextSpan(
            children: [
              pw.TextSpan(
                text: '$label: ',
                style: pw.TextStyle(
                  font: arabicBoldFont,
                  fontSize: 8.5,
                  color: legalNavy,
                ),
              ),
              pw.TextSpan(
                text: text,
                style: pw.TextStyle(
                  font: arabicFont,
                  fontSize: 8.5,
                  color: legalInk,
                ),
              ),
            ],
          ),
        ),
      );

      pdf.addPage(
        pw.MultiPage(
          pageTheme: pw.PageTheme(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.fromLTRB(57, 57, 57, 57),
            textDirection: pw.TextDirection.rtl,
            theme: pdfTheme,
            buildBackground: (_) => pw.Container(
              margin: const pw.EdgeInsets.all(13),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: legalMuted, width: .65),
              ),
            ),
          ),
          textDirection: pw.TextDirection.rtl,
          header: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Row(
                textDirection: pw.TextDirection.rtl,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Expanded(
                    child: pw.Row(
                      textDirection: pw.TextDirection.rtl,
                      crossAxisAlignment: pw.CrossAxisAlignment.center,
                      children: [
                        if (theme.logo != null)
                          pw.SizedBox(
                            width: 38,
                            height: 38,
                            child: pw.Image(theme.logo!, fit: pw.BoxFit.contain),
                          ),
                        if (theme.logo != null) pw.SizedBox(width: 8),
                        pw.Expanded(
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                            children: [
                              pw.Text(
                                brandName,
                                textDirection: pw.TextDirection.rtl,
                                textAlign: pw.TextAlign.right,
                                style: pw.TextStyle(
                                  font: arabicBoldFont,
                                  fontSize: 12,
                                  color: legalNavy,
                                ),
                              ),
                              if (englishBrandName.isNotEmpty)
                                pw.Text(
                                  englishBrandName,
                                  textDirection: pw.TextDirection.ltr,
                                  textAlign: pw.TextAlign.right,
                                  style: pw.TextStyle(
                                    font: theme.latinBold,
                                    fontSize: 7.5,
                                    color: legalMuted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 16),
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                      children: [
                        headerMetadata('رقم الاتفاقية', ltr(agreementNo)),
                        headerMetadata(
                          'تاريخ التحرير',
                          ltr(_pdfDate(document['document_date'] ?? DateTime.now().toIso8601String())),
                        ),
                        headerMetadata('حالة الاعتماد', agreementState),
                      ],
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 6),
              pw.Container(height: .7, color: legalNavy),
            ],
          ),
          footer: (context) => pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            children: [
              pw.Container(height: .55, color: legalBorder),
              pw.SizedBox(height: 4),
              pw.Row(
                textDirection: pw.TextDirection.rtl,
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'اتفاقية رقم ${ltr(agreementNo)}',
                    textDirection: pw.TextDirection.rtl,
                    style: pw.TextStyle(font: arabicFont, fontSize: 8, color: legalMuted),
                  ),
                  pw.Text(
                    'صفحة ${context.pageNumber} من ${context.pagesCount}',
                    textDirection: pw.TextDirection.rtl,
                    style: pw.TextStyle(font: arabicFont, fontSize: 8, color: legalMuted),
                  ),
                ],
              ),
            ],
          ),
          build: (_) => [
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 3, bottom: 2),
              child: pw.Text(
                'اتفاقية عمل',
                textDirection: pw.TextDirection.rtl,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  font: arabicBoldFont,
                  fontSize: 17,
                  color: legalNavy,
                ),
              ),
            ),
            pw.Container(height: .8, color: legalBorder),
            pw.SizedBox(height: 7),
            paragraph('حُررت هذه الاتفاقية في مدينة ${value(document, 'city')} بتاريخ ${_pdfDate(document['document_date'])}، وتم الاتفاق والتراضي بين الطرفين الآتيين على الشروط والأحكام الواردة أدناه.'),
            factsSection('أولاً: بيانات الطرفين — الطرف الأول: صاحب العمل', [
              ('اسم المنشأة', value(employer, 'name')),
              ('اسم الممثل', value(employer, 'representative_name')),
              ('صفة الممثل', value(employer, 'representative_title')),
              ('العنوان', value(employer, 'address')),
              ('رقم السجل التجاري', value(employer, 'commercial_registration', '—')),
              ('الهاتف', value(employer, 'phone', '—')),
              ('البريد الإلكتروني', value(employer, 'email', '—')),
            ]),
            factsSection('الطرف الثاني: الموظف', [
              ('الاسم الكامل', employeeName.isEmpty ? 'غير محدد' : employeeName),
              ('الجنسية', value(employee, 'nationality')),
              ('رقم البطاقة', value(employee, 'identity_number')),
              ('تاريخ الميلاد', _pdfDate(employee['birth_date'])),
              ('المؤهل', value(employee, 'qualification', '—')),
              ('العنوان', value(employee, 'address')),
              ('الهاتف', value(employee, 'phone')),
              ('البريد الإلكتروني', value(employee, 'email', '—')),
            ]),
            factsSection('ثانياً: الوظيفة والمهام', [
              ('المسمى الوظيفي', agreementTitle),
              ('القسم أو الإدارة', value(job, 'department', '—')),
              ('المسؤول المباشر', value(job, 'direct_supervisor', '—')),
              ('مكان العمل', value(job, 'workplace')),
            ]),
            permissionDetails(value(job, 'accounting_system_permissions', 'بحسب الصلاحيات التي تعتمدها المنشأة')),
            if (responsibilities.isEmpty)
              paragraph('المهام: وفق ما تكلف به الإدارة ضمن طبيعة الوظيفة.')
            else
              for (var index = 0; index < responsibilities.length; index++)
                responsibilityLine(index, responsibilities[index]),
            factsSection('ثالثاً: مدة العقد وفترة التجربة', [
              ('نوع العقد', contractTypeLabel),
              ('تاريخ البداية', effectiveFrom),
              ('تاريخ النهاية', effectiveTo ?? 'غير محدد (عقد غير محدد المدة)'),
              ('إشعار التجديد بالأيام', value(term, 'renewal_notice_days', '—')),
              ('مدة التجربة بالأشهر', value(term, 'probation_months')),
              ('إشعار الإنهاء في التجربة بالأيام', value(term, 'probation_termination_notice_days', '—')),
            ]),
            factsSection('رابعاً: الأجر والمزايا', [
              ('الراتب الأساسي', '${value(compensation, 'base_salary', detail('salary_amount'))} $currency'),
              ('دورية الصرف', paymentCycle),
              ('يوم الصرف الشهري', value(compensation, 'monthly_pay_day')),
              ('طريقة الصرف', compensation['payment_method'] == 'cash' ? 'نقدًا' : compensation['payment_method'] == 'bank' ? 'تحويل بنكي' : 'غير محددة'),
              ('بدل السكن', '${value(compensation, 'housing_allowance', '0')} $currency'),
              ('بدل المواصلات', '${value(compensation, 'transport_allowance', '0')} $currency'),
              ('بدل الاتصال', '${value(compensation, 'phone_allowance', '0')} $currency'),
              ('المكافأة أو العمولة', '${value(compensation, 'bonus_name', '—')} · ${value(compensation, 'bonus_amount', '0')} $currency'),
              ('دورية مراجعة الراتب', salaryReviewCycleLabel(value(compensation, 'salary_review_cycle', ''))),
              ('الاشتراك في التأمينات', compensation['social_insurance'] == true ? 'نعم' : compensation['social_insurance'] == false ? 'لا' : 'غير محدد'),
            ]),
            dataTable('البدلات الأخرى', const ['اسم البدل', 'المبلغ'], otherAllowances, const ['name', 'amount']),
            factsSection('خامساً: ساعات العمل والإجازات', [
              ('ساعات العمل اليومية', value(schedule, 'daily_hours', 'غير محددة')),
              ('وقت البداية', _pdfTime(value(schedule, 'start_time'))),
              ('وقت النهاية', _pdfTime(value(schedule, 'end_time'))),
              ('أيام الراحة الأسبوعية', restDays),
              ('نسبة أجر العمل الإضافي', '${value(schedule, 'overtime_rate', '—')}%'),
              ('الإجازة السنوية بالأيام', value(schedule, 'annual_leave_days', detail('annual_leave'))),
              ('وقت الراحة اليومي', _pdfTimeRange(detail('break_time', 'وفق جدول العمل'))),
            ]),
            dataTable('الإجازات الأخرى', const ['نوع الإجازة', 'الأيام'], otherLeaves, const ['type', 'days']),
            factsSection('سادساً: السرية وعدم المنافسة', [
              ('مدة السرية بعد الانتهاء بالسنوات', value(confidentiality, 'duration_years')),
              ('بند عدم المنافسة', confidentiality['non_compete_enabled'] == true ? 'مفعّل' : 'غير مفعّل'),
              if (confidentiality['non_compete_enabled'] == true) ...[
                ('مدة عدم المنافسة', value(confidentiality, 'non_compete_years')),
                ('النطاق الجغرافي والنشاط', value(confidentiality, 'non_compete_scope')),
                ('المقابل المالي', '${value(confidentiality, 'non_compete_compensation')} $currency'),
              ],
            ]),
            paragraph('يلتزم الموظف بحماية أسرار المنشأة وعملائها وعدم إفشائها أو استخدامها خارج أغراض العمل، ويخضع تطبيق شرط عدم المنافسة للأنظمة واجبة التطبيق.'),
            factsSection('سابعاً: الأداء والتدريب', [
              ('دورية تقييم الأداء بالأشهر', value(performance, 'evaluation_cycle_months', '—')),
              ('تحمّل المنشأة تكلفة التدريب', performance['training_cost_covered_by_employer'] == true ? 'نعم' : performance['training_cost_covered_by_employer'] == false ? 'لا' : 'غير محدد'),
              ('الالتزام بالبقاء بعد التدريب', value(performance, 'post_training_retention', 'لا يوجد شرط إضافي')),
            ]),
            factsSection('ثامناً: الإنهاء والمستحقات وتسوية النزاعات', [
              ('مدة الإشعار المتبادل بالأيام', value(termination, 'mutual_notice_days', detail('termination_notice'))),
              ('مهلة تسوية المستحقات بالأيام', value(termination, 'settlement_days')),
              ('تسليم شهادة الخبرة', termination['experience_certificate'] == true ? 'نعم' : termination['experience_certificate'] == false ? 'لا' : 'غير محدد'),
              ('التسوية الودية (أيام)', value(disputes, 'amicable_settlement_days', '—')),
              ('الجهة المختصة / المدينة', value(disputes, 'competent_authority_and_city')),
              ('عدد النسخ', value(document, 'copies_count', '2')),
            ]),
            section('تاسعاً: أحكام عامة',
                '${detail('seasonal_terms', 'تسري ترتيبات العمل في المواسم والعطل وفق الجدول المعتمد لدى المنشأة.')}. ${detail('additional_conditions', 'يخضع الموظف للسياسات والتعليمات الداخلية المعتمدة.')} وتُعد الملاحق جزءًا من الاتفاقية. تفسر وتنفذ وفق الأنظمة النافذة لدى جهة الاختصاص المبينة أعلاه، وعند التعارض تسود أحكام النظام.'),
            custodyTable(),
            dataTable('ملحقات التعديل', const ['نص التعديل', 'التاريخ', 'توقيع الطرف الأول', 'توقيع الطرف الثاني'], amendments, const ['text', 'date', 'party_one_signature', 'party_two_signature']),
            pw.Inseparable(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  sectionTitle('التوقيعات'),
                  pw.Container(
                    padding: const pw.EdgeInsets.all(10),
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(color: legalBorder, width: .55),
                    ),
                    child: pw.Row(
                      textDirection: pw.TextDirection.rtl,
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        signatureBlock(
                          'الطرف الأول: صاحب العمل',
                          value(employer, 'representative_name'),
                          employerSignatureBytes,
                          employerSignature['date']?.toString() ?? '',
                          includeStamp: true,
                        ),
                        pw.SizedBox(width: 18),
                        signatureBlock(
                          'الطرف الثاني: الموظف',
                          employeeName,
                          employeeSignatureBytes,
                          employeeSignature['date']?.toString() ?? '',
                        ),
                      ],
                    ),
                  ),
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
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return '—';
    DateTime? date = DateTime.tryParse(text);
    final dayFirst = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$')
        .firstMatch(text);
    if (date == null && dayFirst != null) {
      date = DateTime(
        int.parse(dayFirst.group(3)!),
        int.parse(dayFirst.group(2)!),
        int.parse(dayFirst.group(1)!),
      );
      if (date.day.toString() != int.parse(dayFirst.group(1)!).toString() ||
          date.month.toString() != int.parse(dayFirst.group(2)!).toString()) {
        return text;
      }
    }
    if (date == null) return text;
    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/'
        '${date.year.toString().padLeft(4, '0')}';
  }

  String _pdfTime(String value) {
    final text = value.trim();
    if (text.isEmpty || text == 'غير محدد' || text == '—') return '—';
    if (RegExp(r'^(0?[1-9]|1[0-2]):[0-5][0-9]\s*(ص|م)$').hasMatch(text)) {
      return text;
    }
    final match = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$').firstMatch(text);
    if (match == null) return text;
    final hour24 = int.parse(match.group(1)!);
    final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
    final hour = hour12.toString().padLeft(2, '0');
    final period = hour24 < 12 ? 'ص' : 'م';
    return '$hour:${match.group(2)} $period';
  }

  String _pdfTimeRange(String value) {
    final text = value.trim();
    if (text.isEmpty || text == 'غير محدد') return 'وفق جدول العمل';
    return text.replaceAllMapped(
      RegExp(r'(?<!\d)([01]?\d|2[0-3]):([0-5]\d)(?:\s*([صم](?:\s*[صم])*))?(?!\d)'),
      (match) {
        final rawHour = match.group(1)!;
        final minute = match.group(2)!;
        final marker = (match.group(3) ?? '').replaceAll(RegExp(r'\s+'), '');
        if (marker.isEmpty) return _pdfTime('$rawHour:$minute');
        final hour24 = int.parse(rawHour);
        final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
        return '${hour12.toString().padLeft(2, '0')}:$minute ${marker[marker.length - 1]}';
      },
    );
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
    DateTime? firstDate,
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
      firstDate: earliest ?? firstDate ?? DateTime(1900),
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
      titleBarActions: _has('employee_agreements.manage')
          ? TextButton.icon(
              onPressed: _busy ? null : _fillSampleAgreement,
              icon: const Icon(Icons.description_outlined, size: 18),
              label: const Text('نموذج'),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.navy,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
            )
          : null,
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
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle('1. بيانات صاحب العمل'),
          _extraField('employer_name', 'اسم المنشأة', required: true),
          Row(children: [
            Expanded(child: _extraField('employer_registration', 'رقم السجل التجاري', required: true)),
            const SizedBox(width: 8),
            Expanded(child: _extraField('representative_name', 'اسم الممثل', required: true)),
          ]),
          Row(children: [
            Expanded(child: _extraField('representative_title', 'صفة الممثل', required: true)),
            const SizedBox(width: 8),
            Expanded(child: _extraField('employer_phone', 'هاتف المنشأة')),
          ]),
          _extraField('employer_address', 'عنوان المنشأة', required: true, maxLines: 2),
          _extraField('employer_email', 'بريد المنشأة', validator: (v) => _emailValidator(v)),

          _sectionTitle('2. بيانات الموظف'),
          _requiredChoiceField(
            'الاسم الكامل',
            _membershipId,
            _members.map((m) => (m['id'].toString(), '${m['display_name']}${m['employee_no'] == null ? '' : ' · ${m['employee_no']}'}')).toList(),
            (v) => setState(() => _membershipId = v),
          ),
          _requiredChoiceField(
            'الجنسية',
            _nationality,
            const [('يمني', 'يمني'), ('سعودي', 'سعودي'), ('أخرى', 'أخرى')],
            (v) => setState(() => _nationality = v),
          ),
          if (_nationality == 'أخرى') _extraField('employee_nationality', 'حدد الجنسية', required: true),
          Row(children: [
            Expanded(child: _extraField('employee_card_number', 'رقم البطاقة', required: true)),
            const SizedBox(width: 8),
            Expanded(child: _dateChoice(_dateOfBirth, 'تاريخ الميلاد', firstDate: DateTime(1900))),
          ]),
          _extraField('employee_qualification', 'المؤهل'),
          _extraField('employee_address', 'عنوان الموظف', required: true, maxLines: 2),
          Row(children: [
            Expanded(child: _extraField('employee_phone', 'هاتف الموظف', required: true)),
            const SizedBox(width: 8),
            Expanded(child: _extraField('employee_email', 'البريد الإلكتروني', validator: (v) => _emailValidator(v))),
          ]),

          _sectionTitle('3. بيانات الاتفاقية'),
          Row(children: [
            Expanded(child: _field(_no, 'رقم الاتفاقية (تلقائي)', required: true, readOnly: true, textAlign: TextAlign.center)),
            const SizedBox(width: 8),
            Expanded(child: _dateChoice(_documentDate, 'تاريخ التحرير', required: true, validator: (v) => _dateFieldValidator(v))),
          ]),
          _extraField('agreement_city', 'مدينة التحرير', required: true),
          DropdownButtonFormField<String>(
            value: 'draft',
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'حالة الاتفاقية',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 'draft', child: Text('مسودة')),
              DropdownMenuItem(value: 'signed', child: Text('موقعة')),
              DropdownMenuItem(value: 'active', child: Text('سارية')),
              DropdownMenuItem(value: 'expired', child: Text('منتهية')),
            ],
            onChanged: null,
          ),
          const Text('تتغير الحالة وفق مسار الاعتماد والقبول؛ لا يمكن تجاوز مراحله يدويًا.', textAlign: TextAlign.right, style: TextStyle(fontSize: 11)),

          _sectionTitle('4. الوظيفة والمهام'),
          _extraField('job_title', 'المسمى الوظيفي', required: true),
          Row(children: [
            Expanded(child: _extraField('department', 'القسم أو الإدارة')),
            const SizedBox(width: 8),
            Expanded(child: _extraField('supervisor', 'المسؤول المباشر')),
          ]),
          _extraField('workplace', 'مكان العمل', required: true),
          _taskListEditor(),
          _extraField('accounting_permissions', 'الصلاحيات المحاسبية', maxLines: 2),

          _sectionTitle('5. المدة والتجربة'),
          _choiceField('نوع العقد', _contractType, const [
            ('fixed', 'محدد المدة'), ('indefinite', 'غير محدد'),
          ], (value) => setState(() {
            _contractType = value;
            if (value == 'indefinite') _to.clear();
          })),
          Row(children: [
            Expanded(child: _dateChoice(_from, 'تاريخ البداية', required: true, validator: (v) => _dateFieldValidator(v))),
            const SizedBox(width: 8),
            Expanded(child: _dateChoice(_to, 'تاريخ النهاية', required: _contractType == 'fixed', earliest: DateTime.tryParse(_from.text), validator: (v) {
              if (_contractType == 'fixed' && (v == null || v.trim().isEmpty)) return 'تاريخ النهاية مطلوب للعقد المحدد';
              return _dateFieldValidator(v, after: _from.text);
            })),
          ]),
          Row(children: [
            Expanded(child: _extraField('renewal_notice_days', 'إشعار التجديد (أيام)', number: true, integer: true, minimum: 0)),
            const SizedBox(width: 8),
            Expanded(child: _extraField('probation_months', 'مدة التجربة (أشهر)', required: true, number: true, integer: true, minimum: 0)),
          ]),
          _extraField('probation_notice_days', 'إشعار التجربة (أيام)', number: true, integer: true, minimum: 0),

          _sectionTitle('6. الأجر والمزايا'),
          Row(children: [
            Expanded(flex: 2, child: _field(_salaryAmount, 'الراتب الأساسي', required: true, keyboardType: const TextInputType.numberWithOptions(decimal: true), validator: (v) => _numberValidator(v, required: true, minimum: 0))),
            const SizedBox(width: 8),
            Expanded(child: _choiceField('العملة', _currencyCode, const [
              ('YER', 'ر.ي'), ('USD', 'USD'), ('SAR', 'ر.س'),
            ], (v) => setState(() => _currencyCode = v))),
          ]),
          Row(children: [
            Expanded(child: _extraField('housing_allowance', 'بدل السكن', number: true, minimum: 0)),
            const SizedBox(width: 8),
            Expanded(child: _extraField('transport_allowance', 'بدل المواصلات', number: true, minimum: 0)),
          ]),
          Row(children: [
            Expanded(child: _extraField('phone_allowance', 'بدل الاتصال', number: true, minimum: 0)),
            const SizedBox(width: 8),
            Expanded(child: _extraField('pay_day', 'يوم الصرف (1–31)', required: true, number: true, integer: true, minimum: 1, maximum: 31)),
          ]),
          _dataRows('بدلات أخرى (الاسم والمبلغ)', _otherAllowances, const [('name', 'اسم البدل'), ('amount', 'المبلغ')]),
          Row(children: [
            Expanded(child: _choiceField('طريقة الصرف', _paymentMethod, const [('bank', 'تحويل بنكي'), ('cash', 'نقدًا')], (v) => setState(() => _paymentMethod = v))),
            const SizedBox(width: 8),
            Expanded(child: _choiceField('مراجعة الراتب', _salaryReviewCycle, const [('none', 'لا يوجد'), ('quarterly', 'ربع سنوية'), ('semiannual', 'نصف سنوية'), ('annual', 'سنوية')], (v) => setState(() => _salaryReviewCycle = v))),
          ]),
          Row(children: [
            Expanded(child: _extraField('bonus_name', 'المكافأة أو العمولة')),
            const SizedBox(width: 8),
            Expanded(child: _extraField('bonus_amount', 'مبلغ المكافأة', number: true, minimum: 0)),
          ]),
          _yesNoField('الاشتراك في التأمينات', _socialInsurance, (v) => setState(() => _socialInsurance = v)),

          _sectionTitle('7. الدوام والإجازات'),
          Row(children: [
            Expanded(child: _extraField('daily_work_hours', 'ساعات العمل اليومية', required: true, number: true, minimum: 0.1, maximum: 24)),
            const SizedBox(width: 8),
            Expanded(child: _extraField('overtime_rate', 'أجر الإضافي (%)', number: true, minimum: 0)),
          ]),
          Row(children: [
            Expanded(child: _field(
              _extra['work_start_time']!,
              'بداية الدوام (ص/م)',
              required: true,
              readOnly: true,
              textAlign: TextAlign.center,
              onTap: () => _pickWorkTime(_extra['work_start_time']!),
              suffixIcon: IconButton(
                tooltip: 'اختيار وقت البداية',
                onPressed: () => _pickWorkTime(_extra['work_start_time']!),
                icon: const Icon(Icons.access_time),
              ),
              validator: _timeValidator,
            )),
            const SizedBox(width: 8),
            Expanded(child: _field(
              _extra['work_end_time']!,
              'نهاية الدوام (ص/م)',
              required: true,
              readOnly: true,
              textAlign: TextAlign.center,
              onTap: () => _pickWorkTime(_extra['work_end_time']!),
              suffixIcon: IconButton(
                tooltip: 'اختيار وقت النهاية',
                onPressed: () => _pickWorkTime(_extra['work_end_time']!),
                icon: const Icon(Icons.access_time),
              ),
              validator: _timeValidator,
            )),
          ]),
          _field(_breakTime, 'وقت الراحة (اختياري)'),
          _restDayPicker(),
          Row(children: [
            Expanded(child: _field(_annualLeave, 'الإجازة السنوية (أيام)', required: true, keyboardType: TextInputType.number, validator: (v) => _numberValidator(v, required: true, integer: true, minimum: 0))),
            const SizedBox(width: 8),
            Expanded(child: _field(_workingDays, 'أيام العمل (اختياري)')),
          ]),
          _dataRows('إجازات أخرى (النوع والأيام)', _otherLeaves, const [('type', 'نوع الإجازة'), ('days', 'عدد الأيام')]),

          _sectionTitle('8. السرية وعدم المنافسة'),
          _extraField('confidentiality_years', 'مدة السرية (سنوات)', required: true, number: true, integer: true, minimum: 0),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('تفعيل بند عدم المنافسة'),
            value: _nonCompeteEnabled,
            onChanged: (value) => setState(() => _nonCompeteEnabled = value),
          ),
          if (_nonCompeteEnabled) ...[
            Row(children: [
              Expanded(child: _extraField('non_compete_years', 'المدة (سنوات)', required: true, number: true, integer: true, minimum: 1)),
              const SizedBox(width: 8),
              Expanded(child: _extraField('non_compete_compensation', 'المقابل المالي', required: true, number: true, minimum: 0)),
            ]),
            _extraField('non_compete_scope', 'النطاق الجغرافي والنشاط', required: true, maxLines: 2),
          ],

          _sectionTitle('9. الأداء والتدريب'),
          _extraField('evaluation_months', 'دورية التقييم (أشهر)', number: true, integer: true, minimum: 1),
          _yesNoField('تحمل المنشأة تكلفة التدريب', _trainingCovered, (v) => setState(() => _trainingCovered = v)),
          _extraField('training_retention', 'الالتزام بالبقاء بعد التدريب', maxLines: 2),

          _sectionTitle('10. الإنهاء والمستحقات'),
          Row(children: [
            Expanded(child: _extraField('mutual_notice_days', 'الإشعار المتبادل (أيام)', required: true, number: true, integer: true, minimum: 0)),
            const SizedBox(width: 8),
            Expanded(child: _extraField('settlement_days', 'تسوية المستحقات (أيام)', required: true, number: true, integer: true, minimum: 0)),
          ]),
          _yesNoField('تسليم شهادة الخبرة', _experienceCertificate, (v) => setState(() => _experienceCertificate = v)),

          _sectionTitle('11. النزاعات'),
          Row(children: [
            Expanded(child: _extraField('amicable_days', 'التسوية الودية (أيام)', number: true, integer: true, minimum: 0)),
            const SizedBox(width: 8),
            Expanded(child: _extraField('copies_count', 'عدد النسخ', required: true, number: true, integer: true, minimum: 1)),
          ]),
          _extraField('jurisdiction', 'الجهة المختصة / المدينة', required: true),

          _sectionTitle('12. الملحقات'),
          _dataRows('جدول العهدة', _custodyItems, const [
            ('item', 'البند'), ('condition', 'الحالة'), ('delivery_date', 'تاريخ التسليم'), ('receiver_signature', 'توقيع/اسم المستلم'),
          ]),
          _dataRows('ملحقات التعديل', _amendments, const [
            ('text', 'نص التعديل'), ('date', 'التاريخ'), ('party_one_signature', 'توقيع الطرف الأول'), ('party_two_signature', 'توقيع الطرف الثاني'),
          ]),
          _field(_seasonalTerms, 'أحكام المواسم (اختياري)', maxLines: 2),
          _field(_additionalConditions, 'شروط إضافية', maxLines: 2),
          _sectionTitle('التوقيع'),
          _SignaturePad(
            title: 'توقيع المنشأة *',
            onChanged: (bytes) => setState(() {
              _employerSignature = bytes;
              _signatureError = null;
            }),
          ),
          _dateChoice(_employerSignatureDate, 'تاريخ توقيع المنشأة', required: true, validator: _signatureDateValidator),
          _SignaturePad(
            title: 'توقيع الموظف *',
            onChanged: (bytes) => setState(() {
              _employeeSignature = bytes;
              _signatureError = null;
            }),
          ),
          _dateChoice(_employeeSignatureDate, 'تاريخ توقيع الموظف', required: true, validator: _signatureDateValidator),
          if (_signatureError != null) _message(_signatureError!, Colors.red),
          FilledButton.icon(
            onPressed: _saving || _loadingAgreementNumber ? null : _create,
            icon: const Icon(Icons.save_outlined),
            label: const Text('حفظ الاتفاقية كمسودة'),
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
    VoidCallback? onTap,
    Widget? suffixIcon,
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: TextFormField(
      controller: c,
      maxLines: maxLines,
      readOnly: readOnly,
      onTap: onTap,
      textAlign: textAlign,
      keyboardType: keyboardType,
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        labelStyle: const TextStyle(fontSize: 12),
        border: const OutlineInputBorder(),
        suffixIcon: suffixIcon,
      ),
      validator:
          validator ??
          (s) => required && (s == null || s.trim().length < minLength)
              ? 'أدخل بيانات صحيحة'
              : null,
    ),
  );

  Widget _dateField(
    TextEditingController controller,
    String label, {
    bool required = false,
    DateTime? earliest,
    DateTime? firstDate,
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
        firstDate: firstDate,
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
            firstDate: firstDate,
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
    for (final controller in _extra.values) {
      controller.dispose();
    }
    for (final controller in [
      _dateOfBirth,
      _documentDate,
      _employerSignatureDate,
      _employeeSignatureDate,
      _newTask,
    ]) {
      controller.dispose();
    }
    for (final rows in [_otherAllowances, _otherLeaves, _custodyItems, _amendments]) {
      for (final row in rows) {
        for (final controller in row.values) {
          controller.dispose();
        }
      }
    }
    super.dispose();
  }
}

class _SignaturePad extends StatefulWidget {
  const _SignaturePad({required this.title, required this.onChanged});
  final String title;
  final ValueChanged<Uint8List?> onChanged;

  @override
  State<_SignaturePad> createState() => _SignaturePadState();
}

class _SignaturePadState extends State<_SignaturePad> {
  final List<Offset?> _points = [];
  Size _size = Size.zero;

  Offset _normalized(Offset point) => Offset(
    (_size.width == 0 ? 0 : point.dx / _size.width).clamp(0, 1).toDouble(),
    (_size.height == 0 ? 0 : point.dy / _size.height).clamp(0, 1).toDouble(),
  );

  void _start(DragStartDetails details) {
    setState(() => _points.add(_normalized(details.localPosition)));
  }

  void _update(DragUpdateDetails details) {
    setState(() => _points.add(_normalized(details.localPosition)));
  }

  Future<void> _finish(DragEndDetails details) async {
    setState(() => _points.add(null));
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 640, 160));
    canvas.drawColor(Colors.white, BlendMode.src);
    _SignaturePainter(_points).paint(canvas, const Size(640, 160));
    final picture = recorder.endRecording();
    final image = await picture.toImage(1280, 320);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (!mounted || byteData == null) return;
    widget.onChanged(byteData.buffer.asUint8List());
  }

  void _clear() {
    setState(_points.clear);
    widget.onChanged(null);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(widget.title, textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
            IconButton(
              tooltip: 'مسح التوقيع',
              visualDensity: VisualDensity.compact,
              onPressed: _clear,
              icon: const Icon(Icons.clear, size: 18),
            ),
          ],
        ),
        SizedBox(
          height: 105,
          child: LayoutBuilder(
            builder: (context, constraints) {
              _size = constraints.biggest;
              return GestureDetector(
                onPanStart: _start,
                onPanUpdate: _update,
                onPanEnd: _finish,
                child: CustomPaint(
                  size: constraints.biggest,
                  painter: _SignaturePainter(_points),
                  child: const SizedBox.expand(),
                ),
              );
            },
          ),
        ),
        const Divider(height: 1),
      ],
    ),
  );
}

class _SignaturePainter extends CustomPainter {
  const _SignaturePainter(this.points);
  final List<Offset?> points;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    Path? path;
    for (final point in points) {
      if (point == null) {
        if (path != null) canvas.drawPath(path, paint);
        path = null;
      } else {
        final x = point.dx * size.width;
        final y = point.dy * size.height;
        if (path == null) {
          path = Path()..moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
    }
    if (path != null) canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _SignaturePainter oldDelegate) => true;
}
