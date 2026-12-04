import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme.dart';
import '../../core/offline_queue.dart';
import '../../core/task_cache.dart';
import 'task_ledger_grouping.dart';
import '../../shared/app_shell.dart';
import '../../shared/user_error_messages.dart';
import '../../shared/form_widgets.dart';
import '../../shared/report_pdf_theme.dart';

String _displayTaskTableTime(Object? raw) {
  final value = raw?.toString().trim() ?? '';
  if (value.isEmpty || value == '—' || value == 'غير محدد') return value;
  String one(String input) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})\s*([صم]|am|pm)?$', caseSensitive: false).firstMatch(input.trim());
    if (match == null) return input.trim();
    var hour = int.tryParse(match.group(1)!) ?? 0;
    final minute = match.group(2)!;
    final marker = match.group(3)?.toLowerCase();
    final isPm = marker == 'م' || marker == 'pm' || (marker == null && hour >= 12);
    if (marker != null) hour = hour % 12;
    final displayHour = hour % 12 == 0 ? 12 : hour % 12;
    return '$displayHour:$minute ${isPm ? 'م' : 'ص'}';
  }
  final parts = value
      .replaceAll('إلى', '-')
      .replaceAll('الى', '-')
      .replaceAll('–', '-')
      .split(RegExp(r'\s*-\s*'));
  return parts.length > 1 ? '${one(parts.first)} - ${one(parts.last)}' : one(value);
}

String _taskPriorityKey(Object? value) {
  switch ('$value'.trim().toLowerCase()) {
    case 'low': return 'low';
    case 'high':
    case 'important': return 'high';
    case 'urgent':
    case 'critical': return 'urgent';
    default: return 'normal';
  }
}

