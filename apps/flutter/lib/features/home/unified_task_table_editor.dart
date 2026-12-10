import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../admin/report_designer_field_types.dart';
import '../admin/report_field_config_editors.dart';
import '../../core/theme.dart';
import '../../shared/app_customizer.dart';
import '../../shared/report_pdf_theme.dart';

typedef AutomaticReportSchemaBuilder = List<Map<String, dynamic>> Function(
  UnifiedTaskRowData row,
  String purpose,
  List<String> instructions,
  List<String> kpis,
);

class UnifiedTaskTableEditor extends StatefulWidget {
  const UnifiedTaskTableEditor({super.key, required this.onSend, this.onSave, this.initialDraft, this.employees = const [], this.branches = const [], this.reports = const [], this.previousTasks = const [], this.onChanged, this.reportSchemaBuilder, this.approvedCycleCustomization = false});
  final Future<void> Function(UnifiedTaskTableDraft draft) onSend;
  final Future<void> Function(UnifiedTaskTableDraft draft)? onSave;
  final UnifiedTaskTableDraft? initialDraft;
  final List<UnifiedEmployeeOption> employees;
  final List<UnifiedBranchOption> branches;
  final List<UnifiedReportOption> reports;
  final List<Map<String, dynamic>> previousTasks;
  final VoidCallback? onChanged;
  final AutomaticReportSchemaBuilder? reportSchemaBuilder;
  final bool approvedCycleCustomization;

  @override
  State<UnifiedTaskTableEditor> createState() => _UnifiedTaskTableEditorState();
}

class _UnifiedTaskTableEditorState extends State<UnifiedTaskTableEditor> {
  final _purpose = TextEditingController();
  final _reportNotes = TextEditingController();
  final _employee = TextEditingController();
  final _role = TextEditingController();
  final _branch = TextEditingController();
  final _startDate = TextEditingController();
  final _firstPeriod = TextEditingController();
  final _breakPeriod = TextEditingController();
  final _secondPeriod = TextEditingController();
  final _responsibilities = <TextEditingController>[TextEditingController()];
  final _authorities = <TextEditingController>[TextEditingController()];
  final _instructions = <TextEditingController>[TextEditingController()];
  final _kpis = <List<TextEditingController>>[
    [TextEditingController(), TextEditingController()],
  ];
  final _rows = <_UnifiedRow>[_UnifiedRow('08:00', '', '', null, '09:00')];
  final _exceptionRows = <_UnifiedRow>[];
  bool _expanded = true;
  bool _sending = false;
  bool _sent = false;
  String _workType = 'دوام كامل';
  String _days = 'الأحد - الخميس';
  String _exception = 'الجمعة';
  String? _reportVersionId;
  String? _reportTemplateId;
  String _reportMode = 'auto';
  final Map<String, List<Map<String, dynamic>>> _customReportSchemas = {};

  @override
  void initState() {
    super.initState();
    AppCustomizer.instance.load();
    _startDate.text = _formatDate(DateTime.now());
    _applyInitialDraft(widget.initialDraft);
  }

  void _applyInitialDraft(UnifiedTaskTableDraft? draft) {
    if (draft == null) return;
    _employee.text = draft.employee;
    _role.text = draft.role;
    _branch.text = draft.branch;
    _startDate.text = draft.startDate.isEmpty ? _startDate.text : draft.startDate;
    _purpose.text = draft.purpose;
    _reportNotes.text = draft.reportNotes;
    _workType = draft.workType.isEmpty ? _workType : draft.workType;
    _days = draft.workDays.isEmpty ? _days : draft.workDays;
    _exception = draft.weeklyException.isEmpty ? _exception : draft.weeklyException;
    _firstPeriod.text = draft.firstPeriod;
    _breakPeriod.text = draft.breakPeriod;
    _secondPeriod.text = draft.secondPeriod;
    _reportTemplateId = draft.reportTemplateId;
    _reportVersionId = draft.reportVersionId;
    _reportMode = draft.reportMode != 'auto'
        ? draft.reportMode
        : !draft.reportRequired
            ? 'none'
            : draft.reportVersionId != null
                ? 'ready'
                : 'auto';
    _customReportSchemas
      ..clear()
      ..addAll(draft.reportSchemasByTask.map(
        (key, schema) => MapEntry(
          key,
          schema
              .map((field) => <String, dynamic>{...field})
              .toList(),
        ),
      ));
    _replaceRows(_rows, draft.rows);
    _replaceRows(_exceptionRows, const []);
    _replaceList(_responsibilities, draft.responsibilities);
    _replaceList(_authorities, draft.authorities);
    _replaceList(_instructions, draft.instructions);
    _replaceKpis(draft.kpis);
  }

  void _replaceRows(List<_UnifiedRow> target, List<UnifiedTaskRowData> source) {
    for (final row in target) row.dispose();
    target
      ..clear()
      ..addAll(source.isEmpty
          ? [_UnifiedRow('', '', '')]
          : source.map((row) => _UnifiedRow.fromTimeValue(
                row.time,
                row.task,
                row.output,
                row.extras,
                row.appointmentDate,
                row.priority,
              )));
  }

  void _replaceList(List<TextEditingController> target, List<String> source) {
    for (final controller in target) controller.dispose();
    target
      ..clear()
      ..addAll((source.isEmpty ? [''] : source).map((value) => TextEditingController(text: value)));
  }

  void _replaceKpis(List<String> source) {
    for (final row in _kpis) {
      for (final controller in row) controller.dispose();
    }
    _kpis
      ..clear()
      ..addAll((source.isEmpty ? [''] : source).map((value) {
        final parts = value.split(':');
        return [TextEditingController(text: parts.first.trim()), TextEditingController(text: parts.length > 1 ? parts.sublist(1).join(':').trim() : '')];
      }));
  }

