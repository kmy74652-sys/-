import 'package:alshaeri_mobile/shared/task_display_text.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../home/unified_task_table_editor.dart';
import '../tasks/task_report_display.dart';
import '../../shared/app_shell.dart';
import '../../shared/user_error_messages.dart';
import '../../shared/form_widgets.dart';

class TaskManagementScreen extends StatefulWidget {
  const TaskManagementScreen({
    super.key,
    this.initialTaskFilter,
    this.initialEmployeeId,
  });
  final String? initialTaskFilter;
  final String? initialEmployeeId;
  @override
  State<TaskManagementScreen> createState() => _TaskManagementScreenState();
}

class _TaskManagementScreenState extends State<TaskManagementScreen> {
  final _db = Supabase.instance.client;
  bool _loading = true, _busy = false;
  bool _canReviewActions = false;
  String? _error;
  String? _orgId;
  List<Map<String, dynamic>> _tasks = [],
      _branches = [],
      _employees = [],
      _reportTemplates = [];
  Set<String> _consolidatedTaskIds = {};
  Set<String> _consolidatedReportTaskIds = {};
  Map<String, Map<String, dynamic>> _reportByTask = {};
  Map<String, Map<String, dynamic>> _draftByTask = {};
  final Set<String> _expandedUnifiedTasks = <String>{};
  String _taskFilter = 'all', _reportFilter = 'all';
  String _employeeFilter = 'all';
  String _priorityFilter = 'all';
  bool _filtersExpanded = false;
  bool _canManageActions = false;

  @override
  void initState() {
    super.initState();
    const supportedFilters = {
      'all',
      'pending',
      'received',
      'in_progress',
      'submitted',
      'needs_revision',
      'completed_approved',
      'late',
    };
    if (supportedFilters.contains(widget.initialTaskFilter)) {
      _taskFilter = widget.initialTaskFilter!;
    }
    _load();
  }

  List<Map<String, dynamic>> _rows(dynamic value) => value is List
      ? value.map((e) => Map<String, dynamic>.from(e as Map)).toList()
      : <Map<String, dynamic>>[];

  Future<List<Map<String, dynamic>>> _loadVisibleTaskRows(
    String organizationId,
  ) async {
    const pageSize = 500;
    final rows = <Map<String, dynamic>>[];
    for (var offset = 0; ; offset += pageSize) {
      final page = await _db.rpc(
        'list_visible_tasks',
        params: {
          'p_organization_id': organizationId,
          'p_status': null,
          'p_assigned_to': null,
          'p_limit': pageSize,
          'p_offset': offset,
        },
      );
      final pageRows = _rows(page);
      rows.addAll(pageRows);
      if (pageRows.length < pageSize) break;
    }
    return rows;
  }

  String _s(dynamic v, [String fallback = '']) =>
      v == null ? fallback : v.toString();

  bool _isConsolidatedReportTask(Map<String, dynamic> task) =>
      isConsolidatedReportTaskRecord(
        task,
        linkedReportTaskIds: _consolidatedReportTaskIds,
      );

  bool _isUnifiedTask(Map<String, dynamic> task) {
    if (_isConsolidatedReportTask(task)) return false;
    return _consolidatedTaskIds.contains(_s(task['id'])) ||
        _s(task['title']).startsWith('الجدول الموحد -') ||
        _s(task['description']).contains('الجدول الموحد الرسمي:') ||
        _s(task['description']).contains('الجدول الموحد:');
  }

  String _lineValue(String text, String label) {
    for (final line in text.split('\n')) {
      if (line.trimLeft().startsWith(label)) {
        return line.substring(line.indexOf(':') + 1).trim();
      }
    }
    return '';
  }

  String _localDateTime(dynamic value) {
    final parsed = DateTime.tryParse(_s(value));
    if (parsed == null) return 'غير محدد';
    return formatArabicDateTime(parsed.toLocal());
  }

  String _taskTitle(Map<String, dynamic> task) {
    return taskDisplayText(task['title'], fallback: 'مهمة');
  }

  String _priority(dynamic value) => const {
    'low': 'منخفضة',
    'normal': 'عادية',
    'high': 'عالية',
    'urgent': 'عاجلة',
  }[_s(value, 'normal')] ?? _s(value, 'عادية');

  String _detailDate(dynamic value, String emptyLabel) {
    final parsed = DateTime.tryParse(_s(value));
    return parsed == null ? emptyLabel : _localDateTime(value);
  }

  String _sentAt(Map<String, dynamic> task) =>
      _detailDate(task['assigned_at'] ?? task['created_at'], 'لم ترسل');

  String _completedAt(Map<String, dynamic> task) =>
      _detailDate(_reportByTask[_s(task['id'])]?['submitted_at'], 'لم تنجز');

  String _approvedAt(Map<String, dynamic> task) {
    final report = _reportByTask[_s(task['id'])];
    if (_s(report?['status']) != 'approved' &&
        !{'approved', 'completed_approved'}.contains(_s(task['status']))) {
      return 'لم تعتمد';
    }
    return _detailDate(
      report?['reviewed_at'] ?? report?['updated_at'],
      'لم تعتمد',
    );
  }

