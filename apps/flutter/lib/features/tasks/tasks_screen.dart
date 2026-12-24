import 'dart:async';
import 'dart:typed_data';

import 'package:alshaeri_mobile/shared/task_display_text.dart';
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
import 'task_display_window.dart';
import '../../shared/task_delay.dart';
import 'task_ledger_grouping.dart';
import 'task_report_display.dart';
import '../../shared/app_shell.dart';
import '../../shared/offline_banner.dart';
import '../../shared/user_error_messages.dart';
import '../../shared/form_widgets.dart';
import '../../shared/report_pdf_theme.dart';

String _displayTaskTableTime(Object? raw) {
  final value = raw?.toString().trim() ?? '';
  if (value.isEmpty || value == '—' || value == 'غير محدد') return value;
  String one(String input) {
    final match = RegExp(
      r'^(\d{1,2}):(\d{2})\s*([صم]|am|pm)?$',
      caseSensitive: false,
    ).firstMatch(input.trim());
    if (match == null) return input.trim();
    var hour = int.tryParse(match.group(1)!) ?? 0;
    final minute = match.group(2)!;
    final marker = match.group(3)?.toLowerCase();
    final isPm =
        marker == 'م' || marker == 'pm' || (marker == null && hour >= 12);
    if (marker != null) hour = hour % 12;
    final displayHour = hour % 12 == 0 ? 12 : hour % 12;
    return '$displayHour:$minute ${isPm ? 'م' : 'ص'}';
  }

  final parts = value
      .replaceAll('إلى', '-')
      .replaceAll('الى', '-')
      .replaceAll('–', '-')
      .split(RegExp(r'\s*-\s*'));
  return parts.length > 1
      ? '${one(parts.first)} - ${one(parts.last)}'
      : one(value);
}

String _taskPdfExportDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

String _taskPriorityKey(Object? value) {
  switch ('$value'.trim().toLowerCase()) {
    case 'low':
      return 'low';
    case 'high':
    case 'important':
      return 'high';
    case 'urgent':
    case 'critical':
      return 'urgent';
    default:
      return 'normal';
  }
}

class TasksScreen extends StatefulWidget {
  const TasksScreen({
    super.key,
    this.initialStatus,
    this.initialView,
    this.showAllEmployees = false,
  });

