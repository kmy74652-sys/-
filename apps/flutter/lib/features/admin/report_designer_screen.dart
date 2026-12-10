import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme.dart';
import 'report_template_filter.dart';
import 'report_designer_field_types.dart';
import '../../shared/app_shell.dart';
import '../../shared/form_widgets.dart';
import '../../shared/user_error_messages.dart';

class ReportDesignerScreen extends StatefulWidget {
  const ReportDesignerScreen({super.key});
  @override
  State<ReportDesignerScreen> createState() => _ReportDesignerScreenState();
}

class _ReportDesignerScreenState extends State<ReportDesignerScreen> {
  final _db = Supabase.instance.client;
  bool _busy = false,
      _loading = true,
      _required = true,
      _editing = false,
      _dirty = false;
  bool _handlingBackRequest = false;
  String? _error, _notice, _templateId, _versionId, _orgId;
  String _status = 'draft',
      _title = '',
      _description = '',
      _role = 'admin_followup';
  List<Map<String, dynamic>> _templates = [], _fields = [], _employees = [];
  Map<String, Set<String>> _employeeRoles = {};
  final Map<String, TextEditingController> _fieldTextControllers = {};
  final Map<String, FocusNode> _fieldFocusNodes = {};
  int _fieldEditorGeneration = 0;
  int? _selected;
  String _roleFilter = 'all';
  bool _roleFilterExpanded = false;

  static const _roles = <String, String>{
    'owner': 'صاحب المؤسسة',
    'admin_followup': 'المدير التنفيذي',
    'accountant': 'المحاسب',
    'warehouse_keeper': 'أمين المخازن',
    'warehouse_worker': 'عمال التحميل',
  };
  static const _types = reportDesignerFieldTypes;
  static const _columnTypes = reportDesignerTableColumnTypes;
  static const _sections = <String, String>{
    'basic': 'البيانات الأساسية',
    'execution': 'تفاصيل التنفيذ',
    'results': 'النتائج والملاحظات',
    'evidence': 'الإثباتات والمرفقات',
  };

  @override
  void initState() {
    super.initState();
    _loadTemplates();
  }

  Future<String> _organizationId() async {
    final user = _db.auth.currentUser;
    if (user == null) throw Exception('يلزم تسجيل الدخول.');
    final memberships = await _db
        .from('organization_memberships')
        .select('organization_id')
        .eq('user_id', user.id)
        .eq('is_active', true)
        .order('created_at')
        .limit(100);
    for (final row in memberships) {
      final orgId = row['organization_id']?.toString();
      if (orgId == null) continue;
      final allowed = await _db.rpc(
        'report_designer_allowed_for_org',
        params: {'p_organization_id': orgId},
      );
      if (allowed == true) return orgId;
    }
    throw Exception('لا تملك صلاحية تصميم التقارير في مؤسسة نشطة.');
  }

  List<Map<String, dynamic>> _maps(Object? value) => value is List
      ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      : <Map<String, dynamic>>[];

