import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class EmployeeScreenAccessKeys {
  static const tasks = 'screen.tasks';
  static const currentTasks = 'tasks.current';
  static const taskLedger = 'tasks.ledger';
  static const reportLog = 'tasks.report_log';
  static const approvedCycles = 'tasks.approved_cycles';
  static const taskDetails = 'tasks.details';
  static const taskManagement = 'screen.task_management';
  static const taskCreation = 'screen.task_creation';
  static const reports = 'screen.reports';
  static const independentReports = 'screen.independent_reports';
  static const performance = 'screen.performance';
  static const reportDesigner = 'screen.report_designer';
  static const hr = 'screen.hr';
  static const attachments = 'screen.attachments';
  static const campaignCalculator = 'screen.campaign_calculator';
  static const agreements = 'screen.agreements';
  static const administration = 'screen.administration';
}

class EmployeeScreenAccessOption {
  const EmployeeScreenAccessOption(
    this.key,
    this.label, {
    this.group = 'الشاشات',
    this.indented = false,
  });

  final String key;
  final String label;
  final String group;
  final bool indented;
}

const employeeScreenAccessOptions = <EmployeeScreenAccessOption>[
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.tasks,
    'شاشة المهام',
    group: 'المهام',
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.currentTasks,
    'المهام الحالية',
    group: 'المهام',
    indented: true,
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.taskLedger,
    'سجل المهام',
    group: 'المهام',
    indented: true,
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.reportLog,
    'سجل التقارير ضمن المهام',
    group: 'المهام',
    indented: true,
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.approvedCycles,
    'المهام المعتمدة',
    group: 'المهام',
    indented: true,
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.taskDetails,
    'تفاصيل المهمة',
    group: 'المهام',
    indented: true,
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.taskManagement,
    'إدارة المهام',
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.taskCreation,
    'إنشاء المهام',
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.reports,
    'مراجعة تقارير الموظفين',
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.independentReports,
    'التقارير المستقلة وسجلها',
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.performance,
    'تحليلات الأداء',
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.reportDesigner,
    'مصمم التقارير',
  ),
  EmployeeScreenAccessOption(EmployeeScreenAccessKeys.hr, 'الموارد البشرية'),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.attachments,
    'مكتبة المرفقات',
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.campaignCalculator,
    'حاسبة الحملة',
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.agreements,
    'الاتفاقيات',
  ),
  EmployeeScreenAccessOption(
    EmployeeScreenAccessKeys.administration,
    'لوحة الإدارة',
  ),
];

class EmployeeScreenAccess extends ChangeNotifier {
  EmployeeScreenAccess._();

  static final EmployeeScreenAccess instance = EmployeeScreenAccess._();

  String? _loadedUserId;
  String? _loadingUserId;
  Future<void>? _loadingFuture;
  String? _organizationId;
  String? _membershipId;
  bool _manager = false;
  Map<String, bool> _screenAccess = const {};