class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key, this.initialStatus});

  final String? initialStatus;
  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen>
    with WidgetsBindingObserver {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _tasks = [];
  final Map<String, Map<String, dynamic>> _reportByTask = {};
  final Map<String, String> _cycleByTask = {};
  final Map<String, String> _consolidatedReportByTask = {};
  final Set<String> _expandedLedgerGroups = {};
  bool _showingCachedTasks = false;
  final TextEditingController _searchController = TextEditingController();
  String _search = '';
  String _statusFilter = 'all';
  String _priorityFilter = 'all';
  bool _filtersExpanded = false;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  RealtimeChannel? _tasksChannel;
  int _pendingCount = 0;
  int _failedCount = 0;
  bool _queueBusy = false;
  String _view = 'tasks';
  String _ledgerOrder = 'latest';
  bool _officialHeaderCollapsed = true;
  bool _officialTasksCollapsed = false;
  bool _administrativeDetailsCollapsed = true;
  String? _organizationId;
  bool _canEditOfficialTasks = false;
  bool _canFilterEmployees = false;
  String _employeeFilter = 'all';
  List<Map<String, dynamic>> _employees = [];
  List<Map<String, dynamic>> _approvedCycles = [];
  bool _cyclesLoading = false;
  static const _sectionViews = ['tasks', 'ledger', 'approved_cycles'];

  static const Map<String, String> _statusLabels = {
    'pending': 'جديدة',
    'in_progress': 'قيد التنفيذ',
    'submitted': 'بانتظار الاعتماد/المراجعة',
    'approved': 'معتمدة',
    'rejected': 'مرفوضة',
    'late': 'متأخرة',
  };

  String _taskStatusDisplayLabel(Map<String, dynamic> task) {
    final raw = '${task['status'] ?? ''}';
    if (raw == 'submitted' ||
        (raw == 'report_submitted' && task['report_required'] != true)) {
      return 'بانتظار اعتماد الإدارة';
    }
    if (raw == 'report_submitted') return 'التقرير بانتظار المراجعة';
    return _statusLabels[_normalizedStatus(task)] ?? 'جديدة';
  }
  static const Map<String, String> _priorityLabels = {
    'low': 'منخفضة',
    'normal': 'عادية',
    'high': 'عالية',
    'urgent': 'عاجلة',
  };

  @override
  void initState() {
    super.initState();
    const supportedStatuses = {'all', 'pending', 'in_progress', 'submitted', 'approved', 'rejected', 'late'};
    if (supportedStatuses.contains(widget.initialStatus)) {
      _statusFilter = widget.initialStatus!;
    }
    WidgetsBinding.instance.addObserver(this);
    _load();
    _loadTaskEditIdentity();
    _tasksChannel = Supabase.instance.client
        .channel('tasks-screen-${identityHashCode(this)}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'tasks',
          callback: (_) {
            if (mounted) _load();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'task_reports',
          callback: (_) {
            if (mounted) _load();
          },
        )
      ..subscribe();
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((
      results,
    ) {
      if (results.any((r) => r != ConnectivityResult.none)) _flushQueue();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectivitySubscription?.cancel();
    if (_tasksChannel != null) {
      Supabase.instance.client.removeChannel(_tasksChannel!);
    }
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (_tasks.isEmpty && uid != null) {
      final cached = await TaskCache.load(uid);
      if (cached != null && mounted && _tasks.isEmpty) {
        setState(() {
          _tasks = _deduplicateVisibleTasks(
            cached.tasks.where((task) => !_isStandaloneReportTask(task)).toList(),
          );
          _showingCachedTasks = true;
        });
      }
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final client = Supabase.instance.client;
      final rows = <Map<String, dynamic>>[];
      for (var offset = 0; ; offset += 500) {
        final page = await client.rpc(
          'list_visible_tasks',
          params: {
            'p_organization_id': null,
            'p_status': null,
            'p_assigned_to': null,
            'p_limit': 500,
            'p_offset': offset,
          },
        );
        final pageRows = (page as List)
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
        rows.addAll(pageRows);
        if (pageRows.length < 500) break;
      }
      // التقارير القديمة التي أُنشئت قبل فصل مصمم التقارير كانت تُحفظ
      // كسجلات داخل tasks. لا نعرضها كمهمات، مع إبقاء السجلات في القاعدة
      // حتى لا نفقد التاريخ أو التقارير المرتبطة بها.
      final visibleRows = rows.where((task) => !_isStandaloneReportTask(task)).toList();
      _tasks = _deduplicateVisibleTasks(visibleRows);
      _reportByTask
        ..clear()
        ..addEntries(
          rows
              .where((row) => row['report_id'] != null)
              .map(
                (row) => MapEntry(
                  '${row['id'] ?? ''}',
                  <String, dynamic>{
                    'id': row['report_id'],
                    'task_id': row['id'],
                    'status': row['report_status'],
                    'submitted_at': row['report_submitted_at'],
                    'reviewed_at': row['report_reviewed_at'],
                    'review_note': row['report_review_note'],
                  },
                ),
              )
              .where((entry) => entry.key.isNotEmpty),
        );
      _cycleByTask.clear();
      _consolidatedReportByTask.clear();
      try {
        final links = await client.rpc(
          'list_visible_task_ledger_groups',
          params: {'p_task_ids': _tasks.map((task) => '${task['id']}').toList()},
        );
        for (final row in (links as List).whereType<Map>()) {
          final taskId = '${row['task_id'] ?? ''}';
          final cycleId = '${row['cycle_id'] ?? ''}';
          final reportTaskId = '${row['consolidated_report_task_id'] ?? ''}';
          if (taskId.isEmpty) continue;
          if (cycleId.isNotEmpty) _cycleByTask[taskId] = cycleId;
          if (reportTaskId.isNotEmpty) _consolidatedReportByTask[taskId] = reportTaskId;
        }
      } catch (_) {
        // Keep the ledger usable if the optional grouping migration is not applied yet.
      }
      _showingCachedTasks = false;
      if (uid != null) {
        await TaskCache.save(uid, _tasks);
        await OfflineQueue.flush();
        _pendingCount = await OfflineQueue.pendingCount();
        _failedCount = await OfflineQueue.failedCount();
      }
    } catch (error) {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      final cached = uid == null ? null : await TaskCache.load(uid);
      if (cached != null) {
        _tasks = _deduplicateVisibleTasks(
          cached.tasks.where((task) => !_isStandaloneReportTask(task)).toList(),
        );
        _showingCachedTasks = true;
        _error = null;
      } else {
        _error = 'تعذر تحميل المهام. تحقق من الاتصال وصلاحيات حسابك.';
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _isStandaloneReportTask(Map<String, dynamic> task) {
    final title = '${task['title'] ?? ''}'.trim().toLowerCase();
    final description = '${task['description'] ?? ''}'.trim();
    if (description.contains('الجدول الموحد الرسمي:') ||
        title.startsWith('الجدول الموحد -')) {
      return false;
    }
    return title.startsWith('تقرير') ||
        title.startsWith('report') ||
        (task['report_required'] == true &&
            task['report_form_snapshot_id'] == null &&
            (description.contains('يرجى تعبئة التقرير') ||
                description.startsWith('التقرير المطلوب:')));
  }

  List<Map<String, dynamic>> _deduplicateVisibleTasks(
      List<Map<String, dynamic>> tasks) {
    final byKey = <String, Map<String, dynamic>>{};
    for (final task in tasks) {
      final title = '${task['title'] ?? ''}'.trim().toLowerCase();
      final assigned = '${task['assigned_to'] ?? ''}';
      final due = '${task['due_at'] ?? ''}'.split('T').first;
      final description = '${task['description'] ?? ''}';
      final unified = description.contains('الجدول الموحد الرسمي:');
      // لا نخفي مهمتين مستقلتين لمجرد تشابه العنوان والموعد؛
      // التكرار الحقيقي ينتج نفس وصف الجدول أيضًا.
      final normalizedDescription = description
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim()
          .toLowerCase();
      final key = '$assigned|$due|$title|$normalizedDescription';
      final current = byKey[key];
      if (current == null) {
        byKey[key] = task;
        continue;
      }
      final currentDescription = '${current['description'] ?? ''}';
      final currentUnified = currentDescription.contains('الجدول الموحد الرسمي:');
      final incomingUpdated = '${task['updated_at'] ?? task['created_at'] ?? ''}';
      final currentUpdated = '${current['updated_at'] ?? current['created_at'] ?? ''}';
      if ((unified && !currentUnified) ||
          (unified == currentUnified && incomingUpdated.compareTo(currentUpdated) > 0)) {
        byKey[key] = task;
      }
    }
    return byKey.values.toList();
  }

  Future<void> _loadTaskEditIdentity() async {
    try {
      final raw = await Supabase.instance.client.rpc('mobile_my_profile');
      final root = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
      final employee = root['employee'];
      if (employee is! Map) return;
      final profile = Map<String, dynamic>.from(employee);
      final roles = profile['roles'] is List
          ? (profile['roles'] as List)
                .whereType<Map>()
                .map((role) => '${role['code'] ?? ''}')
                .toSet()
          : <String>{};
      final permissions = profile['permissions'] is List
          ? (profile['permissions'] as List).map((value) => '$value').toSet()
          : <String>{};
      final organization = (profile['institutionId'] ??
              profile['institution_id'] ??
              profile['organization_id'])
          ?.toString();
      var employees = <Map<String, dynamic>>[];
      final canFilter = permissions.contains('tasks.manage') ||
          permissions.contains('tasks.review') ||
          permissions.contains('reports.read_all');
      if (canFilter && organization != null && organization.isNotEmpty) {
        try {
          final rows = await Supabase.instance.client
              .from('organization_memberships')
              .select('id,user_id,display_name,employee_no')
              .eq('organization_id', organization)
              .eq('is_active', true)
              .order('display_name');
          employees = rows
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .where((row) => '${row['user_id'] ?? ''}'.isNotEmpty)
              .toList();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _organizationId = organization;
        _canEditOfficialTasks =
            roles.contains('owner') || roles.contains('admin_followup');
        _canFilterEmployees = canFilter;
        _employees = employees;
      });
      if (canFilter) await _loadApprovedCycles();
    } catch (_) {
      // Keep the edit affordance hidden; Supabase remains the final authority.
    }
  }

  Future<void> _loadApprovedCycles() async {
    if (!mounted) return;
    setState(() => _cyclesLoading = true);
    try {
      final raw = await Supabase.instance.client.rpc('list_approved_task_cycles');
      final rows = raw is List
          ? _deduplicateApprovedCycles(
              raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList(),
            )
          : <Map<String, dynamic>>[];
      if (mounted) setState(() => _approvedCycles = rows);
    } catch (_) {
      if (mounted) setState(() => _approvedCycles = []);
    } finally {
      if (mounted) setState(() => _cyclesLoading = false);
    }
  }

  List<Map<String, dynamic>> _deduplicateApprovedCycles(
    List<Map<String, dynamic>> cycles,
  ) {
    final canonical = <String, Map<String, dynamic>>{};
    for (final cycle in cycles) {
      final title = '${cycle['title'] ?? ''}'
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r'\s+'), ' ');
      final key = [
        '${cycle['organization_id'] ?? ''}',
        '${cycle['employee_user_id'] ?? ''}',
        '${cycle['branch_id'] ?? ''}',
        title,
      ].join('|');
      final current = canonical[key];
      if (current == null ||
          _approvedCycleSortKey(cycle).compareTo(_approvedCycleSortKey(current)) < 0) {
        canonical[key] = cycle;
      }
    }
    return canonical.values.toList();
  }

  String _approvedCycleSortKey(Map<String, dynamic> cycle) {
    final active = cycle['active'] == true ? '0' : '1';
    final count = int.tryParse('${cycle['issued_count'] ?? 0}') ?? 0;
    final issuedRank = (999999 - count).toString().padLeft(6, '0');
    final approvedAt = '${cycle['approved_at'] ?? ''}';
    return '$active|$issuedRank|$approvedAt|${cycle['id'] ?? ''}';
  }

  void _selectSection(String view, {bool loadCycles = true}) {
    if (_view == view) return;
    setState(() {
      _view = view;
      if (view == 'ledger') _statusFilter = 'pending';
      if (view == 'approved_cycles') _statusFilter = 'all';
    });
    if (loadCycles && view == 'approved_cycles') _loadApprovedCycles();
  }

  void _swipeSections(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 250) return;
    final current = _sectionViews.indexOf(_view);
    if (current < 0) return;
    // في RTL: السحب من اليمين إلى اليسار ينتقل للقسم التالي.
    final direction = velocity < 0 ? 1 : -1;
    final next = current + direction;
    if (next < 0 || next >= _sectionViews.length) return;
    _selectSection(_sectionViews[next]);
  }

  Future<void> _toggleApprovedCycle(Map<String, dynamic> cycle) async {
    final id = '${cycle['id'] ?? ''}';
    if (id.isEmpty) return;
    try {
      await Supabase.instance.client.rpc(
        'set_approved_task_cycle_active',
        params: {'p_cycle_id': id, 'p_active': cycle['active'] != true},
      );
      await _loadApprovedCycles();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر تغيير حالة دورة المهمة: $error')),
      );
    }
  }

  Future<void> _issueApprovedCycleNow(Map<String, dynamic> cycle) async {
    final id = '${cycle['id'] ?? ''}';
    if (id.isEmpty || cycle['active'] != true) return;
    try {
      await Supabase.instance.client.rpc(
        'issue_approved_task_cycle_now',
        params: {'p_cycle_id': id},
      );
      await Future.wait([_load(), _loadApprovedCycles()]);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إصدار مهمة اليوم من الدورة المعتمدة')),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر إصدار المهمة الآن: $error')),
      );
    }
  }

  Future<void> _openApprovedCycleEditor(Map<String, dynamic> cycle) async {
    final employeeUserId = '${cycle['employee_user_id'] ?? ''}'.trim();
    if (employeeUserId.isEmpty) return;
    await context.push(
      '/admin/unified-tasks?employee=${Uri.encodeComponent(employeeUserId)}&customize=true',
    );
    if (mounted) await _loadApprovedCycles();
  }

  Future<void> _flushQueue() async {
    final client = Supabase.instance.client;
    if (client.auth.currentUser == null || _queueBusy) return;
    _queueBusy = true;
    try {
      await OfflineQueue.flush();
      final count = await OfflineQueue.pendingCount();
      final failed = await OfflineQueue.failedCount();
      if (!mounted) return;
      setState(() {
        _pendingCount = count;
        _failedCount = failed;
      });
      await _load();
    } finally {
      _queueBusy = false;
    }
  }

  String _normalizedStatus(Map<String, dynamic> task) {
    final status = '${task['status'] ?? 'pending'}';
    return const {
          'new': 'pending',
          'received': 'pending',
          'on_hold': 'in_progress',
          'report_submitted': 'submitted',
          'completed_approved': 'approved',
          'completed': 'approved',
          'needs_revision': 'rejected',
          'returned': 'rejected',
        }[status] ??
        status;
  }

  String _taskTitle(Map<String, dynamic> task) {
    final raw = '${task['title'] ?? 'مهمة'}'.trim();
    final withoutPrefix = raw.replaceFirst(RegExp(r'^الجدول الموحد\s*-\s*'), '').trim();
    final separator = RegExp(r'\s*[·•]\s*').firstMatch(withoutPrefix);
    return (separator == null
            ? withoutPrefix
            : withoutPrefix.substring(separator.end))
        .trim();
  }

  bool _matchesStatus(Map<String, dynamic> task, DateTime now) {
    final status = _normalizedStatus(task);
    if (_statusFilter == 'all') return true;
    if (_statusFilter == 'late') {
      if (status == 'approved' || status == 'cancelled') return false;
      final due = DateTime.tryParse('${task['due_at'] ?? ''}');
      return status == 'late' || (due != null && due.isBefore(now));
    }
    return status == _statusFilter;
  }

  List<Map<String, dynamic>> get _filteredTasks {
    final query = _search.trim().toLowerCase();
    final now = DateTime.now();
    return _tasks.where((task) {
      // المهمة المعتمدة أصبحت سجلًا تاريخيًا بعد إنشاء دورة الإعادة؛
      // تُعرض في تبويب الدورات/السجل ولا تُكرر داخل المهام الحالية.
      if (_view == 'tasks' && _normalizedStatus(task) == 'approved') {
        return false;
      }
      final text = '${task['title'] ?? ''} ${task['description'] ?? ''}'
          .toLowerCase();
      final priority = _taskPriorityKey(task['priority']);
      return (query.isEmpty || text.contains(query)) &&
          _matchesStatus(task, now) &&
          (_priorityFilter == 'all' || priority == _priorityFilter) &&
          (_employeeFilter == 'all' ||
              '${task['assigned_to'] ?? ''}' == _employeeFilter);
    }).toList();
  }

  void _resetFilters() {
    setState(() {
      _search = '';
      _searchController.clear();
      _statusFilter = 'all';
      _priorityFilter = 'all';
      _employeeFilter = 'all';
    });
  }

  Future<void> _pickEmployee() async {
    final searchController = TextEditingController();
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final query = searchController.text.trim().toLowerCase();
          final filtered = _employees.where((employee) {
            final name = '${employee['display_name'] ?? 'موظف'}'.trim();
            return query.isEmpty || name.toLowerCase().contains(query);
          }).toList();
          return AlertDialog(
            title: const Text('اختيار الموظف', textAlign: TextAlign.right),
            content: SizedBox(
              width: double.maxFinite,
              height: 420,
              child: Column(
                children: [
                  TextField(
                    controller: searchController,
                    autofocus: true,
                    textDirection: TextDirection.rtl,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'بحث باسم الموظف',
                      hintText: 'اكتب اسم الموظف',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.groups_outlined),
                          title: const Text('كل الموظفين', textAlign: TextAlign.right),
                          onTap: () => Navigator.of(dialogContext).pop('all'),
                        ),
                        ...filtered.map((employee) {
                          final name = '${employee['display_name'] ?? 'موظف'}'.trim();
                          return ListTile(
                            leading: const Icon(Icons.person_outline),
                            title: Text(name, textAlign: TextAlign.right),
                            onTap: () => Navigator.of(dialogContext).pop('${employee['user_id']}'),
                          );
                        }),
                        if (filtered.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(20),
                            child: Text('لا يوجد موظف بهذا الاسم.', textAlign: TextAlign.center),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    searchController.dispose();
    if (selected != null && mounted) {
      setState(() => _employeeFilter = selected);
    }
  }

  String _selectedEmployeeLabel() {
    if (_employeeFilter == 'all') return 'كل الموظفين';
    for (final employee in _employees) {
      if ('${employee['user_id']}' == _employeeFilter) {
        return '${employee['display_name'] ?? 'موظف'}'.trim();
      }
    }
    return 'اختر الموظف';
  }

  Future<void> _openTaskSearch() async {
    final controller = TextEditingController(text: _search);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('البحث في المهام', textAlign: TextAlign.right),
        content: TextField(
          controller: controller,
          autofocus: true,
          textDirection: TextDirection.rtl,
          textAlign: TextAlign.right,
          decoration: const InputDecoration(
            hintText: 'عنوان المهمة أو وصفها أو اسم الموظف',
            prefixIcon: Icon(Icons.search),
            border: OutlineInputBorder(),
          ),
          onSubmitted: (query) => Navigator.of(dialogContext).pop(query),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('بحث'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || value == null) return;
    setState(() {
      _search = value;
      _searchController.value = TextEditingValue(text: value);
    });
  }

  Widget _chip(
    String value,
    String label,
    String selected,
    ValueChanged<String> onSelected,
  ) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 6),
    child: ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: value == selected,
      onSelected: (_) => setState(() => onSelected(value)),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      labelPadding: const EdgeInsets.symmetric(horizontal: 3),
    ),
  );

  Widget _sectionTab({
    required String value,
    required String label,
    bool loadCycles = false,
  }) {
    final selected = _view == value;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _selectSection(value, loadCycles: loadCycles),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              constraints: const BoxConstraints(minHeight: 48),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: selected ? const Color(0xFFDCEAF8) : Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: selected ? const Color(0xFFB9D2EB) : const Color(0xFFC9D3DE),
                  width: selected ? 1.2 : 1,
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                textDirection: TextDirection.rtl,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: selected ? AppColors.navy : AppColors.muted,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  if (selected) ...[
                    const SizedBox(width: 5),
                    const Icon(Icons.check, size: 17, color: AppColors.navy),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AppShell(
    title: 'المهام',
    subtitle: null,
    child: RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? ListView(
              children: const [
                SizedBox(height: 180),
                Center(child: CircularProgressIndicator()),
              ],
            )
          : _error != null && _tasks.isEmpty
          ? ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(_error!, textAlign: TextAlign.right),
                TextButton(
                  onPressed: _load,
                  child: const Text('إعادة المحاولة'),
                ),
              ],
            )
          : Builder(
              builder: (context) {
                final visibleTasks = _filteredTasks;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragEnd: _swipeSections,
                  child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 28),
                  children: [
                    if (_showingCachedTasks)
                      Card(
                        color: Colors.amber.shade50,
                        child: const ListTile(
                          dense: true,
                          leading: Icon(Icons.cloud_off),
                          title: Text(
                            'تُعرض آخر نسخة محفوظة من المهام',
                            textAlign: TextAlign.right,
                          ),
                          subtitle: Text(
                            'ستتم المزامنة تلقائيًا عند عودة الاتصال.',
                            textAlign: TextAlign.right,
                          ),
                        ),
                      ),
                    if (_pendingCount > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          'لديك $_pendingCount طلبات بانتظار المزامنة',
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    if (_failedCount > 0)
                      Card(
                        color: Colors.orange.shade50,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                          ),
                          title: Text(
                            '$_failedCount عمليات تحتاج مراجعة أو إعادة محاولة',
                            textAlign: TextAlign.right,
                          ),
                          subtitle: const Text(
                            'تم إيقاف المحاولة التلقائية لخطأ غير متعلق بالشبكة.',
                            textAlign: TextAlign.right,
                          ),
                          trailing: TextButton(
                            onPressed: _queueBusy
                                ? null
                                : () async {
                                    await OfflineQueue.retryFailed();
                                    await _flushQueue();
                                  },
                            child: const Text('إعادة المحاولة'),
                          ),
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF7FAFD),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFD7E1EC)),
                      ),
                      child: Row(
                        textDirection: TextDirection.rtl,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_canFilterEmployees && _employees.isNotEmpty)
                            Expanded(
                              flex: 1,
                              child: InkWell(
                                onTap: _pickEmployee,
                                borderRadius: BorderRadius.circular(16),
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'الموظف',
                                    prefixIcon: Icon(Icons.person_outline),
                                    suffixIcon: Icon(Icons.keyboard_arrow_down),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.all(Radius.circular(16)),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.all(Radius.circular(16)),
                                      borderSide: BorderSide(color: Color(0xFFD8DEE8)),
                                    ),
                                    isDense: true,
                                  ),
                                  child: Text(
                                    _selectedEmployeeLabel(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textDirection: TextDirection.rtl,
                                  ),
                                ),
                              ),
                            ),
                          if (_canFilterEmployees && _employees.isNotEmpty) const SizedBox(width: 8),
                          Expanded(
                            flex: 1,
                            child: Container(
                              margin: EdgeInsets.zero,
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: const Color(0xFFD8DEE8)),
                              ),
                              child: Row(
                                textDirection: TextDirection.rtl,
                                children: [
                                  const Icon(Icons.tune_outlined, size: 20, color: AppColors.navy),
                                  IconButton(
                                    tooltip: 'إعادة تعيين الفلاتر',
                                    onPressed: _resetFilters,
                                    icon: const Icon(Icons.restart_alt),
                                  ),
                                  IconButton(
                                    tooltip: _filtersExpanded ? 'إخفاء الفلاتر' : 'إظهار الفلاتر',
                                    onPressed: () => setState(() => _filtersExpanded = !_filtersExpanded),
                                    icon: Icon(_filtersExpanded ? Icons.expand_less : Icons.expand_more),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: _search.isEmpty ? 'بحث' : 'مسح البحث',
                            icon: Icon(_search.isEmpty ? Icons.search : Icons.search_off, size: 30),
                            onPressed: _search.isEmpty
                                ? _openTaskSearch
                                : () => setState(() {
                                      _search = '';
                                      _searchController.clear();
                                    }),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF7FAFD),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFD7E1EC)),
                      ),
                      child: Row(
                        textDirection: TextDirection.rtl,
                        children: [
                          _sectionTab(value: 'tasks', label: 'المهام الحالية'),
                          _sectionTab(value: 'ledger', label: 'سجل المهام'),
                          if (_canFilterEmployees)
                            _sectionTab(
                              value: 'approved_cycles',
                              label: 'المهام المعتمدة',
                              loadCycles: true,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      child: !_filtersExpanded
                          ? const SizedBox.shrink()
                          : Padding(
                                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        const Text('الحالة', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700)),
                                        SingleChildScrollView(
                                          scrollDirection: Axis.horizontal,
                                          child: Row(
                                            textDirection: TextDirection.rtl,
                                            children: [
                                              _chip('all', 'الكل', _statusFilter, (v) => _statusFilter = v),
                                              ..._statusLabels.entries.map((entry) => _chip(entry.key, entry.value, _statusFilter, (v) => _statusFilter = v)),
                                            ],
                                          ),
                                        ),
                                        const Text('الأولوية', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700)),
                                        SingleChildScrollView(
                                          scrollDirection: Axis.horizontal,
                                          child: Row(
                                            textDirection: TextDirection.rtl,
                                            children: [
                                              _chip('all', 'كل الأولويات', _priorityFilter, (v) => _priorityFilter = v),
                                              ..._priorityLabels.entries.map((entry) => _chip(entry.key, entry.value, _priorityFilter, (v) => _priorityFilter = v)),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                ),
                    ),
                    Row(
                      textDirection: TextDirection.rtl,
                      children: [
                        const Icon(Icons.view_list_outlined, size: 18, color: AppColors.navy),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            'المعروض ${visibleTasks.length} من ${_tasks.length}',
                            textAlign: TextAlign.right,
                            style: const TextStyle(color: AppColors.muted, fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (_view == 'ledger')
                          const Text('اضغط على السجل لعرض التفاصيل', style: TextStyle(color: AppColors.muted, fontSize: 11)),
                        if (_view == 'tasks' && visibleTasks.isNotEmpty)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(start: 6),
                            child: OutlinedButton.icon(
                              onPressed: () => _exportCurrentTasksPdf(visibleTasks),
                              icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
                              label: const Text('تصدير PDF'),
                            ),
                          ),
                      ],
                    ),
                    if (_view == 'approved_cycles')
                      _approvedCyclesCard()
                    else if (_view == 'ledger')
                      _taskLedger(visibleTasks)
                    else if (visibleTasks.isNotEmpty)
                      _officialTableCard(visibleTasks),
                    if (_view != 'approved_cycles' && _tasks.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 72),
                        child: Center(child: Text('لا توجد مهام متاحة حاليًا')),
                      )
                    else if (_view != 'approved_cycles' && visibleTasks.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 44),
                        child: Column(
                          children: [
                            const Icon(
                              Icons.filter_alt_off,
                              size: 34,
                              color: AppColors.muted,
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'لا توجد مهام تطابق البحث والمرشحات',
                              textAlign: TextAlign.center,
                            ),
                            TextButton(
                              onPressed: _resetFilters,
                              child: const Text('عرض جميع المهام'),
                            ),
                          ],
                        ),
                      )
                  ],
                  ),
                );
              },
            ),
    ),
  );

  String _tasksPdfFileName() {
    return 'المهام الحالية.pdf';
  }

  pw.Widget _tasksPdfCell(
    String value, {
    bool bold = false,
    pw.Font? font,
    double fontSize = 8.5,
    double horizontalPadding = 5,
    double verticalPadding = 5,
  }) => pw.Padding(
        padding: pw.EdgeInsets.symmetric(
          horizontal: horizontalPadding,
          vertical: verticalPadding,
        ),
        child: pw.Text(
          reportPdfSafeText(value.trim().isEmpty ? '—' : value.trim()),
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          style: pw.TextStyle(
            font: font,
            fontSize: fontSize,
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          ),
        ),
      );

  List<Map<String, dynamic>> _tasksPdfRows(
    List<Map<String, dynamic>> tasks,
  ) {
    final rows = <Map<String, dynamic>>[];
    final rowPattern = RegExp(
      r'^صف الجدول:\s*(.*?)\s*\|\s*(.*?)\s*\|\s*(.*?)\s*$',
      multiLine: true,
    );
    for (final task in tasks) {
      final description = '${task['description'] ?? ''}';
      final matches = rowPattern.allMatches(description).toList();
      if (matches.isEmpty) {
        final timeLine = description.split('\n').firstWhere(
              (line) => line.startsWith('الوقت المحدد:'),
              orElse: () => 'الوقت المحدد: —',
            );
        final outputLine = description.split('\n').firstWhere(
              (line) => line.startsWith('المخرج المطلوب:'),
              orElse: () => 'المخرج المطلوب: —',
            );
        rows.add({
          'time': _displayTaskTableTime(
            timeLine.replaceFirst('الوقت المحدد:', '').trim(),
          ),
          'title': _taskTitle(task),
          'output': _cleanOfficialOutput(
            _taskTitle(task),
            outputLine.replaceFirst('المخرج المطلوب:', ''),
          ),
          'status': _taskStatusDisplayLabel(task),
        });
        continue;
      }
      for (final match in matches) {
        final title = match.group(2)?.trim() ?? '—';
        rows.add({
          'time': _displayTaskTableTime(match.group(1)?.trim() ?? 'غير محدد'),
          'title': title,
          'output': _cleanOfficialOutput(title, match.group(3)?.trim() ?? ''),
          'status': _taskStatusDisplayLabel(task),
        });
      }
    }
    return rows;
  }

  List<String> _tasksPdfAdministrativeRecommendations(
    List<Map<String, dynamic>> tasks,
  ) {
    final candidates = <String>[];
    for (final task in tasks) {
      final description = '${task['description'] ?? ''}';
      for (final label in const ['التوصيات الإدارية']) {
        final line = description.split('\n').firstWhere(
              (item) => item.startsWith('$label:'),
              orElse: () => '',
            );
        final value = line.isEmpty ? '' : line.substring(label.length + 1).trim();
        if (value.isNotEmpty && value != '—' && !candidates.contains(value)) {
          candidates.add(value);
        }
      }
    }
    return candidates
        .expand((value) => value
            .split(RegExp(r'\r?\n'))
            .map((item) => item.trim())
            .where((item) => item.isNotEmpty))
        .toSet()
        .toList();
  }

  List<Map<String, String>> _tasksPdfAdministrativeDetails(
    List<Map<String, dynamic>> tasks,
  ) {
    const fields = <(String, List<String>)>[
      ('الصلاحيات', ['الصلاحيات']),
      ('المسؤوليات الأساسية', ['المسؤوليات']),
      ('مؤشرات الأداء', ['مؤشرات الأداء']),
      ('ملاحظات وتعليمات الإدارة', ['ملاحظات وتعليمات إضافية', 'التعليمات']),
    ];
    final details = <Map<String, String>>[];
    for (final field in fields) {
      final values = <String>[];
      for (final task in tasks) {
        final description = '${task['description'] ?? ''}';
        for (final label in field.$2) {
          final line = description.split('\n').firstWhere(
                (item) => item.startsWith('$label:'),
                orElse: () => '',
              );
          final value = line.isEmpty ? '' : line.substring(label.length + 1).trim();
          if (value.isNotEmpty && value != '—' && !values.contains(value)) {
            values.add(value);
          }
        }
      }
      if (values.isNotEmpty) {
        details.add({'title': field.$1, 'value': values.join('\n')});
      }
    }
    return details;
  }

  Future<void> _exportCurrentTasksPdf(List<Map<String, dynamic>> tasks) async {
    if (tasks.isEmpty) return;
    try {
      final reportTheme = await ReportPdfTheme.load();
      final document = pw.Document(theme: await ReportPdfTheme.pdfTheme());
      final naskhFont = await ReportPdfTheme.naskhFont();
      final rows = _tasksPdfRows(tasks);
      final recommendations = _tasksPdfAdministrativeRecommendations(tasks);
      final administrativeDetails = _tasksPdfAdministrativeDetails(tasks);
      final employee = _selectedEmployeeLabel().trim();
      pw.Widget textSection(String title, List<String> values) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            reportTheme.sectionHeader(title),
            pw.Directionality(
              textDirection: pw.TextDirection.rtl,
              child: pw.Table(
                border: reportTheme.tableBorder,
                defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
                columnWidths: const {0: pw.FlexColumnWidth(1)},
                children: [
                  pw.TableRow(
                    decoration: reportTheme.tableHeaderDecoration,
                    children: [
                      _tasksPdfCell('التفاصيل', bold: true, font: naskhFont),
                    ],
                  ),
                  ...values.map(
                    (value) => pw.TableRow(children: [
                      _tasksPdfCell(value, font: naskhFont),
                    ]),
                  ),
                ],
              ),
            ),
          ],
        );
      }
      document.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (_) => [
            reportTheme.header(
              'كشف المهام الحالية',
              employee: employee.isEmpty || employee == 'كل الموظفين' ? null : employee,
            ),
            pw.Container(
              width: double.infinity,
              alignment: pw.Alignment.centerRight,
              child: pw.Text(
                reportPdfSafeText('عدد المهام: ${rows.length}'),
                textDirection: pw.TextDirection.rtl,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(font: naskhFont, fontSize: 10),
              ),
            ),
            pw.SizedBox(height: 14),
            pw.Directionality(
              textDirection: pw.TextDirection.rtl,
              child: pw.Table(
                border: reportTheme.tableBorder,
                defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
                columnWidths: const {
                  0: pw.FixedColumnWidth(64),
                  1: pw.FlexColumnWidth(2.8),
                  2: pw.FlexColumnWidth(5.2),
                  3: pw.FixedColumnWidth(72),
                },
                children: [
                  pw.TableRow(
                    decoration: reportTheme.tableHeaderDecoration,
                    children: [
                      _tasksPdfCell('الحالة', bold: true, font: naskhFont),
                      _tasksPdfCell('المخرج', bold: true, font: naskhFont),
                      _tasksPdfCell('المهمة', bold: true, font: naskhFont),
                      _tasksPdfCell('الوقت', bold: true, font: naskhFont),
                    ],
                  ),
                  ...rows.map((row) => pw.TableRow(children: [
                        _tasksPdfCell('${row['status'] ?? 'جديدة'}', font: naskhFont),
                        _tasksPdfCell('${row['output'] ?? '—'}', font: naskhFont),
                        _tasksPdfCell('${row['title'] ?? '—'}', font: naskhFont),
                        _tasksPdfCell('${row['time'] ?? '—'}', font: naskhFont),
                      ])),
                ],
              ),
            ),
            if (recommendations.isNotEmpty) ...[
              textSection('التوصيات الإدارية', recommendations),
            ],
            for (final detail in administrativeDetails)
              textSection(detail['title']!, [detail['value']!]),
          ],
          footer: (context) => reportTheme.footer(context),
        ),
      );
      await Printing.sharePdf(bytes: await document.save(), filename: _tasksPdfFileName());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر تصدير مهام الموظف إلى PDF: $error')),
      );
    }
  }

  Widget _approvedCyclesCard() {
    if (_cyclesLoading) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final query = _search.trim().toLowerCase();
    final cycles = _approvedCycles.where((cycle) {
      final employeeId = '${cycle['employee_user_id'] ?? ''}';
      final title = '${cycle['title'] ?? ''}';
      final description = '${cycle['description'] ?? ''}';
      final employee = '${cycle['employee_name'] ?? ''}';
      final branch = '${cycle['branch_name'] ?? ''}';
      final priority = _taskPriorityKey(cycle['priority']);
      final active = cycle['active'] == true;
      final searchable = '$title $description $employee $branch'.toLowerCase();
      final statusMatches = switch (_statusFilter) {
        'all' || 'approved' => true,
        'in_progress' => active,
        'rejected' => !active,
        _ => false,
      };
      return (_employeeFilter == 'all' || employeeId == _employeeFilter) &&
          (_priorityFilter == 'all' || priority == _priorityFilter) &&
          (query.isEmpty || searchable.contains(query)) &&
          statusMatches;
    }).toList();
    if (cycles.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(22),
          child: Text(
            'لا توجد مهام وتقارير معتمدة لهذا الموظف حاليًا. عند اعتماد تقرير مهمة ستظهر دورته هنا تلقائيًا.',
            textAlign: TextAlign.right,
          ),
        ),
      );
    }
    return Column(
      children: cycles.map((cycle) {
        final active = cycle['active'] == true;
        final title = '${cycle['title'] ?? 'مهمة'}'.trim();
        final employee = '${cycle['employee_name'] ?? 'موظف'}'.trim();
        final branch = '${cycle['branch_name'] ?? 'كل الفروع'}'.trim();
        final next = '${cycle['next_issue_date'] ?? 'غير محدد'}';
        final last = '${cycle['last_issued_date'] ?? 'لم يصدر بعد'}';
        final count = '${cycle['issued_count'] ?? 0}';
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xFFDCE2E8)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF4F5F8),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w900, height: 1.25),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 7),
                  child: Divider(height: 1),
                ),
                Row(
                  textDirection: TextDirection.rtl,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'الموظف: $employee',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, height: 1.25),
                          ),
                          Text(
                            'الفرع: $branch',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10, height: 1.25),
                          ),
                          Text(
                            'الأخير: $last',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10, height: 1.25),
                          ),
                          Text(
                            'القادم: $next',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10, height: 1.25),
                          ),
                          Text(
                            'عدد الإصدارات: $count',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: AppColors.muted, fontSize: 9, height: 1.25),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      textDirection: TextDirection.rtl,
                      children: [
                        IconButton(
                          tooltip: active ? 'إصدار مهمة الآن' : 'الدورة متوقفة',
                          onPressed: active ? () => _issueApprovedCycleNow(cycle) : null,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 42, height: 44),
                          icon: Icon(Icons.add_task, size: 30, color: active ? AppColors.navy : AppColors.muted),
                        ),
                        IconButton(
                          tooltip: 'تخصيص الإصدار القادم',
                          onPressed: active ? () => _openApprovedCycleEditor(cycle) : null,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 42, height: 44),
                          icon: Icon(Icons.edit_note, size: 31, color: active ? AppColors.navy : AppColors.muted),
                        ),
                        IconButton(
                          tooltip: active ? 'إيقاف الدورة' : 'استئناف الدورة',
                          onPressed: () => _toggleApprovedCycle(cycle),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 42, height: 44),
                          icon: Icon(active ? Icons.pause : Icons.play_arrow, size: 30, color: active ? AppColors.navy : AppColors.green),
                        ),
                        IconButton(
                          tooltip: active ? 'دورة نشطة · $count إصدارات' : 'دورة متوقفة',
                          onPressed: null,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 42, height: 44),
                          icon: Icon(Icons.repeat_one, size: 30, color: active ? Colors.green : AppColors.muted),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _officialCell(
    String text, {
    bool bold = false,
    Color? background,
    bool singleLine = false,
  }) =>
      Container(
        color: background,
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        alignment: Alignment.centerRight,
        child: Text(
          text.trim().isEmpty ? '—' : text,
          textAlign: TextAlign.right,
          softWrap: !singleLine,
          maxLines: singleLine ? 1 : null,
          overflow: singleLine ? TextOverflow.ellipsis : TextOverflow.clip,
          style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.normal),
        ),
      );

  String _cleanOfficialOutput(String title, String output) {
    final cleanTitle = title.trim();
    final cleanOutput = output.trim();
    if (cleanOutput.isEmpty || cleanOutput == cleanTitle) return '—';
    return cleanOutput;
  }

  Widget _officialStatusChip(String statusKey, String label) {
    final style = switch (statusKey) {
      'in_progress' => (Icons.autorenew, const Color(0xff9a6700), const Color(0xfffff4cc)),
      'submitted' => (Icons.fact_check_outlined, const Color(0xff1565c0), const Color(0xffe5f0ff)),
      'approved' => (Icons.verified_outlined, const Color(0xff137333), const Color(0xffe5f5e9)),
      'rejected' => (Icons.replay_outlined, const Color(0xffb3261e), const Color(0xffffe9e7)),
      'late' => (Icons.schedule_outlined, const Color(0xffb3261e), const Color(0xffffe9e7)),
      _ => (Icons.fiber_new_outlined, AppColors.navy, const Color(0xffeaf1f8)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: style.$3,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        textDirection: Directionality.of(context),
        children: [
          Icon(style.$1, size: 15, color: style.$2),
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 112),
            child: Text(
              label,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: style.$2, fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  String _replaceOfficialRow(
    String description, {
    required String time,
    required String title,
    required String output,
  }) {
    final row = 'صف الجدول: ${time.trim()} | ${title.trim()} | ${output.trim()}';
    final rowPattern = RegExp(r'^صف الجدول:\s*.*$', multiLine: true);
    if (rowPattern.hasMatch(description)) {
      return description.replaceFirst(rowPattern, row);
    }
    final lines = description.split('\n').map((line) {
      if (line.startsWith('الوقت المحدد:')) return 'الوقت المحدد: ${time.trim()}';
      if (line.startsWith('المخرج المطلوب:')) return 'المخرج المطلوب: ${output.trim()}';
      return line;
    }).toList();
    return lines.join('\n');
  }

  Future<Map<String, String>?> _editOfficialRowDialog(
    Map<String, dynamic> row,
  ) async {
    final timeController = TextEditingController(text: _displayTaskTableTime(row['time']));
    final titleController = TextEditingController(text: '${row['title'] ?? ''}');
    final outputController = TextEditingController(
      text: row['output'] == '—' ? '' : '${row['output'] ?? ''}',
    );
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تعديل بيانات صف المهمة'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: timeController,
                  textDirection: TextDirection.rtl,
                  decoration: const InputDecoration(labelText: 'الوقت'),
                ),
                TextField(
                  controller: titleController,
                  maxLines: 2,
                  textDirection: TextDirection.rtl,
                  decoration: const InputDecoration(labelText: 'المهمة'),
                ),
                TextField(
                  controller: outputController,
                  maxLines: 2,
                  textDirection: TextDirection.rtl,
                  decoration: const InputDecoration(labelText: 'المخرج'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('إلغاء'),
            ),
            FilledButton.icon(
              onPressed: () {
                final title = titleController.text.trim();
                if (title.isEmpty) return;
                Navigator.of(dialogContext).pop({
                  'time': timeController.text.trim(),
                  'title': title,
                  'output': outputController.text.trim(),
                });
              },
              icon: const Icon(Icons.save_outlined),
              label: const Text('حفظ التعديلات'),
            ),
          ],
        ),
      ),
    );
    timeController.dispose();
    titleController.dispose();
    outputController.dispose();
    return result;
  }

  Future<void> _editOfficialRow(Map<String, dynamic> row) async {
    if (!_canEditOfficialTasks) return;
    final task = row['_task'];
    final organizationId = '${task is Map ? task['organization_id'] ?? _organizationId ?? '' : _organizationId ?? ''}';
    final taskId = '${row['taskId'] ?? ''}';
    if (taskId.isEmpty || organizationId.isEmpty) return;
    final values = await _editOfficialRowDialog(row);
    if (values == null || !mounted) return;
    try {
      final description = _replaceOfficialRow(
        '${task is Map ? task['description'] ?? '' : ''}',
        time: values['time'] ?? '',
        title: values['title'] ?? '',
        output: values['output'] ?? '',
      );
      await Supabase.instance.client.rpc(
        'admin_update_task',
        params: {
          'p_organization_id': organizationId,
          'p_task_id': taskId,
          'p_title': values['title'],
          'p_description': description,
          'p_due_at': null,
          'p_priority': task is Map ? '${task['priority'] ?? 'normal'}' : 'normal',
        },
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم حفظ تعديلات صف المهمة')),
        );
      }
    } catch (error) {
      if (!mounted) return;
      final message = 'تعذر حفظ التعديل: ${userErrorMessage(error, fallback: 'تحقق من البيانات والصلاحية ثم حاول مرة أخرى.')}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _showOfficialTextCard({
    required String section,
    required String time,
    required String text,
    Map<String, dynamic>? row,
  }) async {
    final clean = text.trim();
    if (clean.isEmpty || clean == '—') return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        clipBehavior: Clip.antiAlias,
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFFF8FBFA),
              border: Border.all(color: const Color(0xFFD8E4E0)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
                  color: AppColors.navy,
                  child: Row(
                    children: [
                      const Icon(Icons.description_outlined, color: Colors.white),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          section,
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      const Icon(Icons.schedule_outlined, size: 17, color: AppColors.muted),
                      const SizedBox(width: 5),
                      Text(
                        'الوقت: ${_displayTaskTableTime(time.trim().isEmpty ? 'غير محدد' : time.trim())}',
                        textAlign: TextAlign.right,
                        style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                Container(
                  margin: const EdgeInsets.fromLTRB(18, 4, 18, 14),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE0EAE7)),
                  ),
                  child: Text(
                    clean,
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 16, height: 1.65, color: AppColors.navy),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
                  child: Row(
                    children: [
                      if (_canEditOfficialTasks && row != null)
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              Navigator.of(dialogContext).pop();
                              await _editOfficialRow(row);
                            },
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('تعديل'),
                          ),
                        ),
                      if (_canEditOfficialTasks && row != null) const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          icon: const Icon(Icons.close),
                          label: const Text('إغلاق'),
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
    );
  }

  Widget _officialTextCell({
    required String section,
    required String time,
    required String text,
    Map<String, dynamic>? row,
  }) {
    final preview = text.trim().isEmpty ? '—' : text.trim();
    return InkWell(
      onTap: preview == '—'
          ? null
          : () => _showOfficialTextCard(section: section, time: time, text: text, row: row),
      child: _officialCell(preview),
    );
  }

  Widget _officialTableCard(List<Map<String, dynamic>> tasks) {
    // قد يكون أول سجل تقريرًا قديمًا أو صفًا مختصرًا لا يحتوي بيانات الجدول
    // الموحد، بينما توجد البيانات الكاملة في سجل آخر للموظف نفسه. اختر السجل
    // الذي يحتوي أكبر عدد من الحقول الإدارية والدوام بدل الاعتماد على الترتيب.
    int completeness(Map<String, dynamic> task) {
      final description = '${task['description'] ?? ''}';
      const labels = [
        'الجدول الموحد الرسمي:',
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
    final orderedSources = [...tasks]
      ..sort((a, b) => completeness(b).compareTo(completeness(a)));
    final sourceTask = orderedSources.isEmpty ? <String, dynamic>{} : orderedSources.first;
    final firstDescription = '${sourceTask['description'] ?? ''}';
    String value(String label) {
      final line = firstDescription.split('\n').firstWhere(
        (item) => item.startsWith('$label:'),
        orElse: () => '',
      );
      return line.isEmpty ? '—' : line.substring(label.length + 1).trim();
    }
    final workHours = value('ساعات الدوام')
        .split('·')
        .map((item) => item.trim())
        .toList();
    String workHour(int index) => index < workHours.length ? workHours[index] : '—';
    final legacyWorkHours = workHours.length < 6 ||
        !workHour(2).startsWith('الفترة الأولى:');
    final firstPeriod = legacyWorkHours
        ? '—'
        : workHour(2).replaceFirst('الفترة الأولى:', '').trim();
    final breakPeriod = legacyWorkHours
        ? '—'
        : workHour(3).replaceFirst('الاستراحة:', '').trim();
    final secondPeriod = legacyWorkHours
        ? '—'
        : workHour(4).replaceFirst('الفترة الثانية:', '').trim();
    final weeklyException = legacyWorkHours
        ? workHour(2).replaceFirst('الاستثناء الأسبوعي:', '').trim()
        : workHour(5).replaceFirst('الاستثناء الأسبوعي:', '').trim();
    Widget compactField(String label, String fieldValue) => Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          color: const Color(0xFFF8FBFA),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.navy),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                fieldValue.trim().isEmpty ? '—' : fieldValue,
                textAlign: TextAlign.right,
                softWrap: true,
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        );

    Widget compactGrid(List<(String, String)> fields) {
      final items = [...fields];
      if (items.length.isOdd) items.add(('', ''));
      return Table(
        textDirection: Directionality.of(context),
        border: TableBorder.all(color: const Color(0xFFD8E4E0), width: 0.8),
        columnWidths: const {0: FlexColumnWidth(1), 1: FlexColumnWidth(1)},
        children: [
          for (var i = 0; i < items.length; i += 2)
            TableRow(
              children: [
                compactField(items[i].$1, items[i].$2),
                compactField(items[i + 1].$1, items[i + 1].$2),
              ],
            ),
        ],
      );
    }

    final employeeFields = <(String, String)>[
      ('المسمى الوظيفي', value('المسمى الوظيفي')),
      ('الفرع', value('الفرع')),
      ('تاريخ بدء التطبيق', value('تاريخ بدء التطبيق')),
      ('الهدف من الوظيفة', value('الهدف من الوظيفة')),
    ];
    final workFields = <(String, String)>[
      ('نوع الدوام', workHour(0)),
      ('الأيام', workHour(1)),
      ('الاستثناء الأسبوعي', weeklyException),
      if (firstPeriod != '—' && firstPeriod.isNotEmpty) ('الفترة الأولى', firstPeriod),
      if (breakPeriod != '—' && breakPeriod.isNotEmpty) ('الاستراحة', breakPeriod),
      if (secondPeriod != '—' && secondPeriod.isNotEmpty) ('الفترة الثانية', secondPeriod),
    ];
    final recommendations = value('التوصيات الإدارية') != '—'
        ? value('التوصيات الإدارية')
        : value('التعليمات');
    final detailFields = <(String, String)>[
      ('المسؤوليات الأساسية', value('المسؤوليات')),
      ('الصلاحيات', value('الصلاحيات')),
      ('التوصيات الإدارية', recommendations),
      ('مؤشرات تقييم الأداء', value('مؤشرات الأداء')),
      ('ملاحظات وتعليمات للإدارة أو الموظف', value('ملاحظات وتعليمات إضافية')),
    ];
    final officialRows = <Map<String, dynamic>>[];
    final rowPattern = RegExp(
      r'^صف الجدول:\s*(.*?)\s*\|\s*(.*?)\s*\|\s*(.*?)\s*$',
      multiLine: true,
    );
    for (final task in tasks) {
      final description = '${task['description'] ?? ''}';
      final matches = rowPattern.allMatches(description).toList();
      if (matches.isEmpty) {
        final timeLine = description.split('\n').firstWhere(
          (line) => line.startsWith('الوقت المحدد:'),
          orElse: () => 'الوقت المحدد: —',
        );
        final outputLine = description.split('\n').firstWhere(
          (line) => line.startsWith('المخرج المطلوب:'),
          orElse: () => 'المخرج المطلوب: —',
        );
          officialRows.add({
            'taskId': '${task['id'] ?? ''}',
            '_task': task,
            'time': _displayTaskTableTime(timeLine.replaceFirst('الوقت المحدد:', '').trim()),
            'title': '${task['title'] ?? 'مهمة'}',
            'output': _cleanOfficialOutput(
              '${task['title'] ?? 'مهمة'}',
              outputLine.replaceFirst('المخرج المطلوب:', ''),
            ),
            'statusKey': _normalizedStatus(task),
            'status': _taskStatusDisplayLabel(task),
          });
      } else {
        for (final match in matches) {
          officialRows.add({
            'taskId': '${task['id'] ?? ''}',
            '_task': task,
            'time': _displayTaskTableTime(match.group(1)?.trim() ?? 'غير محدد'),
            'title': match.group(2)?.trim() ?? '—',
            'output': _cleanOfficialOutput(
              match.group(2)?.trim() ?? '—',
              match.group(3)?.trim() ?? '',
            ),
            'statusKey': _normalizedStatus(task),
            'status': _taskStatusDisplayLabel(task),
          });
        }
      }
    }
    return Card(
      color: const Color(0xFFF8FBFA),
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFD8E4E0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              textDirection: Directionality.of(context),
              children: [
                const Expanded(
                  child: Text(
                    'المهام الحالية',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontWeight: FontWeight.w900, color: AppColors.navy),
                  ),
                ),
                IconButton(
                  tooltip: _officialHeaderCollapsed ? 'إظهار بيانات الموظف وساعات الدوام' : 'إخفاء بيانات الموظف وساعات الدوام',
                  onPressed: () => setState(() => _officialHeaderCollapsed = !_officialHeaderCollapsed),
                  icon: Icon(_officialHeaderCollapsed ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
                ),
                if (_canEditOfficialTasks)
                  IconButton(
                    tooltip: 'إضافة مهمة من المهام',
                    onPressed: _employeeFilter == 'all'
                        ? () => ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('حدد موظفًا أولًا لعرض جميع مهامه ضمن قسم المهام.'),
                              ),
                            )
                        : () async {
                            final action = await showModalBottomSheet<String>(
                              context: context,
                              useSafeArea: true,
                              builder: (sheetContext) => Directionality(
                                textDirection: Directionality.of(context),
                                child: SafeArea(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const ListTile(
                                        title: Text('إضافة إلى مهام الموظف', textAlign: TextAlign.right),
                                        subtitle: Text('اختر نوع الإضافة المطلوبة', textAlign: TextAlign.right),
                                      ),
                                      ListTile(
                                        leading: const Icon(Icons.add_task_outlined),
                                        title: const Text('مهمة جديدة', textAlign: TextAlign.right),
                                        subtitle: const Text('إنشاء مهمة مستقلة للموظف', textAlign: TextAlign.right),
                                        onTap: () => Navigator.of(sheetContext).pop('task'),
                                      ),
                                      const SizedBox(height: 8),
                                    ],
                                  ),
                                ),
                              ),
                            );
                            if (!mounted || action == null) return;
                            final route = Uri(
                              path: '/admin/unified-tasks',
                              queryParameters: {'employee': _employeeFilter},
                            ).toString();
                            await context.push(route);
                            if (mounted) await _load();
                          },
                    icon: const Icon(Icons.add, size: 25, color: AppColors.green),
                  ),
              ],
            ),
            if (!_officialHeaderCollapsed) ...[
              const SizedBox(height: 4),
              const Text(
                'بيانات الموظف والهدف',
                textAlign: TextAlign.right,
                style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
              ),
              const SizedBox(height: 5),
              compactGrid(employeeFields),
              const SizedBox(height: 8),
              const Text(
                'ساعات الدوام والاستثناء الأسبوعي',
                textAlign: TextAlign.right,
                style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
              ),
              const SizedBox(height: 5),
              compactGrid(workFields),
            ],
            const SizedBox(height: 8),
            Row(
              textDirection: Directionality.of(context),
              children: [
                const Expanded(
                  child: Text(
                    'قائمة المهام',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                  ),
                ),
                IconButton(
                  tooltip: _officialTasksCollapsed ? 'إظهار المهام' : 'إخفاء المهام',
                  onPressed: () => setState(() => _officialTasksCollapsed = !_officialTasksCollapsed),
                  icon: Icon(_officialTasksCollapsed ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
                ),
              ],
            ),
            if (!_officialTasksCollapsed) Table(
              textDirection: Directionality.of(context),
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: const {
                0: FlexColumnWidth(1.15),
                1: FlexColumnWidth(1.55),
                2: FlexColumnWidth(1.45),
                3: FlexColumnWidth(0.95),
              },
              border: TableBorder(
                horizontalInside: BorderSide(color: Color(0xFFD8E4E0), width: 0.8),
              ),
              children: [
                TableRow(
                  decoration: const BoxDecoration(color: Color(0xFFEAF1EF)),
                  children: [
                    _officialCell('الوقت', bold: true, background: const Color(0xFFEAF1EF), singleLine: true),
                    _officialCell('المهمة', bold: true, background: const Color(0xFFEAF1EF)),
                    _officialCell('المخرج', bold: true, background: const Color(0xFFEAF1EF)),
                    _officialCell('الحالة', bold: true, background: const Color(0xFFEAF1EF)),
                  ],
                ),
                ...officialRows.map(
                  (row) => TableRow(
                    children: [
                      _officialCell(_displayTaskTableTime(row['time']), singleLine: true),
                      _officialTextCell(
                        section: 'المهمة',
                        time: row['time'] ?? '—',
                        text: row['title'] ?? '—',
                        row: row,
                      ),
                      _officialTextCell(
                        section: 'المخرج',
                        time: row['time'] ?? '—',
                        text: row['output'] ?? '—',
                        row: row,
                      ),
                      Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
                        alignment: Alignment.center,
                        child: _officialStatusChip(row['statusKey'] ?? 'pending', row['status'] ?? 'جديدة'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              textDirection: Directionality.of(context),
              children: [
                Expanded(
                  child: const Text(
                    'التفاصيل الإدارية',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                  ),
                ),
                IconButton(
                  tooltip: _administrativeDetailsCollapsed ? 'إظهار التفاصيل' : 'إخفاء التفاصيل',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    _administrativeDetailsCollapsed
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 19,
                    color: AppColors.navy,
                  ),
                  onPressed: () => setState(() {
                    _administrativeDetailsCollapsed = !_administrativeDetailsCollapsed;
                  }),
                ),
              ],
            ),
            if (!_administrativeDetailsCollapsed) ...[
              const SizedBox(height: 5),
              compactGrid(detailFields),
            ],
            const SizedBox(height: 6),
            Text(
              'التقرير اليومي: ${tasks.any((task) => task['report_required'] == true) ? 'نموذج جاهز مطلوب' : 'غير محدد'}',
              textAlign: TextAlign.right,
              style: const TextStyle(color: AppColors.muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _taskLedger(List<Map<String, dynamic>> tasks) {
    final ordered = [...tasks]
      ..sort((a, b) {
        final left = '${a['updated_at'] ?? a['due_at'] ?? a['created_at'] ?? ''}';
        final right = '${b['updated_at'] ?? b['due_at'] ?? b['created_at'] ?? ''}';
        return _ledgerOrder == 'oldest' ? left.compareTo(right) : right.compareTo(left);
      });
    if (ordered.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(28),
        child: Center(child: Text('لا توجد سجلات في كشف المهام المطابق للبحث والمرشحات.')),
      );
    }
    final completed = ordered
        .where((task) => {'approved', 'completed'}.contains(_normalizedStatus(task)))
        .length;
    final submitted = ordered.where((task) => _reportByTask['${task['id']}']?['status'] == 'submitted').length;
    final pending = ordered.length - completed;
    final late = ordered.where((task) {
      final status = _normalizedStatus(task);
      final due = DateTime.tryParse('${task['due_at'] ?? ''}');
      final done = {'approved', 'completed'}.contains(status);
      final completedAt = DateTime.tryParse(
        '${task['completed_at'] ?? (done ? task['updated_at'] ?? '' : '')}',
      );
      final completedLate =
          done && due != null && completedAt != null && completedAt.isAfter(due);
      return status == 'late' ||
          completedLate ||
          (!done && due != null && due.isBefore(DateTime.now()));
    }).length;
    return Card(
      color: const Color(0xFFF7FAFD),
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xFFD7E1EC)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            decoration: const BoxDecoration(
              color: AppColors.navy,
              borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
            ),
            child: Row(
              textDirection: TextDirection.rtl,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: const Color(0xFFC9A227).withValues(alpha: .16),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFC9A227).withValues(alpha: .55)),
                  ),
                  child: const Icon(Icons.fact_check_outlined, color: Color(0xFFC9A227)),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'سجل المهام',
                        textAlign: TextAlign.right,
                        style: TextStyle(fontWeight: FontWeight.w900, color: Colors.white, fontSize: 16),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'المهام والتقارير المحفوظة للرجوع والمراجعة',
                        textAlign: TextAlign.right,
                        style: TextStyle(color: Color(0xFFD8E6F5), fontSize: 11),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '${ordered.length}',
                  style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: GridView.count(
              crossAxisCount: 2,
              childAspectRatio: 3.15,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _ledgerSummaryChip('الإجمالي', ordered.length, Icons.receipt_long_outlined, AppColors.navy),
                _ledgerSummaryChip('مكتملة', completed, Icons.verified_outlined, AppColors.green),
                _ledgerSummaryChip('بانتظار المراجعة', submitted, Icons.fact_check_outlined, const Color(0xFFB7791F)),
                _ledgerSummaryChip('غير مكتملة', pending, Icons.pending_actions_outlined, const Color(0xFF64748B)),
                _ledgerSummaryChip('متأخرة', late, Icons.schedule_outlined, const Color(0xFFC2413A)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: DropdownButtonFormField<String>(
              value: _ledgerOrder,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'ترتيب السجل',
                prefixIcon: const Icon(Icons.sort_rounded, size: 20),
                isDense: true,
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
              items: const [
                DropdownMenuItem(value: 'latest', child: Text('الأحدث تحديثًا أولًا')),
                DropdownMenuItem(value: 'oldest', child: Text('الأقدم أولًا')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _ledgerOrder = value);
              },
            ),
          ),
          ..._ledgerEntries(ordered),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  List<Widget> _ledgerEntries(List<Map<String, dynamic>> ordered) {
    final groupingIdByTask = <String, String>{};
    for (final task in ordered) {
      final taskId = '${task['id'] ?? ''}';
      final reportTaskId = _consolidatedReportByTask[taskId];
      final cycleId = _cycleByTask[taskId];
      if (reportTaskId != null) {
        groupingIdByTask[taskId] = 'report:$reportTaskId';
      } else if (cycleId != null) {
        groupingIdByTask[taskId] = 'cycle:$cycleId';
      }
    }
    final buckets = groupTaskLedgerEntries(
      ordered,
      groupingIdByTask,
      groupApproved: _view == 'ledger' && _statusFilter == 'approved',
    );
    return buckets.map((bucket) {
      final groupId = bucket.groupId;
      return groupId == null
          ? _ledgerEntry(bucket.tasks.single)
          : _ledgerGroupEntry(groupId, bucket.tasks);
    }).toList();
  }

  Widget _ledgerGroupEntry(String cycleId, List<Map<String, dynamic>> members) {
    final expanded = _expandedLedgerGroups.contains(cycleId);
    final orderedMembers = [...members]..sort((a, b) {
      final left = '${a['updated_at'] ?? a['due_at'] ?? a['created_at'] ?? ''}';
      final right = '${b['updated_at'] ?? b['due_at'] ?? b['created_at'] ?? ''}';
      return left.compareTo(right);
    });
    final latest = members.map((task) {
      final report = _reportByTask['${task['id'] ?? ''}'];
      return '${report?['reviewed_at'] ?? task['updated_at'] ?? task['due_at'] ?? task['created_at'] ?? ''}';
    }).toList()..sort();
    final unifiedReports = <String, Set<String>>{};
    for (final task in members) {
      final taskId = '${task['id'] ?? ''}';
      final reportTaskId = _consolidatedReportByTask[taskId];
      if (reportTaskId != null) {
        unifiedReports.putIfAbsent(reportTaskId, () => <String>{}).add(taskId);
      }
    }
    final independentTasks = members.where((task) {
      final taskId = '${task['id'] ?? ''}';
      return _reportByTask[taskId] != null;
    }).toList();
    final reportCount = unifiedReports.length + independentTasks.length;
    final hasUnified = unifiedReports.isNotEmpty;
    final hasIndependent = independentTasks.isNotEmpty;
    final reportType = hasUnified && hasIndependent
        ? 'موحد ومستقل'
        : hasUnified
            ? 'موحد'
            : hasIndependent
                ? 'مستقل'
                : 'لا توجد تقارير';
    final title = _taskTitle(orderedMembers.first);
    final latestApproval = latest.isEmpty ? 'غير محدد' : _formatLedgerDate(latest.last);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFD8E4E0)),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() {
              if (expanded) {
                _expandedLedgerGroups.remove(cycleId);
              } else {
                _expandedLedgerGroups.add(cycleId);
              }
            }),
            child: Padding(
              padding: const EdgeInsets.all(11),
              child: Row(
                textDirection: TextDirection.rtl,
                children: [
                  const Icon(Icons.folder_copy_outlined, color: AppColors.green),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(title, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy)),
                        const SizedBox(height: 4),
                        Text('عدد المهام: ${members.length} · عدد التقارير: $reportCount · نوع التقرير: $reportType', textAlign: TextAlign.right, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                        Text('الحالة: معتمدة · آخر اعتماد: $latestApproval', textAlign: TextAlign.right, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.green)),
                      ],
                    ),
                  ),
                  Icon(expanded ? Icons.expand_less : Icons.expand_more, color: AppColors.navy),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1),
            if (hasUnified)
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 10, 12, 2),
                child: Align(alignment: Alignment.centerRight, child: Text('التقرير الموحد', style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy))),
              ),
            for (final entry in unifiedReports.entries)
              Container(
                margin: const EdgeInsets.fromLTRB(10, 9, 10, 2),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: const Color(0xFFF2F7FA), borderRadius: BorderRadius.circular(10)),
                child: Row(
                  textDirection: TextDirection.rtl,
                  children: [
                    const Icon(Icons.description_outlined, color: AppColors.navy),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        'التقرير الموحد · يغطي ${entry.value.length} مهمة · الحالة: ${_reportStatusLabel(_reportByTask[entry.key]?['status'])}',
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    TextButton(onPressed: () => context.push('/tasks/${entry.key}'), child: const Text('عرض التقرير الكامل')),
                  ],
                ),
              ),
            if (hasIndependent)
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 10, 12, 2),
                child: Align(alignment: Alignment.centerRight, child: Text('التقارير المستقلة', style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy))),
              ),
            for (final task in orderedMembers)
              _ledgerGroupTaskEntry(task, showIndependentReport: hasIndependent),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }

  Widget _ledgerGroupTaskEntry(
    Map<String, dynamic> task, {
    required bool showIndependentReport,
  }) {
    final taskId = '${task['id'] ?? ''}';
    final report = _reportByTask[taskId];
    final reportTaskId = _consolidatedReportByTask[taskId];
    final date = _formatLedgerDate(
      report?['reviewed_at'] ?? task['updated_at'] ?? task['due_at'] ?? task['created_at'],
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 7, 10, 0),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(border: Border.all(color: const Color(0xFFE5EAF0)), borderRadius: BorderRadius.circular(9)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_taskTitle(task), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700)),
          Text('التاريخ والوقت: $date · المهمة: معتمدة', textAlign: TextAlign.right, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
          if (reportTaskId == null)
            Text('التقرير: ${_reportStatusLabel(report?['status'])}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 11)),
          Wrap(
            alignment: WrapAlignment.start,
            textDirection: TextDirection.rtl,
            spacing: 6,
            children: [
              TextButton.icon(
                onPressed: () => context.push('/tasks/$taskId'),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('عرض المهمة'),
              ),
              if (showIndependentReport && report != null)
                TextButton.icon(
                  onPressed: () => context.push('/tasks/$taskId'),
                  icon: const Icon(Icons.description_outlined, size: 16),
                  label: const Text('عرض التقرير'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _ledgerSummaryChip(String label, int count, IconData icon, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(11),
      border: Border.all(color: color.withValues(alpha: .26)),
    ),
    child: Row(
      textDirection: TextDirection.rtl,
      children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            '$label: $count',
            textAlign: TextAlign.right,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
          ),
        ),
      ],
    ),
  );

  Widget _ledgerEntry(Map<String, dynamic> task) {
    final report = _reportByTask['${task['id']}'];
    final date = _formatLedgerDate(task['updated_at'] ?? task['due_at'] ?? task['created_at']);
    return InkWell(
      onTap: () => context.push('/tasks/${task['id']}'),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFD8E4E0)),
        ),
        child: Row(
          textDirection: TextDirection.rtl,
          children: [
            const Icon(Icons.receipt_long_outlined, color: AppColors.green),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_taskTitle(task), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy)),
                  const SizedBox(height: 3),
                  Text('التاريخ: $date', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  Text('المهمة: ${_taskStatusDisplayLabel(task)} · التقرير: ${_reportStatusLabel(report?['status'])}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12)),
                ],
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_left),
          ],
        ),
      ),
    );
  }

  String _formatLedgerDate(Object? raw) {
    final value = raw?.toString().trim() ?? '';
    if (value.isEmpty) return 'غير محدد';
    final parsed = DateTime.tryParse(value)?.toLocal();
    if (parsed == null) return value;
    return formatArabicDateTime(parsed);
  }

  String _reportStatusLabel(Object? status) => switch ('$status') {
    'submitted' => 'مرفوع للمراجعة',
    'approved' => 'معتمد',
    'returned' => 'معاد للاستكمال',
    _ => 'غير مرفوع',
  };
}
