import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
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

class _AgreementsScreenState extends State<AgreementsScreen>
    with SingleTickerProviderStateMixin {
  final _db = Supabase.instance.client;
  bool _busy = true;
  bool _saving = false;
  late final TabController _tabs;
  bool _changeFlowAvailable = true;
  String? _editingAgreementId;
  bool _editingAcceptedAgreement = false;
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
  int _signaturePadEpoch = 0;
  bool _showAllAgreementSections = false;
  final Map<int, ExpansionTileController> _agreementSectionControllers = {};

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

  Widget _agreementSection(int number, String title, List<Widget> fields) =>
      Container(
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [
            BoxShadow(
              color: Color(0x0D162D4D),
              blurRadius: 10,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            controller: _agreementSectionControllers.putIfAbsent(
              number,
              ExpansionTileController.new,
            ),
            maintainState: true,
            tilePadding: const EdgeInsetsDirectional.fromSTEB(14, 6, 14, 6),
            childrenPadding: const EdgeInsetsDirectional.fromSTEB(14, 0, 14, 14),
            title: Row(
              children: [
                Container(
                  width: 3,
                  height: 22,
                  decoration: BoxDecoration(
                    color: AppColors.navy,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$number. $title',
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      color: AppColors.navy,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            collapsedIconColor: AppColors.navy,
            iconColor: AppColors.navy,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            collapsedShape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            children: fields,
          ),
        ),
      );

  Widget _agreementFields(List<Widget> fields, {List<int>? flex}) =>
      LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth <= 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: fields,
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < fields.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  flex: flex != null && i < flex.length ? flex[i] : 1,
                  child: fields[i],
                ),
              ],
            ],
          );
        },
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
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          border: Border.all(
            color: state.hasError
                ? Theme.of(context).colorScheme.error
                : Theme.of(context).colorScheme.outline,
          ),
          borderRadius: BorderRadius.circular(14),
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
              spacing: 6,
              runSpacing: 6,
              children: const [
                ('السبت', 'السبت'),
                ('الأحد', 'الأحد'),
                ('الاثنين', 'الاثنين'),
                ('الثلاثاء', 'الثلاثاء'),
                ('الأربعاء', 'الأربعاء'),
                ('الخميس', 'الخميس'),
                ('الجمعة', 'الجمعة'),
              ].map((day) {
                final selected = _restDays.contains(day.$1);
                return InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() {
                    selected ? _restDays.remove(day.$1) : _restDays.add(day.$1);
                    state.didChange(_restDays);
                  }),
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 48),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
                    decoration: BoxDecoration(
                      color: selected ? AppColors.navy : Colors.white,
                      border: Border.all(
                        color: selected ? AppColors.navy : const Color(0xFFDFE5EC),
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      day.$2,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        color: selected ? Colors.white : AppColors.navy,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                );
              }).toList(),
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
                  helperText: 'اكتب رقم المهمة يدوياً ضمن النص، مثل: 1. إعداد القيود',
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
            _field(row[first.$1]!, first.$2, maxLines: first.$1 == 'text' ? 2 : 1),
          ];
          if (i + 1 < fields.length) {
            final second = fields[i + 1];
            pair.add(_field(row[second.$1]!, second.$2));
          }
          children.add(_agreementFields(pair));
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
    _tabs = TabController(length: 2, vsync: this);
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
      var changeFlowAvailable = true;
      List<Map<String, dynamic>> changeRequests = [];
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
        try {
          changeRequests = List<Map<String, dynamic>>.from(
            await _db
                .from('employee_agreement_change_requests')
                .select('id,agreement_id,base_version_id,proposed_version_id,request_type,status,requested_by,request_note,employee_note,proposed_effective_from,proposed_effective_to,requested_at,responded_at')
                .inFilter('agreement_id', ids)
                .order('requested_at', ascending: false)
                .limit(300),
          );
        } on PostgrestException catch (e) {
          if (e.code == '42P01' || e.code == 'PGRST205') {
            changeFlowAvailable = false;
          } else {
            rethrow;
          }
        }
      }
      final proposedVersionIds = changeRequests
          .map((request) => request['proposed_version_id'])
          .whereType<String>()
          .toSet()
          .toList();
      if (proposedVersionIds.isNotEmpty) {
        versions.addAll(List<Map<String, dynamic>>.from(
          await _db
              .from('employee_agreement_versions')
              .select('id,agreement_id,version_no,title,terms,responsibilities,content_hash,status,published_at')
              .inFilter('id', proposedVersionIds)
              .limit(300),
        ));
      }
      final byVersion = {for (final v in versions) v['id'].toString(): v};
      final responseByVersion = {
        for (final r in responses) r['version_id'].toString(): r,
      };
      final approvalByVersion = {
        for (final a in approvals) a['version_id'].toString(): a,
      };
      final proposedVersionById = {
        for (final version in versions) version['id'].toString(): version,
      };
      final requestsByAgreement = <String, List<Map<String, dynamic>>>{};
      for (final request in changeRequests) {
        request['proposed_version'] =
            proposedVersionById[request['proposed_version_id']?.toString()];
        requestsByAgreement
            .putIfAbsent(request['agreement_id'].toString(), () => [])
            .add(request);
      }
      for (final row in rows) {
        final v = byVersion[row['current_version_id']];
        row['version'] = v;
        row['response'] = v == null
            ? null
            : responseByVersion[v['id'].toString()];
        row['approval'] = v == null
            ? null
            : approvalByVersion[v['id'].toString()];
        row['change_requests'] = requestsByAgreement[row['id'].toString()] ?? [];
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
        _changeFlowAvailable = changeFlowAvailable;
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

  Map<String, dynamic> _agreementTerms(Map<String, dynamic> employee) {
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
    return {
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
          if (_employerSignature != null)
            'png_base64': base64Encode(_employerSignature!),
          'date': _employerSignatureDate.text.trim(),
        },
        'employee': {
          if (_employeeSignature != null)
            'png_base64': base64Encode(_employeeSignature!),
          'date': _employeeSignature == null ? '' : _employeeSignatureDate.text.trim(),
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
    };
  }

  void _resetAgreementForm() {
    _formKey.currentState?.reset();
    _title.text = 'اتفاقية عمل موظف';
    _from.text = DateTime.now().toIso8601String().substring(0, 10);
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
    _signatureError = null;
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
    _editingAgreementId = null;
    _editingAcceptedAgreement = false;
    _signaturePadEpoch++;
  }

  Future<void> _create() async {
    if (!_formKey.currentState!.validate() ||
        _membershipId == null ||
        _profile == null) return;
    if (_employerSignature == null ||
        (!_editingAcceptedAgreement && _employeeSignature == null)) {
      setState(() => _signatureError = _editingAcceptedAgreement
          ? 'أكمل توقيع صاحب العمل؛ موافقة الموظف على التعديل ستتم من حسابه.'
          : 'أكمل توقيع الطرفين قبل حفظ الاتفاقية.');
      return;
    }
    setState(() => _signatureError = null);
    final employee = _members.firstWhere(
      (member) => member['id'].toString() == _membershipId,
      orElse: () => <String, dynamic>{},
    );
    final terms = _agreementTerms(employee);
    final editingId = _editingAgreementId;
    final requestingAmendment = _editingAcceptedAgreement;
    final title = _extra['job_title']!.text.trim();
    final effectiveFrom = _from.text.trim();
    final effectiveTo = _contractType == 'fixed' ? _to.text.trim() : null;
    final saveMessage = requestingAmendment
        ? 'أُرسل طلب تعديل الاتفاقية للموظف؛ تبقى النسخة الحالية سارية حتى موافقته.'
        : editingId != null
            ? 'تم تحديث مسودة الاتفاقية.'
            : 'تم حفظ مسودة الاتفاقية. أرسلها للاعتماد ثم انشرها.';
    await _action(saveMessage, () async {
      if (editingId == null) {
        await _db.rpc('create_employee_agreement', params: {
          'p_organization_id': _value(_profile!, 'institutionId', 'institution_id'),
          'p_membership_id': _membershipId,
          'p_agreement_no': _no.text.trim(),
          'p_title': title,
          'p_terms': terms,
          'p_effective_from': effectiveFrom,
          'p_effective_to': effectiveTo,
        });
      } else if (requestingAmendment) {
        await _db.rpc('request_employee_agreement_change', params: {
          'p_agreement_id': editingId,
          'p_request_type': 'amendment',
          'p_title': title,
          'p_terms': terms,
          'p_effective_from': effectiveFrom,
          'p_effective_to': effectiveTo,
          'p_note': null,
        });
      } else {
        await _db.rpc('update_employee_agreement_draft', params: {
          'p_agreement_id': editingId,
          'p_title': title,
          'p_terms': terms,
          'p_effective_from': effectiveFrom,
          'p_effective_to': effectiveTo,
        });
      }
      if (mounted) setState(_resetAgreementForm);
    });
    if (mounted && _notice == saveMessage && _error == null) {
      _tabs.animateTo(1);
    }
  }

  void _startEditing(Map<String, dynamic> agreement, {required bool amendment}) {
    Map<String, dynamic> map(Object? raw) => raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{};
    String text(Map<String, dynamic> source, String key, [String fallback = '']) =>
        source[key]?.toString() ?? fallback;
    final version = map(agreement['version']);
    final terms = map(version['terms']);
    final employer = map(terms['employer']);
    final employee = map(terms['employee']);
    final document = map(terms['document']);
    final job = map(terms['job']);
    final term = map(terms['term']);
    final compensation = map(terms['compensation']);
    final schedule = map(terms['schedule']);
    final confidentiality = map(terms['confidentiality']);
    final training = map(terms['performance_training']);
    final termination = map(terms['termination']);
    final disputes = map(terms['disputes']);
    final appendices = map(terms['appendices']);
    final details = map(terms['agreement_details']);
    final signatures = map(terms['signatures']);
    final employerSignature = map(signatures['employer']);
    final employeeSignature = map(signatures['employee']);
    void setExtra(String key, Object? value) {
      _extra[key]!.text = value?.toString() ?? '';
    }
    void setRows(
      List<Map<String, TextEditingController>> target,
      Object? raw,
    ) {
      for (final row in target) {
        for (final controller in row.values) {
          controller.dispose();
        }
      }
      target.clear();
      if (raw is! List) return;
      for (final rawRow in raw.whereType<Map>()) {
        target.add({
          for (final entry in Map<String, dynamic>.from(rawRow).entries)
            entry.key: TextEditingController(text: entry.value?.toString() ?? ''),
        });
      }
    }
    Uint8List? signatureBytes(Map<String, dynamic> signature) {
      final encoded = signature['png_base64']?.toString() ?? '';
      if (encoded.isEmpty) return null;
      try {
        return base64Decode(encoded);
      } catch (_) {
        return null;
      }
    }
    setState(() {
      _resetAgreementForm();
      _membershipId = agreement['membership_id']?.toString();
      _no.text = text(agreement, 'agreement_no');
      _extra['employer_name']!.text = text(employer, 'name');
      _extra['employer_registration']!.text = text(employer, 'commercial_registration');
      _extra['employer_address']!.text = text(employer, 'address');
      _extra['representative_name']!.text = text(employer, 'representative_name');
      _extra['representative_title']!.text = text(employer, 'representative_title');
      _extra['employer_phone']!.text = text(employer, 'phone');
      _extra['employer_email']!.text = text(employer, 'email');
      final nationality = text(employee, 'nationality', 'يمني');
      _nationality = const ['يمني', 'سعودي'].contains(nationality) ? nationality : 'أخرى';
      setExtra('employee_nationality', _nationality == 'أخرى' ? nationality : '');
      setExtra('employee_card_number', employee['identity_number']);
      setExtra('employee_qualification', employee['qualification']);
      setExtra('employee_address', employee['address']);
      setExtra('employee_phone', employee['phone']);
      setExtra('employee_email', employee['email']);
      _dateOfBirth.text = text(employee, 'birth_date');
      _documentDate.text = text(document, 'document_date');
      setExtra('agreement_city', document['city']);
      setExtra('copies_count', document['copies_count'] ?? '2');
      setExtra('job_title', text(job, 'title', text(version, 'title', 'محاسب')));
      setExtra('department', job['department']);
      setExtra('supervisor', job['direct_supervisor']);
      setExtra('workplace', job['workplace']);
      setExtra('accounting_permissions', job['accounting_system_permissions']);
      _tasks
        ..clear()
        ..addAll((version['responsibilities'] is List
            ? version['responsibilities'] as List
            : terms['responsibilities'] is List
                ? terms['responsibilities'] as List
                : const <dynamic>[]).map((item) => item.toString()));
      _contractType = text(term, 'contract_type', 'fixed');
      _from.text = text(term, 'start_date', text(agreement, 'effective_from'));
      _to.text = text(term, 'end_date', text(agreement, 'effective_to'));
      setExtra('renewal_notice_days', term['renewal_notice_days']);
      setExtra('probation_months', term['probation_months']);
      setExtra('probation_notice_days', term['probation_termination_notice_days']);
      _salaryAmount.text = text(compensation, 'base_salary', text(details, 'salary_amount'));
      _currencyCode = text(compensation, 'currency', text(details, 'currency', 'YER'));
      _paymentCycle = text(compensation, 'payment_cycle', text(details, 'payment_cycle', 'monthly'));
      setExtra('housing_allowance', compensation['housing_allowance']);
      setExtra('transport_allowance', compensation['transport_allowance']);
      setExtra('phone_allowance', compensation['phone_allowance']);
      setExtra('pay_day', compensation['monthly_pay_day']);
      _paymentMethod = text(compensation, 'payment_method', 'bank');
      setExtra('bonus_name', compensation['bonus_name']);
      setExtra('bonus_amount', compensation['bonus_amount']);
      _salaryReviewCycle = text(compensation, 'salary_review_cycle', 'annual');
      _socialInsurance = compensation['social_insurance'] as bool?;
      setRows(_otherAllowances, compensation['other_allowances']);
      setExtra('daily_work_hours', schedule['daily_hours']);
      setExtra('work_start_time', schedule['start_time'] ?? details['attendance_time']);
      setExtra('work_end_time', schedule['end_time'] ?? details['departure_time']);
      setExtra('overtime_rate', schedule['overtime_rate']);
      _annualLeave.text = text(schedule, 'annual_leave_days', text(details, 'annual_leave'));
      _breakTime.text = text(details, 'break_time');
      final rawRestDays = schedule['weekly_rest_days'];
      _restDays
        ..clear()
        ..addAll(rawRestDays is List
            ? rawRestDays.map((day) => day.toString())
            : text(details, 'working_days').split(RegExp(r'[,،]')).map((day) => day.trim()).where((day) => day.isNotEmpty));
      setRows(_otherLeaves, schedule['other_leaves']);
      setExtra('confidentiality_years', confidentiality['duration_years']);
      _nonCompeteEnabled = confidentiality['non_compete_enabled'] == true;
      setExtra('non_compete_years', confidentiality['non_compete_years']);
      setExtra('non_compete_scope', confidentiality['non_compete_scope']);
      setExtra('non_compete_compensation', confidentiality['non_compete_compensation']);
      setExtra('evaluation_months', training['evaluation_cycle_months']);
      _trainingCovered = training['training_cost_covered_by_employer'] as bool?;
      setExtra('training_retention', training['post_training_retention']);
      setExtra('mutual_notice_days', termination['mutual_notice_days'] ?? details['termination_notice']);
      setExtra('settlement_days', termination['settlement_days']);
      _experienceCertificate = termination['experience_certificate'] as bool?;
      setExtra('amicable_days', map(terms['disputes'])['amicable_settlement_days']);
      setExtra('jurisdiction', disputes['competent_authority_and_city']);
      _duration.text = text(details, 'duration');
      _workingDays.text = text(details, 'working_days');
      _attendanceTime.text = text(details, 'attendance_time');
      _departureTime.text = text(details, 'departure_time');
      _custody.text = text(details, 'custody');
      _terminationNotice.text = text(details, 'termination_notice');
      _allowances.text = text(details, 'allowances');
      _bonuses.text = text(details, 'bonuses');
      _seasonalTerms.text = text(details, 'seasonal_terms');
      _additionalConditions.text = text(details, 'additional_conditions');
      setRows(_custodyItems, appendices['custody_items']);
      setRows(_amendments, appendices['amendments']);
      _employerSignature = amendment ? null : signatureBytes(employerSignature);
      _employeeSignature = amendment ? null : signatureBytes(employeeSignature);
      _employerSignatureDate.text = amendment
          ? DateTime.now().toIso8601String().substring(0, 10)
          : text(employerSignature, 'date');
      _employeeSignatureDate.text = amendment ? '' : text(employeeSignature, 'date');
      _editingAgreementId = agreement['id']?.toString();
      _editingAcceptedAgreement = amendment;
      _signatureError = null;
      _error = null;
      _notice = amendment
          ? 'تعديل مقترح لاتفاقية معتمدة؛ لا تتغير النسخة السارية قبل موافقة الموظف.'
          : 'تعديل مسودة الاتفاقية.';
    });
    _tabs.animateTo(0);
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
        'pending_employee': 'بانتظار موافقة الموظف',
        'approved': 'موافق عليه',
        'rejected': 'مرفوضة',
        'cancelled': 'مسحوب',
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
      final rawPermissions = value(
        job,
        'accounting_system_permissions',
        'بحسب الصلاحيات التي تعتمدها المنشأة',
      );
      final theme = await ReportPdfTheme.load();
      final arabicFont = await ReportPdfTheme.regularFont();
      final arabicBoldFont = await ReportPdfTheme.boldFont();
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
      final custodyDetails = custodyItems.map((item) {
        final itemName = value(item, 'item');
        final condition = value(item, 'condition');
        final deliveryDate = _pdfDate(item['delivery_date']);
        final receiver = item['receiver_signature']?.toString().trim() ?? '';
        final receiverText = receiver.isEmpty ? '' : '، والمستلم/توقيعه $receiver';
        return '$itemName (بحالة $condition)، وذلك بتاريخ ${deliveryDate}م$receiverText';
      }).join('، و');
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
      pw.Widget contractParagraph(List<(String, bool)> fragments) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 5),
        child: pw.RichText(
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          text: pw.TextSpan(
            children: [
              for (final fragment in fragments)
                pw.TextSpan(
                  text: fragment.$1,
                  style: pw.TextStyle(
                    font: fragment.$2 ? arabicBoldFont : arabicFont,
                    fontSize: 9.5,
                    lineSpacing: 1.35,
                    color: legalInk,
                  ),
                ),
            ],
          ),
        ),
      );
      (String, bool) plain(String text) => (text, false);
      (String, bool) variable(String text) => (text, true);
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
      pw.Widget custodyClause() => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          sectionTitle('المادة الثامنة: العهدة'),
          if (custodyItems.isEmpty)
            paragraph('لا توجد عهدة مسجلة ضمن بيانات هذه الاتفاقية.')
          else
            contractParagraph([
              plain('يُقرّ الطرف الثاني (الموظف: '),
              variable(employeeName.isEmpty ? 'غير محدد' : employeeName),
              plain(') باستلام العهدة العائدة للطرف الأول والمتمثلة في '),
              variable(custodyDetails),
              plain('، بحالة فنية سليمة وصالحة للاستخدام. ويتعهّد الطرف الثاني بالمحافظة على هذه العهدة وصيانتها وحصر استخدامها في أغراض العمل الرسمية فقط، وعدم التنازل عنها أو إتاحة استخدامها لأي طرف ثالث دون موافقة خطية مسبقة من الطرف الأول. كما يلتزم الطرف الثاني بإعادة العهدة إلى الطرف الأول بنفس الحالة التي تسلّمها عليها (مع مراعاة الاستهلاك الطبيعي الناتج عن الاستخدام المعتاد) عند انتهاء علاقة العمل أو إنهائها لأي سبب، أو متى طلب الطرف الأول استردادها، ويتحمل الطرف الثاني المسؤولية الكاملة والتعويض النظامي في حال تعرضها للتلف أو الفقدان نتيجة الإهمال أو سوء الاستخدام.'),
            ]),
        ],
      );
      Uint8List croppedSignature(Uint8List bytes) {
        final decoded = img.decodePng(bytes);
        if (decoded == null) return bytes;
        var left = decoded.width;
        var top = decoded.height;
        var right = -1;
        var bottom = -1;
        for (var y = 0; y < decoded.height; y++) {
          for (var x = 0; x < decoded.width; x++) {
            final pixel = decoded.getPixel(x, y);
            if ((pixel.r + pixel.g + pixel.b) / 3 < 248) {
              if (x < left) left = x;
              if (x > right) right = x;
              if (y < top) top = y;
              if (y > bottom) bottom = y;
            }
          }
        }
        if (right < left || bottom < top) return bytes;
        final padding = (decoded.width * .035).round().clamp(8, 28).toInt();
        left = (left - padding).clamp(0, decoded.width - 1).toInt();
        top = (top - padding).clamp(0, decoded.height - 1).toInt();
        right = (right + padding).clamp(0, decoded.width - 1).toInt();
        bottom = (bottom + padding).clamp(0, decoded.height - 1).toInt();
        return Uint8List.fromList(
          img.encodePng(
            img.copyCrop(
              decoded,
              x: left,
              y: top,
              width: right - left + 1,
              height: bottom - top + 1,
            ),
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
                height: 52,
                alignment: pw.Alignment.center,
                child: pw.Image(
                  pw.MemoryImage(croppedSignature(imageBytes)),
                  fit: pw.BoxFit.contain,
                ),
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
          textAlign: pw.TextAlign.right,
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
          ),
          textDirection: pw.TextDirection.rtl,
          header: (context) => context.pageNumber == 1 ? pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Expanded(
                    flex: 4,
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
                  pw.SizedBox(width: 16),
                  pw.Expanded(
                    flex: 6,
                    child: pw.Row(
                      crossAxisAlignment: pw.CrossAxisAlignment.center,
                      children: [
                        pw.Expanded(
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                            children: [
                              pw.FittedBox(
                                fit: pw.BoxFit.scaleDown,
                                alignment: pw.Alignment.centerRight,
                                child: pw.Text(
                                  brandName,
                                  textDirection: pw.TextDirection.rtl,
                                  textAlign: pw.TextAlign.right,
                                  maxLines: 1,
                                  style: pw.TextStyle(
                                    font: arabicBoldFont,
                                    fontSize: 12,
                                    color: legalNavy,
                                  ),
                                ),
                              ),
                              pw.SizedBox(height: 2),
                              pw.FittedBox(
                                fit: pw.BoxFit.scaleDown,
                                alignment: pw.Alignment.centerRight,
                                child: pw.Text(
                                  englishBrandName,
                                  textDirection: pw.TextDirection.ltr,
                                  textAlign: pw.TextAlign.right,
                                  maxLines: 1,
                                  style: pw.TextStyle(
                                    font: theme.latinBold,
                                    fontSize: 7.5,
                                    color: legalMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (theme.logo != null) pw.SizedBox(width: 8),
                        if (theme.logo != null)
                          pw.SizedBox(
                            width: 38,
                            height: 38,
                            child: pw.Image(theme.logo!, fit: pw.BoxFit.contain),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 6),
              pw.Container(height: .7, color: legalNavy),
            ],
          ) : pw.SizedBox.shrink(),
          footer: (context) => pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            children: [
              pw.Container(height: .55, color: legalBorder),
              pw.SizedBox(height: 4),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'صفحة ${context.pageNumber} من ${context.pagesCount}',
                    textDirection: pw.TextDirection.rtl,
                    style: pw.TextStyle(font: arabicFont, fontSize: 8, color: legalMuted),
                  ),
                  pw.Text(
                    'اتفاقية رقم ${ltr(agreementNo)}',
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
              child: pw.Container(
                width: double.infinity,
                alignment: pw.Alignment.center,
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
            ),
            pw.Container(height: .8, color: legalBorder),
            pw.SizedBox(height: 7),
            contractParagraph([
              plain('حُررت هذه الاتفاقية في مدينة '),
              variable(value(document, 'city')),
              plain(' بتاريخ '),
              variable(_pdfDate(document['document_date'])),
              plain('.'),
            ]),
            sectionTitle('التمهيد: الطرف الأول (صاحب العمل)'),
            contractParagraph([
              plain('الطرف الأول (صاحب العمل): '),
              variable(value(employer, 'name')),
              plain('، سجل تجاري رقم ('),
              variable(value(employer, 'commercial_registration', '—')),
              plain(')، ومقره '),
              variable(value(employer, 'address')),
              plain('، ويمثله '),
              variable(value(employer, 'representative_name')),
              plain(' بصفته '),
              variable(value(employer, 'representative_title')),
              plain('، هاتف ('),
              variable(value(employer, 'phone', '—')),
              plain(')، والبريد الإلكتروني ('),
              variable(value(employer, 'email', '—')),
              plain(')، ويُشار إليه في هذه الاتفاقية بـ«الطرف الأول».'),
            ]),
            sectionTitle('التمهيد: الطرف الثاني (الموظف)'),
            contractParagraph([
              plain('الطرف الثاني (الموظف): '),
              variable(employeeName.isEmpty ? 'غير محدد' : employeeName),
              plain('، '),
              variable(value(employee, 'nationality')),
              plain(' الجنسية، ويحمل البطاقة الشخصية رقم ('),
              variable(value(employee, 'identity_number')),
              plain(')، من مواليد '),
              variable(_pdfDate(employee['birth_date'])),
              plain('، ومؤهله '),
              variable(value(employee, 'qualification', '—')),
              plain('، ومقيم في '),
              variable(value(employee, 'address')),
              plain('، هاتف ('),
              variable(value(employee, 'phone')),
              plain(')، والبريد الإلكتروني ('),
              variable(value(employee, 'email', '—')),
              plain(')، ويُشار إليه في هذه الاتفاقية بـ«الطرف الثاني».'),
            ]),
            paragraph('وبعد إقرار الطرفين بأهليتهما القانونية الكاملة للتعاقد، اتفقا على ما يأتي، ويُعد هذا التمهيد جزءاً لا يتجزأ من الاتفاقية.'),
            sectionTitle('المادة الأولى: الوظيفة والمهام ومكان العمل'),
            contractParagraph([
              plain('يوافق الطرف الثاني على العمل لدى الطرف الأول بوظيفة '),
              variable(agreementTitle),
              plain(' في '),
              variable(value(job, 'department', '—')),
              plain('، ويخضع إدارياً لإشراف '),
              variable(value(job, 'direct_supervisor', '—')),
              plain('، ويكون مقر عمله '),
              variable(value(job, 'workplace')),
              plain('.'),
            ]),
            contractParagraph([
              plain('ويلتزم بأداء المهام التالية بحسب البيانات المعتمدة:'),
            ]),
            if (responsibilities.isEmpty)
              contractParagraph([
                variable('وفق ما تكلف به الإدارة ضمن طبيعة الوظيفة.'),
              ])
            else
              for (final responsibility in responsibilities)
                contractParagraph([variable(responsibility)]),
            contractParagraph([
              plain('وتكون صلاحياته في النظام المحاسبي بالقدر المحدد الآتي:'),
              variable('\n$rawPermissions'),
            ]),
            sectionTitle('المادة الثانية: مدة العقد وفترة التجربة'),
            contractParagraph([
              plain('هذا العقد '),
              variable(contractTypeLabel),
              plain('، ويسري اعتباراً من '),
              variable(effectiveFrom),
              plain('، وينتهي في '),
              variable(effectiveTo ?? 'غير محدد (عقد غير محدد المدة)'),
              plain('، ما لم يتم تجديده باتفاق الطرفين أو إنهاؤه وفق أحكام هذه الاتفاقية. ويلتزم الطرف الراغب في التجديد أو عدمه بتوجيه إشعار قبل انتهاء المدة بـ '),
              variable(value(term, 'renewal_notice_days', '—')),
              plain(' يوماً على الأقل. ويخضع الطرف الثاني لفترة تجربة مدتها '),
              variable(value(term, 'probation_months')),
              plain(' شهراً تبدأ من تاريخ مباشرة العمل، ويجوز لأي من الطرفين إنهاء العقد خلالها بموجب إشعار خطي مدته '),
              variable(value(term, 'probation_termination_notice_days', '—')),
              plain(' يوماً، دون تعويض للطرف الآخر، مع حفظ أجر الأيام التي عملها الطرف الثاني فعلياً.'),
            ]),
            sectionTitle('المادة الثالثة: الأجر والمزايا المالية'),
            contractParagraph([
              plain('يلتزم الطرف الأول بدفع راتب أساسي للطرف الثاني قدره '),
              variable('${value(compensation, 'base_salary', detail('salary_amount'))} $currency'),
              plain('، بدورية صرف '),
              variable(paymentCycle),
              plain('، ويكون يوم الصرف الشهري '),
              variable(value(compensation, 'monthly_pay_day')),
              plain('، وبطريقة '),
              variable(compensation['payment_method'] == 'cash'
                  ? 'نقداً'
                  : compensation['payment_method'] == 'bank'
                      ? 'تحويل بنكي'
                      : 'غير محددة'),
              plain('. كما يستحق الطرف الثاني بدل سكن قدره '),
              variable('${value(compensation, 'housing_allowance', '0')} $currency'),
              plain('، وبدل مواصلات قدره '),
              variable('${value(compensation, 'transport_allowance', '0')} $currency'),
              plain('، وبدل اتصال قدره '),
              variable('${value(compensation, 'phone_allowance', '0')} $currency'),
              plain('، إضافة إلى '),
              variable(value(compensation, 'bonus_name', '—')),
              plain(' بمبلغ '),
              variable('${value(compensation, 'bonus_amount', '0')} $currency'),
              plain('. وتكون مراجعة الراتب '),
              variable(salaryReviewCycleLabel(value(compensation, 'salary_review_cycle', ''))),
              plain('، والاشتراك في التأمينات الاجتماعية: '),
              variable(compensation['social_insurance'] == true
                  ? 'نعم'
                  : compensation['social_insurance'] == false
                      ? 'لا'
                      : 'غير محدد'),
              plain('.'),
            ]),
            if (otherAllowances.isNotEmpty) ...[
              contractParagraph([
                plain('وتشمل البدلات الأخرى ما يأتي:'),
              ]),
              for (final allowance in otherAllowances)
                contractParagraph([
                  plain('بدل '),
                  variable(value(allowance, 'name')),
                  plain(' بمبلغ '),
                  variable('${value(allowance, 'amount', '0')} $currency'),
                  plain('.'),
                ]),
            ],
            sectionTitle('المادة الرابعة: ساعات العمل والإجازات'),
            contractParagraph([
              plain('تحدد ساعات العمل اليومية بـ '),
              variable(value(schedule, 'daily_hours', 'غير محددة')),
              plain(' ساعة، من '),
              variable(_pdfTime(value(schedule, 'start_time'))),
              plain(' إلى '),
              variable(_pdfTime(value(schedule, 'end_time'))),
              plain('، ويتخللها وقت راحة يومي من '),
              variable(_pdfTimeRange(detail('break_time', 'وفق جدول العمل'))),
              plain('. وتكون أيام الراحة الأسبوعية '),
              variable(restDays),
              plain('. ويحسب أجر العمل الإضافي بنسبة '),
              variable('${value(schedule, 'overtime_rate', '—')}%'),
              plain(' من أجر الساعة العادية، وتبلغ الإجازة السنوية '),
              variable(value(schedule, 'annual_leave_days', detail('annual_leave'))),
              plain(' يوماً.'),
            ]),
            if (otherLeaves.isNotEmpty) ...[
              contractParagraph([
                plain('وتشمل الإجازات الأخرى ما يأتي:'),
              ]),
              for (final leave in otherLeaves)
                contractParagraph([
                  plain('إجازة '),
                  variable(value(leave, 'type')),
                  plain(' مدتها '),
                  variable(value(leave, 'days')),
                  plain(' يوماً.'),
                ]),
            ],
            sectionTitle('المادة الخامسة: السرية وعدم المنافسة'),
            contractParagraph([
              plain('يلتزم الطرف الثاني بالمحافظة على سرية بيانات ومعلومات الطرف الأول وعملائه وعدم إفشائها أو استخدامها خارج أغراض العمل طوال مدة الاتفاقية ولمدة '),
              variable(value(confidentiality, 'duration_years')),
              plain(' سنوات بعد انتهائها. وحالة بند عدم المنافسة في هذه الاتفاقية: '),
              variable(confidentiality['non_compete_enabled'] == true ? 'مفعّل' : 'غير مفعّل'),
              if (confidentiality['non_compete_enabled'] == true) ...[
                plain('، ومدته '),
                variable(value(confidentiality, 'non_compete_years')),
                plain('، ونطاقه الجغرافي والنشاط المشمول به '),
                variable(value(confidentiality, 'non_compete_scope')),
                plain('، ومقابله المالي '),
                variable('${value(confidentiality, 'non_compete_compensation')} $currency'),
              ],
              plain('. ويخضع تطبيق هذا البند للأنظمة واجبة التطبيق.'),
            ]),
            sectionTitle('المادة السادسة: إنهاء العقد والمستحقات وتسوية النزاعات'),
            contractParagraph([
              plain('تكون مدة الإشعار المتبادل لإنهاء الاتفاقية '),
              variable(value(termination, 'mutual_notice_days', detail('termination_notice'))),
              plain(' يوماً. ويلتزم الطرف الأول بتسوية مستحقات الطرف الثاني خلال '),
              variable(value(termination, 'settlement_days')),
              plain(' يوماً من انتهاء العلاقة وتسليم العهدة، وتسليمه شهادة خبرة: '),
              variable(termination['experience_certificate'] == true
                  ? 'نعم'
                  : termination['experience_certificate'] == false
                      ? 'لا'
                      : 'غير محدد'),
              plain('. ويسعى الطرفان إلى تسوية أي نزاع ودياً خلال '),
              variable(value(disputes, 'amicable_settlement_days', '—')),
              plain(' يوماً، وعند تعذر ذلك يكون الاختصاص لـ '),
              variable(value(disputes, 'competent_authority_and_city')),
              plain('.'),
            ]),
            sectionTitle('المادة السابعة: أحكام عامة'),
            contractParagraph([
              plain('تطبق ترتيبات العمل المعتمدة خلال المواسم والعطل الرسمية وفق ما يأتي: '),
              variable(detail('seasonal_terms', 'تسري ترتيبات العمل في المواسم والعطل وفق الجدول المعتمد لدى المنشأة.')),
              plain('. كما تطبق الشروط الإضافية الآتية: '),
              variable(detail('additional_conditions', 'يخضع الموظف للسياسات والتعليمات الداخلية المعتمدة.')),
              plain('. وتفسر الاتفاقية وتنفذ وفق الأنظمة النافذة لدى جهة الاختصاص المبينة أعلاه، وعند التعارض تسود أحكام النظام. وقد حررت من '),
              variable(value(document, 'copies_count', '2')),
              plain(' نسخ أصلية، بيد كل طرف نسخة للعمل بموجبها.'),
            ]),
            custodyClause(),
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
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        signatureBlock(
                          'الطرف الثاني: الموظف',
                          employeeName,
                          employeeSignatureBytes,
                          employeeSignature['date']?.toString() ?? '',
                        ),
                        pw.SizedBox(width: 18),
                        signatureBlock(
                          'الطرف الأول: صاحب العمل',
                          value(employer, 'representative_name'),
                          employerSignatureBytes,
                          employerSignature['date']?.toString() ?? '',
                          includeStamp: true,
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

  Future<void> _previewAgreementDraft() async {
    final employee = _members.firstWhere(
      (member) => member['id']?.toString() == _membershipId,
      orElse: () => <String, dynamic>{'display_name': 'غير محدد'},
    );
    final terms = _agreementTerms(employee);
    await _printAgreement({
      'id': _editingAgreementId ?? 'draft-preview',
      'agreement_no': _no.text.trim(),
      'status': 'draft',
      'membership_id': _membershipId,
      'effective_from': _from.text.trim(),
      'effective_to': _to.text.trim().isEmpty ? null : _to.text.trim(),
      'version': {
        'title': _extra['job_title']!.text.trim(),
        'terms': terms,
        'responsibilities': List<String>.from(_tasks),
      },
    });
  }

  Future<void> _confirmResetAgreement() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إعادة تعيين الاتفاقية'),
        content: const Text(
          'سيتم مسح الحقول والتواقيع الحالية والبدء باتفاقية جديدة. هل تريد المتابعة؟',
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
    setState(() {
      _resetAgreementForm();
      _showAllAgreementSections = false;
    });
    for (final controller in _agreementSectionControllers.values) {
      controller.collapse();
    }
    await _prepareAgreementNumber();
  }

  Widget _agreementToolbarIcon({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
  }) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 32, height: 32),
    color: AppColors.navy,
    iconSize: 19,
    icon: Icon(icon),
  );

  Widget _agreementToolbarActions() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _agreementToolbarIcon(
        icon: Icons.visibility_outlined,
        tooltip: 'معاينة PDF دون حفظ',
        onPressed: _busy || _printingAgreement
            ? null
            : () => _previewAgreementDraft(),
      ),
      _agreementToolbarIcon(
        icon: Icons.save_outlined,
        tooltip: 'حفظ الاتفاقية كمسودة',
        onPressed: _busy || _saving ? null : () => _create(),
      ),
      _agreementToolbarIcon(
        icon: Icons.restart_alt,
        tooltip: 'إعادة تعيين الحقول',
        onPressed: _busy || _saving ? null : () => _confirmResetAgreement(),
      ),
      _agreementToolbarIcon(
        icon: Icons.description_outlined,
        tooltip: 'تعبئة نموذج تجريبي',
        onPressed: _busy ? null : () => _fillSampleAgreement(),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: AppShell(
      title: 'اتفاقية العمل',
      subtitle: null,
      titleBarActions: _has('employee_agreements.manage')
          ? _agreementToolbarActions()
          : null,
      child: ColoredBox(
        color: const Color(0xFFF6F8FB),
        child: Column(
          children: [
            if (_error != null || _notice != null)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 0),
                child: _error != null
                    ? _message(_error!, Colors.red)
                    : _message(_notice!, Colors.green),
              ),
            Material(
              color: Colors.white,
              child: TabBar(
                controller: _tabs,
                labelColor: AppColors.navy,
                unselectedLabelColor: AppColors.muted,
                indicatorColor: AppColors.navy,
                indicatorWeight: 3,
                labelStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
                unselectedLabelStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
                dividerColor: const Color(0xFFDFE5EC),
                overlayColor: WidgetStateProperty.all(Colors.transparent),
                tabs: [
                  Tab(text: _has('employee_agreements.manage') ? 'الاتفاقية' : 'إنشاء اتفاقية'),
                  const Tab(text: 'المحفوظة'),
                ],
              ),
            ),
            Expanded(
              child: _busy
                  ? const Center(child: CircularProgressIndicator())
                  : TabBarView(
                      controller: _tabs,
                      children: [
                        _has('employee_agreements.manage')
                            ? RefreshIndicator(
                                onRefresh: _load,
                                child: ListView(
                                  padding: const EdgeInsets.all(14),
                                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                                  children: [
                                    Center(
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(maxWidth: 760),
                                        child: _createForm(),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : const Center(child: Text('لا تملك صلاحية إنشاء اتفاقية عمل.')),
                        RefreshIndicator(
                          onRefresh: _load,
                          child: ListView(
                            padding: const EdgeInsets.all(14),
                            children: [
                              Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 760),
                                  child: _rows.where((e) => e['status'] != 'superseded').isEmpty
                                      ? Container(
                                          padding: const EdgeInsets.all(14),
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            borderRadius: BorderRadius.circular(16),
                                            border: Border.all(color: const Color(0xFFDFE5EC)),
                                          ),
                                          child: const Text(
                                            'لا توجد اتفاقيات محفوظة',
                                            textAlign: TextAlign.center,
                                            style: TextStyle(color: AppColors.muted),
                                          ),
                                        )
                                      : Column(
                                          crossAxisAlignment: CrossAxisAlignment.stretch,
                                          children: _rows
                                              .where((e) => e['status'] != 'superseded')
                                              .map(_agreementCard)
                                              .toList(),
                                        ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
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
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'أقسام الاتفاقية · 12',
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 13,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: _showAllAgreementSections
                      ? 'طي جميع الأقسام'
                      : 'إظهار جميع الأقسام',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    final expand = !_showAllAgreementSections;
                    setState(() => _showAllAgreementSections = expand);
                    for (final controller
                        in _agreementSectionControllers.values) {
                      if (expand) {
                        controller.expand();
                      } else {
                        controller.collapse();
                      }
                    }
                  },
                  icon: Icon(
                    _showAllAgreementSections
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    color: AppColors.navy,
                  ),
                ),
              ],
            ),
          ),
          _agreementSection(1, 'بيانات صاحب العمل', [
            _extraField('employer_name', 'اسم المنشأة', required: true),
            _agreementFields([
              _extraField('employer_registration', 'رقم السجل التجاري', required: true),
              _extraField('representative_name', 'اسم الممثل', required: true),
            ]),
            _agreementFields([
              _extraField('representative_title', 'صفة الممثل', required: true),
              _extraField('employer_phone', 'هاتف المنشأة'),
            ]),
            _extraField('employer_address', 'عنوان المنشأة', required: true, maxLines: 2),
            _extraField('employer_email', 'بريد المنشأة', validator: (v) => _emailValidator(v)),
          ]),
          _agreementSection(2, 'بيانات الموظف', [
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
            _agreementFields([
              _extraField('employee_card_number', 'رقم البطاقة', required: true),
              _dateChoice(_dateOfBirth, 'تاريخ الميلاد', firstDate: DateTime(1900)),
            ]),
            _extraField('employee_qualification', 'المؤهل'),
            _extraField('employee_address', 'عنوان الموظف', required: true, maxLines: 2),
            _agreementFields([
              _extraField('employee_phone', 'هاتف الموظف', required: true),
              _extraField('employee_email', 'البريد الإلكتروني', validator: (v) => _emailValidator(v)),
            ]),
          ]),
          _agreementSection(3, 'بيانات الاتفاقية', [
            _agreementFields([
              _field(_no, 'رقم الاتفاقية (تلقائي)', required: true, readOnly: true, textAlign: TextAlign.center),
              _dateChoice(_documentDate, 'تاريخ التحرير', required: true, validator: (v) => _dateFieldValidator(v)),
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
            const Text(
              'تتغير الحالة وفق مسار الاعتماد والقبول؛ لا يمكن تجاوز مراحله يدويًا.',
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 11),
            ),
          ]),
          _agreementSection(4, 'الوظيفة والمهام', [
            _extraField('job_title', 'المسمى الوظيفي', required: true),
            _agreementFields([
              _extraField('department', 'القسم أو الإدارة'),
              _extraField('supervisor', 'المسؤول المباشر'),
            ]),
            _extraField('workplace', 'مكان العمل', required: true),
            _taskListEditor(),
            _extraField('accounting_permissions', 'الصلاحيات المحاسبية (الترقيم يدوي)', maxLines: 2),
          ]),
          _agreementSection(5, 'المدة والتجربة', [
            _choiceField('نوع العقد', _contractType, const [
              ('fixed', 'محدد المدة'), ('indefinite', 'غير محدد'),
            ], (value) => setState(() {
              _contractType = value;
              if (value == 'indefinite') _to.clear();
            })),
            _agreementFields([
              _dateChoice(_from, 'تاريخ البداية', required: true, validator: (v) => _dateFieldValidator(v)),
              _dateChoice(_to, 'تاريخ النهاية', required: _contractType == 'fixed', earliest: DateTime.tryParse(_from.text), validator: (v) {
                if (_contractType == 'fixed' && (v == null || v.trim().isEmpty)) return 'تاريخ النهاية مطلوب للعقد المحدد';
                return _dateFieldValidator(v, after: _from.text);
              }),
            ]),
            _agreementFields([
              _extraField('renewal_notice_days', 'إشعار التجديد (أيام)', number: true, integer: true, minimum: 0),
              _extraField('probation_months', 'مدة التجربة (أشهر)', required: true, number: true, integer: true, minimum: 0),
            ]),
            _extraField('probation_notice_days', 'إشعار التجربة (أيام)', number: true, integer: true, minimum: 0),
          ]),
          _agreementSection(6, 'الأجر والمزايا', [
            _agreementFields([
              _field(_salaryAmount, 'الراتب الأساسي', required: true, keyboardType: const TextInputType.numberWithOptions(decimal: true), validator: (v) => _numberValidator(v, required: true, minimum: 0)),
              _choiceField('العملة', _currencyCode, const [
                ('YER', 'ر.ي'), ('USD', 'USD'), ('SAR', 'ر.س'),
              ], (v) => setState(() => _currencyCode = v)),
            ], flex: const [2, 1]),
            _agreementFields([
              _extraField('housing_allowance', 'بدل السكن', number: true, minimum: 0),
              _extraField('transport_allowance', 'بدل المواصلات', number: true, minimum: 0),
            ]),
            _agreementFields([
              _extraField('phone_allowance', 'بدل الاتصال', number: true, minimum: 0),
              _extraField('pay_day', 'يوم الصرف (1–31)', required: true, number: true, integer: true, minimum: 1, maximum: 31),
            ]),
            _dataRows('بدلات أخرى (الاسم والمبلغ)', _otherAllowances, const [('name', 'اسم البدل'), ('amount', 'المبلغ')]),
            _agreementFields([
              _choiceField('طريقة الصرف', _paymentMethod, const [('bank', 'تحويل بنكي'), ('cash', 'نقدًا')], (v) => setState(() => _paymentMethod = v)),
              _choiceField('مراجعة الراتب', _salaryReviewCycle, const [('none', 'لا يوجد'), ('quarterly', 'ربع سنوية'), ('semiannual', 'نصف سنوية'), ('annual', 'سنوية')], (v) => setState(() => _salaryReviewCycle = v)),
            ]),
            _agreementFields([
              _extraField('bonus_name', 'المكافأة أو العمولة'),
              _extraField('bonus_amount', 'مبلغ المكافأة', number: true, minimum: 0),
            ]),
            _yesNoField('الاشتراك في التأمينات', _socialInsurance, (v) => setState(() => _socialInsurance = v)),
          ]),
          _agreementSection(7, 'الدوام والإجازات', [
            _agreementFields([
              _extraField('daily_work_hours', 'ساعات العمل اليومية', required: true, number: true, minimum: 0.1, maximum: 24),
              _extraField('overtime_rate', 'أجر الإضافي (%)', number: true, minimum: 0),
            ]),
            _agreementFields([
              _field(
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
              ),
              _field(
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
              ),
            ]),
            _field(_breakTime, 'وقت الراحة (اختياري)'),
            _restDayPicker(),
            _agreementFields([
              _field(_annualLeave, 'الإجازة السنوية (أيام)', required: true, keyboardType: TextInputType.number, validator: (v) => _numberValidator(v, required: true, integer: true, minimum: 0)),
              _field(_workingDays, 'أيام العمل (اختياري)'),
            ]),
            _dataRows('إجازات أخرى (النوع والأيام)', _otherLeaves, const [('type', 'نوع الإجازة'), ('days', 'عدد الأيام')]),
          ]),
          _agreementSection(8, 'السرية وعدم المنافسة', [
            _extraField('confidentiality_years', 'مدة السرية (سنوات)', required: true, number: true, integer: true, minimum: 0),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('تفعيل بند عدم المنافسة'),
              value: _nonCompeteEnabled,
              onChanged: (value) => setState(() => _nonCompeteEnabled = value),
            ),
            if (_nonCompeteEnabled) ...[
              _agreementFields([
                _extraField('non_compete_years', 'المدة (سنوات)', required: true, number: true, integer: true, minimum: 1),
                _extraField('non_compete_compensation', 'المقابل المالي', required: true, number: true, minimum: 0),
              ]),
              _extraField('non_compete_scope', 'النطاق الجغرافي والنشاط', required: true, maxLines: 2),
            ],
          ]),
          _agreementSection(9, 'الإنهاء والمستحقات', [
            _agreementFields([
              _extraField('mutual_notice_days', 'الإشعار المتبادل (أيام)', required: true, number: true, integer: true, minimum: 0),
              _extraField('settlement_days', 'تسوية المستحقات (أيام)', required: true, number: true, integer: true, minimum: 0),
            ]),
            _yesNoField('تسليم شهادة الخبرة', _experienceCertificate, (v) => setState(() => _experienceCertificate = v)),
          ]),
          _agreementSection(10, 'النزاعات', [
            _agreementFields([
              _extraField('amicable_days', 'التسوية الودية (أيام)', number: true, integer: true, minimum: 0),
              _extraField('copies_count', 'عدد النسخ', required: true, number: true, integer: true, minimum: 1),
            ]),
            _extraField('jurisdiction', 'الجهة المختصة / المدينة', required: true),
          ]),
          _agreementSection(11, 'الملحقات', [
            _dataRows('جدول العهدة', _custodyItems, const [
              ('item', 'البند'), ('condition', 'الحالة'), ('delivery_date', 'تاريخ التسليم'), ('receiver_signature', 'توقيع/اسم المستلم'),
            ]),
            _field(_seasonalTerms, 'أحكام المواسم (اختياري)', maxLines: 2),
            _field(_additionalConditions, 'شروط إضافية', maxLines: 2),
          ]),
          _agreementSection(12, 'التوقيع والحفظ', [
            _SignaturePad(
              key: ValueKey('employer-signature-$_signaturePadEpoch'),
              title: 'توقيع المنشأة *',
              onChanged: (bytes) => setState(() {
                _employerSignature = bytes;
                _signatureError = null;
              }),
            ),
            _dateChoice(_employerSignatureDate, 'تاريخ توقيع المنشأة', required: true, validator: _signatureDateValidator),
            if (!_editingAcceptedAgreement) ...[
              _SignaturePad(
                key: ValueKey('employee-signature-$_signaturePadEpoch'),
                title: 'توقيع الموظف *',
                onChanged: (bytes) => setState(() {
                  _employeeSignature = bytes;
                  _signatureError = null;
                }),
              ),
              _dateChoice(_employeeSignatureDate, 'تاريخ توقيع الموظف', required: true, validator: _signatureDateValidator),
            ] else
              const Text(
                'يُطلب توقيع الموظف على النسخة المقترحة بعد مراجعتها من حسابه.',
                textAlign: TextAlign.right,
                style: TextStyle(color: AppColors.navy),
              ),
            if (_signatureError != null) _message(_signatureError!, Colors.red),
            FilledButton.icon(
              onPressed: _saving || _loadingAgreementNumber ? null : _create,
              icon: const Icon(Icons.save_outlined),
              label: Text(
                _editingAcceptedAgreement
                    ? 'إرسال طلب التعديل للموظف'
                    : _editingAgreementId != null
                        ? 'حفظ تعديل المسودة'
                        : 'حفظ الاتفاقية كمسودة',
              ),
            ),
          ]),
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

  Future<void> _cancelApproval(Map<String, dynamic> agreement) async {
    final id = agreement['id'].toString();
    await _action('أُلغي طلب الاعتماد وأُعيدت الاتفاقية إلى المسودات.', () async {
      await _db.rpc('cancel_employee_agreement_approval', params: {
        'p_agreement_id': id,
        'p_note': null,
      });
    });
  }

  Future<void> _archiveUnacceptedAgreement(Map<String, dynamic> agreement) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف الاتفاقية'),
        content: const Text(
          'سيتم إخراجها من مسار العمل وأرشفتها مع الاحتفاظ بسجل التدقيق. هل تريد المتابعة؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('أرشفة'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _action('تمت أرشفة الاتفاقية مع حفظ سجلها.', () async {
      await _db.rpc('archive_unaccepted_employee_agreement', params: {
        'p_agreement_id': agreement['id'].toString(),
        'p_note': 'أرشفة بطلب الإدارة قبل الاعتماد النهائي',
      });
    });
  }

  Future<void> _requestApprovedAgreementAction(
    Map<String, dynamic> agreement,
    String requestType,
  ) async {
    if (!_changeFlowAvailable) {
      setState(() => _error = 'يتطلب هذا الإجراء تطبيق ترحيل مسار موافقات الاتفاقيات.');
      return;
    }
    final (title, body, success) = switch (requestType) {
      'revocation' => (
        'طلب إلغاء الاعتماد',
        'سيبقى الاتفاق المعتمد سارياً حتى يوافق الموظف على طلب الإلغاء.',
        'أُرسل طلب إلغاء الاعتماد للموظف.',
      ),
      _ => (
        'طلب حذف الاتفاقية',
        'لن تُحذف الاتفاقية مادياً؛ ستُسحب وتُؤرشف فقط بعد موافقة الموظف، مع حفظ سجل التدقيق.',
        'أُرسل طلب الحذف للموظف؛ الاتفاقية باقية حتى يوافق.',
      ),
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('إرسال الطلب'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _action(success, () async {
      await _db.rpc('request_employee_agreement_change', params: {
        'p_agreement_id': agreement['id'].toString(),
        'p_request_type': requestType,
        'p_title': null,
        'p_terms': null,
        'p_effective_from': null,
        'p_effective_to': null,
        'p_note': null,
      });
    });
  }

  Future<void> _respondToAgreementChange(
    Map<String, dynamic> request,
    String decision,
  ) async {
    if (decision == 'rejected') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('رفض طلب التغيير'),
          content: const Text(
            'سيبقى الاتفاق المعتمد الحالي سارياً دون تغيير. هل تريد تأكيد الرفض؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('رجوع'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('تأكيد الرفض'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final id = request['id'].toString();
    final note = _notes.putIfAbsent('change:$id', TextEditingController.new).text;
    await _action(
      decision == 'approved' ? 'تمت الموافقة على طلب الاتفاقية.' : 'تم رفض طلب الاتفاقية؛ الاتفاقية الحالية لم تتغير.',
      () async {
        await _db.rpc('respond_employee_agreement_change_request', params: {
          'p_request_id': id,
          'p_decision': decision,
          'p_note': note.trim().isEmpty ? null : note.trim(),
        });
      },
    );
  }

  Future<void> _cancelAgreementChange(Map<String, dynamic> request) async {
    final id = request['id'].toString();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('سحب الطلب'),
        content: const Text('هل تريد سحب الطلب قبل أن يرد الموظف؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('إبقاء الطلب')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('سحب الطلب')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _action('تم سحب الطلب.', () async {
      await _db.rpc('cancel_employee_agreement_change_request', params: {
        'p_request_id': id,
        'p_note': null,
      });
    });
  }

  Widget _changeRequestCard(
    Map<String, dynamic> request, {
    required bool own,
    required Map<String, dynamic> agreement,
  }) {
    final requestId = request['id'].toString();
    final requestType = request['request_type']?.toString() ?? '';
    final requestStatus = request['status']?.toString() ?? '';
    final requestTitle = switch (requestType) {
      'amendment' => 'تعديل مقترح',
      'revocation' => 'إلغاء اعتماد',
      'deletion' => 'حذف وأرشفة',
      _ => 'طلب اتفاقية',
    };
    final note = _notes.putIfAbsent('change:$requestId', TextEditingController.new);
    final proposal = request['proposed_version'] is Map
        ? Map<String, dynamic>.from(request['proposed_version'])
        : null;
    final proposedDuties = proposal?['responsibilities'] is List
        ? (proposal!['responsibilities'] as List).map((item) => item.toString()).toList()
        : <String>[];
    final requestedByMe = request['requested_by']?.toString() == _db.auth.currentUser?.id;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F7FA),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFD9E0E8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('$requestTitle · ${_status(requestStatus)}', style: const TextStyle(fontWeight: FontWeight.bold)),
          if (request['requested_at'] != null)
            Text('تاريخ الطلب: ${_date(request['requested_at'])}', textAlign: TextAlign.right),
          if ((request['request_note']?.toString().trim().isNotEmpty ?? false))
            Text('ملاحظة الإدارة: ${request['request_note']}', textAlign: TextAlign.right),
          if ((request['employee_note']?.toString().trim().isNotEmpty ?? false))
            Text('رد الموظف: ${request['employee_note']}', textAlign: TextAlign.right),
          if (requestType == 'amendment') ...[
            Text(
              'الإصدار المقترح: ${proposal?['version_no'] ?? 'غير متاح'} · ${proposal?['title'] ?? 'تعذر تحميل النسخة المقترحة'}',
              textAlign: TextAlign.right,
            ),
            if (proposedDuties.isNotEmpty) ...[
              const Text('المهام والمسؤوليات في النسخة المقترحة:', style: TextStyle(fontWeight: FontWeight.bold)),
              ...proposedDuties.asMap().entries.map((entry) => Text('${entry.key + 1}. ${entry.value}', textAlign: TextAlign.right)),
            ],
            if (proposal != null)
              OutlinedButton.icon(
                onPressed: _printingAgreement
                    ? null
                    : () => _printAgreement({
                        ...agreement,
                        'version': proposal,
                        'current_version_no': proposal['version_no'],
                        'effective_from': request['proposed_effective_from'],
                        'effective_to': request['proposed_effective_to'],
                      }),
                icon: const Icon(Icons.print_outlined, size: 18),
                label: const Text('معاينة وطباعة النسخة المقترحة'),
              ),
          ],
          if (own && requestStatus == 'pending_employee') ...[
            _field(note, 'ملاحظة اختيارية للموظف'),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.icon(
                  onPressed: _saving ? null : () => _respondToAgreementChange(request, 'approved'),
                  icon: const Icon(Icons.check, size: 18),
                  label: const Text('موافقة'),
                ),
                OutlinedButton.icon(
                  onPressed: _saving ? null : () => _respondToAgreementChange(request, 'rejected'),
                  icon: const Icon(Icons.close, size: 18),
                  label: const Text('رفض'),
                ),
              ],
            ),
          ],
          if (requestStatus == 'pending_employee' && requestedByMe && _has('employee_agreements.manage'))
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _saving ? null : () => _cancelAgreementChange(request),
                icon: const Icon(Icons.undo, size: 18),
                label: const Text('سحب الطلب'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _agreementCard(Map<String, dynamic> a) {
    final status = a['status']?.toString() ?? 'draft';
    final version = a['version'] is Map
        ? Map<String, dynamic>.from(a['version'])
        : <String, dynamic>{};
    final terms = version['terms'] is Map
        ? Map<String, dynamic>.from(version['terms'])
        : <String, dynamic>{};
    Map<String, dynamic> group(String key) {
      final value = terms[key];
      return value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
    }
    final employee = group('employee');
    final job = group('job');
    final document = group('document');
    final employeeName = employee['name']?.toString().trim().isNotEmpty == true
        ? employee['name'].toString()
        : a['title']?.toString() ?? 'اتفاقية عمل';
    final jobTitle = job['title']?.toString().trim() ?? '';
    final documentDate = document['document_date'] ?? a['effective_from'];
    final changeRequests = a['change_requests'] is List
        ? (a['change_requests'] as List)
              .whereType<Map>()
              .map((request) => Map<String, dynamic>.from(request))
              .toList()
        : <Map<String, dynamic>>[];
    final hasPendingChange = changeRequests.any(
      (request) => request['status'] == 'pending_employee',
    );
    final canManage = _has('employee_agreements.manage');
    final actions = <Widget>[];
    if (version.isNotEmpty) {
      actions.add(_agreementQuickAction(
        'معاينة',
        Icons.visibility_outlined,
        _printingAgreement ? null : () => _printAgreement(a),
      ));
    }
    if (canManage && status == 'draft') {
      actions.add(_agreementQuickAction(
        'تعديل',
        Icons.edit_outlined,
        _saving ? null : () => _startEditing(a, amendment: false),
      ));
      actions.add(_agreementQuickAction(
        'حذف',
        Icons.delete_outline,
        _saving ? null : () => _archiveUnacceptedAgreement(a),
        danger: true,
      ));
    } else if (canManage && status == 'pending_approval') {
      actions.add(_agreementQuickAction(
        'إلغاء الاعتماد',
        Icons.undo,
        _saving ? null : () => _cancelApproval(a),
      ));
      actions.add(_agreementQuickAction(
        'حذف',
        Icons.delete_outline,
        _saving ? null : () => _archiveUnacceptedAgreement(a),
        danger: true,
      ));
    } else if (canManage && status == 'accepted' && !hasPendingChange) {
      actions.add(_agreementQuickAction(
        'تعديل',
        Icons.edit_outlined,
        _saving || !_changeFlowAvailable
            ? null
            : () => _startEditing(a, amendment: true),
      ));
      actions.add(_agreementQuickAction(
        'إلغاء الاعتماد',
        Icons.cancel_outlined,
        _saving || !_changeFlowAvailable
            ? null
            : () => _requestApprovedAgreementAction(a, 'revocation'),
      ));
      actions.add(_agreementQuickAction(
        'حذف',
        Icons.delete_outline,
        _saving || !_changeFlowAvailable
            ? null
            : () => _requestApprovedAgreementAction(a, 'deletion'),
        danger: true,
      ));
    } else if (canManage &&
        (status == 'published' || status == 'rejected')) {
      actions.add(_agreementQuickAction(
        'أرشفة',
        Icons.archive_outlined,
        _saving ? null : () => _archiveUnacceptedAgreement(a),
      ));
    }
    final statusColor = status == 'accepted'
        ? const Color(0xFFDFF3E4)
        : status == 'pending_approval' || status == 'published'
            ? const Color(0xFFFFF4D6)
            : const Color(0xFFEEF2F7);
    final statusTextColor = status == 'accepted'
        ? const Color(0xFF1E6B34)
        : status == 'pending_approval' || status == 'published'
            ? const Color(0xFF8A6500)
            : AppColors.navy;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFDFE5EC)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A162D4D),
            blurRadius: 6,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Container(
          decoration: const BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(color: Color(0xFFC9A24B), width: 3),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 12, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        employeeName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          color: AppColors.navy,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: statusColor,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        _status(status),
                        style: TextStyle(
                          color: statusTextColor,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(10, 1, 12, 0),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text('رقم ${a['agreement_no'] ?? '—'}', style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
                    const Text('•', style: TextStyle(color: Color(0xFFC9A24B))),
                    if (jobTitle.isNotEmpty) Text(jobTitle, style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
                    if (jobTitle.isNotEmpty)
                      const Text('•', style: TextStyle(color: Color(0xFFC9A24B))),
                    Text(_date(documentDate), style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
                  ],
                ),
              ),
              if (actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    runAlignment: WrapAlignment.center,
                    spacing: 6,
                    runSpacing: 6,
                    children: actions,
                  ),
                ),
              Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: const EdgeInsetsDirectional.fromSTEB(10, 0, 10, 0),
                  childrenPadding: const EdgeInsetsDirectional.fromSTEB(8, 0, 8, 8),
                  title: const Text(
                    'تفاصيل الاتفاقية',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: AppColors.navy,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  collapsedIconColor: AppColors.navy,
                  iconColor: AppColors.navy,
                  children: [_agreementDetailsCard(a)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _agreementQuickAction(
    String label,
    IconData icon,
    VoidCallback? onPressed, {
    bool danger = false,
  }) => OutlinedButton.icon(
    onPressed: onPressed,
    icon: Icon(icon, size: 16),
    label: Text(label),
    style: OutlinedButton.styleFrom(
      foregroundColor: danger ? const Color(0xFFD9534F) : AppColors.navy,
      backgroundColor: danger ? const Color(0xFFFFF6F6) : const Color(0xFFF8FAFD),
      side: BorderSide(
        color: danger ? const Color(0xFFF3D2D2) : const Color(0xFFDFE5EC),
      ),
      visualDensity: VisualDensity.compact,
      minimumSize: const Size(0, 32),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
  );

  Widget _agreementDetailsCard(Map<String, dynamic> a) {
    final id = a['id'].toString(), status = a['status'].toString();
    final version = a['version'] is Map
        ? Map<String, dynamic>.from(a['version'])
        : null;
    final approval = a['approval'] is Map
        ? Map<String, dynamic>.from(a['approval'])
        : null;
    final own = a['membership_id']?.toString() == _profile?['id']?.toString();
    final changeRequests = a['change_requests'] is List
        ? (a['change_requests'] as List).whereType<Map>().map((r) => Map<String, dynamic>.from(r)).toList()
        : <Map<String, dynamic>>[];
    final hasPendingChange = changeRequests.any((r) => r['status'] == 'pending_employee');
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
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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
            if (_has('employee_agreements.manage') &&
                status == 'accepted' &&
                hasPendingChange)
              const Text(
                'يوجد طلب تغيير بانتظار الموظف؛ تبقى النسخة المعتمدة الحالية سارية.',
                textAlign: TextAlign.right,
                style: TextStyle(color: AppColors.navy),
              ),
            if (changeRequests.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('طلبات تغيير الاتفاقية', style: TextStyle(fontWeight: FontWeight.bold)),
              ...changeRequests.map(
                (request) => _changeRequestCard(request, own: own, agreement: a),
              ),
            ],
          ],
        ),
    );
  }

  @override
  void dispose() {
    _tabs.dispose();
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
  const _SignaturePad({super.key, required this.title, required this.onChanged});
  final String title;
  final ValueChanged<Uint8List?> onChanged;

  @override
  State<_SignaturePad> createState() => _SignaturePadState();
}

class _SignaturePadState extends State<_SignaturePad> {
  final List<Offset?> _points = [];

  void _clear() {
    setState(_points.clear);
    widget.onChanged(null);
  }

  Future<void> _openLockedSignaturePad() async {
    var points = List<Offset?>.of(_points);
    var padSize = Size.zero;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => PopScope(
          canPop: false,
          child: Dialog.fullscreen(
            child: SafeArea(
              child: Scaffold(
                appBar: AppBar(
                  automaticallyImplyLeading: false,
                  title: Text(widget.title),
                  actions: [
                    IconButton(
                      tooltip: 'مسح التوقيع',
                      onPressed: () => setDialogState(() => points.clear()),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
                body: Column(
                  children: [
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'وقّع داخل المساحة أدناه. الشاشة مقفلة على وضع التوقيع حتى تضغط حفظ أو إلغاء.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: AspectRatio(
                            aspectRatio: 4,
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                padSize = constraints.biggest;
                                return ClipRect(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onPanStart: (details) => setDialogState(
                                      () => points.add(Offset(
                                        (details.localPosition.dx / padSize.width).clamp(0, 1).toDouble(),
                                        (details.localPosition.dy / padSize.height).clamp(0, 1).toDouble(),
                                      )),
                                    ),
                                    onPanUpdate: (details) => setDialogState(
                                      () => points.add(Offset(
                                        (details.localPosition.dx / padSize.width).clamp(0, 1).toDouble(),
                                        (details.localPosition.dy / padSize.height).clamp(0, 1).toDouble(),
                                      )),
                                    ),
                                    onPanEnd: (_) => setDialogState(() => points.add(null)),
                                    child: CustomPaint(
                                      size: padSize,
                                      painter: _SignaturePainter(points),
                                      child: const SizedBox.expand(),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.of(dialogContext).pop(),
                              child: const Text('إلغاء'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: points.whereType<Offset>().isEmpty
                                  ? null
                                  : () async {
                                      final recorder = ui.PictureRecorder();
                                      final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 640, 160));
                                      canvas.drawColor(Colors.white, BlendMode.src);
                                      _SignaturePainter(points).paint(canvas, const Size(640, 160));
                                      final image = await recorder.endRecording().toImage(1280, 320);
                                      final data = await image.toByteData(format: ui.ImageByteFormat.png);
                                      image.dispose();
                                      if (data == null || !mounted) return;
                                      setState(() {
                                        _points
                                          ..clear()
                                          ..addAll(points);
                                      });
                                      widget.onChanged(data.buffer.asUint8List());
                                      if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                                    },
                              icon: const Icon(Icons.check),
                              label: const Text('حفظ التوقيع'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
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
        GestureDetector(
          onTap: _openLockedSignaturePad,
          child: Container(
            height: 105,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xFFD5DDE5)),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(painter: _SignaturePainter(_points)),
                if (_points.isEmpty)
                  const Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.draw_outlined, size: 18),
                        SizedBox(width: 6),
                        Text('اضغط لفتح شاشة التوقيع'),
                      ],
                    ),
                  ),
              ],
            ),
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
