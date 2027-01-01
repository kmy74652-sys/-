import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/theme.dart';
import '../../shared/app_customizer.dart';
import '../../shared/report_pdf_theme.dart';
import '../admin/report_designer_field_types.dart';
import '../admin/report_field_config_editors.dart';
import 'task_submission_error_message.dart';

class UnifiedTaskTableEditor extends StatefulWidget {
  const UnifiedTaskTableEditor({
    super.key,
    required this.onSend,
    this.onSave,
    this.initialDraft,
    this.employees = const [],
    this.branches = const [],
    this.reports = const [],
    this.onChanged,
    this.onRefreshReports,
    this.approvedCycleCustomization = false,
    this.initialReportMode = 'auto',
    this.initialEmployeeUserId,
    this.flatStyle = false,
  });
  final Future<void> Function(UnifiedTaskTableDraft draft) onSend;
  final Future<void> Function(UnifiedTaskTableDraft draft)? onSave;
  final UnifiedTaskTableDraft? initialDraft;
  final List<UnifiedEmployeeOption> employees;
  final List<UnifiedBranchOption> branches;
  final List<UnifiedReportOption> reports;
  final VoidCallback? onChanged;
  final Future<void> Function()? onRefreshReports;
  final bool approvedCycleCustomization;
  final String initialReportMode;
  final String? initialEmployeeUserId;
  final bool flatStyle;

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
    if (_rows.isNotEmpty) _rows.first.isExpanded = true;
    if (widget.initialReportMode == 'general') {
      _reportMode = _reportTemplateId != null && _reportVersionId != null
          ? 'ready'
          : 'auto';
    }
    if (_employee.text.trim().isEmpty && widget.initialEmployeeUserId != null) {
      final matches = widget.employees
          .where((item) => item.userId == widget.initialEmployeeUserId);
      if (matches.isNotEmpty) _employee.text = matches.first.name;
    }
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
    _reportMode = draft.reportMode == 'general'
        ? (draft.reportTemplateId != null && draft.reportVersionId != null
            ? 'ready'
            : 'auto')
        : draft.reportMode != 'auto'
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
                row.taskId,
                row.localId,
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
    if (oldWidget.reports != widget.reports) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final templateId = _reportTemplateId;
        final matchingVersions = templateId == null
            ? const <UnifiedReportOption>[]
            : widget.reports
                .where((item) => item.templateId == templateId)
                .toList();
        if (matchingVersions.isNotEmpty) {
          final latest = matchingVersions.reduce((current, item) {
            final currentNumber = int.tryParse(current.versionNumber) ?? 0;
            final itemNumber = int.tryParse(item.versionNumber) ?? 0;
            return itemNumber > currentNumber ? item : current;
          });
          if (_reportVersionId != latest.versionId) {
            setState(() => _reportVersionId = latest.versionId);
          }
        } else if (_reportVersionId == null) {
          _suggestReportForRole(_role.text);
        }
      });
    }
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
        builder: (context, _) {
          final content = Padding(
            padding: widget.flatStyle ? EdgeInsets.zero : const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!widget.flatStyle)
                  Row(
                    textDirection: TextDirection.rtl,
                    children: [
                      const Icon(Icons.table_chart_outlined,
                          color: AppColors.green),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.approvedCycleCustomization
                              ? 'تخصيص الإصدار القادم'
                              : AppCustomizer.instance
                                  .unifiedLabel('screenTitle'),
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 16 *
                                AppCustomizer.instance.unifiedFontScale,
                            fontWeight: FontWeight.w900,
                            color: AppColors.navy,
                          ),
                        ),
                      ),
                      _editorExpansionButton(),
                    ],
                  ),
                if (widget.flatStyle && !_expanded)
                  _flatSectionHeader(
                    'بيانات المهام والموظفين ومواعيد التنفيذ',
                    actions: _editorExpansionButton(),
                  ),
                if (_expanded) ...[
                  if (!widget.flatStyle) const Divider(height: 12),
                  ..._unifiedSections(),
                  const SizedBox(height: 12),
                  SafeArea(
                    top: false,
                    minimum: const EdgeInsets.only(bottom: 12),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        textDirection: TextDirection.rtl,
                        children: [
                          Expanded(
                            flex: 3,
                            child: FilledButton.icon(
                              style: widget.flatStyle &&
                                      !widget.approvedCycleCustomization
                                  ? FilledButton.styleFrom(
                                      minimumSize: const Size(0, 48),
                                      shape: const StadiumBorder(),
                                    )
                                  : null,
                              onPressed: _sending ||
                                      (_sent && widget.onSave == null)
                                  ? null
                                  : _submit,
                              icon: _sending
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : Icon(widget.onSave != null
                                      ? Icons.save_outlined
                                      : _sent
                                          ? Icons.check_circle_outline
                                          : Icons.send_outlined),
                              label: Text(
                                _sending
                                    ? 'جارٍ الحفظ...'
                                    : widget.approvedCycleCustomization
                                        ? 'حفظ للإصدار القادم'
                                        : widget.onSave != null
                                            ? 'حفظ التعديلات'
                                            : _sent
                                                ? 'تم الإرسال'
                                                : 'حفظ وإرسال',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 2,
                            child: OutlinedButton.icon(
                              style: widget.flatStyle &&
                                      !widget.approvedCycleCustomization
                                  ? OutlinedButton.styleFrom(
                                      minimumSize: const Size(0, 48),
                                      shape: const StadiumBorder(),
                                    )
                                  : null,
                              onPressed: _exportPdf,
                              icon: const Icon(Icons.picture_as_pdf_outlined),
                              label: const Text('تصدير PDF'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
          final fieldBorder = OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFFD1D5DA), width: 1.1),
          );
          final flatContent = widget.flatStyle
              ? Theme(
                  data: Theme.of(context).copyWith(
                    inputDecorationTheme:
                        Theme.of(context).inputDecorationTheme.copyWith(
                              isDense: true,
                              filled: true,
                              fillColor: Colors.white,
                              labelStyle: TextStyle(
                                fontSize: 12 * AppCustomizer.instance.unifiedFontScale,
                                height: 1,
                              ),
                              floatingLabelStyle: TextStyle(
                                fontSize: 11 * AppCustomizer.instance.unifiedFontScale,
                                height: 1,
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              border: fieldBorder,
                              enabledBorder: fieldBorder,
                              focusedBorder: fieldBorder.copyWith(
                                borderSide: const BorderSide(
                                  color: AppColors.navy,
                                  width: 1.5,
                                ),
                              ),
                              errorBorder: fieldBorder.copyWith(
                                borderSide: const BorderSide(
                                  color: Color(0xFFB42318),
                                ),
                              ),
                              focusedErrorBorder: fieldBorder.copyWith(
                                borderSide: const BorderSide(
                                  color: Color(0xFFB42318),
                                  width: 1.5,
                                ),
                              ),
                            ),
                  ),
                  child: content,
                )
              : content;
          if (widget.flatStyle) return flatContent;
          return Card(
            margin: EdgeInsets.zero,
            elevation: 0,
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius:
                  BorderRadius.circular(AppCustomizer.instance.unifiedRadius),
              side: const BorderSide(color: Color(0xFFD8E4E0)),
            ),
            child: flatContent,
          );
        },
      );

  List<Widget> _unifiedSections() {
    final store = AppCustomizer.instance;
    final sections = <String, Widget>{
      'employee': _taskDetailsCard(store),
      'purpose': _section(store.unifiedLabel('purpose'), TextField(controller: _purpose, onChanged: (_) => widget.onChanged?.call(), textAlign: TextAlign.right, minLines: 1, maxLines: 2, style: _flatInputStyle, decoration: InputDecoration(hintText: store.unifiedLabel('purposeHint')))),
      'daily': _scheduleTable(store.unifiedLabel('daily'), _rows),
      'exception': _scheduleTable('${store.unifiedLabel('exception')} ($_exception)', _exceptionRows),
      'report': _reportSelector(),
    };
    final visibleKeys = store.unifiedSectionOrder
        .where((key) => key != 'approval')
        .where((key) => store.isUnifiedVisible(key))
        .where(sections.containsKey)
        .toList();
    const groupedKeys = {'employee', 'purpose', 'daily', 'exception'};
    final orderedKeys = <String>[];
    var detailsGroupAdded = false;
    for (final key in visibleKeys) {
      if (groupedKeys.contains(key)) {
        if (!detailsGroupAdded) {
          orderedKeys.add('employee');
          detailsGroupAdded = true;
        }
      } else {
        orderedKeys.add(key);
      }
    }
    if (orderedKeys.isEmpty) {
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
    return orderedKeys
        .map((key) => Padding(
              padding: EdgeInsets.only(top: store.unifiedSpacing),
              child: sections[key]!,
            ))
        .toList();
  }

  Widget _toolbar() => Row(
        textDirection: TextDirection.rtl,
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: () => _insertScheduleRow(_rows, _rows.length),
            icon: const Icon(Icons.add_circle_outline, size: 21),
            tooltip: 'إضافة مهمة يومية',
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 34, height: 34),
          ),
          if (!widget.flatStyle || widget.approvedCycleCustomization)
            IconButton(
              onPressed: () => _insertScheduleRow(_exceptionRows, _exceptionRows.length),
              icon: const Icon(Icons.event_available_outlined, size: 21),
              tooltip: 'إضافة مهمة استثنائية',
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
            ),
        ],
      );

  Widget _employeeCard() => LayoutBuilder(builder: (context, constraints) {
    final store = AppCustomizer.instance;
    final fields = <String, Widget>{
      'employeeField': _employeeField(),
      'branchField': _branchField(),
      'roleField': _roleField(),
      'startDate': _dateField(),
    };
    const fieldOrder = {'employeeField': 0, 'branchField': 1, 'roleField': 2, 'startDate': 3};
    final keys = fields.keys.where(store.isUnifiedFieldVisible).toList()
      ..sort((a, b) {
        final la = store.unifiedFieldLayout(a), lb = store.unifiedFieldLayout(b);
        final row = ((la['row'] as num?)?.toInt() ?? 0).compareTo((lb['row'] as num?)?.toInt() ?? 0);
        if (row != 0) return row;
        final column = ((la['column'] as num?)?.toInt() ?? 0).compareTo((lb['column'] as num?)?.toInt() ?? 0);
        return column != 0 ? column : fieldOrder[a]!.compareTo(fieldOrder[b]!);
      });
    if (widget.flatStyle && !widget.approvedCycleCustomization) {
      const referenceOrder = {
        'employeeField': 0,
        'branchField': 1,
        'roleField': 2,
        'startDate': 3,
      };
      keys.sort((a, b) => referenceOrder[a]!.compareTo(referenceOrder[b]!));
    }
    final spacing = store.unifiedSpacing.clamp(4.0, 8.0);
    final thirdWidth = (constraints.maxWidth - spacing * 2) / 3;
    return Wrap(
      textDirection: TextDirection.rtl,
      spacing: spacing,
      runSpacing: 6,
      children: keys.map((key) {
        final width = key == 'employeeField' ? constraints.maxWidth : thirdWidth;
        return SizedBox(
          width: width,
          height: widget.flatStyle ? 56 : null,
          child: widget.flatStyle
              ? SizedBox.expand(child: fields[key])
              : Align(
                  alignment: _alignment(
                    '${store.unifiedFieldLayout(key)['align'] ?? 'right'}',
                  ),
                  child: fields[key],
                ),
        );
      }).toList(),
    );
  });

  Widget _taskDetailsCard(AppCustomizer store) {
    const title = 'بيانات المهام والموظفين ومواعيد التنفيذ';
    final referenceFlatStyle =
        widget.flatStyle && !widget.approvedCycleCustomization;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (store.isUnifiedVisible('employee'))
          referenceFlatStyle
              ? _employeeCard()
              : _detailSubsection(
                  'بيانات الموظف والمواعيد',
                  _employeeCard(),
                  actions: _toolbar(),
                  coloredHeader: false,
                ),
        if (store.isUnifiedVisible('purpose'))
          Padding(
            padding:
                EdgeInsets.only(bottom: AppCustomizer.instance.unifiedSpacing),
            child: TextField(
              controller: _purpose,
              onChanged: (_) => widget.onChanged?.call(),
              textAlign: TextAlign.right,
              minLines: 1,
              maxLines: 2,
              style: _flatInputStyle,
              decoration: InputDecoration(
                labelText: 'الهدف',
                hintText: store.unifiedLabel('purposeHint'),
                isDense: true,
              ),
            ),
          ),
        if (store.isUnifiedVisible('daily'))
          referenceFlatStyle
              ? _scheduleRows(_rows)
              : _detailSubsection(
                  store.unifiedLabel('daily'),
                  _scheduleRows(_rows),
                ),
        if (store.isUnifiedVisible('exception') &&
            (!widget.flatStyle || widget.approvedCycleCustomization))
          _detailSubsection(
            '${store.unifiedLabel('exception')} ($_exception)',
            _scheduleRows(_exceptionRows),
          ),
      ],
    );
    if (!widget.flatStyle) return _section(title, details);
    if (referenceFlatStyle) return details;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _flatSectionHeader(title, actions: _editorExpansionButton()),
        const SizedBox(height: 10),
        details,
      ],
    );
  }

  Widget _editorExpansionButton() => IconButton(
        onPressed: () => setState(() => _expanded = !_expanded),
        icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
        tooltip: _expanded ? 'طي تفاصيل المهمة' : 'إظهار تفاصيل المهمة',
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
      );

  Widget _flatSectionHeader(String title, {Widget? actions}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xFFE7EEF5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          textDirection: TextDirection.rtl,
          children: [
            Expanded(
              child: Text(
                title,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: AppColors.navy,
                  fontSize: 14 * AppCustomizer.instance.unifiedFontScale,
                ),
              ),
            ),
            if (actions != null) actions,
          ],
        ),
      );

  Widget _flatSection(String title, Widget child, {Widget? actions}) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _flatSectionHeader(title, actions: actions),
          const SizedBox(height: 10),
          child,
        ],
      );

  Widget _detailSubsection(String title, Widget child,
      {Widget? actions, bool coloredHeader = true}) => Padding(
        padding: EdgeInsets.only(bottom: AppCustomizer.instance.unifiedSpacing),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: coloredHeader ? 8 : 0,
                vertical: coloredHeader ? 2 : 0,
              ),
              decoration: coloredHeader
                  ? BoxDecoration(
                      color: const Color(0xFFE7EEF5),
                      borderRadius: BorderRadius.circular(12),
                    )
                  : null,
              child: Row(
                textDirection: TextDirection.rtl,
                children: [
                  Expanded(
                    child: Text(
                      title,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppColors.navy,
                        fontSize: 13 * AppCustomizer.instance.unifiedFontScale,
                      ),
                    ),
                  ),
                  if (actions != null) actions,
                ],
              ),
            ),
            const SizedBox(height: 6),
            child,
          ],
        ),
      );

  Alignment _alignment(String value) => value == 'left' ? Alignment.centerLeft : value == 'center' ? Alignment.center : Alignment.centerRight;

  TextStyle? get _flatInputStyle => widget.flatStyle
      ? TextStyle(
          color: Colors.black,
          fontSize: 14 * AppCustomizer.instance.unifiedFontScale,
        )
      : null;

  Widget _employeeField() => widget.employees.isEmpty
      ? _input(
          _employee,
          widget.flatStyle && !widget.approvedCycleCustomization
              ? 'الموظف'
              : 'اسم الموظف فقط',
        )
      : DropdownButtonFormField<String>(
          value: widget.employees.any((item) => item.name == _employee.text) ? _employee.text : null,
          isExpanded: true,
          style: _flatInputStyle,
          decoration: InputDecoration(
            labelText: widget.flatStyle && !widget.approvedCycleCustomization
                ? 'الموظف'
                : 'اسم الموظف فقط',
            isDense: true,
          ),
          items: widget.employees
              .map((item) => DropdownMenuItem(
                    value: item.name,
                    child: Text(
                      item.name,
                      style: widget.flatStyle
                          ? const TextStyle(color: Colors.black)
                          : null,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ))
              .toList(),
          onChanged: (value) {
            widget.onChanged?.call();
            setState(() => _employee.text = value ?? '');
            _suggestReportForRole(_role.text);
          },
        );

  Widget _roleField() => DropdownButtonFormField<String>(
    value: const ['', 'المحاسب', 'أمين مخزن', 'عامل تحميل', 'المدير التنفيذي', 'صاحب المؤسسة'].contains(_role.text) ? _role.text : '',
    isExpanded: true,
    style: _flatInputStyle,
    decoration: const InputDecoration(labelText: 'اسم الوظيفة (اختياري)', isDense: true),
    items: const ['', 'المحاسب', 'أمين مخزن', 'عامل تحميل', 'المدير التنفيذي', 'صاحب المؤسسة']
        .map((value) => DropdownMenuItem(
              value: value,
              child: Text(
                value.isEmpty ? 'بدون تحديد' : value,
                style: widget.flatStyle
                    ? const TextStyle(color: Colors.black)
                    : null,
                overflow: TextOverflow.ellipsis,
              ),
            ))
        .toList(),
    onChanged: (value) {
      if (value == null) return;
      setState(() => _role.text = value);
      if (value.isNotEmpty) _suggestReportForRole(value);
    },
  );

  Widget _branchField() => widget.branches.isEmpty
      ? _input(_branch, AppCustomizer.instance.unifiedLabel('branchField'))
      : DropdownButtonFormField<String>(
          value: widget.branches.any((item) => item.name == _branch.text)
              ? _branch.text
              : null,
          isExpanded: true,
          style: _flatInputStyle,
          decoration: InputDecoration(labelText: AppCustomizer.instance.unifiedLabel('branchField'), isDense: true),
          items: widget.branches
                  .map((item) => DropdownMenuItem(
                    value: item.name,
                    child: Text(
                      item.name,
                      style: widget.flatStyle
                          ? const TextStyle(color: Colors.black)
                          : null,
                      overflow: TextOverflow.ellipsis,
                    ),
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

  String _reportRoleCode(String role) => const {
        'صاحب المؤسسة': 'owner',
        'المدير التنفيذي': 'admin_followup',
        'المحاسب': 'accountant',
        'أمين المخزن': 'warehouse_keeper',
        'أمين مخزن': 'warehouse_keeper',
        'عمال التحميل': 'warehouse_worker',
        'عامل تحميل': 'warehouse_worker',
      }[role.trim()] ?? role.trim();

  List<UnifiedReportOption> _reportTemplatesForCurrentRole() {
    final roleCode = _reportRoleCode(_role.text);
    if (roleCode.isEmpty) return const [];
    return widget.reports
        .where((item) => item.roleCode == roleCode)
        .toList();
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

  Future<void> _openReportDesigner() async {
    await context.push('/admin/report-designer');
    if (!mounted) return;
    await widget.onRefreshReports?.call();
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
              taskId: row.taskId,
              localId: row.localId,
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
              taskId: row.taskId,
              localId: row.localId,
            )));
    return rows;
  }

  List<Map<String, dynamic>> _manualSchemaFor(UnifiedTaskRowData row) =>
      _customReportSchemas[unifiedTaskReportKey(row)] ??
      const <Map<String, dynamic>>[];

  Widget _taskReportFieldEditorCard({
    required String schemaKey,
    required List<Map<String, dynamic>> schema,
    required int index,
    required bool expanded,
    required StateSetter setDialogState,
    required VoidCallback onToggle,
    required VoidCallback onDelete,
  }) {
    final field = schema[index];
    final typeKey = field.containsKey('field_type') ? 'field_type' : 'type';
    final rawType = field[typeKey] ?? 'short_text';
    final type = canonicalTaskReportDesignerFieldType(rawType);
    final isLegacyCalculated = '${rawType}'.trim().toLowerCase() == 'calculated';
    final config = field['config'] is Map
        ? Map<String, dynamic>.from(field['config'] as Map)
        : <String, dynamic>{};
    const sections = <String, String>{
      'basic': 'البيانات الأساسية',
      'execution': 'تفاصيل التنفيذ',
      'results': 'النتائج والملاحظات',
      'evidence': 'الإثباتات والمرفقات',
    };
    final section = sections.containsKey('${config['section'] ?? 'basic'}')
        ? '${config['section'] ?? 'basic'}'
        : 'basic';
    final rawLabel = '${field['label'] ?? ''}'.trim();
    final summaryLabel = rawLabel.isEmpty || RegExp(r'[A-Za-z]').hasMatch(rawLabel)
        ? 'حقل ${index + 1}'
        : rawLabel;
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: Color(0xFFD1D5DA), width: 1.1),
    );

    void saveSchema({bool refresh = false}) {
      _customReportSchemas[schemaKey] = schema;
      if (refresh) setDialogState(() {});
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFD1D5DA)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              textDirection: TextDirection.ltr,
              children: [
                IconButton(
                  tooltip: 'حذف الحقل',
                  onPressed: onDelete,
                  icon: const Icon(Icons.remove_circle_outline, color: Colors.red),
                ),
                ReorderableDragStartListener(
                  index: index,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Icon(Icons.drag_indicator, color: Colors.blueGrey),
                  ),
                ),
            if (!expanded)
              Expanded(
                child: Text(
                  '$summaryLabel · ${reportDesignerFieldTypes[type] ?? 'نص قصير'}',
                  textDirection: TextDirection.rtl,
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              )
            else
              const Spacer(),
                IconButton(
                  tooltip: expanded ? 'طي الحقل' : 'تعديل الحقل',
                  onPressed: onToggle,
                  icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
                ),
              ],
            ),
            if (expanded) ...[
              Row(
                textDirection: TextDirection.rtl,
                children: [
                  Expanded(
                    child: TextFormField(
                      key: ValueKey('task_report_label_${schemaKey}_${field['key'] ?? field['field_key'] ?? index}'),
                      initialValue: rawLabel,
                      maxLength: 200,
                      textAlign: TextAlign.right,
                      decoration: InputDecoration(
                        labelText: 'اسم الحقل',
                        counterText: '',
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        border: fieldBorder,
                        enabledBorder: fieldBorder,
                        focusedBorder: fieldBorder.copyWith(
                          borderSide: const BorderSide(color: AppColors.navy, width: 1.5),
                        ),
                      ),
                      onChanged: (value) {
                        field['label'] = value;
                        saveSchema();
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Checkbox(
                    value: field['required'] == true || field['is_required'] == true,
                    onChanged: (value) {
                      field['required'] = value == true;
                      if (field.containsKey('is_required')) field['is_required'] = value == true;
                      saveSchema(refresh: true);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                textDirection: TextDirection.rtl,
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: type,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'نوع الحقل',
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        border: fieldBorder,
                        enabledBorder: fieldBorder,
                        focusedBorder: fieldBorder.copyWith(
                          borderSide: const BorderSide(color: AppColors.navy, width: 1.5),
                        ),
                      ),
                      items: reportDesignerFieldTypes.entries.map((entry) => DropdownMenuItem<String>(
                        value: entry.key,
                        child: Text(entry.value, textDirection: TextDirection.rtl),
                      )).toList(),
                      onChanged: (value) {
                        if (value == null) return;
                        field[typeKey] = value;
                        field['type'] = value;
                        if (field.containsKey('field_type')) field['field_type'] = value;
                        if (value == 'table') {
                          final tableConfig = Map<String, dynamic>.from(config);
                          final columns = normalizeReportDesignerTableColumns(tableConfig['columns']);
                          if (columns.isEmpty) {
                            tableConfig['columns'] = [
                              {'key': 'column_1', 'label': '', 'type': 'short_text', 'required': false, 'options': <String>[], 'validation': <String, dynamic>{}},
                            ];
                          }
                          field['config'] = tableConfig;
                        }
                        saveSchema(refresh: true);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: section,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'قسم التقرير',
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        border: fieldBorder,
                        enabledBorder: fieldBorder,
                        focusedBorder: fieldBorder.copyWith(
                          borderSide: const BorderSide(color: AppColors.navy, width: 1.5),
                        ),
                      ),
                      items: sections.entries.map((entry) => DropdownMenuItem<String>(
                        value: entry.key,
                        child: Text(entry.value, textDirection: TextDirection.rtl),
                      )).toList(),
                      onChanged: (value) {
                        field['config'] = {...config, 'section': value ?? 'basic'};
                        saveSchema(refresh: true);
                      },
                    ),
                  ),
                ],
              ),
              if (type == 'select' || type == 'multiselect')
                ReportFieldOptionsEditor(
                  key: ValueKey(
                    'task-report-options-$schemaKey-${field['key'] ?? field['field_key'] ?? index}',
                  ),
                  keyPrefix:
                      'task-report-$schemaKey-${field['key'] ?? field['field_key'] ?? index}',
                  options: (field['options'] as List? ?? const [])
                      .map((option) => option.toString())
                      .toList(),
                  onChanged: (options) {
                    field['options'] = options;
                    saveSchema(refresh: true);
                  },
                ),
              if (type == 'table')
                ReportTableColumnsEditor(
                  key: ValueKey(
                    'task-report-columns-$schemaKey-${field['key'] ?? field['field_key'] ?? index}',
                  ),
                  keyPrefix:
                      'task-report-$schemaKey-${field['key'] ?? field['field_key'] ?? index}',
                  taskEditorStyle: true,
                  columns: normalizeReportDesignerTableColumns(
                    config['columns'],
                  ),
                  onChanged: (columns) {
                    field['config'] = {...config, 'columns': columns};
                    saveSchema(refresh: true);
                  },
                ),
              if (isLegacyCalculated)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      initialValue: '${config['formula'] ?? ''}',
                      textAlign: TextAlign.right,
                      decoration: const InputDecoration(
                        labelText: 'المعادلة الداخلية للنظام',
                        hintText: 'اكتب المعادلة الحسابية هنا',
                        helperText: 'تُستخدم المعادلة داخليًا لحساب النتيجة تلقائيًا.',
                      ),
                      onChanged: (value) {
                        field['config'] = {...config, 'formula': value.trim()};
                        saveSchema();
                      },
                    ),
                    if ('${config['formula'] ?? ''}'.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'شرح الحساب للموظف: ${_arabicFormula('${config['formula'] ?? ''}', schema)}',
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                      ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _reportSelector() {
    final selected = _selectedReport;
    final tasks = _currentTaskRows();
    final generalTemplates = _reportTemplatesForCurrentRole();
    final generalTemplateIds = generalTemplates.map((item) => item.versionId).toSet();
    final referenceFlatStyle =
        widget.flatStyle && !widget.approvedCycleCustomization;
    final reportActions = <Widget>[
      if (tasks.isNotEmpty)
        IconButton(
          tooltip: _reportMode == 'general'
              ? 'معاينة التقرير العام المختصر'
              : 'إضافة وتعديل حقول التقرير يدويًا',
          onPressed: () => _editTaskReportManually(tasks),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          icon: const Icon(Icons.edit_outlined, color: AppColors.navy),
        ),
      IconButton(
        tooltip: 'فتح مصمم التقارير',
        onPressed: _openReportDesigner,
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
        icon: const Icon(Icons.add_circle_outline, color: AppColors.green),
      ),
    ];
    final content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.flatStyle && !referenceFlatStyle)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text(
                  'عنوان التقرير',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: AppColors.navy,
                    fontSize: 14 * AppCustomizer.instance.unifiedFontScale,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          if (referenceFlatStyle)
            Row(
              textDirection: TextDirection.rtl,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  flex: 5,
                  child: _reportDropdownField(referenceFlatStyle: true),
                ),
                const SizedBox(width: 4),
                ...reportActions,
              ],
            )
          else
            _reportDropdownField(referenceFlatStyle: false),
          if (_reportMode == 'general') ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFEAF4F0),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFB8CEC5)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'إنشاء تقرير واحد لعدة مهام',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontWeight: FontWeight.w900, color: AppColors.navy),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'سيُنشأ تقرير واحد مرتبط بـ ${tasks.length} مهمة للموظف ${_employee.text.trim().isEmpty ? 'المحدد' : _employee.text.trim()}، ويعبئه مرة واحدة.',
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  if (generalTemplates.isNotEmpty)
                    DropdownButtonFormField<String>(
                      value: generalTemplateIds.contains(_reportVersionId)
                          ? _reportVersionId
                          : null,
                      isExpanded: true,
                      style: _flatInputStyle,
                      decoration: const InputDecoration(
                        labelText: 'قالب التقرير الموحد من مصمم التقارير *',
                        isDense: true,
                      ),
                      items: generalTemplates
                          .map((item) => DropdownMenuItem(
                                value: item.versionId,
                                child: Text(
                                  '${item.title} · الإصدار ${item.versionNumber}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ))
                          .toList(),
                      onChanged: (versionId) {
                        if (versionId == null) return;
                        final item = generalTemplates.firstWhere(
                          (entry) => entry.versionId == versionId,
                        );
                        setState(() {
                          _reportVersionId = item.versionId;
                          _reportTemplateId = item.templateId;
                        });
                        widget.onChanged?.call();
                      },
                    )
                  else
                    const Text(
                      'لا يوجد قالب منشور لهذا الدور؛ سيُستخدم نموذج التقرير الموحد الافتراضي.',
                      textAlign: TextAlign.right,
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                ],
              ),
            ),
          ],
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
                  Wrap(
                    alignment: WrapAlignment.end,
                    textDirection: TextDirection.rtl,
                    spacing: 8,
                    children: [
                      TextButton.icon(onPressed: _previewSelectedReport, icon: const Icon(Icons.preview_outlined), label: const Text('اختبار القالب')),
                      TextButton.icon(onPressed: _openReportDesigner, icon: const Icon(Icons.add_circle_outline), label: const Text('تعديل وإضافة حقول')),
                    ],
                  ),
                ],
              ),
            ),
          ],
          if (tasks.isNotEmpty && _reportMode == 'general')
            Wrap(
              alignment: WrapAlignment.end,
              textDirection: TextDirection.rtl,
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _shareGeneralReportPdf(tasks),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('تصدير PDF / مشاركة واتساب'),
                ),
              ],
            ),
        ],
      );
    if (referenceFlatStyle) return content;
    return _section(
      AppCustomizer.instance.unifiedLabel('report'),
      content,
      actions: Row(
        mainAxisSize: MainAxisSize.min,
        textDirection: TextDirection.rtl,
        children: reportActions,
      ),
    );
  }

  Widget _reportDropdownField({required bool referenceFlatStyle}) =>
      DropdownButtonFormField<String>(
        value: _reportMode == 'ready'
            ? (_selectedReport == null
                ? 'auto'
                : 'ready:${_selectedReport!.versionId}')
        : _reportMode,
        isExpanded: true,
        style: _flatInputStyle,
        decoration: referenceFlatStyle || !widget.flatStyle
            ? const InputDecoration(
                labelText: 'عنوان التقرير',
                isDense: true,
              )
            : const InputDecoration(
                hintText: 'اختر عنوان التقرير',
                isDense: true,
              ),
        items: [
          const DropdownMenuItem(value: 'none', child: Text('بدون تقرير')),
          const DropdownMenuItem(value: 'auto', child: Text('يدوي')),
          if (widget.reports.isEmpty)
            const DropdownMenuItem(
              value: 'ready-unavailable',
              enabled: false,
              child: Text('قالب جاهز (لا توجد قوالب منشورة)'),
            ),
          ...widget.reports.map(
            (item) => DropdownMenuItem(
              value: 'ready:${item.versionId}',
              child: Text(item.title, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
        onChanged: (value) {
          if (value == null) return;
          if (value == 'none') {
            setState(() {
              _reportMode = 'none';
              _reportVersionId = null;
              _reportTemplateId = null;
            });
          } else if (value == 'auto') {
            setState(() {
              _reportMode = 'auto';
              _reportVersionId = null;
              _reportTemplateId = null;
            });
          } else if (value.startsWith('ready:')) {
            final versionId = value.substring('ready:'.length);
            final item = widget.reports.firstWhere(
              (item) => item.versionId == versionId,
            );
            setState(() {
              _reportMode = 'ready';
              _reportVersionId = item.versionId;
              _reportTemplateId = item.templateId;
            });
          }
        },
      );

  Future<void> _shareGeneralReportPdf(List<UnifiedTaskRowData> tasks) async {
    try {
      final reportTheme = await ReportPdfTheme.load();
      final font = await ReportPdfTheme.regularFont();
      final boldFont = await ReportPdfTheme.boldFont();
      final document = pw.Document(theme: await ReportPdfTheme.pdfTheme(base: font, bold: boldFont));
      final texts = _UnifiedPdfTexts(
        arabicOrganization: reportTheme.settings.reportCompanyName,
        englishOrganization: reportTheme.settings.reportEnglishCompanyName,
        title: 'التقرير العام المختصر للمهام',
        footer: reportTheme.settings.reportFooterText.trim().isEmpty ? 'DOUNHI' : reportTheme.settings.reportFooterText,
      );
      final reportFields = _manualSchemaFor(tasks.first)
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
          const SnackBar(content: Text('تعذر تصدير التقرير العام. حاول مرة أخرى.', textAlign: TextAlign.right)),
        );
      }
    }
  }

  Future<void> _editTaskReportManually(List<UnifiedTaskRowData> tasks) async {
    if (_reportMode == 'general') {
      await _previewGeneralReport(tasks);
      return;
    }
    var selectedIndex = 0;
    int? expandedFieldIndex = 0;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final row = tasks[selectedIndex];
          final schema = _manualSchemaFor(row)
              .map((field) => <String, dynamic>{
                    ...field,
                    if (field['options'] is List) 'options': [...field['options'] as List],
                  })
              .toList();
          final schemaKey = unifiedTaskReportKey(row);
          final dialogFieldBorder = OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Color(0xFFD1D5DA), width: 1.1),
          );
          return Dialog(
            backgroundColor: const Color(0xFFF4F6FA),
            insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 620,
                maxHeight: MediaQuery.sizeOf(context).height * .9,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DropdownButtonFormField<int>(
                      value: selectedIndex,
                      isExpanded: true,
                      itemHeight: null,
                      menuMaxHeight: 460,
                      decoration: InputDecoration(
                        labelText: 'المهمة',
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        border: dialogFieldBorder,
                        enabledBorder: dialogFieldBorder,
                        focusedBorder: dialogFieldBorder.copyWith(
                          borderSide: const BorderSide(color: AppColors.navy, width: 1.5),
                        ),
                      ),
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: 14 * AppCustomizer.instance.unifiedFontScale,
                      ),
                      items: tasks.asMap().entries.map((entry) => DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value.task, textAlign: TextAlign.right, softWrap: true),
                      )).toList(),
                      onChanged: (value) {
                        if (value == null) return;
                        setDialogState(() => selectedIndex = value);
                      },
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: schema.length >= 30
                            ? null
                            : () {
                                final field = <String, dynamic>{
                                  'key': 'task_field_${DateTime.now().microsecondsSinceEpoch}',
                                  'label': '',
                                  'description': '',
                                  'type': 'short_text',
                                  'required': false,
                                  'config': {'section': 'basic'},
                                };
                                schema.insert(0, field);
                                _customReportSchemas[schemaKey] = schema;
                                setDialogState(() => expandedFieldIndex = 0);
                              },
                        icon: const Icon(Icons.add, color: AppColors.navy),
                        label: const Text('إضافة'),
                      ),
                    ),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF4F6FA),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFD1D5DA)),
                        ),
                        child: schema.isEmpty
                            ? const Align(
                                alignment: Alignment.topRight,
                                child: Text('لا توجد حقول؛ أضف حقول التقرير يدويًا.', textAlign: TextAlign.right),
                              )
                            : SingleChildScrollView(
                                child: ReorderableListView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  buildDefaultDragHandles: false,
                                  itemCount: schema.length,
                                  onReorder: (oldIndex, newIndex) {
                                    setDialogState(() {
                                      if (newIndex > oldIndex) newIndex -= 1;
                                      final field = schema.removeAt(oldIndex);
                                      schema.insert(newIndex, field);
                                      if (expandedFieldIndex == oldIndex) {
                                        expandedFieldIndex = newIndex;
                                      } else if (expandedFieldIndex != null) {
                                        if (oldIndex < expandedFieldIndex! && newIndex >= expandedFieldIndex!) {
                                          expandedFieldIndex = expandedFieldIndex! - 1;
                                        } else if (oldIndex > expandedFieldIndex! && newIndex <= expandedFieldIndex!) {
                                          expandedFieldIndex = expandedFieldIndex! + 1;
                                        }
                                      }
                                      _customReportSchemas[schemaKey] = schema;
                                    });
                                  },
                                  itemBuilder: (context, index) {
                                    final field = schema[index];
                                    final key = field['key'] ?? field['field_key'] ?? index;
                                    return KeyedSubtree(
                                      key: ValueKey('task_report_field_${schemaKey}_$key'),
                                      child: _taskReportFieldEditorCard(
                                        schemaKey: schemaKey,
                                        schema: schema,
                                        index: index,
                                        expanded: expandedFieldIndex == index,
                                        setDialogState: setDialogState,
                                        onToggle: () => setDialogState(() {
                                          expandedFieldIndex = expandedFieldIndex == index ? null : index;
                                        }),
                                        onDelete: () => setDialogState(() {
                                          schema.removeAt(index);
                                          if (expandedFieldIndex == index) {
                                            expandedFieldIndex = schema.isEmpty ? null : (index >= schema.length ? schema.length - 1 : index);
                                          } else if (expandedFieldIndex != null && expandedFieldIndex! > index) {
                                            expandedFieldIndex = expandedFieldIndex! - 1;
                                          }
                                          _customReportSchemas[schemaKey] = schema;
                                        }),
                                      ),
                                    );
                                  },
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      textDirection: TextDirection.rtl,
                      children: [
                        TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('إلغاء')),
                        const Spacer(),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.navy,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          ),
                          onPressed: () {
                final validationError = validateTaskReportSchemaForStorage(
                  reportSchemaForStorage(schema),
                );
                if (validationError != null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(validationError, textAlign: TextAlign.right)),
                  );
                  return;
                }
                _customReportSchemas[unifiedTaskReportKey(row)] = schema;
                Navigator.pop(dialogContext, {'saved': true});
                widget.onChanged?.call();
                          },
                          child: const Text('حفظ التعديلات'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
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

  Widget _scheduleTable(String title, List<_UnifiedRow> source) =>
      _section(title, _scheduleRows(source));

  void _insertScheduleRow(List<_UnifiedRow> source, int index) {
    widget.onChanged?.call();
    final row = _UnifiedRow('', '', '');
    for (final existing in source) {
      existing.isExpanded = false;
    }
    row.isExpanded = true;
    setState(() => source.insert(index, row));
  }

  Widget _scheduleRows(List<_UnifiedRow> source) {
    final configured = AppCustomizer.instance.unifiedScheduleColumns
        .where((key) => !{'time', 'task', 'output'}.contains(key) || AppCustomizer.instance.isUnifiedFieldVisible(key))
        .toList();
    final visible = <String>[...configured];
    if (!visible.contains('appointment')) visible.insert(1, 'appointment');
    if (!visible.contains('priority')) visible.insert(2, 'priority');
    final ordered = <String>[
      'task',
      'appointment',
      'time',
      'priority',
      ...visible.where((key) => !{'task', 'appointment', 'time', 'priority'}.contains(key)),
    ];
    return Column(
        children: source.asMap().entries.map((entry) {
          final i = entry.key;
          final row = entry.value;
          final expanded = row.isExpanded;
          final taskTitle = row.task.text.trim();
          final rowContent = Padding(
              padding: EdgeInsets.fromLTRB(
                widget.flatStyle ? 0 : 12,
                expanded ? 12 : 8,
                widget.flatStyle ? 0 : 12,
                expanded ? 12 : 8,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    textDirection: TextDirection.rtl,
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: const Color(0xFFE7F3EE),
                        child: Text('${i + 1}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.navy)),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          widget.flatStyle &&
                                  !widget.approvedCycleCustomization
                              ? 'المهمة ${i + 1}'
                              : widget.flatStyle && taskTitle.isNotEmpty
                                  ? taskTitle
                                  : 'المهمة ${i + 1}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: widget.flatStyle ? 7 : 16,
                            fontWeight: widget.flatStyle
                                ? FontWeight.w800
                                : FontWeight.w900,
                            color: AppColors.navy,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: expanded ? 'طي المهمة' : 'فتح المهمة',
                        onPressed: () {
                          setState(() {
                            for (final item in source) {
                              item.isExpanded = false;
                            }
                            row.isExpanded = !expanded;
                          });
                        },
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                        icon: Icon(expanded ? Icons.expand_less : Icons.expand_more, size: 23, color: AppColors.navy),
                      ),
                      IconButton(
                        tooltip: 'إضافة مهمة بعد هذا الصف',
                        onPressed: () => _insertScheduleRow(source, i + 1),
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                        icon: const Icon(Icons.add_circle_outline, size: 22, color: AppColors.green),
                      ),
                      IconButton(
                        tooltip: 'حذف المهمة',
                        onPressed: source.isEmpty ? null : () {
                          widget.onChanged?.call();
                          setState(() {
                            final removed = source.removeAt(i);
                            removed.dispose();
                            if (removed.isExpanded && source.isNotEmpty) {
                              source[i < source.length ? i : source.length - 1].isExpanded = true;
                            }
                          });
                        },
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                        icon: const Icon(Icons.delete_outline, size: 22, color: Color(0xFFB42318)),
                      ),
                    ],
                  ),
                  if (!widget.flatStyle &&
                      !expanded &&
                      taskTitle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2, right: 42),
                      child: Text(
                        taskTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          color: Color(0xFF586775),
                          fontSize: 12,
                          height: 1.25,
                        ),
                      ),
                    ),
                  if (expanded) ...[
                    const SizedBox(height: 12),
                    _scheduleField('task', row),
                    if (ordered.contains('output') && !widget.flatStyle) ...[
                      const SizedBox(height: 10),
                      _scheduleField('output', row),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      textDirection: TextDirection.rtl,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: widget.flatStyle ? 56 : null,
                            child: _scheduleField('appointment', row),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SizedBox(
                            height: widget.flatStyle ? 56 : null,
                            child: _scheduleField('time', row),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SizedBox(
                            height: widget.flatStyle ? 56 : null,
                            child: _scheduleField('priority', row),
                          ),
                        ),
                      ],
                    ),
                    for (final key in ordered.where((key) =>
                        !{'task', 'output', 'appointment', 'time', 'priority'}
                            .contains(key))) ...[
                      const SizedBox(height: 10),
                      _scheduleField(key, row),
                    ],
                  ],
                ],
              ),
            );
          return widget.flatStyle
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: rowContent,
                )
              : Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  elevation: 0,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: const BorderSide(color: Color(0xFFD8E4E0)),
                  ),
                  child: rowContent,
                );
        }).toList(),
      );
  }

  String _scheduleColumnLabel(String key) => key == 'appointment'
      ? 'الموعد'
      : key == 'priority'
          ? 'الأولوية'
          : AppCustomizer.instance.unifiedLabel(key);

  InputDecoration _scheduleInputDecoration(
    String label, {
    Widget? icon,
    bool compact = false,
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(widget.flatStyle ? 16 : 20),
      borderSide: const BorderSide(color: Color(0xFFD0D3D5), width: 1.2),
    );
    return InputDecoration(
      labelText: label,
      isDense: widget.flatStyle ? true : false,
      contentPadding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : widget.flatStyle ? 10 : 14,
        vertical: widget.flatStyle ? 7 : compact ? 14 : 18,
      ),
      prefixIcon: icon,
      prefixIconConstraints:
          icon == null
              ? null
              : BoxConstraints(
                  minWidth: 32,
                  minHeight: widget.flatStyle ? 32 : 44,
                ),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: const BorderSide(color: AppColors.navy, width: 1.6),
      ),
    );
  }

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
      minLines: widget.flatStyle && (key == 'task' || key == 'output') ? 1 : null,
      maxLines: key == 'task' || key == 'output' ? 2 : 1,
      style: TextStyle(
        color: widget.flatStyle ? Colors.black : null,
        fontSize: widget.flatStyle
            ? 14 * AppCustomizer.instance.unifiedFontScale
            : 15,
      ),
      decoration: _scheduleInputDecoration(_scheduleColumnLabel(key)),
    );
  }

  Widget _rowDateField(_UnifiedRow row) {
    if (row.appointmentDate.text.trim().isEmpty) row.appointmentDate.text = _startDate.text;
    return TextField(
      controller: row.appointmentDate,
      readOnly: true,
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      style: TextStyle(
        color: widget.flatStyle ? Colors.black : null,
        fontSize: widget.flatStyle
            ? 12 * AppCustomizer.instance.unifiedFontScale
            : 10,
      ),
      decoration: _scheduleInputDecoration(
        'موعد التنفيذ',
        icon: const Icon(Icons.calendar_today_outlined, size: 18),
        compact: true,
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

  Color _priorityColor(String priority) {
    switch (normalizeUnifiedTaskPriority(priority)) {
      case 'low':
        return const Color(0xFF167044);
      case 'normal':
        return const Color(0xFF29465F);
      case 'high':
        return const Color(0xFF9A4D00);
      case 'urgent':
        return const Color(0xFFB42318);
      default:
        return const Color(0xFF29465F);
    }
  }

  Widget _rowPriorityField(_UnifiedRow row) {
    Text priorityText(String value, String label) => Text(
          label,
          textAlign: TextAlign.right,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: _priorityColor(value),
            fontSize: widget.flatStyle
                ? 11 * AppCustomizer.instance.unifiedFontScale
                : 13,
            fontWeight: FontWeight.w800,
          ),
        );

    return DropdownButtonFormField<String>(
      value: const ['low', 'normal', 'high', 'urgent'].contains(row.priority)
          ? row.priority
          : 'normal',
      isExpanded: true,
      iconSize: 18,
      style: TextStyle(
        color: _priorityColor(row.priority),
        fontSize: widget.flatStyle
            ? 11 * AppCustomizer.instance.unifiedFontScale
            : 13,
        fontWeight: FontWeight.w800,
      ),
      decoration: _scheduleInputDecoration('الأولوية', compact: true).copyWith(
        filled: true,
        fillColor: _priorityColor(row.priority).withValues(alpha: 0.08),
      ),
      items: [
        DropdownMenuItem(value: 'low', child: priorityText('low', 'منخفضة')),
        DropdownMenuItem(value: 'normal', child: priorityText('normal', 'عادية')),
        DropdownMenuItem(value: 'high', child: priorityText('high', 'مرتفعة')),
        DropdownMenuItem(value: 'urgent', child: priorityText('urgent', 'عاجلة')),
      ],
      onChanged: (value) {
        if (value == null) return;
        widget.onChanged?.call();
        setState(() => row.priority = normalizeUnifiedTaskPriority(value));
      },
    );
  }

  Widget _dateField() => TextField(
        controller: _startDate,
        readOnly: true,
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        style: TextStyle(
          color: widget.flatStyle ? Colors.black : null,
          fontSize: widget.flatStyle
              ? 11 * AppCustomizer.instance.unifiedFontScale
              : 12,
        ),
        decoration: InputDecoration(
          labelText: 'التاريخ',
          isDense: true,
          contentPadding: widget.flatStyle
              ? const EdgeInsets.symmetric(horizontal: 4, vertical: 7)
              : const EdgeInsets.symmetric(horizontal: 5, vertical: 10),
          suffixIcon: IconButton(
            tooltip: 'اختيار التاريخ',
            onPressed: () { widget.onChanged?.call(); _pickStartDate(); },
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            constraints: BoxConstraints.tightFor(
              width: widget.flatStyle ? 32 : 28,
              height: widget.flatStyle ? 32 : 28,
            ),
            icon: const Icon(Icons.calendar_today_outlined, size: 18),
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
        style: TextStyle(
          color: widget.flatStyle ? Colors.black : null,
          fontSize: widget.flatStyle
              ? 12 * AppCustomizer.instance.unifiedFontScale
              : 10,
        ),
        decoration: _scheduleInputDecoration('وقت التنفيذ', compact: true),
        onTap: () {
          widget.onChanged?.call();
          _pickTimeRange(row);
        },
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
      helpText: 'اختر التاريخ',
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

  TextAlign _textAlign(String key) {
    final align = '${AppCustomizer.instance.unifiedFieldLayout(key)['align'] ?? 'right'}';
    return align == 'left' ? TextAlign.left : align == 'center' ? TextAlign.center : TextAlign.right;
  }


  Widget _section(String title, Widget child, {Widget? actions}) {
    if (widget.flatStyle) {
      return _flatSection(title, child, actions: actions);
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFAFCFD),
        borderRadius:
            BorderRadius.circular(AppCustomizer.instance.unifiedRadius),
        border: Border.all(color: const Color(0xFFD7E1EC)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF0F4F8),
              borderRadius: BorderRadius.circular(10),
            ),
            child: actions == null
                ? Text(
                    title,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: AppColors.navy,
                      fontSize: 14 * AppCustomizer.instance.unifiedFontScale,
                    ),
                  )
                : Row(
                    textDirection: TextDirection.rtl,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            color: AppColors.navy,
                            fontSize:
                                14 * AppCustomizer.instance.unifiedFontScale,
                          ),
                        ),
                      ),
                      actions,
                    ],
                  ),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
  Widget _input(TextEditingController controller, String label) => TextField(controller: controller, onChanged: (_) => widget.onChanged?.call(), textAlign: TextAlign.right, style: _flatInputStyle, decoration: InputDecoration(labelText: label, isDense: true));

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
              taskId: row.taskId,
              localId: row.localId,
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
              taskId: row.taskId,
              localId: row.localId,
            ))
        .toList();
    tasks.addAll(exceptionTasks);
    if (_employee.text.trim().isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('اختر اسم الموظف قبل الإرسال.', textAlign: TextAlign.right)));
      return;
    }
    final selectedEmployeeUserId = widget.employees
        .where((item) => item.name == _employee.text.trim())
        .map((item) => item.userId)
        .firstWhere((id) => id.isNotEmpty, orElse: () => '');
    if (_role.text.trim().isEmpty &&
        (widget.onSave != null || selectedEmployeeUserId.isEmpty)) {
      messenger.showSnackBar(const SnackBar(content: Text('حدد المسمى الوظيفي للحفظ أو للإرسال الجماعي، أو اختر موظفًا محددًا للإرسال دونه.', textAlign: TextAlign.right)));
      return;
    }
    if (_reportMode == 'general') {
      final templates = _reportTemplatesForCurrentRole();
      if (templates.isNotEmpty &&
          !templates.any((item) =>
              item.templateId == _reportTemplateId &&
              item.versionId == _reportVersionId)) {
        messenger.showSnackBar(const SnackBar(content: Text('اختر قالب التقرير الموحد من مصمم التقارير قبل الإرسال.', textAlign: TextAlign.right)));
        return;
      }
    }
    if (tasks.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('أضف مهمة زمنية واحدة على الأقل قبل الإرسال.', textAlign: TextAlign.right)));
      return;
    }
    final reportSchemasByTask = <String, List<Map<String, dynamic>>>{
      for (final row in tasks)
        unifiedTaskReportKey(row): reportSchemaForStorage(
          _manualSchemaFor(row),
        ),
    };
    if (_reportMode == 'auto') {
      for (final row in tasks) {
        final validationError = validateTaskReportSchemaForStorage(
          reportSchemasByTask[unifiedTaskReportKey(row)]!,
        );
        if (validationError != null) {
          messenger.showSnackBar(
            SnackBar(content: Text(validationError, textAlign: TextAlign.right)),
          );
          return;
        }
      }
    }
    setState(() => _sending = true);
    try {
      final draft = UnifiedTaskTableDraft(
        employee: _employee.text.trim(),
        employeeUserId: selectedEmployeeUserId,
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
        responsibilities: const [],
        authorities: const [],
        instructions: const [],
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
      if (mounted) {
        const successMessage = 'تم حفظ الجدول الموحد وإرساله للموظف بنجاح.';
        messenger.showSnackBar(SnackBar(content: Text(successMessage, textAlign: TextAlign.right)));
      }
    } catch (error) {
      final errorText = error.toString();
      final message = errorText.contains('report_form_snapshot_immutable') ||
              errorText.contains('لا يمكن استبدال قالب تقرير')
          ? 'لا يمكن تغيير قالب تقرير مثبت على مهمة سابقة. أضف صف مهمة جديدًا واختر القالب له؛ تبقى التقارير السابقة محفوظة.'
          : taskSubmissionErrorMessage(error);
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(message, textAlign: TextAlign.right)),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _exportPdf() async {
    try {
      final reportTheme = await ReportPdfTheme.load();
      final font = await ReportPdfTheme.regularFont();
      final boldFont = await ReportPdfTheme.boldFont();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => _UnifiedPdfPreviewDialog(
          initialTexts: _UnifiedPdfTexts(
            arabicOrganization: reportTheme.settings.reportCompanyName,
            englishOrganization: reportTheme.settings.reportEnglishCompanyName,
            title: reportTheme.settings.reportUnifiedTitle,
            footer: reportTheme.settings.reportFooterText.trim().isEmpty ? 'DOUNHI' : reportTheme.settings.reportFooterText,
          ),
          buildPdf: (texts) => _buildUnifiedPdf(reportTheme, font, boldFont, texts),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر فتح معاينة PDF. حاول مرة أخرى.', textAlign: TextAlign.right)),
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

  pw.Widget _classicPdfHeader(ReportPdfTheme theme, _UnifiedPdfTexts texts) =>
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          theme.officialHeader(texts.title, metadataOverride: const []),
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
      pw.Expanded(child: pw.Text(_pdfSafeText(parts.length > 1 ? parts.sublist(1).join(' ') : text), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: const pw.TextStyle(fontSize: ReportPdfTheme.pdfFieldValueFontSize))),
      if (parts.first.trim().isNotEmpty) ...[pw.SizedBox(width: 5), pw.Container(padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3), decoration: pw.BoxDecoration(color: ReportPdfTheme.officialNavy, borderRadius: pw.BorderRadius.circular(4)), child: pw.Text(_pdfSafeText(parts.first), textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: ReportPdfTheme.pdfFieldLabelFontSize, color: PdfColors.white)))],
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
                            fontSize: ReportPdfTheme.pdfFieldLabelFontSize,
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
    child: pw.Text(_pdfSafeText(value.trim().isEmpty ? 'لا يوجد' : value), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: ReportPdfTheme.pdfTableCellFontSize, fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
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
  _UnifiedRow(String time, String task, String output, [Map<String, String>? extras, String endTime = '', String appointmentDate = '', this.priority = 'normal', this.taskId, String? localId])
      : localId = localId ?? 'local-${_nextLocalId++}',
        time = TextEditingController(text: _displayUnifiedTime(time)),
        endTime = TextEditingController(text: _displayUnifiedTime(endTime)),
        appointmentDate = TextEditingController(text: appointmentDate),
        task = TextEditingController(text: task),
        output = TextEditingController(text: output),
        _extras = (extras ?? {}).map((key, value) => MapEntry(key, TextEditingController(text: value))) {
    priority = normalizeUnifiedTaskPriority(priority);
  }
  factory _UnifiedRow.fromTimeValue(String value, String task, String output, [Map<String, String>? extras, String appointmentDate = '', String priority = 'normal', String? taskId, String? localId]) {
    final parts = _splitUnifiedTimeRange(value);
    return _UnifiedRow(parts.isEmpty ? '' : parts.first, task, output, extras, parts.length > 1 ? parts.last : '', appointmentDate, priority, taskId, localId);
  }
  static int _nextLocalId = 0;
  final String? taskId;
  final String localId;
  final TextEditingController time, endTime, appointmentDate, task, output;
  String priority;
  bool isExpanded = false;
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
  const UnifiedTaskRowData({required this.time, required this.task, required this.output, this.extras = const {}, this.appointmentDate = '', this.priority = 'normal', this.taskId, this.localId = ''});
  final String time, task, output, appointmentDate, priority;
  final Map<String, String> extras;
  final String? taskId;
  final String localId;
}

String unifiedTaskReportKey(UnifiedTaskRowData row) {
  final taskId = row.taskId?.trim() ?? '';
  if (taskId.isNotEmpty) return 'task:$taskId';
  if (row.localId.trim().isNotEmpty) return 'local:${row.localId}';
  // Compatibility fallback for drafts created by older callers.
  return ['legacy', row.time, row.task, row.output, ...row.extras.entries.map((entry) => '${entry.key}=${entry.value}')].join('|');
}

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
