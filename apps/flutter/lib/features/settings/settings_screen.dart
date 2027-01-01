import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme.dart';
import '../../shared/app_shell.dart';
import '../../shared/user_error_messages.dart';
import '../../shared/app_customizer.dart';
import '../../shared/organization_branding.dart';
import '../../shared/ui_labels.dart';
import '../../shared/employee_screen_access.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _db = Supabase.instance.client;
  bool _busy = true, _allowed = false, _owner = false;
  bool _fontSaving = false;
  String? _fontError;
  bool _branchManagementAllowed = false;
  bool _activityAllowed = false;
  bool _brandBusy = false;
  bool _identityExpanded = false;
  bool _pdfIdentityExpanded = false;
  bool _autoIssueExpanded = false;
  bool _autoIssueTimeBusy = false;
  TimeOfDay _automaticTaskIssueTime = const TimeOfDay(hour: 2, minute: 0);
  String _organizationTimezone = 'Asia/Aden';
  String? _autoIssueError;
  bool _createEmployeeExpanded = false;
  bool _employeeAccountsExpanded = false;
  bool _screenAccessExpanded = false;
  bool _screenAccessLoading = false;
  bool _screenAccessSaving = false;
  String? _screenAccessEmployeeId;
  String? _screenAccessError;
  String? _screenAccessSaved;
  Map<String, bool> _employeeScreenAccess = {};
  String? _error;
  String _organizationId = '';
  String? _logoUrl;
  Uint8List? _pendingLogoBytes;
  String? _pendingLogoMime;
  List<Map<String, dynamic>> _people = [], _branches = [];
  final Map<String, List<Map<String, dynamic>>> _audit = {};
  final Map<String, TextEditingController> _loginCodes = {};
  String? _busyEmployeeId;
  final Set<String> _expandedEmployees = {};
  final _name = TextEditingController(),
      _number = TextEditingController(),
      _code = TextEditingController();
  final _brandName = TextEditingController(),
      _tagline = TextEditingController();
  final _pdfArabicName = TextEditingController(),
      _pdfEnglishName = TextEditingController(),
      _pdfTitle = TextEditingController(),
      _pdfPhone = TextEditingController(),
      _pdfAddress = TextEditingController(),
      _pdfFooter = TextEditingController();
  String _role = 'warehouse_worker', _branchId = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _number.dispose();
    _code.dispose();
    _brandName.dispose();
    _tagline.dispose();
    _pdfArabicName.dispose();
    _pdfEnglishName.dispose();
    _pdfTitle.dispose();
    _pdfPhone.dispose();
    _pdfAddress.dispose();
    _pdfFooter.dispose();
    for (final controller in _loginCodes.values) {
      controller.clear();
      controller.dispose();
    }
    super.dispose();
  }

  Future<bool> _load() async {
    if (mounted)
      setState(() {
        _busy = true;
        _error = null;
      });
    try {
      final result = await _db.rpc('mobile_my_profile');
      final root = Map<String, dynamic>.from(result as Map);
      final employee = Map<String, dynamic>.from(
        root['employee'] as Map? ?? {},
      );
      final roles = (employee['roles'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final permissions = (employee['permissions'] as List? ?? [])
          .map((e) => e.toString())
          .toSet();
      _owner = roles.any((r) => r['code'] == 'owner');
      _branchManagementAllowed =
          permissions.contains('branches.manage') ||
          permissions.contains('branches.read_all');
      _activityAllowed = permissions.contains('audit.read');
      // العقد الإداري يمنح هذه الوظائف للمالك والمدير التنفيذي المخوّل؛
      // لا نحصر الواجهة بالمالك ما دام الـBackend أعاد الصلاحية صراحة.
      _allowed = permissions.contains('employees.manage');
      _organizationId = '${employee['institutionId'] ?? ''}';
      if (!_allowed) {
        _people = [];
        return true;
      }
      final response = await _db.functions.invoke(
        'employee-code-auth',
        body: {'action': 'list'},
      );
      if (response.data is! Map) throw Exception('تعذر قراءة قائمة الموظفين.');
      final data = Map<String, dynamic>.from(response.data as Map);
      _people = (data['employees'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _branches = (data['branches'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where((e) => e['is_active'] == true)
          .toList();
      final brand = await _db
          .from('organizations')
          .select('name,settings,timezone')
          .eq('id', _organizationId)
          .maybeSingle();
      var organizationName = '${brand?['name'] ?? ''}'.trim();
      final settings = Map<String, dynamic>.from(
        brand?['settings'] as Map? ?? {},
      );
      _automaticTaskIssueTime = _parseAutoIssueTime(
        settings['automatic_task_reissue_time'],
      );
      final timezone = '${brand?['timezone'] ?? ''}'.trim();
      _organizationTimezone = timezone.isEmpty ? 'Asia/Aden' : timezone;
      final branding = Map<String, dynamic>.from(
        settings['branding'] as Map? ?? {},
      );
      var tagline = '${branding['tagline'] ?? ''}'.trim();
      var logoUrl = branding['logo_url'] as String?;
      // قد تمنع RLS قراءة صف organizations مباشرة رغم أن ترويسة التطبيق
      // قادرة على قراءة الهوية من المصدر المخصص للجلسة. لا نترك حقل الاسم
      // فارغًا لأن RPC الحفظ يرفضه عمدًا.
      if (organizationName.isEmpty || tagline.isEmpty) {
        final sessionBranding = await OrganizationBrandingStore.instance.forSession();
        if (organizationName.isEmpty) organizationName = sessionBranding.name.trim();
        if (tagline.isEmpty) tagline = sessionBranding.tagline.trim();
      }
      _brandName.text = organizationName;
      _tagline.text = tagline;
      final customizer = AppCustomizer.instance;
      await customizer.load();
      _pdfArabicName.text = organizationName;
      _pdfEnglishName.text = branding['english_name']?.toString().trim().isNotEmpty == true
          ? '${branding['english_name']}'
          : customizer.reportEnglishCompanyName;
      _pdfTitle.text = customizer.reportUnifiedTitle;
      _pdfPhone.text = branding['phone']?.toString().trim().isNotEmpty == true
          ? '${branding['phone']}'
          : customizer.reportPhone;
      _pdfAddress.text = branding['address']?.toString().trim().isNotEmpty == true
          ? '${branding['address']}'
          : customizer.reportAddress;
      _pdfFooter.text = customizer.reportFooterText;
      _logoUrl = logoUrl;
      return true;
    } catch (_) {
      _error = 'تعذر تحميل الإعدادات. تحقق من الصلاحيات والاتصال.';
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() async {
    if (_name.text.trim().length < 2 ||
        !RegExp(r'^\d{1,32}$').hasMatch(_number.text.trim()) ||
        !RegExp(r'^\S{3,30}$').hasMatch(_code.text) ||
        (_role != 'owner' && _branchId.isEmpty)) {
      setState(
        () => _error =
            'أدخل الاسم والرقم الوظيفي ورمزًا من 3 إلى 30 محرفًا دون مسافات واختر الفرع.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _db.functions.invoke(
        'employee-code-auth',
        body: {
          'action': 'create_employee',
          'employeeNo': _number.text.trim(),
          'fullName': _name.text.trim(),
          'code': _code.text,
          'roleCode': _role,
          'branchId': _role == 'owner' ? null : _branchId,
        },
      );
      _name.clear();
      _number.clear();
      _code.clear();
      await _load();
    } on FunctionException catch (error) {
      final rawDetails = error.details;
      final details = rawDetails is Map
          ? '${rawDetails['error'] ?? rawDetails['message'] ?? rawDetails}'
          : '$rawDetails';
      final message = switch (details) {
        String value when value.contains('employee_no_exists') => 'الرقم الوظيفي مستخدم مسبقًا.',
        String value when value.contains('branch_not_found') => 'الفرع المحدد غير موجود أو غير نشط.',
        String value when value.contains('employee_access_management_permission_required') => 'لا تملك صلاحية إنشاء حسابات الموظفين.',
        String value when value.contains('invalid_employee_payload') => 'تحقق من الاسم والرقم الوظيفي والدور والفرع.',
        String value when value.contains('employee_auth_exists') => 'يوجد حساب مصادقة قديم مرتبط بهذا الرقم. استخدم رقمًا وظيفيًا آخر أو احذف الحساب القديم من إدارة المستخدمين.',
        String value when value.contains('employee_auth_lookup_failed') => 'تعذر التحقق من حساب المصادقة القديم. حاول مجددًا.',
        String value when value.contains('employee_auth_create_failed') => 'تعذر إنشاء حساب المصادقة. تحقق من إعدادات Supabase ثم حاول مجددًا.',
        String value when value.contains('employee_auth_provider_failed') => 'رفضت خدمة مصادقة Supabase إنشاء الحساب. تحقق من إعدادات Auth أو سجلات Supabase ثم حاول مجددًا.',
        String value when value.contains('employee_create_failed') => 'تعذر إنشاء ملف الموظف. لم يتم إنشاء حساب ناقص.',
        String value when value.contains('employee_access_setup_failed') => 'تعذر ربط صلاحيات الموظف. لم يتم إنشاء حساب ناقص.',
        String value when value.contains('access_code_create_failed') => 'تعذر حفظ رمز الدخول. تحقق من إعدادات حساب الموظف.',
        String value when value.contains('employee_code_auth_unavailable') => 'خدمة إنشاء الحساب غير متاحة حاليًا. تحقق من نشر خدمة Supabase ثم حاول مجددًا.',
        String value when value.contains('database_update_required') => 'قاعدة البيانات تحتاج إلى تحديث متوافق مع هذه النسخة. راجع نشر Supabase ثم حاول مجددًا.',
        _ => 'تعذر إنشاء الحساب؛ راجع الصلاحيات والبيانات ثم حاول مجددًا.',
      };
      if (mounted) setState(() { _busy = false; _error = message; });
    } catch (_) {
      if (mounted) setState(() { _busy = false; _error = 'تعذر الاتصال بخدمة إنشاء الحساب.'; });
    }
  }

  Future<void> _edit(Map<String, dynamic> person) async {
    final name = TextEditingController(text: '${person['fullName'] ?? ''}');
    final number = TextEditingController(text: '${person['employeeNo'] ?? ''}');
    var role = '${person['roleCode'] ?? 'warehouse_worker'}';
    var branch = '${person['branchId'] ?? ''}';
    var status = person['status'] == 'active' ? 'active' : 'suspended';
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: const Text('تعديل بيانات الموظف', textAlign: TextAlign.right),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'الاسم'),
                ),
                TextField(
                  controller: number,
                  decoration: const InputDecoration(labelText: 'الرقم الوظيفي'),
                ),
                DropdownButtonFormField<String>(
                  value: role,
                  decoration: const InputDecoration(labelText: 'الدور'),
                  items: [
                    const DropdownMenuItem(
                      value: 'admin_followup',
                      child: Text('المدير التنفيذي'),
                    ),
                    const DropdownMenuItem(
                      value: 'accountant',
                      child: Text('المحاسب'),
                    ),
                    const DropdownMenuItem(
                      value: 'warehouse_keeper',
                      child: Text('أمين المخازن'),
                    ),
                    const DropdownMenuItem(
                      value: 'warehouse_worker',
                      child: Text('عامل تحميل'),
                    ),
                    if (_owner)
                      const DropdownMenuItem(
                        value: 'owner',
                        child: Text('صاحب المؤسسة'),
                      ),
                  ],
                  onChanged: (v) => refresh(() => role = v ?? role),
                ),
                if (role != 'owner')
                  DropdownButtonFormField<String>(
                    value: _branches.any((b) => b['id'] == branch)
                        ? branch
                        : null,
                    decoration: const InputDecoration(labelText: 'الفرع'),
                    items: _branches
                        .map(
                          (b) => DropdownMenuItem(
                            value: '${b['id']}',
                            child: Text('${b['name']}'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => refresh(() => branch = v ?? ''),
                  ),
                SwitchListTile(
                  title: const Text('الحساب نشط'),
                  value: status == 'active',
                  onChanged: (v) =>
                      refresh(() => status = v ? 'active' : 'suspended'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                if (status !=
                    (person['status'] == 'active' ? 'active' : 'suspended')) {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('تأكيد تغيير الحالة'),
                      content: const Text(
                        'سيؤثر هذا الإجراء على قدرة الموظف على استخدام حسابه. متابعة؟',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('رجوع'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('تأكيد'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed != true) return;
                }
                try {
                  await _db.functions.invoke(
                    'employee-code-auth',
                    body: {
                      'action': 'update_employee',
                      'employeeId': person['id'],
                      'employeeNo': number.text.trim(),
                      'fullName': name.text.trim(),
                      'roleCode': role,
                      'branchId': role == 'owner' ? null : branch,
                      'status': status,
                    },
                  );
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  await _load();
                } catch (_) {
                  if (mounted) setState(() => _error = 'تعذر تحديث الموظف.');
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
    number.dispose();
  }

  Future<void> _revoke(Map<String, dynamic> person) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('إلغاء رمز الدخول'),
        content: Text(
          'سيُمنع ${person['fullName'] ?? 'الموظف'} من تسجيل دخول جديد بهذا الرمز، ولن تُنهى الجلسات الحالية فورًا. متابعة؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('تأكيد الإلغاء'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _db.functions.invoke(
        'employee-code-auth',
        body: {'action': 'revoke_code', 'employeeId': person['id']},
      );
      await _load();
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذر إلغاء رمز الدخول.');
    }
  }

  TextEditingController _loginCodeController(String id) =>
      _loginCodes.putIfAbsent(id, TextEditingController.new);

  Future<void> _setEmployeeCode(Map<String, dynamic> person) async {
    final id = '${person['id'] ?? ''}';
    final controller = _loginCodeController(id);
    final code = controller.text.trim();
    if (!_allowed ||
        person['status'] != 'active' ||
        person['hasAuthAccount'] != true)
      return;
    if (!RegExp(r'^\S{3,30}$').hasMatch(code)) {
      setState(() => _error = 'اكتب رمزًا من 3 إلى 30 محرفًا دون مسافات.');
      return;
    }
    setState(() {
      _busyEmployeeId = id;
      _error = null;
    });
    try {
      await _db.functions.invoke(
        'employee-code-auth',
        body: {'action': 'set_code', 'employeeId': id, 'code': code},
      );
      controller.clear();
      if (mounted) {
        final refreshed = await _load();
        if (mounted) {
          setState(() {
            _error = refreshed
                ? null
                : 'تم تغيير الرمز بنجاح، لكن تعذر تحديث قائمة الموظفين. أعد فتح الشاشة للتأكد.';
          });
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'تم تحديث رمز دخول ${person['fullName'] ?? 'الموظف'}؛ لن يظهر الرمز المحفوظ.',
            ),
          ),
        );
      }
    } on FunctionException catch (error) {
      final details = '${error.details ?? ''}';
      final message = switch (details) {
        String value when value.contains('employee_auth_not_linked') =>
          'لا يوجد حساب دخول مرتبط بهذا الموظف.',
        String value when value.contains('employee_not_active') =>
          'لا يمكن تغيير رمز موظف غير نشط.',
        String value when value.contains('owner_account_protected') =>
          'حساب صاحب المؤسسة محمي ولا يمكن تغييره من هذا الحساب.',
        String value when value.contains('invalid_access_code') =>
          'الرمز يجب أن يكون من 3 إلى 30 محرفًا دون مسافات داخلية.',
        String value when value.contains('access_code_update_failed') =>
          'فشل تحديث رمز الدخول في خدمة المصادقة.',
        String value when value.contains('access_code_status_update_failed') =>
          'تم تحديث الرمز لكن تعذر تحديث حالة العضوية؛ أعد تحميل الصفحة قبل المحاولة.',
        _ when error.status == 503 =>
          'تم إرسال طلب تغيير الرمز، لكن خدمة المصادقة لم تؤكد النتيجة. أعد تحميل الشاشة وتحقق من وقت آخر تحديث قبل المحاولة مرة أخرى.',
        _ => 'تعذر حفظ الرمز (${error.status}). تحقق من الاتصال والصلاحية ثم حاول مجددًا.',
      };
      if (mounted) setState(() => _error = message);
    } catch (_) {
      if (mounted) setState(
        () => _error = 'تعذر حفظ الرمز. تحقق من الاتصال والصلاحية ثم حاول مجددًا.',
      );
    } finally {
      if (mounted) setState(() => _busyEmployeeId = null);
    }
  }

  Future<void> _loadAudit(Map<String, dynamic> person) async {
    final id = '${person['id'] ?? ''}';
    if (!_allowed) return;
    setState(() {
      _busyEmployeeId = id;
      _error = null;
    });
    try {
      final response = await _db.functions.invoke(
        'employee-code-auth',
        body: {'action': 'audit', 'employeeId': id},
      );
      final data = Map<String, dynamic>.from(response.data as Map);
      final rows = (data['audit'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (mounted) setState(() => _audit[id] = rows);
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذر تحميل سجل التعديلات.');
    } finally {
      if (mounted) setState(() => _busyEmployeeId = null);
    }
  }

  Future<void> _deleteEmployee(Map<String, dynamic> person) async {
    if (!_allowed || person['roleCode'] == 'owner') return;
    final name = '${person['fullName'] ?? 'الموظف'}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('حذف حساب الموظف نهائيًا'),
        content: Text(
          'سيُحذف حساب $name وملف الموظف ورمز الدخول نهائيًا. هذا الإجراء تدميري ولا يمكن التراجع عنه. هل تريد المتابعة؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('حذف نهائي'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final id = '${person['id'] ?? ''}';
    setState(() {
      _busyEmployeeId = id;
      _error = null;
    });
    try {
      await _db.rpc(
        'admin_delete_employee_record',
        params: {
          'p_organization_id': _organizationId,
          'p_membership_id': person['id'],
        },
      );
      _loginCodes.remove(id)?.dispose();
      _audit.remove(id);
      await _load();
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('تم حذف حساب $name نهائيًا.')));
    } on PostgrestException catch (error) {
      final details = '${error.message} ${error.details ?? ''}';
      final message = switch (details) {
        String value when value.contains('management_role_required') =>
          'لا تملك صلاحية حذف حسابات الموظفين.',
        String value when value.contains('owner_account_protected') =>
          'حساب صاحب المؤسسة محمي ولا يمكن حذفه.',
        String value when value.contains('employee_not_found') =>
          'الموظف غير موجود أو تم تعطيل حسابه مسبقًا.',
        String value when value.contains('task_activity_log_append_only') =>
          'تعذر حذف سجل نشاط المهام المرتبط بالموظف. طبّق تحديث قاعدة البيانات ثم أعد المحاولة.',
        String value when value.contains('signed_report_immutable') =>
          'تم تجهيز حذف التقارير الموقعة ضمن الحذف النهائي. حدّث التطبيق إلى آخر نسخة ثم أعد المحاولة.',
        _ => userErrorMessage(
          error,
          fallback: 'تعذر حذف حساب الموظف. تحقق من الصلاحية والاتصال ثم حاول مرة أخرى.',
        ),
      };
      if (mounted) setState(() => _error = message);
    } catch (_) {
      if (mounted)
        setState(() => _error = 'تعذر حذف حساب الموظف. تحقق من الصلاحية والاتصال.');
    } finally {
      if (mounted) setState(() => _busyEmployeeId = null);
    }
  }

  Future<void> _saveBrand() async {
    if (!_owner || _organizationId.isEmpty || _brandBusy) return;
    if (_brandName.text.trim().length < 2) {
      setState(() => _error = 'أدخل اسم المؤسسة قبل حفظ الهوية.');
      return;
    }
    setState(() {
      _brandBusy = true;
      _error = null;
    });
    var uploadingLogo = false;
    try {
      var logoUrl = _logoUrl;
      if (_pendingLogoBytes != null) {
        final mimeType = _pendingLogoMime;
        if (mimeType == null ||
            !const {
              'image/jpeg',
              'image/png',
              'image/webp',
            }.contains(mimeType)) {
          throw Exception('نوع صورة الشعار غير مدعوم.');
        }
        // مسار جديد لكل نسخة يمنع عرض الصورة القديمة من CDN
        // ولا يعتمد على صلاحية update في Storage عند الاستبدال.
        final path =
            '$_organizationId/logo_${DateTime.now().microsecondsSinceEpoch}';
        uploadingLogo = true;
        await _db.storage
            .from('organization-branding')
            .uploadBinary(
              path,
              _pendingLogoBytes!,
              fileOptions: FileOptions(
                contentType: mimeType,
                cacheControl: 'no-cache',
                upsert: false,
              ),
            );
        uploadingLogo = false;
        final publicUrl = _db.storage
            .from('organization-branding')
            .getPublicUrl(path);
        logoUrl = '$publicUrl?v=${DateTime.now().millisecondsSinceEpoch}';
      }
      if (!mounted) return;
      await _db.rpc(
        'save_organization_branding',
        params: {
          'p_organization_id': _organizationId,
          'p_name': _brandName.text.trim(),
          'p_tagline': _tagline.text.trim(),
          'p_logo_url': logoUrl,
          'p_english_name': _pdfEnglishName.text.trim(),
          'p_phone': _pdfPhone.text.trim(),
          'p_address': _pdfAddress.text.trim(),
        },
      );
      OrganizationBrandingStore.instance.invalidate();
      if (mounted) {
        setState(() {
          _logoUrl = logoUrl;
          _pendingLogoBytes = null;
          _pendingLogoMime = null;
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('تم حفظ بيانات الهوية.')));
      }
    } catch (_) {
      if (mounted)
        setState(
          () => _error = uploadingLogo
              ? 'تعذر رفع الشعار. تحقق من الاتصال وصلاحية التخزين ثم أعد المحاولة.'
              : 'تعذر حفظ الهوية؛ تأكد من تطبيق تحديث قاعدة البيانات.',
        );
    } finally {
      if (mounted) setState(() => _brandBusy = false);
    }
  }

  Future<void> _pickLogo() async {
    if (!_owner || _brandBusy) return;
    try {
      final image = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (image == null || !mounted) return;
      final bytes = await image.readAsBytes();
      if (!mounted) return;
      if (bytes.isEmpty) {
        setState(() => _error = 'تعذرت قراءة صورة الشعار.');
        return;
      }
      if (bytes.length > 5 * 1024 * 1024) {
        setState(() => _error = 'حجم الشعار يجب ألا يتجاوز 5 ميجابايت.');
        return;
      }
      var mimeType = image.mimeType?.toLowerCase();
      if (mimeType == null || mimeType.isEmpty) {
        final filename = image.name.toLowerCase();
        mimeType = filename.endsWith('.jpg') || filename.endsWith('.jpeg')
            ? 'image/jpeg'
            : filename.endsWith('.png')
            ? 'image/png'
            : filename.endsWith('.webp')
            ? 'image/webp'
            : null;
      }
      if (!const {'image/jpeg', 'image/png', 'image/webp'}.contains(mimeType)) {
        setState(() => _error = 'اختر صورة بصيغة JPEG أو PNG أو WebP.');
        return;
      }
      setState(() {
        _pendingLogoBytes = bytes;
        _pendingLogoMime = mimeType;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذر اختيار صورة الشعار.');
    }
  }

  Future<void> _removeLogo() async {
    if (!_owner || _brandBusy) return;
    setState(() {
      _pendingLogoBytes = null;
      _pendingLogoMime = null;
      _logoUrl = null;
    });
    await _saveBrand();
  }

  Future<void> _savePdfTextSettings() async {
    final customizer = AppCustomizer.instance;
    customizer.setReportTheme(
      companyName: _pdfArabicName.text,
      englishCompanyName: _pdfEnglishName.text,
      unifiedTitle: _pdfTitle.text,
      phone: _pdfPhone.text,
      address: _pdfAddress.text,
      footerText: _pdfFooter.text,
    );
    await customizer.save();
    if (_owner && _organizationId.isNotEmpty) {
      await _db.rpc(
        'save_organization_branding',
        params: {
          'p_organization_id': _organizationId,
          'p_name': _pdfArabicName.text.trim(),
          'p_tagline': _tagline.text.trim(),
          'p_logo_url': _logoUrl,
          'p_english_name': _pdfEnglishName.text.trim(),
          'p_phone': _pdfPhone.text.trim(),
          'p_address': _pdfAddress.text.trim(),
        },
      );
      _brandName.text = _pdfArabicName.text.trim();
      OrganizationBrandingStore.instance.invalidate();
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ نصوص وهوية ملفات PDF.')),
      );
    }
  }

  TimeOfDay _parseAutoIssueTime(Object? value) {
    final match = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$').firstMatch(
      value?.toString() ?? '',
    );
    if (match == null) return const TimeOfDay(hour: 2, minute: 0);
    return TimeOfDay(
      hour: int.parse(match.group(1)!),
      minute: int.parse(match.group(2)!),
    );
  }

  String _autoIssueTimeValue() =>
      '${_automaticTaskIssueTime.hour.toString().padLeft(2, '0')}:${_automaticTaskIssueTime.minute.toString().padLeft(2, '0')}';

  String _autoIssueTimeLabel() {
    final hour = _automaticTaskIssueTime.hourOfPeriod == 0
        ? 12
        : _automaticTaskIssueTime.hourOfPeriod;
    final period = _automaticTaskIssueTime.period == DayPeriod.am ? 'ص' : 'م';
    return '${hour.toString().padLeft(2, '0')}:${_automaticTaskIssueTime.minute.toString().padLeft(2, '0')} $period';
  }

  Future<void> _pickAutoIssueTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _automaticTaskIssueTime,
      helpText: 'وقت الإصدار التلقائي',
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _automaticTaskIssueTime = picked;
      _autoIssueError = null;
    });
  }

  Future<void> _saveAutoIssueTime() async {
    if (!_owner || _organizationId.isEmpty || _autoIssueTimeBusy) return;
    setState(() {
      _autoIssueTimeBusy = true;
      _autoIssueError = null;
    });
    try {
      await _db.rpc(
        'save_automatic_task_reissue_time',
        params: {
          'p_organization_id': _organizationId,
          'p_time': _autoIssueTimeValue(),
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم حفظ وقت الإصدار التلقائي: ${_autoIssueTimeLabel()}.'),
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(
          () => _autoIssueError = userErrorMessage(
            error,
            fallback: 'تعذر حفظ وقت الإصدار التلقائي. تحقق من الاتصال والصلاحيات.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _autoIssueTimeBusy = false);
    }
  }

  Widget _settingsField({
    required TextEditingController controller,
    required String label,
    TextDirection? textDirection,
    TextAlign? textAlign,
    TextInputType? keyboardType,
    bool obscureText = false,
    int? maxLength,
    bool enabled = true,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: controller,
          textDirection: textDirection,
          textAlign: textAlign ?? TextAlign.right,
          keyboardType: keyboardType,
          obscureText: obscureText,
          maxLength: maxLength,
          enabled: enabled,
          decoration: InputDecoration(
            labelText: label,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),
          ),
        ),
      );

  List<Map<String, dynamic>> get _screenAccessTargets => _people.where((person) {
    final role = '${person['roleCode'] ?? ''}';
    return person['status'] == 'active' &&
        person['hasAuthAccount'] == true &&
        role != 'owner' &&
        role != 'admin_followup';
  }).toList();

  Future<void> _selectScreenAccessEmployee(String? membershipId) async {
    setState(() {
      _screenAccessEmployeeId = membershipId;
      _employeeScreenAccess = {};
      _screenAccessError = null;
      _screenAccessSaved = null;
      _screenAccessLoading = membershipId != null;
    });
    if (membershipId == null) return;
    try {
      final access = await EmployeeScreenAccess.instance.loadEmployee(
        organizationId: _organizationId,
        membershipId: membershipId,
      );
      if (mounted && _screenAccessEmployeeId == membershipId) {
        setState(() {
          _employeeScreenAccess = access;
          _screenAccessLoading = false;
        });
      }
    } catch (_) {
      if (mounted && _screenAccessEmployeeId == membershipId) {
        setState(() {
          _screenAccessLoading = false;
          _screenAccessError = 'تعذر تحميل إعدادات الشاشات لهذا الموظف.';
        });
      }
    }
  }

  Future<void> _saveEmployeeScreenAccess() async {
    final membershipId = _screenAccessEmployeeId;
    if (membershipId == null || _screenAccessSaving) return;
    setState(() {
      _screenAccessSaving = true;
      _screenAccessError = null;
      _screenAccessSaved = null;
    });
    try {
      await EmployeeScreenAccess.instance.saveEmployee(
        organizationId: _organizationId,
        membershipId: membershipId,
        access: _employeeScreenAccess,
      );
      if (mounted && _screenAccessEmployeeId == membershipId) {
        setState(() => _screenAccessSaved = 'تم حفظ إتاحة الشاشات للموظف.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _screenAccessError = 'تعذر حفظ إعدادات الشاشات.');
      }
    } finally {
      if (mounted) setState(() => _screenAccessSaving = false);
    }
  }

  Widget _employeeScreenAccessSection() {
    final targets = _screenAccessTargets;
    final selectedIsValid = targets.any(
      (person) => '${person['id']}' == _screenAccessEmployeeId,
    );
    return Card(
      color: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide.none,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _settingsMenuTile(
            icon: Icons.screen_lock_portrait_outlined,
            label: 'صلاحيات الشاشات للموظفين',
            expanded: _screenAccessExpanded,
            onTap: () => setState(
              () => _screenAccessExpanded = !_screenAccessExpanded,
            ),
          ),
          if (_screenAccessExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'تحكم في ظهور الشاشات وأقسام المهام لهذا الموظف فقط. هذا الإعداد لا يغيّر صلاحيات البيانات أو الإجراءات.',
                    textAlign: TextAlign.right,
                    style: TextStyle(color: AppColors.muted, height: 1.5),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedIsValid ? _screenAccessEmployeeId : null,
                    decoration: const InputDecoration(
                      labelText: 'اختر الموظف',
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 14,
                      ),
                    ),
                    items: targets
                        .map(
                          (person) => DropdownMenuItem<String>(
                            value: '${person['id']}',
                            child: Text(
                              '${person['fullName'] ?? 'موظف'} — ${person['employeeNo'] ?? '—'}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: _screenAccessLoading || _screenAccessSaving
                        ? null
                        : _selectScreenAccessEmployee,
                  ),
                  if (targets.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'لا يوجد موظفون نشطون مرتبطون بحساب دخول لإدارة شاشاتهم.',
                        textAlign: TextAlign.right,
                      ),
                    ),
                  if (_screenAccessLoading) ...[
                    const SizedBox(height: 8),
                    const LinearProgressIndicator(),
                  ],
                  if (selectedIsValid && !_screenAccessLoading) ...[
                    const SizedBox(height: 10),
                    for (var index = 0;
                        index < employeeScreenAccessOptions.length;
                        index++) ...[
                      if (index == 0 ||
                          employeeScreenAccessOptions[index].group !=
                              employeeScreenAccessOptions[index - 1].group)
                        Padding(
                          padding: const EdgeInsets.only(top: 10, bottom: 2),
                          child: Text(
                            employeeScreenAccessOptions[index].group,
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              color: AppColors.navy,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      Padding(
                        padding: EdgeInsetsDirectional.only(
                          start: employeeScreenAccessOptions[index].indented
                              ? 18
                              : 0,
                        ),
                        child: SwitchListTile.adaptive(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            employeeScreenAccessOptions[index].label,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 14,
                              color: employeeScreenAccessOptions[index].indented
                                  ? AppColors.muted
                                  : AppColors.navy,
                            ),
                          ),
                          value: _employeeScreenAccess[
                                  employeeScreenAccessOptions[index].key] !=
                              false,
                          onChanged: _screenAccessSaving
                              ? null
                              : (enabled) => setState(() {
                                  _employeeScreenAccess[
                                          employeeScreenAccessOptions[index]
                                              .key] =
                                      enabled;
                                  _screenAccessSaved = null;
                                }),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: _screenAccessSaving
                          ? null
                          : _saveEmployeeScreenAccess,
                      icon: _screenAccessSaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                      label: Text(
                        _screenAccessSaving ? 'جارٍ الحفظ…' : 'حفظ الإعدادات',
                      ),
                    ),
                  ],
                  if (_screenAccessError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _screenAccessError!,
                      textAlign: TextAlign.right,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ],
                  if (_screenAccessSaved != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _screenAccessSaved!,
                      textAlign: TextAlign.right,
                      style: const TextStyle(color: AppColors.green),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _employeeAccountsSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        textDirection: TextDirection.rtl,
        children: [
          const Icon(Icons.groups_2_outlined, color: AppColors.navy),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'حسابات الموظفين',
              textAlign: TextAlign.right,
              style: TextStyle(
                color: AppColors.navy,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFEAF1F8),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '${_people.length}',
              style: const TextStyle(
                color: AppColors.navy,
                fontWeight: FontWeight.w800,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (_people.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Text(
            'لا توجد حسابات موظفين بعد.',
            textAlign: TextAlign.right,
            style: TextStyle(color: AppColors.muted),
          ),
        ),
      for (final person in _people) ...[
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            children: [
              ListTile(
                leading: Icon(
                  person['hasAuthAccount'] == true
                      ? Icons.verified_user_outlined
                      : Icons.person_off_outlined,
                  color: person['hasAuthAccount'] == true
                      ? AppColors.green
                      : Colors.grey,
                ),
                title: Text(
                  '${person['fullName'] ?? 'موظف'}',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    color: AppColors.navy,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                subtitle: Wrap(
                  alignment: WrapAlignment.end,
                  textDirection: TextDirection.rtl,
                  spacing: 4,
                  runSpacing: 0,
                  children: [
                    _employeeMeta('رقم ${person['employeeNo'] ?? 'غير محدد'}'),
                    _employeeMeta(
                      person['status'] == 'active' ? 'نشط' : 'غير نشط',
                    ),
                    _employeeMeta(
                      person['hasAuthAccount'] == true
                          ? 'حساب موثق'
                          : 'غير موثق',
                    ),
                    _employeeMeta(_employeeRoleLabel(person['roleCode'])),
                  ],
                ),
                trailing: PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'edit') _edit(person);
                    if (value == 'revoke') _revoke(person);
                    if (value == 'code') _setEmployeeCode(person);
                    if (value == 'audit') _loadAudit(person);
                    if (value == 'delete') _deleteEmployee(person);
                    if (value == 'expand') {
                      setState(() {
                        final id = '${person['id']}';
                        if (!_expandedEmployees.add(id)) {
                          _expandedEmployees.remove(id);
                        }
                      });
                    }
                  },
                  itemBuilder: (_) => [
                    if (_owner || person['roleCode'] != 'owner')
                      const PopupMenuItem(
                        value: 'edit',
                        child: Text('تعديل'),
                      ),
                    PopupMenuItem(
                      value: 'expand',
                      child: Text(
                        _expandedEmployees.contains('${person['id']}')
                            ? 'إغلاق إدارة الحساب'
                            : 'إدارة الحساب والرمز',
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'audit',
                      child: Text('تحميل سجل التعديلات'),
                    ),
                    if (person['codeSetAt'] != null)
                      const PopupMenuItem(
                        value: 'revoke',
                        child: Text('إلغاء رمز الدخول'),
                      ),
                    if (person['roleCode'] != 'owner')
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('حذف الحساب نهائيًا'),
                      ),
                  ],
                ),
              ),
              if (_expandedEmployees.contains('${person['id']}')) ...[
                if (_busyEmployeeId == '${person['id']}')
                  const LinearProgressIndicator(),
                if (person['status'] == 'active' &&
                    person['hasAuthAccount'] == true)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _settingsField(
                          controller: _loginCodeController('${person['id']}'),
                          label: person['codeSetAt'] != null
                              ? 'أدخل رمزًا جديدًا للتغيير'
                              : 'أنشئ رمز دخول لهذا الموظف',
                          obscureText: true,
                          maxLength: 30,
                          enabled: _busyEmployeeId == null,
                        ),
                        FilledButton(
                          onPressed: _busyEmployeeId == null
                              ? () => _setEmployeeCode(person)
                              : null,
                          child: Text(
                            person['codeSetAt'] != null
                                ? 'تغيير الرمز'
                                : 'تعيين الرمز',
                          ),
                        ),
                      ],
                    ),
                  )
                else if (person['status'] == 'active' &&
                    person['hasAuthAccount'] != true)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text(
                      'لا يوجد حساب مصادقة مرتبط؛ لا يمكن تعيين رمز دخول حتى يربطه مسؤول النظام.',
                      textAlign: TextAlign.right,
                    ),
                  ),
                for (final entry
                    in _audit['${person['id']}'] ??
                        const <Map<String, dynamic>>[])
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 4,
                    ),
                    child: Text(
                      '${uiActivityLabel('${entry['action'] ?? 'إجراء'}')} · ${DateTime.tryParse('${entry['created_at'] ?? ''}')?.toLocal().toString() ?? entry['created_at'] ?? ''}',
                      textAlign: TextAlign.right,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    ],
  );

  String _employeeRoleLabel(Object? value) => const {
    'owner': 'مالك المؤسسة',
    'admin_followup': 'المدير التنفيذي',
    'accountant': 'المحاسب',
    'warehouse_keeper': 'أمين المخازن',
    'warehouse_worker': 'عامل تحميل',
  }['${value ?? ''}'] ?? 'دون دور';

  Widget _employeeMeta(String text) => Chip(
    label: Text(text, style: const TextStyle(fontSize: 11)),
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: const EdgeInsets.symmetric(horizontal: 4),
    side: const BorderSide(color: AppColors.border),
    backgroundColor: AppColors.canvas,
  );

  Widget _settingsMenuTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool expanded = false,
    bool expandable = true,
  }) =>
      SizedBox(
        height: 92,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                textDirection: TextDirection.rtl,
                children: [
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(icon, size: 30, color: const Color(0xFF17324D)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        color: Color(0xFF20262D),
                        fontSize: 19,
                        height: 1.2,
                      ),
                    ),
                  ),
                  Icon(
                    expandable && expanded
                        ? Icons.expand_less
                        : Icons.chevron_left,
                    size: 26,
                    color: const Color(0xFF78828B),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  Future<void> _saveAppFontFamily(String? family) async {
    if (family == null || _fontSaving || family == appFontFamily.value) return;
    setState(() {
      _fontSaving = true;
      _fontError = null;
    });
    try {
      await saveAppFontFamilyPreference(family);
    } catch (_) {
      if (mounted) {
        setState(() => _fontError = 'تعذر حفظ تفضيل الخط على هذا الجهاز.');
      }
    } finally {
      if (mounted) setState(() => _fontSaving = false);
    }
  }

  Widget _fontSettingsSection() => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.text_fields, color: AppColors.navy),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'خط التطبيق',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: AppColors.navy,
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
              if (_fontSaving)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'اختر الخط لجميع شاشات التطبيق ومعاينة وملفات PDF. يُحفظ الاختيار على هذا الجهاز.',
            textAlign: TextAlign.right,
            style: TextStyle(color: AppColors.muted, height: 1.5),
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<String>(
            valueListenable: appFontFamily,
            builder: (context, selectedFamily, _) =>
                DropdownButtonFormField<String>(
                  value: selectedFamily,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'الخط'),
                  items: appFontFamilyOptions.entries
                      .map(
                        (entry) => DropdownMenuItem<String>(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                      )
                      .toList(),
                  onChanged: _fontSaving ? null : _saveAppFontFamily,
                ),
          ),
          if (_fontError != null) ...[
            const SizedBox(height: 8),
            Text(
              _fontError!,
              textAlign: TextAlign.right,
              style: const TextStyle(color: Colors.red),
            ),
          ],
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => AppShell(
    title: 'إعدادات التطبيق والحساب',
    child: _busy
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.right,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
                _fontSettingsSection(),
                if (!_allowed)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'قائمة الموظفين والإعدادات الإدارية متاحة لصاحب المؤسسة أو المدير التنفيذي المخوّل فقط.',
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ),
                if (_allowed && _owner)
                  Card(
                    color: Colors.transparent,
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.zero,
                      side: BorderSide.none,
                    ),
                    child: Padding(
                      padding: EdgeInsets.zero,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _settingsMenuTile(
                            icon: Icons.business_outlined,
                            label: 'هوية المؤسسة',
                            expanded: _identityExpanded,
                            onTap: () => setState(
                              () => _identityExpanded = !_identityExpanded,
                            ),
                          ),
                          if (_identityExpanded) ...[
                            const Divider(height: 20),
                            Container(
                              height: 150,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppColors.canvas,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: _pendingLogoBytes != null
                                  ? Image.memory(_pendingLogoBytes!, fit: BoxFit.contain)
                                  : (_logoUrl != null && _logoUrl!.isNotEmpty
                                        ? Image.network(_logoUrl!, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.business_outlined, size: 64))
                                        : const Icon(Icons.business_outlined, size: 64)),
                            ),
                            const SizedBox(height: 12),
                            _settingsField(
                              controller: _brandName,
                              label: 'اسم المؤسسة',
                            ),
                            _settingsField(
                              controller: _tagline,
                              label: 'العبارة التعريفية',
                            ),
                            Row(
                              textDirection: TextDirection.rtl,
                              children: [
                                Expanded(child: OutlinedButton.icon(onPressed: _brandBusy ? null : _pickLogo, icon: const Icon(Icons.add_photo_alternate_outlined), label: const Text('إضافة الشعار'))),
                                const SizedBox(width: 8),
                                IconButton(tooltip: 'حذف الشعار', onPressed: _brandBusy || (_logoUrl == null && _pendingLogoBytes == null) ? null : _removeLogo, icon: const Icon(Icons.delete_outline, color: Colors.red)),
                              ],
                            ),
                            if (_brandBusy) const LinearProgressIndicator(),
                            FilledButton(onPressed: _brandBusy ? null : _saveBrand, child: Text(_brandBusy ? 'جارٍ حفظ الهوية…' : 'حفظ الهوية')),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (_allowed && _owner)
                  Card(
                    color: Colors.transparent,
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.zero,
                      side: BorderSide.none,
                    ),
                    child: Padding(
                      padding: EdgeInsets.zero,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _settingsMenuTile(
                            icon: Icons.picture_as_pdf_outlined,
                            label: 'نصوص وهوية ملفات PDF',
                            expanded: _pdfIdentityExpanded,
                            onTap: () => setState(
                              () => _pdfIdentityExpanded = !_pdfIdentityExpanded,
                            ),
                          ),
                          if (_pdfIdentityExpanded) ...[
                          const Divider(height: 20),
                          _settingsField(
                            controller: _pdfArabicName,
                            label: 'اسم المؤسسة بالعربية',
                          ),
                          _settingsField(
                            controller: _pdfEnglishName,
                            label: 'اسم المؤسسة باللغة الإنجليزية',
                            textDirection: TextDirection.ltr,
                            textAlign: TextAlign.left,
                          ),
                          _settingsField(
                            controller: _pdfTitle,
                            label: 'عنوان مستند الجدول الموحد',
                          ),
                          _settingsField(
                            controller: _pdfPhone,
                            label: 'رقم هاتف المؤسسة',
                            textDirection: TextDirection.ltr,
                            textAlign: TextAlign.left,
                            keyboardType: TextInputType.phone,
                          ),
                          _settingsField(
                            controller: _pdfAddress,
                            label: 'عنوان المؤسسة',
                          ),
                          _settingsField(
                            controller: _pdfFooter,
                            label: 'اسم التطبيق في التذييل',
                            textDirection: TextDirection.ltr,
                            textAlign: TextAlign.left,
                          ),
                          const SizedBox(height: 10),
                          FilledButton.icon(onPressed: _savePdfTextSettings, icon: const Icon(Icons.save_outlined), label: const Text('حفظ نصوص PDF')),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (_allowed && _owner)
                  Card(
                    color: Colors.transparent,
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.zero,
                      side: BorderSide.none,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _settingsMenuTile(
                          icon: Icons.schedule_outlined,
                          label: 'وقت الإصدار التلقائي',
                          expanded: _autoIssueExpanded,
                          onTap: () => setState(
                            () => _autoIssueExpanded = !_autoIssueExpanded,
                          ),
                        ),
                        if (_autoIssueExpanded)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  'يُستخدم هذا الوقت لإعادة إصدار المهام المعتمدة ونموذج التقرير المرتبط بها، وكذلك إعادة إصدار المهام المتأخرة. الوقت حسب المنطقة الزمنية للمؤسسة ($_organizationTimezone).',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    color: AppColors.muted,
                                    height: 1.5,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton.icon(
                                  onPressed: _autoIssueTimeBusy
                                      ? null
                                      : _pickAutoIssueTime,
                                  icon: const Icon(Icons.access_time),
                                  label: Text(
                                    'وقت الإصدار: ${_autoIssueTimeLabel()}',
                                  ),
                                ),
                                if (_autoIssueError != null) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    _autoIssueError!,
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(color: Colors.red),
                                  ),
                                ],
                                const SizedBox(height: 8),
                                FilledButton.icon(
                                  onPressed: _autoIssueTimeBusy
                                      ? null
                                      : _saveAutoIssueTime,
                                  icon: const Icon(Icons.save_outlined),
                                  label: Text(
                                    _autoIssueTimeBusy
                                        ? 'جارٍ الحفظ…'
                                        : 'حفظ وقت الإصدار',
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                if (_allowed && (_branchManagementAllowed || _activityAllowed))
                  Column(
                      children: [
                        if (_branchManagementAllowed)
                          _settingsMenuTile(
                            icon: Icons.account_tree_outlined,
                            label: 'إدارة الفروع',
                            expandable: false,
                            onTap: () => context.push('/admin?section=branches'),
                          ),
                        if (_activityAllowed)
                          _settingsMenuTile(
                            icon: Icons.history,
                            label: 'سجل النشاط',
                            expandable: false,
                            onTap: () => context.push('/admin?section=activity'),
                          ),
                      ],
                  ),
                if (_allowed) _employeeScreenAccessSection(),
                if (_allowed)
                  Card(
                    color: Colors.transparent,
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.zero,
                      side: BorderSide.none,
                    ),
                    child: Column(
                      children: [
                        _settingsMenuTile(
                          icon: Icons.manage_accounts_outlined,
                          label: 'إدارة حسابات الموظفين',
                          expanded: _employeeAccountsExpanded,
                          onTap: () => setState(
                            () => _employeeAccountsExpanded =
                                !_employeeAccountsExpanded,
                          ),
                        ),
                        if (_employeeAccountsExpanded) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                            child: _employeeAccountsSection(),
                          ),
                        ],
                        _settingsMenuTile(
                          icon: Icons.person_add_alt_1_outlined,
                          label: 'إنشاء حساب موظف',
                          expanded: _createEmployeeExpanded,
                          onTap: () => setState(
                            () => _createEmployeeExpanded =
                                !_createEmployeeExpanded,
                          ),
                        ),
                        if (_createEmployeeExpanded) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _settingsField(
                                  controller: _name,
                                  label: 'الاسم',
                                ),
                                _settingsField(
                                  controller: _number,
                                  label: 'الرقم الوظيفي',
                                  keyboardType: TextInputType.number,
                                ),
                                _settingsField(
                                  controller: _code,
                                  label: 'رمز الدخول',
                                  obscureText: true,
                                ),
                                DropdownButtonFormField<String>(
                                  value: _role,
                                  decoration: const InputDecoration(
                                    labelText: 'الدور',
                                    contentPadding: EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 14,
                                    ),
                                  ),
                                  items: [
                                    DropdownMenuItem(
                                      value: 'admin_followup',
                                      child: Text('المدير التنفيذي'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'accountant',
                                      child: Text('المحاسب'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'warehouse_keeper',
                                      child: Text('أمين المخازن'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'warehouse_worker',
                                      child: Text('عامل تحميل'),
                                    ),
                                    if (_allowed)
                                      DropdownMenuItem(
                                        value: 'owner',
                                        child: Text('مالك المؤسسة'),
                                      ),
                                  ],
                                  onChanged: (v) => setState(() {
                                    _role = v ?? _role;
                                    if (_role == 'owner') _branchId = '';
                                  }),
                                ),
                                const SizedBox(height: 10),
                                if (_role != 'owner')
                                  DropdownButtonFormField<String>(
                                  value: _branches.any(
                                    (b) => b['id'] == _branchId,
                                  )
                                      ? _branchId
                                      : null,
                                  decoration: const InputDecoration(
                                    labelText: 'الفرع',
                                    contentPadding: EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 14,
                                    ),
                                  ),
                                  items: _branches
                                      .map(
                                        (b) => DropdownMenuItem(
                                          value: '${b['id']}',
                                          child: Text('${b['name']}'),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (v) =>
                                      setState(() => _branchId = v ?? ''),
                                  ),
                                const SizedBox(height: 10),
                                FilledButton(
                                  onPressed: _create,
                                  child: const Text('إنشاء الحساب'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
  );
}