  Future<void> _loadTemplates() async {
    if (mounted)
      setState(() {
        _loading = true;
        _error = null;
      });
    try {
      final org = await _organizationId();
      final rows = await _db
          .from('report_form_templates')
          .select(
            'id,code,title,description,role_code,is_active,created_by,updated_by,created_at,updated_at',
          )
          .eq('organization_id', org)
          .eq('is_active', true)
          .order('updated_at', ascending: false)
          .order('created_at', ascending: false)
          .limit(100);
      final employees = await _db
          .from('organization_memberships')
          .select('id,user_id,display_name,employee_no')
          .eq('organization_id', org)
          .eq('is_active', true)
          .order('display_name')
          .limit(300);
      final memberships = _maps(employees);
      final membershipIds = memberships
          .map((row) => row['id']?.toString())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toList();
      final assignments = membershipIds.isEmpty
          ? <dynamic>[]
          : await _db
                .from('role_assignments')
                .select('membership_id,role_code')
                .inFilter('membership_id', membershipIds)
                .limit(1000);
      final rolesByMembership = <String, Set<String>>{};
      for (final row in _maps(assignments)) {
        final membershipId = row['membership_id']?.toString();
        final role = row['role_code']?.toString();
        if (membershipId == null || role == null || role.isEmpty) continue;
        rolesByMembership.putIfAbsent(membershipId, () => <String>{}).add(role);
      }
      final rolesByUser = <String, Set<String>>{};
      for (final row in memberships) {
        final userId = row['user_id']?.toString();
        final membershipId = row['id']?.toString();
        if (userId == null || membershipId == null) continue;
        rolesByUser[userId] = rolesByMembership[membershipId] ?? <String>{};
      }
      if (mounted) {
        setState(() {
          _orgId = org;
          _templates = _maps(rows);
          _employees = memberships;
          _employeeRoles = rolesByUser;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _message(Object e) {
    final message = e.toString().replaceFirst('Exception: ', '');
    if (message.contains('invalid_calculated_report_formula')) {
      final label = message
          .split('invalid_calculated_report_formula:')
          .last
          .trim();
      return label.isEmpty
          ? 'صيغة الحقل المحسوب غير صحيحة. استخدم مثلًا: sum(quantity) أو difference(total,paid).'
          : 'صيغة الحقل المحسوب «$label» غير صحيحة. استخدم مثلًا: sum(quantity) أو difference(total,paid).';
    }
    if (message.contains('invalid_calculated_report_reference')) {
      return 'الحقل المحسوب يشير إلى حقل غير موجود أو غير رقمي. استخدم مفتاح حقل من نوع رقم أو كمية أو مبلغ.';
    }
    if (message.contains('employee_report_role_assignment_invalid')) {
      return 'لا يمكن إتاحة التقرير لهذا الموظف لأن دوره الوظيفي لا يطابق دور القالب. اختر موظفًا من القائمة المطابقة أو اربطه بالدور أولًا.';
    }
    if (message.contains('report_template_role_immutable')) {
      return 'دور القالب ثابت بعد إنشائه. أنشئ نسخة مستقلة إذا أردت استخدام دور مختلف.';
    }
    if (message.contains('report_form_version_requires_approval')) {
      return 'يجب اعتماد إصدار التقرير أولًا قبل إتاحته للموظف.';
    }
    if (message.contains('report_form_fields_required')) {
      return 'لا يمكن إتاحة التقرير لأن الإصدار المعتمد لا يحتوي على حقول محفوظة. افتح المسودة، أضف الحقول، احفظها ثم اعتمدها من جديد.';
    }
    if (message.contains('employee_membership_not_found')) {
      return 'الموظف المختار غير مرتبط بهذه المؤسسة أو تم تعطيل عضويته. حدّث قائمة الموظفين ثم اختر موظفًا نشطًا.';
    }
    if (message.contains('report_branch_not_found')) {
      return 'الفرع المحدد غير موجود أو غير نشط. اختر فرعًا نشطًا ثم حاول مرة أخرى.';
    }
    if (message.contains('permission_denied')) {
      return 'تم اعتماد الإصدار، لكن لا تملك صلاحية إتاحته للموظف. اطلب من صاحب المؤسسة منحك صلاحية إدارة التقارير.';
    }
    if (message.contains('not_authenticated')) {
      return 'انتهت جلسة الدخول. سجّل الدخول من جديد ثم أعد إتاحة التقرير للموظف.';
    }
    if (message.contains('dynamic_report_already_submitted')) {
      return 'تم إرسال هذا التقرير مسبقًا ولا يمكن إنشاء تكليف مكرر لنفس الموظف والتاريخ.';
    }
    final invalidColumnType = RegExp(
      r'invalid_report_table_column_type:([^,\n]+)',
    ).firstMatch(message);
    if (invalidColumnType != null) {
      final label = invalidColumnType.group(1)?.trim() ?? '';
      return label.isEmpty
          ? 'نوع أحد الأعمدة داخل الجدول غير مدعوم. تحقق من أنواع الأعمدة ثم أعد الحفظ.'
          : 'نوع أحد الأعمدة داخل الجدول «$label» غير مدعوم. تحقق من أنواع الأعمدة ثم أعد الحفظ.';
    }
    if (message.contains('PostgrestException') ||
        message.contains('Bad Request') ||
        message.contains('code:')) {
      return 'تعذر تنفيذ العملية. تحقق من البيانات والصلاحيات ثم حاول مرة أخرى.';
    }
    return userErrorMessage(
      e,
      fallback:
          'تعذر تنفيذ العملية. تحقق من البيانات والصلاحيات ثم حاول مرة أخرى.',
    );
  }

  String _formatTimestamp(Object? raw) {
    final parsed = DateTime.tryParse(raw?.toString() ?? '');
    if (parsed == null) return 'تاريخ غير متاح';
    return formatArabicDateTime(parsed.toLocal(), separator: ' ');
  }

  String _templateKind(Map<String, dynamic> template) {
    final title = template['title']?.toString() ?? '';
    return title.contains('نسخة') ? 'نسخة مستقلة' : 'قالب أساسي';
  }

  String _deleteError(Object error) {
    final message = _message(error);
    if (message.contains('report_template_has_submissions')) {
      return 'لا يمكن حذف القالب لأنه مرتبط بتقارير مرسلة محفوظة. أبقيناه للحفاظ على السجل التاريخي.';
    }
    if (message.contains('report_template_has_dynamic_reports')) {
      return 'لا يمكن حذف القالب لأنه مرتبط بتقارير موظفين محفوظة. أبقيناه للحفاظ على السجل التاريخي.';
    }
    if (message.contains('report_template_has_snapshots')) {
      return 'لا يمكن حذف القالب لأنه مستخدم في مهام أو نماذج محفوظة. أبقيناه حتى لا تتضرر البيانات السابقة.';
    }
    if (message.contains('management_role_required')) {
      return 'لا تملك صلاحية حذف قوالب التقارير.';
    }
    return 'تعذر حذف القالب: $message';
  }

  Future<void> _deleteTemplate(Map<String, dynamic> template) async {
    final title = template['title']?.toString() ?? 'هذا القالب';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: Directionality.of(context),
        child: AlertDialog(
          title: const Text('حذف قالب التقرير؟'),
          content: Text(
            'سيُحذف «$title» وإصداراته وحقوله وتقاريره المرسلة وتقارير الموظفين ولقطات المهام المرتبطة به نهائيًا. ستبقى المهام نفسها، لكن لا يمكن استعادة البيانات المحذوفة.',
            textAlign: TextAlign.right,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('حذف القالب'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _db.rpc(
        'admin_delete_report_template',
        params: {
          'p_organization_id': _orgId ?? await _organizationId(),
          'p_template_id': template['id'],
        },
      );
      if (mounted) {
        setState(
          () => _notice = 'تم حذف القالب وجميع سجلاته المرتبطة نهائيًا.',
        );
        await _loadTemplates();
      }
    } catch (e) {
      if (mounted) setState(() => _error = _deleteError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, dynamic> _newField(int i, Set<String> used) {
    var n = i + 1;
    while (used.contains('field_$n')) {
      n++;
    }
    return {
      'field_key': 'field_$n',
      'label': '',
      'description': '',
      'field_type': 'short_text',
      'is_required': false,
      'repeatable': false,
      'sort_order': i,
      'options': <String>[],
      'validation': <String, dynamic>{},
      'config': <String, dynamic>{'section': 'basic'},
    };
  }

  Map<String, dynamic> _obj(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  Future<void> _open(Map<String, dynamic> template, {bool copy = false}) async {
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final versions = await _db
          .from('report_form_versions')
          .select(
            'id,template_id,version_no,status,report_required,approved_by,approved_at',
          )
          .eq('template_id', template['id'])
          .order('version_no', ascending: false)
          .limit(1);
      if (versions.isEmpty) throw Exception('لا يوجد إصدار متاح لهذا القالب.');
      final version = Map<String, dynamic>.from(versions.first);
      final rows = await _db
          .from('report_form_version_fields')
          .select(
            'field_key,label,description,field_type,is_required,repeatable,sort_order,options,validation,config',
          )
          .eq('version_id', version['id'])
          .order('sort_order')
          .limit(200);
      final fields = _maps(rows)
          .map(
            (f) => <String, dynamic>{
              ...f,
              'description': f['description'] ?? '',
              'options': f['options'] is List
                  ? List<String>.from(
                      (f['options'] as List).map((x) => x.toString()),
                    )
                  : <String>[],
              'validation': _obj(f['validation']),
              'config': _obj(f['config']),
            },
          )
          .toList();
      setState(() {
        _resetFieldEditors();
        _editing = true;
        _templateId = copy ? null : template['id']?.toString();
        _versionId = copy ? null : version['id']?.toString();
        _status = copy ? 'draft' : (version['status']?.toString() ?? 'draft');
        _title = copy
            ? '${template['title']} — نسخة'
            : (template['title']?.toString() ?? '');
        _description = template['description']?.toString() ?? '';
        _role = template['role_code']?.toString() ?? 'admin_followup';
        _required = version['report_required'] == true;
        _fields = fields;
        _selected = fields.isEmpty ? null : 0;
        _notice = copy
            ? 'نسخة مستقلة؛ القالب الأصلي لم يتغير.'
            : 'تحرير إصدار جديد انطلاقًا من الإصدار ${version['version_no']}.';
        _dirty = false;
      });
    } catch (e) {
      setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _newTemplate() => setState(() {
    _resetFieldEditors();
    _editing = true;
    _templateId = null;
    _versionId = null;
    _status = 'draft';
    _title = '';
    _description = '';
    _role = 'admin_followup';
    _required = true;
    _fields = [];
    _selected = null;
    _error = null;
    _notice = null;
    _dirty = true;
  });
  void _patchField(int i, Map<String, dynamic> patch) => setState(() {
    _fields[i] = {..._fields[i], ...patch};
    _dirty = true;
  });

  Future<bool> _confirmExit() async {
    if (!_dirty) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: Directionality.of(context),
        child: AlertDialog(
          title: const Text('تغييرات غير محفوظة'),
          content: const Text(
            'لديك تغييرات غير محفوظة في مصمم التقارير. هل تريد الخروج دون حفظ؟',
            textAlign: TextAlign.right,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('البقاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('الخروج دون حفظ'),
            ),
          ],
        ),
      ),
    );
    return leave == true;
  }

  Future<void> _leaveEditor() async {
    if (await _confirmExit() && mounted) {
      setState(() {
        _editing = false;
        _dirty = false;
      });
    }
  }

  Future<bool> _handleBackRequest() async {
    if (_handlingBackRequest) return true;
    if (!_editing && !_dirty) return false;
    _handlingBackRequest = true;
    try {
      if (_editing) {
        await _leaveEditor();
        return true;
      }
      if (await _confirmExit() && mounted) context.pop();
      return true;
    } finally {
      _handlingBackRequest = false;
    }
  }

  String? _validate() {
    if (_title.trim().length < 2 || _title.trim().length > 160)
      return 'اسم النموذج مطلوب (2–160 محرفًا).';
    if (_fields.isEmpty) return 'أضف حقلًا واحدًا على الأقل.';
    if (_fields.length > 100) return 'لا يمكن أن يتجاوز النموذج 100 حقل.';
    final keys = <String>{};
    for (var i = 0; i < _fields.length; i++) {
      final f = _fields[i],
          key = (f['field_key'] ?? '').toString(),
          label = (f['label'] ?? '').toString().trim(),
          type = (f['field_type'] ?? '').toString();
      if (label.isEmpty || label.length > 200)
        return 'تحقق من اسم الحقل ${i + 1} (حتى 200 محرف).';
      if (!RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(key))
        return 'مفتاح الحقل «$key» غير صالح.';
      if (!keys.add(key)) return 'مفتاح الحقل «$key» مكرر.';
      if (!_types.containsKey(type)) return 'نوع الحقل غير مدعوم.';
      final opts = (f['options'] as List? ?? [])
          .map((x) => x.toString())
          .toList();
      if ((type == 'select' || type == 'multiselect') &&
          (opts.isEmpty ||
              opts.any((x) => x.trim().isEmpty) ||
              opts.toSet().length != opts.length))
        return 'تحقق من خيارات «$label»؛ يلزم خيار واحد على الأقل بلا تكرار.';
      if (type == 'table') {
        final cols = _tableColumns(f);
        if (cols.isEmpty || cols.length > 20)
          return 'جدول «$label» يجب أن يحتوي من 1 إلى 20 عمودًا.';
        final colKeys = <String>{};
        for (final c in cols) {
          final ck = c['key'].toString();
          if (c['label'].toString().trim().isEmpty ||
              !RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(ck) ||
              !colKeys.add(ck))
            return 'تحقق من أسماء ومفاتيح الأعمدة في «$label». ';
          final co = (c['options'] as List? ?? [])
              .map((x) => x.toString())
              .toList();
          if (c['type'] == 'select' &&
              (co.isEmpty ||
                  co.any((x) => x.trim().isEmpty) ||
                  co.toSet().length != co.length))
            return 'تحقق من خيارات عمود «${c['label']}».';
        }
      }
      if (type == 'calculated') {
        final formula = _obj(f['config'])['formula']?.toString().trim() ?? '';
        if (formula.isEmpty) {
          return 'أدخل صيغة للحقل المحسوب «$label». مثال: sum(quantity).';
        }
        if (formula.length > 2048) {
          return 'صيغة الحقل المحسوب «$label» طويلة جدًا.';
        }
        final supported = RegExp(
          r'^(sum_rows\([^.)]{1,64}\.[^)]{1,128}\)|sum\([a-z][a-z0-9_]{0,63}\)|difference\([a-z][a-z0-9_]{0,63},\s*[a-z][a-z0-9_]{0,63}\)|[+\-*/(){}\s_a-z0-9]+)$',
        ).hasMatch(formula);
        if (!supported) {
          return 'صيغة «$label» غير مدعومة. استخدم sum(...) أو difference(...) أو عملية حسابية بين مفاتيح الحقول.';
        }
      }
    }
    return null;
  }

  String _columnType(Object? raw) {
    return canonicalReportDesignerTableColumnType(raw);
  }

  List<String> _columnOptions(Object? raw) =>
      raw is List ? raw.map((value) => value.toString()).toList() : <String>[];

  List<Map<String, dynamic>> _tableColumns(Map<String, dynamic> field) {
    final raw = _obj(field['config'])['columns'];
    if (raw is! List) return [];
    return raw.asMap().entries.map((entry) {
      final i = entry.key, value = entry.value;
      if (value is String)
        return <String, dynamic>{
          'key': value,
          'label': value,
          'type': 'short_text',
          'required': false,
          'options': <String>[],
          'validation': <String, dynamic>{},
        };
      final c = _obj(value);
      final type = _columnType(c['type'] ?? c['field_type']);
      return <String, dynamic>{
        'key': (c['key'] ?? 'column_${i + 1}').toString(),
        'label': (c['label'] ?? c['name'] ?? c['key'] ?? 'column_${i + 1}')
            .toString(),
        'type': type,
        'required': c['required'] == true || c['is_required'] == true,
        'options': _columnOptions(c['options']),
        'validation': _obj(c['validation']),
      };
    }).toList();
  }

  Map<String, dynamic> _fieldConfigForSave(Map<String, dynamic> field) {
    final config = _obj(field['config']);
    if (field['field_type'] != 'table' || config['columns'] is! List) {
      return config;
    }
    return {
      ...config,
      'columns': (config['columns'] as List).map((value) {
        if (value is! Map) return value;
        final column = Map<String, dynamic>.from(value);
        final storedType = storedReportDesignerTableColumnType(
          column['type'] ?? column['field_type'],
        );
        column['type'] = storedType;
        if (column.containsKey('field_type')) column['field_type'] = storedType;
        return column;
      }).toList(),
    };
  }

  Future<void> _save() async {
    final issue = _validate();
    if (issue != null) {
      setState(() => _error = issue);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final org = await _organizationId();
      final payload = _fields.asMap().entries.map((entry) {
        final f = entry.value;
        return <String, dynamic>{
          'field_key': f['field_key'].toString().trim(),
          'label': f['label'].toString().trim(),
          'description': (f['description']?.toString().trim().isEmpty ?? true)
              ? null
              : f['description'].toString().trim(),
          'field_type': f['field_type'],
          'is_required': f['is_required'] == true,
          'repeatable': f['repeatable'] == true,
          'sort_order': entry.key,
          'options': f['options'] ?? <String>[],
          'validation': f['validation'] ?? <String, dynamic>{},
          'config': _fieldConfigForSave(f),
        };
      }).toList();
      final result = await _db.rpc(
        'save_report_form_draft',
        params: {
          'p_organization_id': org,
          'p_template_id': _templateId,
          'p_title': _title.trim(),
          'p_description': _description.trim().isEmpty
              ? null
              : _description.trim(),
          'p_role_code': _role,
          'p_fields': payload,
          'p_report_required': _required,
        },
      );
      if (result is! Map ||
          result['template_id'] == null ||
          result['version_id'] == null)
        throw Exception('استجابة الحفظ غير مكتملة.');
      setState(() {
        _templateId = result['template_id'].toString();
        _versionId = result['version_id'].toString();
        _status = 'draft';
        _dirty = false;
        _notice = 'حُفظ إصدار مسودة جديد. اعتمده صاحب المؤسسة قبل استخدامه.';
      });
      await _loadTemplates();
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _approve() async {
    final id = _versionId;
    if (id == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _db.rpc(
        'approve_report_form_version',
        params: {'p_version_id': id},
      );
      setState(() {
        _status = 'published';
        _dirty = false;
        _notice = 'تم اعتماد الإصدار؛ سيبقى محفوظًا كنسخة ثابتة.';
      });
    } catch (e) {
      setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _approveAndSend() async {
    if (_status == 'draft') await _approve();
    if (_status == 'published') await _sendToEmployee();
  }

  Future<void> _sendToEmployee() async {
    final org = _orgId;
    final templateId = _templateId;
    final versionId = _versionId;
    if (org == null || templateId == null || versionId == null) return;
    if (_fields.isEmpty) {
      setState(
        () => _error = 'لا يمكن إرسال التقرير؛ أضف حقلًا واحدًا على الأقل ثم احفظه واعتمده.',
      );
      return;
    }
    final eligibleEmployees = _employees
        .where(
          (employee) =>
              _employeeRoles[employee['user_id']?.toString()]?.contains(
                _role,
              ) ==
              true,
        )
        .toList();
    if (eligibleEmployees.isEmpty) {
      setState(
        () => _error =
            'لا يوجد موظف مرتبط بدور «${_roles[_role] ?? _role}». اربط الموظف بهذا الدور أولًا ثم أعد الإرسال.',
      );
      return;
    }
    String? employeeId;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('إتاحة التقرير للموظف'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                value: employeeId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'الموظف المسؤول *',
                ),
                items: [
                  const DropdownMenuItem<String>(
                    value: null,
                    child: Text('اختر الموظف'),
                  ),
                  ...eligibleEmployees.map(
                    (e) => DropdownMenuItem(
                      value: e['user_id']?.toString(),
                      child: Text(
                        '${e['display_name'] ?? 'موظف'} · ${e['employee_no'] ?? ''}',
                      ),
                    ),
                  ),
                ],
                onChanged: (value) => setDialogState(() => employeeId = value),
              ),
              const SizedBox(height: 10),
              const Text(
                'سيظهر التقرير فورًا للموظف داخل قسم التقارير، ولن يُضاف إلى قائمة المهام.',
                textAlign: TextAlign.right,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: employeeId == null
                  ? null
                  : () =>
                        Navigator.of(dialogContext)
                            .pop({'employee_id': employeeId}),
              child: const Text('اعتماد وإتاحة التقرير'),
            ),
          ],
        ),
      ),
    );
    if (result == null || result['employee_id'] == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _db.rpc(
        'assign_independent_report_to_employee',
        params: {
          'p_organization_id': org,
          'p_template_id': templateId,
          'p_version_id': versionId,
          'p_employee_user_id': result['employee_id'],
          'p_report_date': DateTime.now().toIso8601String().substring(0, 10),
          'p_branch_id': null,
        },
      );
      setState(
        () => _notice = 'تم اعتماد التقرير وإتاحته للموظف داخل قسم التقارير، دون إنشاء مهمة.',
      );
    } catch (e) {
      setState(
        () => _error =
            'تم اعتماد الإصدار، لكن تعذرت إتاحته للموظف: ${_message(e)}',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_editing && !_dirty,
    onPopInvoked: (didPop) async {
      if (didPop) return;
      await _handleBackRequest();
    },
    child: Directionality(
      textDirection: Directionality.of(context),
      child: AppShell(
        title: 'مصمم التقارير',
        subtitle: 'مكتبة قوالب النماذج وإصداراتها',
        onBeforeNavigate: _confirmExit,
        onBackRequested: _handleBackRequest,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  if (_error != null) _messageBox(_error!, true),
                  if (_notice != null) _messageBox(_notice!, false),
                  if (_busy) const LinearProgressIndicator(),
                  if (_editing) _editor() else _library(),
                ],
              ),
      ),
    ),
  );

  Widget _messageBox(String text, bool error) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: error ? const Color(0xfffff0ef) : const Color(0xffe8f5eb),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      text,
      textAlign: TextAlign.right,
      style: TextStyle(color: error ? Colors.red.shade800 : AppColors.green),
    ),
  );
  Widget _roleFilterCard() {
    final selectedRole = _roleFilter == 'all'
        ? 'كل الأدوار'
        : (_roles[_roleFilter] ?? 'دور غير محدد');
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: _roleFilterExpanded,
        onExpansionChanged: (expanded) =>
            setState(() => _roleFilterExpanded = expanded),
        leading: const Icon(Icons.filter_list, color: AppColors.navy),
        title: const Text(
          'تصفية حسب الدور',
          textAlign: TextAlign.right,
          style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.navy),
        ),
        subtitle: Text(selectedRole, textAlign: TextAlign.right),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          DropdownButtonFormField<String>(
            value: _roleFilter,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'الدور الوظيفي',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            items: [
              const DropdownMenuItem(value: 'all', child: Text('كل الأدوار')),
              ..._roles.entries.map(
                (role) => DropdownMenuItem(
                  value: role.key,
                  child: Text(role.value, textAlign: TextAlign.right),
                ),
              ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _roleFilter = value);
            },
          ),
        ],
      ),
    );
  }

  Widget _templateCard(Map<String, dynamic> template) {
    final description = template['description']?.toString().trim() ?? '';
    final role = template['role_code']?.toString() ?? '';
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.symmetric(vertical: 5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              textDirection: Directionality.of(context),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    template['title']?.toString() ?? '',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColors.navy,
                      fontSize: 16,
                    ),
                    textAlign: TextAlign.right,
                  ),
                ),
                const SizedBox(width: 8),
                Chip(
                  label: Text(_templateKind(template)),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'الدور: ${_roles[role] ?? (role.isEmpty ? 'غير محدد' : role)}',
              textAlign: TextAlign.right,
              style: const TextStyle(color: AppColors.muted, fontSize: 13),
            ),
            const SizedBox(height: 2),
            Text(
              'آخر تعديل: ${_formatTimestamp(template['updated_at'] ?? template['created_at'])}',
              textAlign: TextAlign.right,
              style: const TextStyle(color: AppColors.muted, fontSize: 12),
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(description, textAlign: TextAlign.right, softWrap: true),
            ],
            const Divider(height: 20),
            Row(
              textDirection: Directionality.of(context),
              mainAxisAlignment: MainAxisAlignment.start,
              children: [
                IconButton(
                  tooltip: 'تعديل القالب / إصدار جديد',
                  onPressed: _busy ? null : () => _open(template),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  tooltip: 'نسخ القالب',
                  onPressed: _busy ? null : () => _open(template, copy: true),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.content_copy_outlined),
                ),
                IconButton(
                  tooltip: 'حذف القالب',
                  onPressed: _busy ? null : () => _deleteTemplate(template),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.delete_outline, color: Colors.red.shade700),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _library() {
    final visibleTemplates = filterReportTemplatesByRole(
      _templates,
      _roleFilter,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'مكتبة التقارير',
                style: const TextStyle(
                  color: AppColors.navy,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            FilledButton.icon(
              onPressed: _newTemplate,
              icon: const Icon(Icons.add),
              label: const Text('نموذج جديد'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _roleFilterCard(),
        if (_templates.isEmpty)
          const Card(
            color: Colors.white,
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'لا توجد قوالب نشطة. أنشئ نموذجًا جديدًا للبدء.',
                textAlign: TextAlign.right,
              ),
            ),
          )
        else if (visibleTemplates.isEmpty)
          const Card(
            color: Colors.white,
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'لا توجد قوالب مرتبطة بهذا الدور.',
                textAlign: TextAlign.right,
              ),
            ),
          )
        else
          for (final template in visibleTemplates) _templateCard(template),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.center,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : _loadTemplates,
            icon: const Icon(Icons.refresh),
            label: const Text('تحديث المكتبة'),
          ),
        ),
      ],
    );
  }

  Widget _editor() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          IconButton(
            onPressed: _leaveEditor,
            icon: const Icon(Icons.arrow_back),
          ),
          Expanded(
            child: Text(
              _templateId == null ? 'نموذج جديد' : 'إصدار جديد',
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 19,
                color: AppColors.navy,
              ),
            ),
          ),
          TextButton(onPressed: _leaveEditor, child: const Text('المكتبة')),
        ],
      ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              TextField(
                textDirection: TextDirection.rtl,
                textAlign: TextAlign.right,
                maxLength: 160,
                decoration: const InputDecoration(labelText: 'اسم النموذج'),
                controller: _controllerForTitle(),
              ),
              const SizedBox(height: 8),
              TextField(
                textDirection: TextDirection.rtl,
                textAlign: TextAlign.right,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'الوصف وتعليمات الموظف',
                ),
                controller: _controllerForDescription(),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: _roles.containsKey(_role) ? _role : 'admin_followup',
                decoration: const InputDecoration(labelText: 'الدور الوظيفي'),
                items: _roles.entries
                    .map(
                      (e) => DropdownMenuItem(
                        value: e.key,
                        child: Text(e.value, textDirection: TextDirection.rtl),
                      ),
                    )
                    .toList(),
                onChanged: _templateId == null
                    ? (v) => setState(() {
                        _role = v ?? _role;
                        _dirty = true;
                      })
                    : null,
              ),
              if (_templateId != null)
                const Text(
                  'دور القالب ثابت؛ أنشئ نسخة مستقلة لتغييره.',
                  textAlign: TextAlign.right,
                  style: TextStyle(color: AppColors.muted),
                ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'التقرير مطلوب عند التنفيذ',
                  textAlign: TextAlign.right,
                ),
                value: _required,
                onChanged: (v) => setState(() {
                  _required = v ?? false;
                  _dirty = true;
                }),
              ),
            ],
          ),
        ),
      ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'الحقول (${_fields.length}/100)',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: AppColors.navy,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _fields.length >= 100
                        ? null
                        : () {
                            final f = _newField(
                              _fields.length,
                              _fields
                                  .map((x) => x['field_key'].toString())
                                  .toSet(),
                            );
                            setState(() {
                              _fields.insert(0, f);
                              _selected = 0;
                              _dirty = true;
                            });
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (!mounted) return;
                              _focusNodeForField(
                                f['field_key'].toString(),
                                'label',
                              ).requestFocus();
                            });
                          },
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة'),
                  ),
                ],
              ),
              if (_fields.isEmpty)
                const Text(
                  'أضف حقلًا واحدًا على الأقل.',
                  textAlign: TextAlign.right,
                ),
              if (_fields.isNotEmpty)
                ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: _fields.length,
                  onReorder: (oldIndex, newIndex) {
                    setState(() {
                      if (newIndex > oldIndex) newIndex -= 1;
                      final field = _fields.removeAt(oldIndex);
                      _fields.insert(newIndex, field);
                      _dirty = true;
                      if (_selected == oldIndex) {
                        _selected = newIndex;
                      } else if (_selected != null) {
                        if (oldIndex < _selected! && newIndex >= _selected!) {
                          _selected = _selected! - 1;
                        } else if (oldIndex > _selected! &&
                            newIndex <= _selected!) {
                          _selected = _selected! + 1;
                        }
                      }
                    });
                  },
                  itemBuilder: (context, i) => KeyedSubtree(
                    key: ValueKey('report_field_${_fields[i]['field_key']}'),
                    child: _fieldTile(i),
                  ),
                ),
            ],
          ),
        ),
      ),
      _preview(),
      OutlinedButton.icon(
        onPressed: _showFullPreview,
        icon: const Icon(Icons.fullscreen_outlined),
        label: const Text('معاينة التقرير بشكل كامل'),
      ),
      FilledButton.icon(
        onPressed: _busy ? null : _save,
        icon: const Icon(Icons.save),
        label: Text(_busy ? 'جارٍ الحفظ…' : 'حفظ كمسودة'),
      ),
      if (_versionId != null && _status == 'draft')
        OutlinedButton.icon(
          onPressed: _busy ? null : _approve,
          icon: const Icon(Icons.verified_outlined),
          label: const Text('اعتماد الإصدار'),
        ),
      if (_versionId != null && (_status == 'draft' || _status == 'published'))
        FilledButton.icon(
          onPressed: _busy ? null : _approveAndSend,
          icon: const Icon(Icons.send_outlined),
          label: const Text('اعتماد وإرسال للموظف'),
        ),
      if (_status == 'published')
        const Text(
          'الإصدار معتمد وثابت ✓',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.green, fontWeight: FontWeight.bold),
        ),
    ],
  );

  final _titleController = TextEditingController(),
      _descriptionController = TextEditingController();
  TextEditingController _controllerForTitle() {
    if (_titleController.text != _title) {
      _titleController.value = TextEditingValue(
        text: _title,
        selection: TextSelection.collapsed(offset: _title.length),
      );
    }
    _titleController.removeListener(_syncTitle);
    _titleController.addListener(_syncTitle);
    return _titleController;
  }

  void _syncTitle() {
    if (_title != _titleController.text) {
      _title = _titleController.text;
      _dirty = true;
    }
  }

  TextEditingController _controllerForDescription() {
    if (_descriptionController.text != _description) {
      _descriptionController.value = TextEditingValue(
        text: _description,
        selection: TextSelection.collapsed(offset: _description.length),
      );
    }
    _descriptionController.removeListener(_syncDescription);
    _descriptionController.addListener(_syncDescription);
    return _descriptionController;
  }

  void _syncDescription() {
    if (_description != _descriptionController.text) {
      _description = _descriptionController.text;
      _dirty = true;
    }
  }

  Widget _fieldTile(int i) {
    final f = _fields[i], expanded = _selected == i;
    return Card(
      color: expanded ? const Color(0xfff4f7f8) : Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'أعلى',
                  onPressed: i == 0
                      ? null
                      : () => setState(() => _swap(i, i - 1)),
                  icon: const Icon(Icons.keyboard_arrow_up),
                ),
                IconButton(
                  tooltip: 'أسفل',
                  onPressed: i == _fields.length - 1
                      ? null
                      : () => setState(() => _swap(i, i + 1)),
                  icon: const Icon(Icons.keyboard_arrow_down),
                ),
                IconButton(
                  tooltip: 'إزالة من المسودة',
                  onPressed: () => setState(() {
                    _fields.removeAt(i);
                    _dirty = true;
                    _selected = _fields.isEmpty
                        ? null
                        : ((_selected ?? 0) >= _fields.length
                              ? _fields.length - 1
                              : _selected);
                  }),
                  icon: const Icon(
                    Icons.remove_circle_outline,
                    color: Colors.red,
                  ),
                ),
                ReorderableDragStartListener(
                  index: i,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Icon(Icons.drag_indicator, color: AppColors.muted),
                  ),
                ),
                Expanded(
                  child: InkWell(
                    onTap: () =>
                        setState(() => _selected = expanded ? null : i),
                    child: Text(
                      '${_safeDesignerLabel(f['label'], i)} · ${_designerTypeLabel(f['field_type'])}',
                      textDirection: TextDirection.rtl,
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
            if (expanded) ...[
              _textEditor(i, 'اسم الحقل', 'label'),
              _textEditor(i, 'تعليمات الحقل (اختياري)', 'description'),
              DropdownButtonFormField<String>(
                value:
                    _types.containsKey(
                      canonicalReportDesignerFieldType(f['field_type']),
                    )
                    ? canonicalReportDesignerFieldType(f['field_type'])
                    : 'short_text',
                decoration: const InputDecoration(labelText: 'نوع الحقل'),
                items: _types.entries
                    .map(
                      (e) => DropdownMenuItem(
                        value: e.key,
                        child: Text(e.value, textDirection: TextDirection.rtl),
                      ),
                    )
                    .toList(),
                onChanged: (v) => _patchField(i, {'field_type': v}),
              ),
              DropdownButtonFormField<String>(
                value: _sections.containsKey(_fieldSection(f))
                    ? _fieldSection(f)
                    : 'basic',
                decoration: const InputDecoration(labelText: 'قسم التقرير'),
                items: _sections.entries
                    .map(
                      (e) => DropdownMenuItem(
                        value: e.key,
                        child: Text(e.value, textDirection: TextDirection.rtl),
                      ),
                    )
                    .toList(),
                onChanged: (v) => _patchField(i, {
                  'config': {..._obj(f['config']), 'section': v ?? 'basic'},
                }),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('حقل مطلوب', textAlign: TextAlign.right),
                value: f['is_required'] == true,
                onChanged: (v) => _patchField(i, {'is_required': v == true}),
              ),
              if (['select', 'multiselect'].contains(f['field_type']))
                _optionsEditor(i),
              if (f['field_type'] == 'table') _columnsEditor(i),
              if (f['field_type'] == 'calculated') _formulaEditor(i),
            ],
          ],
        ),
      ),
    );
  }

  String _fieldSection(Map<String, dynamic> field) =>
      _obj(field['config'])['section']?.toString() ?? 'basic';

  String _safeDesignerLabel(Object? raw, int index, {String prefix = 'حقل'}) {
    final label = raw?.toString().trim() ?? '';
    if (label.isEmpty || RegExp(r'[A-Za-z]').hasMatch(label)) {
      return '$prefix ${index + 1}';
    }
    return label;
  }

  String _designerTypeLabel(Object? raw) {
    final type = canonicalReportDesignerFieldType(raw);
    return _types[type] ?? 'نوع غير مدعوم';
  }

  Widget _preview() {
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final key in _sections.keys) {
      final fields = _fields.where((f) => _fieldSection(f) == key).toList();
      if (fields.isNotEmpty) groups[key] = fields;
    }
    return Card(
      color: const Color(0xfff5f8fa),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.preview_outlined, color: AppColors.navy),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'معاينة التقرير للموظف',
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColors.navy,
                    ),
                  ),
                ),
              ],
            ),
            const Divider(),
            if (groups.isEmpty)
              const Text(
                'أضف حقولًا لتظهر المعاينة هنا.',
                textAlign: TextAlign.right,
              ),
            for (final entry in groups.entries) ...[
              Text(
                _sections[entry.key]!,
                textAlign: TextAlign.right,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              for (final field in entry.value.asMap().entries)
                _previewField(field.value, index: field.key),
              const SizedBox(height: 6),
            ],
          ],
        ),
      ),
    );
  }

  Widget _previewField(Map<String, dynamic> field, {int index = 0}) {
    final type = canonicalReportDesignerFieldType(
      field['field_type'] ?? 'short_text',
    );
    final label = _safeDesignerLabel(field['label'], index);
    final required = field['is_required'] == true ? ' *' : '';
    final options = (field['options'] as List? ?? []).asMap().entries.map((
      entry,
    ) {
      final option = entry.value;
      final label = option is Map
          ? option['label'] ??
                option['name'] ??
                option['title'] ??
                option['value']
          : option;
      return _safeDesignerLabel(label, entry.key, prefix: 'خيار');
    }).toList();
    Widget control;
    if (type == 'long_text' || type == 'decision_notes') {
      control = const TextField(
        maxLines: 3,
        enabled: false,
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.right,
        decoration: InputDecoration(hintText: 'اكتب التفاصيل هنا...'),
      );
    } else if (type == 'select' || type == 'multiselect') {
      control = InputDecorator(
        decoration: const InputDecoration(
          border: OutlineInputBorder(),
          suffixIcon: Icon(Icons.arrow_drop_down),
        ),
        child: Text(
          options.isEmpty ? 'اختر من القائمة' : options.take(2).join('، '),
          textDirection: TextDirection.rtl,
          textAlign: TextAlign.right,
        ),
      );
    } else if (type == 'boolean') {
      control = const Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text('لا'),
          SizedBox(width: 10),
          Icon(Icons.radio_button_unchecked),
          SizedBox(width: 18),
          Text('نعم'),
          SizedBox(width: 10),
          Icon(Icons.radio_button_unchecked),
        ],
      );
    } else if (type == 'image' || type == 'multi_image') {
      control = _uploadPreview(
        Icons.photo_camera_outlined,
        type == 'multi_image' ? 'إضافة صور' : 'رفع صورة',
      );
    } else if (type == 'file' || type == 'attachment') {
      control = _uploadPreview(Icons.attach_file, 'إرفاق ملف أو مستند');
    } else if (type == 'signature') {
      control = _uploadPreview(Icons.draw_outlined, 'منطقة التوقيع');
    } else if (type == 'table') {
      final columns = _tableColumns(field);
      control = Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xffdce4e8)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            for (final column in columns.take(3))
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Text(
                    _safeDesignerLabel(
                      column['label'],
                      columns.indexOf(column),
                      prefix: 'عمود',
                    ),
                    textDirection: TextDirection.rtl,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
          ],
        ),
      );
    } else if (type == 'datetime') {
      control = const InputDecorator(
        decoration: InputDecoration(
          border: OutlineInputBorder(),
          prefixIcon: Icon(Icons.schedule_outlined),
          suffixIcon: Icon(Icons.lock_outline),
        ),
        child: Text(
          'يُعبّأ تلقائيًا عند فتح التقرير — للقراءة فقط',
          textDirection: TextDirection.rtl,
          textAlign: TextAlign.right,
        ),
      );
    } else if (type == 'date' || type == 'date_range') {
      control = const TextField(
        enabled: false,
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.right,
        decoration: InputDecoration(
          hintText: 'اختر التاريخ',
          suffixIcon: Icon(Icons.calendar_today_outlined),
        ),
      );
    } else if (type == 'calculated' || type == 'system_reference') {
      control = const InputDecorator(
        decoration: InputDecoration(border: OutlineInputBorder()),
        child: Text(
          'يُعبّأ تلقائيًا',
          textDirection: TextDirection.rtl,
          textAlign: TextAlign.right,
        ),
      );
    } else {
      control = TextField(
        enabled: false,
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.right,
        decoration: InputDecoration(
          hintText: type == 'short_text' ? 'اكتب هنا...' : 'أدخل القيمة',
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xffdce4e8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$label$required',
            textDirection: TextDirection.rtl,
            textAlign: TextAlign.right,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          control,
        ],
      ),
    );
  }

  Widget _uploadPreview(IconData icon, String label) => OutlinedButton.icon(
    onPressed: null,
    icon: Icon(icon),
    label: Text(label),
  );

  Future<void> _showFullPreview() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: Directionality.of(context),
        child: AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.preview_outlined, color: AppColors.navy),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _title.trim().isEmpty ? 'معاينة التقرير' : _title.trim(),
                  textAlign: TextAlign.right,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 620,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_description.trim().isNotEmpty) ...[
                    Text(_description.trim(), textAlign: TextAlign.right),
                    const Divider(height: 24),
                  ],
                  _preview(),
                  const SizedBox(height: 8),
                  const Text(
                    'هذه معاينة توضيحية؛ لن يتم حفظ أي قيمة أو رفع ملف من هذه الشاشة.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('إغلاق المعاينة'),
            ),
          ],
        ),
      ),
    );
  }

  void _swap(int a, int b) {
    final item = _fields.removeAt(a);
    _fields.insert(b, item);
    _selected = b;
    _dirty = true;
  }

  String _fieldEditorId(String fieldKey, String property) =>
      '$_fieldEditorGeneration:$fieldKey:$property';

  void _resetFieldEditors() {
    final oldControllers = _fieldTextControllers.values.toList();
    final oldFocusNodes = _fieldFocusNodes.values.toList();
    _fieldTextControllers.clear();
    _fieldFocusNodes.clear();
    _fieldEditorGeneration++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final controller in oldControllers) {
        controller.dispose();
      }
      for (final focusNode in oldFocusNodes) {
        focusNode.dispose();
      }
    });
  }

  TextEditingController _textControllerForField(
    String fieldKey,
    String property,
    String initialValue,
  ) => _fieldTextControllers.putIfAbsent(
    _fieldEditorId(fieldKey, property),
    () => TextEditingController(text: initialValue),
  );

  FocusNode _focusNodeForField(String fieldKey, String property) =>
      _fieldFocusNodes.putIfAbsent(
        _fieldEditorId(fieldKey, property),
        FocusNode.new,
      );

  Widget _textEditor(int i, String label, String property) {
    final fieldKey = _fields[i]['field_key'].toString();
    final controller = _textControllerForField(
      fieldKey,
      property,
      _fields[i][property]?.toString() ?? '',
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextFormField(
        key: ValueKey(
          'report_field_editor_${_fieldEditorId(fieldKey, property)}',
        ),
        controller: controller,
        focusNode: _focusNodeForField(fieldKey, property),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.right,
        maxLength: property == 'label' ? 200 : null,
        decoration: InputDecoration(labelText: label),
        onChanged: (value) {
          final index = _fields.indexWhere(
            (field) => field['field_key'].toString() == fieldKey,
          );
          if (index < 0) return;
          _fields[index] = {..._fields[index], property: value};
          _dirty = true;
          setState(() {});
        },
      ),
    );
  }

  Widget _formulaEditor(int i) {
    final config = _obj(_fields[i]['config']);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            key: ValueKey('formula_${_fields[i]['field_key']}'),
            initialValue: config['formula']?.toString() ?? '',
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.left,
            decoration: const InputDecoration(
              labelText: 'الصيغة الحسابية',
              hintText: 'مثال: difference(total,paid)',
              helperText: 'أمثلة: sum(quantity) · difference(total,paid) · sum_rows(items.amount)',
              border: OutlineInputBorder(),
            ),
            onChanged: (value) => _patchField(i, {
              'config': {...config, 'formula': value},
            }),
          ),
          const SizedBox(height: 4),
          const Text(
            'استخدم مفاتيح الحقول الإنجليزية الرقمية (رقم صحيح أو كمية أو مبلغ)، وليس اسم الحقل العربي.',
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 12, color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  Widget _optionsEditor(int i) {
    final options = (_fields[i]['options'] as List? ?? [])
        .map((e) => e.toString())
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('خيارات القائمة', textAlign: TextAlign.right),
        for (var j = 0; j < options.length; j++)
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  key: ValueKey('opt_${i}_$j'),
                  initialValue: options[j],
                  textDirection: TextDirection.rtl,
                  textAlign: TextAlign.right,
                  decoration: InputDecoration(labelText: 'خيار ${j + 1}'),
                  onChanged: (v) {
                    final n = [...options];
                    n[j] = v;
                    _patchField(i, {'options': n});
                  },
                ),
              ),
              IconButton(
                onPressed: () => _patchField(i, {
                  'options': options
                      .asMap()
                      .entries
                      .where((e) => e.key != j)
                      .map((e) => e.value)
                      .toList(),
                }),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => _patchField(i, {
              'options': [...options, ''],
            }),
            icon: const Icon(Icons.add),
            label: const Text('إضافة خيار'),
          ),
        ),
      ],
    );
  }

  Widget _columnsEditor(int i) {
    final field = _fields[i],
        config = _obj(field['config']),
        cols = _tableColumns(field);
    void update(int j, Map<String, dynamic> patch) {
      final next = cols.map((c) => Map<String, dynamic>.from(c)).toList();
      next[j] = {...next[j], ...patch};
      _patchField(i, {
        'config': {...config, 'columns': next},
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        const Text(
          'أعمدة الجدول',
          textAlign: TextAlign.right,
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        for (var j = 0; j < cols.length; j++)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  TextFormField(
                    key: ValueKey('col_label_${i}_$j'),
                    initialValue: cols[j]['label'].toString(),
                    textDirection: TextDirection.rtl,
                    textAlign: TextAlign.right,
                    decoration: const InputDecoration(labelText: 'اسم العمود'),
                    onChanged: (v) => update(j, {'label': v}),
                  ),
                  DropdownButtonFormField<String>(
                    value: _columnType(cols[j]['type']),
                    decoration: const InputDecoration(labelText: 'نوع العمود'),
                    items: _columnTypes.entries
                        .map(
                          (e) => DropdownMenuItem(
                            value: e.key,
                            child: Text(
                              e.value,
                              textDirection: TextDirection.rtl,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => update(j, {'type': v}),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('عمود مطلوب', textAlign: TextAlign.right),
                    value: cols[j]['required'] == true,
                    onChanged: (v) => update(j, {'required': v == true}),
                  ),
                  if (cols[j]['type'] == 'select')
                    TextFormField(
                      key: ValueKey('col_options_${i}_$j'),
                      initialValue: _columnOptions(cols[j]['options'])
                          .join('، '),
                      textDirection: TextDirection.rtl,
                      textAlign: TextAlign.right,
                      decoration: const InputDecoration(
                        labelText: 'الخيارات مفصولة بـ ،',
                      ),
                      onChanged: (v) => update(j, {
                        'options': v
                            .split('،')
                            .map((x) => x.trim())
                            .where((x) => x.isNotEmpty)
                            .toList(),
                      }),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => _patchField(i, {
                        'config': {
                          ...config,
                          'columns': cols
                              .asMap()
                              .entries
                              .where((e) => e.key != j)
                              .map((e) => e.value)
                              .toList(),
                        },
                      }),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('إزالة العمود'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => _patchField(i, {
              'config': {
                ...config,
                'columns': [
                  ...cols,
                  {
                    'key': 'column_${cols.length + 1}',
                    'label': 'عمود ${cols.length + 1}',
                    'type': 'short_text',
                    'required': false,
                    'options': <String>[],
                    'validation': <String, dynamic>{},
                  },
                ],
              },
            }),
            icon: const Icon(Icons.add),
            label: const Text('إضافة عمود'),
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    for (final controller in _fieldTextControllers.values) {
      controller.dispose();
    }
    for (final focusNode in _fieldFocusNodes.values) {
      focusNode.dispose();
    }
    super.dispose();
  }
}
