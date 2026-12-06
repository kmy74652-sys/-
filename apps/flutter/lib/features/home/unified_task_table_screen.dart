import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/app_shell.dart';
import '../../shared/user_error_messages.dart';
import '../../shared/ui_labels.dart';
import 'unified_task_table_editor.dart';

class UnifiedTaskTableScreen extends StatefulWidget {
  const UnifiedTaskTableScreen({
    super.key,
    this.employeeUserId,
    this.approvedCycleId,
    this.approvedCycleCustomization = false,
    this.initialReportMode = 'auto',
  });

  final String? employeeUserId;
  final String? approvedCycleId;
  final bool approvedCycleCustomization;
  final String initialReportMode;

  @override
  State<UnifiedTaskTableScreen> createState() => _UnifiedTaskTableScreenState();
}

class _UnifiedTaskTableScreenState extends State<UnifiedTaskTableScreen> {
  final _db = Supabase.instance.client;
  bool _loading = true;
  String? _error;
  String? _organizationId;
  String? _defaultBranchId;
  List<UnifiedEmployeeOption> _employees = const [];
  List<UnifiedBranchOption> _branches = const [];
  List<UnifiedReportOption> _reports = const [];
  List<Map<String, dynamic>> _existingUnifiedTasks = const [];
  List<Map<String, dynamic>> _selectedEmployeeTasks = const [];
  Map<String, dynamic>? _approvedCycle;
  Map<String, dynamic>? _editingTask;
  final Set<String> _successfulDispatches = <String>{};
  bool _hasUnsavedChanges = false;

  @override
  void initState() {
    super.initState();
    _loadOptions();
  }

