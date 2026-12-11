import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme.dart';
import '../../core/offline_queue.dart';
import '../../core/task_cache.dart';
import '../../shared/app_shell.dart';
import '../../shared/ui_labels.dart';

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

class _LedgerApprovedGroup {
  _LedgerApprovedGroup({required this.key, required this.tasks});

  final String key;
  final List<Map<String, dynamic>> tasks;

  Map<String, dynamic> get first => tasks.first;
}

class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key, this.initialStatus, this.initialView});

  final String? initialStatus;
  final String? initialView;
  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen>
    with WidgetsBindingObserver {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _tasks = [];
  final Map<String, Map<String, dynamic>> _reportByTask = {};
  bool _showingCachedTasks = false;
  static const int _taskPageSize = 100;
  bool _serverHasMoreTasks = false;
  bool _cacheHasMoreTasks = false;
  bool _cacheComplete = false;
  bool _loadingTaskPage = false;
  int _nextTaskOffset = 0;
  int _nextCacheTaskOffset = 0;
  int _loadGeneration = 0;
  int _accountGeneration = 0;
  String? _accountId;
  String? _taskPageError;
  Future<bool>? _taskPageFuture;
  StreamSubscription<AuthState>? _authSubscription;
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
  final Set<String> _expandedLedgerGroups = <String>{};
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
    if (_sectionViews.contains(widget.initialView)) {
      _view = widget.initialView!;
    }
    const supportedStatuses = {'all', 'pending', 'in_progress', 'submitted', 'approved', 'rejected', 'late'};
    if (supportedStatuses.contains(widget.initialStatus)) {
      _statusFilter = widget.initialStatus!;
    }
    _accountId = Supabase.instance.client.auth.currentUser?.id;
    WidgetsBinding.instance.addObserver(this);
    _load();
    _loadTaskEditIdentity();
    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((state) {
      final nextAccountId = state.session?.user.id;
      if (nextAccountId == _accountId) return;
      _accountId = nextAccountId;
      _accountGeneration++;
      _loadGeneration++;
      if (!mounted) return;
      setState(() {
        _tasks = [];
        _reportByTask.clear();
        _employees = [];
        _approvedCycles = [];
        _organizationId = null;
        _canEditOfficialTasks = false;
        _canFilterEmployees = false;
        _employeeFilter = 'all';
        _loading = nextAccountId != null;
        _error = null;
        _showingCachedTasks = false;
        _serverHasMoreTasks = false;
        _cacheHasMoreTasks = false;
        _cacheComplete = false;
        _nextTaskOffset = 0;
        _nextCacheTaskOffset = 0;
        _loadingTaskPage = false;
        _taskPageFuture = null;
        _taskPageError = null;
      });
      if (nextAccountId != null) {
        _load();
        _loadTaskEditIdentity();
      }
    });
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
    _authSubscription?.cancel();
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
    final client = Supabase.instance.client;
    final uid = client.auth.currentUser?.id;
    final accountGeneration = _accountGeneration;
    final generation = ++_loadGeneration;
    bool isCurrent() =>
        mounted &&
        generation == _loadGeneration &&
        accountGeneration == _accountGeneration &&
        client.auth.currentUser?.id == uid;

    setState(() {
      _error = null;
      _taskPageError = null;
      _serverHasMoreTasks = false;
      _nextTaskOffset = 0;
      _loadingTaskPage = false;
      _taskPageFuture = null;
      if (_tasks.isEmpty) _loading = true;
    });

    if (uid != null && _tasks.isEmpty) {
      try {
        final cached = await TaskCache.loadPage(
          uid,
          offset: 0,
          limit: _taskPageSize,
        );
        if (!isCurrent()) return;
        if (cached != null) {
          setState(() {
            _tasks = _deduplicateVisibleTasks(
              cached.tasks
                  .where((task) => !_isStandaloneReportTask(task))
                  .toList(),
            );
            _showingCachedTasks = true;
            _cacheHasMoreTasks = cached.hasMore;
            _cacheComplete = cached.isComplete;
            _nextCacheTaskOffset = cached.offset + cached.tasks.length;
            _loading = false;
          });
        }
      } catch (_) {
        // Continue with the server if the local database is unavailable.
      }
    }

    try {
      final rawPage = await client
          .from('tasks')
          .select(
            'id,organization_id,branch_id,template_id,title,description,due_at,priority,status,report_required,report_form_snapshot_id,report_flow,assigned_to,assigned_at,received_at,opened_at,created_at,updated_at',
          )
          .isFilter('deleted_at', null)
          .order('due_at')
          .order('id')
          .range(0, _taskPageSize - 1);
      if (!isCurrent()) return;
      final rows = List<Map<String, dynamic>>.from(rawPage);
      final visibleRows = rows
          .where((task) => !_isStandaloneReportTask(task))
          .toList();
      final reports = await _reportsForTaskRows(client, rows);
      if (!isCurrent()) return;

      setState(() {
        _tasks = _deduplicateVisibleTasks(visibleRows);
        _reportByTask
          ..clear()
          ..addAll(reports);
        _showingCachedTasks = false;
        _serverHasMoreTasks = rows.length == _taskPageSize;
        _nextTaskOffset = rows.length;
        _cacheHasMoreTasks = false;
        _cacheComplete = !_serverHasMoreTasks;
        _taskPageError = null;
        _loading = false;
      });

      if (uid != null) {
        await TaskCache.upsertTasks(
          uid,
          rows,
          positionOffset: 0,
          markIncomplete: _serverHasMoreTasks,
          markComplete: !_serverHasMoreTasks,
        );
        if (!_serverHasMoreTasks) await TaskCache.save(uid, rows);
        if (!isCurrent()) return;
        await OfflineQueue.flush();
        _pendingCount = await OfflineQueue.pendingCount();
        _failedCount = await OfflineQueue.failedCount();
      }
      if (_requiresCompleteTaskSet) await _ensureAllTaskPages();
    } catch (_) {
      if (!isCurrent()) return;
      if (_tasks.isEmpty) {
        final cached = uid == null
            ? null
            : await TaskCache.loadPage(
                uid,
                offset: 0,
                limit: _taskPageSize,
              );
        if (!isCurrent()) return;
        if (cached != null) {
          setState(() {
            _tasks = _deduplicateVisibleTasks(
              cached.tasks
                  .where((task) => !_isStandaloneReportTask(task))
                  .toList(),
            );
            _showingCachedTasks = true;
            _cacheHasMoreTasks = cached.hasMore;
            _cacheComplete = cached.isComplete;
            _nextCacheTaskOffset = cached.offset + cached.tasks.length;
          });
        } else {
          _error = 'تعذر تحميل المهام. تحقق من الاتصال وصلاحيات حسابك.';
        }
      }
      if (_showingCachedTasks && !_cacheComplete) {
        _taskPageError =
            'النسخة المحلية غير مكتملة؛ اتصل بالإنترنت لإكمال تحميل المهام قبل اعتماد نتائج الفلترة.';
      } else if (_requiresCompleteTaskSet) {
        _taskPageError =
            'تعذر تحديث سجل المهام كاملًا؛ قد لا تشمل النتائج المعروضة كل السجلات.';
      }
    } finally {
      if (isCurrent()) setState(() => _loading = false);
    }
  }

  bool get _hasMoreTaskPages =>
      _showingCachedTasks ? _cacheHasMoreTasks : _serverHasMoreTasks;

  bool get _requiresCompleteTaskSet =>
      _view != 'tasks' ||
      _search.trim().isNotEmpty ||
      _statusFilter != 'all' ||
      _priorityFilter != 'all' ||
      _employeeFilter != 'all';

  Future<Map<String, Map<String, dynamic>>> _reportsForTaskRows(
    SupabaseClient client,
    List<Map<String, dynamic>> rows,
  ) async {
    final ids = rows
        .map((row) => '${row['id'] ?? ''}')
        .where((id) => id.isNotEmpty)
        .toList();
    if (ids.isEmpty) return {};
    final reportsByTask = <String, Map<String, dynamic>>{};
    for (var offset = 0; ; offset += 500) {
      final reports = await client
          .from('task_reports')
          .select('id,task_id,status,submitted_at,reviewed_at,review_note')
          .inFilter('task_id', ids)
          .order('submitted_at', ascending: false)
          .range(offset, offset + 499);
      for (final report in (reports as List).whereType<Map>()) {
        final taskId = '${report['task_id'] ?? ''}';
        if (taskId.isNotEmpty && !reportsByTask.containsKey(taskId)) {
          reportsByTask[taskId] = Map<String, dynamic>.from(report);
        }
      }
      if (reports.length < 500) break;
    }
    return reportsByTask;
  }

  Future<bool> _ensureAllTaskPages() async {
    while (mounted && _hasMoreTaskPages) {
      final loaded = await _loadNextTaskPage();
      if (!loaded) break;
    }
    final complete =
        !_hasMoreTaskPages && (!_showingCachedTasks || _cacheComplete);
    if (mounted) {
      setState(() {
        _taskPageError = complete
            ? null
            : _showingCachedTasks
            ? 'النسخة المحلية لا تحتوي على كامل السجل؛ اتصل بالإنترنت لإكمال المزامنة قبل اعتماد نتائج الفلترة.'
            : 'لم يكتمل تحميل كل الصفحات؛ أعد المحاولة قبل اعتماد النتائج.';
      });
    }
    return complete;
  }

  Future<bool> _loadNextTaskPage() {
    final active = _taskPageFuture;
    if (active != null) return active;
    final future = _loadNextTaskPageImpl();
    _taskPageFuture = future;
    return future.whenComplete(() {
      if (identical(_taskPageFuture, future)) _taskPageFuture = null;
    });
  }

  Future<bool> _loadNextTaskPageImpl() async {
    final client = Supabase.instance.client;
    final uid = client.auth.currentUser?.id;
    final accountGeneration = _accountGeneration;
    final generation = _loadGeneration;
    bool isCurrent() =>
        mounted &&
        generation == _loadGeneration &&
        accountGeneration == _accountGeneration &&
        client.auth.currentUser?.id == uid;

    if (uid == null || !_hasMoreTaskPages) return false;
    final fromCache = _showingCachedTasks;
    final offset = fromCache ? _nextCacheTaskOffset : _nextTaskOffset;
    setState(() {
      _loadingTaskPage = true;
      _taskPageError = null;
    });
    try {
      if (fromCache) {
        final page = await TaskCache.loadPage(
          uid,
          offset: offset,
          limit: _taskPageSize,
        );
        if (!isCurrent() || page == null) return false;
        final visibleRows = page.tasks
            .where((task) => !_isStandaloneReportTask(task))
            .toList();
        setState(() {
          _tasks = _deduplicateVisibleTasks([..._tasks, ...visibleRows]);
          _nextCacheTaskOffset = page.offset + page.tasks.length;
          _cacheHasMoreTasks = page.hasMore;
          _cacheComplete = page.isComplete;
        });
        return page.tasks.isNotEmpty || page.hasMore;
      }

      final rawPage = await client
          .from('tasks')
          .select(
            'id,organization_id,branch_id,template_id,title,description,due_at,priority,status,report_required,report_form_snapshot_id,report_flow,assigned_to,assigned_at,received_at,opened_at,created_at,updated_at',
          )
          .isFilter('deleted_at', null)
          .order('due_at')
          .order('id')
          .range(offset, offset + _taskPageSize - 1);
      if (!isCurrent()) return false;
      final rows = List<Map<String, dynamic>>.from(rawPage);
      final visibleRows = rows
          .where((task) => !_isStandaloneReportTask(task))
          .toList();
      final reports = await _reportsForTaskRows(client, rows);
      if (!isCurrent()) return false;

      final cachePosition = offset;
      setState(() {
        _tasks = _deduplicateVisibleTasks([..._tasks, ...visibleRows]);
        _reportByTask.addAll(reports);
        _nextTaskOffset = offset + rows.length;
        _serverHasMoreTasks = rows.length == _taskPageSize;
      });
      await TaskCache.upsertTasks(
        uid,
        rows,
        positionOffset: cachePosition,
        markIncomplete: _serverHasMoreTasks,
        markComplete: !_serverHasMoreTasks,
      );
      if (!isCurrent()) return false;
      return rows.isNotEmpty || _serverHasMoreTasks;
    } catch (_) {
      if (isCurrent()) {
        setState(() {
          _taskPageError = 'تعذر تحميل الصفحة التالية. أعد المحاولة.';
        });
      }
      return false;
    } finally {
      if (isCurrent()) setState(() => _loadingTaskPage = false);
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
            description.contains('يرجى تعبئة التقرير'));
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
      final key = '$assigned|$due|$title';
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
    final client = Supabase.instance.client;
    final uid = client.auth.currentUser?.id;
    final accountGeneration = _accountGeneration;
    try {
      final raw = await client.rpc('mobile_my_profile');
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
      if (!mounted ||
          accountGeneration != _accountGeneration ||
          client.auth.currentUser?.id != uid) return;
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
          ? raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() => _approvedCycles = rows);
    } catch (_) {
      if (mounted) setState(() => _approvedCycles = []);
    } finally {
      if (mounted) setState(() => _cyclesLoading = false);
    }
  }

  void _selectSection(String view, {bool loadCycles = true}) {
    if (_view == view) return;
    setState(() {
      _view = view;
      if (view == 'ledger') _statusFilter = 'pending';
      if (view == 'approved_cycles') _statusFilter = 'all';
    });
    if (loadCycles && view == 'approved_cycles') _loadApprovedCycles();
    if (view != 'tasks') unawaited(_ensureAllTaskPages());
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
      '/admin/unified-tasks?employee=${Uri.encodeComponent(employeeUserId)}',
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
    if (_statusFilter == 'submitted') {
      final taskId = '${task['id'] ?? ''}';
      final reportPendingReview = _reportByTask[taskId]?['status'] == 'submitted';
      return status == 'submitted' || reportPendingReview;
    }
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
    if (_view != 'tasks') unawaited(_ensureAllTaskPages());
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
      if (_requiresCompleteTaskSet) unawaited(_ensureAllTaskPages());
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
    if (_requiresCompleteTaskSet) unawaited(_ensureAllTaskPages());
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
      onSelected: (_) {
        setState(() => onSelected(value));
        if (_requiresCompleteTaskSet) unawaited(_ensureAllTaskPages());
      },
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
                      ],
                    ),
                    if (_view == 'approved_cycles')
                      _approvedCyclesCard()
                    else if (_view == 'ledger')
                      _taskLedger(visibleTasks)
                    else if (visibleTasks.isNotEmpty)
                      _officialTableCard(visibleTasks),
                    if (_view != 'approved_cycles' && _hasMoreTaskPages)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: OutlinedButton.icon(
                          onPressed: _loadingTaskPage
                              ? null
                              : () async {
                                  await _loadNextTaskPage();
                                  if (_requiresCompleteTaskSet) {
                                    await _ensureAllTaskPages();
                                  }
                                },
                          icon: _loadingTaskPage
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.expand_more),
                          label: Text(
                            _loadingTaskPage
                                ? 'جارٍ تحميل الصفحة…'
                                : 'تحميل المزيد من المهام',
                          ),
                        ),
                      ),
                    if (_taskPageError != null)
                      Card(
                        color: Colors.orange.shade50,
                        child: ListTile(
                          dense: true,
                          leading: const Icon(Icons.info_outline),
                          title: Text(
                            _taskPageError!,
                            textAlign: TextAlign.right,
                          ),
                          trailing: IconButton(
                            tooltip: 'إعادة المحاولة',
                            onPressed: _loadingTaskPage
                                ? null
                                : () => _load(),
                            icon: const Icon(Icons.refresh),
                          ),
                        ),
                      ),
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

  String _approvedCycleDate(Object? raw, {String fallback = 'غير محدد'}) {
    final value = '${raw ?? ''}'.trim();
    if (value.isEmpty || value == 'null') return fallback;
    final parsed = DateTime.tryParse(value);
    if (parsed == null) return value.split('T').first;
    final local = parsed.toLocal();
    return '${local.day.toString().padLeft(2, '0')}-${local.month.toString().padLeft(2, '0')}-${local.year}';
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
        final title = '${cycle['next_issue_title'] ?? cycle['title'] ?? 'مهمة'}'.trim();
        final employee = '${cycle['employee_name'] ?? 'موظف'}'.trim();
        final branch = '${cycle['branch_name'] ?? 'كل الفروع'}'.trim();
        final next = _approvedCycleDate(cycle['next_issue_date']);
        final last = _approvedCycleDate(
          cycle['last_issued_date'],
          fallback: 'لم يصدر بعد',
        );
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
                Text(
                  'الموظف: $employee  ·  الفرع: $branch',
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  'آخر إصدار: $last  ·  الإصدار القادم: $next  ·  الإصدارات: $count',
                  textAlign: TextAlign.right,
                  style: const TextStyle(color: AppColors.muted, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Row(
                  textDirection: TextDirection.rtl,
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    IconButton(
                      tooltip: active ? 'إصدار مهمة الآن' : 'الدورة متوقفة',
                      onPressed: active ? () => _issueApprovedCycleNow(cycle) : null,
                      icon: Icon(
                        Icons.add_task,
                        size: 31,
                        color: active ? AppColors.navy : AppColors.muted,
                      ),
                    ),
                    IconButton(
                      tooltip: active ? 'إيقاف الدورة' : 'استئناف الدورة',
                      onPressed: () => _toggleApprovedCycle(cycle),
                      icon: Icon(
                        active ? Icons.pause : Icons.play_arrow,
                        size: 30,
                        color: active ? AppColors.navy : AppColors.green,
                      ),
                    ),
                    IconButton(
                      tooltip: 'تخصيص الإصدار القادم',
                      onPressed: active ? () => _openApprovedCycleEditor(cycle) : null,
                      icon: Icon(
                        Icons.edit_note,
                        size: 32,
                        color: active ? AppColors.navy : AppColors.muted,
                      ),
                    ),
                    IconButton(
                      tooltip: active ? 'دورة نشطة' : 'دورة متوقفة',
                      onPressed: null,
                      icon: Icon(
                        active ? Icons.autorenew : Icons.pause_circle_outline,
                        size: 32,
                        color: active ? Colors.green : AppColors.muted,
                      ),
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
      final raw = error.toString();
      final message = raw.contains('management_role_required')
          ? 'لا تملك صلاحية تعديل المهام.'
          : raw.contains('task_not_found')
          ? 'المهمة غير موجودة أو لم تعد متاحة.'
          : 'تعذر حفظ التعديل: $raw';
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
                        : () => context.push(
                              Uri(
                                path: '/admin/unified-tasks',
                                queryParameters: {'employee': _employeeFilter},
                              ).toString(),
                            ),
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

  bool _isUnifiedLedgerTask(Map<String, dynamic> task) {
    final title = '${task['title'] ?? ''}'.trim();
    final description = '${task['description'] ?? ''}';
    return description.contains('الجدول الموحد الرسمي:') ||
        title.startsWith('الجدول الموحد -');
  }

  String _ledgerReportKind(Map<String, dynamic> task) {
    if (_isUnifiedLedgerTask(task)) return 'موحد';
    if (task['report_required'] == true ||
        task['report_form_snapshot_id'] != null) {
      return 'مستقل';
    }
    return 'بدون تقرير';
  }

  String _approvedLedgerGroupKey(Map<String, dynamic> task) {
    final title = _taskTitle(task).trim().toLowerCase();
    final assigned = '${task['assigned_to'] ?? ''}'.trim();
    final branch = '${task['branch_id'] ?? ''}'.trim();
    final template = '${task['template_id'] ?? ''}'.trim();
    return '$title|$assigned|$branch|$template|${_ledgerReportKind(task)}';
  }

  List<Object> _ledgerRows(List<Map<String, dynamic>> ordered) {
    final rows = <Object>[];
    final groups = <String, _LedgerApprovedGroup>{};
    for (final task in ordered) {
      final approved = {'approved', 'completed'}
          .contains(_normalizedStatus(task));
      if (!approved) {
        rows.add(task);
        continue;
      }
      final key = _approvedLedgerGroupKey(task);
      final group = groups[key];
      if (group == null) {
        groups[key] = _LedgerApprovedGroup(key: key, tasks: [task]);
        rows.add(groups[key]!);
      } else {
        group.tasks.add(task);
      }
    }
    return rows;
  }

  String _ledgerGroupReportLabel(List<Map<String, dynamic>> tasks) {
    final kinds = tasks.map(_ledgerReportKind).toSet();
    if (kinds.length == 1) {
      final kind = kinds.first;
      return kind == 'بدون تقرير' ? kind : 'تقرير $kind';
    }
    return 'تقارير موحدة ومستقلة';
  }

  Widget _approvedLedgerGroupEntry(_LedgerApprovedGroup group) {
    final first = group.first;
    final expanded = _expandedLedgerGroups.contains(group.key);
    final orderedTasks = [...group.tasks]
      ..sort((a, b) {
        final left = '${a['updated_at'] ?? a['due_at'] ?? a['created_at'] ?? ''}';
        final right = '${b['updated_at'] ?? b['due_at'] ?? b['created_at'] ?? ''}';
        return _ledgerOrder == 'oldest'
            ? left.compareTo(right)
            : right.compareTo(left);
      });
    final latest = orderedTasks.first;
    final date = _formatLedgerDate(
      latest['updated_at'] ?? latest['due_at'] ?? latest['created_at'],
    );
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFD8E4E0)),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() {
              if (expanded) {
                _expandedLedgerGroups.remove(group.key);
              } else {
                _expandedLedgerGroups.add(group.key);
              }
            }),
            child: Padding(
              padding: const EdgeInsets.all(11),
              child: Row(
                textDirection: TextDirection.rtl,
                children: [
                  Icon(
                    expanded ? Icons.folder_open_outlined : Icons.folder_outlined,
                    color: AppColors.green,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _taskTitle(first),
                          textAlign: TextAlign.right,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: AppColors.navy,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'عدد المهام المعتمدة: ${group.tasks.length} · ${_ledgerGroupReportLabel(group.tasks)}',
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontSize: 12),
                        ),
                        Text(
                          'آخر اعتماد: $date',
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontSize: 12, color: AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(expanded ? Icons.expand_less : Icons.chevron_left),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 8, 7),
              child: Column(
                children: orderedTasks
                    .map((task) => _ledgerEntry(task, nested: true))
                    .toList(),
              ),
            ),
        ],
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
          for (final row in _ledgerRows(ordered))
            row is _LedgerApprovedGroup
                ? _approvedLedgerGroupEntry(row)
                : _ledgerEntry(row as Map<String, dynamic>),
          const SizedBox(height: 6),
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

  Widget _ledgerEntry(Map<String, dynamic> task, {bool nested = false}) {
    final report = _reportByTask['${task['id']}'];
    final date = _formatLedgerDate(task['updated_at'] ?? task['due_at'] ?? task['created_at']);
    return InkWell(
      onTap: () => context.push('/tasks/${task['id']}'),
      child: Container(
        margin: EdgeInsets.symmetric(horizontal: nested ? 2 : 10, vertical: 4),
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
