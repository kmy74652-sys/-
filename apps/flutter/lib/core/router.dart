import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/auth/login_screen.dart';
import '../features/home/home_screen.dart';
import '../features/home/campaign_calculator_screen.dart';
import '../features/home/unified_task_table_screen.dart';
import '../features/tasks/tasks_screen.dart';
import '../features/tasks/task_detail_screen.dart';
import '../features/tasks/employee_attachment_library_screen.dart';
import '../features/admin/report_designer_screen.dart';
import '../features/admin/task_management_screen.dart';
import '../features/admin/admin_screen.dart';
import '../features/admin/performance_analytics_screen.dart';
import '../features/reports/reports_screen.dart';
import '../features/reports/independent_reports_screen.dart';
import '../features/hr/hr_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/agreements/agreements_screen.dart';
import '../shared/app_shell.dart';
import '../shared/employee_screen_access.dart';
import 'shell_title.dart';

class _AuthRefreshNotifier extends ChangeNotifier {
  _AuthRefreshNotifier() {
    _subscription = Supabase.instance.client.auth.onAuthStateChange.listen((_) {
      notifyListeners();
    });
  }
  late final StreamSubscription<AuthState> _subscription;

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}

late final GoRouter appRouter;

class _PermissionGate extends StatefulWidget {
  const _PermissionGate({required this.permissions, required this.child});

  final Set<String> permissions;
  final Widget child;

  @override
  State<_PermissionGate> createState() => _PermissionGateState();
}

class _PermissionGateState extends State<_PermissionGate> {
  bool _loading = true;
  bool _allowed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await Supabase.instance.client.rpc('mobile_my_profile');
      final employee = raw is Map ? raw['employee'] : null;
      final rawPermissions = employee is Map ? employee['permissions'] : null;
      final permissions = rawPermissions is List
          ? rawPermissions.map((value) => value.toString()).toSet()
          : <String>{};
      if (!mounted) return;
      setState(() {
        _allowed = permissions.intersection(widget.permissions).isNotEmpty;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() { _allowed = false; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(),
      );
    }
    if (_allowed) return widget.child;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 48),
              const SizedBox(height: 12),
              const Text('لا تملك الصلاحية اللازمة لفتح هذه الشاشة.', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => context.go('/'),
                icon: const Icon(Icons.home_outlined),
                label: const Text('العودة إلى الرئيسية'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void initializeRouter() {
  final authRefresh = _AuthRefreshNotifier();
  appRouter = GoRouter(
    refreshListenable: authRefresh,
    initialLocation: '/',
    redirect: (context, state) {
      final signedIn = Supabase.instance.client.auth.currentSession != null;
      final atLogin = state.matchedLocation == '/login';
      if (!signedIn && !atLogin) return '/login';
      if (signedIn && atLogin) return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      ShellRoute(
        builder: (context, state, child) {
          final controller = AppShellRouteController();
          return AppShell(
            title: shellTitleForUri(state.uri),
            resizeToAvoidBottomInset: state.uri.path.startsWith('/tasks/'),
            routeController: controller,
            child: AppShellRouteScope(controller: controller, child: child),
          );
        },
        routes: [
          GoRoute(
            path: '/',
            pageBuilder: (context, state) =>
                NoTransitionPage(key: state.pageKey, child: const HomeScreen()),
          ),
          GoRoute(
            path: '/campaign-calculator',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.campaignCalculator,
                child: const CampaignCalculatorScreen(),
              ),
            ),
          ),
          GoRoute(
            path: '/tasks',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.tasks,
                child: AnimatedBuilder(
                  animation: EmployeeScreenAccess.instance,
                  builder: (context, _) => TasksScreen(
                    initialStatus: state.uri.queryParameters['status'],
                    initialView: state.uri.queryParameters['tab'],
                    showAllEmployees:
                        state.uri.queryParameters['scope'] == 'all',
                  ),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/admin/unified-tasks',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              // شاشة الجدول الموحد تفحص صلاحية tasks.manage ضمن تحميلها
              // وتعرض رسالة الخطأ المناسبة؛ لا نكرر RPC هنا حتى لا تظهر
              // طبقة تحميل ثانية بين الرئيسية وشاشة إنشاء المهام.
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.taskCreation,
                child: UnifiedTaskTableScreen(
                  employeeUserId: state.uri.queryParameters['employee'],
                  approvedCycleId: state.uri.queryParameters['cycle'],
                  approvedCycleCustomization:
                      state.uri.queryParameters['customize'] == 'true',
                  initialReportMode:
                      state.uri.queryParameters['reportMode'] == 'general'
                          ? 'general'
                          : 'auto',
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/tasks/:taskId',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.tasks,
                child: EmployeeScreenAccessGate(
                  accessKey: EmployeeScreenAccessKeys.taskDetails,
                  child: TaskDetailScreen(
                    taskId: state.pathParameters['taskId']!,
                  ),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/attachments',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.attachments,
                child: EmployeeAttachmentLibraryScreen(),
              ),
            ),
          ),
          GoRoute(
            path: '/admin',
            redirect: (context, state) {
              final section = state.uri.queryParameters['section'];
              // لا توجد شاشة عامة مستقلة للوحة الإدارة؛ افتح الأقسام الفعلية
              // فقط، وأعد أي رابط قديم للوحة العامة إلى الرئيسية.
              if (section == 'tasks') return '/admin/tasks?status=all';
              return section == null || section.isEmpty || section == 'overview'
                  ? '/'
                  : null;
            },
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.administration,
                child: AdminScreen(
                  initialSection: state.uri.queryParameters['section'],
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/admin/tasks',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.taskManagement,
                child: _PermissionGate(
                  permissions: {'tasks.manage'},
                  child: TaskManagementScreen(
                    initialTaskFilter: state.uri.queryParameters['status'] ?? 'all',
                    initialEmployeeId: state.uri.queryParameters['employee'],
                  ),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/admin/task-management',
            redirect: (context, state) {
              final query = Map<String, String>.from(state.uri.queryParameters);
              query.putIfAbsent('status', () => 'all');
              return Uri(path: '/admin/tasks', queryParameters: query).toString();
            },
          ),
          GoRoute(
            path: '/admin/unified-task-management',
            redirect: (context, state) => '/admin/tasks?status=all',
          ),
          GoRoute(
            path: '/admin/report-designer',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.reportDesigner,
                child: const _PermissionGate(
                  permissions: {'tasks.manage'},
                  child: ReportDesignerScreen(),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/admin/performance',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.performance,
                child: const _PermissionGate(
                  permissions: {'tasks.review', 'reports.read_all'},
                  child: PerformanceAnalyticsScreen(),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/reports',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.reports,
                child: _PermissionGate(
                  permissions: {
                    'reports.read_all',
                    'tasks.review',
                    'tasks.manage',
                    'report_submissions.review',
                    'report_submissions.approve',
                  },
                  child: ReportsScreen(
                    initialFilter: state.uri.queryParameters['status'],
                  ),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/reports/daily',
            redirect: (context, state) => '/reports/independent',
          ),
          GoRoute(
            path: '/reports/independent',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.independentReports,
                child: IndependentReportsScreen(
                  initialTab: state.uri.queryParameters['tab'] == 'history' ? 1 : 0,
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/hr',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.hr,
                child: const HrScreen(),
              ),
            ),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: SettingsScreen(),
            ),
          ),
          GoRoute(
            path: '/agreement',
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: EmployeeScreenAccessGate(
                accessKey: EmployeeScreenAccessKeys.agreements,
                child: const AgreementsScreen(),
              ),
            ),
          ),
        ],
      ),
    ],
  );
}
