import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/offline_queue.dart';
import '../../core/theme.dart';
import '../../shared/app_customizer.dart';
import '../../shared/app_shell.dart';
import '../../shared/offline_banner.dart';
import '../../shared/employee_screen_access.dart';
import '../../shared/task_delay.dart';
import '../../shared/user_error_messages.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _loading = true;
  bool _isOffline = false;
  String? _name;
  Map<String, int>? _summary;
  Set<String> _permissions = {};
  Set<String> _roles = {};
  RealtimeChannel? _tasksRealtime;
  Timer? _summaryRefreshTimer;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  int _request = 0;
  static const _homeCachePrefix = '@nexora/home-cache/v1/';

  static const _homeModules = <_Module>[
    _Module(
      'taskManagement',
      'إدارة المهام',
      'إدارة ومتابعة المهام',
      Icons.manage_search_outlined,
      '/admin/tasks',
    ),
    _Module(
      'reports',
      'التقارير',
      'التقارير المرفوعة للمراجعة والاعتماد',
      Icons.description_outlined,
      '/reports',
    ),
    _Module(
      'performance',
      'تحليلات أداء الموظفين والفروع',
      'تحليل الأداء ومقارنة الفروع',
      Icons.query_stats,
      '/admin/performance',
    ),
    _Module(
      'report-designer',
      'مصمم التقارير',
      'إدارة قوالب التقارير وإصداراتها',
      Icons.dashboard_customize_outlined,
      '/admin/report-designer',
    ),
    _Module(
      'hr',
      'الموارد البشرية',
      'اتفاقيات الموظفين وبيانات الموارد البشرية',
      Icons.badge_outlined,
      '/hr',
    ),
    _Module(
      'agreements',
      'الاتفاقية',
      'عرض اتفاقيات الموظفين والرد عليها',
      Icons.assignment_turned_in_outlined,
      '/agreement',
    ),
    _Module(
      'settings',
      'إعدادات التطبيق والحساب',
      'إعدادات الحساب والتطبيق',
      Icons.settings_outlined,
      '/settings',
    ),
    _Module(
      'attachments',
      'مكتبة المرفقات',
      'ملفات التقارير المحفوظة بحسب الموظف',
      Icons.folder_copy_outlined,
      '/attachments',
    ),
    _Module(
      'campaignCalculator',
      'حاسبة الحملة',
      'حساب حملات 10 أيام والحملة الشهرية',
      Icons.calculate_outlined,
      '/campaign-calculator',
    ),
  ];
  static const _metrics = <_Metric>[
    _Metric(
      'submitted',
      'بانتظار المراجعة',
      Icons.fact_check_outlined,
      Color(0xFFFFF0DC),
      Color(0xFF915511),
    ),
    _Metric(
      'late',
      'مهام متأخرة',
      Icons.schedule,
      Color(0xFFFFE2E7),
      Color(0xFFAB2B37),
    ),
    _Metric(
      'reports_pending',
      'تقارير غير معتمدة',
      Icons.pending_actions_outlined,
      Color(0xFFF0E7FF),
      Color(0xFF68419A),
    ),
    _Metric(
      'all',
      'إجمالي المهام',
      Icons.task_alt,
      Color(0xFFE0ECFF),
      Color(0xFF164C80),
    ),
    _Metric(
      'in_progress',
      'قيد التنفيذ',
      Icons.play_circle_outline,
      Color(0xFFE2F3EE),
      Color(0xFF146B50),
    ),
  ];

  bool get _manageTasks => _permissions.contains('tasks.manage');
  bool get _canOpenTaskLedger =>
      _manageTasks ||
      _permissions.contains('tasks.execute') ||
      _permissions.contains('tasks.review') ||
      _permissions.contains('reports.read_all');
  bool get _employeeManager =>
      _roles.any((r) => r == 'owner' || r == 'admin_followup') &&
      _permissions.contains('employees.manage');
  bool _allowed(String key) {
    switch (key) {
      case 'tasks':
        return _manageTasks || _permissions.contains('tasks.execute');
      case 'taskManagement':
        return _manageTasks;
      case 'independentTasks':
        return _manageTasks || _permissions.contains('tasks.execute');
      case 'reports':
        return _manageTasks &&
            (_permissions.contains('reports.read_all') ||
                _permissions.contains('tasks.review'));
      case 'employees':
        return _employeeManager ||
            (_manageTasks && _permissions.contains('employees.read'));
      case 'performance':
        return _manageTasks &&
            (_permissions.contains('tasks.review') ||
                _permissions.contains('reports.read_all'));
      case 'activity':
        return _manageTasks && _permissions.contains('audit.read');
      case 'report-designer':
        return _manageTasks && _permissions.contains('report_forms.manage');
      case 'agreements':
        return true;
      case 'hr':
        return _employeeManager &&
            _permissions.contains('employee_hr.read_all');
      case 'permissions':
      case 'settings':
        return _employeeManager;
      case 'attachments':
        return Supabase.instance.client.auth.currentUser != null;
      case 'campaignCalculator':
        return true;
      default:
        return false;
    }
  }

  String _moduleRoute(_Module item) {
    if (item.key == 'taskManagement') return '/admin/tasks?status=all';
    if (item.key == 'tasks') return _manageTasks ? '/admin/tasks' : '/tasks';
    if (item.key == 'reports' && _manageTasks) {
      return '/reports?status=submitted';
    }
    if (item.key == 'reports' && !_manageTasks) {
      return '/reports/independent?tab=history';
    }
    return item.route;
  }

  @override
  void initState() {
    super.initState();
    _subscribeToTaskChanges();
    _subscribeToConnectivity();
    _load();
  }

  void _subscribeToConnectivity() {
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
    if (wasOffline && !offline) _load();
  }

  void _subscribeToTaskChanges() {
    _tasksRealtime = Supabase.instance.client
        .channel('home-task-summary-live')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'tasks',
          callback: (_) => _scheduleSummaryRefresh(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'task_reports',
          callback: (_) => _scheduleSummaryRefresh(),
        )
      ..subscribe();
  }

  void _scheduleSummaryRefresh() {
    if (!mounted) return;
    _summaryRefreshTimer?.cancel();
    _summaryRefreshTimer = Timer(const Duration(milliseconds: 350), _load);
  }

  Future<void> _load() async {
    final ticket = ++_request;
    final client = Supabase.instance.client;
    if (client.auth.currentSession == null) {
      if (mounted) context.go('/login');
      return;
    }
    final uid = client.auth.currentUser?.id;
    if (uid != null && _summary == null) await _restoreCache(uid);
    if (mounted)
      setState(() {
        _loading = true;
    });
    try {
      final raw = await client.rpc('mobile_my_profile').timeout(
        const Duration(seconds: 10),
      );
      final root = raw is Map ? raw : const <dynamic, dynamic>{};
      final employee = root['employee'];
      if (employee is! Map)
        throw Exception(
          'الحساب غير مرتبط بملف موظف نشط. تواصل مع مسؤول النظام.',
        );
      final profile = Map<String, dynamic>.from(employee);
      final permissions = profile['permissions'] is List
          ? (profile['permissions'] as List).map((v) => v.toString()).toSet()
          : <String>{};
      final roles = profile['roles'] is List
          ? (profile['roles'] as List)
                .whereType<Map>()
                .map((r) => (r['code'] ?? '').toString())
                .toSet()
          : <String>{};
      final organization =
          (profile['institutionId'] ??
                  profile['institution_id'] ??
                  profile['organization_id'])
              ?.toString();
      final branch = _defaultBranch(profile);
      final name = (profile['fullName'] ?? profile['full_name'] ?? '')
          .toString();
      await EmployeeScreenAccess.instance.loadFromProfile(
        profile,
        force: true,
      );
      if (ticket != _request || !mounted) return;
      setState(() {
        _name = name;
        _permissions = permissions;
        _roles = roles;
      });

      final summary = await _loadSummary(
        client,
        organization,
        branch,
        permissions.contains('tasks.manage'),
        permissions.contains('tasks.execute'),
      ).timeout(const Duration(seconds: 12));
      if (ticket != _request || !mounted) return;
      setState(() {
        _summary = summary;
        _isOffline = false;
      });
      if (uid != null) await _saveCache(uid);
    } catch (error) {
      final networkError = await Connectivity().checkConnectivity().then(
        (results) => results.isEmpty ||
            results.every((result) => result == ConnectivityResult.none),
      ).catchError((_) => false);
      if (ticket == _request && mounted) {
        final recognizedNetworkError =
            networkError || await OfflineQueue.isNetworkError(error);
        setState(() {
          if (recognizedNetworkError) _isOffline = true;
        });
        if (!recognizedNetworkError) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                userErrorMessage(
                  error,
                  fallback: 'تعذر تحديث البيانات. حاول مرة أخرى.',
                ),
              ),
            ),
          );
        }
      }
    } finally {
      if (ticket == _request && mounted) setState(() => _loading = false);
    }
  }

  Future<void> _restoreCache(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_homeCachePrefix$uid');
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final map = Map<String, dynamic>.from(decoded);
      final summary = map['summary'];
      if (summary is! Map) return;
      final cachedSummary = <String, int>{};
      for (final entry in summary.entries) {
        final value = entry.value;
        if (value is num) cachedSummary[entry.key.toString()] = value.toInt();
      }
      if (cachedSummary.isEmpty || !mounted) return;
      final permissions = map['permissions'];
      final roles = map['roles'];
      setState(() {
        _name = map['name']?.toString();
        _summary = cachedSummary;
        _permissions = permissions is List
            ? permissions.map((value) => value.toString()).toSet()
            : <String>{};
        _roles = roles is List
            ? roles.map((value) => value.toString()).toSet()
            : <String>{};
        _loading = false;
      });
    } catch (_) {
      // Cache failures must never prevent the online load.
    }
  }

  Future<void> _saveCache(String uid) async {
    final summary = _summary;
    if (summary == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_homeCachePrefix$uid',
        jsonEncode({
          'savedAt': DateTime.now().toUtc().toIso8601String(),
          'name': _name,
          'permissions': _permissions.toList(),
          'roles': _roles.toList(),
          'summary': summary,
        }),
      );
    } catch (_) {
      // Online data remains valid even if local storage is unavailable.
    }
  }

  String? _defaultBranch(Map<String, dynamic> profile) {
    final value = profile['branches'];
    if (value is! List) return null;
    for (final item in value.whereType<Map>()) {
      if (item['isDefault'] == true || item['is_default'] == true) {
        final id = item['id'];
        if (id != null && id.toString().isNotEmpty) return id.toString();
      }
    }
    return null;
  }

  Future<Map<String, int>> _loadSummary(
    SupabaseClient client,
    String? organization,
    String? branch,
    bool manages,
    bool executes,
  ) async {
    final myReportCount = manages ? 0 : await _loadMyReportCount(client);
    if (!manages && !executes)
      return {
        'all': 0,
        'in_progress': 0,
        'submitted': 0,
        'late': 0,
        'reports_pending': myReportCount,
      };
    final user = client.auth.currentUser;
    if (user == null) throw Exception('انتهت الجلسة. سجّل الدخول مجددًا.');
    if (organization == null || organization.isEmpty)
      throw Exception('تعذر تحديد المؤسسة المرتبطة بالحساب.');
    const pageSize = 500;
    final tasks = <Map<String, dynamic>>[];
    for (var offset = 0; ; offset += pageSize) {
      final page = await client.rpc(
        'list_visible_tasks',
        params: {
          'p_organization_id': organization,
          'p_status': null,
          'p_assigned_to': manages ? null : user.id,
          'p_limit': pageSize,
          'p_offset': offset,
        },
      );
      final pageRows = (page as List)
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      tasks.addAll(
        pageRows.where(
          (row) => branch == null || row['branch_id']?.toString() == branch,
        ),
      );
      if (pageRows.length < pageSize) break;
    }
    // السجلات القديمة وتقارير مصمم التقارير تبقى محفوظة للتاريخ، لكنها لا
    // تدخل في إجمالي المهام التشغيلية. نستخدم نفس قاعدة شاشة المهام لمنع
    // ظهور رقم أكبر من عدد المهام الفعلية.
    final metricTasks = _deduplicateOperationalTasks(
      tasks.where((task) => !_isStandaloneReportTask(task)).toList(),
    );
    final visibleTasks = metricTasks
        .where((task) => _normalizeStatus('${task['status'] ?? ''}') != 'approved')
        .toList();
    tasks
      ..clear()
      ..addAll(visibleTasks);
    final reviewIds = <String>{};
    for (var start = 0; start < tasks.length; start += 200) {
      final ids = tasks
          .skip(start)
          .take(200)
          .map((t) => t['id'].toString())
          .toList();
      for (var offset = 0; ; offset += pageSize) {
        final rows = await client
            .from('task_reports')
            .select('id,task_id')
            .inFilter('task_id', ids)
            .eq('status', 'submitted')
            .order('id')
            .range(offset, offset + pageSize - 1);
        for (final row in (rows as List).whereType<Map>()) {
          if (row['task_id'] != null) reviewIds.add(row['task_id'].toString());
        }
        if ((rows as List).length < pageSize) break;
      }
    }
    final now = DateTime.now().toUtc();
    var active = 0, submitted = 0, late = 0;
    for (final task in tasks) {
      final status = _normalizeStatus((task['status'] ?? '').toString());
      if (status == 'in_progress') active++;
      final id = task['id']?.toString();
      if (status == 'submitted' || (id != null && reviewIds.contains(id)))
        submitted++;
    }
    for (final task in metricTasks) {
      if (taskIsLateForHomeMetric(task, now: now)) late++;
    }
    return {
      'all': tasks.length,
      'in_progress': active,
      'submitted': submitted,
      'late': late,
      'reports_pending': manages ? submitted : myReportCount,
    };
  }

  Future<int> _loadMyReportCount(SupabaseClient client) async {
    try {
      final raw = await client.rpc(
        'mobile_list_my_report_history',
        params: {'p_limit': 1, 'p_offset': 0},
      );
      if (raw is! Map) return 0;
      final count = raw['report_count'] ?? raw['total_count'];
      return count is num ? count.toInt() : int.tryParse('$count') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  bool _isStandaloneReportTask(Map<String, dynamic> task) {
    final title = '${task['title'] ?? ''}'.trim().toLowerCase();
    final description = '${task['description'] ?? ''}'.trim();
    if (description.contains('الجدول الموحد الرسمي:') ||
        title.startsWith('الجدول الموحد -')) return false;
    return title.startsWith('تقرير') ||
        title.startsWith('report') ||
        (task['report_required'] == true &&
            task['report_form_snapshot_id'] == null &&
            (description.contains('يرجى تعبئة التقرير') ||
                description.startsWith('التقرير المطلوب:')));
  }

  List<Map<String, dynamic>> _deduplicateOperationalTasks(
      List<Map<String, dynamic>> source) {
    final byKey = <String, Map<String, dynamic>>{};
    for (final task in source) {
      final title = '${task['title'] ?? ''}'.trim().toLowerCase();
      final assigned = '${task['assigned_to'] ?? ''}';
      final due = '${task['due_at'] ?? ''}'.split('T').first;
      final key = '$assigned|$due|$title';
      final current = byKey[key];
      if (current == null) {
        byKey[key] = task;
        continue;
      }
      final incomingUnified =
          '${task['description'] ?? ''}'.contains('الجدول الموحد الرسمي:');
      final currentUnified =
          '${current['description'] ?? ''}'.contains('الجدول الموحد الرسمي:');
      final incomingUpdated =
          '${task['updated_at'] ?? task['created_at'] ?? ''}';
      final currentUpdated =
          '${current['updated_at'] ?? current['created_at'] ?? ''}';
      if ((incomingUnified && !currentUnified) ||
          (incomingUnified == currentUnified &&
              incomingUpdated.compareTo(currentUpdated) > 0)) {
        byKey[key] = task;
      }
    }
    return byKey.values.toList();
  }

  String _normalizeStatus(String status) =>
      const {
        'new': 'pending',
        'received': 'pending',
        'on_hold': 'in_progress',
        'report_submitted': 'submitted',
        'completed_approved': 'approved',
        'needs_revision': 'rejected',
      }[status] ??
      status;

  @override
  void dispose() {
    _request++;
    _summaryRefreshTimer?.cancel();
    _connectivitySubscription?.cancel();
    final channel = _tasksRealtime;
    if (channel != null) Supabase.instance.client.removeChannel(channel);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: AppCustomizer.instance,
    builder: (context, _) => AppShell(
    title: 'الرئيسية',
    subtitle: _name == null || _name!.isEmpty
        ? 'بوابة العمل والتواصل الإداري'
        : 'مرحبًا ${_name!}',
    child: Stack(
      fit: StackFit.expand,
      children: [
        Container(
          color: Color(AppCustomizer.instance.backgroundColor),
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(10, 12, 10, 22),
        children: [
          if (_loading && _summary == null)
            const Padding(
              padding: EdgeInsets.all(36),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: LinearProgressIndicator(),
              ),
            AnimatedBuilder(
              animation: EmployeeScreenAccess.instance,
              builder: (context, _) => Column(
                children: [
                  _metricGrid(),
                  const SizedBox(height: 12),
                  _moduleGrid(_homeModules.where(_moduleVisible).toList()),
                  const SizedBox(height: 8),
                  for (final card in AppCustomizer.instance.customCards) ...[
                    const SizedBox(height: 10),
                    _customCard(card),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
      ),
        ),
        if (_isOffline)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: OfflineBanner(onRetry: _load),
          ),
      ],
    ),
    ),
  );

  Widget _metricGrid() => LayoutBuilder(
    builder: (context, constraints) {
      final visibleMetrics = _metrics.where(_metricVisible).toList();
      if (visibleMetrics.isEmpty) return const SizedBox.shrink();
      const gap = 4.0;
      final availableWidth = constraints.maxWidth -
          gap * (visibleMetrics.length - 1);
      final calculatedWidth = availableWidth / visibleMetrics.length;
      final itemWidth = calculatedWidth < 58 ? 58.0 : calculatedWidth;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          textDirection: TextDirection.rtl,
          children: [
            for (var index = 0; index < visibleMetrics.length; index++) ...[
              if (index > 0) const SizedBox(width: gap),
              SizedBox(
                width: itemWidth,
                height: 72,
                child: _metricCard(visibleMetrics[index]),
              ),
            ],
          ],
        ),
      );
    },
  );

  Widget _metricCard(_Metric item) {
    final isReport = item.key == 'reports_pending';
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(item.icon, color: item.foreground, size: 13),
          Text(
            _summary?[item.key]?.toString() ?? '—',
            maxLines: 1,
            style: TextStyle(
              fontSize: isReport ? 17 : 16,
              height: 1.05,
              fontWeight: FontWeight.w900,
              color: item.foreground,
            ),
          ),
          Text(
            AppCustomizer.instance.label(item.labelKey),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 7.5,
              height: 1.1,
              fontWeight: FontWeight.w800,
              color: item.foreground,
            ),
          ),
        ],
      ),
    );
    final onTap = _canOpenTaskLedger || isReport
        ? () {
            if (isReport) {
              final canReviewReports =
                  _permissions.contains('reports.read_all') ||
                  _permissions.contains('tasks.review') ||
                  _permissions.contains('report_submissions.review') ||
                  _permissions.contains('report_submissions.approve');
              context.go(
                canReviewReports
                    ? '/reports?status=submitted'
                    : '/reports/independent?tab=history',
              );
              return;
            }
            if (item.key == 'all') {
              context.go('/tasks?scope=all');
              return;
            }
            final status = switch (item.key) {
              'reports_pending' => 'submitted',
              'in_progress' => 'in_progress',
              'submitted' => 'submitted',
              'late' => 'late',
              _ => null,
            };
            final query = <String, String>{'tab': 'ledger', 'scope': 'all'};
            if (status != null) query['status'] = status;
            context.go(Uri(path: '/tasks', queryParameters: query).toString());
          }
        : null;

    if (isReport) {
      return Center(
        child: Material(
          color: item.background,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: 70, height: 70, child: content),
          ),
        ),
      );
    }
    return Material(
      color: AppCustomizer.instance.statsStyle == 'white'
          ? Colors.white
          : item.background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: item.foreground.withOpacity(0.15)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: SizedBox.expand(child: content),
      ),
    );
  }

  Widget _moduleGrid(List<_Module> modules) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 8.0;
      final columns = constraints.maxWidth >= 700 ? 3 : 2;
      final cardWidth = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        textDirection: TextDirection.rtl,
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final item in modules)
            SizedBox(width: cardWidth, child: _moduleCard(item)),
        ],
      );
    },
  );

  Widget _moduleCard(_Module item) => Card(
    color: Colors.white,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(
        AppCustomizer.instance.radius < 18
            ? 18.0
            : AppCustomizer.instance.radius,
      ),
    ),
    child: InkWell(
      onTap: () => context.go(_moduleRoute(item)),
      child: SizedBox(
        height: 112,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: Row(
            textDirection: TextDirection.rtl,
            children: [
              Icon(item.icon,
                  size: 27, color: Color(AppCustomizer.instance.primaryColor)),
              const SizedBox(width: 7),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      item.key == 'taskManagement' ||
                              item.key == 'agreements' ||
                              item.key == 'campaignCalculator'
                          ? item.title
                          : AppCustomizer.instance.label(item.labelKey),
                      textAlign: TextAlign.right,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.navy,
                        fontSize: AppCustomizer.instance.fontSize == 'large'
                            ? 15
                            : AppCustomizer.instance.fontSize == 'small'
                                ? 11
                                : 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.subtitle,
                      textAlign: TextAlign.right,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Color(0xFF4E596C),
                        fontSize: AppCustomizer.instance.fontSize == 'large'
                            ? 12
                            : AppCustomizer.instance.fontSize == 'small'
                                ? 9
                                : 10.5,
                        height: 1.4,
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

  bool _metricVisible(_Metric item) {
    if (!AppCustomizer.instance.isVisible(item.labelKey)) return false;
    if (item.key == 'reports_pending') {
      final canReviewReports = _permissions.contains('reports.read_all') ||
          _permissions.contains('tasks.review') ||
          _permissions.contains('report_submissions.review') ||
          _permissions.contains('report_submissions.approve');
      return EmployeeScreenAccess.instance.canOpen(
        canReviewReports
            ? EmployeeScreenAccessKeys.reports
            : EmployeeScreenAccessKeys.independentReports,
      );
    }
    return EmployeeScreenAccess.instance.canOpen(EmployeeScreenAccessKeys.tasks) &&
        (EmployeeScreenAccess.instance.canOpen(
              EmployeeScreenAccessKeys.currentTasks,
            ) ||
            EmployeeScreenAccess.instance.canOpen(
              EmployeeScreenAccessKeys.taskLedger,
            ));
  }

  bool _moduleVisible(_Module item) {
    final accessKey = switch (item.key) {
      'taskManagement' => EmployeeScreenAccessKeys.taskManagement,
      'reports' => _manageTasks
          ? EmployeeScreenAccessKeys.reports
          : EmployeeScreenAccessKeys.independentReports,
      'performance' => EmployeeScreenAccessKeys.performance,
      'report-designer' => EmployeeScreenAccessKeys.reportDesigner,
      'hr' => EmployeeScreenAccessKeys.hr,
      'agreements' => EmployeeScreenAccessKeys.agreements,
      'attachments' => EmployeeScreenAccessKeys.attachments,
      'campaignCalculator' => EmployeeScreenAccessKeys.campaignCalculator,
      _ => null,
    };
    if (accessKey != null) {
      final screenAccess = EmployeeScreenAccess.instance;
      if (!screenAccess.canOpen(accessKey)) return false;
      if (!screenAccess.hasExplicitSetting(accessKey) && !_allowed(item.key)) {
        return false;
      }
    } else if (!_allowed(item.key)) {
      return false;
    }
    return AppCustomizer.instance.isVisible(item.labelKey);
  }

  Widget _customCard(Map<String, dynamic> card) => Card(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppCustomizer.instance.radius),
        ),
        child: ListTile(
          leading: Icon(
            Icons.dashboard_outlined,
            color: Color(AppCustomizer.instance.primaryColor),
          ),
          title: Text('${card['title'] ?? ''}', textAlign: TextAlign.right),
          subtitle: Text(
            '${card['description'] ?? ''}',
            textAlign: TextAlign.right,
          ),
        ),
      );
}

class _Module {
  const _Module(this.key, this.title, this.subtitle, this.icon, this.route);
  final String key, title, subtitle, route;
  final IconData icon;
  String get labelKey => switch (key) {
        'tasks' => 'taskManagement',
        'independentTasks' => 'independentTasks',
        _ => key,
      };
}

class _Metric {
  const _Metric(
    this.key,
    this.title,
    this.icon,
    this.background,
    this.foreground,
  );
  final String key, title;
  final IconData icon;
  final Color background, foreground;
  String get labelKey => switch (key) {
        'all' => 'totalTasks',
        'in_progress' => 'inProgress',
        'submitted' => 'submitted',
        'late' => 'lateTasks',
        'reports_pending' => 'reports',
        _ => key,
      };
}