  bool canOpen(String key) {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null || _loadedUserId != userId || _manager) return true;
    return _screenAccess[key] != false;
  }

  bool hasExplicitSetting(String key) {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    return userId != null &&
        _loadedUserId == userId &&
        _screenAccess.containsKey(key);
  }

  bool canOpenTaskSection(String view) {
    if (!canOpen(EmployeeScreenAccessKeys.tasks)) return false;
    final key = switch (view) {
      'tasks' => EmployeeScreenAccessKeys.currentTasks,
      'ledger' => EmployeeScreenAccessKeys.taskLedger,
      'report_log' => EmployeeScreenAccessKeys.reportLog,
      'approved_cycles' => EmployeeScreenAccessKeys.approvedCycles,
      _ => null,
    };
    return key == null || canOpen(key);
  }

  Future<void> loadCurrentUser({bool force = false}) async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return;
    if (!force && _loadedUserId == userId) return;
    if (!force && _loadingUserId == userId && _loadingFuture != null) {
      await _loadingFuture;
      return;
    }
    final future = _loadCurrentUser(userId);
    _loadingUserId = userId;
    _loadingFuture = future;
    try {
      await future;
    } finally {
      if (_loadingUserId == userId) {
        _loadingUserId = null;
        _loadingFuture = null;
      }
    }
  }

  Future<void> loadFromProfile(
    Map<String, dynamic> employee, {
    bool force = false,
  }) async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null || (!force && _loadedUserId == userId)) return;
    if (_loadingUserId == userId && _loadingFuture != null) {
      await _loadingFuture;
      return;
    }
    final future = _applyProfile(userId, employee);
    _loadingUserId = userId;
    _loadingFuture = future;
    try {
      await future;
    } finally {
      if (_loadingUserId == userId) {
        _loadingUserId = null;
        _loadingFuture = null;
      }
    }
  }

  Future<void> _loadCurrentUser(String userId) async {
    try {
      final raw = await Supabase.instance.client.rpc('mobile_my_profile');
      final employee = raw is Map ? raw['employee'] : null;
      if (employee is Map) {
        await _applyProfile(userId, Map<String, dynamic>.from(employee));
        return;
      }
    } catch (_) {
      // Existing data permissions remain authoritative; unavailable screen
      // settings default to open rather than changing data access.
    }
    _resetForUser(userId);
  }

  Future<void> _applyProfile(
    String userId,
    Map<String, dynamic> employee,
  ) async {
    final permissions = _stringSet(employee['permissions']);
    final roles = _roleSet(employee['roles']);
    _organizationId = _firstString(employee, const [
      'institutionId',
      'institution_id',
      'organization_id',
    ]);
    _membershipId = _firstString(employee, const ['id', 'membership_id']);
    _manager = permissions.contains('employees.manage') ||
        roles.contains('owner') ||
        roles.contains('admin_followup');
    if (_manager ||
        _organizationId == null ||
        _organizationId!.isEmpty ||
        _membershipId == null ||
        _membershipId!.isEmpty) {
      _screenAccess = const {};
      _loadedUserId = userId;
      notifyListeners();
      return;
    }
    try {
      final raw = await Supabase.instance.client.rpc(
        'get_employee_screen_access',
        params: {'p_organization_id': _organizationId},
      );
      _screenAccess = _decodeAccess(raw);
    } catch (_) {
      // Fail open only for this UI visibility layer. Existing backend checks
      // still govern every data read and action.
      _screenAccess = const {};
    }
    _loadedUserId = userId;
    notifyListeners();
  }

  void _resetForUser(String userId) {
    _organizationId = null;
    _membershipId = null;
    _manager = false;
    _screenAccess = const {};
    _loadedUserId = userId;
    notifyListeners();
  }

  static Map<String, bool> _decodeAccess(Object? raw) {
    if (raw is! Map) return const {};
    final result = <String, bool>{};
    for (final entry in raw.entries) {
      if (entry.value is bool) result['${entry.key}'] = entry.value as bool;
    }
    return result;
  }

  static Set<String> _stringSet(Object? value) => value is List
      ? value.map((item) => item.toString()).toSet()
      : <String>{};

  static Set<String> _roleSet(Object? value) {
    if (value is! List) return <String>{};
    return value.map((item) {
      if (item is Map) return '${item['code'] ?? ''}';
      return item.toString();
    }).where((role) => role.isNotEmpty).toSet();
  }

  static String? _firstString(Map<String, dynamic> values, List<String> keys) {
    for (final key in keys) {
      final value = values[key]?.toString().trim();
      if (value != null && value.isNotEmpty && value != 'null') return value;
    }
    return null;
  }

  Future<Map<String, bool>> loadEmployee({
    required String organizationId,
    required String membershipId,
  }) async {
    final raw = await Supabase.instance.client.rpc(
      'get_employee_screen_access',
      params: {
        'p_organization_id': organizationId,
        'p_membership_id': membershipId,
      },
    );
    return _decodeAccess(raw);
  }

  Future<void> saveEmployee({
    required String organizationId,
    required String membershipId,
    required Map<String, bool> access,
  }) async {
    final normalized = <String, bool>{
      for (final option in employeeScreenAccessOptions)
        option.key: access[option.key] ?? true,
    };
    await Supabase.instance.client.rpc(
      'set_employee_screen_access',
      params: {
        'p_organization_id': organizationId,
        'p_membership_id': membershipId,
        'p_screen_access': normalized,
      },
    );
    if (_membershipId == membershipId && _organizationId == organizationId) {
      _screenAccess = normalized;
      notifyListeners();
    }
  }
}

class EmployeeScreenAccessGate extends StatefulWidget {
  const EmployeeScreenAccessGate({
    super.key,
    required this.accessKey,
    required this.child,
  });

  final String accessKey;
  final Widget child;

  @override
  State<EmployeeScreenAccessGate> createState() =>
      _EmployeeScreenAccessGateState();
}

class _EmployeeScreenAccessGateState extends State<EmployeeScreenAccessGate> {
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await EmployeeScreenAccess.instance.loadCurrentUser();
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: EmployeeScreenAccess.instance,
    builder: (context, _) {
      if (_loading) {
        return const Center(child: CircularProgressIndicator());
      }
      if (EmployeeScreenAccess.instance.canOpen(widget.accessKey)) {
        return widget.child;
      }
      return Directionality(
        textDirection: TextDirection.rtl,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.visibility_off_outlined, size: 46),
                const SizedBox(height: 12),
                const Text(
                  'أوقفت الإدارة الوصول إلى هذه الشاشة لهذا الموظف.',
                  textAlign: TextAlign.center,
                ),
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
    },
  );
}