  @override
  void dispose() {
    _purpose.dispose();
    _reportNotes.dispose();
    _employee.dispose();
    _role.dispose();
    _branch.dispose();
    _startDate.dispose();
    _firstPeriod.dispose();
    _breakPeriod.dispose();
    _secondPeriod.dispose();
    for (final list in [_responsibilities, _authorities, _instructions]) {
      for (final controller in list) controller.dispose();
    }
    for (final row in _kpis) {
      for (final controller in row) controller.dispose();
    }
    for (final row in _rows) row.dispose();
    for (final row in _exceptionRows) row.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant UnifiedTaskTableEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reports != widget.reports && _reportVersionId == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _suggestReportForRole(_role.text);
      });
    }
  }

  void _addTextRow(List<TextEditingController> list) {
    widget.onChanged?.call();
    setState(() => list.add(TextEditingController()));
  }

  void _removeTextRow(List<TextEditingController> list, int index) {
    if (list.length == 1) return;
    widget.onChanged?.call();
    final controller = list.removeAt(index);
    controller.dispose();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    try {
      return _buildEditor(context);
    } catch (error) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 42),
              const SizedBox(height: 8),
              const Text('تعذر بناء محرر المهام', textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text('$error', textAlign: TextAlign.center, style: const TextStyle(fontSize: 11)),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => setState(() => AppCustomizer.instance.resetUnified()),
                icon: const Icon(Icons.restore),
                label: const Text('استعادة إعدادات المهام'),
              ),
            ],
          ),
        ),
      );
    }
  }

  Widget _buildEditor(BuildContext context) => AnimatedBuilder(
    animation: AppCustomizer.instance,
    builder: (context, _) => Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppCustomizer.instance.unifiedRadius), side: const BorderSide(color: Color(0xFFD8E4E0))),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(textDirection: TextDirection.rtl, children: [
            const Icon(Icons.table_chart_outlined, color: AppColors.green), const SizedBox(width: 8),
            Expanded(child: Text(AppCustomizer.instance.unifiedLabel('screenTitle'), textAlign: TextAlign.right, style: TextStyle(fontSize: 16 * AppCustomizer.instance.unifiedFontScale, fontWeight: FontWeight.w900, color: AppColors.navy))),
            IconButton(onPressed: () => setState(() => _expanded = !_expanded), icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more), tooltip: _expanded ? 'طي تفاصيل المهمة' : 'إظهار تفاصيل المهمة'),
          ]),
          if (_expanded) ...[
            const Divider(height: 16), _toolbar(),
            ..._unifiedSections(),
            const SizedBox(height: 12),
            SafeArea(
              top: false,
              minimum: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(textDirection: TextDirection.rtl, children: [
                  Expanded(flex: 3, child: FilledButton.icon(onPressed: _sending || (_sent && widget.onSave == null) ? null : _submit, icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(widget.onSave != null ? Icons.save_outlined : _sent ? Icons.check_circle_outline : Icons.send_outlined), label: Text(_sending ? 'جارٍ الحفظ...' : widget.approvedCycleCustomization ? 'حفظ للإصدار القادم' : widget.onSave != null ? 'حفظ التعديلات' : _sent ? 'تم الإرسال' : 'حفظ وإرسال'))),
                  const SizedBox(width: 8), Expanded(flex: 2, child: OutlinedButton.icon(onPressed: _exportPdf, icon: const Icon(Icons.picture_as_pdf_outlined), label: const Text('تصدير PDF'))),
                ]),
              ),
            ),
          ],
        ]),
      ),
    ),
  );

  List<Widget> _unifiedSections() {
    final store = AppCustomizer.instance;
    final sections = <String, Widget>{
      'employee': _employeeCard(),
      'purpose': _section(store.unifiedLabel('purpose'), TextField(controller: _purpose, onChanged: (_) => widget.onChanged?.call(), textAlign: TextAlign.right, maxLines: 2, decoration: InputDecoration(hintText: store.unifiedLabel('purposeHint')))),
      'hours': _workHours(),
      'daily': _scheduleTable(store.unifiedLabel('daily'), _rows),
      'exception': _scheduleTable('${store.unifiedLabel('exception')} ($_exception)', _exceptionRows),
      'report': _reportSelector(),
      'lists': Column(children: [_editableList('المسؤوليات الأساسية', _responsibilities), const SizedBox(height: 10), _editableList('الصلاحيات وحدود المسؤولية', _authorities), const SizedBox(height: 10), _editableList('التعليمات الإدارية', _instructions)]),
      'kpi': _kpiTable(),
      'notes': _section(store.unifiedLabel('notes'), TextField(controller: _reportNotes, onChanged: (_) => widget.onChanged?.call(), textAlign: TextAlign.right, maxLines: 3, decoration: const InputDecoration(hintText: 'تعليمات إضافية اختيارية؛ نموذج التقرير يحدده القالب المعتمد'))),
      'approval': _approvalStatus(),
    };
    final visibleKeys = store.unifiedSectionOrder
        .where((key) => store.isUnifiedVisible(key))
        .where(sections.containsKey)
        .toList();
    if (visibleKeys.isEmpty) {
      return [
        Padding(
          padding: EdgeInsets.only(top: store.unifiedSpacing),
          child: _section(
            'لا توجد أقسام ظاهرة',
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'تم إخفاء جميع أقسام الجدول الموحد. أظهر قسمًا واحدًا على الأقل للمتابعة.',
                  textAlign: TextAlign.right,
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: () => setState(() => store.resetUnified()),
                    icon: const Icon(Icons.restore),
                    label: const Text('استعادة الأقسام الافتراضية'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ];
    }
    return visibleKeys
        .map((key) => Padding(
              padding: EdgeInsets.only(top: store.unifiedSpacing),
              child: sections[key]!,
            ))
        .toList();
  }

  Widget _toolbar() => Wrap(
    textDirection: TextDirection.rtl,
    spacing: 7,
    runSpacing: 7,
    children: [
      IconButton(onPressed: () { widget.onChanged?.call(); setState(() => _rows.add(_UnifiedRow('', '', ''))); }, icon: const Icon(Icons.add_box_outlined), tooltip: 'إضافة مهمة يومية'),
      IconButton(onPressed: () { widget.onChanged?.call(); setState(() => _exceptionRows.add(_UnifiedRow('', '', ''))); }, icon: const Icon(Icons.event_available_outlined), tooltip: 'إضافة مهمة استثنائية'),
    ],
  );

  Widget _employeeCard() => _section(AppCustomizer.instance.unifiedLabel('employee'), LayoutBuilder(builder: (context, constraints) {
    final fields = <String, Widget>{'employeeField': _employeeField(), 'roleField': _roleField(), 'branchField': _branchField(), 'startDate': _dateField()};
    final keys = fields.keys.where(AppCustomizer.instance.isUnifiedFieldVisible).toList()..sort((a, b) { final la = AppCustomizer.instance.unifiedFieldLayout(a), lb = AppCustomizer.instance.unifiedFieldLayout(b); final row = ((la['row'] as num?)?.toInt() ?? 0).compareTo((lb['row'] as num?)?.toInt() ?? 0); return row != 0 ? row : ((la['column'] as num?)?.toInt() ?? 0).compareTo((lb['column'] as num?)?.toInt() ?? 0); });
    return Wrap(textDirection: TextDirection.rtl, spacing: AppCustomizer.instance.unifiedSpacing, runSpacing: AppCustomizer.instance.unifiedSpacing, children: keys.map((key) { final layout = AppCustomizer.instance.unifiedFieldLayout(key); final span = '${layout['span'] ?? 'half'}'; final width = span == 'full' ? constraints.maxWidth : span == 'third' ? (constraints.maxWidth - AppCustomizer.instance.unifiedSpacing * 2) / 3 : (constraints.maxWidth - AppCustomizer.instance.unifiedSpacing) / 2; return SizedBox(width: width, child: Align(alignment: _alignment('${layout['align'] ?? 'right'}'), child: fields[key])); }).toList());
  }));

  Alignment _alignment(String value) => value == 'left' ? Alignment.centerLeft : value == 'center' ? Alignment.center : Alignment.centerRight;

  Widget _employeeField() => widget.employees.isEmpty
      ? _input(_employee, AppCustomizer.instance.unifiedLabel('employeeField'))
      : DropdownButtonFormField<String>(
          value: widget.employees.any((item) => item.name == _employee.text) ? _employee.text : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: AppCustomizer.instance.unifiedLabel('employeeField'), isDense: true),
          items: widget.employees.map((item) => DropdownMenuItem(value: item.name, child: Text(item.name, overflow: TextOverflow.ellipsis))).toList(),
          onChanged: (value) {
            widget.onChanged?.call();
            setState(() => _employee.text = value ?? '');
            _suggestReportForRole(_role.text);
          },
        );

  Widget _roleField() => DropdownButtonFormField<String>(
    value: const ['المحاسب', 'أمين مخزن', 'عامل تحميل', 'المدير التنفيذي', 'صاحب المؤسسة'].contains(_role.text) ? _role.text : null,
    isExpanded: true,
    decoration: InputDecoration(labelText: AppCustomizer.instance.unifiedLabel('roleField'), isDense: true),
    items: const ['المحاسب', 'أمين مخزن', 'عامل تحميل', 'المدير التنفيذي', 'صاحب المؤسسة'].map((value) => DropdownMenuItem(value: value, child: Text(value, overflow: TextOverflow.ellipsis))).toList(),
    onChanged: (value) {
      if (value == null) return;
      setState(() => _role.text = value);
      _suggestReportForRole(value);
    },
  );

  Widget _branchField() => widget.branches.isEmpty
      ? _input(_branch, AppCustomizer.instance.unifiedLabel('branchField'))
      : DropdownButtonFormField<String>(
          value: widget.branches.any((item) => item.name == _branch.text)
              ? _branch.text
              : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: AppCustomizer.instance.unifiedLabel('branchField'), isDense: true),
          items: widget.branches
              .map((item) => DropdownMenuItem(
                    value: item.name,
                    child: Text(item.name, overflow: TextOverflow.ellipsis),
                  ))
              .toList(),
          onChanged: (value) => setState(() => _branch.text = value ?? ''),
        );

  UnifiedReportOption? get _selectedReport {
    for (final item in widget.reports) {
      if (item.versionId == _reportVersionId) return item;
    }
    return null;
  }

  void _suggestReportForRole(String role) {
    if (_reportMode != 'auto') return;
    if (widget.reports.isEmpty || role.trim().isEmpty) return;
    final roleMap = <String, String>{
      'المحاسب': 'accountant',
      'أمين المخزن': 'warehouse_keeper',
      'أمين مخزن': 'warehouse_keeper',
      'عامل تحميل': 'warehouse_worker',
      'المدير التنفيذي': 'admin_followup',
      'صاحب المؤسسة': 'owner',
    };
    final code = roleMap[role.trim()] ?? role.trim();
    final matches = widget.reports.where((item) => item.roleCode == code).toList();
    final match = matches.isEmpty ? null : matches.first;
    if (match == null || _reportVersionId == match.versionId) return;
    setState(() {
      _reportMode = 'ready';
      _reportVersionId = match.versionId;
      _reportTemplateId = match.templateId;
    });
  }

  List<UnifiedTaskRowData> _currentTaskRows() {
    final rows = _rows
        .where((row) => row.task.text.trim().isNotEmpty)
        .map((row) => UnifiedTaskRowData(
              time: row.timeValue,
              task: row.task.text.trim(),
              output: row.output.text.trim(),
              extras: row.extras,
              appointmentDate: row.appointmentDate.text.trim().isEmpty ? _startDate.text : row.appointmentDate.text.trim(),
              priority: row.priority,
            ))
        .toList();
    rows.addAll(_exceptionRows
        .where((row) => row.task.text.trim().isNotEmpty)
        .map((row) => UnifiedTaskRowData(
              time: '${_exception}: ${row.timeValue}',
              task: row.task.text.trim(),
              output: row.output.text.trim(),
              extras: row.extras,
              appointmentDate: row.appointmentDate.text.trim().isEmpty ? _startDate.text : row.appointmentDate.text.trim(),
              priority: row.priority,
            )));
    return rows;
  }

  List<Map<String, dynamic>> _automaticSchemaFor(UnifiedTaskRowData row) =>
      _customReportSchemas[unifiedTaskReportKey(row)] ??
      widget.reportSchemaBuilder?.call(
            row,
            _purpose.text.trim(),
            _instructions
                .map((value) => value.text.trim())
                .where((value) => value.isNotEmpty)
                .toList(),
            _kpis
                .where((value) => value.any((controller) => controller.text.trim().isNotEmpty))
                .map((value) => '${value[0].text.trim()}: ${value[1].text.trim()}')
                .toList(),
          ) ??
      [
        {'key': 'actual_result', 'label': 'النتيجة الفعلية', 'type': 'textarea', 'required': true},
        {'key': 'execution_status', 'label': 'حالة التنفيذ', 'type': 'select', 'required': true, 'options': ['مكتملة', 'مكتملة جزئيًا', 'تعذر التنفيذ']},
      ];
  List<Map<String, dynamic>> _generalSchemaFor(UnifiedTaskRowData row) =>
      _customReportSchemas[unifiedTaskReportKey(row)] ??
      [
        {'key': 'execution_status', 'label': 'حالة التنفيذ', 'type': 'select', 'required': true, 'options': ['مكتملة', 'قيد التنفيذ', 'مكتملة جزئيًا', 'تعذر التنفيذ']},
        {'key': 'all_tasks_results', 'label': 'نتائج تنفيذ جميع المهام', 'type': 'textarea', 'required': true},
        {'key': 'actual_result', 'label': 'النتيجة الفعلية', 'type': 'textarea', 'required': true},
        {'key': 'notes', 'label': 'ملاحظات مختصرة', 'type': 'textarea', 'required': false},
        {'key': 'attachments', 'label': 'المرفقات', 'type': 'attachment', 'required': false},
      ];
  List<Map<String, dynamic>> _selectedReportSchemaFor(UnifiedTaskRowData row) =>
      _reportMode == 'general' ? _generalSchemaFor(row) : _automaticSchemaFor(row);

  Map<String, dynamic> _normalizeReportField(
    Map<String, dynamic> source,
    int fallbackIndex,
  ) {
    final field = Map<String, dynamic>.from(source);
    final rawType = field['type'] ?? field['field_type'];
    final type = canonicalTaskReportDesignerFieldType(rawType);
    field['type'] = type;
    if (field.containsKey('field_type')) field['field_type'] = type;
    field['key'] ??= field['field_key'] ?? 'field_${fallbackIndex + 1}';
    field['label'] ??= field['name'] ?? 'حقل';
    field['required'] = field['required'] == true || field['is_required'] == true;
    if (field['options'] is List) {
      field['options'] = (field['options'] as List)
          .map((option) => option.toString())
          .toList();
    } else {
      field['options'] = <String>[];
    }
    final config = field['config'] is Map
        ? Map<String, dynamic>.from(field['config'] as Map)
        : <String, dynamic>{};
    final rawColumns = config['columns'] ?? field['columns'];
    if (type == 'table' && rawColumns is List) {
      config['columns'] = rawColumns.asMap().entries.map((entry) {
        final value = entry.value;
        if (value is String) {
          return <String, dynamic>{
            'key': value,
            'label': value,
            'type': 'short_text',
            'required': false,
            'options': <String>[],
          };
        }
        if (value is! Map) return <String, dynamic>{};
        final column = Map<String, dynamic>.from(value);
        final columnType = canonicalReportDesignerTableColumnType(
          column['type'] ?? column['field_type'],
        );
        column['key'] ??= 'column_${entry.key + 1}';
        column['label'] ??= column['name'] ?? column['key'];
        column['type'] = columnType;
        if (column.containsKey('field_type')) column['field_type'] = columnType;
        column['required'] =
            column['required'] == true || column['is_required'] == true;
        column['options'] = column['options'] is List
            ? (column['options'] as List)
                .map((option) => option.toString())
                .toList()
            : <String>[];
        return column;
      }).toList();
    }
    field['config'] = config;
    return field;
  }

  List<Map<String, dynamic>> _reportSchemaForStorage(
    List<Map<String, dynamic>> schema,
  ) => schema.map((source) {
    final field = Map<String, dynamic>.from(source);
    final type = canonicalTaskReportDesignerFieldType(
      field['type'] ?? field['field_type'],
    );
    field['type'] = type;
    if (field.containsKey('field_type')) field['field_type'] = type;
    final config = field['config'] is Map
        ? Map<String, dynamic>.from(field['config'] as Map)
        : <String, dynamic>{};
    if (type == 'table' && config['columns'] is List) {
      config['columns'] = (config['columns'] as List).map((value) {
        if (value is! Map) return value;
        final column = Map<String, dynamic>.from(value);
        final storedType = storedReportDesignerTableColumnType(
          column['type'] ?? column['field_type'],
        );
        column['type'] = storedType;
        if (column.containsKey('field_type')) {
          column['field_type'] = storedType;
        }
        return column;
      }).toList();
    }
    field['config'] = config;
    return field;
  }).toList();

  String? _validateTaskReportSchema(List<Map<String, dynamic>> schema) {
    if (schema.isEmpty || schema.length > 30) {
      return 'يجب أن يحتوي التقرير على 1 إلى 30 حقلًا.';
    }
    final keys = <String>{};
    final keyPattern = RegExp(r'^[a-z][a-z0-9_]{0,63}$');
    for (var index = 0; index < schema.length; index++) {
      final field = schema[index];
      final key = '${field['key'] ?? ''}'.trim();
      final label = '${field['label'] ?? ''}'.trim();
      final type = canonicalTaskReportDesignerFieldType(field['type']);
      if (label.isEmpty || !keyPattern.hasMatch(key) || !keys.add(key)) {
        return 'تحقق من اسم ومفتاح الحقل ${index + 1}؛ المفتاح بالإنجليزية بلا تكرار.';
      }
      final options = (field['options'] as List? ?? const [])
          .map((option) => option.toString().trim())
          .toList();
      if ((type == 'select' || type == 'multiselect') &&
          (options.isEmpty ||
              options.any((option) => option.isEmpty) ||
              options.toSet().length != options.length)) {
        return 'أضف خيارات صحيحة غير مكررة للحقل «$label». ';
      }
      if (type == 'table') {
        final config = field['config'] is Map
            ? Map<String, dynamic>.from(field['config'] as Map)
            : <String, dynamic>{};
        final columns = (config['columns'] as List? ?? const [])
            .whereType<Map>()
            .map((column) => Map<String, dynamic>.from(column))
            .toList();
        if (columns.isEmpty || columns.length > 20) {
          return 'يجب أن يحتوي جدول «$label» على 1 إلى 20 عمودًا.';
        }
        final columnKeys = <String>{};
        for (final column in columns) {
          final columnKey = '${column['key'] ?? ''}'.trim();
          final columnLabel = '${column['label'] ?? ''}'.trim();
          if (columnLabel.isEmpty ||
              !keyPattern.hasMatch(columnKey) ||
              !columnKeys.add(columnKey)) {
            return 'تحقق من أسماء ومفاتيح أعمدة جدول «$label». ';
          }
          final columnOptions = (column['options'] as List? ?? const [])
              .map((option) => option.toString().trim())
              .toList();
          if (canonicalReportDesignerTableColumnType(column['type']) ==
                  'select' &&
              (columnOptions.isEmpty ||
                  columnOptions.any((option) => option.isEmpty) ||
                  columnOptions.toSet().length != columnOptions.length)) {
            return 'أضف خيارات صحيحة لعمود «$columnLabel». ';
          }
        }
      }
    }
    return null;
  }

  Widget _reportSelector() {
    final selected = _selectedReport;
    final tasks = _currentTaskRows();
    return _section(
      AppCustomizer.instance.unifiedLabel('report'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            value: _reportMode == 'ready'
                ? (selected == null ? 'auto' : 'ready:${selected.versionId}')
                : _reportMode,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'تقرير المهمة', isDense: true),
            items: [
              const DropdownMenuItem(value: 'none', child: Text('بدون تقرير')),
              const DropdownMenuItem(value: 'auto', child: Text('التلقائي')),
              const DropdownMenuItem(value: 'general', child: Text('تقرير عام مختصر')),
              if (widget.reports.isEmpty)
                const DropdownMenuItem(value: 'ready-unavailable', enabled: false, child: Text('قالب جاهز (لا توجد قوالب منشورة)')),
              ...widget.reports.map((item) => DropdownMenuItem(
                    value: 'ready:${item.versionId}',
                    child: Text('قالب جاهز: ${item.title}', overflow: TextOverflow.ellipsis),
                  )),
            ],
            onChanged: (value) {
              if (value == null) return;
              if (value == 'none') {
                setState(() { _reportMode = 'none'; _reportVersionId = null; _reportTemplateId = null; });
              } else if (value == 'auto') {
                setState(() { _reportMode = 'auto'; _reportVersionId = null; _reportTemplateId = null; });
              } else if (value == 'general') {
                setState(() { _reportMode = 'general'; _reportVersionId = null; _reportTemplateId = null; });
              } else if (value.startsWith('ready:')) {
                final versionId = value.substring('ready:'.length);
                final item = widget.reports.firstWhere((item) => item.versionId == versionId);
                setState(() { _reportMode = 'ready'; _reportVersionId = item.versionId; _reportTemplateId = item.templateId; });
              }
            },
          ),
          const SizedBox(height: 6),
          Text(
            _reportMode == 'none'
                ? 'لن يُطلب من الموظف تعبئة تقرير يومي لهذه المهمة.'
                : _reportMode == 'general'
                    ? 'سيُنشئ النظام تقريرًا واحدًا موحّدًا يشمل جميع مهام الجدول: الحالة والنتائج والملاحظات والمرفقات.'
                : _reportMode == 'ready'
                    ? 'سيستخدم الموظف القالب الجاهز المحدد أعلاه.'
                    : 'سيُنشئ النظام تقريرًا مناسبًا لطبيعة كل مهمة ويمكنك معاينته وتعديله قبل الإرسال.',
            textAlign: TextAlign.right,
            style: const TextStyle(color: Colors.black54),
          ),
          if (selected != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: const Color(0xFFEAF4F0), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFB8CEC5))),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(selected.title, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w900, color: AppColors.navy)),
                  const SizedBox(height: 5),
                  Text('الإصدار ${selected.versionNumber} · ${selected.fieldCount} حقول · ${selected.requiredFieldCount} إلزامية', textAlign: TextAlign.right),
                  const SizedBox(height: 5),
                  const Text('يمكن معاينة التقرير الخاص بكل مهمة وتعديله قبل الإرسال.', textAlign: TextAlign.right, style: TextStyle(fontSize: 12)),
                  Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: _previewSelectedReport, icon: const Icon(Icons.preview_outlined), label: const Text('معاينة التقرير'))),
                ],
              ),
            ),
          ],
          if (tasks.isNotEmpty)
            Wrap(
              alignment: WrapAlignment.end,
              textDirection: TextDirection.rtl,
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => _previewAutomaticReport(tasks),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: Text(_reportMode == 'general' ? 'معاينة التقرير العام المختصر' : 'معاينة وتعديل تقرير المهمة قبل الإرسال'),
                ),
                if (_reportMode == 'general')
                  OutlinedButton.icon(
                    onPressed: () => _shareGeneralReportPdf(tasks),
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('تصدير PDF / مشاركة واتساب'),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _shareGeneralReportPdf(List<UnifiedTaskRowData> tasks) async {
    try {
      final reportTheme = await ReportPdfTheme.load();
      final regularFontData = await rootBundle.load('assets/fonts/NotoSansArabic-Regular.ttf');
      final boldFontData = await rootBundle.load('assets/fonts/NotoSansArabic-Bold.ttf');
      final font = pw.Font.ttf(regularFontData);
      final boldFont = pw.Font.ttf(boldFontData);
      final document = pw.Document(theme: await ReportPdfTheme.pdfTheme(base: font, bold: boldFont));
      final texts = _UnifiedPdfTexts(
        arabicOrganization: reportTheme.settings.reportCompanyName,
        englishOrganization: reportTheme.settings.reportEnglishCompanyName,
        title: 'التقرير العام المختصر للمهام',
        footer: reportTheme.settings.reportFooterText.trim().isEmpty ? 'NEXORA' : reportTheme.settings.reportFooterText,
      );
      final reportFields = _generalSchemaFor(tasks.first)
          .map((field) => '${field['label'] ?? 'حقل'}${field['required'] == true ? ' (إلزامي)' : ''}')
          .join('، ');
      final rows = tasks.map((row) => <String>[
            row.task,
            row.appointmentDate.isEmpty ? 'غير محدد' : row.appointmentDate,
            row.time.isEmpty ? 'غير محدد' : row.time,
            row.priority,
          ]).toList();
      document.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.fromLTRB(28, 24, 28, 34),
          build: (context) => [
            _classicPdfHeader(reportTheme, texts),
            pw.SizedBox(height: 9),
            _pdfSectionHeader('ملخص التقرير'),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                _pdfTableCell('عدد المهام: ${tasks.length}'),
                _pdfTableCell('حقول التقرير الموحد: $reportFields'),
              ],
            ),
            pw.SizedBox(height: 9),
            _pdfSectionHeader('المهام الموجودة في الجدول الموحد'),
            pw.Table(
              border: pw.TableBorder.all(color: ReportPdfTheme.officialBorder, width: .6),
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(color: ReportPdfTheme.officialLightBlue),
                  children: ['المهمة', 'التاريخ', 'الوقت', 'الأولوية']
                      .map((value) => _pdfTableCell(value, bold: true))
                      .toList(),
                ),
                ...rows.map((row) => pw.TableRow(
                      children: row.reversed.map(_pdfTableCell).toList(),
                    )),
              ],
            ),
          ],
          footer: (context) => reportTheme.footer(context, texts.footer),
        ),
      );
      await Printing.sharePdf(
        bytes: await document.save(),
        filename: 'التقرير-العام-المختصر-للمهام.pdf',
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تصدير التقرير العام: $error', textAlign: TextAlign.right)),
        );
      }
    }
  }

  Future<void> _previewAutomaticReport(List<UnifiedTaskRowData> tasks) async {
    if (_reportMode == 'general') {
      await _previewGeneralReport(tasks);
      return;
    }
    var selectedIndex = 0;
    String? schemaError;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final row = tasks[selectedIndex];
          final schema = _selectedReportSchemaFor(row)
              .asMap()
              .entries
              .map((entry) => _normalizeReportField(entry.value, entry.key))
              .toList();
          final schemaKey = unifiedTaskReportKey(row);
          void refresh() => setDialogState(() {});
          return AlertDialog(
            title: const Text('معاينة وتعديل تقرير المهمة', textAlign: TextAlign.right),
            content: SizedBox(
              width: 620,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DropdownButtonFormField<int>(
                      value: selectedIndex,
                      isExpanded: true,
                      itemHeight: null,
                      menuMaxHeight: 460,
                      decoration: const InputDecoration(labelText: 'المهمة', isDense: true),
                      items: tasks.asMap().entries.map((entry) => DropdownMenuItem(
                            value: entry.key,
                            child: Text(
                              entry.value.task,
                              textAlign: TextAlign.right,
                              softWrap: true,
                            ),
                          )).toList(),
                      onChanged: (value) {
                        if (value == null) return;
                        setDialogState(() {
                          selectedIndex = value;
                          schemaError = null;
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    Text('حقول التقرير: ${schema.length}', textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    ...schema.asMap().entries.map((entry) {
                      final index = entry.key;
                      final field = entry.value;
                      final type = canonicalTaskReportDesignerFieldType(
                        field['type'] ?? field['field_type'],
                      );
                      return Card(
                        key: ValueKey('report-field-$schemaKey-${field['key']}'),
                        margin: const EdgeInsets.only(bottom: 8),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Column(
                            children: [
                              Row(children: [
                                Expanded(child: TextFormField(initialValue: '${field['label'] ?? ''}', textAlign: TextAlign.right, decoration: const InputDecoration(labelText: 'اسم الحقل', isDense: true), onChanged: (value) { field['label'] = value; _customReportSchemas[schemaKey] = schema; })),
                                IconButton(
                                  onPressed: () {
                                    if (index < 0 || index >= schema.length) return;
                                    schema.removeAt(index);
                                    _customReportSchemas[schemaKey] = schema;
                                    setDialogState(() {});
                                  },
                                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                                  tooltip: 'حذف هذا الحقل',
                                ),
                              ]),
                              const SizedBox(height: 6),
                              TextFormField(
                                key: ValueKey('report-field-key-$schemaKey-${field['key']}'),
                                initialValue: '${field['key'] ?? ''}',
                                textAlign: TextAlign.right,
                                decoration: const InputDecoration(labelText: 'مفتاح الحقل', isDense: true),
                                onChanged: (value) {
                                  field['key'] = value.trim();
                                  if (field.containsKey('field_key')) field['field_key'] = value.trim();
                                  _customReportSchemas[schemaKey] = schema;
                                },
                              ),
                              Row(children: [
                                Expanded(child: DropdownButtonFormField<String>(value: reportDesignerFieldTypes.containsKey(type) ? type : 'short_text', decoration: const InputDecoration(labelText: 'نوع الحقل', isDense: true), items: reportDesignerFieldTypes.entries.map((entry) => DropdownMenuItem(value: entry.key, child: Text(entry.value))).toList(), onChanged: (value) {
                                  if (value == null) return;
                                  field['type'] = value;
                                  if (field.containsKey('field_type')) field['field_type'] = value;
                                  if (value == 'table') {
                                    final config = Map<String, dynamic>.from((field['config'] as Map?) ?? const {});
                                    if (config['columns'] is! List || (config['columns'] as List).isEmpty) {
                                      config['columns'] = [
                                        {'key': 'column_1', 'label': 'عمود 1', 'type': 'short_text', 'required': false, 'options': <String>[]},
                                      ];
                                    }
                                    field['config'] = config;
                                  }
                                  _customReportSchemas[schemaKey] = schema;
                                  refresh();
                                })),
                                Checkbox(value: field['required'] == true, onChanged: (value) { field['required'] = value == true; _customReportSchemas[schemaKey] = schema; refresh(); }),
                                const Text('إلزامي'),
                              ]),
                              if (type == 'select' || type == 'multiselect')
                                ReportFieldOptionsEditor(
                                  key: ValueKey('report-options-$schemaKey-${field['key']}'),
                                  keyPrefix: 'task-report-$schemaKey-${field['key']}',
                                  options: (field['options'] as List? ?? const []).map((option) => option.toString()).toList(),
                                  onChanged: (options) {
                                    field['options'] = options;
                                    _customReportSchemas[schemaKey] = schema;
                                    refresh();
                                  },
                                ),
                              if (type == 'table')
                                Builder(builder: (context) {
                                  final config = Map<String, dynamic>.from((field['config'] as Map?) ?? const {});
                                  final columns = (config['columns'] as List? ?? const [])
                                      .whereType<Map>()
                                      .map((column) => Map<String, dynamic>.from(column))
                                      .toList();
                                  return ReportTableColumnsEditor(
                                    key: ValueKey('report-columns-$schemaKey-${field['key']}'),
                                    keyPrefix: 'task-report-$schemaKey-${field['key']}',
                                    columns: columns,
                                    onChanged: (updatedColumns) {
                                      field['config'] = {...config, 'columns': updatedColumns};
                                      _customReportSchemas[schemaKey] = schema;
                                      refresh();
                                    },
                                  );
                                }),
                            ],
                          ),
                        ),
                      );
                    }),
                    if (schemaError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          schemaError!,
                          textAlign: TextAlign.right,
                          style: const TextStyle(color: Colors.red),
                        ),
                      ),
                    OutlinedButton.icon(onPressed: schema.length >= 30 ? null : () { schema.add({'key': 'custom_field_${schema.length + 1}', 'label': 'حقل جديد', 'type': 'short_text', 'required': false, 'options': <String>[], 'config': <String, dynamic>{}}); _customReportSchemas[unifiedTaskReportKey(row)] = schema; schemaError = null; refresh(); }, icon: const Icon(Icons.add), label: Text(schema.length >= 30 ? 'بلغ الحد الأعلى للحقول' : 'إضافة حقل')),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
              FilledButton(onPressed: () {
                final issue = _validateTaskReportSchema(schema);
                if (issue != null) {
                  setDialogState(() => schemaError = issue);
                  return;
                }
                _customReportSchemas[unifiedTaskReportKey(row)] = schema;
                Navigator.pop(dialogContext, {'saved': true});
                widget.onChanged?.call();
              }, child: const Text('حفظ التعديلات')),
            ],
          );
        },
      ),
    );
    if (result != null && mounted) setState(() {});
  }

  Future<void> _previewGeneralReport(List<UnifiedTaskRowData> tasks) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('معاينة التقرير العام المختصر', textAlign: TextAlign.right),
        content: SizedBox(
          width: 760,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'تقرير واحد موحد يشمل جميع مهام الجدول: ${tasks.length} مهمة.',
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    headingRowColor: const WidgetStatePropertyAll(Color(0xFFEAF1EF)),
                    columns: const [
                      DataColumn(label: Text('المهمة')),
                      DataColumn(label: Text('الموعد')),
                      DataColumn(label: Text('الوقت')),
                      DataColumn(label: Text('الأولوية')),
                    ],
                    rows: tasks.map((row) => DataRow(cells: [
                      DataCell(Text(row.task, softWrap: true)),
                      DataCell(Text(row.appointmentDate.isEmpty ? 'غير محدد' : row.appointmentDate)),
                      DataCell(Text(
                        row.time.isEmpty
                            ? 'غير محدد'
                            : _splitUnifiedTimeRange(row.time)
                                .map(_displayUnifiedTime)
                                .join(' - '),
                      )),
                      DataCell(Text(row.priority)),
                    ])).toList(),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'حقول التقرير الواحد لجميع المهام: حالة التنفيذ، نتائج تنفيذ جميع المهام، الملاحظات المختصرة، والمرفقات.',
                  textAlign: TextAlign.right,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
  }

  String _arabicFormula(String formula, List<Map<String, dynamic>> schema) {
    final labels = <String, String>{};
    for (final field in schema) {
      final key = '${field['key'] ?? ''}'.trim();
      final label = '${field['label'] ?? ''}'.trim();
      if (key.isNotEmpty && label.isNotEmpty) labels[key] = label;
    }
    final sum = RegExp(r'^sum_rows\(([a-z][a-z0-9_]*)\.([a-z][a-z0-9_]*)\)$').firstMatch(formula.trim());
    if (sum != null) {
      final table = labels[sum.group(1)!] ?? 'الجدول';
      final column = labels[sum.group(2)!] ?? 'العمود';
      return 'مجموع قيم «$column» من «$table»';
    }
    var translated = formula.replaceAllMapped(
      RegExp(r'\{([a-z][a-z0-9_]*)\}'),
      (match) => '«${labels[match.group(1)!] ?? 'حقل غير مسمى'}»',
    );
    translated = translated.replaceAll('*', ' ضرب ').replaceAll('/', ' ÷ ').replaceAll('+', ' زائد ').replaceAll('-', ' ناقص ');
    return translated.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  void _previewSelectedReport() {
    final selected = _selectedReport;
    if (selected == null) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(selected.title, textAlign: TextAlign.right),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('الإصدار ${selected.versionNumber}', textAlign: TextAlign.right),
          Text('عدد الحقول: ${selected.fieldCount}', textAlign: TextAlign.right),
          Text('الحقول الإلزامية: ${selected.requiredFieldCount}', textAlign: TextAlign.right),
          const SizedBox(height: 12),
          const Text('سيعبئ الموظف هذا النموذج ويحفظ مسودته أو يرسله للإدارة. إعداد الحقول وترتيبها وإلزاميتها من اختصاص الإدارة فقط.', textAlign: TextAlign.right),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('إغلاق'))],
      ),
    );
  }

  Widget _workHours() => _section(AppCustomizer.instance.unifiedLabel('hours'), Wrap(textDirection: TextDirection.rtl, spacing: 8, runSpacing: 8, children: [
    _drop('نظام الدوام', _workType, ['دوام كامل', 'دوام جزئي', 'مناوبة'], (v) => setState(() => _workType = v)),
    _drop('أيام العمل', _days, ['الأحد - الخميس', 'السبت - الخميس', 'حسب المناوبة'], (v) => setState(() => _days = v)),
    _drop('يوم الاستثناء', _exception, ['الجمعة', 'الأحد', 'لا يوجد'], (v) => setState(() => _exception = v)),
    _periodField(_firstPeriod, 'الفترة الأولى', const TimeOfDay(hour: 8, minute: 0), const TimeOfDay(hour: 12, minute: 0)),
    _periodField(_breakPeriod, 'فترة الراحة', const TimeOfDay(hour: 12, minute: 0), const TimeOfDay(hour: 13, minute: 0)),
    _periodField(_secondPeriod, 'الفترة الثانية', const TimeOfDay(hour: 13, minute: 0), const TimeOfDay(hour: 17, minute: 0)),
  ]));

  Widget _scheduleTable(String title, List<_UnifiedRow> source) {
    final configured = AppCustomizer.instance.unifiedScheduleColumns
        .where((key) => !{'time', 'task', 'output'}.contains(key) || AppCustomizer.instance.isUnifiedFieldVisible(key))
        .toList();
    final visible = <String>[...configured];
    if (!visible.contains('appointment')) visible.insert(1, 'appointment');
    if (!visible.contains('priority')) visible.insert(2, 'priority');
    return _section(
      title,
      Scrollbar(
        thumbVisibility: false,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columnSpacing: 18,
            columns: [
              ...visible.map((key) => DataColumn(
                    label: SizedBox(
                      width: _scheduleFieldWidth(key),
                      child: Text(
                        _scheduleColumnLabel(key),
                        softWrap: true,
                        textAlign: TextAlign.right,
                      ),
                    ),
                  )),
              const DataColumn(
                label: SizedBox(
                  width: 96,
                  child: Text('إجراءات', softWrap: true, textAlign: TextAlign.center),
                ),
              ),
            ],
            rows: source.asMap().entries.map((entry) {
            final i = entry.key;
            final row = entry.value;
            return DataRow(cells: [
              for (final key in visible) DataCell(SizedBox(width: _scheduleFieldWidth(key), child: _scheduleField(key, row))),
              DataCell(SizedBox(width: 96, child: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(onPressed: () { widget.onChanged?.call(); setState(() => source.insert(i + 1, _UnifiedRow('', '', ''))); }, icon: const Icon(Icons.add, size: 19)),
                IconButton(onPressed: source.isEmpty ? null : () { widget.onChanged?.call(); final removed = source.removeAt(i); removed.dispose(); setState(() {}); }, icon: const Icon(Icons.delete_outline, size: 19)),
              ]))),
            ]);
            }).toList(),
          ),
        ),
      ),
    );
  }

  String _scheduleColumnLabel(String key) => key == 'appointment'
      ? 'الموعد'
      : key == 'priority'
          ? 'الأولوية'
          : AppCustomizer.instance.unifiedLabel(key);

  Widget _scheduleField(String key, _UnifiedRow row) {
    if (key == 'time') return _timeRangeField(row);
    if (key == 'appointment') return _rowDateField(row);
    if (key == 'priority') return _rowPriorityField(row);
    return TextField(
      controller: key == 'task'
          ? row.task
          : key == 'output'
              ? row.output
              : row.custom(key),
      onChanged: (_) => widget.onChanged?.call(),
      textAlign: _textAlign(key),
      decoration: const InputDecoration(isDense: true),
    );
  }

  Widget _rowDateField(_UnifiedRow row) {
    if (row.appointmentDate.text.trim().isEmpty) row.appointmentDate.text = _startDate.text;
    return TextField(
      controller: row.appointmentDate,
      readOnly: true,
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      decoration: const InputDecoration(
        isDense: true,
        suffixIcon: Icon(Icons.calendar_today_outlined, size: 18),
      ),
      onTap: () async {
        widget.onChanged?.call();
        final initial = DateTime.tryParse(row.appointmentDate.text) ?? DateTime.now();
        final value = await showDatePicker(
          context: context,
          initialDate: initial,
          firstDate: DateTime(2020),
          lastDate: DateTime(2100),
          helpText: 'اختر موعد هذه المهمة',
          cancelText: 'إلغاء',
          confirmText: 'اختيار',
        );
        if (value != null && mounted) setState(() => row.appointmentDate.text = _formatDate(value));
      },
    );
  }

  Widget _rowPriorityField(_UnifiedRow row) => DropdownButtonFormField<String>(
        value: const ['low', 'normal', 'high', 'urgent'].contains(row.priority) ? row.priority : 'normal',
        isExpanded: true,
        decoration: const InputDecoration(isDense: true),
        items: const [
          DropdownMenuItem(value: 'low', child: Text('منخفضة')),
          DropdownMenuItem(value: 'normal', child: Text('عادية')),
          DropdownMenuItem(value: 'high', child: Text('مرتفعة')),
          DropdownMenuItem(value: 'urgent', child: Text('عاجلة')),
        ],
        onChanged: (value) {
          if (value == null) return;
          widget.onChanged?.call();
          setState(() => row.priority = normalizeUnifiedTaskPriority(value));
        },
      );

  Widget _dateField() => TextField(
        controller: _startDate,
        readOnly: true,
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: AppCustomizer.instance.unifiedLabel('startDate'),
          isDense: true,
          suffixIcon: IconButton(
            tooltip: 'اختيار التاريخ',
            onPressed: () { widget.onChanged?.call(); _pickStartDate(); },
            icon: const Icon(Icons.calendar_today_outlined),
          ),
        ),
        onTap: () { widget.onChanged?.call(); _pickStartDate(); },
      );

  Widget _timeRangeField(_UnifiedRow row) => TextFormField(
        key: ValueKey('${identityHashCode(row)}:${row.timeValue}'),
        initialValue: row.timeValue,
        readOnly: true,
        maxLines: 1,
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        style: const TextStyle(fontSize: 12),
        decoration: const InputDecoration(
          labelText: 'وقت التنفيذ',
          hintText: '8:00 ص - 9:00 ص',
          isDense: true,
          suffixIcon: Icon(Icons.schedule_outlined, size: 19),
        ),
        onTap: () {
          widget.onChanged?.call();
          _pickTimeRange(row);
        },
      );

  Widget _periodField(
    TextEditingController controller,
    String label,
    TimeOfDay defaultStart,
    TimeOfDay defaultEnd,
  ) => SizedBox(
        width: 155,
        child: TextField(
          controller: controller,
          readOnly: true,
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            labelText: label,
            hintText: '08:00 - 12:00',
            isDense: true,
            suffixIcon: const Icon(Icons.access_time_outlined, size: 19),
          ),
          onTap: () { widget.onChanged?.call(); _pickPeriod(controller, label, defaultStart, defaultEnd); },
        ),
      );

  String _formatDate(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  String _formatTime(TimeOfDay value) =>
      '${value.hour % 12 == 0 ? 12 : value.hour % 12}:${value.minute.toString().padLeft(2, '0')} ${value.hour < 12 ? 'ص' : 'م'}';

  TimeOfDay _parseTime(String value, TimeOfDay fallback) {
    final normalized = value.trim().replaceAll('صباحًا', 'ص').replaceAll('مساءً', 'م');
    final match = RegExp(r'^(\d{1,2}):(\d{2})\s*([صم])?$').firstMatch(normalized);
    final hour = int.tryParse(match?.group(1) ?? '');
    final minute = int.tryParse(match?.group(2) ?? '');
    final marker = match?.group(3);
    if (hour == null || minute == null || hour > 23 || minute > 59 || (marker != null && hour > 12)) return fallback;
    final normalizedHour = marker == null
        ? hour
        : (hour % 12) + (marker == 'م' ? 12 : 0);
    return TimeOfDay(hour: normalizedHour, minute: minute);
  }

  Future<void> _pickStartDate() async {
    final initial = DateTime.tryParse(_startDate.text) ?? DateTime.now();
    final value = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      helpText: 'اختر تاريخ بدء التطبيق',
      cancelText: 'إلغاء',
      confirmText: 'اختيار',
    );
    if (value != null && mounted) setState(() => _startDate.text = _formatDate(value));
  }

  Future<void> _pickTimeRange(_UnifiedRow row) async {
    final start = await showTimePicker(
      context: context,
      initialTime: _parseTime(row.time.text, TimeOfDay.now()),
      helpText: 'اختر وقت البداية',
      cancelText: 'إلغاء',
      confirmText: 'التالي',
    );
    if (start == null || !mounted) return;
    final defaultEnd = TimeOfDay(hour: (start.hour + 1) % 24, minute: start.minute);
    final end = await showTimePicker(
      context: context,
      initialTime: _parseTime(row.endTime.text, defaultEnd),
      helpText: 'اختر وقت النهاية',
      cancelText: 'إلغاء',
      confirmText: 'حفظ',
    );
    if (end != null && mounted) {
      setState(() {
        row.time.text = _formatTime(start);
        row.endTime.text = _formatTime(end);
      });
    }
  }

  Future<void> _pickPeriod(
    TextEditingController controller,
    String label,
    TimeOfDay defaultStart,
    TimeOfDay defaultEnd,
  ) async {
    final parts = controller.text.split('-').map((part) => part.trim()).toList();
    final start = await showTimePicker(
      context: context,
      initialTime: _parseTime(parts.isNotEmpty ? parts.first : '', defaultStart),
      helpText: 'اختر بداية $label',
      cancelText: 'إلغاء',
      confirmText: 'التالي',
    );
    if (start == null || !mounted) return;
    final end = await showTimePicker(
      context: context,
      initialTime: _parseTime(parts.length > 1 ? parts.last : '', defaultEnd),
      helpText: 'اختر نهاية $label',
      cancelText: 'إلغاء',
      confirmText: 'حفظ',
    );
    if (end != null && mounted) setState(() => controller.text = '${_formatTime(start)} - ${_formatTime(end)}');
  }
  TextAlign _textAlign(String key) {
    final align = '${AppCustomizer.instance.unifiedFieldLayout(key)['align'] ?? 'right'}';
    return align == 'left' ? TextAlign.left : align == 'center' ? TextAlign.center : TextAlign.right;
  }
  double _scheduleFieldWidth(String key) {
    final span = '${AppCustomizer.instance.unifiedFieldLayout(key)['span'] ?? 'half'}';
    if (span == 'full') return 300;
    if (span == 'third') return 130;
    if (key == 'time') return 210;
    if (key == 'appointment') return 150;
    if (key == 'priority') return 130;
    if (key == 'output') return 190;
    return 230;
  }

  Widget _editableList(String title, List<TextEditingController> list) => _section(title, Column(children: [for (var i = 0; i < list.length; i++) Row(children: [Expanded(child: TextField(controller: list[i], onChanged: (_) => widget.onChanged?.call(), textAlign: TextAlign.right, decoration: InputDecoration(isDense: true, hintText: 'أضف بندًا'))), IconButton(onPressed: () { widget.onChanged?.call(); _removeTextRow(list, i); }, icon: const Icon(Icons.delete_outline))]), Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: () { widget.onChanged?.call(); _addTextRow(list); }, icon: const Icon(Icons.add), label: const Text('إضافة بند')))]));

  Widget _kpiTable() => _section(
    'مؤشرات تقييم الأداء',
    Column(
      children: [
        for (var i = 0; i < _kpis.length; i++)
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _kpis[i][0],
                  onChanged: (_) => widget.onChanged?.call(),
                  textAlign: TextAlign.right,
                  decoration: const InputDecoration(labelText: 'المؤشر', isDense: true),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _kpis[i][1],
                  onChanged: (_) => widget.onChanged?.call(),
                  textAlign: TextAlign.right,
                  decoration: const InputDecoration(labelText: 'معيار الإنجاز / القياس', isDense: true),
                ),
              ),
              IconButton(
                onPressed: _kpis.length == 1
                    ? null
                    : () {
                        final row = _kpis.removeAt(i);
                        for (final controller in row) controller.dispose();
                        setState(() {});
                      },
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => setState(() => _kpis.add([TextEditingController(), TextEditingController()])),
            icon: const Icon(Icons.add),
            label: const Text('إضافة مؤشر'),
          ),
        ),
      ],
    ),
  );

  Widget _approvalStatus() => _section(AppCustomizer.instance.unifiedLabel('approval'), const Wrap(textDirection: TextDirection.rtl, spacing: 8, children: [Chip(avatar: Icon(Icons.hourglass_empty, size: 17), label: Text('إقرار الموظف: بانتظار الإقرار')), Chip(avatar: Icon(Icons.rate_review_outlined, size: 17), label: Text('مراجعة المسؤول: لم تبدأ')), Chip(avatar: Icon(Icons.verified_outlined, size: 17), label: Text('اعتماد المدير: مسودة'))]));

  Widget _section(String title, Widget child) => Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: const Color(0xFFF8FBFA), borderRadius: BorderRadius.circular(AppCustomizer.instance.unifiedRadius), border: Border.all(color: const Color(0xFFD8E4E0))), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Text(title, textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w900, color: AppColors.navy, fontSize: 14 * AppCustomizer.instance.unifiedFontScale)), const SizedBox(height: 8), child]));
  Widget _input(TextEditingController controller, String label) => TextField(controller: controller, onChanged: (_) => widget.onChanged?.call(), textAlign: TextAlign.right, decoration: InputDecoration(labelText: label, isDense: true));
  Widget _drop(String label, String value, List<String> values, ValueChanged<String> onChanged) => SizedBox(width: 155, child: DropdownButtonFormField<String>(value: value, isExpanded: true, decoration: InputDecoration(labelText: label, isDense: true), items: values.map((v) => DropdownMenuItem(value: v, child: Text(v, overflow: TextOverflow.ellipsis))).toList(), onChanged: (v) { if (v != null) { widget.onChanged?.call(); onChanged(v); } }));

  Future<void> _submit() async {
    final messenger = ScaffoldMessenger.of(context);
    if (_sent) {
      messenger.showSnackBar(const SnackBar(content: Text('تم إرسال هذا الجدول مسبقًا. افتح شاشة الجدول من جديد لإرسال جدول مستقل.', textAlign: TextAlign.right)));
      return;
    }
    final tasks = _rows
        .where((row) => row.task.text.trim().isNotEmpty)
        .map((row) => UnifiedTaskRowData(
              time: row.timeValue,
              task: row.task.text.trim(),
              output: row.output.text.trim(),
              extras: row.extras,
              appointmentDate: row.appointmentDate.text.trim().isEmpty ? _startDate.text : row.appointmentDate.text.trim(),
              priority: row.priority,
            ))
        .toList();
    final exceptionTasks = _exceptionRows
        .where((row) => row.task.text.trim().isNotEmpty)
        .map((row) => UnifiedTaskRowData(
              time: '${_exception}: ${row.timeValue}',
              task: row.task.text.trim(),
              output: row.output.text.trim(),
              extras: row.extras,
              appointmentDate: row.appointmentDate.text.trim().isEmpty ? _startDate.text : row.appointmentDate.text.trim(),
              priority: row.priority,
            ))
        .toList();
    tasks.addAll(exceptionTasks);
    if (_employee.text.trim().isEmpty || _role.text.trim().isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('اختر الموظف واكتب المسمى الوظيفي قبل الإرسال.', textAlign: TextAlign.right)));
      return;
    }
    if (tasks.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('أضف مهمة زمنية واحدة على الأقل قبل الإرسال.', textAlign: TextAlign.right)));
      return;
    }
    final reportSchemasByTask = <String, List<Map<String, dynamic>>>{
      for (final row in tasks)
        unifiedTaskReportKey(row):
            _reportSchemaForStorage(_automaticSchemaFor(row)),
    };
    setState(() => _sending = true);
    try {
      final draft = UnifiedTaskTableDraft(
        employee: _employee.text.trim(),
        employeeUserId: widget.employees
            .where((item) => item.name == _employee.text.trim())
            .map((item) => item.userId)
            .firstWhere((id) => id.isNotEmpty, orElse: () => ''),
        role: _role.text.trim(),
        branch: _branch.text.trim(),
        branchId: widget.branches
            .where((item) => item.name == _branch.text.trim())
            .map((item) => item.id)
            .where((id) => id.isNotEmpty)
            .cast<String?>()
            .firstWhere((id) => true, orElse: () => null),
        startDate: _startDate.text.trim(),
        purpose: _purpose.text.trim(),
        reportNotes: _reportNotes.text.trim(),
        rows: tasks,
        responsibilities: _responsibilities.map((v) => v.text.trim()).where((v) => v.isNotEmpty).toList(),
        authorities: _authorities.map((v) => v.text.trim()).where((v) => v.isNotEmpty).toList(),
        instructions: _instructions.map((v) => v.text.trim()).where((v) => v.isNotEmpty).toList(),
        workType: _workType,
        workDays: _days,
        weeklyException: _exception,
        firstPeriod: _firstPeriod.text.trim(),
        breakPeriod: _breakPeriod.text.trim(),
        secondPeriod: _secondPeriod.text.trim(),
        kpis: _kpis
            .where((row) => row.any((controller) => controller.text.trim().isNotEmpty))
            .map((row) => '${row[0].text.trim()}: ${row[1].text.trim()}')
            .toList(),
        reportTemplateId: _reportTemplateId,
        reportVersionId: _reportVersionId,
        reportMode: _reportMode,
        reportRequired: _reportMode != 'none',
        priority: 'normal',
        reportSchemasByTask: reportSchemasByTask,
      );
      if (widget.onSave != null) {
        await widget.onSave!(draft);
      } else {
        await widget.onSend(draft);
      }
      if (mounted) setState(() => _sent = true);
      if (mounted) messenger.showSnackBar(const SnackBar(content: Text('تم حفظ الجدول الموحد وإرساله للموظف بنجاح.', textAlign: TextAlign.right)));
    } catch (error) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text('تعذر إرسال الجدول: $error', textAlign: TextAlign.right)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _exportPdf() async {
    try {
      final reportTheme = await ReportPdfTheme.load();
      final regularFontData = await rootBundle.load('assets/fonts/NotoSansArabic-Regular.ttf');
      final boldFontData = await rootBundle.load('assets/fonts/NotoSansArabic-Bold.ttf');
      final font = pw.Font.ttf(regularFontData);
      final boldFont = pw.Font.ttf(boldFontData);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => _UnifiedPdfPreviewDialog(
          initialTexts: _UnifiedPdfTexts(
            arabicOrganization: reportTheme.settings.reportCompanyName,
            englishOrganization: reportTheme.settings.reportEnglishCompanyName,
            title: reportTheme.settings.reportUnifiedTitle,
            footer: reportTheme.settings.reportFooterText.trim().isEmpty ? 'NEXORA' : reportTheme.settings.reportFooterText,
          ),
          buildPdf: (texts) => _buildUnifiedPdf(reportTheme, font, boldFont, texts),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر فتح معاينة PDF: $error', textAlign: TextAlign.right)),
        );
      }
    }
  }

  Future<Uint8List> _buildUnifiedPdf(
    ReportPdfTheme reportTheme,
    pw.Font font,
    pw.Font boldFont,
    _UnifiedPdfTexts texts,
  ) async {
    final document = pw.Document(theme: await ReportPdfTheme.pdfTheme(base: font, bold: boldFont));
    final dailyRows = _rows
        .where((row) => row.task.text.trim().isNotEmpty)
        .map((row) => [row.timeValue, row.task.text, row.output.text, 'جديدة'])
        .toList()
      ..sort((left, right) => _pdfTimeSortValue(left.first).compareTo(_pdfTimeSortValue(right.first)));
    final exceptionRows = _exceptionRows
        .where((row) => row.task.text.trim().isNotEmpty)
        .map((row) => [row.timeValue, row.task.text, row.output.text, 'جديدة'])
        .toList()
      ..sort((left, right) => _pdfTimeSortValue(left.first).compareTo(_pdfTimeSortValue(right.first)));
    final hasExceptionRows = exceptionRows.isNotEmpty;
    final rows = dailyRows;
    final store = AppCustomizer.instance;

    List<pw.Widget> listContent(String title, List<TextEditingController> values) => [
          pw.Container(
            width: double.infinity,
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              _pdfSafeText(title),
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                color: ReportPdfTheme.officialNavy,
              ),
            ),
          ),
          pw.SizedBox(height: 4),
          ...values.asMap().entries.map(
                (entry) => pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 3),
                  child: pw.Directionality(
                    textDirection: pw.TextDirection.rtl,
                    child: pw.Row(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.SizedBox(
                          width: 22,
                          child: pw.Text(
                            '${entry.key + 1}.',
                            textDirection: pw.TextDirection.ltr,
                            textAlign: pw.TextAlign.right,
                            style: const pw.TextStyle(fontSize: 9),
                          ),
                        ),
                        pw.SizedBox(width: 4),
                        pw.Expanded(
                          child: pw.Text(
                            _pdfSafeText(
                              entry.value.text.trim().isEmpty
                                  ? 'لا يوجد'
                                  : entry.value.text.trim(),
                            ),
                            textDirection: pw.TextDirection.rtl,
                            textAlign: pw.TextAlign.right,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
        ];

    List<pw.Widget> sectionParts(String title, pw.Widget child) => [
          _pdfSectionHeader(title),
          child,
          pw.SizedBox(height: 7),
        ];
    final sections = <String, List<pw.Widget>>{
      'employee': [_pdfInfoTable(), pw.SizedBox(height: 7)],
      'purpose': sectionParts(store.unifiedLabel('purpose'), pw.Text(_pdfSafeText(_purpose.text.trim().isEmpty ? 'لا يوجد' : _purpose.text), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right)),
      'hours': sectionParts('مواعيد المهام الرئيسية', pw.Text(_pdfSafeText('نوع الدوام: $_workType   -   الأيام: $_days   -   الفترة الأولى: ${_firstPeriod.text.trim().isEmpty ? 'لا يوجد' : _firstPeriod.text}   -   الاستراحة: ${_breakPeriod.text.trim().isEmpty ? 'لا يوجد' : _breakPeriod.text}   -   الفترة الثانية: ${_secondPeriod.text.trim().isEmpty ? 'لا يوجد' : _secondPeriod.text}   -   الاستثناء: $_exception'), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right)),
      'daily': sectionParts('الجدول الزمني اليومي', _pdfScheduleTable(rows)),
      'lists': [
        _pdfSectionHeader('التعليمات والإرشادات'),
        ...listContent('المسؤوليات الأساسية', _responsibilities),
        pw.SizedBox(height: 7),
        ...listContent('الصلاحيات وحدود المسؤولية', _authorities),
        pw.SizedBox(height: 7),
        ...listContent('التوصيات والتعليمات الإدارية', _instructions),
        pw.SizedBox(height: 7),
      ],
      'kpi': sectionParts('المهام حسب الأولوية ومؤشرات القياس', _pdfKpiTable()),
      'approval': [_pdfApprovalCards(), pw.SizedBox(height: 7)],
    };
    if (hasExceptionRows) {
      sections['exception'] = sectionParts('المهام الاستثنائية', _pdfScheduleTable(exceptionRows));
    }
    final orderedKeys = store.unifiedSectionOrder
        .where(store.isUnifiedVisible)
        .where((key) => key != 'employee' && key != 'report')
        .where(sections.containsKey)
        .toList();
    final orderedSections = orderedKeys.expand((key) => sections[key]!).toList();
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(28, 24, 28, 34),
        build: (context) => [
          _classicPdfHeader(reportTheme, texts),
          pw.SizedBox(height: 9),
          ...orderedSections,
        ],
        footer: (context) => reportTheme.footer(context, texts.footer),
      ),
    );
    return document.save();
  }

  pw.Widget _classicPdfHeader(ReportPdfTheme theme, _UnifiedPdfTexts texts) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Container(
            padding: const pw.EdgeInsets.fromLTRB(9, 8, 9, 7),
            decoration: pw.BoxDecoration(color: PdfColors.white, border: pw.Border.all(color: ReportPdfTheme.officialBorder, width: .8), borderRadius: pw.BorderRadius.circular(9)),
            child: pw.Column(children: [
              pw.Container(height: 4, color: ReportPdfTheme.officialNavy),
              pw.SizedBox(height: 3),
              pw.Container(height: 1.5, color: ReportPdfTheme.officialGold),
              pw.SizedBox(height: 8),
              pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
                pw.Container(width: 62, height: 62, padding: const pw.EdgeInsets.all(4), decoration: pw.BoxDecoration(border: pw.Border.all(color: ReportPdfTheme.officialGold, width: 1.2), borderRadius: pw.BorderRadius.circular(31)), child: theme.logo == null ? pw.SizedBox() : pw.Image(theme.logo!, fit: pw.BoxFit.contain)),
                pw.SizedBox(width: 9),
                pw.Container(width: 1, height: 58, color: ReportPdfTheme.officialGold),
                pw.SizedBox(width: 10),
                pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
                  pw.Text(_pdfSafeText(texts.arabicOrganization), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: ReportPdfTheme.officialNavy)),
                  pw.SizedBox(height: 3),
                  pw.Row(children: [pw.Expanded(child: pw.Container(height: .8, color: ReportPdfTheme.officialGold)), pw.SizedBox(width: 5), pw.Container(width: 6, height: 6, color: ReportPdfTheme.officialGold), pw.SizedBox(width: 5), pw.Expanded(child: pw.Container(height: .8, color: ReportPdfTheme.officialGold))]),
                  pw.SizedBox(height: 3),
                  pw.Text(_pdfSafeText(theme.settings.reportHeaderText.trim().isEmpty ? 'معًا .. نحو أداء أفضل' : theme.settings.reportHeaderText), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 8, color: ReportPdfTheme.officialNavy)),
                ])),
                pw.SizedBox(width: 10),
                pw.SizedBox(width: 118, child: pw.Text(_pdfSafeText(texts.englishOrganization), maxLines: 1, textDirection: pw.TextDirection.ltr, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: ReportPdfTheme.officialNavy))),
              ]),
              pw.SizedBox(height: 8),
              pw.SizedBox(height: 2),
              pw.Container(color: ReportPdfTheme.officialNavy, padding: const pw.EdgeInsets.symmetric(vertical: 7, horizontal: 8), child: pw.Text(_pdfSafeText(texts.title), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold, color: PdfColors.white))),
            ]),
          ),
          pw.SizedBox(height: 8),
          _pdfInfoTable(),
        ],
      );

  pw.Widget _pdfSectionHeader(String title) => pw.Container(
        width: double.infinity,
        color: ReportPdfTheme.officialNavy,
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: pw.Text(
          _pdfSafeText(title),
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          style: pw.TextStyle(
            fontSize: 10,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.white,
          ),
        ),
      );
  pw.Widget _pdfInfoTable() {
    final store = AppCustomizer.instance;
    final fields = <String, String>{
      'employeeField': '${store.unifiedLabel('employeeField')}\n${_employee.text.trim().isEmpty ? '—' : _employee.text.trim()}',
      'roleField': '${store.unifiedLabel('roleField')}\n${_role.text.trim().isEmpty ? '—' : _role.text.trim()}',
      'branchField': '${store.unifiedLabel('branchField')}\n${_branch.text.trim().isEmpty ? '—' : _branch.text.trim()}',
      'startDate': '${store.unifiedLabel('startDate')}\n${_startDate.text.trim().isEmpty ? '—' : _startDate.text.trim()}',
    };
    final visible = fields.keys.where(store.isUnifiedFieldVisible).toList()
      ..sort((a, b) {
        final left = store.unifiedFieldLayout(a);
        final right = store.unifiedFieldLayout(b);
        final row = (left['row'] as int).compareTo(right['row'] as int);
        return row == 0 ? (left['column'] as int).compareTo(right['column'] as int) : row;
      });
    if (visible.isEmpty) return pw.SizedBox();
    final rows = <pw.TableRow>[];
    for (var index = 0; index < visible.length; index += 2) {
      final right = _pdfInfoCell(fields[visible[index]]!);
      final left = index + 1 < visible.length ? _pdfInfoCell(fields[visible[index + 1]]!) : _pdfInfoCell('');
      rows.add(pw.TableRow(children: [right, left]));
    }
    return pw.Container(padding: const pw.EdgeInsets.all(7), decoration: pw.BoxDecoration(color: PdfColor.fromHex('#F3F7FC'), border: pw.Border.all(color: ReportPdfTheme.officialNavy, width: .8), borderRadius: pw.BorderRadius.circular(7)), child: pw.Table(border: pw.TableBorder.all(color: ReportPdfTheme.officialBorder, width: .6), children: rows));
  }

  pw.Widget _pdfInfoCell(String text) {
    final parts = text.split('\n');
    return pw.Padding(padding: const pw.EdgeInsets.all(5), child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Expanded(child: pw.Text(_pdfSafeText(parts.length > 1 ? parts.sublist(1).join(' ') : text), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: const pw.TextStyle(fontSize: 8))),
      if (parts.first.trim().isNotEmpty) ...[pw.SizedBox(width: 5), pw.Container(padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3), decoration: pw.BoxDecoration(color: ReportPdfTheme.officialNavy, borderRadius: pw.BorderRadius.circular(4)), child: pw.Text(_pdfSafeText(parts.first), textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 7, color: PdfColors.white)))],
    ]));
  }

  pw.Widget _pdfScheduleTable(List<List<String>> rows) {
    final header = ['الحالة', 'المخرج المطلوب', 'المهمة والبيان', 'الوقت'];
    final tableRows = <List<pw.Widget>>[
      header.map((value) => _pdfTableCell(value, bold: true)).toList(),
      ...rows.map((row) => row.reversed.map((value) => _pdfTableCell(value)).toList()),
    ];
    return pw.Table(
      columnWidths: const {
        0: pw.FixedColumnWidth(52),
        1: pw.FlexColumnWidth(1.7),
        2: pw.FlexColumnWidth(3.8),
        3: pw.FixedColumnWidth(62),
      },
      border: pw.TableBorder.all(color: ReportPdfTheme.officialBorder, width: .6),
      children: tableRows.asMap().entries.map((entry) => pw.TableRow(decoration: entry.key == 0 ? pw.BoxDecoration(color: ReportPdfTheme.officialLightBlue) : null, children: entry.value)).toList(),
    );
  }

  pw.Widget _pdfKpiTable() {
    final rows = <List<pw.Widget>>[
      [_pdfTableCell('معيار الإنجاز / القياس', bold: true), _pdfTableCell('المؤشر', bold: true)],
      ..._kpis.map((row) => [_pdfTableCell(row[1].text.trim().isEmpty ? '—' : row[1].text.trim()), _pdfTableCell(row[0].text.trim().isEmpty ? '—' : row[0].text.trim())]),
    ];
    return pw.Table(border: pw.TableBorder.all(color: ReportPdfTheme.officialBorder, width: .6), children: rows.asMap().entries.map((entry) => pw.TableRow(decoration: entry.key == 0 ? pw.BoxDecoration(color: ReportPdfTheme.officialLightBlue) : null, children: entry.value)).toList());
  }

  pw.Widget _pdfApprovalCards() => pw.Row(
        // لا تستخدم stretch هنا: MultiPage يمرر ارتفاعًا غير محدود للصف،
        // ومع Expanded ينتقل Infinity إلى البطاقات. الارتفاع ثابت داخل كل بطاقة.
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: ['إدارة الموظفين', 'مراجعة المحاسب', 'اعتماد المدير']
            .map(
              (title) {
                return pw.Expanded(
                child: pw.Container(
                  height: 98,
                  margin: const pw.EdgeInsets.symmetric(horizontal: 3),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#F3F7FC'),
                    border: pw.Border.all(
                      color: ReportPdfTheme.officialBorder,
                      width: .8,
                    ),
                    borderRadius: pw.BorderRadius.circular(6),
                  ),
                  child: pw.Column(
                    children: [
                      pw.Container(
                        width: double.infinity,
                        color: ReportPdfTheme.officialNavy,
                        padding: const pw.EdgeInsets.symmetric(
                          vertical: 6,
                          horizontal: 4,
                        ),
                        child: pw.Text(
                          title,
                          textDirection: pw.TextDirection.rtl,
                          textAlign: pw.TextAlign.center,
                          style: const pw.TextStyle(
                            fontSize: 8,
                            color: PdfColors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
              },
            )
            .toList(),
      );

  pw.Widget _pdfTableCell(String value, {bool bold = false}) => pw.Padding(
    padding: const pw.EdgeInsets.all(6),
    child: pw.Text(_pdfSafeText(value.trim().isEmpty ? 'لا يوجد' : value), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 8.5, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
  );

  String _pdfSafeText(String value) {
    final safe = reportPdfSafeText(value);
    // تثبيت اتجاه الأقواس وعلامات الترقيم المختلطة مع العربية، مع إبقاء
    // الأرقام المتجاورة كتلة واحدة داخل النص من اليمين إلى اليسار.
    return safe
        .replaceAll('(', '\u200F(\u200F')
        .replaceAll(')', '\u200F)\u200F')
        .replaceAllMapped(RegExp(r'\d+(?:[.:/]\d+)*'), (match) => '\u200E${match.group(0)}\u200E');
  }

  int _pdfTimeSortValue(String value) {
    final timeParts = _splitUnifiedTimeRange(value);
    final first = timeParts.isEmpty ? value : timeParts.first;
    final normalized = _standardUnifiedTime(first);
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(normalized);
    if (match == null) return 24 * 60 + 1;
    return (int.tryParse(match.group(1)!) ?? 24) * 60 + (int.tryParse(match.group(2)!) ?? 60);
  }

}

class _UnifiedPdfTexts {
  const _UnifiedPdfTexts({
    required this.arabicOrganization,
    required this.englishOrganization,
    required this.title,
    required this.footer,
  });

  final String arabicOrganization;
  final String englishOrganization;
  final String title;
  final String footer;
}

class _UnifiedPdfPreviewDialog extends StatelessWidget {
  const _UnifiedPdfPreviewDialog({required this.initialTexts, required this.buildPdf});

  final _UnifiedPdfTexts initialTexts;
  final Future<Uint8List> Function(_UnifiedPdfTexts texts) buildPdf;

  String _pdfFileName() {
    var title = reportPdfSafeText(initialTexts.title).replaceAll(
      RegExp(r'[\\/:*?"<>|\x00-\x1F]'),
      ' ',
    );
    title = title.replaceAll(RegExp(r'\s+'), ' ').trim();
    title = title.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '');
    return '${title.isEmpty ? 'الجدول الموحد' : title}.pdf';
  }

  @override
  Widget build(BuildContext context) => Dialog.fullscreen(
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('معاينة PDF'),
              actions: [IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close))],
            ),
            body: Column(
              children: [Expanded(
                  child: PdfPreview(
                    canChangeOrientation: false,
                    canChangePageFormat: false,
                    allowPrinting: true,
                    allowSharing: true,
                    pdfFileName: _pdfFileName(),
                    build: (_) => buildPdf(initialTexts),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

String _displayUnifiedTime(String value) {
  final normalized = _normalizeUnifiedTimeSeparators(value);
  final match = RegExp(r'^(\d{1,2}):(\d{2})\s*([صم])?$').firstMatch(normalized);
  final hour = int.tryParse(match?.group(1) ?? '');
  final minute = int.tryParse(match?.group(2) ?? '');
  if (hour == null || minute == null || hour > 23 || minute > 59) return value;
  final marker = match?.group(3);
  final isPm = marker == 'م' || (marker == null && hour >= 12);
  final displayHour = hour % 12 == 0 ? 12 : hour % 12;
  return '$displayHour:${minute.toString().padLeft(2, '0')} ${isPm ? 'م' : 'ص'}';
}
String normalizeUnifiedTaskPriority(Object? value) {
  switch ('$value'.trim().toLowerCase()) {
    case 'low':
    case 'منخفض':
    case 'منخفضة':
      return 'low';
    case 'high':
    case 'important':
    case 'عال':
    case 'عالية':
    case 'مرتفع':
    case 'مرتفعة':
      return 'high';
    case 'urgent':
    case 'critical':
    case 'عاجل':
    case 'عاجلة':
      return 'urgent';
    case 'normal':
    case 'عادي':
    case 'عادية':
      return 'normal';
    default:
      return 'normal';
  }
}

String _standardUnifiedTime(String value) {
  final normalized = _normalizeUnifiedTimeSeparators(value);
  final match = RegExp(r'^(\d{1,2}):(\d{2})\s*([صم])?$').firstMatch(normalized);
  final hour = int.tryParse(match?.group(1) ?? '');
  final minute = int.tryParse(match?.group(2) ?? '');
  if (hour == null || minute == null || hour > 23 || minute > 59) return value.trim();
  final marker = match?.group(3);
  final standardHour = marker == null ? hour : (hour % 12) + (marker == 'م' ? 12 : 0);
  return '${standardHour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

String _normalizeUnifiedTimeSeparators(String value) => value
    .trim()
    .replaceAll('صباحًا', 'ص')
    .replaceAll('صباحا', 'ص')
    .replaceAll('مساءً', 'م')
    .replaceAll('مساءا', 'م')
    .replaceAll('إلى', '-')
    .replaceAll('الى', '-')
    .replaceAll('–', '-')
    .replaceAll('—', '-');

List<String> _splitUnifiedTimeRange(String value) {
  final normalized = _normalizeUnifiedTimeSeparators(value);
  final parts = normalized
      .split(RegExp(r'\s*-\s*|\r?\n+'))
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.length >= 2) return [parts.first, parts.last];

  // بعض السجلات القديمة كانت تحفظ وقت البداية والنهاية في سطر واحد بلا فاصل.
  final times = RegExp(r'\d{1,2}:\d{2}\s*[صم]?').allMatches(normalized).map((match) => match.group(0)!.trim()).toList();
  if (times.length >= 2) return [times.first, times.last];
  return parts;
}

class _UnifiedRow {
  _UnifiedRow(String time, String task, String output, [Map<String, String>? extras, String endTime = '', String appointmentDate = '', this.priority = 'normal'])
      : time = TextEditingController(text: _displayUnifiedTime(time)),
        endTime = TextEditingController(text: _displayUnifiedTime(endTime)),
        appointmentDate = TextEditingController(text: appointmentDate),
        task = TextEditingController(text: task),
        output = TextEditingController(text: output),
        _extras = (extras ?? {}).map((key, value) => MapEntry(key, TextEditingController(text: value))) {
    priority = normalizeUnifiedTaskPriority(priority);
  }
  factory _UnifiedRow.fromTimeValue(String value, String task, String output, [Map<String, String>? extras, String appointmentDate = '', String priority = 'normal']) {
    final parts = _splitUnifiedTimeRange(value);
    return _UnifiedRow(parts.isEmpty ? '' : parts.first, task, output, extras, parts.length > 1 ? parts.last : '', appointmentDate, priority);
  }
  final TextEditingController time, endTime, appointmentDate, task, output;
  String priority;
  final Map<String, TextEditingController> _extras;
  String get timeValue {
    final start = _standardUnifiedTime(time.text);
    final end = _standardUnifiedTime(endTime.text);
    if (start.isEmpty) return end;
    if (end.isEmpty) return start;
    return '$start - $end';
  }
  TextEditingController custom(String key) => _extras.putIfAbsent(key, () => TextEditingController());
  Map<String, String> get extras => _extras.map((key, value) => MapEntry(key, value.text));
  void dispose() { time.dispose(); endTime.dispose(); appointmentDate.dispose(); task.dispose(); output.dispose(); for (final controller in _extras.values) controller.dispose(); }
}

class UnifiedTaskTableDraft {
  const UnifiedTaskTableDraft({
    required this.employee,
    required this.employeeUserId,
    required this.role,
    required this.branch,
    required this.branchId,
    required this.startDate,
    required this.purpose,
    required this.reportNotes,
    required this.rows,
    required this.responsibilities,
    required this.authorities,
    required this.instructions,
    required this.workType,
    required this.workDays,
    required this.weeklyException,
    required this.firstPeriod,
    required this.breakPeriod,
    required this.secondPeriod,
    required this.kpis,
    required this.reportSchemasByTask,
    this.reportTemplateId,
    this.reportVersionId,
    this.reportMode = 'auto',
    this.reportRequired = true,
    this.priority = 'normal',
  });
  final String employee, employeeUserId, role, branch, startDate, purpose, reportNotes;
  final String? branchId;
  final String workType, workDays, weeklyException, firstPeriod, breakPeriod, secondPeriod;
  final List<UnifiedTaskRowData> rows;
  final List<String> responsibilities, authorities, instructions, kpis;
  final Map<String, List<Map<String, dynamic>>> reportSchemasByTask;
  final String? reportTemplateId, reportVersionId;
  final String reportMode;
  final bool reportRequired;
  final String priority;
}

class UnifiedTaskRowData {
  const UnifiedTaskRowData({required this.time, required this.task, required this.output, this.extras = const {}, this.appointmentDate = '', this.priority = 'normal'});
  final String time, task, output, appointmentDate, priority;
  final Map<String, String> extras;
}

String unifiedTaskReportKey(UnifiedTaskRowData row) => [
      row.time,
      row.task,
      row.output,
      ...row.extras.entries.map((entry) => '${entry.key}=${entry.value}'),
    ].join('|');

class UnifiedEmployeeOption {
  const UnifiedEmployeeOption({required this.name, required this.userId});
  final String name, userId;
}

class UnifiedBranchOption {
  const UnifiedBranchOption({required this.id, required this.name});
  final String id;
  final String name;
}

class UnifiedReportOption {
  const UnifiedReportOption({required this.templateId, required this.versionId, required this.title, required this.roleCode, required this.versionNumber, required this.fieldCount, required this.requiredFieldCount});
  final String templateId, versionId, title, roleCode, versionNumber;
  final int fieldCount, requiredFieldCount;
}