  final String? initialStatus;
  final String? initialView;
  final bool showAllEmployees;
  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenSnapshot {
  const _TasksScreenSnapshot({
    required this.tasks,
    required this.view,
    required this.statusFilters,
    required this.priorityFilter,
    required this.employeeFilter,
    required this.search,
    required this.hasLoadedOnce,
  });

  final List<Map<String, dynamic>> tasks;
  final String view;
  final Map<String, String> statusFilters;
  final String priorityFilter;
  final String employeeFilter;
  final String search;
  final bool hasLoadedOnce;
}

class _TasksScreenState extends State<TasksScreen> with WidgetsBindingObserver {
  static const int _taskPageSize = 100;
  static const double _a4PageWidth = 794;
  static const double _a4PageHeight = 1123;
  static final Map<String, Map<String, String>> _rememberedStatusFilters = {};
  static final Map<String, _TasksScreenSnapshot> _rememberedScreens = {};
  String? _filterStorageKey;
  bool _loading = true;
  bool _identityLoaded = false;
  bool _hasLoadedOnce = false;
  bool _refreshing = false;
  String? _error;
  List<Map<String, dynamic>> _tasks = [];
  final TaskDisplayWindow _taskDisplayWindow = TaskDisplayWindow();
  final TaskDisplayWindow _approvedDisplayWindow = TaskDisplayWindow();
  final TaskDisplayWindow _reportDisplayWindow = TaskDisplayWindow();
  final Map<String, Map<String, dynamic>> _reportByTask = {};
  final Map<String, String> _cycleByTask = {};
  final Map<String, Future<List<EmployeeReportFormDetail>>>
  _employeeReportDetailsByEmployee = {};
  final Map<String, String> _employeeReportTaskSetKeyByEmployee = {};
  final Map<String, int> _employeeApprovedFormCounts = {};
  final Set<String> _expandedLedgerGroups = {};
  final Set<String> _expandedRolledUnifiedTaskGroups = {};
  bool _showingCachedTasks = false;
  bool _isOffline = false;
  final TextEditingController _searchController = TextEditingController();
  String _search = '';
  final Map<String, String> _statusFilterByView = {
    'tasks': 'all',
    'ledger': 'pending',
    'report_log': 'all',
    'approved_cycles': 'all',
  };
  String get _statusFilter => _statusFilterByView[_view] ?? 'all';
  String _priorityFilter = 'all';
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  StreamSubscription<dynamic>? _authSubscription;
  RealtimeChannel? _tasksChannel;
  Timer? _taskReloadDebounce;
  Future<void>? _loadFuture;
  bool _reloadRequested = false;
  int _pendingCount = 0;
  int _failedCount = 0;
  bool _queueBusy = false;
  bool _loadingTaskPage = false;
  bool _a4Mode = false;
  bool _a4InitialScaleSet = false;
  bool _a4IsZoomed = false;
  Size? _a4ViewportSize;
  final TransformationController _a4TransformationController =
      TransformationController();
  bool _serverHasMoreTasks = false;
  bool _cacheHasMoreTasks = false;
  bool _cacheComplete = true;
  int _nextTaskOffset = 0;
  int _nextCacheTaskOffset = 0;
  int _accountGeneration = 0;
  int _taskPagingGeneration = 0;
  Future<void>? _taskPageFuture;
  String? _taskPageError;
  String _view = 'tasks';
  String _ledgerOrder = 'oldest';
  bool _openingLedgerDetails = false;
  bool _officialHeaderCollapsed = true;
  bool _officialTasksCollapsed = false;
  String? _organizationId;
  String _currentEmployeeName = '';
  bool _canEditOfficialTasks = false;
  bool _canFilterEmployees = false;
  String _employeeFilter = '';
  DateTime? _employeeReportStartDate;
  DateTime _employeeReportEndDate = DateTime.now();
  List<Map<String, dynamic>> _employees = [];
  List<Map<String, dynamic>> _approvedCycles = [];
  bool _cyclesLoading = false;
  bool _approvedCyclesLoaded = false;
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
    _filterStorageKey = Supabase.instance.client.auth.currentUser?.id;
    final rememberedScreen = _filterStorageKey == null
        ? null
        : _rememberedScreens[_filterStorageKey];
    if (rememberedScreen != null) {
      _tasks = rememberedScreen.tasks.take(_taskPageSize)
          .map((task) => Map<String, dynamic>.from(task))
          .toList();
      _serverHasMoreTasks = rememberedScreen.tasks.length > _taskPageSize;
      _nextTaskOffset = _tasks.length;
      _view = rememberedScreen.view;
      _statusFilterByView.addAll(rememberedScreen.statusFilters);
      _priorityFilter = rememberedScreen.priorityFilter;
      _employeeFilter = rememberedScreen.employeeFilter;
      if (_employeeFilter == 'all') _employeeFilter = '';
      _search = rememberedScreen.search;
      _searchController.text = _search;
      _hasLoadedOnce = rememberedScreen.hasLoadedOnce;
      _loading = !_hasLoadedOnce;
    }
    final rememberedFilters = _filterStorageKey == null
        ? null
        : _rememberedStatusFilters[_filterStorageKey];
    if (rememberedFilters != null) {
      _statusFilterByView.addAll(rememberedFilters);
    }
    if (widget.showAllEmployees) _employeeFilter = '';
    const supportedStatuses = {
      'all',
      'pending',
      'in_progress',
      'submitted',
      'approved',
      'rejected',
      'late',
    };
    const supportedViews = {'tasks', 'ledger'};
    final requestedView = widget.initialView;
    if (supportedViews.contains(requestedView)) {
      _view = requestedView!;
      if (supportedStatuses.contains(widget.initialStatus)) {
        _statusFilterByView[_view] = widget.initialStatus!;
      }
    } else if (rememberedScreen == null &&
        supportedStatuses.contains(widget.initialStatus)) {
      _statusFilterByView['tasks'] = widget.initialStatus!;
    }
    WidgetsBinding.instance.addObserver(this);
    _load();
    _loadTaskEditIdentity();
    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((
      state,
    ) {
      final nextUid = state.session?.user.id;
      if (nextUid == _filterStorageKey || !mounted) return;
      _accountGeneration++;
      _filterStorageKey = nextUid;
      setState(() {
        _tasks = [];
        _reportByTask.clear();
        _cycleByTask.clear();
        _employeeReportDetailsByEmployee.clear();
        _employeeReportTaskSetKeyByEmployee.clear();
        _employeeApprovedFormCounts.clear();
        _approvedCycles = [];
        _approvedCyclesLoaded = false;
        _hasLoadedOnce = false;
        _showingCachedTasks = false;
        _loading = true;
        _refreshing = false;
        _error = null;
        _view = 'tasks';
        _search = '';
        _searchController.clear();
        _statusFilterByView
          ..clear()
          ..addAll({
            'tasks': 'all',
            'ledger': 'pending',
            'report_log': 'all',
            'approved_cycles': 'all',
          });
        _priorityFilter = 'all';
        _employeeFilter = '';
        _employees = [];
        _organizationId = null;
        _currentEmployeeName = '';
        _canFilterEmployees = false;
        _canEditOfficialTasks = false;
        _serverHasMoreTasks = false;
        _cacheHasMoreTasks = false;
        _cacheComplete = true;
        _nextTaskOffset = 0;
        _nextCacheTaskOffset = 0;
        _taskPageError = null;
        _taskPagingGeneration++;
        _loadingTaskPage = false;
        _taskPageFuture = null;
        _identityLoaded = false;
      });
      _loadTaskEditIdentity();
      _load();
    });
    _tasksChannel =
        Supabase.instance.client
            .channel('tasks-screen-${identityHashCode(this)}')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'tasks',
              callback: (_) {
                if (mounted) {
                  _approvedCyclesLoaded = false;
                  _scheduleTaskReload();
                }
              },
            )
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'task_reports',
              callback: (_) {
                if (mounted) {
                  _approvedCyclesLoaded = false;
                  _scheduleTaskReload();
                }
              },
            )
          ..subscribe();
    final connectivity = Connectivity();
    connectivity.checkConnectivity().then(_handleConnectivityChange);
    _connectivitySubscription = connectivity.onConnectivityChanged.listen(
      _handleConnectivityChange,
    );
  }

  void _handleConnectivityChange(List<ConnectivityResult> results) {
    final offline = results.isEmpty ||
        results.every((result) => result == ConnectivityResult.none);
    if (!mounted) return;
    final wasOffline = _isOffline;
    if (offline && !_isOffline) setState(() => _isOffline = true);
    if (!offline) {
      if (wasOffline) unawaited(_load());
      unawaited(_flushQueue());
    }
  }

  @override
  void dispose() {
    final storageKey = _filterStorageKey;
    if (storageKey != null) {
      _rememberedStatusFilters[storageKey] = Map<String, String>.from(
        _statusFilterByView,
      );
      _rememberedScreens[storageKey] = _captureScreenSnapshot();
    }
    WidgetsBinding.instance.removeObserver(this);
    _connectivitySubscription?.cancel();
    _authSubscription?.cancel();
    _taskReloadDebounce?.cancel();
    _a4TransformationController.dispose();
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

  void _scheduleTaskReload() {
    _taskReloadDebounce?.cancel();
    _taskReloadDebounce = Timer(const Duration(milliseconds: 350), () {
      _taskReloadDebounce = null;
      if (mounted) _load();
    });
  }

  Future<void> _load() {
    _taskReloadDebounce?.cancel();
    _taskReloadDebounce = null;
    final current = _loadFuture;
    if (current != null) {
      _reloadRequested = true;
      return current;
    }
    final future = _drainTaskLoads();
    late final Future<void> tracked;
    tracked = future.whenComplete(() {
      if (identical(_loadFuture, tracked)) _loadFuture = null;
    });
    _loadFuture = tracked;
    return tracked;
  }

  Future<void> _drainTaskLoads() async {
    do {
      _reloadRequested = false;
      await _loadOnce();
    } while (_reloadRequested && mounted);
  }

  Future<void> _loadOnce() async {
    if (!mounted) return;
    final uid = Supabase.instance.client.auth.currentUser?.id;
    final generation = _accountGeneration;
    setState(() {
      _loading = _tasks.isEmpty && !_hasLoadedOnce;
      _refreshing = true;
      _error = null;
      _taskPageError = null;
      _taskPagingGeneration++;
      _loadingTaskPage = false;
      _taskPageFuture = null;
      _serverHasMoreTasks = false;
      _cacheHasMoreTasks = false;
      _cacheComplete = false;
      _nextTaskOffset = 0;
      _nextCacheTaskOffset = 0;
    });
    CachedTasksPage? cachedPage;
    if (uid != null) {
      cachedPage = await TaskCache.loadPage(
        uid,
        offset: 0,
        limit: _taskPageSize,
      );
      if (!mounted || generation != _accountGeneration) return;
      final page = cachedPage;
      if (page != null) {
        setState(() {
          _tasks = _deduplicateVisibleTasks(
            page.tasks
                .where((task) => !_isStandaloneReportTask(task))
                .toList(),
          );
          _recordTaskReports(page.tasks, clear: true);
          _showingCachedTasks = true;
          _hasLoadedOnce = true;
          _loading = false;
          _refreshing = true;
          _cacheHasMoreTasks = page.hasMore;
          _cacheComplete = page.isComplete;
          _nextCacheTaskOffset = page.offset + page.tasks.length;
        });
      }
    }
    if (!mounted) return;
    try {
      final client = Supabase.instance.client;
      final raw = await client.rpc(
        'list_visible_tasks',
        params: {
          'p_organization_id': null,
          'p_status': null,
          'p_assigned_to': null,
          'p_limit': _taskPageSize,
          'p_offset': 0,
        },
      );
      if (!mounted || generation != _accountGeneration ||
          Supabase.instance.client.auth.currentUser?.id != uid) return;
      final rows = (raw as List)
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      final visibleRows = _visibleTaskRows(rows);
      _tasks = _deduplicateVisibleTasks(visibleRows);
      _serverHasMoreTasks = rows.length == _taskPageSize;
      _nextTaskOffset = rows.length;
      _showingCachedTasks = false;
      _recordTaskReports(rows, clear: true);
      _employeeReportDetailsByEmployee.clear();
      _employeeReportTaskSetKeyByEmployee.clear();
      _employeeApprovedFormCounts.clear();
      _cycleByTask.clear();
      await _loadLedgerLinks(client, _tasks);
      if (!mounted || generation != _accountGeneration) return;
      _hasLoadedOnce = true;
      if (uid != null) {
        try {
          await TaskCache.upsertTasks(
            uid,
            _tasks,
            positionOffset: 0,
            markIncomplete: _serverHasMoreTasks,
          );
        } catch (_) {
          // The server page remains usable even when local storage is unavailable.
        }
      }
      if (!mounted || generation != _accountGeneration ||
          Supabase.instance.client.auth.currentUser?.id != uid) return;
      if (mounted) {
        setState(() {
          _loading = false;
          _refreshing = false;
          _error = null;
          _isOffline = false;
        });
      }
      final taskSetComplete = !_requiresCompleteTaskSet ||
          await _ensureAllTaskPages();
      if (_view == 'approved_cycles' &&
          _canFilterEmployees &&
          taskSetComplete) {
        await _loadApprovedCycles(force: true);
      }
      if (uid != null) {
        if (!_serverHasMoreTasks) await TaskCache.save(uid, _tasks);
        await OfflineQueue.flush();
        _pendingCount = await OfflineQueue.pendingCount();
        _failedCount = await OfflineQueue.failedCount();
      }
    } catch (error) {
      if (!mounted || generation != _accountGeneration ||
          Supabase.instance.client.auth.currentUser?.id != uid) return;
      if (await OfflineQueue.isNetworkError(error)) _isOffline = true;
      if (cachedPage != null) {
        _showingCachedTasks = true;
        _error = null;
        if (!_cacheComplete) {
          _taskPageError =
              'النسخة المحلية لا تحتوي على كامل السجل؛ اتصل بالإنترنت لإكمال المزامنة قبل اعتماد النتائج أو تصديرها.';
        }
      } else {
        _error = 'تعذر تحميل المهام. تحقق من الاتصال وصلاحيات حسابك.';
      }
    } finally {
      if (mounted && generation == _accountGeneration) {
        setState(() {
          _loading = false;
          _refreshing = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> _visibleTaskRows(
    List<Map<String, dynamic>> rows,
  ) => rows
      .where(
        (task) =>
            !_isStandaloneReportTask(task) &&
            !_isUnifiedGroupReportTask(task),
      )
      .toList();

  void _recordTaskReports(List<Map<String, dynamic>> rows, {bool clear = false}) {
    if (clear) _reportByTask.clear();
    for (final row in rows) {
      if (row['report_id'] == null || _isUnifiedGroupReportTask(row)) continue;
      final taskId = '${row['id'] ?? ''}';
      if (taskId.isEmpty) continue;
      _reportByTask[taskId] = <String, dynamic>{
        'id': row['report_id'],
        'task_id': row['id'],
        'status': row['report_status'],
        'submitted_at': row['report_submitted_at'],
        'reviewed_at': row['report_reviewed_at'],
        'review_note': row['report_review_note'],
      };
    }
  }

  Future<void> _loadLedgerLinks(
    SupabaseClient client,
    List<Map<String, dynamic>> tasks,
  ) async {
    final ids = tasks
        .map((task) => '${task['id'] ?? ''}')
        .where((id) => id.isNotEmpty)
        .toList();
    if (ids.isEmpty) return;
    try {
      final links = await client.rpc(
        'list_visible_task_ledger_groups',
        params: {'p_task_ids': ids},
      );
      for (final row in (links as List).whereType<Map>()) {
        final taskId = '${row['task_id'] ?? ''}';
        final cycleId = '${row['cycle_id'] ?? ''}';
        if (taskId.isNotEmpty && cycleId.isNotEmpty) {
          _cycleByTask[taskId] = cycleId;
        }
      }
    } catch (_) {
      // Keep the ledger usable if the optional grouping migration is unavailable.
    }
  }

  bool get _requiresCompleteTaskSet =>
      _view != 'tasks' ||
      _search.trim().isNotEmpty ||
      _statusFilter != 'all' ||
      _priorityFilter != 'all' ||
      (_canFilterEmployees && !_employeeSelectionRequired);

  Future<bool> _ensureAllTaskPages() async {
    while (mounted &&
        (_showingCachedTasks ? _cacheHasMoreTasks : _serverHasMoreTasks)) {
      final loaded = await _loadNextTaskPage();
      if (!loaded) break;
    }
    final complete = !_hasMoreTaskPages &&
        (!_showingCachedTasks || _cacheComplete);
    if (!complete && mounted) {
      setState(() {
        _taskPageError = _showingCachedTasks
            ? 'النسخة المحلية لا تحتوي على كامل السجل؛ اتصل بالإنترنت لإكمال المزامنة قبل اعتماد النتائج أو تصديرها.'
            : 'لم يكتمل تحميل كل الصفحات؛ أعد المحاولة قبل اعتماد النتائج أو تصديرها.';
      });
    }
    return complete;
  }

  Future<bool> _loadNextTaskPage() async {
    if (_loadingTaskPage) {
      await _taskPageFuture;
      return mounted && _hasMoreTaskPages;
    }
    if (_showingCachedTasks ? !_cacheHasMoreTasks : !_serverHasMoreTasks) {
      return false;
    }
    final uid = Supabase.instance.client.auth.currentUser?.id;
    final generation = _accountGeneration;
    final pagingGeneration = _taskPagingGeneration;
    if (uid == null) return false;
    final fromCache = _showingCachedTasks;
    final offset = fromCache ? _nextCacheTaskOffset : _nextTaskOffset;
    setState(() {
      _loadingTaskPage = true;
      _taskPageError = null;
    });
    final future = () async {
      try {
        if (fromCache) {
          final page = await TaskCache.loadPage(
            uid,
            offset: offset,
            limit: _taskPageSize,
          );
          if (!mounted || generation != _accountGeneration ||
              pagingGeneration != _taskPagingGeneration ||
              Supabase.instance.client.auth.currentUser?.id != uid ||
              page == null) {
            return false;
          }
          final rows = page.tasks
              .where((task) => !_isStandaloneReportTask(task))
              .toList();
          setState(() {
            _tasks = _deduplicateVisibleTasks([..._tasks, ...rows]);
            _nextCacheTaskOffset = page.offset + page.tasks.length;
            _cacheHasMoreTasks = page.hasMore;
            _cacheComplete = page.isComplete;
          });
          return rows.isNotEmpty || page.hasMore;
        }

        final raw = await Supabase.instance.client.rpc(
          'list_visible_tasks',
          params: {
            'p_organization_id': null,
            'p_status': null,
            'p_assigned_to': null,
            'p_limit': _taskPageSize,
            'p_offset': offset,
          },
        );
        if (!mounted || generation != _accountGeneration ||
            pagingGeneration != _taskPagingGeneration ||
            Supabase.instance.client.auth.currentUser?.id != uid) return false;
        final rawRows = (raw as List)
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
        final rows = _visibleTaskRows(rawRows);
        final position = _tasks.length;
        setState(() {
          _tasks = _deduplicateVisibleTasks([..._tasks, ...rows]);
          _nextTaskOffset = offset + rawRows.length;
          _serverHasMoreTasks = rawRows.length == _taskPageSize;
          _hasLoadedOnce = true;
          _showingCachedTasks = false;
        });
        _recordTaskReports(rawRows);
        await _loadLedgerLinks(Supabase.instance.client, rows);
        if (!mounted || generation != _accountGeneration ||
            pagingGeneration != _taskPagingGeneration ||
            Supabase.instance.client.auth.currentUser?.id != uid) return false;
        try {
          await TaskCache.upsertTasks(
            uid,
            _deduplicateVisibleTasks(rows),
            positionOffset: position,
            markIncomplete: _serverHasMoreTasks,
          );
        } catch (_) {
          // Continue displaying server data if this page cannot be cached.
        }
        if (!mounted || generation != _accountGeneration ||
            pagingGeneration != _taskPagingGeneration ||
            Supabase.instance.client.auth.currentUser?.id != uid) return false;
        if (!_serverHasMoreTasks) await TaskCache.save(uid, _tasks);
        if (mounted) setState(() {});
        return rawRows.isNotEmpty || _serverHasMoreTasks;
      } catch (_) {
        if (mounted && generation == _accountGeneration &&
            pagingGeneration == _taskPagingGeneration &&
            Supabase.instance.client.auth.currentUser?.id == uid) {
          setState(() => _taskPageError = 'تعذر تحميل الصفحة التالية. أعد المحاولة.');
        }
        return false;
      }
    }();
    final pageCompletion = future.then((_) {});
    _taskPageFuture = pageCompletion;
    final loaded = await future;
    if (mounted && generation == _accountGeneration &&
        pagingGeneration == _taskPagingGeneration &&
        identical(_taskPageFuture, pageCompletion)) {
      setState(() => _loadingTaskPage = false);
      _taskPageFuture = null;
    }
    return loaded;
  }

  _TasksScreenSnapshot _captureScreenSnapshot() => _TasksScreenSnapshot(
    tasks: _tasks.map((task) => Map<String, dynamic>.from(task)).toList(),
    view: _view,
    statusFilters: Map<String, String>.from(_statusFilterByView),
    priorityFilter: _priorityFilter,
    employeeFilter: _employeeFilter,
    search: _search,
    hasLoadedOnce: _hasLoadedOnce,
  );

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

  bool _isUnifiedGroupReportTask(Map<String, dynamic> task) {
    final title = '${task['title'] ?? ''}'.trim();
    final description = '${task['description'] ?? ''}'.trim();
    return title.startsWith('التقرير الموحد لمهام') ||
        description.contains('تقرير واحد موحد يغطي جميع مهام الجدول للموظف.');
  }

  List<Map<String, dynamic>> _deduplicateVisibleTasks(
    List<Map<String, dynamic>> tasks,
  ) {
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
      final currentUnified = currentDescription.contains(
        'الجدول الموحد الرسمي:',
      );
      final incomingUpdated =
          '${task['updated_at'] ?? task['created_at'] ?? ''}';
      final currentUpdated =
          '${current['updated_at'] ?? current['created_at'] ?? ''}';
      if ((unified && !currentUnified) ||
          (unified == currentUnified &&
              incomingUpdated.compareTo(currentUpdated) > 0)) {
        byKey[key] = task;
      }
    }
    return byKey.values.toList();
  }

  Future<void> _loadTaskEditIdentity() async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    final generation = _accountGeneration;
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
      final organization =
          (profile['institutionId'] ??
                  profile['institution_id'] ??
                  profile['organization_id'])
              ?.toString();
      final employeeName = (profile['fullName'] ??
              profile['full_name'] ??
              profile['display_name'] ??
              profile['employee_name'] ??
              '')
          .toString()
          .trim();
      var employees = <Map<String, dynamic>>[];
      final canFilter =
          permissions.contains('tasks.manage') ||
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
      if (!mounted || generation != _accountGeneration ||
          Supabase.instance.client.auth.currentUser?.id != uid) return;
      setState(() {
        _organizationId = organization;
        _currentEmployeeName = employeeName;
        _canEditOfficialTasks =
            roles.contains('owner') || roles.contains('admin_followup');
        _canFilterEmployees = canFilter;
        _employees = employees;
        _identityLoaded = true;
      });
      if (canFilter) await _loadApprovedCycles();
    } catch (_) {
      // Keep the edit affordance hidden; Supabase remains the final authority.
    } finally {
      if (mounted && generation == _accountGeneration && !_identityLoaded) {
        setState(() => _identityLoaded = true);
      }
    }
  }

  Future<void> _loadApprovedCycles({bool force = false}) async {
    if (!mounted) return;
    if (!force && (_cyclesLoading || _approvedCyclesLoaded)) return;
    setState(() => _cyclesLoading = _approvedCycles.isEmpty);
    try {
      final raw = await Supabase.instance.client.rpc(
        'list_approved_task_cycles',
      );
      final rows = raw is List
          ? _deduplicateApprovedCycles(
              raw
                  .whereType<Map>()
                  .map((row) => Map<String, dynamic>.from(row))
                  .where((row) => !_isUnifiedGroupReportTask(row))
                  .toList(),
            )
          : <Map<String, dynamic>>[];
      if (mounted) {
        setState(() {
          _approvedCycles = rows;
          _approvedCyclesLoaded = true;
        });
      }
    } catch (_) {
      // Keep the last successfully loaded cycles visible if refresh fails.
    } finally {
      if (mounted) setState(() => _cyclesLoading = false);
    }
  }

  List<Map<String, dynamic>> _deduplicateApprovedCycles(
    List<Map<String, dynamic>> cycles,
  ) {
    final canonical = <String, Map<String, dynamic>>{};
    for (final cycle in cycles) {
      final title = '${cycle['title'] ?? ''}'.trim().toLowerCase().replaceAll(
        RegExp(r'\s+'),
        ' ',
      );
      final key = [
        '${cycle['organization_id'] ?? ''}',
        '${cycle['employee_user_id'] ?? ''}',
        '${cycle['branch_id'] ?? ''}',
        title,
      ].join('|');
      final current = canonical[key];
      if (current == null ||
          _approvedCycleSortKey(cycle)
                  .compareTo(_approvedCycleSortKey(current)) <
              0) {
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
    });
    if (view != 'tasks') {
      unawaited(_ensureCompleteSection(view, loadCycles: loadCycles));
    }
  }

  Future<void> _ensureCompleteSection(
    String view, {
    required bool loadCycles,
  }) async {
    final complete = await _ensureAllTaskPages();
    if (!complete) return;
    if (mounted && loadCycles && view == 'approved_cycles') {
      await _loadApprovedCycles(force: true);
    }
  }

  Future<void> _deleteApprovedCycle(Map<String, dynamic> cycle) async {
    final id = '${cycle['id'] ?? ''}';
    if (id.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف المهمة المعتمدة؟'),
        content: const Text(
          'سيتم إيقاف إصدارها وإخفاؤها من هذه الشاشة. ستبقى المهام التي صدرت سابقًا وسجلها محفوظة.',
          textAlign: TextAlign.right,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('حذف'),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await Supabase.instance.client.rpc(
        'delete_approved_task_cycle',
        params: {'p_cycle_id': id},
      );
      await _loadApprovedCycles(force: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تم حذف المهمة المعتمدة وإيقاف إصداراتها'),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر حذف المهمة المعتمدة: $error')),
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
      await Future.wait([_load(), _loadApprovedCycles(force: true)]);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'تم إصدار المهمة، وستختفي بطاقة الدورة حتى يتم اعتمادها',
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('تعذر إصدار المهمة الآن: $error')));
    }
  }

  Future<void> _openApprovedCycleEditor(Map<String, dynamic> cycle) async {
    final employeeUserId = '${cycle['employee_user_id'] ?? ''}'.trim();
    final cycleId = '${cycle['id'] ?? ''}'.trim();
    if (employeeUserId.isEmpty || cycleId.isEmpty) return;
    await context.push(
      '/admin/unified-tasks?employee=${Uri.encodeComponent(employeeUserId)}&cycle=${Uri.encodeComponent(cycleId)}&customize=true',
    );
    if (mounted) await _loadApprovedCycles(force: true);
  }

  Future<void> _flushQueue() async {
    final client = Supabase.instance.client;
    if (client.auth.currentUser == null || _queueBusy) return;
    _queueBusy = true;
    try {
      final pendingBefore = await OfflineQueue.pendingCount();
      if (pendingBefore == 0) {
        final failed = await OfflineQueue.failedCount();
        if (mounted && failed != _failedCount) {
          setState(() => _failedCount = failed);
        }
        return;
      }
      await OfflineQueue.flush();
      final count = await OfflineQueue.pendingCount();
      final failed = await OfflineQueue.failedCount();
      if (!mounted) return;
      setState(() {
        _pendingCount = count;
        _failedCount = failed;
      });
      if (pendingBefore > count) await _load();
    } finally {
      _queueBusy = false;
    }
  }

  String _normalizedStatus(Map<String, dynamic> task, {DateTime? now}) {
    final status = '${task['status'] ?? 'pending'}';
    final normalized =
        const {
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
    final currentTime = now ?? DateTime.now();
    final isPastExecutionDeadline = taskShouldDisplayAsLate(
      task,
      now: currentTime,
      includeOverdueBeforeRollover: true,
    );
    if (normalized == 'late' && !isPastExecutionDeadline) return 'pending';
    if (_view == 'ledger' &&
        isPastExecutionDeadline &&
        const {'pending', 'in_progress', 'late'}.contains(normalized)) {
      return 'late';
    }
    return normalized;
  }

  String _taskTitle(Map<String, dynamic> task) {
    return taskDisplayText(task['title'], fallback: 'مهمة');
  }

  String _taskTitlePreview(Map<String, dynamic> task) {
    final words = _taskTitle(task)
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    if (words.length <= 5) return words.join(' ');
    return '${words.take(5).join(' ')}…';
  }

  bool _matchesStatus(Map<String, dynamic> task, DateTime now) {
    final status = _normalizedStatus(task, now: now);
    if (_statusFilter == 'all') return true;
    if (_statusFilter == 'late') {
      if (status == 'cancelled') return false;
      return taskIsLateForHomeMetric(task, now: now) ||
          (_view == 'ledger' &&
              taskShouldDisplayAsLate(
                task,
                now: now,
                includeOverdueBeforeRollover: true,
              ));
    }
    return status == _statusFilter;
  }

  List<Map<String, dynamic>> get _filteredTasks {
    if (_employeeSelectionRequired) return <Map<String, dynamic>>[];
    final query = _search.trim().toLowerCase();
    final now = DateTime.now();
    return _tasks.where((task) {
      if (_isUnifiedGroupReportTask(task)) return false;
      // المهمة المعتمدة أصبحت سجلًا تاريخيًا بعد إنشاء دورة الإعادة؛
      // تُعرض في تبويب الدورات/السجل ولا تُكرر داخل المهام الحالية.
      if (_view == 'tasks' && _normalizedStatus(task) == 'approved') {
        return false;
      }
      final employeeName = _employeeNameForTask(task).toLowerCase();
      final text =
          '${task['title'] ?? ''} ${task['description'] ?? ''} $employeeName'
              .toLowerCase();
      final priority = _taskPriorityKey(task['priority']);
      return (query.isEmpty || text.contains(query)) &&
          _matchesStatus(task, now) &&
          (_priorityFilter == 'all' || priority == _priorityFilter) &&
          _employeeMatches('${task['assigned_to'] ?? ''}');
    }).toList();
  }

  bool get _employeeSelectionRequired =>
      _canFilterEmployees &&
      (_employeeFilter.isEmpty || _employeeFilter == 'all') &&
      !widget.showAllEmployees;

  String _displayQueryKey(String listKey) =>
      '$listKey|${_search.trim().toLowerCase()}|$_statusFilter|$_priorityFilter|$_employeeFilter|$_employeeReportStartDate|$_employeeReportEndDate';

  Widget _showMoreButton(TaskDisplayWindow window, String queryKey, int total) {
    final shown = window.visibleCount(queryKey, total);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: OutlinedButton.icon(
        onPressed: () => setState(() => window.showMore(queryKey, total)),
        icon: const Icon(Icons.expand_more),
        label: Text('عرض المزيد ($shown من $total)'),
      ),
    );
  }

  bool get _hasMoreTaskPages =>
      _showingCachedTasks ? _cacheHasMoreTasks : _serverHasMoreTasks;

  Widget _taskPageLoadButton() {
    if (_loadingTaskPage) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_taskPageError != null) {
      return Column(
        children: [
          Text(_taskPageError!, textAlign: TextAlign.center),
          TextButton.icon(
            onPressed: () => unawaited(_loadNextTaskPage()),
            icon: const Icon(Icons.refresh),
            label: const Text('إعادة المحاولة'),
          ),
        ],
      );
    }
    return OutlinedButton.icon(
      onPressed: () => unawaited(_loadNextTaskPage()),
      icon: const Icon(Icons.expand_more),
      label: const Text('تحميل المزيد من المهام'),
    );
  }

  bool _employeeMatches(String employeeId) {
    if (!_canFilterEmployees || widget.showAllEmployees) return true;
    return !_employeeSelectionRequired && employeeId == _employeeFilter;
  }

  Future<void> _selectEmployeeReportDate({required bool isStartDate}) async {
    final currentEnd = _employeeReportEndDate;
    final initialDate = isStartDate
        ? (_employeeReportStartDate ?? currentEnd)
        : currentEnd;
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: isStartDate ? 'اختر تاريخ البداية' : 'اختر تاريخ النهاية',
      cancelText: 'إلغاء',
      confirmText: 'تطبيق',
    );
    if (picked == null || !mounted) return;
    final selected = DateTime(picked.year, picked.month, picked.day);
    setState(() {
      if (isStartDate) {
        _employeeReportStartDate = selected;
        if (selected.isAfter(_employeeReportEndDate)) {
          _employeeReportEndDate = selected;
        }
      } else {
        _employeeReportEndDate = selected;
        if (_employeeReportStartDate != null &&
            selected.isBefore(_employeeReportStartDate!)) {
          _employeeReportStartDate = selected;
        }
      }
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
                        ...filtered.map((employee) {
                          final name = '${employee['display_name'] ?? 'موظف'}'
                              .trim();
                          return ListTile(
                            leading: const Icon(Icons.person_outline),
                            title: Text(name, textAlign: TextAlign.right),
                            onTap: () =>
                                Navigator.of(dialogContext)
                                    .pop('${employee['user_id']}'),
                          );
                        }),
                        if (filtered.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(20),
                            child: Text(
                              'لا يوجد موظف بهذا الاسم.',
                              textAlign: TextAlign.center,
                            ),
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
      if (_requiresCompleteTaskSet) await _ensureAllTaskPages();
    }
  }

  String _selectedEmployeeLabel() {
    if (_employeeSelectionRequired) return 'اختر الموظف';
    for (final employee in _employees) {
      if ('${employee['user_id']}' == _employeeFilter) {
        return '${employee['display_name'] ?? 'موظف'}'.trim();
      }
    }
    if (!_canFilterEmployees && _tasks.isNotEmpty) {
      if (_currentEmployeeName.isNotEmpty) return _currentEmployeeName;
      return _employeeNameForTask(_tasks.first);
    }
    return 'اختر الموظف';
  }

  Widget _employeeReportDateFilter() {
    final localizations = MaterialLocalizations.of(context);
    Widget dateCard({required bool isStartDate, required DateTime? date}) {
      final title = isStartDate ? 'من تاريخ' : 'إلى تاريخ';
      final value = date == null
          ? 'اختر التاريخ'
          : localizations.formatCompactDate(date);
      return Expanded(
        child: OutlinedButton(
          onPressed: () =>
              _selectEmployeeReportDate(isStartDate: isStartDate),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(58),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            backgroundColor: Colors.white,
            side: const BorderSide(color: Color(0xFFD8DEE8)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          child: Row(
            textDirection: TextDirection.rtl,
            children: [
              const Icon(Icons.calendar_month_outlined,
                  color: AppColors.navy, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            color: AppColors.muted, fontSize: 11)),
                    const SizedBox(height: 3),
                    Text(value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: AppColors.navy,
                            fontWeight: FontWeight.w700,
                            fontSize: 13)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Row(
        textDirection: TextDirection.rtl,
        children: [
          dateCard(isStartDate: true, date: _employeeReportStartDate),
          const SizedBox(width: 20),
          dateCard(isStartDate: false, date: _employeeReportEndDate),
        ],
      ),
    );
  }

  Future<void> _openTaskSearch() async {
    final controller = TextEditingController(text: _search);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          _view == 'report_log' ? 'البحث في سجل التقارير' : 'البحث في المهام',
          textAlign: TextAlign.right,
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          textDirection: TextDirection.rtl,
          textAlign: TextAlign.right,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: _view == 'report_log'
                ? 'اسم الموظف أو عنوان المهمة'
                : 'عنوان المهمة أو وصفها أو اسم الموظف',
            prefixIcon: const Icon(Icons.search),
            border: const OutlineInputBorder(),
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
      final query = value.trim();
      _search = query;
      _searchController.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    });
    if (_requiresCompleteTaskSet) await _ensureAllTaskPages();
  }

  Widget _filterDropdown({
    required String label,
    required String value,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String?> onChanged,
  }) => DropdownButtonFormField<String>(
    value: value,
    isExpanded: true,
    iconSize: 18,
    style: const TextStyle(fontSize: 11, color: AppColors.navy),
    decoration: InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(fontSize: 10, color: AppColors.muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 7, vertical: 10),
      isDense: true,
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFD8DEE8)),
      ),
    ),
    items: items,
    onChanged: onChanged,
  );

  void _toggleA4Mode() {
    if (_a4Mode && _a4IsZoomed) {
      setState(() {
        _a4InitialScaleSet = false;
        _a4IsZoomed = false;
        _a4TransformationController.value = Matrix4.identity();
      });
      return;
    }
    setState(() {
      _a4Mode = !_a4Mode;
      _a4InitialScaleSet = false;
      _a4IsZoomed = false;
      _a4TransformationController.value = Matrix4.identity();
    });
  }

  Widget _applyA4Mode(Widget content) {
    if (!_a4Mode) return content;
    return LayoutBuilder(
      builder: (context, constraints) {
        final fitScale = (constraints.maxWidth / _a4PageWidth)
            .clamp(.2, 1.0)
            .toDouble();
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final left = ((constraints.maxWidth - _a4PageWidth * fitScale) / 2)
            .clamp(0.0, double.infinity)
            .toDouble();
        final top = ((constraints.maxHeight - _a4PageHeight * fitScale) / 2)
            .clamp(0.0, double.infinity)
            .toDouble();
        Matrix4 fittedTransform() => Matrix4.identity()
          ..translate(left, top)
          ..scale(fitScale);
        void resetView() {
          _a4TransformationController.value = fittedTransform();
          if (_a4IsZoomed && mounted) {
            setState(() => _a4IsZoomed = false);
          }
        }
        if (!_a4InitialScaleSet || _a4ViewportSize != viewport) {
          _a4InitialScaleSet = true;
          _a4ViewportSize = viewport;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_a4Mode || _a4ViewportSize != viewport) return;
            _a4TransformationController.value = fittedTransform();
          });
        }
        return GestureDetector(
          onDoubleTap: resetView,
          child: InteractiveViewer(
            transformationController: _a4TransformationController,
          constrained: false,
          alignment: Alignment.topLeft,
          clipBehavior: Clip.hardEdge,
          minScale: fitScale,
          maxScale: 2.5,
          panEnabled: _a4IsZoomed,
          boundaryMargin: EdgeInsets.zero,
          onInteractionUpdate: (_) {
            final zoomed =
                _a4TransformationController.value.getMaxScaleOnAxis() >
                    fitScale + .01;
            if (zoomed != _a4IsZoomed && mounted) {
              setState(() => _a4IsZoomed = zoomed);
            }
          },
          onInteractionEnd: (_) {
            if (_a4TransformationController.value.getMaxScaleOnAxis() <=
                fitScale + .02) {
              resetView();
            }
          },
          child: Container(
            width: _a4PageWidth,
            height: _a4PageHeight,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xFFD6DDE1)),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x18000000),
                  blurRadius: 12,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: content,
          ),
          ),
        );
      },
    );
  }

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
              constraints: const BoxConstraints(minHeight: 42),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: selected ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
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
                        fontSize: _canFilterEmployees ? 11 : 13,
                      ),
                    ),
                  ),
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
    child: Stack(
      fit: StackFit.expand,
      children: [
        RefreshIndicator(
      onRefresh: _load,
      child: !_identityLoaded || (_loading && _tasks.isEmpty && !_hasLoadedOnce)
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
                final displayedTasks = _taskDisplayWindow.page(
                  _displayQueryKey('tasks'),
                  visibleTasks,
                );
                final approvedDisplayCount = _view == 'approved_cycles'
                    ? _approvedCyclesDisplayCount()
                    : 0;
                final approvedShownCount = _approvedDisplayWindow.visibleCount(
                  _displayQueryKey('approved_cycles'),
                  approvedDisplayCount,
                );
                final reportGroups = _view == 'report_log'
                    ? _employeeReportGroups()
                    : <MapEntry<String, List<Map<String, dynamic>>>>[];
                final displayedReportGroups = _reportDisplayWindow.page(
                  _displayQueryKey('report_log'),
                  reportGroups,
                );
                final headerChildren = <Widget>[
                  if (_refreshing) const LinearProgressIndicator(minHeight: 2),
                  if (_loadingTaskPage && _view != 'tasks')
                    const LinearProgressIndicator(minHeight: 2),
                  if (_taskPageError != null)
                    Card(
                      color: Colors.orange.shade50,
                      child: ListTile(
                        dense: true,
                        leading: const Icon(Icons.warning_amber_outlined),
                        title: Text(
                          _taskPageError!,
                          textAlign: TextAlign.right,
                        ),
                        trailing: IconButton(
                          tooltip: 'إعادة المزامنة',
                          onPressed: _loading ? null : _load,
                          icon: const Icon(Icons.refresh),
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
                      children: [
                        if (_canFilterEmployees && _employees.isNotEmpty) ...[
                          Expanded(
                            child: InkWell(
                              onTap: _pickEmployee,
                              borderRadius: BorderRadius.circular(14),
                              child: InputDecorator(
                                decoration: const InputDecoration(
                                  labelText: 'الموظف',
                                  prefixIcon: Icon(
                                    Icons.person_outline,
                                    size: 18,
                                  ),
                                  suffixIcon: Icon(
                                    Icons.keyboard_arrow_down,
                                    size: 18,
                                  ),
                                  prefixIconConstraints: BoxConstraints(
                                    minWidth: 28,
                                    minHeight: 40,
                                  ),
                                  suffixIconConstraints: BoxConstraints(
                                    minWidth: 28,
                                    minHeight: 40,
                                  ),
                                  contentPadding: EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 10,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.all(
                                      Radius.circular(14),
                                    ),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.all(
                                      Radius.circular(14),
                                    ),
                                    borderSide: BorderSide(
                                      color: Color(0xFFD8DEE8),
                                    ),
                                  ),
                                  isDense: true,
                                  filled: true,
                                  fillColor: Colors.white,
                                ),
                                child: Text(
                                  _selectedEmployeeLabel(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textDirection: TextDirection.rtl,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.navy,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                        ],
                        Expanded(
                          child: _filterDropdown(
                            label: 'الحالة',
                            value: _statusFilter,
                            items: _view == 'approved_cycles'
                                ? const [
                                    DropdownMenuItem(
                                      value: 'all',
                                      child: Text(
                                        'كل الحالات',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    DropdownMenuItem(
                                      value: 'in_progress',
                                      child: Text(
                                        'نشطة',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    DropdownMenuItem(
                                      value: 'rejected',
                                      child: Text(
                                        'متوقفة',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ]
                                : _view == 'report_log'
                                ? const [
                                    DropdownMenuItem(
                                      value: 'all',
                                      child: Text(
                                        'كل التقارير',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    DropdownMenuItem(
                                      value: 'approved',
                                      child: Text(
                                        'معتمدة',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ]
                                : [
                                    const DropdownMenuItem(
                                      value: 'all',
                                      child: Text(
                                        'كل الحالات',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    ..._statusLabels.entries.map(
                                      (entry) => DropdownMenuItem(
                                        value: entry.key,
                                        child: Text(
                                          entry.value,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                  ],
                            onChanged: (value) {
                              if (value != null) {
                                setState(
                                  () => _statusFilterByView[_view] = value,
                                );
                                if (_requiresCompleteTaskSet) {
                                  unawaited(_ensureAllTaskPages().then<void>((_) {}));
                                }
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: _filterDropdown(
                            label: 'الأولوية',
                            value: _priorityFilter,
                            items: [
                              const DropdownMenuItem(
                                value: 'all',
                                child: Text(
                                  'كل الأولويات',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              ..._priorityLabels.entries.map(
                                (entry) => DropdownMenuItem(
                                  value: entry.key,
                                  child: Text(
                                    entry.value,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                            onChanged: (value) {
                              if (value != null) {
                                setState(() => _priorityFilter = value);
                                if (_requiresCompleteTaskSet) {
                                  unawaited(_ensureAllTaskPages().then<void>((_) {}));
                                }
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_employeeSelectionRequired)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _employees.isEmpty
                              ? 'لا توجد قائمة موظفين متاحة للعرض.'
                              : 'اختر اسم الموظف لعرض المهام والسجلات الخاصة به.',
                          textAlign: TextAlign.right,
                        ),
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 5,
                    ),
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
                            value: 'report_log',
                            label: 'سجل التقارير',
                          ),
                        if (_canFilterEmployees)
                          _sectionTab(
                            value: 'approved_cycles',
                            label: 'المهام المعتمدة',
                            loadCycles: true,
                          ),
                      ],
                    ),
                  ),
                  if (_view == 'report_log') _employeeReportDateFilter(),
                  const SizedBox(height: 8),
                  Container(
                    padding: _view == 'report_log'
                        ? const EdgeInsets.symmetric(horizontal: 8, vertical: 3)
                        : EdgeInsets.zero,
                    decoration: _view == 'report_log'
                        ? BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFD8E4E0)),
                          )
                        : null,
                    child: Row(
                      textDirection: TextDirection.rtl,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        if (_view == 'report_log')
                          Expanded(
                            child: Text(
                              'المعروض ${displayedReportGroups.length} من ${reportGroups.length} بطاقة تقرير',
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                color: AppColors.muted,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        if (_view != 'report_log') ...[
                          const Icon(
                            Icons.view_list_outlined,
                            size: 18,
                            color: AppColors.navy,
                          ),
                          const SizedBox(width: 5),
                        ],
                        if (_view != 'report_log')
                          Expanded(
                            child: Text(
                              _view == 'approved_cycles'
                                  ? _cyclesLoading
                                        ? 'جارٍ تحميل المهام المعتمدة…'
                                        : 'المعروض $approvedShownCount من $approvedDisplayCount دورة ومهمة معتمدة'
                                  : 'المعروض ${displayedTasks.length} من ${visibleTasks.length}${_hasMoreTaskPages ? ' — توجد صفحات أخرى' : ''}',
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                color: AppColors.muted,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        IconButton(
                          tooltip: _search.isEmpty ? 'بحث' : 'مسح البحث',
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            _search.isEmpty ? Icons.search : Icons.search_off,
                            size: 21,
                          ),
                          onPressed: _search.isEmpty
                              ? _openTaskSearch
                              : () => setState(() {
                                  _search = '';
                                  _searchController.clear();
                                }),
                        ),
                        IconButton(
                          tooltip: _a4Mode
                                ? (_a4IsZoomed
                                      ? 'إعادة ملاءمة صفحة A4'
                                      : 'العودة إلى العرض العادي')
                                : 'عرض الصفحة بحجم A4',
                            visualDensity: VisualDensity.compact,
                            onPressed: _toggleA4Mode,
                            icon: Text(
                              'A4',
                              style: TextStyle(
                                color: _a4Mode
                                    ? const Color(0xFF087E82)
                                    : AppColors.navy,
                                fontWeight: FontWeight.w900,
                                fontSize: 14,
                              ),
                            ),
                          ),
                        if (_view == 'report_log' &&
                            reportGroups.isNotEmpty) ...[
                          IconButton(
                            tooltip: 'طباعة سجل التقارير',
                            visualDensity: VisualDensity.compact,
                            onPressed: () =>
                                _openEmployeeReportLogPdf(preview: true),
                            icon: const Icon(Icons.print_outlined, size: 21),
                          ),
                          IconButton(
                            tooltip: 'مشاركة سجل التقارير',
                            visualDensity: VisualDensity.compact,
                            onPressed: () =>
                                _openEmployeeReportLogPdf(preview: false),
                            icon: const Icon(Icons.share_outlined, size: 21),
                          ),
                        ],
                        if (_view == 'approved_cycles' &&
                            approvedDisplayCount > 0)
                          IconButton(
                            tooltip: 'طباعة المهام المعتمدة',
                            visualDensity: VisualDensity.compact,
                            onPressed: _exportApprovedCyclesPdf,
                            icon: const Icon(Icons.print_outlined, size: 21),
                          ),
                        if ((_view == 'tasks' || _view == 'ledger') &&
                            visibleTasks.isNotEmpty) ...[
                          IconButton(
                            tooltip: _view == 'ledger'
                                ? 'طباعة سجل المهام'
                                : 'طباعة المهام الحالية',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _exportCurrentTasksPdf(visibleTasks, print: true),
                            icon: const Icon(Icons.print_outlined, size: 22),
                          ),
                        ],
                        if (_view == 'tasks' && visibleTasks.isNotEmpty) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'تصدير PDF',
                            onPressed: () => _exportCurrentTasksPdf(visibleTasks),
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(
                              Icons.picture_as_pdf_outlined,
                              color: Color(0xFFC51F4B),
                              size: 22,
                            ),
                          ),
                        ],
                        if (_view == 'tasks' && _canEditOfficialTasks) ...[
                          const SizedBox(width: 6),
                          IconButton(
                            tooltip: 'إضافة مهمة',
                            onPressed: _addOfficialTask,
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(
                              Icons.add,
                              color: Color(0xFF087E82),
                              size: 24,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ];
                if (_view == 'ledger') {
                  return _applyA4Mode(CustomScrollView(
                    key: const PageStorageKey<String>('tasks-ledger'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                        sliver: SliverList(
                          delegate: SliverChildListDelegate(
                            headerChildren,
                            addAutomaticKeepAlives: false,
                          ),
                        ),
                      ),
                      ..._taskLedgerSlivers(visibleTasks),
                      if (_tasks.isEmpty)
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.only(top: 72),
                            child: Center(
                              child: Text('لا توجد مهام متاحة حاليًا'),
                            ),
                          ),
                        )
                      else if (visibleTasks.isEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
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
                              ],
                            ),
                          ),
                        ),
                      const SliverToBoxAdapter(child: SizedBox(height: 28)),
                    ],
                  ));
                }
                if (_view == 'report_log') {
                  return _applyA4Mode(CustomScrollView(
                    key: const PageStorageKey<String>('tasks-report-log'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                        sliver: SliverList(
                          delegate: SliverChildListDelegate(
                            headerChildren,
                            addAutomaticKeepAlives: false,
                          ),
                        ),
                      ),
                      ..._employeeReportSlivers(displayedReportGroups),
                      if (_reportDisplayWindow.hasMore(
                        _displayQueryKey('report_log'),
                        reportGroups.length,
                      ))
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: _showMoreButton(
                              _reportDisplayWindow,
                              _displayQueryKey('report_log'),
                              reportGroups.length,
                            ),
                          ),
                        ),
                      if (reportGroups.isEmpty)
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.only(top: 72),
                            child: Center(
                              child: Text(
                                'لا توجد تقارير موظفين معتمدة حاليًا',
                              ),
                            ),
                          ),
                        ),
                      const SliverToBoxAdapter(child: SizedBox(height: 28)),
                    ],
                  ));
                }
                return _applyA4Mode(ListView(
                  key: PageStorageKey<String>('tasks-$_view'),
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 28),
                  children: [
                    ...headerChildren,
                    if (_view == 'approved_cycles')
                      _approvedCyclesCard()
                    else if (displayedTasks.isNotEmpty)
                      _officialTableCard(
                        visibleTasks,
                        displayedTasks: displayedTasks,
                      ),
                    if (_view == 'tasks' &&
                        _taskDisplayWindow.hasMore(
                          _displayQueryKey('tasks'),
                          visibleTasks.length,
                        ))
                      _showMoreButton(
                        _taskDisplayWindow,
                        _displayQueryKey('tasks'),
                        visibleTasks.length,
                      ),
                    if (_view == 'tasks' && _hasMoreTaskPages)
                      _taskPageLoadButton(),
                    if (_view == 'tasks' && _loadingTaskPage && !_hasMoreTaskPages)
                      _taskPageLoadButton(),
                    if (_view == 'approved_cycles' &&
                        _approvedDisplayWindow.hasMore(
                          _displayQueryKey('approved_cycles'),
                          approvedDisplayCount,
                        ))
                      _showMoreButton(
                        _approvedDisplayWindow,
                        _displayQueryKey('approved_cycles'),
                        approvedDisplayCount,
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
                          ],
                        ),
                      ),
                  ],
                ));
              },
            ),
        ),
        if (_isOffline)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: OfflineBanner(onRetry: () => _load()),
          ),
      ],
    ),
  );

  String _tasksPdfFileName() =>
      _view == 'ledger' ? 'سجل المهام.pdf' : 'المهام الحالية.pdf';

  pw.Widget _tasksPdfCell(
    String value, {
    bool bold = false,
    pw.Font? font,
    double fontSize = ReportPdfTheme.pdfTableCellFontSize,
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

  pw.Widget _tasksPdfTitleCell(String value, {pw.Font? font}) => pw.Padding(
    padding: const pw.EdgeInsets.all(2),
    child: pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      decoration: pw.BoxDecoration(
        color: ReportPdfTheme.officialLightBlue,
        border: pw.Border.all(color: ReportPdfTheme.officialBorder, width: .45),
        borderRadius: pw.BorderRadius.circular(3),
      ),
      child: pw.Text(
        reportPdfSafeText(value.trim().isEmpty ? '—' : value.trim()),
        textDirection: pw.TextDirection.rtl,
        textAlign: pw.TextAlign.right,
        style: pw.TextStyle(
          font: font,
          fontSize: 9.5,
          fontWeight: pw.FontWeight.bold,
          color: ReportPdfTheme.officialNavy,
        ),
      ),
    ),
  );

  List<Map<String, dynamic>> _tasksPdfRows(List<Map<String, dynamic>> tasks) {
    final rows = <Map<String, dynamic>>[];
    final rowPattern = RegExp(
      r'^صف الجدول:\s*(.*?)\s*\|\s*(.*?)\s*\|\s*(.*?)\s*$',
      multiLine: true,
    );
    for (final task in tasks) {
      final description = '${task['description'] ?? ''}';
      final matches = rowPattern.allMatches(description).toList();
      if (matches.isEmpty) {
        final timeLine = description
            .split('\n')
            .firstWhere(
              (line) => line.startsWith('الوقت المحدد:'),
              orElse: () => 'الوقت المحدد: —',
            );
        final outputLine = description
            .split('\n')
            .firstWhere(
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
        final line = description
            .split('\n')
            .firstWhere((item) => item.startsWith('$label:'), orElse: () => '');
        final value = line.isEmpty
            ? ''
            : line.substring(label.length + 1).trim();
        if (value.isNotEmpty && value != '—' && !candidates.contains(value)) {
          candidates.add(value);
        }
      }
    }
    return candidates
        .expand(
          (value) => value
              .split(RegExp(r'\r?\n'))
              .map((item) => item.trim())
              .where((item) => item.isNotEmpty),
        )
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
          final line = description
              .split('\n')
              .firstWhere(
                (item) => item.startsWith('$label:'),
                orElse: () => '',
              );
          final value = line.isEmpty
              ? ''
              : line.substring(label.length + 1).trim();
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

  Future<void> _exportCurrentTasksPdf(
    List<Map<String, dynamic>> tasks, {
    bool print = false,
  }) async {
    final complete = await _ensureAllTaskPages();
    if (!complete) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_taskPageError ?? 'لم يكتمل تحميل المهام.')),
        );
      }
      return;
    }
    tasks = _filteredTasks;
    if (tasks.isEmpty) return;
    try {
      if (!_identityLoaded) await _loadTaskEditIdentity();
      final reportTheme = await ReportPdfTheme.load();
      final document = pw.Document(theme: await ReportPdfTheme.pdfTheme());
      final naskhFont = await ReportPdfTheme.naskhFont();
      final rows = _tasksPdfRows(tasks);
      final approvedLedger = _view == 'ledger' && _statusFilter == 'approved';
      final approvedBuckets = approvedLedger
          ? _ledgerBuckets(tasks)
          : <TaskLedgerBucket>[];
      final recommendations = _tasksPdfAdministrativeRecommendations(tasks);
      final administrativeDetails = _tasksPdfAdministrativeDetails(tasks);
      final employee = _selectedEmployeeLabel().trim();
      final employeeLabel = employee.isEmpty ? 'جميع الموظفين' : employee;
      final exportedAt = DateTime.now().toLocal();
      final exportDate = _taskPdfExportDate(exportedAt);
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
                    (value) => pw.TableRow(
                      children: [_tasksPdfCell(value, font: naskhFont)],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      }

      pw.Widget approvedLedgerCell(
        String value, {
        bool header = false,
        bool emphasize = false,
      }) => pw.Container(
        constraints: const pw.BoxConstraints(minHeight: 30),
        alignment: pw.Alignment.center,
        padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 4),
        child: pw.Text(
          reportPdfSafeText(value.trim().isEmpty ? '—' : value.trim()),
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.center,
          maxLines: 3,
          style: pw.TextStyle(
            font: naskhFont,
            fontSize: header ? 8 : 8.5,
            fontWeight: header || emphasize
                ? pw.FontWeight.bold
                : pw.FontWeight.normal,
            color: emphasize ? PdfColors.teal800 : PdfColors.black,
          ),
        ),
      );

      pw.Widget approvedLedgerSection(TaskLedgerBucket bucket) {
        final members = [...bucket.tasks]
          ..sort((a, b) {
            final left =
                '${a['updated_at'] ?? a['due_at'] ?? a['created_at'] ?? ''}';
            final right =
                '${b['updated_at'] ?? b['due_at'] ?? b['created_at'] ?? ''}';
            return left.compareTo(right);
          });
        final reviewDates = members.map((task) {
          final report = _reportByTask['${task['id'] ?? ''}'];
          return '${report?['reviewed_at'] ?? task['updated_at'] ?? task['due_at'] ?? task['created_at'] ?? ''}';
        }).toList()..sort();
        final latestApproval = reviewDates.isEmpty
            ? 'غير محدد'
            : _formatLedgerDate(reviewDates.last);
        final employeeIds = members
            .map((task) => '${task['assigned_to'] ?? ''}'.trim())
            .where((id) => id.isNotEmpty)
            .toSet();
        final employeeLabel = employeeIds.length > 1
            ? 'عدة موظفين'
            : employeeIds.isEmpty
            ? ''
            : _employeeNameForTask(members.first);
        final employeeSummary = employeeLabel.isEmpty
            ? ''
            : 'الموظف: $employeeLabel · ';
        final recordRows = members.asMap().entries.map((entry) {
          final task = entry.value;
          final taskId = '${task['id'] ?? ''}';
          final report = _reportByTask[taskId];
          final updated =
              report?['reviewed_at'] ?? task['updated_at'] ?? task['created_at'];
          final sent = task['assigned_at'] ?? task['created_at'];
          final priority =
              _priorityLabels['${task['priority'] ?? ''}'] ?? 'عادية';
          return pw.TableRow(
            children: [
              approvedLedgerCell('السجل ${entry.key + 1}'),
              approvedLedgerCell(_ledgerInstanceStatusLabel(task)),
              approvedLedgerCell(priority),
              approvedLedgerCell(_formatLedgerDate(sent)),
              approvedLedgerCell(_formatLedgerDate(updated)),
              approvedLedgerCell(_formatLedgerDate(task['due_at'])),
            ],
          );
        });
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 6),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  pw.Align(
                    alignment: pw.Alignment.centerRight,
                    child: pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      decoration: pw.BoxDecoration(
                        color: ReportPdfTheme.officialLightBlue,
                        border: pw.Border.all(
                          color: ReportPdfTheme.officialBorder,
                          width: .45,
                        ),
                        borderRadius: pw.BorderRadius.circular(3),
                      ),
                      child: pw.Text(
                        reportPdfSafeText(_taskTitlePreview(members.first)),
                        textDirection: pw.TextDirection.rtl,
                        textAlign: pw.TextAlign.right,
                        style: pw.TextStyle(
                          font: naskhFont,
                          fontSize: 9.5,
                          fontWeight: pw.FontWeight.bold,
                          color: ReportPdfTheme.officialNavy,
                        ),
                      ),
                    ),
                  ),
                  pw.Text(
                    reportPdfSafeText(
                      '$employeeSummaryعدد المهام: ${members.length}',
                    ),
                    textDirection: pw.TextDirection.rtl,
                    textAlign: pw.TextAlign.right,
                    style: pw.TextStyle(font: naskhFont, fontSize: 9),
                  ),
                  pw.Text(
                    reportPdfSafeText(
                      'الحالة: معتمدة · آخر اعتماد: $latestApproval',
                    ),
                    textDirection: pw.TextDirection.rtl,
                    textAlign: pw.TextAlign.right,
                    style: pw.TextStyle(
                      font: naskhFont,
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.teal800,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    reportPdfSafeText('تفاصيل السجلات'),
                    textDirection: pw.TextDirection.rtl,
                    textAlign: pw.TextAlign.right,
                    style: pw.TextStyle(font: naskhFont, fontSize: 8),
                  ),
                ],
              ),
            ),
            pw.Directionality(
              textDirection: pw.TextDirection.rtl,
              child: pw.Table(
                border: reportTheme.tableBorder,
                defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
                columnWidths: const {
                  0: pw.FixedColumnWidth(65),
                  1: pw.FixedColumnWidth(62),
                  2: pw.FixedColumnWidth(54),
                  3: pw.FlexColumnWidth(1.15),
                  4: pw.FlexColumnWidth(1.15),
                  5: pw.FlexColumnWidth(1.0),
                },
                children: [
                  pw.TableRow(
                    decoration: reportTheme.tableHeaderDecoration,
                    children: [
                      for (final label in const [
                        'السجل',
                        'الحالة',
                        'الأولوية',
                        'تاريخ الإرسال',
                        'آخر تحديث',
                        'موعد المهمة',
                      ])
                        approvedLedgerCell(label, header: true),
                    ],
                  ),
                  ...recordRows,
                ],
              ),
            ),
            pw.SizedBox(height: 12),
          ],
        );
      }

      document.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (_) => [
            reportTheme.taskScreenHeader(
              title: _view == 'ledger' ? 'كشف سجل المهام' : 'كشف المهام الحالية',
              metadata: [
                [
                  'عدد المهام',
                  '${approvedLedger ? tasks.length : rows.length}',
                ],
                ['تاريخ التصدير', exportDate],
                ['الموظف', employeeLabel],
              ],
              arabicFont: naskhFont,
            ),
            pw.SizedBox(height: 14),
            if (approvedLedger)
              ...approvedBuckets.map(approvedLedgerSection)
            else ...[
              pw.Directionality(
                textDirection: pw.TextDirection.rtl,
                child: pw.Table(
                  border: reportTheme.tableBorder,
                  defaultVerticalAlignment:
                      pw.TableCellVerticalAlignment.middle,
                  columnWidths: const {
                    0: pw.FlexColumnWidth(2.1),
                    1: pw.FlexColumnWidth(4.0),
                    2: pw.FixedColumnWidth(64),
                    3: pw.FixedColumnWidth(70),
                  },
                  children: [
                    pw.TableRow(
                      decoration: reportTheme.tableHeaderDecoration,
                      children: [
                        _tasksPdfCell('المهمة', bold: true, font: naskhFont),
                        _tasksPdfCell('البيان / المخرج', bold: true, font: naskhFont),
                        _tasksPdfCell('الحالة', bold: true, font: naskhFont),
                        _tasksPdfCell('الوقت', bold: true, font: naskhFont),
                      ],
                    ),
                    ...rows.map(
                      (row) => pw.TableRow(
                        children: [
                          _tasksPdfTitleCell(
                            '${row['title'] ?? '—'}',
                            font: naskhFont,
                          ),
                          _tasksPdfCell(
                            '${row['output'] ?? '—'}',
                            font: naskhFont,
                          ),
                          _tasksPdfCell(
                            '${row['status'] ?? 'جديدة'}',
                            font: naskhFont,
                          ),
                          _tasksPdfCell(
                            '${row['time'] ?? '—'}',
                            font: naskhFont,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (recommendations.isNotEmpty)
                textSection('التوصيات الإدارية', recommendations),
              for (final detail in administrativeDetails)
                textSection(detail['title']!, [detail['value']!]),
            ],
          ],
          footer: (context) => reportTheme.footer(context),
        ),
      );
      final bytes = await document.save();
      if (print) {
        await Printing.layoutPdf(
          name: _tasksPdfFileName(),
          onLayout: (_) async => bytes,
        );
      } else {
        await Printing.sharePdf(bytes: bytes, filename: _tasksPdfFileName());
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر تصدير مهام الموظف إلى PDF: $error')),
      );
    }
  }

  Future<void> _exportApprovedCyclesPdf() async {
    final complete = await _ensureAllTaskPages();
    if (!complete) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_taskPageError ?? 'لم يكتمل تحميل المهام.')),
        );
      }
      return;
    }
    if (!_approvedCyclesLoaded) await _loadApprovedCycles();
    if (!mounted) return;

    try {
      if (!_identityLoaded) await _loadTaskEditIdentity();
      final query = _search.trim().toLowerCase();
      final cycles = _approvedCycles.where((cycle) {
        if (_isUnifiedGroupReportTask(cycle)) return false;
        final employeeId = '${cycle['employee_user_id'] ?? ''}';
        final title = '${cycle['title'] ?? ''}';
        final description = '${cycle['description'] ?? ''}';
        final employee = '${cycle['employee_name'] ?? ''}';
        final branch = '${cycle['branch_name'] ?? ''}';
        final priority = _taskPriorityKey(cycle['priority']);
        final active = cycle['active'] == true;
        final statusMatches = switch (_statusFilter) {
          'all' || 'approved' => true,
          'in_progress' => active,
          'rejected' => !active,
          _ => false,
        };
        final searchable = '$title $description $employee $branch'
            .toLowerCase();
        return _employeeMatches(employeeId) &&
            (_priorityFilter == 'all' || priority == _priorityFilter) &&
            (query.isEmpty || searchable.contains(query)) &&
            statusMatches;
      }).toList();
      final rolledTasks =
          _tasks.where((task) {
            if (_isUnifiedGroupReportTask(task) ||
                !taskIsOpenRolledUnifiedScheduleDispatch(task)) {
              return false;
            }
            final employeeId = '${task['assigned_to'] ?? ''}';
            final title = '${task['title'] ?? ''}';
            final description = '${task['description'] ?? ''}';
            final employee = _employeeNameForTask(task);
            final priority = _taskPriorityKey(task['priority']);
            final searchable = '$title $description $employee'.toLowerCase();
            return (_statusFilter == 'all' || _statusFilter == 'in_progress') &&
                _employeeMatches(employeeId) &&
                (_priorityFilter == 'all' || priority == _priorityFilter) &&
                (query.isEmpty || searchable.contains(query));
          }).toList()..sort(
            (a, b) => '${a['due_at'] ?? ''}'.compareTo('${b['due_at'] ?? ''}'),
          );
      final rolledBuckets = groupTaskLedgerEntries(
        rolledTasks,
        const {},
        groupSimilarTasks: true,
        fallbackGroupIdByTask: {
          for (final task in rolledTasks)
            if (taskNameGroupingKey(task).isNotEmpty)
              '${task['id'] ?? ''}': taskNameGroupingKey(task),
        },
      );
      final rows = <List<String>>[];
      for (final cycle in cycles) {
        rows.add([
          taskDisplayText(
            cycle['next_issue_title'],
            fallback: taskDisplayText(cycle['title'], fallback: 'مهمة'),
          ),
          '${cycle['employee_name'] ?? 'موظف'}',
          '${cycle['branch_name'] ?? 'كل الفروع'}',
          '${cycle['issued_count'] ?? 0}',
          _formatLedgerDate(cycle['last_issued_date']),
          _formatLedgerDate(cycle['next_issue_date']),
          cycle['active'] == true ? 'مفعّلة' : 'غير مفعّلة',
        ]);
      }
      for (final bucket in rolledBuckets) {
        final members = [...bucket.tasks]
          ..sort(
            (a, b) => '${a['due_at'] ?? ''}'.compareTo('${b['due_at'] ?? ''}'),
          );
        final first = members.first;
        final last = members.last;
        rows.add([
          _taskTitlePreview(first),
          _employeeNameForTask(first),
          '${first['branch_name'] ?? '—'}',
          '${members.length}',
          _formatLedgerDate(last['updated_at'] ?? last['created_at']),
          _formatLedgerDate(first['due_at']),
          'مرحّلة',
        ]);
      }
      if (rows.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('لا توجد مهام معتمدة مطابقة للطباعة.')),
        );
        return;
      }

      final reportTheme = await ReportPdfTheme.load();
      final font = await ReportPdfTheme.naskhFont();
      final document = pw.Document(theme: await ReportPdfTheme.pdfTheme());
      final exportDate = _taskPdfExportDate(DateTime.now().toLocal());
      final employee = _selectedEmployeeLabel().trim();
      document.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (_) => [
            reportTheme.taskScreenHeader(
              title: 'كشف المهام المعتمدة',
              metadata: [
                ['عدد السجلات', '${rows.length}'],
                ['تاريخ التصدير', exportDate],
                ['الموظف', employee.isEmpty ? 'جميع الموظفين' : employee],
              ],
              arabicFont: font,
            ),
            pw.Directionality(
              textDirection: pw.TextDirection.rtl,
              child: pw.Table(
                border: reportTheme.tableBorder,
                defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
                columnWidths: const {
                  0: pw.FlexColumnWidth(2.2),
                  1: pw.FlexColumnWidth(1.15),
                  2: pw.FlexColumnWidth(1.0),
                  3: pw.FixedColumnWidth(46),
                  4: pw.FlexColumnWidth(1.1),
                  5: pw.FlexColumnWidth(1.1),
                  6: pw.FixedColumnWidth(58),
                },
                children: [
                  pw.TableRow(
                    decoration: reportTheme.tableHeaderDecoration,
                    children: [
                      for (final label in const [
                        'عنوان المهمة',
                        'الموظف',
                        'الفرع',
                        'العدد',
                        'آخر إصدار',
                        'الإصدار القادم',
                        'الحالة',
                      ])
                        _tasksPdfCell(
                          label,
                          bold: true,
                          font: font,
                          fontSize: 8.5,
                        ),
                    ],
                  ),
                  for (final row in rows)
                    pw.TableRow(
                      children: [
                        _tasksPdfTitleCell(row[0], font: font),
                        for (final value in row.skip(1))
                          _tasksPdfCell(value, font: font, fontSize: 8.5),
                      ],
                    ),
                ],
              ),
            ),
          ],
          footer: (context) => reportTheme.footer(context),
        ),
      );
      final bytes = await document.save();
      await Printing.layoutPdf(
        name: 'المهام المعتمدة.pdf',
        onLayout: (_) async => bytes,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر طباعة المهام المعتمدة: $error')),
      );
    }
  }

  String _employeeNameForTask(Map<String, dynamic> task) {
    final userId = '${task['assigned_to'] ?? ''}';
    for (final employee in _employees) {
      if ('${employee['user_id'] ?? ''}' == userId) {
        return '${employee['display_name'] ?? 'موظف'}'.trim();
      }
    }
    return 'موظف';
  }

  Future<void> _manageRolledUnifiedTask(
    Map<String, dynamic> task, {
    required String action,
    required String successMessage,
    String? dueAt,
    String? priority,
  }) async {
    final taskId = '${task['id'] ?? ''}'.trim();
    final organizationId = '${task['organization_id'] ?? _organizationId ?? ''}'
        .trim();
    if (!_canEditOfficialTasks || taskId.isEmpty || organizationId.isEmpty)
      return;
    try {
      await Supabase.instance.client.rpc(
        'admin_manage_rolled_unified_task',
        params: {
          'p_organization_id': organizationId,
          'p_task_id': taskId,
          'p_action': action,
          'p_due_at': dueAt,
          'p_priority': priority,
        },
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(successMessage)));
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تعذر تحديث المهمة نفسها: ${userErrorMessage(error, fallback: 'تحقق من الصلاحيات والاتصال ثم حاول مرة أخرى.')}',
          ),
        ),
      );
    }
  }

  Future<void> _issueRolledUnifiedTaskNow(Map<String, dynamic> task) async {
    await _manageRolledUnifiedTask(
      task,
      action: 'issue_now',
      dueAt: DateTime.now().toUtc().toIso8601String(),
      successMessage:
          'تم تحديث موعد المهمة نفسها إلى الآن دون إصدار نسخة جديدة.',
    );
  }

  Future<void> _customizeRolledUnifiedTask(Map<String, dynamic> task) async {
    var dueAt =
        DateTime.tryParse('${task['due_at'] ?? ''}')?.toLocal() ??
        DateTime.now();
    var priority = _taskPriorityKey(task['priority']);
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تخصيص المهمة نفسها', textAlign: TextAlign.right),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    final selectedDate = await showDatePicker(
                      context: context,
                      initialDate: dueAt,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (selectedDate == null || !dialogContext.mounted) return;
                    final selectedTime = await showTimePicker(
                      context: dialogContext,
                      initialTime: TimeOfDay.fromDateTime(dueAt),
                    );
                    if (selectedTime == null || !dialogContext.mounted) return;
                    setDialogState(() {
                      dueAt = DateTime(
                        selectedDate.year,
                        selectedDate.month,
                        selectedDate.day,
                        selectedTime.hour,
                        selectedTime.minute,
                      );
                    });
                  },
                  icon: const Icon(Icons.event_outlined),
                  label: Text(
                    'موعد الاستحقاق: ${_formatLedgerDate(dueAt.toUtc().toIso8601String())}',
                    textAlign: TextAlign.right,
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: priority,
                  decoration: const InputDecoration(
                    labelText: 'الأولوية',
                    border: OutlineInputBorder(),
                  ),
                  items: _priorityLabels.entries
                      .map(
                        (entry) => DropdownMenuItem<String>(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setDialogState(() => priority = value);
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('إلغاء'),
              ),
              FilledButton.icon(
                onPressed: () => Navigator.of(dialogContext).pop({
                  'due_at': dueAt.toUtc().toIso8601String(),
                  'priority': priority,
                }),
                icon: const Icon(Icons.save_outlined),
                label: const Text('حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    await _manageRolledUnifiedTask(
      task,
      action: 'customize',
      dueAt: '${result['due_at']}',
      priority: '${result['priority']}',
      successMessage: 'تم حفظ التخصيص على المهمة نفسها دون إصدار نسخة جديدة.',
    );
  }

  Future<void> _toggleRolledUnifiedTaskPause(Map<String, dynamic> task) async {
    final paused = '${task['status'] ?? ''}' == 'on_hold';
    await _manageRolledUnifiedTask(
      task,
      action: paused ? 'resume' : 'pause',
      successMessage: paused
          ? 'تم استئناف المهمة نفسها.'
          : 'تم إيقاف المهمة نفسها مؤقتًا.',
    );
  }

  Widget _rolledUnifiedTaskCard(Map<String, dynamic> task) {
    final taskId = '${task['id'] ?? ''}';
    final employee = _employeeNameForTask(task);
    final rolloverCount = taskRolloverCount(task);
    final paused = '${task['status'] ?? ''}' == 'on_hold';
    final active = !paused;
    final late = '${task['status'] ?? ''}' == 'late';
    final statusLabel = paused ? 'متوقفة' : _taskStatusDisplayLabel(task);
    final statusColor = late
        ? const Color(0xFFB3261E)
        : paused
        ? AppColors.muted
        : AppColors.green;
    final statusBackground = late
        ? const Color(0xFFFFE9E7)
        : paused
        ? const Color(0xFFEFF1F4)
        : const Color(0xFFE8F5EE);
    final canManage = _canEditOfficialTasks && taskId.isNotEmpty;
    const issueCount = '1';
    final lastIssued = _formatLedgerDate(
      task['assigned_at'] ?? task['created_at'],
    );
    final nextAvailable = _formatLedgerDate(task['due_at']);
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
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: taskId.isEmpty ? null : () => _openLedgerDetails(taskId),
                child: Row(
                  textDirection: TextDirection.rtl,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: statusBackground,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            late
                                ? Icons.schedule_outlined
                                : paused
                                ? Icons.pause_circle_outline
                                : Icons.task_alt,
                            size: 14,
                            color: statusColor,
                          ),
                          SizedBox(width: 3),
                          Text(
                            statusLabel,
                            style: TextStyle(
                              color: statusColor,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _taskTitlePreview(task),
                        textAlign: TextAlign.center,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          height: 1.25,
                        ),
                      ),
                    ),
                  ],
                ),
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
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                      ),
                      Text(
                        'الأخير: $lastIssued',
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10, height: 1.25),
                      ),
                      Text(
                        'القادم: $nextAvailable',
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10, height: 1.25),
                      ),
                      Text(
                        'مرحلّة $rolloverCount مرة — المهمة نفسها دون نسخة جديدة',
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFB3261E),
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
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
                      tooltip: active
                          ? 'إصدار الآن على المهمة نفسها'
                          : 'المهمة متوقفة مؤقتًا',
                      onPressed: canManage && active
                          ? () => _issueRolledUnifiedTaskNow(task)
                          : null,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 42,
                        height: 44,
                      ),
                      icon: Icon(
                        Icons.add_task,
                        size: 30,
                        color: active && canManage
                            ? AppColors.navy
                            : AppColors.muted,
                      ),
                    ),
                    IconButton(
                      tooltip: active
                          ? 'تخصيص المهمة نفسها'
                          : 'استأنف المهمة لتخصيصها',
                      onPressed: canManage && active
                          ? () => _customizeRolledUnifiedTask(task)
                          : null,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 42,
                        height: 44,
                      ),
                      icon: Icon(
                        Icons.edit_note,
                        size: 31,
                        color: active && canManage
                            ? AppColors.navy
                            : AppColors.muted,
                      ),
                    ),
                    IconButton(
                      tooltip: paused
                          ? 'استئناف المهمة'
                          : 'إيقاف المهمة مؤقتًا',
                      onPressed: canManage
                          ? () => _toggleRolledUnifiedTaskPause(task)
                          : null,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 42,
                        height: 44,
                      ),
                      icon: Icon(
                        paused ? Icons.play_arrow : Icons.pause,
                        size: 30,
                        color: paused ? AppColors.green : AppColors.navy,
                      ),
                    ),
                    IconButton(
                      tooltip: 'عدد الإصدارات: $issueCount',
                      onPressed: null,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 42,
                        height: 44,
                      ),
                      icon: Container(
                        width: 36,
                        height: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: active ? Colors.green : AppColors.muted,
                            width: 1.2,
                          ),
                        ),
                        child: Text(
                          issueCount,
                          maxLines: 1,
                          style: TextStyle(
                            color: active ? Colors.green : AppColors.muted,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            height: 1,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _rolledUnifiedTaskGroupCard(
    String groupId,
    List<Map<String, dynamic>> tasks,
  ) {
    final expanded = _expandedRolledUnifiedTaskGroups.contains(groupId);
    final title = _taskTitlePreview(tasks.first);
    final employee = _employeeNameForTask(tasks.first);
    final statusCounts = <String, int>{};
    for (final task in tasks) {
      final rawStatus = '${task['status'] ?? ''}';
      final label = rawStatus == 'on_hold'
          ? 'متوقفة'
          : _taskStatusDisplayLabel(task);
      statusCounts.update(label, (count) => count + 1, ifAbsent: () => 1);
    }
    final statusSummary = statusCounts.entries
        .map((entry) => '${entry.key}: ${entry.value}')
        .join(' · ');
    final hasLate = statusCounts.containsKey('متأخرة');
    final allPaused =
        statusCounts.length == 1 && statusCounts.containsKey('متوقفة');
    final groupStatusColor = hasLate
        ? const Color(0xFFB3261E)
        : allPaused
        ? AppColors.muted
        : AppColors.green;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Color(0xFFDCE2E8)),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => setState(() {
              if (expanded) {
                _expandedRolledUnifiedTaskGroups.remove(groupId);
              } else {
                _expandedRolledUnifiedTaskGroups.add(groupId);
              }
            }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF4F5F8),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      textDirection: TextDirection.rtl,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: hasLate
                                ? const Color(0xFFFFE9E7)
                                : allPaused
                                ? const Color(0xFFEFF1F4)
                                : const Color(0xFFE8F5EE),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Text(
                            hasLate
                                ? 'متأخرة'
                                : allPaused
                                ? 'متوقفة'
                                : 'جديدة',
                            style: TextStyle(
                              color: groupStatusColor,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            title,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              color: AppColors.navy,
                              height: 1.25,
                            ),
                          ),
                        ),
                        Icon(expanded ? Icons.expand_less : Icons.expand_more),
                      ],
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    'الموظف: $employee · عدد المهام: ${tasks.length}',
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'الحالات: $statusSummary',
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: groupStatusColor,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Text(
                    'اضغط لعرض تواريخ وإجراءات كل مهمة',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 10, color: AppColors.muted),
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1),
            for (var index = 0; index < tasks.length; index++)
              _rolledUnifiedTaskGroupMember(index + 1, tasks[index]),
          ],
        ],
      ),
    );
  }

  Widget _rolledUnifiedTaskGroupMember(int index, Map<String, dynamic> task) {
    final taskId = '${task['id'] ?? ''}';
    final rawStatus = '${task['status'] ?? ''}';
    final paused = rawStatus == 'on_hold';
    final active = !paused;
    final statusLabel = paused ? 'متوقفة' : _taskStatusDisplayLabel(task);
    final statusColor = rawStatus == 'late'
        ? const Color(0xFFB3261E)
        : paused
        ? AppColors.muted
        : AppColors.green;
    final canManage = _canEditOfficialTasks && taskId.isNotEmpty;
    final sentAt = _formatLedgerDate(task['assigned_at'] ?? task['created_at']);
    final dueAt = _formatLedgerDate(task['due_at']);
    final rolloverCount = taskRolloverCount(task);
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 0),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE5EAF0)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'المهمة $index · الإصدار 1',
            textAlign: TextAlign.right,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11),
          ),
          Text(
            'الإرسال: $sentAt · الاستحقاق: $dueAt',
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 10, color: AppColors.muted),
          ),
          Text(
            'مرحلّة $rolloverCount مرة · الحالة: $statusLabel',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: statusColor,
            ),
          ),
          Row(
            textDirection: TextDirection.rtl,
            children: [
              Expanded(
                child: TextButton.icon(
                  onPressed: taskId.isEmpty
                      ? null
                      : () => _openLedgerDetails(taskId),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('عرض المهمة'),
                ),
              ),
              IconButton(
                tooltip: active ? 'إعادة إصدار المهمة نفسها' : 'المهمة متوقفة',
                onPressed: canManage && active
                    ? () => _issueRolledUnifiedTaskNow(task)
                    : null,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 38,
                  height: 40,
                ),
                icon: Icon(
                  Icons.add_task,
                  color: active ? AppColors.navy : AppColors.muted,
                ),
              ),
              IconButton(
                tooltip: active
                    ? 'تخصيص المهمة نفسها'
                    : 'استأنف المهمة لتخصيصها',
                onPressed: canManage && active
                    ? () => _customizeRolledUnifiedTask(task)
                    : null,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 38,
                  height: 40,
                ),
                icon: Icon(
                  Icons.edit_note,
                  color: active ? AppColors.navy : AppColors.muted,
                ),
              ),
              IconButton(
                tooltip: paused ? 'استئناف المهمة' : 'إيقاف المهمة مؤقتًا',
                onPressed: canManage
                    ? () => _toggleRolledUnifiedTaskPause(task)
                    : null,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 38,
                  height: 40,
                ),
                icon: Icon(
                  paused ? Icons.play_arrow : Icons.pause,
                  color: paused ? AppColors.green : AppColors.navy,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  int _approvedCyclesDisplayCount() {
    if (_employeeSelectionRequired) return 0;
    final query = _search.trim().toLowerCase();
    final rolledTasks = _tasks.where((task) {
      if (_isUnifiedGroupReportTask(task)) return false;
      if (!taskIsOpenRolledUnifiedScheduleDispatch(task)) return false;
      final employeeId = '${task['assigned_to'] ?? ''}';
      final employee = _employeeNameForTask(task);
      final title = '${task['title'] ?? ''}';
      final description = '${task['description'] ?? ''}';
      final priority = _taskPriorityKey(task['priority']);
      final statusMatches = _statusFilter == 'all' || _statusFilter == 'in_progress';
      final searchable = '$title $description $employee'.toLowerCase();
      return _employeeMatches(employeeId) &&
          (_priorityFilter == 'all' || priority == _priorityFilter) &&
          (query.isEmpty || searchable.contains(query)) &&
          statusMatches;
    }).toList();
    final rolledBuckets = groupTaskLedgerEntries(
      rolledTasks,
      const {},
      groupSimilarTasks: true,
      fallbackGroupIdByTask: {
        for (final task in rolledTasks)
          if (taskNameGroupingKey(task).isNotEmpty)
            '${task['id'] ?? ''}': taskNameGroupingKey(task),
      },
    );
    final cycleCount = _approvedCycles.where((cycle) {
      if (_isUnifiedGroupReportTask(cycle)) return false;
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
      return _employeeMatches(employeeId) &&
          (_priorityFilter == 'all' || priority == _priorityFilter) &&
          (query.isEmpty || searchable.contains(query)) &&
          statusMatches;
    }).length;
    return cycleCount + rolledBuckets.length;
  }

  Widget _approvedCyclesCard() {
    if (_employeeSelectionRequired) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(22),
          child: Text(
            'اختر اسم الموظف لعرض المهام المعتمدة الخاصة به.',
            textAlign: TextAlign.right,
          ),
        ),
      );
    }
    final query = _search.trim().toLowerCase();
    final rolledTasks =
        _tasks.where((task) {
          if (_isUnifiedGroupReportTask(task)) return false;
          if (!taskIsOpenRolledUnifiedScheduleDispatch(task)) return false;
          final employeeId = '${task['assigned_to'] ?? ''}';
          final employee = _employeeNameForTask(task);
          final title = '${task['title'] ?? ''}';
          final description = '${task['description'] ?? ''}';
          final priority = _taskPriorityKey(task['priority']);
          final statusMatches =
              _statusFilter == 'all' || _statusFilter == 'in_progress';
          final searchable = '$title $description $employee'.toLowerCase();
          return _employeeMatches(employeeId) &&
              (_priorityFilter == 'all' || priority == _priorityFilter) &&
              (query.isEmpty || searchable.contains(query)) &&
              statusMatches;
        }).toList()..sort(
          (a, b) => '${a['due_at'] ?? ''}'.compareTo('${b['due_at'] ?? ''}'),
        );
    final rolledBuckets = groupTaskLedgerEntries(
      rolledTasks,
      const {},
      groupSimilarTasks: true,
      fallbackGroupIdByTask: {
        for (final task in rolledTasks)
          if (taskNameGroupingKey(task).isNotEmpty)
            '${task['id'] ?? ''}': taskNameGroupingKey(task),
      },
    );

    if (_cyclesLoading && _approvedCycles.isEmpty && rolledTasks.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final cycles = _approvedCycles.where((cycle) {
      if (_isUnifiedGroupReportTask(cycle)) return false;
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
      return _employeeMatches(employeeId) &&
          (_priorityFilter == 'all' || priority == _priorityFilter) &&
          (query.isEmpty || searchable.contains(query)) &&
          statusMatches;
    }).toList();
    if (cycles.isEmpty && rolledTasks.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(22),
          child: Text(
            'لا توجد مهام أو تقارير معتمدة ضمن الدورات لهذا الموظف حاليًا.',
            textAlign: TextAlign.right,
          ),
        ),
      );
    }
    final displayLimit = _approvedDisplayWindow.visibleCount(
      _displayQueryKey('approved_cycles'),
      cycles.length + rolledBuckets.length,
    );
    final visibleRolledBuckets = rolledBuckets.take(displayLimit).toList();
    final visibleCycleCount = displayLimit > rolledBuckets.length
        ? displayLimit - rolledBuckets.length
        : 0;
    final visibleCycles = cycles.take(visibleCycleCount).toList();
    return Column(
      children: [
        ...visibleRolledBuckets.map(
          (bucket) => bucket.groupId == null
              ? _rolledUnifiedTaskCard(bucket.tasks.single)
              : _rolledUnifiedTaskGroupCard(bucket.groupId!, bucket.tasks),
        ),
        ...visibleCycles.map((cycle) {
          final active = cycle['active'] == true;
          final title = taskDisplayText(
            cycle['next_issue_title'],
            fallback: taskDisplayText(cycle['title'], fallback: 'مهمة'),
          );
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF4F5F8),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      textDirection: TextDirection.rtl,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE8F5EE),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: const Text(
                            'معتمدة',
                            style: TextStyle(
                              color: AppColors.green,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            title,
                            textAlign: TextAlign.center,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              height: 1.25,
                            ),
                          ),
                        ),
                      ],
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
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                height: 1.25,
                              ),
                            ),
                            Text(
                              'الفرع: $branch',
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10,
                                height: 1.25,
                              ),
                            ),
                            Text(
                              'الأخير: $last',
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10,
                                height: 1.25,
                              ),
                            ),
                            Text(
                              'القادم: $next',
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10,
                                height: 1.25,
                              ),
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
                            tooltip: active
                                ? 'إصدار مهمة الآن'
                                : 'الدورة متوقفة',
                            onPressed: active
                                ? () => _issueApprovedCycleNow(cycle)
                                : null,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 42,
                              height: 44,
                            ),
                            icon: Icon(
                              Icons.add_task,
                              size: 30,
                              color: active ? AppColors.navy : AppColors.muted,
                            ),
                          ),
                          IconButton(
                            tooltip: 'تخصيص الإصدار القادم',
                            onPressed: active
                                ? () => _openApprovedCycleEditor(cycle)
                                : null,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 42,
                              height: 44,
                            ),
                            icon: Icon(
                              Icons.edit_note,
                              size: 31,
                              color: active ? AppColors.navy : AppColors.muted,
                            ),
                          ),
                          IconButton(
                            tooltip: 'حذف المهمة المعتمدة',
                            onPressed: () => _deleteApprovedCycle(cycle),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 42,
                              height: 44,
                            ),
                            icon: Icon(
                              Icons.delete_outline,
                              size: 30,
                              color: Colors.red.shade700,
                            ),
                          ),
                          IconButton(
                            tooltip: 'عدد الإصدارات: $count',
                            onPressed: null,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 42,
                              height: 44,
                            ),
                            icon: Container(
                              width: 36,
                              height: 36,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: active
                                      ? Colors.green
                                      : AppColors.muted,
                                  width: 1.2,
                                ),
                              ),
                              child: Text(
                                count,
                                maxLines: 1,
                                style: TextStyle(
                                  color: active
                                      ? Colors.green
                                      : AppColors.muted,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  height: 1,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _officialCell(
    String text, {
    bool bold = false,
    Color? background,
    bool singleLine = false,
    int? maxLines,
  }) => Container(
    color: background,
    constraints: const BoxConstraints(minHeight: 48),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    alignment: Alignment.centerRight,
    child: Text(
      text.trim().isEmpty ? '—' : text,
      textAlign: TextAlign.right,
      softWrap: !singleLine,
      maxLines: singleLine ? 1 : maxLines,
      overflow: singleLine || maxLines != null
          ? TextOverflow.ellipsis
          : TextOverflow.clip,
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
      'in_progress' => (
        Icons.autorenew,
        const Color(0xff9a6700),
        const Color(0xfffff4cc),
      ),
      'submitted' => (
        Icons.fact_check_outlined,
        const Color(0xff1565c0),
        const Color(0xffe5f0ff),
      ),
      'approved' => (
        Icons.verified_outlined,
        const Color(0xff137333),
        const Color(0xffe5f5e9),
      ),
      'rejected' => (
        Icons.replay_outlined,
        const Color(0xffb3261e),
        const Color(0xffffe9e7),
      ),
      'late' => (
        Icons.schedule_outlined,
        const Color(0xffb3261e),
        const Color(0xffffe9e7),
      ),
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
              style: TextStyle(
                color: style.$2,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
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
    final row =
        'صف الجدول: ${time.trim()} | ${title.trim()} | ${output.trim()}';
    final rowPattern = RegExp(r'^صف الجدول:\s*.*$', multiLine: true);
    if (rowPattern.hasMatch(description)) {
      return description.replaceFirst(rowPattern, row);
    }
    final lines = description.split('\n').map((line) {
      if (line.startsWith('الوقت المحدد:'))
        return 'الوقت المحدد: ${time.trim()}';
      if (line.startsWith('المخرج المطلوب:'))
        return 'المخرج المطلوب: ${output.trim()}';
      return line;
    }).toList();
    return lines.join('\n');
  }

  Future<Map<String, String>?> _editOfficialRowDialog(
    Map<String, dynamic> row,
  ) async {
    final timeController = TextEditingController(
      text: _displayTaskTableTime(row['time']),
    );
    final titleController = TextEditingController(
      text: '${row['title'] ?? ''}',
    );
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
    final organizationId =
        '${task is Map ? task['organization_id'] ?? _organizationId ?? '' : _organizationId ?? ''}';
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
          'p_priority': task is Map
              ? '${task['priority'] ?? 'normal'}'
              : 'normal',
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
      final message =
          'تعذر حفظ التعديل: ${userErrorMessage(error, fallback: 'تحقق من البيانات والصلاحية ثم حاول مرة أخرى.')}';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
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
                      const Icon(
                        Icons.description_outlined,
                        color: Colors.white,
                      ),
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
                      const Icon(
                        Icons.schedule_outlined,
                        size: 17,
                        color: AppColors.muted,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'الوقت: ${_displayTaskTableTime(time.trim().isEmpty ? 'غير محدد' : time.trim())}',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontWeight: FontWeight.w700,
                        ),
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
                    style: const TextStyle(
                      fontSize: 16,
                      height: 1.65,
                      color: AppColors.navy,
                    ),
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
                      if (_canEditOfficialTasks && row != null)
                        const SizedBox(width: 8),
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
          : () => _showOfficialTextCard(
              section: section,
              time: time,
              text: text,
              row: row,
            ),
      child: _officialCell(preview, maxLines: 2),
    );
  }

  Future<void> _addOfficialTask() async {
    if (!_canEditOfficialTasks) return;
    if (_employeeSelectionRequired) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('حدد اسم الموظف أولًا لإضافة المهمة إليه.'),
        ),
      );
      return;
    }
    final route = Uri(
      path: '/admin/unified-tasks',
      queryParameters: {'employee': _employeeFilter},
    ).toString();
    await context.push(route);
    if (mounted) await _load();
  }

  Widget _officialTableCard(
    List<Map<String, dynamic>> tasks, {
    required List<Map<String, dynamic>> displayedTasks,
  }) {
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
    final sourceTask = orderedSources.isEmpty
        ? <String, dynamic>{}
        : orderedSources.first;
    final firstDescription = '${sourceTask['description'] ?? ''}';
    String value(String label) {
      final line = firstDescription
          .split('\n')
          .firstWhere((item) => item.startsWith('$label:'), orElse: () => '');
      return line.isEmpty ? '—' : line.substring(label.length + 1).trim();
    }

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
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: AppColors.navy,
            ),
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
    String officialCardStatusLabel(Map<String, dynamic> task) {
      final label = _taskStatusDisplayLabel(task);
      return label == 'التقرير بانتظار المراجعة' ? 'مراجعة' : label;
    }

    final officialRows = <Map<String, dynamic>>[];
    final rowPattern = RegExp(
      r'^صف الجدول:\s*(.*?)\s*\|\s*(.*?)\s*\|\s*(.*?)\s*$',
      multiLine: true,
    );
    for (final task in displayedTasks) {
      final description = '${task['description'] ?? ''}';
      final matches = rowPattern.allMatches(description).toList();
      if (matches.isEmpty) {
        final timeLine = description
            .split('\n')
            .firstWhere(
              (line) => line.startsWith('الوقت المحدد:'),
              orElse: () => 'الوقت المحدد: —',
            );
        final outputLine = description
            .split('\n')
            .firstWhere(
              (line) => line.startsWith('المخرج المطلوب:'),
              orElse: () => 'المخرج المطلوب: —',
            );
        officialRows.add({
          'taskId': '${task['id'] ?? ''}',
          '_task': task,
          'time': _displayTaskTableTime(
            timeLine.replaceFirst('الوقت المحدد:', '').trim(),
          ),
          'title': taskDisplayText(task['title'], fallback: 'مهمة'),
          'output': _cleanOfficialOutput(
            '${task['title'] ?? 'مهمة'}',
            outputLine.replaceFirst('المخرج المطلوب:', ''),
          ),
          'statusKey': _normalizedStatus(task),
          'status': officialCardStatusLabel(task),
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
            'status': officialCardStatusLabel(task),
          });
        }
      }
    }
    final hasOutputColumn = officialRows.any((row) {
      final output = '${row['output'] ?? ''}'.trim();
      return output.isNotEmpty && output != '—';
    });
    final columnWidths = hasOutputColumn
        ? const {
            0: FlexColumnWidth(0.9),
            1: FlexColumnWidth(1.3),
            2: FlexColumnWidth(1.8),
            3: FlexColumnWidth(1.1),
          }
        : const {
            0: FlexColumnWidth(0.9),
            1: FlexColumnWidth(2.5),
            2: FlexColumnWidth(1.1),
          };

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
            Row(
              textDirection: Directionality.of(context),
              children: [
                const Expanded(
                  child: Text(
                    'قائمة المهام',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppColors.navy,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: _officialTasksCollapsed
                      ? 'إظهار المهام'
                      : 'إخفاء المهام',
                  onPressed: () => setState(
                    () => _officialTasksCollapsed = !_officialTasksCollapsed,
                  ),
                  icon: Icon(
                    _officialTasksCollapsed
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 20,
                  ),
                ),
              ],
            ),
            if (!_officialTasksCollapsed)
              Table(
                textDirection: Directionality.of(context),
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                columnWidths: columnWidths,
                border: TableBorder(
                  horizontalInside: BorderSide(
                    color: Color(0xFFD8E4E0),
                    width: 0.8,
                  ),
                ),
                children: [
                  TableRow(
                    decoration: const BoxDecoration(color: Color(0xFFEAF1EF)),
                    children: [
                      _officialCell(
                        'الوقت',
                        bold: true,
                        background: const Color(0xFFEAF1EF),
                        singleLine: true,
                      ),
                      _officialCell(
                        'المهمة',
                        bold: true,
                        background: const Color(0xFFEAF1EF),
                      ),
                      if (hasOutputColumn)
                        _officialCell(
                          'المخرج',
                          bold: true,
                          background: const Color(0xFFEAF1EF),
                        ),
                      _officialCell(
                        'الحالة',
                        bold: true,
                        background: const Color(0xFFEAF1EF),
                      ),
                    ],
                  ),
                  ...officialRows.map(
                    (row) => TableRow(
                      children: [
                        _officialCell(
                          _displayTaskTableTime(row['time']),
                          singleLine: true,
                        ),
                        _officialTextCell(
                          section: 'المهمة',
                          time: row['time'] ?? '—',
                          text: row['title'] ?? '—',
                          row: row,
                        ),
                        if (hasOutputColumn)
                          _officialTextCell(
                            section: 'المخرج',
                            time: row['time'] ?? '—',
                            text: row['output'] ?? '—',
                            row: row,
                          ),
                        Container(
                          constraints: const BoxConstraints(minHeight: 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 7,
                          ),
                          alignment: Alignment.center,
                          child: _officialStatusChip(
                            row['statusKey'] ?? 'pending',
                            row['status'] ?? 'جديدة',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 8),
            Row(
              textDirection: Directionality.of(context),
              children: [
                const Expanded(
                  child: Text(
                    'بيانات الموظف والهدف',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppColors.navy,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: _officialHeaderCollapsed
                      ? 'إظهار بيانات الموظف'
                      : 'إخفاء بيانات الموظف',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(
                    () => _officialHeaderCollapsed = !_officialHeaderCollapsed,
                  ),
                  icon: Icon(
                    _officialHeaderCollapsed
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 20,
                  ),
                ),
              ],
            ),
            if (!_officialHeaderCollapsed) ...[
              const SizedBox(height: 5),
              compactGrid(employeeFields),
            ],
        ],
      ),
    );
  }

  List<Widget> _taskLedgerSlivers(List<Map<String, dynamic>> tasks) {
    final ordered = [...tasks]
      ..sort((a, b) {
        final left =
            '${a['updated_at'] ?? a['due_at'] ?? a['created_at'] ?? ''}';
        final right =
            '${b['updated_at'] ?? b['due_at'] ?? b['created_at'] ?? ''}';
        return _ledgerOrder == 'oldest'
            ? left.compareTo(right)
            : right.compareTo(left);
      });
    final buckets = _ledgerBuckets(ordered);
    return [
      if (ordered.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
            child: DropdownButtonFormField<String>(
              value: _ledgerOrder,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'ترتيب السجل',
                prefixIcon: const Icon(Icons.sort_rounded, size: 20),
                isDense: true,
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFFD8DEE8)),
                ),
              ),
              items: const [
                DropdownMenuItem(value: 'oldest', child: Text('الأقدم أولًا')),
                DropdownMenuItem(
                  value: 'latest',
                  child: Text('الأحدث تحديثًا أولًا'),
                ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _ledgerOrder = value);
              },
            ),
          ),
        ),
      if (buckets.isNotEmpty)
        SliverList(
          delegate: SliverChildBuilderDelegate((context, index) {
            final bucket = buckets[index];
            final key =
                bucket.groupId ?? 'task:${bucket.tasks.single['id'] ?? index}';
            return KeyedSubtree(
              key: ValueKey('ledger-entry-$key'),
              child: bucket.groupId == null
                  ? _ledgerEntry(bucket.tasks.single)
                  : _ledgerGroupEntry(bucket.groupId!, bucket.tasks),
            );
          }, childCount: buckets.length),
        ),
      if (ordered.isEmpty)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(28),
            child: Center(
              child: Text(
                'لا توجد سجلات في كشف المهام المطابق للبحث والمرشحات.',
              ),
            ),
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 6)),
    ];
  }

  List<Widget> _employeeReportSlivers(
    List<MapEntry<String, List<Map<String, dynamic>>>> reportGroups,
  ) {
    return reportGroups.map((group) {
      final employeeId = group.key;
      final tasks = group.value;
      return SliverList(
        delegate: SliverChildListDelegate([
          KeyedSubtree(
            key: ValueKey('employee-report-card-$employeeId'),
            child: _employeeReportCard(employeeId, tasks),
          ),
        ]),
      );
    }).toList();
  }

  List<MapEntry<String, List<Map<String, dynamic>>>> _employeeReportGroups() {
    if (_employeeSelectionRequired) {
      return <MapEntry<String, List<Map<String, dynamic>>>>[];
    }
    final query = _search.trim().toLowerCase();
    final reportsByEmployee = <String, List<Map<String, dynamic>>>{};
    for (final task in _tasks) {
      final taskId = '${task['id'] ?? ''}';
      if (taskId.isEmpty) continue;
      final report = _reportByTask[taskId];
      if (!isApprovedIndependentEmployeeReportTask(
        task,
        report,
        isUnifiedReportTask: _isUnifiedGroupReportTask(task),
      )) {
        continue;
      }
      final employeeId = '${task['assigned_to'] ?? ''}'.trim();
      if (employeeId.isEmpty ||
          !_employeeMatches(employeeId) ||
          !_matchesStatus(task, DateTime.now()) ||
          (_priorityFilter != 'all' &&
              _taskPriorityKey(task['priority']) != _priorityFilter)) {
        continue;
      }
      if (!employeeReportTimestampWithinRange(
        '${report?['submitted_at'] ?? ''}',
        _employeeReportStartDate ?? DateTime(2000),
        _employeeReportEndDate,
      )) {
        continue;
      }
      final employee = _employeeName(employeeId);
      final taskText = [
        _taskTitle(task),
        task['description']?.toString() ?? '',
        task['employee_no']?.toString() ?? '',
        _reportByTask[taskId]?['status']?.toString() ?? '',
      ].join(' ').toLowerCase();
      final employeeMatches = employee.toLowerCase().contains(query);
      if (query.isNotEmpty && !employeeMatches && !taskText.contains(query))
        continue;
      reportsByEmployee.putIfAbsent(employeeId, () => []).add(task);
    }
    final employeeIds = reportsByEmployee.keys.toList()
      ..sort((a, b) => _employeeName(a).compareTo(_employeeName(b)));
    return employeeIds.map((employeeId) {
      final employeeTasks = reportsByEmployee[employeeId]!;
      employeeTasks.sort((a, b) {
        final left =
            '${_reportByTask['${a['id'] ?? ''}']?['submitted_at'] ?? ''}';
        final right =
            '${_reportByTask['${b['id'] ?? ''}']?['submitted_at'] ?? ''}';
        return left.compareTo(right);
      });
      return MapEntry(employeeId, employeeTasks);
    }).toList();
  }

  String _employeeName(String employeeId) {
    final employee = _employees.cast<Map<String, dynamic>?>().firstWhere(
      (row) => '${row?['user_id'] ?? ''}' == employeeId,
      orElse: () => null,
    );
    final task = _tasks.cast<Map<String, dynamic>?>().firstWhere(
      (row) => '${row?['assigned_to'] ?? ''}' == employeeId,
      orElse: () => null,
    );
    return '${employee?['display_name'] ?? task?['employee_name'] ?? task?['display_name'] ?? employee?['employee_no'] ?? 'موظف'}';
  }

  Future<List<EmployeeReportFormDetail>> _ensureEmployeeReportDetails(
    String employeeId,
    List<Map<String, dynamic>> tasks,
  ) {
    final taskIds = tasks
        .map((task) => '${task['id'] ?? ''}')
        .where((taskId) => taskId.isNotEmpty)
        .toList();
    final taskSetKey = employeeReportTaskSetKey(taskIds);
    final cached = _employeeReportDetailsByEmployee[employeeId];
    if (cached != null &&
        _employeeReportTaskSetKeyByEmployee[employeeId] == taskSetKey) {
      return cached;
    }
    _employeeReportTaskSetKeyByEmployee[employeeId] = taskSetKey;
    _employeeApprovedFormCounts.remove(employeeId);
    final future = _loadEmployeeReportDetails(
      employeeId,
      taskIds,
      taskSetKey: taskSetKey,
    );
    _employeeReportDetailsByEmployee[employeeId] = future;
    return future;
  }

  Future<List<EmployeeReportFormDetail>> _loadEmployeeReportDetails(
    String employeeId,
    List<String> taskIds, {
    required String taskSetKey,
  }) async {
    if (taskIds.isEmpty) return const <EmployeeReportFormDetail>[];
    final chunks = employeeReportTaskIdChunks(taskIds);
    final forms = <EmployeeReportFormDetail>[];
    try {
      for (var offset = 0; offset < chunks.length; offset += 3) {
        final currentBatch = chunks.skip(offset).take(3);
        final responses = await Future.wait<dynamic>(
          currentBatch.map(
            (chunk) => Supabase.instance.client
                .rpc(
                  'get_visible_approved_employee_report_fields',
                  params: {'p_task_ids': chunk},
                )
                .timeout(const Duration(seconds: 25)),
          ),
        );
        for (final response in responses) {
          forms.addAll(employeeReportFormsFromApprovedBatch(response));
        }
      }
    } catch (_) {
      if (mounted &&
          _employeeReportTaskSetKeyByEmployee[employeeId] == taskSetKey) {
        setState(() => _employeeApprovedFormCounts[employeeId] = -1);
      }
      rethrow;
    }
    if (mounted &&
        _employeeReportTaskSetKeyByEmployee[employeeId] == taskSetKey) {
      setState(() => _employeeApprovedFormCounts[employeeId] = forms.length);
    }
    return forms;
  }

  void _retryEmployeeReportDetails(
    String employeeId,
    List<Map<String, dynamic>> tasks,
  ) {
    if (!mounted) return;
    final taskIds = tasks
        .map((task) => '${task['id'] ?? ''}')
        .where((taskId) => taskId.isNotEmpty)
        .toList();
    final taskSetKey = employeeReportTaskSetKey(taskIds);
    setState(() {
      _employeeApprovedFormCounts.remove(employeeId);
      _employeeReportTaskSetKeyByEmployee[employeeId] = taskSetKey;
      _employeeReportDetailsByEmployee[employeeId] = _loadEmployeeReportDetails(
        employeeId,
        taskIds,
        taskSetKey: taskSetKey,
      );
    });
  }

  Widget _employeeReportAnswer(String label, dynamic value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          textAlign: TextAlign.right,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: AppColors.navy,
          ),
        ),
        const SizedBox(height: 2),
        SelectableText(
          formatEmployeeReportValue(value),
          textAlign: TextAlign.right,
          style: const TextStyle(fontSize: 12, color: AppColors.navy),
        ),
      ],
    ),
  );

  String _employeeReportCellText(dynamic value) {
    if (value == null) return '—';
    return formatEmployeeReportValue(value);
  }

  Widget _employeeReportTable(Map<String, dynamic> field, dynamic value) {
    final rows = employeeReportTableRows(value);
    final columns = employeeReportTableColumns(field, rows);
    if (rows.isEmpty || columns.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text(
          'لا توجد صفوف قابلة للعرض.',
          textAlign: TextAlign.right,
          style: TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      );
    }
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: const Color(0xFFD7E1EC)),
          borderRadius: BorderRadius.circular(10),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 40,
            dataRowMinHeight: 40,
            dataRowMaxHeight: 72,
            horizontalMargin: 10,
            columnSpacing: 14,
            columns: [
              for (var index = 0; index < columns.length; index++)
                DataColumn(
                  label: Text(
                    employeeReportTableColumnLabel(columns[index], index),
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      color: AppColors.navy,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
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
                            _employeeReportCellText(
                              row['${column['key'] ?? ''}'],
                            ),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _employeeReportField(
    Map<String, dynamic> field,
    dynamic value,
    int index,
  ) {
    final label = employeeReportFieldLabel(field, index);
    final type = '${field['field_type'] ?? field['type'] ?? ''}';
    if (type != 'table') {
      return _employeeReportAnswer(
        label,
        formatEmployeeReportFieldValue(field, value),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppColors.navy,
            ),
          ),
          const SizedBox(height: 5),
          _employeeReportTable(field, value),
        ],
      ),
    );
  }

  Widget _employeeReportFormSection(EmployeeReportFormDetail form) {
    final renderedKeys = <String>{};
    final children = <Widget>[
      Text(
        form.title,
        textAlign: TextAlign.right,
        style: const TextStyle(
          fontWeight: FontWeight.w800,
          color: AppColors.navy,
        ),
      ),
      const SizedBox(height: 4),
    ];
    for (var index = 0; index < form.schema.length; index++) {
      final field = form.schema[index];
      final key = '${field['key'] ?? field['field_key'] ?? ''}'.trim();
      if (key.isNotEmpty) renderedKeys.add(key);
      children.add(
        _employeeReportField(
          field,
          key.isEmpty ? null : form.values[key],
          index,
        ),
      );
    }
    for (final entry in form.values.entries) {
      if (!renderedKeys.contains(entry.key)) {
        children.add(
          _employeeReportAnswer(
            employeeReportExtraFieldLabel(entry.key, renderedKeys.length),
            entry.value,
          ),
        );
      }
    }
    if (form.schema.isEmpty && form.values.isEmpty) {
      children.add(
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'لا توجد حقول محفوظة في هذا التقرير.',
            textAlign: TextAlign.right,
            style: TextStyle(color: AppColors.muted),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _employeeReportDetailsContent(
    String employeeId,
    List<Map<String, dynamic>> tasks,
  ) {
    final future = _ensureEmployeeReportDetails(employeeId, tasks);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: FutureBuilder<List<EmployeeReportFormDetail>>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Row(
                textDirection: TextDirection.rtl,
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 8),
                  Expanded(child: Text('جارٍ تحميل حقول التقارير المعتمدة…')),
                ],
              ),
            );
          }
          if (snapshot.hasError) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'تعذر تحميل حقول التقارير المعتمدة. حاول مرة أخرى.',
                  textAlign: TextAlign.right,
                  style: const TextStyle(color: Color(0xFFB3261E)),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () =>
                        _retryEmployeeReportDetails(employeeId, tasks),
                    icon: const Icon(Icons.refresh),
                    label: const Text('إعادة المحاولة'),
                  ),
                ),
              ],
            );
          }
          final forms = snapshot.data ?? const <EmployeeReportFormDetail>[];
          if (forms.isEmpty) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'لا توجد حقول تقارير معتمدة محفوظة لهذا الموظف.',
                textAlign: TextAlign.right,
                style: TextStyle(color: AppColors.muted),
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final form in forms) _employeeReportFormSection(form),
            ],
          );
        },
      ),
    );
  }

  Future<Uint8List> _buildApprovedEmployeeReportsPdf(
    Map<String, List<EmployeeReportFormDetail>> reportsByEmployee, {
    required String startDateLabel,
    required String endDateLabel,
  }) async {
    final reportTheme = await ReportPdfTheme.load();
    final document = pw.Document(theme: await ReportPdfTheme.pdfTheme());
    final naskhFont = await ReportPdfTheme.naskhFont();
    pw.Widget employeeReportsHeader(String employeeName) =>
        reportTheme.taskScreenHeader(
          title: 'كشف تقارير الموظف',
          titleFontSize: 14,
          titleHorizontalPadding: 12,
          titleVerticalPadding: 8,
          showGoldRules: false,
          metadata: [
            ['الموظف', employeeName],
            ['التاريخ', 'من $startDateLabel إلى $endDateLabel'],
          ],
          arabicFont: naskhFont,
        );

    pw.Widget fieldLabel(String label) => pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: pw.BoxDecoration(
        color: PdfColor.fromHex('#EAF3FA'),
        border: pw.Border.all(color: PdfColor.fromHex('#C8D8E7'), width: .5),
        borderRadius: pw.BorderRadius.circular(3),
      ),
      child: pw.Text(
        reportPdfSafeText(label),
        textDirection: pw.TextDirection.rtl,
        textAlign: pw.TextAlign.right,
        style: pw.TextStyle(
          font: naskhFont,
          fontSize: ReportPdfTheme.pdfFieldLabelFontSize,
          fontWeight: pw.FontWeight.bold,
          color: ReportPdfTheme.officialNavy,
        ),
      ),
    );

    pw.Widget sectionTitle(String title) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Container(
        margin: const pw.EdgeInsets.only(top: 3, bottom: 4),
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: pw.BoxDecoration(
          color: PdfColor.fromHex('#EAF3FA'),
          border: pw.Border.all(color: PdfColor.fromHex('#B8D0E3'), width: .6),
          borderRadius: pw.BorderRadius.circular(4),
        ),
        child: pw.Text(
          reportPdfSafeText(title),
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          style: pw.TextStyle(
            font: naskhFont,
            fontSize: 9.5,
            fontWeight: pw.FontWeight.bold,
            color: ReportPdfTheme.officialNavy,
          ),
        ),
      ),
    );

    pw.Widget answer(String label, dynamic value, {bool inline = false}) =>
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 2),
          child: pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(5),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromHex('#FBFCFD'),
              border: pw.Border.all(
                color: PdfColor.fromHex('#D7E1EC'),
                width: .5,
              ),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: inline
                ? pw.RichText(
                    textDirection: pw.TextDirection.rtl,
                    textAlign: pw.TextAlign.right,
                    text: pw.TextSpan(
                      children: [
                        pw.TextSpan(
                          text: '${reportPdfSafeText(label)}: ',
                          style: pw.TextStyle(
                            font: naskhFont,
                            fontSize: ReportPdfTheme.pdfFieldLabelFontSize,
                            fontWeight: pw.FontWeight.bold,
                            color: ReportPdfTheme.officialNavy,
                          ),
                        ),
                        pw.TextSpan(
                          text: reportPdfSafeText(
                            formatEmployeeReportValue(value),
                          ),
                          style: pw.TextStyle(
                            font: naskhFont,
                            fontSize: ReportPdfTheme.pdfFieldValueFontSize,
                            color: PdfColor.fromHex('#253746'),
                          ),
                        ),
                      ],
                    ),
                  )
                : pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                    children: [
                      fieldLabel(label),
                      pw.SizedBox(height: 3),
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(horizontal: 3),
                        child: pw.Text(
                          reportPdfSafeText(formatEmployeeReportValue(value)),
                          textDirection: pw.TextDirection.rtl,
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                            font: naskhFont,
                            fontSize: ReportPdfTheme.pdfFieldValueFontSize,
                            color: PdfColor.fromHex('#253746'),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        );

    List<pw.Widget> formWidgets(EmployeeReportFormDetail form) {
      final hasNotesField = form.schema.asMap().entries.any(
        (entry) => employeeReportFieldLabel(entry.value, entry.key) == 'ملاحظات',
      );
      final widgets = <pw.Widget>[
        if (!hasNotesField) ...[
          sectionTitle(form.title),
          pw.SizedBox(height: 5),
        ],
      ];
      final renderedKeys = <String>{};
      for (var index = 0; index < form.schema.length; index++) {
        final field = form.schema[index];
        final key = '${field['key'] ?? field['field_key'] ?? ''}'.trim();
        final label = employeeReportFieldLabel(field, index);
        if (key.isNotEmpty) renderedKeys.add(key);
        final value = key.isEmpty ? null : form.values[key];
        final isNotesField = label == 'ملاحظات';
        final displayLabel = isNotesField ? form.title : label;
        final type = '${field['field_type'] ?? field['type'] ?? ''}'
            .toLowerCase();
        if (type == 'table') {
          final rows = employeeReportTableRows(value);
          final columns = employeeReportTableColumns(field, rows);
          widgets.add(
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 4),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  fieldLabel(displayLabel),
                  pw.SizedBox(height: 3),
                  if (rows.isEmpty || columns.isEmpty)
                    pw.Text(
                      'لا توجد صفوف قابلة للعرض.',
                      textDirection: pw.TextDirection.rtl,
                      textAlign: pw.TextAlign.right,
                      style: pw.TextStyle(font: naskhFont, fontSize: ReportPdfTheme.pdfTableSmallFontSize),
                    )
                  else
                    pw.Table(
                      border: pw.TableBorder.all(
                        color: PdfColor.fromHex('#D7E1EC'),
                        width: 0.5,
                      ),
                      defaultVerticalAlignment:
                          pw.TableCellVerticalAlignment.middle,
                      children: [
                        pw.TableRow(
                          decoration: pw.BoxDecoration(
                            color: PdfColor.fromInt(0xFFF2F7FA),
                          ),
                          children: [
                            for (
                              var columnIndex = columns.length - 1;
                              columnIndex >= 0;
                              columnIndex--
                            )
                              pw.Padding(
                                padding: const pw.EdgeInsets.all(5),
                                child: pw.Text(
                                  reportPdfSafeText(
                                    employeeReportTableColumnLabel(
                                      columns[columnIndex],
                                      columnIndex,
                                    ),
                                  ),
                                  textDirection: pw.TextDirection.rtl,
                                  textAlign: pw.TextAlign.right,
                                  style: pw.TextStyle(
                                    font: naskhFont,
                                    fontSize: ReportPdfTheme.pdfTableSmallFontSize,
                                    fontWeight: pw.FontWeight.bold,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        for (final row in rows)
                          pw.TableRow(
                            children: [
                              for (
                                var columnIndex = columns.length - 1;
                                columnIndex >= 0;
                                columnIndex--
                              )
                                pw.Padding(
                                  padding: const pw.EdgeInsets.all(5),
                                  child: pw.Text(
                                    reportPdfSafeText(
                                      _employeeReportCellText(
                                        row['${columns[columnIndex]['key'] ?? ''}'],
                                      ),
                                    ),
                                    textDirection: pw.TextDirection.rtl,
                                    textAlign: pw.TextAlign.right,
                                    style: pw.TextStyle(
                                      font: naskhFont,
                                      fontSize: ReportPdfTheme.pdfTableSmallFontSize,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                ],
              ),
            ),
          );
        } else {
          widgets.add(
            answer(
              displayLabel,
              formatEmployeeReportFieldValue(field, value),
              inline: isNotesField,
            ),
          );
        }
      }
      for (final entry in form.values.entries) {
        if (!renderedKeys.contains(entry.key)) {
          widgets.add(
            answer(
              employeeReportExtraFieldLabel(entry.key, renderedKeys.length),
              entry.value,
            ),
          );
        }
      }
      if (form.schema.isEmpty && form.values.isEmpty) {
        widgets.add(
          pw.Text(
            reportPdfSafeText('لا توجد حقول محفوظة في هذا التقرير.'),
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(font: naskhFont, fontSize: 10),
          ),
        );
      }
      widgets.add(pw.SizedBox(height: 12));
      return widgets;
    }

    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (_) => [
          for (final entry in reportsByEmployee.entries) ...[
            employeeReportsHeader(_employeeName(entry.key)),
            for (final form in entry.value) ...formWidgets(form),
          ],
        ],
        footer: (context) => reportTheme.footer(context),
      ),
    );
    return document.save();
  }

  String _employeeReportsPdfFileName(String employeeId) {
    final safeName = _employeeName(employeeId)
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return '${safeName.isEmpty ? 'تقارير الموظف' : safeName}.pdf';
  }

  Future<void> _openEmployeeReportLogPdf({required bool preview}) async {
    try {
      final complete = await _ensureAllTaskPages();
      if (!complete) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_taskPageError ?? 'لم يكتمل تحميل سجل التقارير.')),
          );
        }
        return;
      }
      if (!mounted) return;
      final groups = _employeeReportGroups();
      if (groups.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('لا توجد تقارير مطابقة للطباعة أو المشاركة.'),
          ),
        );
        return;
      }
      final reportsByEmployee = <String, List<EmployeeReportFormDetail>>{};
      for (final group in groups) {
        final forms = await _ensureEmployeeReportDetails(
          group.key,
          group.value,
        );
        if (forms.isNotEmpty) reportsByEmployee[group.key] = forms;
      }
      if (reportsByEmployee.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('لا توجد تقارير معتمدة للطباعة أو المشاركة.'),
          ),
        );
        return;
      }
      String formatIsoDate(DateTime date) =>
          '${date.year.toString().padLeft(4, '0')}-'
          '${date.month.toString().padLeft(2, '0')}-'
          '${date.day.toString().padLeft(2, '0')}';
      final startDateLabel = _employeeReportStartDate == null
          ? '—'
          : formatIsoDate(_employeeReportStartDate!);
      final endDateLabel = formatIsoDate(_employeeReportEndDate);
      final bytes = await _buildApprovedEmployeeReportsPdf(
        reportsByEmployee,
        startDateLabel: startDateLabel,
        endDateLabel: endDateLabel,
      );
      final filename = groups.length == 1
          ? _employeeReportsPdfFileName(groups.single.key)
          : 'تقارير الموظفين.pdf';
      if (preview) {
        await Printing.layoutPdf(name: filename, onLayout: (_) async => bytes);
      } else {
        await Printing.sharePdf(bytes: bytes, filename: filename);
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر تجهيز ملف تقارير الموظفين. حاول مرة أخرى.'),
        ),
      );
    }
  }

  Widget _employeeReportCard(
    String employeeId,
    List<Map<String, dynamic>> tasks,
  ) {
    final name = _employeeName(employeeId);
    final approvedCount = _employeeApprovedFormCounts[employeeId];
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 10, 10, 4),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            label: 'تقارير الموظف: $name',
            child: Text(
              approvedCount == null
                  ? 'عدد التقارير المعتمدة: جارٍ الحساب…'
                  : approvedCount < 0
                  ? 'تعذر تحميل عدد التقارير المعتمدة'
                  : 'عدد التقارير المعتمدة: $approvedCount',
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: AppColors.navy,
                fontSize: 14,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            'الموظف: $name',
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
          const Divider(height: 14),
          _employeeReportDetailsContent(employeeId, tasks),
        ],
      ),
    );
  }

  List<TaskLedgerBucket> _ledgerBuckets(List<Map<String, dynamic>> ordered) {
    final groupingIdByTask = <String, String>{};
    final fallbackGroupIdByTask = <String, String>{};
    for (final task in ordered) {
      final taskId = '${task['id'] ?? ''}';
      final status = _normalizedStatus(task);
      if (!taskLedgerStatusCanGroup(status)) continue;

      final cycleId = _cycleByTask[taskId];
      if (cycleId != null) {
        groupingIdByTask[taskId] = 'cycle:$cycleId';
      }
      final titleGroupId = taskNameGroupingKey(task);
      if (titleGroupId.isNotEmpty) {
        fallbackGroupIdByTask[taskId] = titleGroupId;
      }
    }
    return groupTaskLedgerEntries(
      ordered,
      groupingIdByTask,
      groupSimilarTasks: _view == 'ledger',
      fallbackGroupIdByTask: fallbackGroupIdByTask,
    );
  }

  Future<void> _openLedgerDetails(String taskId) async {
    if (taskId.trim().isEmpty || _openingLedgerDetails) return;
    _openingLedgerDetails = true;
    try {
      await context.push('/tasks/$taskId');
    } finally {
      _openingLedgerDetails = false;
    }
  }

  Widget _ledgerGroupEntry(String cycleId, List<Map<String, dynamic>> members) {
    final expanded = _expandedLedgerGroups.contains(cycleId);
    final orderedMembers = [...members]
      ..sort((a, b) {
        final left =
            '${a['updated_at'] ?? a['due_at'] ?? a['created_at'] ?? ''}';
        final right =
            '${b['updated_at'] ?? b['due_at'] ?? b['created_at'] ?? ''}';
        return left.compareTo(right);
      });
    final statusCounts = <String, int>{};
    for (final task in members) {
      final status = _normalizedStatus(task);
      statusCounts.update(status, (count) => count + 1, ifAbsent: () => 1);
    }
    final statusSummary = statusCounts.entries
        .map(
          (entry) => '${_statusLabels[entry.key] ?? entry.key}: ${entry.value}',
        )
        .join(' · ');
    final hasLate = statusCounts.containsKey('late');
    final hasApproved = statusCounts.containsKey('approved');
    final latest = members.map((task) {
      final report = _reportByTask['${task['id'] ?? ''}'];
      final status = _normalizedStatus(task);
      return '${report?['reviewed_at'] ?? (status == 'late' ? task['due_at'] : null) ?? task['updated_at'] ?? task['due_at'] ?? task['created_at'] ?? ''}';
    }).toList()..sort();
    final employeeIds = members
        .map((task) => '${task['assigned_to'] ?? ''}'.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final employeeLabel = employeeIds.length > 1
        ? 'عدة موظفين'
        : employeeIds.isEmpty
        ? ''
        : (() {
            final employeeId = employeeIds.single;
            final employee = _employees
                .cast<Map<String, dynamic>?>()
                .firstWhere(
                  (row) => '${row?['user_id'] ?? ''}' == employeeId,
                  orElse: () => null,
                );
            return '${employee?['display_name'] ?? employee?['employee_no'] ?? 'موظف'}';
          })();
    final taskDisplayBuckets = groupSimilarTaskRowsForDisplay(orderedMembers);
    final parentTitleKey = taskNameGroupingKey(orderedMembers.first);
    final title = _taskTitlePreview(orderedMembers.first);
    final latestApproval = latest.isEmpty
        ? 'غير محدد'
        : _formatLedgerDate(latest.last);
    final hasPending = statusCounts.containsKey('pending');
    final latestLabel = hasLate && hasApproved
        ? 'آخر تاريخ للمجموعة'
        : hasLate
        ? 'آخر استحقاق'
        : hasApproved && !hasPending
        ? 'آخر اعتماد'
        : 'آخر تحديث';
    if (members.every((task) => _normalizedStatus(task) == 'approved')) {
      return _approvedLedgerGroupEntry(
        cycleId: cycleId,
        title: title,
        employeeLabel: employeeLabel,
        members: orderedMembers,
        statusSummary: statusSummary,
        latestLabel: latestLabel,
        latestApproval: latestApproval,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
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
                      const Icon(
                        Icons.folder_copy_outlined,
                        color: AppColors.green,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              title,
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: AppColors.navy,
                              ),
                            ),
                            if (employeeLabel.isNotEmpty)
                              Text(
                                'الموظف: $employeeLabel',
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.muted,
                                ),
                              ),
                            const SizedBox(height: 4),
                            Text(
                              'عدد المهام: ${members.length}',
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.muted,
                              ),
                            ),
                            Text(
                              'الحالة: $statusSummary · $latestLabel: $latestApproval',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: hasLate
                                    ? const Color(0xFFB3261E)
                                    : AppColors.green,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        expanded ? Icons.expand_less : Icons.expand_more,
                        color: AppColors.navy,
                      ),
                    ],
                  ),
                ),
              ),
              if (expanded) ...[
                const Divider(height: 1),
                for (final bucket in taskDisplayBuckets)
                  _ledgerGroupTaskBucketEntry(
                    bucket.tasks,
                    showTitle:
                        taskNameGroupingKey(bucket.tasks.first).isEmpty ||
                        taskNameGroupingKey(bucket.tasks.first) !=
                            parentTitleKey,
                  ),
                const SizedBox(height: 6),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _approvedLedgerGroupEntry({
    required String cycleId,
    required String title,
    required String employeeLabel,
    required List<Map<String, dynamic>> members,
    required String statusSummary,
    required String latestLabel,
    required String latestApproval,
  }) {
    final expanded = _expandedLedgerGroups.contains(cycleId);
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 5, 10, 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() {
              if (expanded) {
                _expandedLedgerGroups.remove(cycleId);
              } else {
                _expandedLedgerGroups.add(cycleId);
              }
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
              child: Row(
                textDirection: TextDirection.rtl,
                children: [
                  const Icon(
                    Icons.folder_copy_outlined,
                    color: AppColors.green,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          title,
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: AppColors.navy,
                          ),
                        ),
                        if (employeeLabel.isNotEmpty)
                          Text(
                            'الموظف: $employeeLabel',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.muted,
                            ),
                          ),
                        Text(
                          'عدد المهام: ${members.length}',
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.muted,
                          ),
                        ),
                        Text(
                          'الحالة: $statusSummary · $latestLabel: $latestApproval',
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.green,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    color: AppColors.navy,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 12),
            const Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text(
                  'تفاصيل السجلات',
                  style: TextStyle(fontSize: 11, color: AppColors.muted),
                ),
              ),
            ),
            _approvedLedgerRecordsTable(members),
          ],
        ],
      ),
    );
  }

  Widget _approvedLedgerRecordsTable(List<Map<String, dynamic>> tasks) {
    const borderColor = Color(0xFFDCE2E8);
    const headerColor = Color(0xFFEAF1EF);
    const columns = <String>[
      'السجل',
      'الحالة',
      'الأولوية',
      'تاريخ الإرسال',
      'آخر تحديث',
      'موعد المهمة',
    ];
    final header = TableRow(
      decoration: const BoxDecoration(color: headerColor),
      children: columns
          .map((label) => _approvedLedgerCell(label, header: true))
          .toList(),
    );
    final rows = tasks.asMap().entries.map((entry) {
      final task = entry.value;
      final taskId = '${task['id'] ?? ''}';
      final report = _reportByTask[taskId];
      final updated =
          report?['reviewed_at'] ?? task['updated_at'] ?? task['created_at'];
      final sent = task['assigned_at'] ?? task['created_at'];
      final priority = _priorityLabels['${task['priority'] ?? ''}'] ?? 'عادية';
      return TableRow(
        children: [
          InkWell(
            onTap: () => _openLedgerDetails(taskId),
            child: _approvedLedgerCell(
              'السجل ${entry.key + 1}\nعرض',
              emphasis: true,
            ),
          ),
          _approvedLedgerCell(_ledgerInstanceStatusLabel(task)),
          _approvedLedgerCell(priority),
          _approvedLedgerCell(_formatLedgerDate(sent)),
          _approvedLedgerCell(_formatLedgerDate(updated)),
          _approvedLedgerCell(_formatLedgerDate(task['due_at'])),
        ],
      );
    });
    return Table(
      textDirection: TextDirection.rtl,
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const {
        0: FlexColumnWidth(1),
        1: FlexColumnWidth(.82),
        2: FlexColumnWidth(.82),
        3: FlexColumnWidth(1.2),
        4: FlexColumnWidth(1.2),
        5: FlexColumnWidth(1.0),
      },
      border: TableBorder.all(color: borderColor, width: .6),
      children: [header, ...rows],
    );
  }

  Widget _approvedLedgerCell(
    String value, {
    bool header = false,
    bool emphasis = false,
  }) {
    return Container(
      constraints: const BoxConstraints(minHeight: 38),
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
      alignment: Alignment.center,
      child: Text(
        value,
        textAlign: TextAlign.center,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: emphasis ? AppColors.green : null,
          fontSize: header ? 8.5 : 9,
          fontWeight: header || emphasis ? FontWeight.w800 : FontWeight.w600,
          height: 1.25,
        ),
      ),
    );
  }

  Widget _ledgerGroupTaskBucketEntry(
    List<Map<String, dynamic>> tasks, {
    required bool showTitle,
  }) {
    final orderedTasks = [...tasks]
      ..sort((a, b) {
        final left = '${a['assigned_at'] ?? a['created_at'] ?? ''}';
        final right = '${b['assigned_at'] ?? b['created_at'] ?? ''}';
        return left.compareTo(right);
      });
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 7, 10, 0),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE5EAF0)),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showTitle)
            Text(
              _taskTitlePreview(orderedTasks.first),
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          if (orderedTasks.length > 1)
            Text(
              'عدد السجلات المتشابهة: ${orderedTasks.length}',
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 11, color: AppColors.muted),
            ),
          for (final entry in orderedTasks.asMap().entries) ...[
            if (entry.key > 0) const Divider(height: 12),
            _ledgerTaskInstanceRow(
              entry.value,
              index: entry.key,
              total: orderedTasks.length,
            ),
          ],
        ],
      ),
    );
  }

  Widget _ledgerTaskInstanceRow(
    Map<String, dynamic> task, {
    required int index,
    required int total,
  }) {
    final taskId = '${task['id'] ?? ''}';
    final status = _normalizedStatus(task);
    final isLate = status == 'late';
    final sentAt = _formatLedgerDate(task['assigned_at'] ?? task['created_at']);
    final updatedAt = _formatLedgerDate(
      task['updated_at'] ?? task['created_at'],
    );
    final priority = _priorityLabels['${task['priority'] ?? ''}'] ?? 'عادية';
    final statusLabel = _ledgerInstanceStatusLabel(task);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'السجل ${index + 1} · الحالة: $statusLabel · الأولوية: $priority',
          textAlign: TextAlign.right,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: isLate ? const Color(0xFFB3261E) : AppColors.green,
          ),
        ),
        Text(
          'تاريخ الإرسال: $sentAt · آخر تحديث: $updatedAt',
          textAlign: TextAlign.right,
          style: const TextStyle(fontSize: 11, color: AppColors.muted),
        ),
        Text(
          'موعد المهمة: ${_formatLedgerDate(task['due_at'])}',
          textAlign: TextAlign.right,
          style: const TextStyle(fontSize: 11, color: AppColors.muted),
        ),
        Wrap(
          alignment: WrapAlignment.start,
          textDirection: TextDirection.rtl,
          spacing: 6,
          children: [
            TextButton.icon(
              onPressed: () => _openLedgerDetails(taskId),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: Text(total > 1 ? 'عرض السجل ${index + 1}' : 'عرض المهمة'),
            ),
          ],
        ),
      ],
    );
  }

  String _ledgerInstanceStatusLabel(Map<String, dynamic> task) {
    if ('${task['status'] ?? ''}' == 'received' &&
        _normalizedStatus(task) == 'pending') {
      return 'مستلمة';
    }
    return _taskStatusDisplayLabel(task);
  }

  Widget _ledgerEntry(Map<String, dynamic> task) {
    if (_normalizedStatus(task) == 'approved') {
      final taskId = '${task['id'] ?? ''}';
      final report = _reportByTask[taskId];
      final employee = _employeeNameForTask(task);
      final approvedAt = _formatLedgerDate(
        report?['reviewed_at'] ?? task['updated_at'] ?? task['created_at'],
      );
      return Container(
        margin: const EdgeInsets.fromLTRB(10, 5, 10, 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              textDirection: TextDirection.rtl,
              children: [
                const Icon(
                  Icons.receipt_long_outlined,
                  color: AppColors.green,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _taskTitlePreview(task),
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: AppColors.navy,
                        ),
                      ),
                      Text(
                        'الموظف: $employee',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.muted,
                        ),
                      ),
                      Text(
                        'الحالة: معتمدة · آخر اعتماد: $approvedAt',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.green,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 12),
            const Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text(
                  'تفاصيل السجلات',
                  style: TextStyle(fontSize: 11, color: AppColors.muted),
                ),
              ),
            ),
            _approvedLedgerRecordsTable([task]),
          ],
        ),
      );
    }
    final report = _reportByTask['${task['id']}'];
    final dueAt = task['due_at'];
    final createdAt = task['created_at'];
    final updatedAt = task['updated_at'];
    final parsedDueAt = DateTime.tryParse('${dueAt ?? ''}');
    final parsedCreatedAt = DateTime.tryParse('${createdAt ?? ''}');
    final parsedUpdatedAt = DateTime.tryParse('${updatedAt ?? ''}');
    final showLastUpdated =
        parsedUpdatedAt != null &&
        (parsedCreatedAt == null ||
            !parsedUpdatedAt.isAtSameMomentAs(parsedCreatedAt)) &&
        (parsedDueAt == null || !parsedUpdatedAt.isAtSameMomentAs(parsedDueAt));
    final dateLabel = parsedDueAt != null ? 'موعد الاستحقاق' : 'تاريخ الإنشاء';
    final dateValue = _formatLedgerDate(
      parsedDueAt != null ? dueAt : createdAt,
    );
    return InkWell(
      onTap: () => _openLedgerDetails('${task['id'] ?? ''}'),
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
            Icon(Icons.receipt_long_outlined, color: AppColors.green),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _taskTitlePreview(task),
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppColors.navy,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '$dateLabel: $dateValue',
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.muted,
                    ),
                  ),
                  if (showLastUpdated)
                    Text(
                      'آخر تحديث: ${_formatLedgerDate(updatedAt)}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.muted,
                      ),
                    ),
                  Text(
                    'المهمة: ${_taskStatusDisplayLabel(task)} · التقرير: ${_reportStatusLabel(report?['status'])}',
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 12),
                  ),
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