  Future<void> _loadOptions() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (widget.approvedCycleCustomization &&
          (widget.approvedCycleId == null || widget.approvedCycleId!.trim().isEmpty)) {
        throw Exception('معرّف دورة الاعتماد غير متوفر.');
      }
      final raw = await _db.rpc('mobile_my_profile');
      final employee = raw is Map ? raw['employee'] : null;
      if (employee is! Map) throw Exception('تعذر تحديد الحساب الحالي.');
      final profile = Map<String, dynamic>.from(employee);
      final organization = (profile['institutionId'] ??
              profile['institution_id'] ??
              profile['organization_id'])
          ?.toString();
      if (organization == null || organization.isEmpty) {
        throw Exception('تعذر تحديد المؤسسة المرتبطة بالحساب.');
      }
      final permissions = profile['permissions'];
      final allowed = permissions is List &&
          permissions.map((e) => e.toString()).contains('tasks.manage');
      if (!allowed)
        throw Exception('هذا القسم متاح لصلاحيات إدارة المهام فقط.');
      _organizationId = organization;
      _defaultBranchId = _defaultBranch(profile);
      final baseResults = await Future.wait<dynamic>([
        _db
            .from('organization_memberships')
            .select('user_id,display_name')
            .eq('organization_id', organization)
            .eq('is_active', true)
            .order('display_name')
            .limit(500),
        _db
            .from('branches')
            .select('id,name')
            .eq('organization_id', organization)
            .eq('is_active', true)
            .order('name')
            .limit(200),
          _db.rpc('list_visible_tasks', params: {
            'p_organization_id': organization,
            'p_limit': 500,
            'p_offset': 0,
          }),
      ]).timeout(const Duration(seconds: 20));
      List<dynamic> reportResults = const [];
      try {
        reportResults = await Future.wait<dynamic>([
          _db
              .from('report_form_templates')
              .select('id,title,role_code')
              .eq('organization_id', organization)
              .eq('is_active', true)
              .order('title')
              .limit(200),
          _db
              .from('report_form_versions')
              .select(
                  'id,template_id,status,version_no,approved_by,approved_at')
              .eq('status', 'published')
              .limit(500),
          _db
              .from('report_form_version_fields')
              .select('version_id,is_required')
              .limit(2000),
        ]).timeout(const Duration(seconds: 20));
      } catch (_) {
        // القوالب اختيارية؛ لا تمنع فتح محرر الجدول إذا تعذر تحميلها.
        reportResults = const [];
      }
      final employees = (baseResults[0] as List)
          .whereType<Map>()
          .map((row) => UnifiedEmployeeOption(
                name: (row['display_name'] ?? '').toString(),
                userId: (row['user_id'] ?? '').toString(),
              ))
          .where((item) => item.name.isNotEmpty && item.userId.isNotEmpty)
          .toList();
      final templates = reportResults.length > 0
          ? (reportResults[0] as List).whereType<Map>().toList()
          : <Map>[];
      final versions = reportResults.length > 1
          ? (reportResults[1] as List)
              .whereType<Map>()
              .where((row) =>
                  row['approved_by'] != null && row['approved_at'] != null)
              .toList()
          : <Map>[];
      final fieldsByVersion = <String, List<Map<String, dynamic>>>{};
      for (final row
          in (reportResults.length > 2 ? reportResults[2] as List : const [])
              .whereType<Map>()) {
        final id = row['version_id']?.toString();
        if (id == null || id.isEmpty) continue;
        fieldsByVersion
            .putIfAbsent(id, () => <Map<String, dynamic>>[])
            .add(Map<String, dynamic>.from(row));
      }
      final latestByTemplate = <String, Map<String, dynamic>>{};
      for (final version in versions) {
        final templateId = version['template_id']?.toString();
        if (templateId == null) continue;
        final current = latestByTemplate[templateId];
        final number = int.tryParse('${version['version_no'] ?? 0}') ?? 0;
        final currentNumber =
            int.tryParse('${current?['version_no'] ?? 0}') ?? 0;
        if (current == null || number > currentNumber) {
          latestByTemplate[templateId] = Map<String, dynamic>.from(version);
        }
      }
      final reports = latestByTemplate.values
          .map((version) {
            final matches = templates
                .where((row) =>
                    row['id']?.toString() == version['template_id']?.toString())
                .toList();
            if (matches.isEmpty) return null;
            final template = matches.first;
            final fields =
                fieldsByVersion[version['id']?.toString()] ?? const [];
            return UnifiedReportOption(
              templateId: template['id'].toString(),
              versionId: version['id'].toString(),
              title: template['title'].toString(),
              roleCode: (template['role_code'] ?? '').toString(),
              versionNumber: '${version['version_no'] ?? '—'}',
              fieldCount: fields.length,
              requiredFieldCount:
                  fields.where((field) => field['is_required'] == true).length,
            );
          })
          .whereType<UnifiedReportOption>()
          .toList();
      Map<String, dynamic>? approvedCycle;
      if (widget.approvedCycleCustomization &&
          widget.approvedCycleId != null &&
          widget.approvedCycleId!.trim().isNotEmpty &&
          widget.employeeUserId != null &&
          widget.employeeUserId!.trim().isNotEmpty) {
        try {
          final cycles = await _db.rpc('list_approved_task_cycles');
          for (final row in (cycles as List).whereType<Map>()) {
            final cycle = Map<String, dynamic>.from(row);
            if (cycle['active'] == true &&
                _text(cycle['id']) == widget.approvedCycleId &&
                _text(cycle['employee_user_id']) == widget.employeeUserId) {
              approvedCycle = cycle;
              break;
            }
          }
        } catch (_) {
          approvedCycle = null;
        }
        if (approvedCycle == null) {
          throw Exception('تعذر العثور على دورة الاعتماد المحددة لهذا الموظف.');
        }
      }
      if (!mounted) return;
      setState(() {
        _employees = [
          const UnifiedEmployeeOption(name: 'مهام مشتركة', userId: ''),
          ...employees,
        ];
        _branches = (baseResults[1] as List)
            .whereType<Map>()
            .map((row) => UnifiedBranchOption(
                  id: (row['id'] ?? '').toString(),
                  name: (row['name'] ?? '').toString(),
                ))
            .where((branch) => branch.id.isNotEmpty && branch.name.isNotEmpty)
            .toList();
        _existingUnifiedTasks = _deduplicateUnifiedTasks(
          (baseResults[2] as List)
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .where(_isUnifiedTask)
              .toList(),
        );
        _selectedEmployeeTasks = widget.employeeUserId == null ||
                widget.employeeUserId!.trim().isEmpty
            ? const []
            : _existingUnifiedTasks
                .where((task) =>
                    _text(task['assigned_to']) == widget.employeeUserId)
                .toList();
        _approvedCycle = approvedCycle;
        _reports = reports;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error =
            'تعذر تحميل بيانات الجدول الموحد. تحقق من الاتصال والصلاحيات ثم أعد المحاولة.';
        _loading = false;
      });
    }
  }

  Future<void> _reloadReportOptions() async {
    final organization = _organizationId;
    if (organization == null) return;
    try {
      final results = await Future.wait<dynamic>([
        _db
            .from('report_form_templates')
            .select('id,title,role_code')
            .eq('organization_id', organization)
            .eq('is_active', true)
            .order('title')
            .limit(200),
        _db
            .from('report_form_versions')
            .select('id,template_id,status,version_no,approved_by,approved_at')
            .eq('status', 'published')
            .limit(500),
        _db
            .from('report_form_version_fields')
            .select('version_id,is_required')
            .limit(2000),
      ]).timeout(const Duration(seconds: 20));
      final templates = (results[0] as List).whereType<Map>().toList();
      final versions = (results[1] as List)
          .whereType<Map>()
          .where((row) => row['approved_by'] != null && row['approved_at'] != null)
          .toList();
      final fieldsByVersion = <String, List<Map<String, dynamic>>>{};
      for (final row in (results[2] as List).whereType<Map>()) {
        final id = row['version_id']?.toString();
        if (id == null || id.isEmpty) continue;
        fieldsByVersion
            .putIfAbsent(id, () => <Map<String, dynamic>>[])
            .add(Map<String, dynamic>.from(row));
      }
      final latestByTemplate = <String, Map<String, dynamic>>{};
      for (final version in versions) {
        final templateId = version['template_id']?.toString();
        if (templateId == null) continue;
        final current = latestByTemplate[templateId];
        final number = int.tryParse('${version['version_no'] ?? 0}') ?? 0;
        final currentNumber = int.tryParse('${current?['version_no'] ?? 0}') ?? 0;
        if (current == null || number > currentNumber) {
          latestByTemplate[templateId] = Map<String, dynamic>.from(version);
        }
      }
      final reports = latestByTemplate.values
          .map((version) {
            final template = templates.where((row) =>
                row['id']?.toString() == version['template_id']?.toString());
            if (template.isEmpty) return null;
            final fields = fieldsByVersion[version['id']?.toString()] ?? const [];
            return UnifiedReportOption(
              templateId: version['template_id'].toString(),
              versionId: version['id'].toString(),
              title: template.first['title'].toString(),
              roleCode: (template.first['role_code'] ?? '').toString(),
              versionNumber: '${version['version_no'] ?? '—'}',
              fieldCount: fields.length,
              requiredFieldCount:
                  fields.where((field) => field['is_required'] == true).length,
            );
          })
          .whereType<UnifiedReportOption>()
          .toList();
      if (mounted) setState(() => _reports = reports);
    } catch (_) {
      // Keep the editor and its current choices usable if refresh fails.
    }
  }

  String? _defaultBranch(Map<String, dynamic> profile) {
    final branches = profile['branches'];
    if (branches is! List) return null;
    for (final item in branches.whereType<Map>()) {
      if (item['isDefault'] == true || item['is_default'] == true) {
        final id = item['id'];
        if (id != null && id.toString().isNotEmpty) return id.toString();
      }
    }
    return null;
  }

  String _text(dynamic value, [String fallback = '']) =>
      value == null ? fallback : value.toString();

  bool _isUnifiedTask(Map<String, dynamic> task) {
    // المهمة الأصلية المعتمدة سجل تاريخي، أما الإصدار اليومي الناتج
    // عن دورة الاعتماد فيبقى ظاهرًا وقابلًا للتحرير ضمن الجدول الموحد.
    if (_text(task['status']) == 'completed_approved') {
      return false;
    }
    return _text(task['title']).startsWith('الجدول الموحد -') ||
        _text(task['description']).contains('الجدول الموحد الرسمي:');
  }

  List<Map<String, dynamic>> _deduplicateUnifiedTasks(
      List<Map<String, dynamic>> tasks) {
    final byKey = <String, Map<String, dynamic>>{};
    for (final task in tasks) {
      final assigned = _text(task['assigned_to']);
      final due = _text(task['due_at']).split('T').first;
      final title = _text(task['title']).trim().toLowerCase();
      final key = '$assigned|$due|$title';
      final current = byKey[key];
      if (current == null) {
        byKey[key] = task;
        continue;
      }
      final incomingUpdated =
          _text(task['updated_at'], _text(task['created_at']));
      final currentUpdated =
          _text(current['updated_at'], _text(current['created_at']));
      if (incomingUpdated.compareTo(currentUpdated) > 0) {
        byKey[key] = task;
      }
    }
    return byKey.values.toList();
  }

  String _lineValue(String text, String label) {
    for (final line in text.split('\n')) {
      if (line.trimLeft().startsWith(label)) {
        return line.substring(line.indexOf(':') + 1).trim();
      }
    }
    return '';
  }

  String _employeeName(String userId) {
    final employee = _employees.where((item) => item.userId == userId).toList();
    return employee.isEmpty ? '' : employee.first.name;
  }

  String _branchName(String? branchId) {
    if (branchId == null || branchId.isEmpty) return '';
    final branch = _branches.where((item) => item.id == branchId).toList();
    return branch.isEmpty ? '' : branch.first.name;
  }

  String _roleCode(String role) =>
      const {
        'صاحب المؤسسة': 'owner',
        'المدير التنفيذي': 'admin_followup',
        'المحاسب': 'accountant',
        'أمين المخزن': 'warehouse_keeper',
        'أمين مخزن': 'warehouse_keeper',
        'عامل تحميل': 'warehouse_worker',
        'عمال التحميل': 'warehouse_worker',
      }[role.trim()] ??
      role.trim();

  UnifiedTaskTableDraft _draftFromExistingTask(Map<String, dynamic> task) {
    final description = _text(task['description']);
    final rowMatch = RegExp(
      r'^صف الجدول:\s*(.*?)\s*\|\s*(.*?)\s*\|\s*(.*?)\s*$',
      multiLine: true,
    ).firstMatch(description);
    final taskTitle = _text(task['title'])
        .replaceFirst(RegExp(r'^الجدول الموحد\s*-\s*'), '')
        .replaceFirst(RegExp(r'^.*?\s*[·•]\s*'), '')
        .trim();
    final row = UnifiedTaskRowData(
      time: rowMatch?.group(1)?.trim() ?? '',
      task: rowMatch?.group(2)?.trim().isNotEmpty == true
          ? rowMatch!.group(2)!.trim()
          : taskTitle,
      output: rowMatch?.group(3)?.trim() ?? '',
      appointmentDate: _text(task['due_at']).split('T').first,
      priority: normalizeUnifiedTaskPriority(task['priority']),
      taskId: _text(task['id']).trim().isEmpty ? null : _text(task['id']).trim(),
    );
    final hours = _lineValue(description, 'ساعات الدوام');
    String hoursValue(String label) {
      final match = label.isEmpty
          ? RegExp(r'^([^·]+)').firstMatch(hours)
          : RegExp('$label\\s*:\\s*([^·]+)').firstMatch(hours);
      return match?.group(1)?.trim() ?? '';
    }
    final hoursParts = hours
        .split('·')
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toList();
    final workDays = hoursParts.length > 1 ? hoursParts[1] : '';

    String? branchId = _text(task['branch_id']);
    if (branchId.isEmpty) branchId = null;
    return UnifiedTaskTableDraft(
      employee: _employeeName(_text(task['assigned_to'])),
      employeeUserId: _text(task['assigned_to']),
      role: _lineValue(description, 'المسمى الوظيفي'),
      branch: _branchName(branchId),
      branchId: branchId,
      startDate: _lineValue(description, 'تاريخ بدء التطبيق'),
      purpose: _lineValue(description, 'الهدف من الوظيفة'),
      reportNotes: _lineValue(description, 'ملاحظات وتعليمات إضافية'),
      rows: [row],
      responsibilities: _lineValue(description, 'المسؤوليات')
          .split('،')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toList(),
      authorities: _lineValue(description, 'الصلاحيات')
          .split('،')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toList(),
      instructions: _lineValue(description, 'التعليمات')
          .split('،')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toList(),
      workType: hoursValue(''),
      workDays: workDays,
      weeklyException: _lineValue(description, 'الاستثناء الأسبوعي'),
      firstPeriod: hoursValue('الفترة الأولى'),
      breakPeriod: hoursValue('الاستراحة'),
      secondPeriod: hoursValue('الفترة الثانية'),
      kpis: _lineValue(description, 'مؤشرات الأداء')
          .split('؛')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toList(),
      reportRequired: task['report_required'] != false,
      reportSchemasByTask: const {},
    );
  }

  UnifiedTaskTableDraft _draftFromEmployeeTasks(
      List<Map<String, dynamic>> tasks) {
    int completeness(Map<String, dynamic> task) {
      final description = _text(task['description']);
      const labels = [
        'المسمى الوظيفي:',
        'الفرع:',
        'تاريخ بدء التطبيق:',
        'الهدف من الوظيفة:',
        'ساعات الدوام:',
        'المسؤوليات:',
        'الصلاحيات:',
        'التوصيات الإدارية:',
        'التعليمات:',
        'مؤشرات الأداء:',
        'ملاحظات وتعليمات إضافية:',
      ];
      return labels.where(description.contains).length * 10 +
          (description.contains('الفترة الأولى:') ? 3 : 0) +
          (description.contains('الاستراحة:') ? 2 : 0) +
          (description.contains('الفترة الثانية:') ? 2 : 0);
    }
    final source = [...tasks]
      ..sort((a, b) => completeness(b).compareTo(completeness(a)));
    final first = _draftFromExistingTask(source.first);
    final rows = tasks
        .map(_draftFromExistingTask)
        .expand((draft) => draft.rows)
        .toList();
    return UnifiedTaskTableDraft(
      employee: first.employee,
      employeeUserId: first.employeeUserId,
      role: first.role,
      branch: first.branch,
      branchId: first.branchId,
      startDate: first.startDate,
      purpose: first.purpose,
      reportNotes: first.reportNotes,
      rows: rows,
      responsibilities: first.responsibilities,
      authorities: first.authorities,
      instructions: first.instructions,
      workType: first.workType,
      workDays: first.workDays,
      weeklyException: first.weeklyException,
      firstPeriod: first.firstPeriod,
      breakPeriod: first.breakPeriod,
      secondPeriod: first.secondPeriod,
      kpis: first.kpis,
      reportSchemasByTask: const {},
      reportTemplateId: first.reportTemplateId,
      reportVersionId: first.reportVersionId,
      reportRequired: first.reportRequired,
      priority: first.priority,
    );
  }

  UnifiedTaskTableDraft _draftFromApprovedCycle(Map<String, dynamic> cycle) {
    final description = _text(
      cycle['next_issue_description'],
      _text(cycle['description']),
    );
    final rawTitle = _text(cycle['next_issue_title'], _text(cycle['title']));
    final cyclePriority = normalizeUnifiedTaskPriority(
      _text(cycle['next_issue_priority'], _text(cycle['priority'], 'normal')),
    );
    final matches = RegExp(
      r'^صف الجدول:\s*(.*?)\s*\|\s*(.*?)\s*\|\s*(.*?)\s*$',
      multiLine: true,
    ).allMatches(description);
    final rows = matches.isEmpty
        ? [
            UnifiedTaskRowData(
              time: _lineValue(description, 'الوقت المحدد'),
              task: rawTitle
                  .replaceFirst(RegExp(r'^الجدول الموحد\s*-\s*'), '')
                  .trim(),
              output: _text(cycle['next_issue_expected_result']),
              priority: cyclePriority,
            ),
          ]
        : matches
            .map((match) => UnifiedTaskRowData(
                  time: match.group(1)?.trim() ?? '',
                  task: match.group(2)?.trim() ?? '',
                  output: match.group(3)?.trim() ?? '',
                  priority: cyclePriority,
                ))
            .where((row) => row.task.isNotEmpty)
            .toList();
    final safeRows = rows.isEmpty
        ? [UnifiedTaskRowData(time: '', task: rawTitle, output: '', priority: cyclePriority)]
        : rows;
    final snapshots = cycle['report_snapshots'] is List
        ? (cycle['report_snapshots'] as List).whereType<Map>().toList()
        : const <Map>[];
    final reportSnapshot = snapshots.isEmpty ? const <String, dynamic>{} : snapshots.first;
    final schema = reportSnapshot['schema'] is! List
        ? const <Map<String, dynamic>>[]
        : (reportSnapshot['schema'] as List)
            .whereType<Map>()
            .map((field) => Map<String, dynamic>.from(field))
            .toList();
    final positionCode = _text(cycle['position_code']).trim();
    final roleFromCode = const {
      'owner': 'صاحب المؤسسة',
      'admin_followup': 'المدير التنفيذي',
      'accountant': 'المحاسب',
      'warehouse_keeper': 'أمين مخزن',
      'warehouse_worker': 'عامل تحميل',
    }[positionCode];
    return UnifiedTaskTableDraft(
      employee: _text(cycle['employee_name'], 'موظف'),
      employeeUserId: _text(cycle['employee_user_id']),
      role: _lineValue(description, 'المسمى الوظيفي').isNotEmpty
          ? _lineValue(description, 'المسمى الوظيفي')
          : roleFromCode ?? positionCode,
      branch: _text(cycle['branch_name']),
      branchId: _text(cycle['branch_id']).isEmpty ? null : _text(cycle['branch_id']),
      startDate: _lineValue(description, 'تاريخ بدء التطبيق'),
      purpose: _lineValue(description, 'الهدف من الوظيفة'),
      reportNotes: _lineValue(description, 'ملاحظات وتعليمات إضافية'),
      rows: safeRows,
      responsibilities: _lineValue(description, 'المسؤوليات').split('،').map((v) => v.trim()).where((v) => v.isNotEmpty).toList(),
      authorities: _lineValue(description, 'الصلاحيات').split('،').map((v) => v.trim()).where((v) => v.isNotEmpty).toList(),
      instructions: _lineValue(description, 'التعليمات').split('،').map((v) => v.trim()).where((v) => v.isNotEmpty).toList(),
      workType: _lineValue(description, 'ساعات الدوام'),
      workDays: '',
      weeklyException: _lineValue(description, 'الاستثناء الأسبوعي'),
      firstPeriod: '',
      breakPeriod: '',
      secondPeriod: '',
      kpis: _lineValue(description, 'مؤشرات الأداء').split('؛').map((v) => v.trim()).where((v) => v.isNotEmpty).toList(),
      reportSchemasByTask: {
        for (final row in safeRows)
          if (schema.isNotEmpty) unifiedTaskReportKey(row): schema,
      },
      reportTemplateId: _text(reportSnapshot['template_id']).isEmpty
          ? null
          : _text(reportSnapshot['template_id']),
      reportVersionId: _text(reportSnapshot['version_id']).isEmpty
          ? null
          : _text(reportSnapshot['version_id']),
      reportMode: 'general',
      reportRequired: cycle['report_required'] != false,
      priority: 'normal',
    );
  }

  Future<void> _updateApprovedCycle(UnifiedTaskTableDraft draft) async {
    final cycle = _approvedCycle;
    final organizationId = _organizationId;
    if (cycle == null || organizationId == null || draft.rows.isEmpty) return;
    if (draft.reportRequired &&
        (draft.reportTemplateId == null || draft.reportVersionId == null)) {
      throw Exception('يجب اختيار قالب منشور من مصمم التقارير للتقرير الموحد.');
    }
    final row = draft.rows.first;
    final title = 'الجدول الموحد - ${draft.role} · ${row.task}';
    await _db.rpc('customize_approved_task_cycle_next_issue', params: {
      'p_cycle_id': cycle['id'],
      'p_title': title,
      'p_description': _descriptionForRow(draft, row),
      'p_expected_result': row.output,
      'p_priority': normalizeUnifiedTaskPriority(row.priority),
      'p_task_instructions': draft.instructions.join('، '),
      'p_report_template_id': draft.reportTemplateId,
      'p_report_version_id': draft.reportVersionId,
    });
    if (!mounted) return;
    setState(() => _hasUnsavedChanges = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم حفظ تخصيص المهمة والتقرير التلقائي للإصدار القادم.')),
    );
  }

  Future<void> _updateUnifiedTask({
    required String taskId,
    required String organizationId,
    required String title,
    required String description,
    required DateTime dueAt,
    required String? assignedTo,
    required String? branchId,
    required String roleCode,
    required String priority,
  }) async {
    await _db.rpc('admin_update_unified_task', params: {
      'p_organization_id': organizationId,
      'p_task_id': taskId,
      'p_title': title,
      'p_description': description,
      'p_due_at': dueAt.toIso8601String(),
      'p_assigned_to': assignedTo,
      'p_branch_id': branchId,
      'p_role_code': roleCode,
      'p_priority': priority,
    });
  }

  Future<void> _updateSelectedEmployeeTasks(UnifiedTaskTableDraft draft) async {
    final organizationId = _organizationId;
    if (organizationId == null) return;
    final existingCount = _selectedEmployeeTasks.length;
    final addingRows = draft.rows.length > existingCount;
    final memberTaskIds = <String>[];
    for (var index = 0;
        index < _selectedEmployeeTasks.length && index < draft.rows.length;
        index++) {
      final task = _selectedEmployeeTasks[index];
      final row = draft.rows[index];
      final taskId = _text(task['id']);
      if (draft.reportMode == 'general' &&
          taskId.isNotEmpty &&
          !memberTaskIds.contains(taskId)) {
        memberTaskIds.add(taskId);
      }
      await _updateUnifiedTask(
        taskId: taskId,
        organizationId: organizationId,
        title: _dispatchTitle(row.task),
        description: _descriptionForRow(draft, row),
        dueAt: _dueForRow(
          row.appointmentDate.isEmpty ? draft.startDate : row.appointmentDate,
          row.time,
        ),
        assignedTo: draft.employeeUserId.isEmpty ? null : draft.employeeUserId,
        branchId: draft.branchId,
        roleCode: _roleCode(draft.role),
        priority: normalizeUnifiedTaskPriority(row.priority),
      );
      // عند إضافة صف جديد، يبقى تقرير كل مهمة سابقة ثابتًا. إعداد التقرير
      // المختار في المحرر يخص الصف الجديد فقط، أما عند تعديل جدول قائم دون
      // إضافة صفوف فنحدّث تقرير المهمة المحددة كما هو متوقع من زر (+).
      if (!addingRows && draft.reportMode != 'general') {
        await _updateTaskReportConfiguration(task['id'], draft, row);
      }
    }
    if (draft.rows.length > existingCount) {
      final newRows = draft.rows.skip(existingCount).toList();
      await _send(
        _copyDraftWithRows(
          draft,
          newRows,
          // لا نمرر مخططات المهام السابقة إلى مسار إنشاء المهمة الجديدة؛
          // حتى لا يحدث تطابق بالمفتاح أو إعادة استخدام نموذج قديم.
          reportSchemasByTask: {
            for (final row in newRows)
              if (draft.reportSchemasByTask.containsKey(unifiedTaskReportKey(row)))
                unifiedTaskReportKey(row):
                    draft.reportSchemasByTask[unifiedTaskReportKey(row)]!
                        .map((field) => <String, dynamic>{...field})
                        .toList(),
          },
          // تُنشأ الصفوف الجديدة بلا تقارير منفصلة، ثم يربطها تقرير واحد
          // بجميع الصفوف الموجودة في المجموعة.
          reportMode: draft.reportMode == 'general' ? 'none' : draft.reportMode,
        ),
      );
      if (draft.reportMode == 'general') {
        final userId = draft.employeeUserId;
        final roleCode = _roleCode(draft.role);
        for (final row in newRows) {
          final dispatchKey = _stableDispatchKey(
            organizationId: organizationId,
            userId: userId,
            branchId: draft.branchId ?? _defaultBranchId ?? '',
            roleCode: roleCode,
            startDate: draft.startDate,
            reportVersionId: '',
            row: row,
          );
          final taskId = await _dispatchTaskId(dispatchKey);
          if (taskId != null && !memberTaskIds.contains(taskId)) {
            memberTaskIds.add(taskId);
          }
        }
      }
    }
    if (draft.reportMode == 'general') {
      final userId = draft.employeeUserId.isNotEmpty
          ? draft.employeeUserId
          : _text(_selectedEmployeeTasks.first['assigned_to']);
      final roleCode = _roleCode(draft.role);
      if (userId.isEmpty || memberTaskIds.length != draft.rows.length) {
        throw Exception('consolidated_report_task_ids_missing');
      }
      await _createUnifiedGroupReport(
        draft: draft,
        organizationId: organizationId,
        userId: userId,
        branchId: draft.branchId ?? _defaultBranchId,
        roleCode: roleCode,
        sourceTaskIds: memberTaskIds,
      );
    }
    if (!mounted) return;
    setState(() {
      _editingTask = null;
      _selectedEmployeeTasks = const [];
      _hasUnsavedChanges = false;
    });
    await _loadOptions();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم تحديث جميع مهام الموظف داخل الجدول الموحد.'),
        ),
      );
    }
  }

  Future<void> _updateTaskReportConfiguration(
    dynamic taskId,
    UnifiedTaskTableDraft draft,
    UnifiedTaskRowData row,
  ) async {
    final organizationId = _organizationId;
    final id = taskId?.toString().trim() ?? '';
    if (organizationId == null || id.isEmpty) return;
    final schema = draft.reportSchemasByTask[unifiedTaskReportKey(row)] ??
        _automaticReportSchema(
          row,
          purpose: draft.purpose,
          instructions: draft.instructions,
          kpis: draft.kpis,
        );
    final mode = draft.reportMode == 'general' ? 'auto' : draft.reportMode;
    try {
      await _db.rpc('admin_update_unified_task_report', params: {
        'p_organization_id': organizationId,
        'p_task_id': id,
        'p_report_mode': mode,
        'p_report_template_id': draft.reportTemplateId,
        'p_report_version_id': draft.reportVersionId,
        'p_report_schema': schema,
      });
    } catch (error) {
      if (error.toString().contains('report_form_snapshot_immutable')) {
        throw Exception(
          'لا يمكن استبدال قالب تقرير مثبت على مهمة سابقة. لإرسال تقرير واحد يغطي كل مهام الموظف، اختر «تقرير موحّد واحد لكل مهام الموظف» ثم حدّد القالب في خانة «قالب التقرير الموحد من مصمم التقارير».',
        );
      }
      rethrow;
    }
  }

  UnifiedTaskTableDraft _copyDraftWithRows(
    UnifiedTaskTableDraft draft,
    List<UnifiedTaskRowData> rows, {
    String? reportMode,
    Map<String, List<Map<String, dynamic>>>? reportSchemasByTask,
  }) => UnifiedTaskTableDraft(
        employee: draft.employee,
        employeeUserId: draft.employeeUserId,
        role: draft.role,
        branch: draft.branch,
        branchId: draft.branchId,
        startDate: draft.startDate,
        purpose: draft.purpose,
        reportNotes: draft.reportNotes,
        rows: rows,
        responsibilities: draft.responsibilities,
        authorities: draft.authorities,
        instructions: draft.instructions,
        workType: draft.workType,
        workDays: draft.workDays,
        weeklyException: draft.weeklyException,
        firstPeriod: draft.firstPeriod,
        breakPeriod: draft.breakPeriod,
        secondPeriod: draft.secondPeriod,
        kpis: draft.kpis,
        reportSchemasByTask: reportSchemasByTask ?? draft.reportSchemasByTask,
        reportTemplateId: draft.reportTemplateId,
        reportVersionId: draft.reportVersionId,
        reportMode: reportMode ?? draft.reportMode,
        reportRequired: draft.reportRequired,
        priority: draft.priority,
      );

  String _descriptionForRow(
          UnifiedTaskTableDraft draft, UnifiedTaskRowData row) =>
      [
        'الجدول الموحد الرسمي: ${draft.role}',
        'صف الجدول: ${row.time.isEmpty ? 'غير محدد' : row.time} | ${row.task} | ${row.output.isEmpty ? '—' : row.output}',
        if (row.extras.isNotEmpty)
          'الأعمدة الإضافية: ${row.extras.entries.map((entry) => '${entry.key}: ${entry.value.isEmpty ? '—' : entry.value}').join(' · ')}',
        'المسمى الوظيفي: ${draft.role}',
        'موعد المهمة: ${row.appointmentDate.isEmpty ? draft.startDate : row.appointmentDate}',
        'الأولوية: ${row.priority}',
        if (draft.branch.isNotEmpty) 'الفرع: ${draft.branch}',
        if (draft.startDate.isNotEmpty) 'تاريخ بدء التطبيق: ${draft.startDate}',
        'ساعات الدوام: ${draft.workType} · ${draft.workDays} · الفترة الأولى: ${draft.firstPeriod.isEmpty ? '—' : draft.firstPeriod} · الاستراحة: ${draft.breakPeriod.isEmpty ? '—' : draft.breakPeriod} · الفترة الثانية: ${draft.secondPeriod.isEmpty ? '—' : draft.secondPeriod} · الاستثناء الأسبوعي: ${draft.weeklyException}',
        if (draft.purpose.isNotEmpty) 'الهدف من الوظيفة: ${draft.purpose}',
        if (draft.reportNotes.isNotEmpty)
          'ملاحظات وتعليمات إضافية: ${draft.reportNotes}',
        if (draft.responsibilities.isNotEmpty)
          'المسؤوليات: ${draft.responsibilities.join('، ')}',
        if (draft.authorities.isNotEmpty)
          'الصلاحيات: ${draft.authorities.join('، ')}',
        if (draft.instructions.isNotEmpty)
          'التعليمات: ${draft.instructions.join('، ')}',
        if (draft.kpis.isNotEmpty) 'مؤشرات الأداء: ${draft.kpis.join('؛ ')}',
      ].join('\n');

  Widget _previousUnifiedTasksTable() {
    if (widget.employeeUserId == null || widget.employeeUserId!.trim().isEmpty) {
      return const SizedBox.shrink();
    }
    final previousTasks = _selectedEmployeeTasks;
    if (previousTasks.isEmpty) return const SizedBox.shrink();
    final rows = <DataRow>[];
    for (final task in previousTasks) {
      final description = _text(task['description']);
      final matches = RegExp(
        r'^صف الجدول:\s*(.*?)\s*\|\s*(.*?)\s*\|\s*(.*?)\s*$',
        multiLine: true,
      ).allMatches(description);
      final taskRows = matches.isEmpty
          ? [
              [
                _lineValue(description, 'الوقت المحدد'),
                _text(task['title'], 'مهمة'),
              ],
            ]
          : matches
              .map((match) => [
                    match.group(1)?.trim() ?? '',
                    match.group(2)?.trim() ?? '',
                  ])
              .toList();
          for (final row in taskRows) {
            rows.add(
              DataRow(
                cells: [
                  DataCell(
                    IconButton(
                      tooltip: 'تعديل هذه المهمة',
                      icon: const Icon(Icons.edit_outlined, color: Color(0xFF0B588A)),
                      onPressed: () {
                        if (!mounted) return;
                        setState(() => _editingTask = task);
                      },
                    ),
                  ),
                  DataCell(Text(
                    uiStatusLabel(_text(task['status'], 'new')),
                    textAlign: TextAlign.right,
              )),
              DataCell(Text(
                _branchName(_text(task['branch_id'])).isEmpty
                    ? '—'
                    : _branchName(_text(task['branch_id'])),
                textAlign: TextAlign.right,
              )),
              DataCell(Text(
                _employeeName(_text(task['assigned_to'])).isEmpty
                    ? 'مهام مشتركة'
                    : _employeeName(_text(task['assigned_to'])),
                textAlign: TextAlign.right,
              )),
              DataCell(Text(row[1].isEmpty ? '—' : row[1], textAlign: TextAlign.right)),
              DataCell(Text(row[0].isEmpty ? '—' : row[0], textAlign: TextAlign.right)),
            ],
          ),
        );
      }
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: const Color(0xFFF8FBFA),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFD8E4E0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'المهام السابقة في الجدول الموحد',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontWeight: FontWeight.w900,
                color: Color(0xFF0B3458),
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'تم العثور على ${rows.length} صف سابق. يمكن إنشاء مهمة جديدة دون حذف هذه البيانات.',
              textAlign: TextAlign.right,
              style: const TextStyle(color: Colors.black54, fontSize: 12),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowColor: WidgetStatePropertyAll(Color(0xFFEAF1EF)),
                columns: const [
                  DataColumn(label: Text('إجراء')),
                  DataColumn(label: Text('الحالة')),
                  DataColumn(label: Text('الفرع')),
                  DataColumn(label: Text('الموظف')),
                  DataColumn(label: Text('المهمة')),
                  DataColumn(label: Text('وقت التنفيذ')),
                ],
                rows: rows,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _updateExistingTask(UnifiedTaskTableDraft draft) async {
    final task = _editingTask;
    final organizationId = _organizationId;
    if (task == null || organizationId == null) return;
    final row = draft.rows.isEmpty
        ? const UnifiedTaskRowData(time: '', task: 'مهمة', output: '')
        : draft.rows.first;
    await _updateUnifiedTask(
      taskId: '${task['id']}',
      organizationId: organizationId,
      title: 'الجدول الموحد - ${draft.role} · ${row.task}',
      description: _descriptionForRow(draft, row),
      dueAt: _dueForRow(
        row.appointmentDate.isEmpty ? draft.startDate : row.appointmentDate,
        row.time,
      ),
      assignedTo: draft.employeeUserId.isEmpty ? null : draft.employeeUserId,
      branchId: draft.branchId,
      roleCode: _roleCode(draft.role),
      priority: normalizeUnifiedTaskPriority(row.priority),
    );
    await _updateTaskReportConfiguration(task['id'], draft, row);
    if (!mounted) return;
    setState(() {
      _editingTask = null;
      _hasUnsavedChanges = false;
    });
    await _loadOptions();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('تم تحديث المهمة داخل الجدول الموحد بنجاح.',
                textAlign: TextAlign.right)),
      );
    }
  }

  String _stableDispatchKey({
    required String organizationId,
    required String userId,
    required String branchId,
    required String roleCode,
    required String startDate,
    required String reportVersionId,
    required UnifiedTaskRowData row,
  }) {
    final canonical = [
      organizationId,
      userId,
      branchId,
      roleCode,
      startDate,
      reportVersionId,
      row.appointmentDate,
      row.priority,
      _timeSlot(row.time),
      row.task.trim(),
      row.output.trim(),
      ...row.extras.entries.map((entry) => '${entry.key}=${entry.value}'),
    ].join('|');
    // Stable FNV-1a hash: no package or platform-specific hashCode is used.
    var hash = 2166136261;
    for (final byte in utf8.encode(canonical)) {
      hash ^= byte;
      hash = (hash * 16777619) & 0xFFFFFFFF;
    }
    return 'unified:$organizationId:${hash.toRadixString(16).padLeft(8, '0')}';
  }

  String _dispatchTitle(String task) {
    const maxLength = 200;
    final cleanTask = task.trim();
    final taskRunes = cleanTask.runes.toList();
    if (taskRunes.length <= maxLength) return cleanTask;
    return '${String.fromCharCodes(taskRunes.take(maxLength - 1))}…';
  }

  Future<String?> _dispatchTaskId(String key) async {
    final rows = await _db
        .from('tasks')
        .select('id')
        .eq('organization_id', _organizationId!)
        .eq('idempotency_key', key)
        .isFilter('deleted_at', null)
        .limit(1);
    if (rows.isEmpty) return null;
    return '${rows.first['id']}';
  }

  Future<String?> _legacyDispatchTaskId({
    required String organizationId,
    required String userId,
    required DateTime due,
    required UnifiedTaskRowData row,
  }) async {
    final rowText =
        'صف الجدول: ${row.time.isEmpty ? 'غير محدد' : row.time} | ${row.task.trim()} | ${row.output.isEmpty ? '—' : row.output.trim()}';
    final candidates = await _db
        .from('tasks')
        .select('id,description')
        .eq('organization_id', organizationId)
        .eq('assigned_to', userId)
        .isFilter('deleted_at', null)
        .gte('due_at', due.subtract(const Duration(minutes: 1)).toIso8601String())
        .lte('due_at', due.add(const Duration(minutes: 1)).toIso8601String())
        .limit(50);
    for (final candidate in candidates as List) {
      final description = '${candidate['description'] ?? ''}';
      if (description.contains(rowText)) {
        final id = candidate['id']?.toString().trim() ?? '';
        if (id.isNotEmpty) return id;
      }
    }
    return null;
  }

  DateTime _dueForRow(String startDate, String time) {
    final date = DateTime.tryParse(startDate) ?? DateTime.now();
    final match = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(_timeSlot(time));
    final hour = int.tryParse(match?.group(1) ?? '') ?? 0;
    final minute = int.tryParse(match?.group(2) ?? '') ?? 0;
    return DateTime(date.year, date.month, date.day, hour, minute).toUtc();
  }

  DateTime? _parseUnifiedDate(String value) {
    final normalized = value.trim().replaceAll('/', '-');
    if (normalized.isEmpty) return null;
    final parsed = DateTime.tryParse(normalized);
    if (parsed != null) return parsed;
    final parts = normalized.split('-');
    if (parts.length != 3) return null;
    final numbers = parts.map((part) => int.tryParse(part.trim())).toList();
    if (numbers.any((part) => part == null)) return null;
    final first = numbers[0]!;
    final second = numbers[1]!;
    final third = numbers[2]!;
    final year = first > 31 ? first : third;
    final month = second;
    final day = first > 31 ? third : first;
    if (year < 2000 || month < 1 || month > 12 || day < 1 || day > 31) {
      return null;
    }
    final result = DateTime(year, month, day);
    return result.year == year && result.month == month && result.day == day
        ? result
        : null;
  }

  String? _validateDraftForSend(UnifiedTaskTableDraft draft) {
    if (draft.rows.isEmpty) return 'أضف مهمة واحدة على الأقل قبل الإرسال.';
    if (draft.role.trim().isEmpty) return 'حدد المسمى الوظيفي قبل الإرسال.';
    for (var index = 0; index < draft.rows.length; index++) {
      final row = draft.rows[index];
      final rowNumber = index + 1;
      if (row.task.trim().length < 2) {
        return 'الصف $rowNumber: اكتب عنوان المهمة قبل الإرسال.';
      }
      final dateText = row.appointmentDate.trim().isEmpty
          ? draft.startDate.trim()
          : row.appointmentDate.trim();
      if (_parseUnifiedDate(dateText) == null) {
        return 'الصف $rowNumber (${row.task.trim()}): حدد تاريخ الموعد بصيغة سنة-شهر-يوم.';
      }
      final timeText = row.time.trim();
      if (timeText.isNotEmpty &&
          !RegExp(r'^\d{1,2}:\d{2}').hasMatch(_timeSlot(timeText))) {
        return 'الصف $rowNumber (${row.task.trim()}): تنسيق الوقت غير صحيح.';
      }
    }
    return null;
  }

  String _timeSlot(String value) {
    final match = RegExp(r'(\d{1,2}:\d{2})').firstMatch(value.trim());
    return match?.group(1) ?? value.trim().toLowerCase();
  }

  bool _hasKeyword(String text, List<String> words) => words.any(text.contains);

  String _fieldKey(String value) {
    final normalized = value
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return normalized.isEmpty ? 'custom_field' : 'custom_$normalized';
  }

  List<Map<String, dynamic>> _automaticReportSchema(
    UnifiedTaskRowData row, {
    String purpose = '',
    List<String> instructions = const [],
    List<String> kpis = const [],
  }) {
    final text = [
      row.task,
      row.output,
      ...row.extras.entries.map((entry) => '${entry.key} ${entry.value}'),
      purpose,
      ...instructions,
      ...kpis,
    ].join(' ').toLowerCase();
    final fields = <Map<String, dynamic>>[];
    final keys = <String>{};
    final semanticKeys = <String>{};

    String semanticFieldKey(String key, String label) {
      const families = <String, String>{
        'action_taken': 'action',
        'corrective_action': 'action',
        'administrative_action': 'action',
        'next_action': 'next_action',
        'findings': 'findings',
        'issue_description': 'issue',
        'actual_result': 'result',
        'execution_status': 'status',
        'collection_status': 'account_status',
        'customer_account_status': 'account_status',
        'contact_result': 'customer_contact',
        'customer_contact_summary': 'customer_contact',
      };
      final normalizedLabel = label
          .replaceAll(RegExp(r'[\sـ]+'), '')
          .replaceAll('وال', 'ال')
          .trim();
      return families[key] ?? normalizedLabel;
    }

    void add(
      String key,
      String label,
      String type, {
      bool required = false,
      List<String> options = const [],
      Map<String, dynamic>? config,
    }) {
      final semanticKey = semanticFieldKey(key, label);
      if (keys.add(key) && semanticKeys.add(semanticKey)) {
        fields.add({
          'key': key,
          'label': label,
          'type': type,
          'required': required,
          if (options.isNotEmpty) 'options': options,
          if (config != null) 'config': config,
        });
      }
    }

    add('actual_result', 'النتيجة الفعلية', 'textarea', required: true);
    add('execution_status', 'حالة التنفيذ', 'select',
        required: true, options: ['مكتملة', 'مكتملة جزئيًا', 'تعذر التنفيذ']);

    if (_hasKeyword(text, ['مخزون', 'كمية', 'مستودع', 'صنف', 'أصناف'])) {
      add('system_quantity', 'الكمية في النظام', 'number', required: true);
      add('actual_quantity', 'الكمية الفعلية', 'number', required: true);
      add('quantity_difference', 'الفرق', 'calculated',
          config: const {'formula': '{actual_quantity} - {system_quantity}'});
      add('stock_condition', 'حالة المخزون', 'select',
          required: true, options: ['مطابق', 'يوجد فرق', 'تالف', 'غير متوفر']);
    }
    if (_hasKeyword(text, ['مبيعات', 'بيع', 'فاتورة', 'فواتير', 'إيراد'])) {
      add('sales_total', 'إجمالي المبيعات', 'number', required: true);
      add('invoice_count', 'عدد الفواتير', 'number', required: true);
      add('returns_total', 'قيمة المرتجعات', 'number');
      add('average_invoice', 'متوسط قيمة الفاتورة', 'calculated',
          config: const {'formula': '{sales_total} / {invoice_count}'});
      add('sales_evidence', 'كشف أو صورة المبيعات', 'attachment');
    }
    final isEmployeePresenceTask =
        _hasKeyword(text, ['حضور', 'انصراف', 'دوام', 'تأخير', 'غياب']) ||
        (_hasKeyword(text, ['موظف', 'موظفين', 'عامل', 'عمال']) &&
            _hasKeyword(text, ['موجود', 'موجودين', 'متواجد', 'متواجدين', 'تواجد', 'حاضر', 'حاضرين', 'غائب', 'غياب']));
    if (isEmployeePresenceTask) {
      add('attendance_time', 'وقت الحضور', 'text', required: true);
      add('departure_time', 'وقت الانصراف', 'text');
      add('attendance_status', 'حالة الحضور', 'select',
          required: true, options: ['حاضر', 'متأخر', 'غائب', 'خروج مبكر']);
      if (_hasKeyword(text, ['موظف', 'موظفين', 'عامل', 'عمال'])) {
        add('present_employee_count', 'عدد الموظفين الحاضرين', 'number', required: true);
        add('absent_employee_names', 'أسماء الموظفين الغائبين', 'textarea');
        add('presence_verification', 'إثبات التواجد', 'attachment');
      }
      add('delay_reason', 'سبب التأخير', 'textarea');
      add('attendance_evidence', 'إثبات الحضور', 'attachment');
    }
    if (_hasKeyword(text, ['صيانة', 'إصلاح', 'عطل'])) {
      add('issue_description', 'وصف العطل', 'textarea', required: true);
      add('issue_cause', 'سبب العطل', 'text');
      add('action_taken', 'الإجراء المتخذ', 'textarea', required: true);
      add('parts_used', 'قطع الغيار المستخدمة', 'textarea');
      add('repair_cost', 'تكلفة الإصلاح', 'money');
      add('repair_status', 'حالة الإصلاح', 'select',
          required: true,
          options: ['تم الإصلاح', 'يحتاج متابعة', 'لم يتم الإصلاح']);
      add('before_repair', 'صورة قبل الإصلاح', 'attachment');
      add('after_repair', 'صورة بعد الإصلاح', 'attachment');
    }
    if (_hasKeyword(text, ['فحص', 'تفتيش', 'مراجعة', 'تدقيق', 'مطابقة'])) {
      add('inspection_result', 'نتيجة الفحص', 'select',
          required: true, options: ['سليم', 'يحتاج معالجة', 'غير مطابق']);
      add('checklist_completed', 'تم تنفيذ قائمة الفحص', 'checkbox',
          required: true);
      add('compliance_percent', 'درجة الالتزام', 'percentage');
      add('findings', 'الملاحظات والنتائج', 'textarea');
      add('corrective_action', 'الإجراء التصحيحي', 'textarea');
      add('evidence', 'مرفق الإثبات', 'attachment');
    }
    if (_hasKeyword(text, ['تنظيف', 'ترتيب', 'تجهيز', 'إنجاز'])) {
      add('completion_percent', 'نسبة الإنجاز', 'percentage', required: true);
      add('work_checklist', 'تم تنفيذ الأعمال المطلوبة', 'checkbox',
          required: true);
      add('place_status', 'حالة المكان', 'select',
          required: true, options: ['جاهز', 'جاهز جزئيًا', 'غير جاهز']);
      add('before_work', 'صورة قبل التنفيذ', 'attachment');
      add('completion_evidence', 'صورة الإنجاز', 'attachment');
    }
    final hasCustomerContext = _hasKeyword(text, [
      'عملاء',
      'عميل',
      'تحصيل',
      'المستحق',
      'مستحقات',
      'اتصال',
      'اتصالات',
      'متابعة',
    ]);
    final hasAccountOrMoneyContext = _hasKeyword(text, [
      'حسابات',
      'حساب',
      'فلوس',
      'أموال',
      'اموال',
    ]);
    final isCustomerCollectionTask = hasCustomerContext ||
        (hasAccountOrMoneyContext && _hasKeyword(text, ['عملاء', 'عميل']));
    if (isCustomerCollectionTask) {
      // كلمات مثل «حسابات» و«فلوس» و«عملاء» تصف سياقًا واحدًا هنا؛
      // لا ننشئ نموذج حسابات كاملًا فوق نموذج متابعة العملاء.
      add('customer_account_status', 'حالة الحساب والتحصيل', 'select',
          required: true,
          options: [
            'تم التحصيل',
            'تحصيل جزئي',
            'لم يتم التحصيل',
            'وعد بالسداد',
            'تعذر التواصل',
            'لا توجد مستحقات'
          ]);
      add('customer_contact_summary', 'ملخص التواصل مع العميل', 'textarea', required: true);
      add('collection_amount', 'المبلغ المحصل أو المتبقي', 'money');
    }
    // A general accounting purpose must not turn a customer-follow-up task
    // into a generic accounting transaction form.
    if (!isCustomerCollectionTask &&
        _hasKeyword(text,
            ['محاسبة', 'حساب', 'مصروف', 'قبض', 'صرف', 'تحويل', 'تسوية'])) {
      add('financial_amount', 'المبلغ', 'money', required: true);
      add('transaction_type', 'نوع العملية', 'select',
          required: true, options: ['قبض', 'صرف', 'تسوية', 'تحويل']);
      add('document_number', 'رقم المستند', 'text');
      add('account_party', 'الحساب أو الجهة', 'text');
      add('reconciliation_status', 'حالة المطابقة', 'select',
          required: true, options: ['مطابق', 'غير مطابق', 'يحتاج مراجعة']);
      add('financial_document', 'صورة المستند المالي', 'attachment');
      add('accountant_notes', 'ملاحظات المحاسب', 'textarea');
    }
    if (_hasKeyword(text, ['خطاب', 'معاملة', 'طلب', 'اعتماد', 'إجراء إداري'])) {
      add('transaction_number', 'رقم المعاملة', 'text');
      add('responsible_entity', 'الجهة المعنية', 'text');
      add('administrative_status', 'حالة المعاملة', 'select',
          required: true,
          options: ['جديدة', 'قيد المتابعة', 'مكتملة', 'متوقفة']);
      add('administrative_action', 'الإجراء المتخذ', 'textarea');
      add('next_action_date', 'تاريخ الإجراء التالي', 'date');
      add('administrative_attachments', 'مرفقات المعاملة', 'attachment');
    }
    if (_hasKeyword(text, ['تقييم', 'جودة', 'رضا', 'أداء'])) {
      add('quality_rating', 'التقييم', 'rating', required: true);
      add('quality_notes', 'ملاحظات الجودة', 'textarea');
    }
    var extraIndex = 0;
    for (final entry in row.extras.entries) {
      final label = entry.key.trim();
      if (label.isNotEmpty) {
        add('${_fieldKey(label)}_$extraIndex', label, 'text');
        extraIndex++;
      }
    }
    add('execution_date', 'تاريخ التنفيذ', 'date', required: true);
    add('notes', 'ملاحظات الموظف', 'textarea');
    final uniqueFields = <Map<String, dynamic>>[];
    final seenLabels = <String>{};
    for (final field in fields) {
      final label = '${field['label'] ?? ''}'
          .replaceAll(RegExp(r'[\sـ]+'), '')
          .trim();
      final key = '${field['key'] ?? ''}';
      if (seenLabels.add(label) || key == 'execution_date' || key == 'notes') {
        uniqueFields.add(field);
      }
    }
    // النموذج التلقائي مختصر عمدًا: ستة حقول كحد أعلى. يمكن للمستخدم
    // إضافة أو حذف أو تعديل الحقول يدويًا من نافذة معاينة التقرير.
    const maxAutomaticFields = 6;
    if (uniqueFields.length <= maxAutomaticFields) return uniqueFields;
    final tail = uniqueFields
        .where((field) => field['key'] == 'execution_date' || field['key'] == 'notes')
        .toList();
    final head = uniqueFields
        .where((field) => field['key'] != 'execution_date' && field['key'] != 'notes')
        .take(maxAutomaticFields - (tail.length > maxAutomaticFields ? maxAutomaticFields : tail.length))
        .toList();
    return [...head, ...tail.take(maxAutomaticFields - head.length)];
  }

  List<Map<String, dynamic>> _generalReportSchema() => [
        {
          'key': 'execution_status',
          'label': 'حالة التنفيذ',
          'type': 'select',
          'required': true,
          'options': ['مكتملة', 'قيد التنفيذ', 'مكتملة جزئيًا', 'تعذر التنفيذ'],
        },
        {
          'key': 'all_tasks_results',
          'label': 'نتائج تنفيذ جميع المهام',
          'type': 'textarea',
          'required': true,
        },
        {
          'key': 'actual_result',
          'label': 'النتيجة الفعلية',
          'type': 'textarea',
          'required': true,
        },
        {
          'key': 'notes',
          'label': 'ملاحظات مختصرة',
          'type': 'textarea',
          'required': false,
        },
        {
          'key': 'attachments',
          'label': 'المرفقات',
          'type': 'attachment',
          'required': false,
        },
      ];

  Future<Map<String, dynamic>> _createUnifiedTask({
    required Map<String, dynamic> commonParams,
    required String dispatchKey,
    required bool reportRequired,
    required List<Map<String, dynamic>> reportSchema,
    required String? reportTemplateId,
    required String? reportVersionId,
  }) async {
    final params = <String, dynamic>{
      ...commonParams,
      'p_report_template_id': reportRequired ? reportTemplateId : null,
      'p_report_version_id': reportRequired ? reportVersionId : null,
      'p_report_required': reportRequired,
      'p_idempotency_key': dispatchKey,
    };
    if (reportRequired) params['p_report_schema'] = reportSchema;
    final raw = await _db.rpc('create_task_with_report_form', params: params);
    if (raw is! Map) throw Exception('task_creation_invalid_response');
    final result = Map<String, dynamic>.from(raw);
    if ('${result['id'] ?? ''}'.trim().isEmpty) {
      throw Exception('task_creation_missing_id');
    }
    return result;
  }

  Future<String> _createUnifiedGroupReport({
    required UnifiedTaskTableDraft draft,
    required String organizationId,
    required String userId,
    required String? branchId,
    required String roleCode,
    required List<String> sourceTaskIds,
  }) async {
    if (sourceTaskIds.isEmpty) {
      throw Exception('consolidated_report_tasks_required');
    }
    final summary = draft.rows.asMap().entries.map((entry) {
      final row = entry.value;
      final date = row.appointmentDate.isEmpty ? draft.startDate : row.appointmentDate;
      return '${entry.key + 1}. ${row.task} | الموعد: $date | الوقت: ${row.time.isEmpty ? 'غير محدد' : row.time} | المخرج: ${row.output.isEmpty ? '—' : row.output}';
    }).join('\n');
    final dueDates = draft.rows
        .map((row) => _dueForRow(
              row.appointmentDate.isEmpty ? draft.startDate : row.appointmentDate,
              row.time,
            ))
        .toList();
    final dueAt = dueDates.reduce((a, b) => a.isAfter(b) ? a : b);
    final idempotencyKey = 'unified-report:$organizationId:$userId:${sourceTaskIds.first}';
    final raw = await _db.rpc('create_unified_table_group_report', params: {
      'p_idempotency_key': idempotencyKey,
      'p_organization_id': organizationId,
      'p_title': _dispatchTitle('التقرير الموحد لمهام ${draft.role}'),
      'p_description': [
        'تقرير واحد موحد يغطي جميع مهام الجدول للموظف.',
        'المهام المشمولة في التقرير:\n$summary',
        if (draft.reportNotes.trim().isNotEmpty)
          'تعليمات التقرير: ${draft.reportNotes.trim()}',
      ].join('\n\n'),
      'p_due_at': dueAt.toIso8601String(),
      'p_priority': normalizeUnifiedTaskPriority(draft.rows.first.priority),
      'p_branch_id': branchId,
      'p_role_code': roleCode,
      'p_assigned_to': userId,
      'p_source_task_ids': sourceTaskIds,
      'p_report_template_id': draft.reportTemplateId,
      'p_report_version_id': draft.reportVersionId,
      'p_report_schema': _generalReportSchema(),
    });
    final reportTaskId = raw?.toString().trim() ?? '';
    if (reportTaskId.isEmpty) {
      throw Exception('consolidated_report_creation_failed');
    }
    return reportTaskId;
  }

  Future<void> _send(UnifiedTaskTableDraft draft) async {
    final organizationId = _organizationId;
    if (organizationId == null || organizationId.isEmpty) {
      throw Exception('تعذر تحديد المؤسسة المرتبطة بالحساب.');
    }
    final validationError = _validateDraftForSend(draft);
    if (validationError != null) {
      throw Exception(validationError);
    }
    final members = (await _db
            .from('organization_memberships')
            .select('user_id,display_name')
            .eq('organization_id', organizationId)
            .eq('is_active', true)
            .limit(500) as List)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    final selected = draft.employeeUserId.isEmpty
        ? members
        : members
            .where((row) => row['user_id']?.toString() == draft.employeeUserId)
            .toList();
    if (selected.isEmpty) throw Exception('لم يتم العثور على الموظف المحدد.');
    const roleMap = <String, String>{
      'صاحب المؤسسة': 'owner',
      'المدير التنفيذي': 'admin_followup',
      'المحاسب': 'accountant',
      'أمين المخزن': 'warehouse_keeper',
      'أمين مخزن': 'warehouse_keeper',
      'عمال التحميل': 'warehouse_worker',
      'عامل تحميل': 'warehouse_worker',
    };
    final roleCode = roleMap[draft.role.trim()] ?? draft.role.trim();
    const validRoles = {
      'owner',
      'admin_followup',
      'accountant',
      'warehouse_keeper',
      'warehouse_worker',
    };
    if (!validRoles.contains(roleCode)) {
      throw Exception('المسمى الوظيفي غير معروف.');
    }
    final branchId = draft.branchId ?? _defaultBranchId;
    var skippedDuplicateCount = 0;
    var sentCount = 0;
    final failedRows = <String>[];
    for (final member in selected) {
      final userId = member['user_id']?.toString();
      if (userId == null || userId.isEmpty) continue;
      final memberTaskIds = <String>[];
      final memberFailureCount = failedRows.length;
      for (final rowEntry in draft.rows.asMap().entries) {
        final rowIndex = rowEntry.key;
        final row = rowEntry.value;
        try {
        final due = _dueForRow(
          row.appointmentDate.isEmpty ? draft.startDate : row.appointmentDate,
          row.time,
        );
        final dispatchKey = _stableDispatchKey(
          organizationId: organizationId,
          userId: userId,
          branchId: branchId ?? '',
          roleCode: roleCode,
          startDate: draft.startDate,
          reportVersionId: draft.reportMode == 'general' ||
                  draft.reportMode == 'none'
              ? ''
              : draft.reportVersionId ?? '',
          row: row,
        );
        final existingTaskId = await _dispatchTaskId(dispatchKey);
        final legacyTaskId = existingTaskId == null
            ? await _legacyDispatchTaskId(
                organizationId: organizationId,
                userId: userId,
                due: due,
                row: row,
              )
            : null;
        if (_successfulDispatches.contains(dispatchKey) ||
            existingTaskId != null ||
            legacyTaskId != null) {
          _successfulDispatches.add(dispatchKey);
          final taskId = existingTaskId ?? legacyTaskId;
          if (draft.reportMode == 'general' &&
              taskId != null &&
              !memberTaskIds.contains(taskId)) {
            memberTaskIds.add(taskId);
          }
          skippedDuplicateCount++;
          continue;
        }
        final description = [
          'الجدول الموحد الرسمي: ${draft.role}',
          'صف الجدول: ${row.time.isEmpty ? 'غير محدد' : row.time} | ${row.task} | ${row.output.isEmpty ? '—' : row.output}',
          if (row.extras.isNotEmpty)
            'الأعمدة الإضافية: ${row.extras.entries.map((entry) => '${entry.key}: ${entry.value.isEmpty ? '—' : entry.value}').join(' · ')}',
          'المسمى الوظيفي: ${draft.role}',
      'موعد المهمة: ${row.appointmentDate.isEmpty ? draft.startDate : row.appointmentDate}',
          'الأولوية: ${row.priority}',
          if (draft.branch.isNotEmpty) 'الفرع: ${draft.branch}',
          if (draft.startDate.isNotEmpty)
            'تاريخ بدء التطبيق: ${draft.startDate}',
          'ساعات الدوام: ${draft.workType} · ${draft.workDays} · الفترة الأولى: ${draft.firstPeriod.isEmpty ? '—' : draft.firstPeriod} · الاستراحة: ${draft.breakPeriod.isEmpty ? '—' : draft.breakPeriod} · الفترة الثانية: ${draft.secondPeriod.isEmpty ? '—' : draft.secondPeriod} · الاستثناء الأسبوعي: ${draft.weeklyException}',
          if (draft.purpose.isNotEmpty) 'الهدف من الوظيفة: ${draft.purpose}',
          if (draft.reportNotes.isNotEmpty)
            'ملاحظات وتعليمات إضافية: ${draft.reportNotes}',
          if (draft.responsibilities.isNotEmpty)
            'المسؤوليات: ${draft.responsibilities.join('، ')}',
          if (draft.authorities.isNotEmpty)
            'الصلاحيات: ${draft.authorities.join('، ')}',
          if (draft.instructions.isNotEmpty)
            'التعليمات: ${draft.instructions.join('، ')}',
          if (draft.kpis.isNotEmpty) 'مؤشرات الأداء: ${draft.kpis.join('؛ ')}',
        ].join('\n');
        final reportSchema = draft.reportMode == 'general'
            ? const <Map<String, dynamic>>[]
            : (draft.reportSchemasByTask[unifiedTaskReportKey(row)] ??
                _automaticReportSchema(
                  row,
                  purpose: draft.purpose,
                  instructions: draft.instructions,
                  kpis: draft.kpis,
                ));
        final reportRequired = draft.reportMode == 'general'
            ? false
            : draft.reportRequired;
        final commonParams = <String, dynamic>{
          'p_organization_id': organizationId,
          'p_title': _dispatchTitle(row.task),
          'p_description': description,
          'p_due_at': due.toIso8601String(),
          'p_priority': normalizeUnifiedTaskPriority(row.priority),
          'p_branch_id': branchId,
          'p_role_code': roleCode,
          // يحتفظ RPC بالمعامل للتوافق، لكنه لا يعتمد على tasks.template_id المحذوف.
          // report_form_templates ليست task_templates؛ يمر قالب التقرير
          // عبر p_report_template_id فقط عند إنشاء نموذج المهمة.
          'p_template_id': null,
          'p_assigned_to': userId,
        };
        final createdTask = await _createUnifiedTask(
          commonParams: commonParams,
          dispatchKey: dispatchKey,
          reportRequired: reportRequired,
          reportSchema: reportSchema,
          reportTemplateId: draft.reportTemplateId,
          reportVersionId: draft.reportVersionId,
        );
        final createdTaskId = '${createdTask['id'] ?? ''}'.trim();
        if (draft.reportMode == 'general' &&
            createdTaskId.isNotEmpty &&
            !memberTaskIds.contains(createdTaskId)) {
          memberTaskIds.add(createdTaskId);
        }
        _successfulDispatches.add(dispatchKey);
        sentCount++;
        } catch (error) {
          failedRows.add('المهمة ${rowIndex + 1} (${row.task.trim()}): ${_dispatchErrorMessage(error)}');
          continue;
        }
      }
      if (draft.reportMode == 'general' &&
          failedRows.length == memberFailureCount) {
        try {
          if (memberTaskIds.length != draft.rows.length) {
            throw Exception('consolidated_report_task_ids_missing');
          }
          await _createUnifiedGroupReport(
            draft: draft,
            organizationId: organizationId,
            userId: userId,
            branchId: branchId,
            roleCode: roleCode,
            sourceTaskIds: memberTaskIds,
          );
        } catch (error) {
          failedRows.add(
            'التقرير الموحد للموظف ${member['display_name'] ?? draft.employee}: ${_dispatchErrorMessage(error)}',
          );
        }
      }
    }
    if (mounted && failedRows.isEmpty) setState(() => _hasUnsavedChanges = false);
    if (skippedDuplicateCount > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'تم تجاهل $skippedDuplicateCount مهمة لأنها أُرسلت سابقًا بنفس البيانات.',
                textAlign: TextAlign.right)),
      );
    }
    if (failedRows.isNotEmpty) {
      final details = failedRows.take(6).join('\n');
      final more = failedRows.length > 6 ? '\nو${failedRows.length - 6} مهام أخرى.' : '';
      throw Exception('تم إرسال $sentCount مهمة، وتعذر إرسال ${failedRows.length} مهمة:\n$details$more');
    }
  }

  String _dispatchErrorMessage(Object error) {
    final text = error.toString().replaceFirst('Exception: ', '');
    if (text.contains('report_form_version_requires_approval')) {
      return 'نسخة القالب المحددة لم تعد منشورة ومعتمدة؛ أعد اختيار نسخة معتمدة من مصمم التقارير.';
    }
    if (text.contains('report_template_role_mismatch')) {
      return 'القالب المحدد مخصص لمسمى وظيفي مختلف عن المسمى المختار.';
    }
    if (text.contains('report_form_template_not_found')) {
      return 'قالب التقرير المحدد غير متاح لهذه المؤسسة؛ أعد اختيار قالب منشور.';
    }
    if (text.contains('report_form_fields_required')) {
      return 'نسخة القالب المحددة لا تحتوي على حقول تقرير؛ أضف الحقول وانشر نسخة معتمدة.';
    }
    if (text.contains('report_form_snapshot_immutable')) {
      return 'لا يمكن استبدال قالب تقرير مثبت على مهمة سابقة. لاختيار تقرير واحد للجميع استخدم وضع «تقرير موحّد واحد لكل مهام الموظف».';
    }
    if (text.contains('consolidated_report_task_has_report')) {
      return 'لا يمكن جمع هذه المهام لأن أحدها لديه تقرير مرسل بالفعل.';
    }
    if (text.contains('consolidated_report_partial_group_exists')) {
      return 'بعض المهام مرتبطة بتقرير موحد سابق؛ لم يُنشأ تقرير مكرر.';
    }
    if (text.contains('consolidated_report') ||
        text.contains('unified_table_group_report')) {
      return 'تعذر إنشاء التقرير الموحد وربطه بجميع مهام الموظف.';
    }
    if (text.contains('task_title_or_due_date_invalid')) {
      return 'العنوان أو الموعد غير صالح';
    }
    if (text.contains('no_employee_for_role')) {
      return 'الموظف غير مرتبط بهذا المسمى الوظيفي';
    }
    if (text.contains('invalid_task_priority')) {
      return 'الأولوية غير صالحة';
    }
    return userErrorMessage(error, fallback: 'تعذر إرسال المهام. تحقق من البيانات والصلاحيات ثم حاول مرة أخرى.');
  }

  Future<bool> _confirmDiscardChanges() async {
    if (!_hasUnsavedChanges || !mounted) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تغييرات غير محفوظة', textAlign: TextAlign.right),
        content: const Text('لديك تغييرات غير محفوظة، هل تريد الخروج؟',
            textAlign: TextAlign.right),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('البقاء')),
          FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('الخروج وفقدان التعديلات')),
        ],
      ),
    );
    return leave == true;
  }

  @override
  Widget build(BuildContext context) => AppShell(
        title: 'المهام',
        subtitle: 'إنشاء المهام وتوزيعها على الموظفين',
        onBeforeNavigate: _confirmDiscardChanges,
        child: WillPopScope(
          onWillPop: _confirmDiscardChanges,
          child: _loading
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text('جارٍ تحميل بيانات المهام...',
                          textAlign: TextAlign.center),
                    ],
                  ),
                )
              : _error != null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, textAlign: TextAlign.right),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: _loadOptions,
                            icon: const Icon(Icons.refresh),
                            label: const Text('إعادة المحاولة'),
                          ),
                        ],
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.all(12),
                      children: [
                        Align(
                          alignment: Alignment.centerRight,
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              TextButton.icon(
                                onPressed: () async {
                                  if (await _confirmDiscardChanges() && mounted)
                                    context.pop();
                                },
                                icon: const Icon(Icons.arrow_forward),
                                label: const Text('العودة إلى الشاشة السابقة'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  if (await _confirmDiscardChanges() && mounted)
                                    context.push('/admin/tasks?status=all');
                                },
                                icon: const Icon(Icons.manage_search_outlined),
                                label: const Text('إدارة المهام'),
                              ),
                            ],
                          ),
                        ),
                        _previousUnifiedTasksTable(),
                        UnifiedTaskTableEditor(
                          key: ValueKey(
                              _editingTask?['id'] ?? 'new-unified-task'),
                          onSend: _send,
                          previousTasks: widget.employeeUserId == null
                              ? const []
                              : _selectedEmployeeTasks,
                            initialDraft: _approvedCycle != null
                                ? _draftFromApprovedCycle(_approvedCycle!)
                                : _editingTask != null
                                ? _draftFromExistingTask(_editingTask!)
                                : (_selectedEmployeeTasks.isNotEmpty
                                  ? _draftFromEmployeeTasks(_selectedEmployeeTasks)
                                  : null),
                            onSave: _approvedCycle != null
                                ? _updateApprovedCycle
                                : _editingTask != null
                                ? _updateExistingTask
                                : (_selectedEmployeeTasks.isNotEmpty
                                  ? _updateSelectedEmployeeTasks
                                  : null),
                          reportSchemaBuilder:
                              (row, purpose, instructions, kpis) =>
                                  _automaticReportSchema(
                            row,
                            purpose: purpose,
                            instructions: instructions,
                            kpis: kpis,
                          ),
                          onChanged: () {
                            if (!_hasUnsavedChanges && mounted)
                              setState(() => _hasUnsavedChanges = true);
                          },
                          onRefreshReports: _reloadReportOptions,
                          approvedCycleCustomization: _approvedCycle != null,
                          initialReportMode: widget.initialReportMode,
                          initialEmployeeUserId: widget.employeeUserId,
                          employees: _employees,
                          branches: _branches,
                          reports: _reports,
                        ),
                      ],
                    ),
        ),
      );
}