  Widget _taskInfoRow(IconData icon, String label, String value, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 19, color: color ?? Colors.blueGrey.shade600),
          const SizedBox(width: 8),
          Text('$label: ', style: const TextStyle(fontWeight: FontWeight.w700)),
          Expanded(child: Text(value, textAlign: TextAlign.right, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }

  String _descriptionValue(String text, String label) => _lineValue(text, '$label:');

  UnifiedTaskTableDraft _unifiedDraftFromTask(Map<String, dynamic> task) {
    final description = _s(task['description']);
    final rowMatch = RegExp(r'^صف الجدول:\s*(.*?)\s*\|\s*(.*?)\s*\|\s*(.*?)\s*$', multiLine: true).firstMatch(description);
    final row = UnifiedTaskRowData(
      time: rowMatch?.group(1)?.trim() ?? _descriptionValue(description, 'الوقت المحدد'),
      task: rowMatch?.group(2)?.trim() ?? _s(task['title']).replaceFirst(RegExp(r'^الجدول الموحد - '), '').trim(),
      output: rowMatch?.group(3)?.trim() ?? _descriptionValue(description, 'المخرج المطلوب'),
    );
    final hours = _descriptionValue(description, 'ساعات الدوام');
    String hoursValue(String label) {
      final match = label.isEmpty
          ? RegExp(r'^([^·]+)').firstMatch(hours)
          : RegExp('$label\\s*:\\s*([^·]+)').firstMatch(hours);
      return match?.group(1)?.trim() ?? '';
    }
    return UnifiedTaskTableDraft(
      employee: _employeeName(_s(task['assigned_to'])),
      employeeUserId: _s(task['assigned_to']),
      role: _descriptionValue(description, 'المسمى الوظيفي'),
      branch: _branchName(_s(task['branch_id']).isEmpty ? null : _s(task['branch_id'])),
      branchId: _s(task['branch_id']).isEmpty ? null : _s(task['branch_id']),
      startDate: _descriptionValue(description, 'تاريخ بدء التطبيق'),
      purpose: _descriptionValue(description, 'الهدف من الوظيفة'),
      reportNotes: _descriptionValue(description, 'ملاحظات وتعليمات إضافية'),
      rows: [row],
      responsibilities: _descriptionValue(description, 'المسؤوليات').split('،').where((v) => v.trim().isNotEmpty).map((v) => v.trim()).toList(),
      authorities: _descriptionValue(description, 'الصلاحيات').split('،').where((v) => v.trim().isNotEmpty).map((v) => v.trim()).toList(),
      instructions: _descriptionValue(description, 'التعليمات').split('،').where((v) => v.trim().isNotEmpty).map((v) => v.trim()).toList(),
      workType: hoursValue(''),
      workDays: '',
      weeklyException: _descriptionValue(description, 'الاستثناء الأسبوعي'),
      firstPeriod: hoursValue('الفترة الأولى'),
      breakPeriod: hoursValue('الاستراحة'),
      secondPeriod: hoursValue('الفترة الثانية'),
      kpis: _descriptionValue(description, 'مؤشرات الأداء').split('؛').where((v) => v.trim().isNotEmpty).map((v) => v.trim()).toList(),
      reportRequired: task['report_required'] != false,
      reportSchemasByTask: const {},
    );
  }

  String _unifiedDescription(UnifiedTaskTableDraft draft) {
    final row = draft.rows.isEmpty ? const UnifiedTaskRowData(time: '', task: 'مهمة', output: '') : draft.rows.first;
    return [
      'الجدول الموحد الرسمي: ${draft.role}',
      'صف الجدول: ${row.time.isEmpty ? 'غير محدد' : row.time} | ${row.task} | ${row.output.isEmpty ? '—' : row.output}',
      'المسمى الوظيفي: ${draft.role}',
      if (draft.branch.isNotEmpty) 'الفرع: ${draft.branch}',
      if (draft.startDate.isNotEmpty) 'تاريخ بدء التطبيق: ${draft.startDate}',
      'ساعات الدوام: ${draft.workType} · ${draft.workDays} · الفترة الأولى: ${draft.firstPeriod.isEmpty ? '—' : draft.firstPeriod} · الاستراحة: ${draft.breakPeriod.isEmpty ? '—' : draft.breakPeriod} · الفترة الثانية: ${draft.secondPeriod.isEmpty ? '—' : draft.secondPeriod} · الاستثناء الأسبوعي: ${draft.weeklyException}',
      if (draft.purpose.isNotEmpty) 'الهدف من الوظيفة: ${draft.purpose}',
      if (draft.reportNotes.isNotEmpty) 'ملاحظات وتعليمات إضافية: ${draft.reportNotes}',
      if (draft.responsibilities.isNotEmpty) 'المسؤوليات: ${draft.responsibilities.join('، ')}',
      if (draft.authorities.isNotEmpty) 'الصلاحيات: ${draft.authorities.join('، ')}',
      if (draft.instructions.isNotEmpty) 'التعليمات: ${draft.instructions.join('، ')}',
      if (draft.kpis.isNotEmpty) 'مؤشرات الأداء: ${draft.kpis.join('؛ ')}',
    ].join('\n');
  }

  Future<void> _load() async {
    if (mounted)
      setState(() {
        _loading = true;
        _error = null;
      });
    try {
      final profile = await _db.rpc('mobile_my_profile');
      final employee = profile is Map ? profile['employee'] : null;
      final org = employee is Map
          ? _s(
              employee['institutionId'] ??
                  employee['institution_id'] ??
                  employee['organization_id'],
            )
          : '';
      if (org.isEmpty) throw Exception('تعذر تحديد المؤسسة الحالية.');
      final permissions = employee is Map ? employee['permissions'] : null;
      final allowed = permissions is List && permissions.map((e) => e.toString()).any(
            (permission) => permission == 'tasks.manage' || permission == 'tasks.review',
          );
      _canManageActions = permissions is List &&
          permissions.map((e) => e.toString()).contains('tasks.manage');
      _canReviewActions = permissions is List &&
          permissions.map((e) => e.toString()).any(
                (permission) =>
                    permission == 'tasks.review' || permission == 'tasks.manage',
              );
      if (!allowed) {
        if (mounted) {
          setState(() {
            _orgId = org;
            _tasks = [];
            _error = 'هذا القسم متاح لصلاحيات إدارة المهام فقط.';
            _loading = false;
          });
        }
        return;
      }
      final results = await Future.wait<dynamic>([
        _loadVisibleTaskRows(org),
        _db
            .from('branches')
            .select('id,name,code')
            .eq('organization_id', org)
            .eq('is_active', true)
            .order('name')
            .limit(200),
        _db
            .from('organization_memberships')
            .select('id,user_id,display_name,employee_no')
            .eq('organization_id', org)
            .eq('is_active', true)
            .order('display_name')
            .limit(300),
        _db
            .from('report_form_templates')
            .select('id,title,role_code,is_active')
            .eq('organization_id', org)
            .eq('is_active', true)
            .order('title')
            .limit(200),
        _db
            .from('report_form_versions')
            .select('id,template_id,version_no,status,approved_by,approved_at')
            .eq('status', 'published')
            .filter('approved_by', 'not.is', 'null')
            .filter('approved_at', 'not.is', 'null')
            .order('version_no', ascending: false)
            .limit(500),
      ]);
      if (!mounted) return;
      final rawTaskRows = _rows(results[0]);
      final consolidatedTaskIds = <String>{};
      final consolidatedReportTaskIds = <String>{};
      try {
        final collections = _rows(await _db
            .from('task_report_collections')
            .select('source_task_id,report_task_id')
            .eq('organization_id', org)
            .limit(3000));
        for (final collection in collections) {
          for (final key in ['source_task_id', 'report_task_id']) {
            final id = _s(collection[key]);
            if (id.isNotEmpty) consolidatedTaskIds.add(id);
          }
          final reportTaskId = _s(collection['report_task_id']);
          if (reportTaskId.isNotEmpty) {
            consolidatedReportTaskIds.add(reportTaskId);
          }
        }
      } catch (_) {
        // Preserve basic task management if the optional consolidation migration is unavailable.
      }
      // The RPC is the canonical source and excludes report_task_id rows on
      // the server. Keep source_task_id rows visible as operational tasks.
      final taskRows = rawTaskRows;
      final taskIds = taskRows
          .map((task) => _s(task['id']))
          .where((id) => id.isNotEmpty)
          .toList();
      final reportRows = taskIds.isEmpty
          ? <Map<String, dynamic>>[]
          : _rows(await _db
                .from('task_reports')
                .select('id,task_id,report_form_snapshot_id,status,submitted_at,reviewed_at,review_note,updated_at')
                .inFilter('task_id', taskIds)
                .order('updated_at', ascending: false)
                .limit(500));
      final draftRows = taskIds.isEmpty
          ? <Map<String, dynamic>>[]
          : _rows(await _db
                .from('task_report_drafts')
                .select('task_id,updated_at')
                .inFilter('task_id', taskIds)
                .order('updated_at', ascending: false)
                .limit(500));
      final reports = <String, Map<String, dynamic>>{};
      for (final report in reportRows) {
        final taskId = _s(report['task_id']);
        if (taskId.isNotEmpty && !reports.containsKey(taskId)) reports[taskId] = report;
      }
      final drafts = <String, Map<String, dynamic>>{};
      for (final draft in draftRows) {
        final taskId = _s(draft['task_id']);
        if (taskId.isNotEmpty && !drafts.containsKey(taskId)) drafts[taskId] = draft;
      }
      setState(() {
        _orgId = org;
        _tasks = taskRows;
        _reportByTask = reports;
        _draftByTask = drafts;
        _consolidatedTaskIds = consolidatedTaskIds;
        _consolidatedReportTaskIds = consolidatedReportTaskIds;
        _branches = _rows(results[1]);
        _employees = _rows(results[2]);
        final requestedEmployee = _s(widget.initialEmployeeId);
        if (requestedEmployee.isNotEmpty &&
            _employees.any((e) => _s(e['user_id']) == requestedEmployee)) {
          _employeeFilter = requestedEmployee;
        }
        final versions = _rows(results[4]);
        _reportTemplates = _rows(results[3]).map((template) {
          final version = versions.firstWhere(
            (v) => _s(v['template_id']) == _s(template['id']),
            orElse: () => <String, dynamic>{},
          );
          return {
            ...template,
            'version_id': version['id'],
            'version_no': version['version_no'],
          };
        }).where((template) => _s(template['version_id']).isNotEmpty).toList();
      });
    } catch (e) {
      if (mounted)
        setState(() => _error = userErrorMessage(e, fallback: 'تعذر تحميل بيانات إدارة المهام. تحقق من الاتصال والصلاحيات.'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _employeeName(String? userId) {
    final row = _employees.cast<Map<String, dynamic>?>().firstWhere(
      (e) => _s(e?['user_id']) == userId,
      orElse: () => null,
    );
    return row == null
        ? 'غير محدد'
        : _s(row['display_name'], _s(row['employee_no'], 'موظف'));
  }

  String _branchName(String? id) {
    final row = _branches.cast<Map<String, dynamic>?>().firstWhere(
      (e) => _s(e?['id']) == id,
      orElse: () => null,
    );
    return row == null ? 'كل الفروع' : _s(row['name'], _s(row['code']));
  }

  String _status(String v) =>
      const {
        'new': 'جديدة',
        'pending': 'جديدة',
        'received': 'مستلمة',
        'in_progress': 'قيد التنفيذ',
        'submitted': 'بانتظار المراجعة',
        'report_submitted': 'بانتظار المراجعة',
        'approved': 'معتمدة',
        'completed_approved': 'معتمدة',
        'rejected': 'مرفوضة',
        'needs_revision': 'تحتاج تصحيحًا',
        'cancelled': 'ملغاة',
        'late': 'متأخرة',
      }[v] ??
      v;

  String _reportStatus(Map<String, dynamic> task) {
    final report = _reportByTask[_s(task['id'])];
    final reportStatus = _s(report?['status']);
    if (reportStatus == 'approved') return 'معتمد';
    if (reportStatus == 'submitted') return 'مرسل للمراجعة';
    if (reportStatus == 'returned' || _s(task['status']) == 'needs_revision') return 'يحتاج تعديل';
    if (_draftByTask.containsKey(_s(task['id']))) return 'مسودة';
    if (task['report_required'] == true || task['report_flow'] == 'multi_form') return 'لم يبدأ';
    return 'بدون تقرير';
  }

  Color _reportStatusColor(String value) => const {
    'معتمد': Colors.green,
    'مرسل للمراجعة': Colors.orange,
    'مسودة': Colors.indigo,
    'يحتاج تعديل': Colors.red,
    'لم يبدأ': Colors.blueGrey,
    'بدون تقرير': Colors.grey,
  }[value] ?? Colors.grey;

  Map<String, int> get _reportSummary {
    final summary = <String, int>{};
    for (final task in _managedTasks) {
      final status = _reportStatus(task);
      summary[status] = (summary[status] ?? 0) + 1;
    }
    return summary;
  }

  List<Map<String, dynamic>> get _visibleTasks => _tasks.where((task) {
    final rawTaskStatus = _s(task['status']);
    final dueAt = DateTime.tryParse(_s(task['due_at']));
    final taskMatches = _taskFilter == 'all' ||
        (_taskFilter == 'pending' && ['pending', 'new'].contains(rawTaskStatus)) ||
        (_taskFilter == 'submitted' && ['submitted', 'report_submitted'].contains(rawTaskStatus)) ||
        (_taskFilter == 'late' &&
            (rawTaskStatus == 'late' ||
                (dueAt != null && dueAt.isBefore(DateTime.now()))) &&
            !['approved', 'completed', 'completed_approved'].contains(rawTaskStatus)) ||
        rawTaskStatus == _taskFilter;
    final reportMatches = _reportFilter == 'all' || _reportStatus(task) == _reportFilter;
    final employeeMatches = _employeeFilter == 'all' ||
        _s(task['assigned_to']) == _employeeFilter;
    final priorityMatches = _priorityFilter == 'all' ||
        _s(task['priority'], 'normal') == _priorityFilter;
    return taskMatches &&
        reportMatches &&
        employeeMatches &&
        priorityMatches;
  }).toList();

  List<Map<String, dynamic>> get _managedTasks => _tasks;

  Widget _compactFilterDropdown({
    required String label,
    required String value,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String?> onChanged,
  }) {
    final icon = switch (label) {
      'الموظف' => Icons.person_outline,
      'الحالة' => Icons.check_circle_outline,
      'الأولوية' => Icons.flag_outlined,
      _ => Icons.description_outlined,
    };
    return DropdownButtonFormField<String>(
        value: value,
        isExpanded: true,
        iconSize: 18,
        style: const TextStyle(fontSize: 14, color: Color(0xFF1F2933)),
        decoration: InputDecoration(
          prefixIcon: Icon(icon, size: 18, color: const Color(0xFF4B5563)),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 34,
            minHeight: 42,
          ),
          labelText: label == 'حالة التقرير' ? label : null,
          labelStyle: const TextStyle(fontSize: 11, color: Color(0xFF82909A)),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 11,
          ),
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: const BorderSide(color: Color(0xFFD7DCE2)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: const BorderSide(color: Color(0xFFD7DCE2)),
          ),
          isDense: true,
        ),
        items: items,
        onChanged: (next) => setState(() => onChanged(next)),
      );
  }

  void _resetFilters() => setState(() {
        _taskFilter = 'all';
        _reportFilter = 'all';
        _employeeFilter = 'all';
        _priorityFilter = 'all';
      });

  Future<void> _openUnifiedEditor(Map<String, dynamic> task) async {
    if (_orgId == null || _busy) return;
    final initial = _unifiedDraftFromTask(task);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(sheetContext).viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: UnifiedTaskTableEditor(
            initialDraft: initial,
            onSend: (_) async {},
            onSave: (draft) async {
              setState(() => _busy = true);
              try {
                await _db.rpc('admin_update_unified_task', params: {
                  'p_organization_id': _orgId,
                  'p_task_id': task['id'],
                  'p_title': 'الجدول الموحد - ${draft.role} · ${draft.rows.isEmpty ? task['title'] : draft.rows.first.task}',
                  'p_description': _unifiedDescription(draft),
                  'p_due_at': task['due_at'],
                  'p_assigned_to': draft.employeeUserId,
                  'p_branch_id': draft.branchId,
                  'p_role_code': _roleCode(draft.role),
                });
                if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                _message('تم حفظ الجدول الموحد وتحديث المهمة لدى الموظف.');
                await _load();
              } catch (e) {
                _message('تعذر حفظ الجدول الموحد: ${userErrorMessage(e, fallback: 'تحقق من البيانات والصلاحيات ثم حاول مرة أخرى.')}');
              } finally {
                if (mounted) setState(() => _busy = false);
              }
            },
            employees: _employees.map((e) => UnifiedEmployeeOption(name: _s(e['display_name'], _s(e['employee_no'])), userId: _s(e['user_id']))).toList(),
            branches: _branches.map((b) => UnifiedBranchOption(id: _s(b['id']), name: _s(b['name'], _s(b['code'])))).toList(),
          ),
        ),
      ),
    );
  }

