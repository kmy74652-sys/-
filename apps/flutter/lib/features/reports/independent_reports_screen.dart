import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:alshaeri_mobile/shared/task_display_text.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:mime/mime.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme.dart';
import '../../shared/app_shell.dart';
import '../../shared/user_error_messages.dart';
import '../../shared/form_widgets.dart';
import '../../shared/report_number_input.dart';
import '../../shared/report_pdf_theme.dart';
import '../../shared/ui_labels.dart';
import '../tasks/task_report_display.dart';
import '../admin/report_designer_field_types.dart';
import 'independent_signature_capture.dart';

class IndependentReportsScreen extends StatefulWidget {
  const IndependentReportsScreen({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  State<IndependentReportsScreen> createState() =>
      _IndependentReportsScreenState();
}

class _IndependentReportsScreenState extends State<IndependentReportsScreen> {
  final _client = Supabase.instance.client;
  final _values = <String, Map<String, TextEditingController>>{};
  List<_ReportForm> _forms = [];
  Map<String, Map<String, dynamic>> _submissions = {};
  String? _branchId;
  String _employeeName = 'غير محدد';
  String _employeeNo = '';
  String _employeeRole = 'الموظف / المحاسب';
  bool _loading = true;
  String? _error;
  String? _notice;
  List<Map<String, dynamic>> _historyRows = [];
  int _historyCount = 0;
  int _historyPageCount = 0;
  int _approvedHistoryCount = 0;
  bool _historyLoading = false;
  String? _historyError;
  String? _openingHistoryAttachmentKey;
  String? _historyPdfBusyKey;
  String? _busy;
  static const int _historyPageSize = 50;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final fields in _values.values) {
      for (final controller in fields.values) controller.dispose();
    }
    super.dispose();
  }

  String get _today {
    final date = DateTime.now().toUtc().add(const Duration(hours: 3));
    return '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  String _firstText(
    Map<String, dynamic> values,
    List<String> keys, {
    String fallback = '',
  }) {
    for (final key in keys) {
      final value = values[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return fallback;
  }

  Future<void> _load() async {
    if (mounted)
      setState(() {
        _loading = true;
        _error = null;
      });
    try {
      final profileRaw = await _client.rpc('mobile_my_profile');
      final root = profileRaw is Map
          ? Map<String, dynamic>.from(profileRaw)
          : <String, dynamic>{};
      final employee = root['employee'];
      if (employee is! Map)
        throw Exception('لا يوجد ملف موظف نشط مرتبط بالحساب.');
      final profile = Map<String, dynamic>.from(employee);
      _employeeName = _firstText(profile, const [
        'display_name',
        'full_name',
        'name',
      ], fallback: 'غير محدد');
      _employeeNo = _firstText(profile, const [
        'employee_no',
        'employee_number',
      ]);
      _employeeRole = _firstText(profile, const [
        'job_title',
        'role_name',
        'role',
      ], fallback: 'الموظف / المحاسب');
      _branchId = _defaultBranch(profile);
      if (_branchId == null)
        throw Exception(
          'لا يوجد فرع افتراضي مرتبط بحسابك. اطلب من الإدارة تحديد فرعك.',
        );
      final rawForms = await _client.rpc('list_my_dynamic_report_forms');
      final formRows = (rawForms is List ? rawForms : const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      _forms = formRows.map(_ReportForm.fromMap).toList();
      _submissions = {
        for (final row in formRows)
          if (row['status'] != null)
            row['template_id'].toString(): {
              'template_id': row['template_id'],
              'version_id': row['version_id'],
              'status': row['status'],
              'review_note': row['review_note'],
              'created_at': row['created_at'],
              'submitted_at': row['submitted_at'],
              'answers': row['values'] is Map
                  ? row['values']
                  : <String, dynamic>{},
            },
      };
      if (_forms.isNotEmpty) {
        final ids = _forms.map((form) => form.id).toList();
        final rows = await _client
            .from('report_submissions')
            .select(
              'id,form_id,answers,status,review_note,reviewed_by_name,approved_by_name,created_at,submitted_at',
            )
            .eq('employee_id', _client.auth.currentUser!.id)
            .eq('branch_id', _branchId!)
            .eq('report_date', _today)
            .inFilter('form_id', ids);
        for (final row in (rows as List).whereType<Map>()) {
          final formId = row['form_id'].toString();
          final existing = _submissions[formId];
          // التقرير الديناميكي هو المصدر الأساسي. لا تستبدل مسودته بسجل
          // قديم من report_submissions عند إعادة تحميل الشاشة.
          if (existing == null) {
            _submissions[formId] = Map<String, dynamic>.from(row);
          }
        }
      }
      for (final form in _forms) {
        final controllers = _values.putIfAbsent(
          form.id,
          () => <String, TextEditingController>{},
        );
        final answers = _submissions[form.id]?['answers'];
        final answerMap = answers is Map ? answers : const <dynamic, dynamic>{};
        for (final field in form.fields) {
          final existing = answerMap[field.key];
          var value = existing == null && field.config['default_value'] != null
              ? field.config['default_value']
              : existing;
          if (field.type == 'datetime' &&
              (value == null || value.toString().trim().isEmpty)) {
            value = DateTime.now().toLocal().toIso8601String();
          }
          controllers.putIfAbsent(field.key, TextEditingController.new).text =
              _raw(value);
        }
      }
    } catch (error) {
      _error = userErrorMessage(
        error,
        fallback: 'تعذر تحميل التقارير اليومية. تحقق من الاتصال والصلاحيات ثم حاول مرة أخرى.',
      );
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        // Keep the sent-history feed independent from today's editable forms.
        // A missing form or branch must not hide previously submitted reports.
        unawaited(_loadHistory(reset: true));
      }
    }
  }

  Future<void> _loadHistory({bool reset = true}) async {
    if (_historyLoading) return;
    final offset = reset ? 0 : _historyRows.length;
    if (mounted) {
      setState(() {
        _historyLoading = true;
        _historyError = null;
      });
    }
    try {
      final raw = await _client.rpc(
        'mobile_list_my_report_history',
        params: {'p_limit': _historyPageSize, 'p_offset': offset},
      );
      final payload = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
      final reports =
          (payload['reports'] is List ? payload['reports'] as List : const [])
              .whereType<Map>()
              .map((row) {
                final report = Map<String, dynamic>.from(row);
                report['answers'] = _withoutHistoryAttachmentPayload(
                  report['answers'],
                );
                return report;
              })
              .toList();
      if (mounted) {
        setState(() {
          _historyRows = reset ? reports : [..._historyRows, ...reports];
          _historyPageCount = _asInt(payload['total_count']);
          _historyCount = _asInt(
            payload['report_count'] ?? payload['total_count'],
          );
          _approvedHistoryCount = _asInt(payload['approved_count']);
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _historyError = userErrorMessage(
            error,
            fallback: 'تعذر تحميل سجل التقارير المرسلة. حاول مرة أخرى.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _historyLoading = false);
    }
  }

  int _asInt(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

  Object? _withoutHistoryAttachmentPayload(Object? value) {
    if (value is Map) {
      final result = <String, dynamic>{};
      var removedPayload = false;
      for (final entry in value.entries) {
        final key = entry.key.toString();
        if (const {
          'contentbase64',
          'content_base64',
          'base64',
          'base64_data',
        }.contains(key.toLowerCase())) {
          removedPayload = true;
          continue;
        }
        result[key] = _withoutHistoryAttachmentPayload(entry.value);
      }
      if (removedPayload) result['_history_attachment_payload_removed'] = true;
      return result;
    }
    if (value is List) {
      return value.map(_withoutHistoryAttachmentPayload).toList();
    }
    return value;
  }

  String? _defaultBranch(Map<String, dynamic> profile) {
    final branches = profile['branches'];
    if (branches is! List) return null;
    for (final branch in branches.whereType<Map>()) {
      if (branch['isDefault'] == true || branch['is_default'] == true) {
        final id = branch['id']?.toString();
        if (id != null && id.isNotEmpty) return id;
      }
    }
    for (final branch in branches.whereType<Map>()) {
      final id = branch['id']?.toString();
      if (id != null && id.isNotEmpty) return id;
    }
    return null;
  }

  String _raw(Object? value) {
    if (value == null) return '';
    return value is String ? value : jsonEncode(value);
  }

  bool _editable(String formId) {
    final status = _submissions[formId]?['status']?.toString();
    return status == null || status == 'draft' || status == 'returned';
  }

  Future<void> _save(_ReportForm form, {required bool submit}) async {
    if (!_editable(form.id) || _busy != null || _branchId == null) return;
    final controllers = _values[form.id] ?? {};
    final answers = <String, dynamic>{};
    for (final field in form.fields) {
      final raw = controllers[field.key]?.text.trim() ?? '';
      if (submit) {
        final validationError = _validateField(field, raw);
        if (validationError != null) {
          setState(() => _error = validationError);
          return;
        }
      }
      if (raw.isEmpty) continue;
      answers[field.key] = _parse(field.type, raw, field.config);
    }
    setState(() {
      _busy = form.id;
      _error = null;
      _notice = null;
    });
    try {
      final current = _submissions[form.id];
      if (!submit && form.versionId != null) {
        await _saveDynamicReport('save_my_dynamic_report_draft', form, answers);
      } else if (submit && form.versionId != null) {
        await _saveDynamicReport('submit_my_dynamic_report', form, answers);
      } else if (current == null) {
        await _client.from('report_submissions').insert({
          'form_id': form.id,
          'employee_id': _client.auth.currentUser!.id,
          'branch_id': _branchId,
          'report_date': _today,
          'answers': answers,
          'status': submit ? 'submitted' : 'draft',
        });
      } else {
        await _client
            .from('report_submissions')
            .update({'answers': answers, if (submit) 'status': 'submitted'})
            .eq('id', current['id']);
      }
      if (mounted)
        setState(
          () =>
              _notice = submit ? 'تم ترحيل التقرير نهائيًا وإرساله للمراجعة.' : 'تم الترحيل غير النهائي. يمكنك مواصلة التعديل قبل الترحيل النهائي.',
        );
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = _friendlySaveError(error));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _saveDynamicReport(
    String function,
    _ReportForm form,
    Map<String, dynamic> answers,
  ) async {
    final params = {
      'p_template_id': form.id,
      'p_version_id': form.versionId,
      'p_report_date': _today,
      'p_values': answers,
      'p_branch_id': _branchId,
    };
    try {
      await _client.rpc(function, params: params);
    } on PostgrestException catch (error) {
      final text = '${error.code ?? ''} ${error.message}'.toLowerCase();
      if (!(text.contains('assignment_invalid') ||
          text.contains('role_assignment') ||
          text.contains('branch'))) {
        rethrow;
      }
      await _client.rpc(function, params: {...params, 'p_branch_id': null});
    }
  }

  String _friendlySaveError(Object error) {
    final text = error is PostgrestException
        ? '${error.code ?? ''} ${error.message}'.toLowerCase()
        : error.toString().toLowerCase();
    if (text.contains('not_authenticated') || text.contains('28000')) {
      return 'انتهت جلسة الدخول. سجّل الدخول مرة أخرى ثم حاول.';
    }
    if (text.contains('dynamic_report_form_not_available')) {
      return 'نموذج التقرير غير متاح حاليًا أو لم يعد معتمدًا.';
    }
    if (text.contains('assignment_invalid') ||
        text.contains('role_assignment')) {
      return 'لا يوجد إسناد صالح لهذا التقرير على حسابك. تواصل مع الإدارة.';
    }
    if (text.contains('already_approved')) {
      return 'تم اعتماد هذا التقرير ولا يمكن تعديله.';
    }
    if (text.contains('permission') || text.contains('42501')) {
      return 'ليست لديك صلاحية حفظ هذا التقرير.';
    }
    return 'تعذر حفظ التقرير حاليًا. تحقق من الاتصال ثم حاول مجددًا.';
  }

  dynamic _parse(
    String type,
    String raw, [
    Map<String, dynamic> config = const {},
  ]) {
    if (const {
      'table',
      'multiselect',
      'signature',
      'date_range',
      'attachment',
      'file',
      'image',
      'multi_image',
    }.contains(type)) {
      try {
        final decoded = jsonDecode(raw);
        final columns = config['columns'];
        if (type == 'table' && decoded is List && columns is List) {
          return decoded.map((entry) {
            if (entry is! Map) return entry;
            final row = Map<String, dynamic>.from(entry);
            for (final column in columns.whereType<Map>()) {
              final key = '${column['key'] ?? ''}';
              if ({
                    'number',
                    'integer',
                    'decimal',
                    'percentage',
                    'quantity',
                    'money',
                  }.contains(column['type']) &&
                  row[key] is String) {
                row[key] = parseReportNumberInput(row[key] as String);
              }
            }
            return row;
          }).toList();
        }
        return decoded;
      } catch (_) {
        return raw;
      }
    }
    if (const {
      'number',
      'integer',
      'decimal',
      'percentage',
      'quantity',
      'money',
      'progress',
    }.contains(type)) {
      return parseReportNumberInput(raw) ?? raw;
    }
    if (type == 'boolean' || type == 'checkbox')
      return raw == 'true'
          ? true
          : raw == 'false'
          ? false
          : raw;
    return raw;
  }

  String? _validateField(_ReportField field, String raw) {
    if (raw.isEmpty)
      return field.required ? 'الحقل «${field.label}» مطلوب.' : null;
    final config = field.config;
    final min = num.tryParse('${config['min'] ?? config['min_value'] ?? ''}');
    final max = num.tryParse('${config['max'] ?? config['max_value'] ?? ''}');
    final minLength = int.tryParse('${config['min_length'] ?? ''}');
    final maxLength = int.tryParse('${config['max_length'] ?? ''}');
    if (minLength != null && raw.length < minLength) {
      return 'الحقل «${field.label}» أقصر من الحد المسموح.';
    }
    if (maxLength != null && raw.length > maxLength) {
      return 'الحقل «${field.label}» أطول من الحد المسموح.';
    }
    if (const {
      'number',
      'integer',
      'decimal',
      'percentage',
      'quantity',
      'money',
      'progress',
    }.contains(field.type)) {
      final value = parseReportNumberInput(raw);
      if (value == null) return 'أدخل رقمًا صحيحًا في الحقل «${field.label}».';
      if (min != null && value < min)
        return 'قيمة «${field.label}» أقل من الحد الأدنى.';
      if (max != null && value > max)
        return 'قيمة «${field.label}» أكبر من الحد الأعلى.';
    }
    if (field.type == 'select' &&
        field.options.isNotEmpty &&
        !field.options.contains(raw)) {
      return 'اختر قيمة صحيحة للحقل «${field.label}».';
    }
    if (field.type == 'multiselect') {
      try {
        final values = jsonDecode(raw);
        if (values is! List ||
            values.any((value) => !field.options.contains(value.toString()))) {
          return 'توجد قيمة غير مسموحة في «${field.label}».';
        }
      } catch (_) {
        return 'أدخل الاختيارات المتعددة للحقل «${field.label}» بصيغة صحيحة.';
      }
    }
    if (field.type == 'signature') {
      try {
        final decoded = jsonDecode(raw);
        final strokes = decoded is Map ? decoded['strokes'] : null;
        if (strokes is! List || strokes.isEmpty) {
          return 'وقّع داخل مربع التوقيع للحقل ${field.label}.';
        }
      } catch (_) {
        return 'أدخل توقيعًا صالحًا في الحقل ${field.label}.';
      }
    }
    if ((field.type == 'date' || field.type == 'datetime') &&
        DateTime.tryParse(raw) == null) {
      return 'استخدم تاريخًا صحيحًا في الحقل ${field.label}.';
    }
    if (field.type == 'date_range' || field.type == 'table') {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! List) return 'قيمة «${field.label}» يجب أن تكون قائمة.';
        if (field.type == 'table' && field.config['columns'] is List) {
          final columns = (field.config['columns'] as List).whereType<Map>();
          for (var index = 0; index < decoded.length; index++) {
            final row = decoded[index];
            if (row is! Map) return 'بيانات الجدول «${field.label}» غير صالحة.';
            for (final column in columns) {
              final type = canonicalReportDesignerTableColumnType(
                column['type'] ?? column['field_type'],
                inputType: column['input_type'],
              );
              if (type == 'date') {
                final value = row['${column['key'] ?? ''}'];
                if (value != null &&
                    '$value'.trim().isNotEmpty &&
                    DateTime.tryParse('$value') == null) {
                  return 'أدخل تاريخًا صالحًا في «${column['label'] ?? column['key']}» بالصف ${index + 1}.';
                }
                continue;
              }
              if (!{
                'number',
                'integer',
                'decimal',
                'percentage',
                'quantity',
                'money',
              }.contains(type))
                continue;
              final value = row['${column['key'] ?? ''}'];
              if (value != null &&
                  '$value'.trim().isNotEmpty &&
                  parseReportNumberInput('$value') == null) {
                return 'أدخل رقمًا صالحًا في «${column['label'] ?? column['key']}» بالصف ${index + 1}.';
              }
            }
          }
        }
      } catch (_) {
        return 'أدخل قيمة «${field.label}» بصيغة JSON صحيحة.';
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => AppShell(
    title: 'التقارير',
    subtitle: 'التقارير اليومية المبنية على النماذج المعتمدة',
    child: _loading
        ? const Center(child: CircularProgressIndicator())
        : DefaultTabController(
            length: 2,
            initialIndex: widget.initialTab.clamp(0, 1).toInt(),
            child: Column(
              children: [
                Material(
                  color: Colors.transparent,
                  child: TabBar(
                    labelColor: AppColors.navy,
                    indicatorColor: AppColors.navy,
                    tabs: const [
                      Tab(text: 'إرسال التقارير'),
                      Tab(text: 'تقاريري المرسلة'),
                    ],
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    children: [_dailyReportsTab(), _historyTab()],
                  ),
                ),
              ],
            ),
          ),
  );

  Widget _dailyReportsTab() => RefreshIndicator(
    onRefresh: _load,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        12,
        8,
        12,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      children: [
        const Text(
          'التقارير اليومية',
          textAlign: TextAlign.right,
          style: TextStyle(
            color: AppColors.navy,
            fontSize: 19,
            fontWeight: FontWeight.bold,
          ),
        ),
        const Text(
          'رحّل التقرير غير نهائيًا أثناء الإكمال، ثم رحّله نهائيًا عند الجاهزية للمراجعة.',
          textAlign: TextAlign.right,
        ),
        if (_error != null) _message(_error!, warning: true),
        if (_notice != null) _message(_notice!),
        if (_forms.isEmpty)
          const Padding(
            padding: EdgeInsets.all(28),
            child: Text(
              'لا توجد نماذج تقارير معتمدة لدورك اليوم.',
              textAlign: TextAlign.center,
            ),
          ),
        for (final form in _forms) _formCard(form),
      ],
    ),
  );

  Widget _historyTab() {
    final hasMore = _historyRows.length < _historyPageCount;
    final showEmpty =
        _historyRows.isEmpty && !_historyLoading && _historyError == null;
    final errorOffset = _historyError == null ? 0 : 1;
    final emptyOffset = showEmpty ? 1 : 0;
    final rowsStart = 1 + errorOffset + emptyOffset;
    final footerIndex = rowsStart + _historyRows.length;
    return RefreshIndicator(
      onRefresh: () => _loadHistory(reset: true),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        itemCount: footerIndex + 1,
        itemBuilder: (context, index) {
          if (index == 0) return _historySummaryCard();
          if (_historyError != null && index == 1) {
            return _message(_historyError!, warning: true);
          }
          if (showEmpty && index == 1 + errorOffset) {
            return const Padding(
              padding: EdgeInsets.all(28),
              child: Text(
                'لا توجد تقارير أُرسلت للإدارة حتى الآن. المسودات غير النهائية لا تظهر في هذا السجل.',
                textAlign: TextAlign.center,
              ),
            );
          }
          if (index >= rowsStart && index < footerIndex) {
            return _historyCard(_historyRows[index - rowsStart]);
          }
          if (_historyLoading) {
            return const Padding(
              padding: EdgeInsets.all(18),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (hasMore) {
            return Padding(
              padding: const EdgeInsets.only(top: 10),
              child: OutlinedButton.icon(
                onPressed: () => _loadHistory(reset: false),
                icon: const Icon(Icons.expand_more),
                label: Text(
                  'عرض المزيد (${_historyRows.length} من $_historyPageCount)',
                ),
              ),
            );
          }
          return const SizedBox(height: 12);
        },
      ),
    );
  }

  Widget _historySummaryCard() => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Expanded(
            child: _historyMetric('إجمالي التقارير المرسلة', _historyCount),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _historyMetric('التقارير المعتمدة', _approvedHistoryCount),
          ),
        ],
      ),
    ),
  );

  Widget _historyMetric(String label, int value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
    decoration: BoxDecoration(
      color: AppColors.canvas,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      children: [
        Text(
          '$value',
          style: const TextStyle(
            color: AppColors.navy,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 11),
        ),
      ],
    ),
  );

  Widget _historyCard(Map<String, dynamic> row) {
    if (row['source'] == 'task_group') return _taskReportGroupCard(row);
    final status = row['status']?.toString() ?? '';
    final title = taskDisplayText(row['title']);
    final reportDate = row['report_date']?.toString() ?? '—';
    return Card(
      margin: const EdgeInsets.only(top: 10),
      child: ExpansionTile(
        leading: const Icon(Icons.description_outlined, color: AppColors.navy),
        title: Row(
          textDirection: TextDirection.rtl,
          children: [
            Expanded(
              child: Text(
                title.isEmpty ? 'تقرير' : title,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            _historyPdfActionButton(row, preview: true),
            _historyPdfActionButton(row, preview: false),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 6,
            runSpacing: 4,
            children: [
              Text('التاريخ: $reportDate'),
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text(UiLabels.reportStatus(status)),
                backgroundColor: _historyStatusColor(status).withOpacity(.12),
                side: BorderSide(
                  color: _historyStatusColor(status).withOpacity(.35),
                ),
                labelStyle: TextStyle(
                  color: _historyStatusColor(status),
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: [_historyDetails(row)],
      ),
    );
  }

  Widget _taskReportGroupCard(Map<String, dynamic> row) {
    final entries = (row['entries'] is List ? row['entries'] as List : const [])
        .whereType<Map>()
        .map((entry) => Map<String, dynamic>.from(entry))
        .toList();
    final reportCount = _asInt(row['entry_count'] ?? entries.length);
    final approvedCount = _asInt(row['approved_entry_count']);
    return Card(
      margin: const EdgeInsets.only(top: 10),
      child: ExpansionTile(
        leading: const Icon(Icons.description_outlined, color: AppColors.navy),
        title: Row(
          textDirection: TextDirection.rtl,
          children: [
            Expanded(
              child: Text(
                taskDisplayText(row['title'], fallback: 'تقارير المهام'),
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            _historyPdfActionButton(row, preview: true),
            _historyPdfActionButton(row, preview: false),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Text(
            'تقارير المهام: $reportCount · المعتمدة: $approvedCount · آخر إرسال: ${row['report_date'] ?? '—'}',
            textAlign: TextAlign.right,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: entries.isEmpty
            ? const [
                Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'لا توجد تفاصيل تقارير ضمن هذه البطاقة.',
                    textAlign: TextAlign.right,
                  ),
                ),
              ]
            : [
                for (var index = 0; index < entries.length; index++)
                  _taskReportEntry(entries[index], index),
              ],
      ),
    );
  }

  Widget _taskReportEntry(Map<String, dynamic> row, int index) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 8),
      childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
      title: Text('تقرير ${index + 1}', textAlign: TextAlign.right),
      subtitle: Text(
        '${UiLabels.reportStatus(row['status']?.toString() ?? '')} · ${_historyTimestamp(row['submitted_at'])}',
        textAlign: TextAlign.right,
      ),
      trailing: const Icon(Icons.expand_more),
      children: [_historyDetails(row)],
    ),
  );

  Widget _historyDetails(Map<String, dynamic> row) {
    final rawAnswers = row['answers'];
    final answers = rawAnswers is Map
        ? Map<String, dynamic>.from(rawAnswers)
        : <String, dynamic>{};
    final fields = (row['fields'] is List ? row['fields'] as List : const [])
        .whereType<Map>()
        .map((field) => Map<String, dynamic>.from(field))
        .toList();
    final knownKeys = <String>{};
    final children = <Widget>[
      _historyInfoLine(
        'نوع التقرير',
        _historySourceLabel(row['source']?.toString() ?? ''),
      ),
      _historyInfoLine('تاريخ الإرسال', _historyTimestamp(row['submitted_at'])),
      if ((row['reviewed_at'] ?? row['approved_at']) != null)
        _historyInfoLine(
          'تاريخ المراجعة / الاعتماد',
          _historyTimestamp(row['approved_at'] ?? row['reviewed_at']),
        ),
      if ((row['branch_name'] ?? '').toString().trim().isNotEmpty)
        _historyInfoLine('الفرع', row['branch_name'].toString()),
      if ((row['review_note'] ?? '').toString().trim().isNotEmpty)
        _historyInfoLine(
          'ملاحظة الإدارة',
          row['review_note'].toString(),
          warning: true,
        ),
      if (row['field_schema_exact'] == false)
        _historyInfoLine(
          'ملاحظة الحقول',
          'لا تحفظ قاعدة البيانات نسخة تسميات الحقول لهذا السجل؛ تُعرض الإجابات بمفاتيحها الأصلية دون إسناد تسميات أحدث إليها.',
        ),
      const Divider(height: 18),
      const Align(
        alignment: Alignment.centerRight,
        child: Text(
          'تفاصيل الحقول',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
    ];
    for (final field in fields) {
      final key = (field['key'] ?? '').toString();
      if (key.isEmpty) continue;
      knownKeys.add(key);
      children.add(
        _historyField(
          (field['label'] ?? key).toString(),
          answers[key],
          type: (field['type'] ?? '').toString(),
          field: field,
          row: row,
          fieldKey: key,
        ),
      );
    }
    for (final entry in answers.entries) {
      final key = entry.key.toString();
      if (!knownKeys.contains(key)) {
        children.add(_historyField(key, entry.value, row: row, fieldKey: key));
      }
    }
    if (answers.isEmpty) {
      children.add(
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'لا توجد إجابات مسجلة لهذا التقرير.',
            textAlign: TextAlign.right,
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _historyInfoLine(String label, String value, {bool warning = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          textDirection: TextDirection.rtl,
          children: [
            SizedBox(
              width: 132,
              child: Text(
                label,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                style: TextStyle(color: warning ? Colors.deepOrange : null),
              ),
            ),
          ],
        ),
      );

  Widget _historyField(
    String label,
    Object? value, {
    String type = '',
    Map<String, dynamic>? field,
    required Map<String, dynamic> row,
    required String fieldKey,
  }) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.all(9),
    decoration: BoxDecoration(
      border: Border.all(color: AppColors.navy.withOpacity(.14)),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          textAlign: TextAlign.right,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        _historyValue(
          value,
          type: type,
          field: field,
          row: row,
          fieldKey: fieldKey,
        ),
      ],
    ),
  );

  Widget _historyValue(
    Object? value, {
    String type = '',
    Map<String, dynamic>? field,
    required Map<String, dynamic> row,
    required String fieldKey,
  }) {
    if (value == null || (value is String && value.trim().isEmpty)) {
      return const Text('—', textAlign: TextAlign.right);
    }
    if (value is bool) {
      return Text(value ? 'نعم' : 'لا', textAlign: TextAlign.right);
    }
    if (type == 'signature' && value is Map && value['strokes'] is List) {
      final strokes = (value['strokes'] as List).whereType<String>().toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('التوقيع الإلكتروني المحفوظ', textAlign: TextAlign.right),
          if (strokes.isNotEmpty)
            SizedBox(
              height: 130,
              child: IndependentSignatureCapture(
                strokes: strokes,
                enabled: false,
                onChanged: (_) {},
              ),
            ),
          Text(
            value['acknowledged'] == true
                ? 'تم تأكيد الإقرار'
                : 'لم يتم تأكيد الإقرار',
            textAlign: TextAlign.right,
          ),
        ],
      );
    }
    if (value is Map && _isHistoryAttachmentItem(value)) {
      return _historyAttachment(
        Map<String, dynamic>.from(value),
        row: row,
        fieldKey: fieldKey,
      );
    }
    if (value is List &&
        value.any((item) => item is Map && _isHistoryAttachmentItem(item))) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var index = 0; index < value.length; index++)
            if (value[index] is Map &&
                _isHistoryAttachmentItem(value[index] as Map))
              _historyAttachment(
                Map<String, dynamic>.from(value[index] as Map),
                row: row,
                fieldKey: fieldKey,
                index: index,
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: SelectableText(
                  _historyJson(value[index]),
                  textAlign: TextAlign.right,
                ),
              ),
        ],
      );
    }
    if (type == 'table' || _isHistoryTableValue(value)) {
      return _historyTable(value, field: field);
    }
    if (value is List) {
      return Text(
        value.map((item) => item.toString()).join('، '),
        textAlign: TextAlign.right,
      );
    }
    if (value is Map) {
      return SelectableText(_historyJson(value), textAlign: TextAlign.right);
    }
    if (value.toString() == 'true' || value.toString() == 'false') {
      return Text(
        value.toString() == 'true' ? 'نعم' : 'لا',
        textAlign: TextAlign.right,
      );
    }
    return SelectableText(value.toString(), textAlign: TextAlign.right);
  }

  bool _isHistoryAttachmentItem(Map item) => const {
    'mimeType',
    '_history_attachment_payload_removed',
    'contentBase64',
    'content_base64',
    'url',
    'publicUrl',
    'public_url',
    'file_name',
    'mime_type',
  }.any(item.containsKey);

  String _historyAttachmentName(Map<String, dynamic> item) => _firstText(
    item,
    const ['name', 'file_name', 'filename'],
    fallback: 'مرفق',
  );

  String _historyAttachmentMime(Map<String, dynamic> item, String name) =>
      _firstText(
        item,
        const ['mimeType', 'mime_type', 'contentType', 'content_type'],
        fallback: lookupMimeType(name) ?? 'application/octet-stream',
      ).toLowerCase();

  bool _isHistoryImage(String mime, String name) =>
      mime.startsWith('image/') ||
      RegExp(
        r'\.(png|jpe?g|webp|gif|bmp)$',
        caseSensitive: false,
      ).hasMatch(name);

  bool _isHistoryPdf(String mime, String name) =>
      mime == 'application/pdf' || name.toLowerCase().endsWith('.pdf');

  String _historyAttachmentUrl(Map<String, dynamic> item) =>
      _firstText(item, const ['url', 'publicUrl', 'public_url']);

  Widget _historyAttachment(
    Map<String, dynamic> item, {
    required Map<String, dynamic> row,
    required String fieldKey,
    int index = 0,
  }) {
    final name = _historyAttachmentName(item);
    final mime = _historyAttachmentMime(item, name);
    final rawSize = item['size'] ?? item['size_bytes'] ?? item['sizeBytes'];
    final size = rawSize == null ? null : '$rawSize';
    final attachmentKey = '${row['source']}:${row['id']}:$fieldKey:$index';
    final opening = _openingHistoryAttachmentKey == attachmentKey;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        _isHistoryImage(mime, name) ? Icons.image_outlined : Icons.attach_file,
      ),
      title: Text(name, textAlign: TextAlign.right),
      subtitle: Text(
        [mime, if (size != null) '$size بايت'].join(' · '),
        textAlign: TextAlign.right,
      ),
      trailing: IconButton(
        tooltip: _isHistoryImage(mime, name) ? 'معاينة الصورة' : 'فتح المرفق',
        onPressed: opening
            ? null
            : () => _openHistoryAttachment(
                row: row,
                fieldKey: fieldKey,
                index: index,
                item: item,
                cacheKey: attachmentKey,
              ),
        icon: opening
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.visibility_outlined),
      ),
    );
  }

  Future<void> _openHistoryAttachment({
    required Map<String, dynamic> row,
    required String fieldKey,
    required int index,
    required Map<String, dynamic> item,
    required String cacheKey,
  }) async {
    if (_openingHistoryAttachmentKey != null) return;
    setState(() => _openingHistoryAttachmentKey = cacheKey);
    try {
      var attachment = item;
      var encoded = '';
      var url = _historyAttachmentUrl(item);
      final uri = Uri.tryParse(url);
      if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
        final opened = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
        if (!opened) throw Exception('attachment_url_open_failed');
        return;
      }
      final source = row['source']?.toString() ?? '';
      final reportId = row['id']?.toString() ?? '';
      if (source.isEmpty || reportId.isEmpty)
        throw Exception('attachment_reference_missing');
      final result = await _client.rpc(
        'mobile_get_my_report_attachment',
        params: {
          'p_source': source,
          'p_report_id': reportId,
          'p_field_key': fieldKey,
          'p_index': index,
        },
      );
      if (result is! Map) throw Exception('attachment_not_found');
      attachment = Map<String, dynamic>.from(result);
      encoded = _firstText(attachment, const [
        'contentBase64',
        'content_base64',
      ]);
      url = _historyAttachmentUrl(attachment);
      final fetchedUri = Uri.tryParse(url);
      if (encoded.isEmpty &&
          fetchedUri != null &&
          (fetchedUri.scheme == 'https' || fetchedUri.scheme == 'http')) {
        final opened = await launchUrl(
          fetchedUri,
          mode: LaunchMode.externalApplication,
        );
        if (!opened) throw Exception('attachment_url_open_failed');
        return;
      }
      if (encoded.isEmpty) throw Exception('attachment_content_missing');
      final clean = encoded.contains(',')
          ? encoded.substring(encoded.indexOf(',') + 1)
          : encoded;
      final bytes = Uint8List.fromList(base64Decode(clean));
      if (!mounted) return;
      final name = _historyAttachmentName(attachment);
      final mime = _historyAttachmentMime(attachment, name);
      if (_isHistoryImage(mime, name)) {
        await showDialog<void>(
          context: context,
          useSafeArea: true,
          builder: (dialogContext) => Dialog.fullscreen(
            child: Scaffold(
              appBar: AppBar(
                title: Text(name),
                leading: IconButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
              body: Center(
                child: InteractiveViewer(
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
            ),
          ),
        );
      } else if (_isHistoryPdf(mime, name)) {
        await showDialog<void>(
          context: context,
          useSafeArea: true,
          builder: (dialogContext) => Dialog.fullscreen(
            child: Scaffold(
              appBar: AppBar(
                title: Text(name),
                leading: IconButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
              body: PdfPreview(
                canChangeOrientation: false,
                canChangePageFormat: false,
                allowPrinting: true,
                allowSharing: true,
                pdfFileName: name,
                build: (_) async => bytes,
              ),
            ),
          ),
        );
      } else {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('المرفق محفوظ'),
            content: Text(
              'تم جلب «$name» بأمان، لكن لا تتوفر معاينة داخل التطبيق لهذا النوع من الملفات.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('إغلاق'),
              ),
            ],
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تعذر فتح المرفق. تحقق من الاتصال ثم حاول مجددًا.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _openingHistoryAttachmentKey = null);
    }
  }

  Widget _historyPdfActionButton(
    Map<String, dynamic> row, {
    required bool preview,
  }) {
    final actionKey =
        '${row['source']}:${row['id']}:${preview ? 'preview' : 'export'}';
    final isBusy = _historyPdfBusyKey == actionKey;
    return IconButton(
      tooltip: preview ? 'معاينة PDF' : 'تصدير PDF',
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
      padding: EdgeInsets.zero,
      onPressed: _historyPdfBusyKey != null
          ? null
          : () => _openHistoryPdf(row, preview: preview, actionKey: actionKey),
      icon: isBusy
          ? const SizedBox(
              width: 17,
              height: 17,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              preview
                  ? Icons.visibility_outlined
                  : Icons.picture_as_pdf_outlined,
              size: 20,
              color: AppColors.navy,
            ),
    );
  }

  Future<void> _openHistoryPdf(
    Map<String, dynamic> row, {
    required bool preview,
    required String actionKey,
  }) async {
    if (_historyPdfBusyKey != null) return;
    setState(() => _historyPdfBusyKey = actionKey);
    try {
      final bytes = await _buildHistoryPdf(row);
      if (!mounted) return;
      final fileName = _historyPdfFileName(
        taskDisplayText(row['title'], fallback: 'تقرير'),
      );
      if (preview) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                backgroundColor: Colors.white,
                appBar: AppBar(
                  title: const Text('معاينة التقرير قبل التصدير'),
                  leading: IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ),
                body: PdfPreview(
                  canChangeOrientation: false,
                  canChangePageFormat: false,
                  allowPrinting: true,
                  allowSharing: true,
                  pdfFileName: fileName,
                  build: (_) async => bytes,
                ),
              ),
            ),
          ),
        );
      } else {
        await Printing.sharePdf(bytes: bytes, filename: fileName);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              preview
                  ? 'تعذرت معاينة التقرير بصيغة PDF. حاول مرة أخرى.'
                  : 'تعذر تصدير التقرير بصيغة PDF. حاول مرة أخرى.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _historyPdfBusyKey = null);
    }
  }

  String _historyPdfFileName(String title) {
    var safe = reportPdfSafeText(title)
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ');
    safe = safe.replaceAll(RegExp(r'\s+'), ' ').trim();
    safe = safe.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '');
    if (safe.isEmpty) safe = 'تقرير الموظف';
    return '$safe.pdf';
  }

  Future<Uint8List> _buildHistoryPdf(Map<String, dynamic> row) async {
    final rawEntries = row['source'] == 'task_group' && row['entries'] is List
        ? row['entries'] as List
        : <Object?>[row];
    final reports = rawEntries
        .whereType<Map>()
        .map((entry) => Map<String, dynamic>.from(entry))
        .toList();
    final reportTheme = await ReportPdfTheme.load();
    final document = pw.Document(theme: await ReportPdfTheme.pdfTheme());
    final arabicFont = await ReportPdfTheme.naskhFont();
    final reportDates = reports
        .map((report) => '${report['report_date'] ?? ''}'.trim())
        .where((date) => date.isNotEmpty)
        .toList()
      ..sort();
    final period = reportDates.isEmpty
        ? ''
        : reportDates.first == reportDates.last
        ? reportDates.first
        : 'من ${reportDates.first} إلى ${reportDates.last}';

    pw.Widget employeeReportsHeader() => reportTheme.taskScreenHeader(
      title: 'كشف تقارير الموظف',
      titleFontSize: 14,
      titleHorizontalPadding: 12,
      titleVerticalPadding: 8,
      showGoldRules: false,
      blueRuleAtBottom: true,
      metadata: [
        ['الموظف', _employeeName],
        ['التاريخ', period],
      ],
      arabicFont: arabicFont,
    );

    pw.Widget sectionTitle(String title) =>
        ReportPdfTheme.employeeReportSectionTitle(
          title,
          font: arabicFont,
          textColor: PdfColors.black,
        );

    pw.Widget answer(String label, pw.Widget value) =>
        ReportPdfTheme.employeeReportAnswer(
          label: label,
          value: value,
          font: arabicFont,
        );

    List<pw.Widget> reportWidgets(Map<String, dynamic> report, int index) {
      final rawAnswers = report['answers'];
      final answers = rawAnswers is Map
          ? Map<String, dynamic>.from(rawAnswers)
          : <String, dynamic>{};
      final rawFields = report['fields'] is List
          ? report['fields'] as List
          : const [];
      final fields = rawFields
          .whereType<Map>()
          .map((field) => Map<String, dynamic>.from(field))
          .toList();
      final knownKeys = fields.map((field) => '${field['key'] ?? ''}').toSet();
      for (final key in answers.keys) {
        if (!knownKeys.contains(key)) {
          fields.add({'key': key, 'label': key, 'type': ''});
        }
      }
      final reportDate = report['report_date']?.toString() ?? '';
      final submittedAt = _historyTimestamp(report['submitted_at']);
      final title = (report['title']?.toString() ?? '').trim();
      final displayTitle = title.isEmpty
          ? '${row['title'] ?? 'تقرير الموظف'} · ${index + 1}'
          : title;
      final status = UiLabels.reportStatus(report['status']?.toString() ?? '');
      final widgets = <pw.Widget>[
        sectionTitle(displayTitle),
        answer(
          'تاريخ التقرير',
          pw.Text(
            reportPdfSafeText(reportDate.isEmpty ? '—' : reportDate),
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              font: arabicFont,
              fontSize: ReportPdfTheme.pdfFieldValueFontSize,
              color: PdfColor.fromHex('#253746'),
            ),
          ),
        ),
        answer(
          'تاريخ الإرسال',
          pw.Text(
            reportPdfSafeText(submittedAt.isEmpty ? '—' : submittedAt),
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              font: arabicFont,
              fontSize: ReportPdfTheme.pdfFieldValueFontSize,
              color: PdfColor.fromHex('#253746'),
            ),
          ),
        ),
        if ('${report['branch_name'] ?? ''}'.trim().isNotEmpty)
          answer(
            'الفرع',
            pw.Text(
              reportPdfSafeText('${report['branch_name']}'),
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                font: arabicFont,
                fontSize: ReportPdfTheme.pdfFieldValueFontSize,
                color: PdfColor.fromHex('#253746'),
              ),
            ),
          ),
        answer(
          'الحالة',
          pw.Text(
            reportPdfSafeText(status),
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              font: arabicFont,
              fontSize: ReportPdfTheme.pdfFieldValueFontSize,
              color: PdfColor.fromHex('#253746'),
            ),
          ),
        ),
      ];
      for (final field in fields) {
        final key = '${field['key'] ?? ''}';
        if (key.isEmpty) continue;
        final label = '${field['label'] ?? key}'.trim();
        final value = answers[key];
        final type = '${field['type'] ?? ''}';
        if (type == 'table' || _isHistoryTableValue(value)) {
          widgets.add(_historyPdfTable(field, value));
        } else if (type == 'signature' || reportPdfIsSignature(value)) {
          widgets.add(answer(label, reportPdfSignatureWidget(value)));
        } else {
          widgets.add(
            answer(
              label,
              pw.Text(
                reportPdfSafeText(_historyPdfValue(value)),
                textDirection: pw.TextDirection.rtl,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(
                  font: arabicFont,
                  fontSize: ReportPdfTheme.pdfFieldValueFontSize,
                  color: PdfColor.fromHex('#253746'),
                ),
              ),
            ),
          );
        }
      }
      if (fields.isEmpty) {
        widgets.add(
          pw.Text(
            'لا توجد بيانات مدخلة.',
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(font: arabicFont, fontSize: 10),
          ),
        );
      }
      final reviewNote = '${report['review_note'] ?? ''}'.trim();
      if (reviewNote.isNotEmpty) {
        widgets.add(sectionTitle('ملاحظة الإدارة'));
        widgets.add(
          answer(
            'الملاحظة',
            pw.Text(
              reportPdfSafeText(reviewNote),
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                font: arabicFont,
                fontSize: ReportPdfTheme.pdfFieldValueFontSize,
                color: PdfColor.fromHex('#253746'),
              ),
            ),
          ),
        );
      }
      widgets.add(pw.SizedBox(height: 6));
      return widgets;
    }

    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        build: (_) => [
          employeeReportsHeader(),
          for (var index = 0; index < reports.length; index++)
            ...reportWidgets(reports[index], index),
        ],
        footer: (context) => reportTheme.footer(context),
      ),
    );
    return document.save();
  }

  pw.Widget _historyPdfTable(Map<String, dynamic> field, Object? value) {
    final rows = _historyTableRows(value);
    final columns = _historyTableColumns(field, rows);
    if (columns.isEmpty || rows.isEmpty) {
      return pw.Text(
        'لا توجد صفوف قابلة للعرض.',
        textDirection: pw.TextDirection.rtl,
        textAlign: pw.TextAlign.right,
        style: const pw.TextStyle(fontSize: ReportPdfTheme.pdfTableSmallFontSize),
      );
    }
    final tableFontSize = columns.length <= 4 ? 9.5 : 8.2;
    pw.Widget cell(String text, {bool header = false}) => pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      alignment: pw.Alignment.center,
      child: pw.Text(
        reportPdfSafeText(text),
        textDirection: pw.TextDirection.rtl,
        textAlign: pw.TextAlign.center,
        style: pw.TextStyle(
          fontSize: tableFontSize,
          fontWeight: header ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: header ? ReportPdfTheme.officialNavy : PdfColors.black,
        ),
      ),
    );
    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.Table(
        columnWidths: {
          for (var index = 0; index < columns.length; index++)
            index: const pw.IntrinsicColumnWidth(),
        },
        border: pw.TableBorder.all(
          color: ReportPdfTheme.officialBorder,
          width: .5,
        ),
        children: [
          pw.TableRow(
            decoration: pw.BoxDecoration(
              color: ReportPdfTheme.officialLightBlue,
            ),
            children: [
              for (final column in columns.reversed)
                cell(column['label']!, header: true),
            ],
          ),
          for (final row in rows)
            pw.TableRow(
              children: [
                for (final column in columns.reversed)
                  cell(
                    formatEmployeeReportTableCellValue(
                      column,
                      row[column['key']!],
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  String _historyPdfValue(Object? value) {
    if (value == null) return '—';
    if (value is bool) return value ? 'نعم' : 'لا';
    if (reportPdfIsAttachment(value)) return reportPdfAttachmentText(value);
    if (value is DateTime) return formatArabicDateTime(value.toLocal());
    if (value is List) return value.map(_historyPdfValue).join('، ');
    if (value is Map) {
      return value.entries
          .map((entry) => '${entry.key}: ${_historyPdfValue(entry.value)}')
          .join('، ');
    }
    final text = value.toString();
    final parsedDate = DateTime.tryParse(text);
    return parsedDate == null
        ? text
        : formatArabicDateTime(parsedDate.toLocal());
  }

  bool _isHistoryTableValue(Object? value) {
    final rows = _historyTableRows(value);
    return rows.isNotEmpty &&
        rows.every(
          (row) => !row.values.any(
            (cell) => cell is Map && _isHistoryAttachmentItem(cell),
          ),
        );
  }

  List<Map<String, dynamic>> _historyTableRows(Object? value) {
    Object? decoded = value;
    if (decoded is String) {
      try {
        decoded = jsonDecode(decoded);
      } catch (_) {
        return const [];
      }
    }
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  List<Map<String, dynamic>> _historyTableColumns(
    Map<String, dynamic>? field,
    List<Map<String, dynamic>> rows,
  ) {
    final config = field?['config'];
    final rawColumns = config is Map ? config['columns'] : null;
    if (rawColumns is List) {
      final configured = <Map<String, dynamic>>[];
      for (var index = 0; index < rawColumns.length; index++) {
        final raw = rawColumns[index];
        if (raw is String) {
          configured.add({'key': raw, 'label': _historyTableColumnLabel(raw)});
        } else if (raw is Map) {
          final key = '${raw['key'] ?? 'column_${index + 1}'}';
          final label = '${raw['label'] ?? raw['name'] ?? key}';
          configured.add({
            ...Map<String, dynamic>.from(raw),
            'key': key,
            'label': label,
          });
        }
      }
      if (configured.isNotEmpty) return configured;
    }
    final keys = rows
        .expand((row) => row.keys.map((key) => key.toString()))
        .toSet()
        .toList();
    int columnNumber(String key) {
      final match = RegExp(
        r'^(?:column|col)[_-]?(\d+)$',
        caseSensitive: false,
      ).firstMatch(key);
      return match == null ? 1 << 30 : int.tryParse(match.group(1)!) ?? 1 << 30;
    }

    keys.sort((a, b) {
      final numberOrder = columnNumber(a).compareTo(columnNumber(b));
      return numberOrder == 0 ? a.compareTo(b) : numberOrder;
    });
    return keys
        .map((key) => {'key': key, 'label': _historyTableColumnLabel(key)})
        .toList();
  }

  String _historyTableColumnLabel(String key) {
    final match = RegExp(
      r'^(?:column|col)[_-]?(\d+)$',
      caseSensitive: false,
    ).firstMatch(key);
    if (match != null) return 'العمود ${match.group(1)}';
    return key.replaceAll('_', ' ');
  }

  Widget _historyTable(Object? value, {Map<String, dynamic>? field}) {
    final rows = _historyTableRows(value);
    final columns = _historyTableColumns(field, rows);
    if (rows.isEmpty || columns.isEmpty) {
      return const Text(
        'لا توجد صفوف في هذا الجدول.',
        textAlign: TextAlign.right,
      );
    }
    return Directionality(
      textDirection: TextDirection.rtl,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 42,
          dataRowMinHeight: 40,
          dataRowMaxHeight: 92,
          columnSpacing: 14,
          border: TableBorder.all(color: AppColors.navy.withOpacity(.18)),
          columns: [
            for (final column in columns)
              DataColumn(
                label: Text(
                  column['label']! as String,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.navy,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
          ],
          rows: [
            for (final row in rows)
              DataRow(
                cells: [
                  for (final column in columns)
                    DataCell(
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 150),
                        child: Text(
                          formatEmployeeReportTableCellValue(
                            column,
                            row[column['key']!],
                          ),
                          textAlign: TextAlign.center,
                          softWrap: true,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  String _historyJson(Object value) {
    try {
      return const JsonEncoder.withIndent('  ').convert(value);
    } catch (_) {
      return value.toString();
    }
  }

  String _historyTimestamp(Object? raw) {
    final text = raw?.toString() ?? '';
    if (text.isEmpty) return 'غير متوفر';
    final parsed = DateTime.tryParse(text);
    return parsed == null
        ? text
        : formatArabicDateTime(parsed.toLocal(), separator: ' - ');
  }

  String _historySourceLabel(String source) =>
      const {
        'dynamic': 'نموذج تقارير معتمد',
        'submission': 'نموذج تقرير سابق',
        'role': 'تقرير الدور الوظيفي',
        'task': 'تقرير مهمة',
      }[source] ??
      'تقرير';

  Color _historyStatusColor(String status) => switch (status) {
    'approved' => Colors.green.shade700,
    'returned' => Colors.deepOrange.shade700,
    'reviewed' => Colors.blue.shade700,
    _ => AppColors.navy,
  };

  Widget _reportHeader(_ReportForm form, String status) {
    final employeeLabel = _employeeNo.isEmpty
        ? _employeeName
        : '$_employeeName · $_employeeNo';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.canvas,
        border: Border.all(color: AppColors.navy.withOpacity(.18)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            form.title,
            textAlign: TextAlign.right,
            softWrap: true,
            style: const TextStyle(
              color: AppColors.navy,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          if (form.description.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              form.description,
              textAlign: TextAlign.right,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ],
          const SizedBox(height: 5),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 6,
            runSpacing: 6,
            children: [
              Chip(
                avatar: const Icon(Icons.person_outline, size: 18),
                label: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width - 96,
                  ),
                  child: Text('$_employeeRole: $employeeLabel', softWrap: true),
                ),
                backgroundColor: const Color(0xFFFFF3D6),
              ),
              Chip(
                avatar: const Icon(Icons.event_outlined, size: 18),
                label: Text('التاريخ: $_today'),
              ),
              Chip(
                avatar: const Icon(Icons.flag_outlined, size: 18),
                label: Text('الحالة: ${_status(status)}'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _formCard(_ReportForm form) {
    final current = _submissions[form.id];
    final status = current?['status']?.toString() ?? 'draft';
    final locked = !_editable(form.id);
    final controllers = _values[form.id] ?? {};
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _reportHeader(form, status),
            if ((current?['review_note'] ?? '').toString().trim().isNotEmpty)
              _message(
                'ملاحظة الإدارة: ${current?['review_note']}',
                warning: true,
              ),
            for (final field in form.fields) ...[
              const SizedBox(height: 10),
              Text(
                field.label,
                textAlign: TextAlign.right,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              _fieldEditor(field, controllers[field.key]!, locked),
            ],
            if (!locked) ...[
              const SizedBox(height: 12),
              Row(
                textDirection: TextDirection.rtl,
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy == form.id
                          ? null
                          : () => _save(form, submit: false),
                      child: Text(
                        _busy == form.id ? 'جارٍ الحفظ…' : 'ترحيل غير نهائي',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy == form.id
                          ? null
                          : () => _save(form, submit: true),
                      child: Text(
                        _busy == form.id
                            ? 'جارٍ الإرسال…'
                            : status == 'returned'
                            ? 'إعادة الترحيل النهائي'
                            : 'ترحيل نهائي',
                      ),
                    ),
                  ),
                ],
              ),
            ] else
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text(
                  'تم قفل الإجابات أثناء المراجعة والاعتماد.',
                  textAlign: TextAlign.right,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _fieldEditor(
    _ReportField field,
    TextEditingController controller,
    bool locked,
  ) {
    if (field.type == 'boolean' || field.type == 'checkbox') {
      final selected = controller.text;
      return Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        children: [
          ChoiceChip(
            label: const Text('نعم'),
            selected: selected == 'true',
            onSelected: locked
                ? null
                : (_) => setState(() => controller.text = 'true'),
          ),
          ChoiceChip(
            label: const Text('لا'),
            selected: selected == 'false',
            onSelected: locked
                ? null
                : (_) => setState(() => controller.text = 'false'),
          ),
        ],
      );
    }
    if (field.type == 'select' && field.options.isNotEmpty) {
      return Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: field.options
            .asMap()
            .entries
            .map(
              (entry) => ChoiceChip(
                label: Text(field.optionLabels[entry.key]),
                selected: controller.text == entry.value,
                onSelected: locked
                    ? null
                    : (_) => setState(() => controller.text = entry.value),
              ),
            )
            .toList(),
      );
    }
    if (field.type == 'multiselect' && field.options.isNotEmpty) {
      List<String> selected = [];
      try {
        final decoded = jsonDecode(controller.text);
        if (decoded is List)
          selected = decoded.map((value) => value.toString()).toList();
      } catch (_) {}
      return Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: field.options.asMap().entries.map((entry) {
          final active = selected.contains(entry.value);
          return FilterChip(
            label: Text(field.optionLabels[entry.key]),
            selected: active,
            onSelected: locked
                ? null
                : (value) {
                    final next = [...selected];
                    value ? next.add(entry.value) : next.remove(entry.value);
                    setState(() => controller.text = jsonEncode(next));
                  },
          );
        }).toList(),
      );
    }
    if (field.type == 'table') {
      return _tableEditor(field, controller, locked);
    }
    if (field.type == 'date') {
      final selected = DateTime.tryParse(controller.text)?.toLocal();
      return InkWell(
        onTap: locked
            ? null
            : () async {
                final today = DateTime.now();
                final picked = await showDatePicker(
                  context: context,
                  initialDate: selected ?? today,
                  firstDate: DateTime(1900),
                  lastDate: DateTime(2100),
                );
                if (picked == null || !mounted) return;
                setState(() {
                  controller.text =
                      '${picked.year.toString().padLeft(4, '0')}-'
                      '${picked.month.toString().padLeft(2, '0')}-'
                      '${picked.day.toString().padLeft(2, '0')}';
                });
              },
        child: InputDecorator(
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            suffixIcon: Icon(Icons.calendar_today_outlined),
          ),
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              selected == null
                  ? 'اختر التاريخ'
                  : '${selected.day.toString().padLeft(2, '0')}/'
                        '${selected.month.toString().padLeft(2, '0')}/'
                        '${selected.year}',
              textAlign: TextAlign.right,
            ),
          ),
        ),
      );
    }
    if (field.type == 'datetime') {
      return _automaticDateTimeEditor(controller);
    }
    if (field.type == 'signature') {
      return _signatureEditor(field, controller, locked);
    }
    if (const {
      'attachment',
      'file',
      'image',
      'multi_image',
    }.contains(field.type)) {
      return _attachmentEditor(field, controller, locked);
    }
    return TextField(
      controller: controller,
      enabled: !locked,
      textAlign: TextAlign.right,
      scrollPadding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom + 120,
      ),
      maxLines: field.longText ? 4 : 1,
      inputFormatters:
          const {
            'number',
            'integer',
            'decimal',
            'percentage',
            'quantity',
            'money',
            'progress',
          }.contains(field.type)
          ? [reportNumberInputFormatter]
          : null,
      keyboardType:
          const {
            'number',
            'integer',
            'decimal',
            'percentage',
            'quantity',
            'money',
          }.contains(field.type)
          ? const TextInputType.numberWithOptions(decimal: true, signed: true)
          : TextInputType.text,
      decoration: InputDecoration(
        hintText: _hint(field.type),
        border: const OutlineInputBorder(),
      ),
    );
  }

  Widget _automaticDateTimeEditor(TextEditingController controller) {
    final parsed = DateTime.tryParse(controller.text)?.toLocal();
    final value = parsed == null
        ? controller.text
        : formatArabicDateTime(parsed, separator: ' - ');
    return InputDecorator(
      decoration: const InputDecoration(
        border: OutlineInputBorder(),
        prefixIcon: Icon(Icons.schedule_outlined),
        suffixIcon: Tooltip(
          message: 'يُعبّأ تلقائيًا ولا يمكن تعديله يدويًا',
          child: Icon(Icons.lock_outline),
        ),
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Text(
          value.isEmpty ? 'يُعبّأ تلقائيًا عند فتح التقرير' : value,
          textAlign: TextAlign.right,
          style: TextStyle(
            color: value.isEmpty ? Colors.black54 : AppColors.navy,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  List<Map<String, dynamic>> _tableRows(TextEditingController controller) {
    try {
      final value = jsonDecode(controller.text);
      if (value is List) {
        return value
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  List<Map<String, dynamic>> _tableColumns(_ReportField field) {
    final raw = field.config['columns'];
    if (raw is! List)
      return [
        {'key': 'value', 'label': 'القيمة', 'type': 'short_text'},
      ];
    final columns = <Map<String, dynamic>>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is String) {
        columns.add({'key': item, 'label': item, 'type': 'short_text'});
      } else if (item is Map) {
        final map = Map<String, dynamic>.from(item);
        columns.add({
          'key': (map['key'] ?? 'column_${i + 1}').toString(),
          'label': (map['label'] ?? map['name'] ?? map['key'] ?? 'عمود')
              .toString(),
          'type': canonicalReportDesignerTableColumnType(
            map['type'] ?? map['field_type'],
            inputType: map['input_type'],
          ),
          'options': map['options'] is List
              ? (map['options'] as List).map((e) => e.toString()).toList()
              : <String>[],
        });
      }
    }
    return columns.isEmpty
        ? [
            {'key': 'value', 'label': 'القيمة', 'type': 'short_text'},
          ]
        : columns;
  }

  Widget _tableEditor(
    _ReportField field,
    TextEditingController controller,
    bool locked,
  ) {
    final columns = _tableColumns(field);
    final rows = _tableRows(controller);
    void saveRows(List<Map<String, dynamic>> next) =>
        setState(() => controller.text = jsonEncode(next));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var rowIndex = 0; rowIndex < rows.length; rowIndex++)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            color: const Color(0xFFF7FAFB),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    textDirection: TextDirection.rtl,
                    children: [
                      Expanded(
                        child: Text(
                          'الصف ${rowIndex + 1}',
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        tooltip: 'حذف الصف',
                        onPressed: locked
                            ? null
                            : () {
                                final next = [...rows]..removeAt(rowIndex);
                                saveRows(next);
                              },
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                  for (final column in columns)
                    _tableCell(
                      column,
                      row: rows[rowIndex],
                      locked: locked,
                      onChanged: (value) {
                        final next = [...rows];
                        next[rowIndex] = {
                          ...next[rowIndex],
                          column['key'].toString(): value,
                        };
                        saveRows(next);
                      },
                    ),
                ],
              ),
            ),
          ),
        OutlinedButton.icon(
          onPressed: locked
              ? null
              : () {
                  final row = <String, dynamic>{
                    for (final column in columns)
                      column['key'].toString(): column['type'] == 'date'
                          ? _today
                          : '',
                  };
                  saveRows([...rows, row]);
                },
          icon: const Icon(Icons.add),
          label: const Text('إضافة صف'),
        ),
      ],
    );
  }

  Widget _tableCell(
    Map<String, dynamic> column, {
    required Map<String, dynamic> row,
    required bool locked,
    required ValueChanged<String> onChanged,
  }) {
    final key = column['key'].toString();
    final type = column['type'].toString();
    final value = row[key]?.toString() ?? '';
    final options = column['options'] is List
        ? (column['options'] as List).map((e) => e.toString()).toList()
        : <String>[];
    if (type == 'select' && options.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Wrap(
          alignment: WrapAlignment.end,
          spacing: 6,
          children: [
            Text('${column['label']}:', textAlign: TextAlign.right),
            ...options.map(
              (option) => ChoiceChip(
                label: Text(option),
                selected: value == option,
                onSelected: locked ? null : (_) => onChanged(option),
              ),
            ),
          ],
        ),
      );
    }
    if (type == 'boolean') {
      return CheckboxListTile(
        value: value == 'true',
        title: Text(column['label'].toString(), textAlign: TextAlign.right),
        controlAffinity: ListTileControlAffinity.leading,
        onChanged: locked
            ? null
            : (checked) => onChanged(checked == true ? 'true' : 'false'),
      );
    }
    if (type == 'date') {
      final selected = DateTime.tryParse(value)?.toLocal();
      final shown = selected ?? DateTime.now();
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: InkWell(
          onTap: locked
              ? null
              : () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: selected ?? DateTime.now(),
                    firstDate: DateTime(1900),
                    lastDate: DateTime(2100),
                  );
                  if (picked == null || !mounted) return;
                  onChanged(
                    '${picked.year.toString().padLeft(4, '0')}-'
                    '${picked.month.toString().padLeft(2, '0')}-'
                    '${picked.day.toString().padLeft(2, '0')}',
                  );
                },
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: column['label'].toString(),
              border: const OutlineInputBorder(),
              suffixIcon: const Icon(Icons.calendar_today_outlined),
            ),
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(
                '${shown.day.toString().padLeft(2, '0')}/'
                '${shown.month.toString().padLeft(2, '0')}/${shown.year}',
                textAlign: TextAlign.right,
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextFormField(
        enabled: !locked,
        textAlign: TextAlign.right,
        scrollPadding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom + 120,
        ),
        initialValue: value,
        inputFormatters:
            const {
              'integer',
              'number',
              'decimal',
              'percentage',
              'quantity',
              'money',
            }.contains(type)
            ? [reportNumberInputFormatter]
            : null,
        keyboardType: TextInputType.text,
        onChanged: onChanged,
        decoration: InputDecoration(
          labelText: column['label'].toString(),
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  Widget _signatureEditor(
    _ReportField field,
    TextEditingController controller,
    bool locked,
  ) {
    Map<String, dynamic> value = {};
    try {
      final decoded = jsonDecode(controller.text);
      if (decoded is Map) value = Map<String, dynamic>.from(decoded);
    } catch (_) {}
    final strokes = value['strokes'] is List
        ? (value['strokes'] as List).whereType<String>().toList()
        : <String>[];
    final consent = (field.config['consent_text'] ?? '').toString().trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (consent.isNotEmpty) Text(consent, textAlign: TextAlign.right),
        IndependentSignatureCapture(
          strokes: strokes,
          enabled: !locked,
          onChanged: (next) => setState(
            () => controller.text = jsonEncode({...value, 'strokes': next}),
          ),
        ),
        if (consent.isNotEmpty)
          CheckboxListTile(
            value: value['acknowledged'] == true,
            title: const Text('أوافق على نص الإقرار'),
            controlAffinity: ListTileControlAffinity.leading,
            onChanged: locked
                ? null
                : (checked) => setState(
                    () => controller.text = jsonEncode({
                      ...value,
                      'strokes': strokes,
                      'acknowledged': checked == true,
                    }),
                  ),
          ),
        TextButton.icon(
          onPressed: locked
              ? null
              : () => setState(
                  () => controller.text = jsonEncode({
                    'strokes': <String>[],
                    'acknowledged': false,
                  }),
                ),
          icon: const Icon(Icons.delete_outline),
          label: const Text('مسح التوقيع'),
        ),
      ],
    );
  }

  List<Map<String, dynamic>> _attachments(TextEditingController controller) {
    try {
      final value = jsonDecode(controller.text);
      if (value is List)
        return value
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList();
    } catch (_) {}
    return [];
  }

  Future<void> _pickAttachments(
    _ReportField field,
    TextEditingController controller,
  ) async {
    try {
      final existing = _attachments(controller);
      final allowMultiple =
          field.type == 'attachment' ||
          field.type == 'file' ||
          field.type == 'multi_image';
      final pickerType = field.type == 'image' || field.type == 'multi_image'
          ? FileType.image
          : FileType.any;
      final files = allowMultiple
          ? await FilePicker.pickFiles(type: pickerType)
          : [
              if (await FilePicker.pickFile(type: pickerType) case final file?)
                file,
            ];
      if (files.isEmpty) return;
      final max = field.type == 'image' ? 1 : 5;
      if (existing.length + files.length > max)
        throw Exception('الحد الأقصى $max مرفقات لهذا الحقل.');
      final next = [...existing];
      for (final file in files) {
        final size = await file.length() ?? 0;
        if (size <= 0 || size > 2 * 1024 * 1024) {
          throw Exception('حجم المرفق يجب ألا يتجاوز 2 ميجابايت.');
        }
        final bytes = await file.readAsBytes();
        final mime = lookupMimeType(file.name) ?? 'application/octet-stream';
        if ((field.type == 'image' || field.type == 'multi_image') &&
            !mime.startsWith('image/')) {
          throw Exception('اختر ملف صورة فقط.');
        }
        next.add({
          'name': file.name,
          'mimeType': mime,
          'size': size,
          'contentBase64': base64Encode(bytes),
        });
      }
      setState(() => controller.text = jsonEncode(next));
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'تعذر إضافة المرفق: ${userErrorMessage(error, fallback: 'تحقق من نوع الملف وحجمه ثم حاول مرة أخرى.')}',
            ),
          ),
        );
    }
  }

  Widget _attachmentEditor(
    _ReportField field,
    TextEditingController controller,
    bool locked,
  ) {
    final items = _attachments(controller);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < items.length; index++)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              '${items[index]['name'] ?? 'مرفق'}',
              textAlign: TextAlign.right,
            ),
            subtitle: Text(
              '${items[index]['mimeType'] ?? ''} · ${items[index]['size'] ?? 0} بايت',
              textAlign: TextAlign.right,
            ),
            trailing: IconButton(
              tooltip: 'حذف المرفق',
              onPressed: locked
                  ? null
                  : () {
                      final next = [...items]..removeAt(index);
                      setState(() => controller.text = jsonEncode(next));
                    },
              icon: const Icon(Icons.delete_outline),
            ),
          ),
        OutlinedButton.icon(
          onPressed: locked ? null : () => _pickAttachments(field, controller),
          icon: const Icon(Icons.attach_file),
          label: Text(items.isEmpty ? 'إضافة مرفق' : 'إضافة مرفق آخر'),
        ),
        const Text(
          'يُحفظ المرفق حاليًا داخل إجابة التقرير بحجم أقصى 2 ميجابايت لكل ملف؛ عقد التخزين المنفصل للتقارير غير موجود بعد.',
          textAlign: TextAlign.right,
          style: TextStyle(fontSize: 11, color: Colors.black54),
        ),
      ],
    );
  }

  String _status(String status) => UiLabels.reportStatus(status);

  String _hint(String type) =>
      const {
        'table',
        'multiselect',
        'signature',
        'date_range',
        'attachment',
        'file',
        'image',
        'multi_image',
      }.contains(type)
      ? 'أدخل القيمة بصيغة JSON'
      : type == 'datetime'
      ? 'يُسجل الوقت عند إدخال الإجابة'
      : 'اكتب الإجابة هنا';

  Widget _message(String text, {bool warning = false}) => Container(
    margin: const EdgeInsets.only(top: 10),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: warning ? const Color(0xFFFFF1DC) : const Color(0xFFE8F5EB),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Text(text, textAlign: TextAlign.right),
  );
}

class _ReportForm {
  const _ReportForm({
    required this.id,
    required this.title,
    required this.description,
    required this.versionId,
    required this.fields,
  });
  final String id;
  final String title;
  final String description;
  final String? versionId;
  final List<_ReportField> fields;

  factory _ReportForm.fromMap(Map<String, dynamic> map) => _ReportForm(
    id: map['template_id'].toString(),
    title: (map['title'] ?? 'نموذج تقرير').toString(),
    description: (map['description'] ?? '').toString(),
    versionId: map['version_id']?.toString(),
    fields: (map['fields'] is List ? map['fields'] as List : const [])
        .whereType<Map>()
        .map((field) => _ReportField.fromMap(Map<String, dynamic>.from(field)))
        .toList(),
  );
}

class _ReportField {
  const _ReportField({
    required this.key,
    required this.label,
    required this.type,
    required this.required,
    required this.longText,
    required this.options,
    required this.optionLabels,
    required this.config,
  });
  final String key;
  final String label;
  final String type;
  final bool required;
  final bool longText;
  final List<String> options;
  final List<String> optionLabels;
  final Map<String, dynamic> config;

  factory _ReportField.fromMap(Map<String, dynamic> map) {
    final rawOptions = map['options'] is List
        ? map['options'] as List
        : const [];
    final options = <String>[];
    final optionLabels = <String>[];
    for (final item in rawOptions) {
      final value = item is Map
          ? (item['value'] ??
                    item['key'] ??
                    item['code'] ??
                    item['id'] ??
                    item['label'] ??
                    '')
                .toString()
                .trim()
          : item.toString().trim();
      if (value.isEmpty) continue;
      final rawLabel = item is Map
          ? (item['label'] ?? item['name'] ?? item['title'] ?? value)
                .toString()
                .trim()
          : value;
      options.add(value);
      optionLabels.add(
        rawLabel.isEmpty || RegExp(r'[A-Za-z]').hasMatch(rawLabel)
            ? 'خيار ${options.length}'
            : rawLabel,
      );
    }
    return _ReportField(
      key: (map['key'] ?? '').toString(),
      label: (map['label'] ?? map['key'] ?? 'حقل').toString(),
      type: (map['type'] ?? 'short_text').toString(),
      required: map['required'] == true,
      longText: const {
        'long_text',
        'textarea',
        'notes',
        'decision_notes',
        'table',
        'multiselect',
        'date_range',
        'signature',
      }.contains(map['type']),
      options: options,
      optionLabels: optionLabels,
      config: map['config'] is Map
          ? Map<String, dynamic>.from(map['config'] as Map)
          : <String, dynamic>{},
    );
  }
}