  String _roleCode(String role) => const {
        'صاحب المؤسسة': 'owner',
        'المدير التنفيذي': 'admin_followup',
        'المحاسب': 'accountant',
        'أمين المخزن': 'warehouse_keeper',
        'أمين مخزن': 'warehouse_keeper',
        'عمال التحميل': 'warehouse_worker',
        'عامل تحميل': 'warehouse_worker',
      }[role.trim()] ?? role.trim();

  Future<void> _saveTask({Map<String, dynamic>? existing}) async {
    final isUnifiedExisting = existing != null && _isUnifiedTask(existing);
    final title = TextEditingController(
      text: taskDisplayText(existing?['title'], fallback: ''),
    );
    final description = TextEditingController(text: _s(existing?['description']));
    final descriptionCards = <TextEditingController>[description];
    final parsedDue = DateTime.tryParse(_s(existing?['due_at']));
    DateTime dueDate = parsedDue?.toLocal() ?? defaultDueDate();
    String priority = _s(existing?['priority'], 'normal');
    String? branchId = _s(existing?['branch_id']).isEmpty ? null : _s(existing?['branch_id']);
    String? role = 'admin_followup';
    String? assignee = _s(existing?['assigned_to']).isEmpty ? null : _s(existing?['assigned_to']);
    String? reportTemplateId;
    String? reportVersionId;
    bool reportRequired = false;
    var validationError = '';

    final ok = await showFormSheet(
      context,
      title: existing == null ? 'إنشاء مهمة جديدة' : 'تعديل بيانات المهمة',
      confirmLabel: existing == null ? 'إنشاء المهمة' : 'حفظ التعديلات',
      builder: (ctx, set) => [
        FormSection(
          title: 'بيانات المهمة',
          icon: Icons.assignment_outlined,
          note: 'اكتب عنوانًا واضحًا يصف النتيجة المطلوبة من الموظف.',
          children: [
            TextField(controller: title, textDirection: Directionality.of(ctx), textInputAction: TextInputAction.next, decoration: formDecoration('عنوان المهمة *', hint: 'مثال: مراجعة مخزون الفرع الرئيسي')),
            if (!isUnifiedExisting) ...[
              for (var i = 0; i < descriptionCards.length; i++)
                Card(
                  margin: const EdgeInsets.only(top: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'وصف المهمة ${i + 1}',
                                textAlign: TextAlign.right,
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                            if (descriptionCards.length > 1)
                              IconButton(
                                tooltip: 'حذف حقل الوصف',
                                onPressed: () => set(() {
                                  descriptionCards.removeAt(i).dispose();
                                }),
                                icon: const Icon(Icons.remove_circle_outline, color: Colors.red),
                              ),
                          ],
                        ),
                        TextField(
                          controller: descriptionCards[i],
                          textDirection: Directionality.of(ctx),
                          minLines: 2,
                          maxLines: 5,
                          decoration: formDecoration(
                            'محتوى البطاقة',
                            hint: i == 0 ? 'ما المطلوب تنفيذه؟' : 'أضف تفصيلًا أو نتيجة متوقعة أخرى',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => set(() => descriptionCards.add(TextEditingController())),
                  icon: const Icon(Icons.add_box_outlined),
                  label: const Text('إضافة حقل جديد'),
                ),
              ),
            ],
          ],
        ),
        FormSection(
          title: 'الموعد والأولوية',
          icon: Icons.event_available_outlined,
          note: 'يتم حفظ الموعد تلقائيًا بالنظام، ويظهر لك هنا بصيغة عربية سهلة.',
          children: [
            DueDateField(value: dueDate, onChanged: (v) => set(() => dueDate = v)),
            ChoiceChipsField<String>(
              label: 'درجة الأولوية', value: priority,
              options: const [('low', 'منخفضة'), ('normal', 'عادية'), ('high', 'عالية'), ('urgent', 'عاجلة')],
              onChanged: (v) => set(() => priority = v),
            ),
          ],
        ),
        if (existing == null)
          FormSection(
            title: 'التكليف والتنفيذ',
            icon: Icons.person_add_alt_1_outlined,
            note: 'حدد نطاق العمل والدور والموظف المسؤول قبل الإرسال.',
            children: [
              DropdownButtonFormField<String>(
                value: branchId, isExpanded: true,
                decoration: formDecoration('نطاق الفرع', hint: 'كل الفروع أو فرع محدد'),
                items: [const DropdownMenuItem<String>(value: null, child: Text('كل الفروع')), ..._branches.map((b) => DropdownMenuItem(value: _s(b['id']), child: Text(_s(b['name'], _s(b['code'])))))],
                onChanged: (v) => set(() => branchId = v),
              ),
              DropdownButtonFormField<String>(
                value: role, isExpanded: true, decoration: formDecoration('الدور الوظيفي'),
                items: const [DropdownMenuItem(value: 'owner', child: Text('صاحب المؤسسة')), DropdownMenuItem(value: 'admin_followup', child: Text('المدير التنفيذي')), DropdownMenuItem(value: 'accountant', child: Text('المحاسب')), DropdownMenuItem(value: 'warehouse_keeper', child: Text('أمين المخازن')), DropdownMenuItem(value: 'warehouse_worker', child: Text('عمال التحميل'))],
                onChanged: (v) => set(() {
                  role = v;
                  if (reportTemplateId != null &&
                      !_reportTemplates.any(
                        (r) => _s(r['id']) == reportTemplateId && _s(r['role_code']) == v,
                      )) {
                    reportTemplateId = null;
                    reportVersionId = null;
                    reportRequired = false;
                  }
                }),
              ),
              DropdownButtonFormField<String>(
                value: assignee, isExpanded: true, decoration: formDecoration('الموظف المسؤول *', hint: 'اختر الموظف المكلف'),
                items: [const DropdownMenuItem<String>(value: null, child: Text('اختر موظفًا')), ..._employees.map((e) => DropdownMenuItem(value: _s(e['user_id']), child: Text(_s(e['display_name'], _s(e['employee_no'])))))],
                onChanged: (v) => set(() => assignee = v),
              ),
              DropdownButtonFormField<String>(
                value: reportTemplateId,
                isExpanded: true,
                decoration: formDecoration(
                  'قالب التقرير',
                  hint: 'اختياري — يعبئه الموظف بعد تنفيذ المهمة',
                ),
                items: [
                  const DropdownMenuItem<String>(
                    value: null,
                    child: Text('بدون تقرير'),
                  ),
                  ..._reportTemplates
                      .where((r) => _s(r['role_code']) == role)
                      .map(
                        (r) => DropdownMenuItem(
                          value: _s(r['id']),
                          child: Text(
                            '${_s(r['title'])} · الإصدار ${_s(r['version_no'])}',
                          ),
                        ),
                      ),
                ],
                onChanged: (v) => set(() {
                  reportTemplateId = v;
                  final selected = _reportTemplates.cast<Map<String, dynamic>?>().firstWhere(
                    (r) => _s(r?['id']) == v,
                    orElse: () => null,
                  );
                  reportVersionId = selected == null ? null : _s(selected['version_id']);
                  reportRequired = v != null;
                }),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('إرفاق تقرير عند الإنجاز'),
                subtitle: Text(
                  reportTemplateId == null
                      ? 'اختر قالب تقرير معتمد ليظهر للموظف بعد التنفيذ.'
                      : 'يطلب من الموظف تعبئة التقرير قبل التسليم',
                ),
                value: reportRequired,
                onChanged: reportTemplateId == null
                    ? null
                    : (v) => set(() {
                        reportRequired = v;
                        validationError = '';
                      }),
              ),
            ],
          ),
        if (validationError.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(validationError, style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w700))),
      ],
      onConfirm: (set) {
        if (title.text.trim().length < 2) { set(() => validationError = 'اكتب عنوان المهمة أولاً.'); return false; }
        if (existing == null && (assignee == null || role == null)) { set(() => validationError = 'اختر الدور والموظف المسؤول قبل إنشاء المهمة.'); return false; }
        if (existing == null && reportRequired && (reportTemplateId == null || reportVersionId == null)) { set(() => validationError = 'اختر قالب تقرير معتمدًا قبل إرسال المهمة.'); return false; }
        return true;
      },
    );
    if (ok != true) {
      title.dispose();
      description.dispose();
      return;
    }

    setState(() => _busy = true);
    try {
      final dueIso = dueToIso(dueDate);
      final descriptionText = isUnifiedExisting
          ? _s(existing['description'])
          : descriptionCards
              .asMap()
              .entries
              .where((entry) => entry.value.text.trim().isNotEmpty)
              .map((entry) => 'وصف المهمة ${entry.key + 1}:\n${entry.value.text.trim()}')
              .join('\n\n');
      final safeDescription = descriptionText.trim().isEmpty
          ? 'المهمة: ${title.text.trim()}'
          : descriptionText.trim();
      if (existing != null) {
        if (isUnifiedExisting) {
          await _db.rpc('admin_update_unified_task', params: {
            'p_organization_id': _orgId,
            'p_task_id': existing['id'],
            'p_title': title.text.trim(),
            'p_description': safeDescription,
            'p_due_at': dueIso,
            'p_assigned_to': existing['assigned_to'],
            'p_branch_id': branchId,
            'p_role_code': role,
            'p_priority': priority,
          });
        } else {
          await _db.rpc('admin_update_task', params: {'p_organization_id': _orgId, 'p_task_id': existing['id'], 'p_title': title.text.trim(), 'p_description': safeDescription, 'p_due_at': dueIso, 'p_priority': priority});
        }
      } else {
        await _db.rpc('create_task_with_report_form', params: {'p_organization_id': _orgId, 'p_title': title.text.trim(), 'p_description': safeDescription, 'p_due_at': dueIso, 'p_priority': priority, 'p_branch_id': branchId, 'p_role_code': role, 'p_template_id': null, 'p_assigned_to': assignee, 'p_report_template_id': reportTemplateId, 'p_report_version_id': reportVersionId, 'p_report_required': reportRequired});
      }
      _message(existing == null ? 'تم إنشاء المهمة وإرسالها للموظف.' : 'تم حفظ تعديلات المهمة.');
      await _load();
    } catch (e) {
      _message('تعذر الحفظ: ${userErrorMessage(e)}');
    } finally {
      title.dispose();
      for (final card in descriptionCards) {
        card.dispose();
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteTask(Map<String, dynamic> task) async {
    final taskId = _s(task['id']);
    if (taskId.isEmpty || _orgId == null || _busy) return;
    final isGroupReport = _isConsolidatedReportTask(task);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          isGroupReport ? 'حذف التقرير الموحد؟' : 'حذف المهمة؟',
          textAlign: TextAlign.right,
        ),
        content: Text(
          isGroupReport
              ? 'سيتم حذف التقرير الموحد «${taskDisplayText(task['title'], fallback: 'بدون عنوان')}» من الإدارة ومن عرض الموظف. ستبقى المهام الأصلية للمجموعة كما هي.'
              : 'سيتم حذف المهمة «${taskDisplayText(task['title'], fallback: 'بدون عنوان')}» من قائمة الإدارة ومن عرض الموظف. لا يمكن التراجع عن هذا الإجراء.',
          textAlign: TextAlign.right,
        ),
        actionsAlignment: MainAxisAlignment.start,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('حذف نهائي'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _db.rpc(
        _isUnifiedTask(task) ? 'admin_delete_unified_task' : 'admin_delete_task',
        params: {'p_organization_id': _orgId, 'p_task_id': taskId},
      );
      _message(isGroupReport
          ? 'تم حذف التقرير الموحد، وبقيت مهام المجموعة الأصلية.'
          : 'تم حذف المهمة من الإدارة ومن حساب الموظف.');
      await _load();
    } catch (e) {
      _message('تعذر حذف المهمة: ${userErrorMessage(e, fallback: 'تحقق من الصلاحية وحالة المهمة ثم حاول مرة أخرى.')}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reviewTaskReport(
    Map<String, dynamic> task,
    String decision,
  ) async {
    if (!_canReviewActions || _busy) return;
    final taskId = _s(task['id']);
    final report = _reportByTask[taskId];
    final reportId = _s(report?['id']);
    if (taskId.isEmpty || (decision != 'returned' && reportId.isEmpty)) {
      _message('لا يوجد تقرير صالح للمراجعة لهذه المهمة.');
      return;
    }
    final isReturn = decision == 'returned';
    final noteController = TextEditingController(
      text: _s(report?['review_note']),
    );
    final note = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isReturn ? 'إعادة التقرير للموظف' : 'اعتماد التقرير'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isReturn
                  ? 'اكتب سبب الإعادة ليتمكن الموظف من تعديل التقرير وإرساله مرة أخرى.'
                  : 'يمكنك إضافة ملاحظة للمراجعة (اختياري).',
              textAlign: TextAlign.right,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteController,
              autofocus: true,
              maxLines: 4,
              textAlign: TextAlign.right,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'ملاحظة المراجعة',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () {
              final value = noteController.text.trim();
              if (isReturn && value.isEmpty) return;
              Navigator.pop(dialogContext, value);
            },
            child: Text(isReturn ? 'تأكيد الإعادة' : 'تأكيد الاعتماد'),
          ),
        ],
      ),
    );
    noteController.dispose();
    if (note == null || !mounted) return;
    if (isReturn && note.trim().isEmpty) {
      _message('اكتب سبب إعادة التقرير.');
      return;
    }
    setState(() => _busy = true);
    try {
      final snapshotId = _s(report?['report_form_snapshot_id']);
      if (snapshotId.isNotEmpty && reportId.isNotEmpty) {
        await _db.rpc(
          'mobile_review_task_form_report',
          params: {
            'p_report_id': reportId,
            'p_decision': decision,
            'p_note': note.trim().isEmpty ? null : note.trim(),
          },
        );
      } else {
        await _db.rpc(
          'mobile_review_task',
          params: {
            'p_task_id': taskId,
            'p_decision': decision,
            'p_note': note.trim().isEmpty ? null : note.trim(),
          },
        );
      }
      _message(isReturn ? 'تمت إعادة التقرير للموظف.' : 'تم اعتماد التقرير.');
      await _load();
    } catch (e) {
      _message('تعذر تنفيذ المراجعة: ${userErrorMessage(e, fallback: 'تحقق من الصلاحية وحالة المهمة ثم حاول مرة أخرى.')}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String text) {
    if (mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(text, textAlign: TextAlign.right)));
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvoked: (didPop) {
      if (didPop || !mounted) return;
      context.go('/tasks');
    },
    child: AppShell(
      title: 'المهام',
      subtitle: 'إنشاء ومتابعة جميع المهام وتقاريرها من مكان واحد',
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: const EdgeInsets.all(14),
              children: [
                if (_error != null) Text(_error!, textAlign: TextAlign.right),
                if (_busy) const LinearProgressIndicator(),
                Card(
                  margin: const EdgeInsets.only(bottom: 16),
                  elevation: 2,
                  shadowColor: const Color(0x1A0B3458),
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                    side: const BorderSide(color: Color(0xFFE0E4E8)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          textDirection: TextDirection.rtl,
                          children: [
                            if (_employees.isNotEmpty) ...[
                              Expanded(
                                child: _compactFilterDropdown(
                                  label: 'الموظف',
                                  value: _employeeFilter,
                                  items: [
                                    const DropdownMenuItem(
                                      value: 'all',
                                      child: Text('كل الموظفين', overflow: TextOverflow.ellipsis),
                                    ),
                                    ..._employees.map(
                                      (employee) => DropdownMenuItem<String>(
                                        value: _s(employee['user_id']),
                                        child: Text(
                                          _s(employee['display_name'], _s(employee['employee_no'], 'موظف')),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                  ],
                                  onChanged: (value) => _employeeFilter = value ?? 'all',
                                ),
                              ),
                              const SizedBox(width: 7),
                            ],
                            Expanded(
                              child: _compactFilterDropdown(
                                label: 'الحالة',
                                value: _taskFilter,
                                items: const [
                                  DropdownMenuItem(value: 'all', child: Text('كل الحالات', overflow: TextOverflow.ellipsis)),
                                  DropdownMenuItem(value: 'pending', child: Text('جديدة')),
                                  DropdownMenuItem(value: 'received', child: Text('مستلمة')),
                                  DropdownMenuItem(value: 'in_progress', child: Text('قيد التنفيذ')),
                                  DropdownMenuItem(value: 'submitted', child: Text('للمراجعة')),
                                  DropdownMenuItem(value: 'needs_revision', child: Text('تحتاج تصحيحًا')),
                                  DropdownMenuItem(value: 'completed_approved', child: Text('معتمدة')),
                                  DropdownMenuItem(value: 'late', child: Text('متأخرة')),
                                ],
                                onChanged: (value) => _taskFilter = value ?? 'all',
                              ),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: _compactFilterDropdown(
                                label: 'الأولوية',
                                value: _priorityFilter,
                                items: const [
                                  DropdownMenuItem(value: 'all', child: Text('كل الأولويات', overflow: TextOverflow.ellipsis)),
                                  DropdownMenuItem(value: 'low', child: Text('منخفضة')),
                                  DropdownMenuItem(value: 'normal', child: Text('عادية')),
                                  DropdownMenuItem(value: 'high', child: Text('عالية')),
                                  DropdownMenuItem(value: 'urgent', child: Text('عاجلة')),
                                ],
                                onChanged: (value) => _priorityFilter = value ?? 'all',
                              ),
                            ),
                            const SizedBox(width: 2),
                            PopupMenuButton<String>(
                              tooltip: 'خيارات الفلترة',
                              icon: const Icon(Icons.tune_outlined, size: 21),
                              onSelected: (value) {
                                if (value == 'report') {
                                  setState(
                                    () => _filtersExpanded = !_filtersExpanded,
                                  );
                                } else if (value == 'reset') {
                                  _resetFilters();
                                }
                              },
                              itemBuilder: (context) => [
                                PopupMenuItem(
                                  value: 'report',
                                  child: Text(
                                    _filtersExpanded
                                        ? 'إخفاء فلتر التقرير'
                                        : 'فلترة حسب التقرير',
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'reset',
                                  child: Text('إعادة تعيين الفلاتر'),
                                ),
                              ],
                            ),
                          ],
                        ),
                        if (_filtersExpanded) const SizedBox(height: 10),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: !_filtersExpanded
                              ? const SizedBox.shrink()
                              : _compactFilterDropdown(
                                  label: 'حالة التقرير',
                                  value: _reportFilter,
                                  items: const [
                                    DropdownMenuItem(value: 'all', child: Text('كل التقارير')),
                                    DropdownMenuItem(value: 'لم يبدأ', child: Text('لم يبدأ')),
                                    DropdownMenuItem(value: 'مسودة', child: Text('مسودة')),
                                    DropdownMenuItem(value: 'مرسل للمراجعة', child: Text('مرسل للمراجعة')),
                                    DropdownMenuItem(value: 'يحتاج تعديل', child: Text('يحتاج تعديل')),
                                    DropdownMenuItem(value: 'معتمد', child: Text('معتمد')),
                                    DropdownMenuItem(value: 'بدون تقرير', child: Text('بدون تقرير')),
                                  ],
                                  onChanged: (value) => _reportFilter = value ?? 'all',
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      textDirection: TextDirection.rtl,
                      children: [
                        const Icon(
                          Icons.format_list_bulleted,
                          size: 27,
                          color: Color(0xFF17324D),
                        ),
                        const SizedBox(width: 10),
                        const Text(
                          'المهام المرسلة',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            color: Color(0xFF151B22),
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEAF0F8),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${_visibleTasks.length} من ${_managedTasks.length}',
                            style: const TextStyle(
                              color: Color(0xFF17324D),
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_visibleTasks.isEmpty)
                      const Text(
                        'لا توجد مهام مطابقة للفلاتر المحددة.',
                        textAlign: TextAlign.right,
                      )
                    else
                      Column(
                          children: _visibleTasks
                              .map((t) {
                                final taskId = _s(t['id']);
                                final expanded = _expandedUnifiedTasks.contains(taskId);
                                final reviewNote = _s(
                                  _reportByTask[taskId]?['review_note'],
                                ).trim();
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 12),
                                  elevation: 0,
                                  color: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(18),
                                    side: const BorderSide(color: Color(0xFFE0E2E5)),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () => setState(() {
                                      if (expanded) {
                                        _expandedUnifiedTasks.remove(taskId);
                                      } else {
                                        _expandedUnifiedTasks.add(taskId);
                                      }
                                    }),
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          Row(
                                            crossAxisAlignment: CrossAxisAlignment.center,
                                            children: [
                                              Container(
                                                width: 44,
                                                height: 44,
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFE5F7EF),
                                                  borderRadius: BorderRadius.circular(10),
                                                ),
                                                child: const Icon(
                                                  Icons.description_outlined,
                                                  color: Color(0xFF198754),
                                                  size: 25,
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Text(
                                                  _taskTitle(t),
                                                  textAlign: TextAlign.right,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                                                ),
                                              ),
                                              if (_canManageActions)
                                                PopupMenuButton<String>(
                                                  tooltip: 'إجراءات المهمة',
                                                  padding: EdgeInsets.zero,
                                                  visualDensity: VisualDensity.compact,
                                                  icon: const Icon(
                                                    Icons.more_vert,
                                                    color: Color(0xFF515664),
                                                  ),
                                                  onSelected: (value) {
                                                    if (_busy) return;
                                                    if (value == 'table') _openUnifiedEditor(t);
                                                    if (value == 'edit') _saveTask(existing: t);
                                                    if (value == 'delete') _deleteTask(t);
                                                  },
                                                  itemBuilder: (context) => [
                                                    if (_isUnifiedTask(t)) const PopupMenuItem(value: 'table', child: Text('تعديل بيانات الجدول')),
                                                    const PopupMenuItem(value: 'edit', child: Text('تعديل الموعد والأولوية')),
                                                    PopupMenuItem(value: 'delete', child: Text(_isConsolidatedReportTask(t) ? 'حذف التقرير الموحد' : 'حذف المهمة')),
                                                  ],
                                                ),
                                            ],
                                          ),
                                          if (expanded) ...[
                                            const Divider(height: 22),
                                            _taskInfoRow(
                                              Icons.flag_outlined,
                                              'الحالة',
                                              _status(_s(t['status'])),
                                              color: _reportStatusColor(
                                                _reportStatus(t),
                                              ),
                                            ),
                                            _taskInfoRow(
                                              Icons.priority_high_outlined,
                                              'الأولوية',
                                              _priority(t['priority']),
                                            ),
                                            _taskInfoRow(
                                              Icons.event_outlined,
                                              'الموعد',
                                              _localDateTime(t['due_at']),
                                            ),
                                            const SizedBox(height: 8),
                                            Container(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                12,
                                                8,
                                                12,
                                                8,
                                              ),
                                              decoration: BoxDecoration(
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .surfaceContainerHighest
                                                    .withAlpha(90),
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.stretch,
                                                children: [
                                                  const Text(
                                                    'تفاصيل المهمة',
                                                    textAlign: TextAlign.right,
                                                    style: TextStyle(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 4),
                                                  _taskInfoRow(
                                                    Icons.person_outline,
                                                    'اسم الموظف',
                                                    _employeeName(
                                                      _s(t['assigned_to']),
                                                    ),
                                                  ),
                                                  _taskInfoRow(
                                                    Icons.business_outlined,
                                                    'الفرع',
                                                    _branchName(
                                                      _s(t['branch_id']).isEmpty
                                                          ? null
                                                          : _s(t['branch_id']),
                                                    ),
                                                  ),
                                                  _taskInfoRow(
                                                    Icons.send_outlined,
                                                    'تاريخ إرسال المهمة',
                                                    _sentAt(t),
                                                  ),
                                                  _taskInfoRow(
                                                    Icons.task_alt_outlined,
                                                    'تاريخ إنجاز المهمة',
                                                    _completedAt(t),
                                                  ),
                                                  _taskInfoRow(
                                                    Icons.verified_outlined,
                                                    'تاريخ اعتماد المهمة',
                                                    _approvedAt(t),
                                                  ),
                                                  _taskInfoRow(
                                                    Icons.sticky_note_2_outlined,
                                                    'ملاحظة الإدارة',
                                                    reviewNote.isEmpty
                                                        ? 'لا توجد'
                                                        : reviewNote,
                                                    color: Colors.deepOrange,
                                                  ),
                                                ],
                                              ),
                                            ),
                                            if (_canReviewActions &&
                                                _reportStatus(t) ==
                                                    'مرسل للمراجعة')
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 10,
                                                ),
                                                child: Wrap(
                                                  alignment:
                                                      WrapAlignment.end,
                                                  spacing: 8,
                                                  runSpacing: 8,
                                                  children: [
                                                    FilledButton.icon(
                                                      onPressed: _busy
                                                          ? null
                                                          : () =>
                                                                _reviewTaskReport(
                                                          t,
                                                          'approved',
                                                        ),
                                                      icon: const Icon(
                                                        Icons.verified_outlined,
                                                        size: 18,
                                                      ),
                                                      label: const Text(
                                                        'اعتماد التقرير',
                                                      ),
                                                    ),
                                                    OutlinedButton.icon(
                                                      onPressed: _busy
                                                          ? null
                                                          : () =>
                                                                _reviewTaskReport(
                                                          t,
                                                          'returned',
                                                        ),
                                                      icon: const Icon(
                                                        Icons.undo_outlined,
                                                        size: 18,
                                                      ),
                                                      label: const Text(
                                                        'إعادة للموظف',
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            Align(
                                              alignment: Alignment.centerRight,
                                              child: TextButton.icon(
                                                onPressed: () => setState(
                                                  () => _expandedUnifiedTasks
                                                      .remove(taskId),
                                                ),
                                                icon: const Icon(
                                                  Icons.expand_less,
                                                  size: 18,
                                                ),
                                                label: const Text(
                                                  'إخفاء التفاصيل',
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              })
                              .toList(),
                        ),
                  ],
                ),
                if (_managedTasks.isNotEmpty)
                  SectionCard(
                    title: 'مراجعة واعتماد التقارير',
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      children: _reportSummary.entries
                          .map(
                            (entry) => Chip(
                              avatar: Icon(
                                entry.key == 'معتمد'
                                    ? Icons.verified_outlined
                                    : entry.key == 'مرسل للمراجعة'
                                    ? Icons.schedule_outlined
                                    : Icons.description_outlined,
                                size: 18,
                                color: _reportStatusColor(entry.key),
                              ),
                              label: Text('${entry.key}: ${entry.value}'),
                            ),
                          )
                          .toList(),
                    ),
                  ),

              ],
            ),
          ),
    ),
  );
}
