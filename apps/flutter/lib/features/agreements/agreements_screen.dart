import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/app_shell.dart';
import '../../core/theme.dart';

const _defaultAgreementTerms = '''● المدة: يسري العمل بهذه الاتفاقية اعتباراً من تاريخ السريان الموضح أعلاه وينتهي بحلول نهاية السريان المحددة، ما لم يتم الاتفاق خطياً بين الطرفين على التجديد.
● أوقات الدوام: يلتزم الطرف الثاني بالحضور والانصراف وفقاً لجداول ومواعيد العمل الرسمية المقررة والمعتمدة من قِبل الإدارة.
● المقابل المالي (الراتب): يستحق الطرف الثاني لقاء عمله راتباً/مقابلاً مالياً قدره (....................)، يُصرف بانتظام في نهاية كل (شهر / أسبوع / مهمة).
● السرية وأمن المعلومات: يتعهد الموظف بالحفاظ التام على سرية البيانات والمعلومات الخاصة بالعمل والعملاء، ويحظر إفشاؤها لأي طرف ثالث طوال مدة الاتفاقية وبعد انتهائها.
● العهد والأدوات: يتحمل الموظف المسؤولية المباشرة عن سلامة جميع العهد والأدوات المستلمة، ويلتزم بإعادتها بحالة سليمة فور انتهاء فترة عمله.
● الإنهاء المسبق: يحق لأي من الطرفين إنهاء هذه الاتفاقية قبل انقضاء أجلها، شريطة إخطار الطرف الآخر خطياً بمدة كافية لا تقل عن (7 إلى 15 يوماً) أو بحسب ما يتم الاتفاق عليه.
● اللوائح الداخلية: يخضع الطرف الثاني لكافة اللوائح والسياسات التنظيمية والتعليمات الداخلية المطبقة في منشأة الطرف الأول.''';

class AgreementsScreen extends StatefulWidget {
  const AgreementsScreen({super.key});
  @override
  State<AgreementsScreen> createState() => _AgreementsScreenState();
}

class _AgreementsScreenState extends State<AgreementsScreen> {
  final _db = Supabase.instance.client;
  bool _busy = true;
  bool _saving = false;
  String? _error;
  String? _notice;
  Map<String, dynamic>? _profile;
  List<Map<String, dynamic>> _rows = [];
  List<Map<String, dynamic>> _members = [];
  final Map<String, TextEditingController> _notes = {};
  final _formKey = GlobalKey<FormState>();
  final _no = TextEditingController();
  final _title = TextEditingController(text: 'اتفاقية عمل موظف');
  final _from = TextEditingController(
    text: DateTime.now().toIso8601String().substring(0, 10),
  );
  final _to = TextEditingController();
  final _terms = TextEditingController(text: _defaultAgreementTerms);
  final _duties = TextEditingController();
  String? _membershipId;
  bool _showCreate = false;
  bool _loadingAgreementNumber = false;

  bool _has(String permission) =>
      ((_profile?['permissions'] as List?) ?? []).contains(permission);
  String? _value(Map map, String camel, String snake) =>
      (map[camel] ?? map[snake])?.toString();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted)
      setState(() {
        _busy = true;
        _error = null;
      });
    try {
      final result = await _db.rpc('mobile_my_profile');
      final root = result is Map
          ? Map<String, dynamic>.from(result)
          : <String, dynamic>{};
      final p = root['employee'] is Map
          ? Map<String, dynamic>.from(root['employee'])
          : null;
      if (p == null || (p['status']?.toString() != 'active'))
        throw Exception('employee_not_active');
      final org = _value(p, 'institutionId', 'institution_id');
      final memberId = p['id']?.toString();
      if (org == null || memberId == null)
        throw Exception('employee_not_active');
      final rowsResponse = await _db
          .from('employee_agreements')
          .select(
            'id,membership_id,agreement_no,title,status,effective_from,effective_to,current_version_id,current_version_no',
          )
          .eq('organization_id', org)
          .order('updated_at', ascending: false)
          .limit(100);
      final rows = List<Map<String, dynamic>>.from(rowsResponse);
      final ids = rows.map((e) => e['id'].toString()).toList();
      final versionIds = rows
          .map((e) => e['current_version_id'])
          .whereType<String>()
          .toList();
      List<Map<String, dynamic>> versions = [], responses = [], approvals = [];
      if (versionIds.isNotEmpty) {
        versions = List<Map<String, dynamic>>.from(
          await _db
              .from('employee_agreement_versions')
              .select(
                'id,agreement_id,version_no,title,terms,responsibilities,content_hash,status,published_at',
              )
              .inFilter('id', versionIds)
              .limit(100),
        );
      }
      if (ids.isNotEmpty) {
        responses = List<Map<String, dynamic>>.from(
          await _db
              .from('employee_agreement_responses')
              .select('agreement_id,version_id,response,note,responded_at')
              .inFilter('agreement_id', ids)
              .eq('membership_id', memberId)
              .limit(100),
        );
        approvals = List<Map<String, dynamic>>.from(
          await _db
              .from('employee_agreement_approvals')
              .select(
                'agreement_id,version_id,employee_status,manager_status,employee_note,manager_note,employee_approved_at,manager_approved_at',
              )
              .inFilter('agreement_id', ids)
              .limit(100),
        );
      }
      final byVersion = {for (final v in versions) v['id'].toString(): v};
      final responseByVersion = {
        for (final r in responses) r['version_id'].toString(): r,
      };
      final approvalByVersion = {
        for (final a in approvals) a['version_id'].toString(): a,
      };
      for (final row in rows) {
        final v = byVersion[row['current_version_id']];
        row['version'] = v;
        row['response'] = v == null
            ? null
            : responseByVersion[v['id'].toString()];
        row['approval'] = v == null
            ? null
            : approvalByVersion[v['id'].toString()];
      }
      List<Map<String, dynamic>> members = [];
      if ((p['permissions'] as List? ?? []).contains(
        'employee_agreements.manage',
      )) {
        members = List<Map<String, dynamic>>.from(
          await _db
              .from('organization_memberships')
              .select('id,display_name,employee_no')
              .eq('organization_id', org)
              .eq('is_active', true)
              .order('display_name')
              .limit(500),
        );
      }
      if (!mounted) return;
      setState(() {
        _profile = p;
        _rows = rows;
        _members = members;
        if (_membershipId == null ||
            !members.any((m) => m['id'].toString() == _membershipId)) {
          _membershipId = members.isEmpty
              ? null
              : members.first['id'].toString();
        }
      });
    } catch (e) {
      if (mounted)
        setState(
          () => _error = e.toString().contains('employee_not_active')
              ? 'هذا الحساب غير مرتبط بملف موظف نشط.'
              : 'تعذر تحميل اتفاقيات العمل. تحقق من الصلاحية والاتصال.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _action(String success, Future<void> Function() task) async {
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      await task();
      if (mounted) setState(() => _notice = success);
      await _load();
    } catch (_) {
      if (mounted)
        setState(
          () => _error = 'تعذر تنفيذ العملية. تحقق من الصلاحية والاتصال.',
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _create() async {
    if (!_formKey.currentState!.validate() ||
        _membershipId == null ||
        _profile == null)
      return;
    final clauses = _terms.text
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .map((s) => s.replaceFirst(RegExp(r'^[●•]\s*'), ''))
        .toList();
    final responsibilities = _duties.text
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    await _action(
      'تم إنشاء مسودة الاتفاقية. أرسلها للاعتماد ثم انشرها.',
      () async {
        await _db.rpc(
          'create_employee_agreement',
          params: {
            'p_organization_id': _value(
              _profile!,
              'institutionId',
              'institution_id',
            ),
            'p_membership_id': _membershipId,
            'p_agreement_no': _no.text.trim(),
            'p_title': _title.text.trim(),
            'p_terms': {
              'clauses': clauses,
              'responsibilities': responsibilities,
            },
            'p_effective_from': _from.text.trim(),
            'p_effective_to': _to.text.trim().isEmpty ? null : _to.text.trim(),
          },
        );
        _no.clear();
        _terms.text = _defaultAgreementTerms;
        _duties.clear();
        if (mounted) setState(() => _showCreate = false);
      },
    );
  }

  Future<void> _managerDecision(String id, String decision) async {
    final note = _notes.putIfAbsent(id, TextEditingController.new).text;
    await _action(
      decision == 'approved'
          ? 'تم اعتماد الاتفاقية من المدير.'
          : 'تم رفض الاتفاقية من المدير.',
      () async {
        await _db.rpc(
          'approve_employee_agreement',
          params: {
            'p_agreement_id': id,
            'p_decision': decision,
            'p_note': note.isEmpty ? null : note,
          },
        );
      },
    );
  }

  Future<void> _employeeResponse(
    String versionId,
    String decision,
    String id,
  ) async {
    final note = _notes.putIfAbsent(id, TextEditingController.new).text;
    await _action(
      decision == 'accepted'
          ? 'تم قبول الاتفاقية وتسجيل القبول.'
          : 'تم تسجيل رفض الاتفاقية وإبلاغ الإدارة.',
      () async {
        await _db.rpc(
          'respond_employee_agreement',
          params: {
            'p_version_id': versionId,
            'p_response': decision,
            'p_note': note.isEmpty ? null : note,
          },
        );
      },
    );
  }

  String _status(String s) =>
      const {
        'draft': 'مسودة',
        'pending_approval': 'بانتظار اعتماد المالك',
        'published': 'بانتظار قبول الموظف',
        'accepted': 'مقبولة',
        'rejected': 'مرفوضة',
        'superseded': 'مستبدلة',
        'expired': 'منتهية',
        'revoked': 'مسحوبة',
      }[s] ??
      s;
  String _date(dynamic raw) {
    if (raw == null) return 'غير محدد';
    try {
      final d = DateTime.parse(raw.toString());
      return '${d.year}/${d.month}/${d.day}';
    } catch (_) {
      return raw.toString();
    }
  }

  String? _dateFieldValidator(String? value, {String? after}) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return after == null ? 'أدخل التاريخ' : null;
    final parsed = DateTime.tryParse(text);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != text) {
      return 'استخدم الصيغة YYYY-MM-DD';
    }
    if (after != null && text.compareTo(after) < 0) {
      return 'لا يمكن أن يسبق تاريخ النهاية تاريخ البداية';
    }
    return null;
  }

  Future<String> _nextAgreementNumber() async {
    final organizationId = _value(
      _profile!,
      'institutionId',
      'institution_id',
    );
    final used = <int>{};
    const pageSize = 500;
    var offset = 0;
    while (true) {
      final page = await _db
          .from('employee_agreements')
          .select('agreement_no')
          .eq('organization_id', organizationId!)
          .order('agreement_no')
          .range(offset, offset + pageSize - 1);
      for (final row in page) {
        final value = int.tryParse(row['agreement_no']?.toString() ?? '');
        if (value != null && value > 0) used.add(value);
      }
      if (page.length < pageSize) break;
      offset += pageSize;
    }
    var next = 1;
    while (used.contains(next)) {
      next++;
    }
    return next.toString();
  }

  Future<void> _toggleCreateForm() async {
    if (_showCreate) {
      setState(() => _showCreate = false);
      return;
    }
    if (_loadingAgreementNumber || _profile == null) return;
    setState(() {
      _loadingAgreementNumber = true;
      _error = null;
    });
    try {
      final number = await _nextAgreementNumber();
      if (!mounted) return;
      setState(() {
        _no.text = number;
        _from.text = DateTime.now().toIso8601String().substring(0, 10);
        _to.clear();
        _showCreate = true;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'تعذر إنشاء رقم الاتفاقية تلقائيًا. حاول مرة أخرى.',
        );
      }
    } finally {
      if (mounted) setState(() => _loadingAgreementNumber = false);
    }
  }

  Future<void> _pickDate(
    TextEditingController controller, {
    DateTime? earliest,
  }) async {
    final parsed = DateTime.tryParse(controller.text);
    final today = DateTime.now();
    final initial =
        earliest != null && parsed != null && parsed.isBefore(earliest)
        ? earliest
        : parsed ??
              (earliest != null && today.isBefore(earliest) ? earliest : today);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: earliest ?? DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'اختر التاريخ',
      cancelText: 'إلغاء',
      confirmText: 'تأكيد',
    );
    if (picked == null || !mounted) return;
    setState(() {
      controller.text =
          '${picked.year}-${picked.month.toString().padLeft(2, '0')}-'
          '${picked.day.toString().padLeft(2, '0')}';
    });
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: AppShell(
      title: 'اتفاقيات الموظفين',
      subtitle: 'العقود والاتفاقيات والردود',
      child: RefreshIndicator(
        onRefresh: _load,
        child: _busy
            ? ListView(
                children: [
                  SizedBox(height: 220),
                  Center(child: CircularProgressIndicator()),
                ],
              )
            : ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (_error != null) _message(_error!, Colors.red),
                  if (_notice != null) _message(_notice!, Colors.green),
                  if (_has('employee_agreements.manage'))
                    OutlinedButton(
                      onPressed: _loadingAgreementNumber
                          ? null
                          : _toggleCreateForm,
                      child: Text(
                        _loadingAgreementNumber
                            ? 'جارٍ تجهيز رقم الاتفاقية...'
                            : _showCreate
                            ? 'إغلاق إنشاء اتفاقية'
                            : '+ إنشاء اتفاقية عمل',
                      ),
                    ),
                  if (_showCreate && _has('employee_agreements.manage'))
                    _createForm(),
                  if (_rows.where((e) => e['status'] != 'superseded').isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(18),
                        child: Text(
                          'لا توجد اتفاقية عمل',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ..._rows
                      .where((e) => e['status'] != 'superseded')
                      .map(_agreementCard),
                ],
              ),
      ),
    ),
  );

  Widget _message(String text, Color color) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(
      text,
      textAlign: TextAlign.right,
      style: TextStyle(color: color),
    ),
  );
  Widget _createForm() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Form(
        key: _formKey,
        child: Column(
          children: [
            const Text(
              'مسودة اتفاقية جديدة',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: DropdownButtonFormField<String>(
                    value: _membershipId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'الموظف'),
                    items: _members
                        .map(
                          (m) => DropdownMenuItem(
                            value: m['id'].toString(),
                            child: Text(
                              '${m['display_name']}${m['employee_no'] == null ? '' : ' · ${m['employee_no']}'}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setState(() => _membershipId = v),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: _field(
                    _no,
                    'الرقم',
                    required: true,
                    readOnly: true,
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
            _field(_title, 'عنوان الاتفاقية', required: true),
            Row(
              children: [
                Expanded(
                  child: _dateField(
                    _from,
                    'تاريخ السريان',
                    required: true,
                    validator: (v) => _dateFieldValidator(v),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _dateField(
                    _to,
                    'تاريخ نهاية السريان',
                    validator: (v) =>
                        _dateFieldValidator(v, after: _from.text),
                    earliest: DateTime.tryParse(_from.text),
                  ),
                ),
              ],
            ),
            _field(
              _duties,
              'المهام والمسؤوليات، كل مسؤولية في سطر',
              maxLines: 4,
            ),
            _field(
              _terms,
              'بنود وشروط الاتفاقية',
              required: true,
              minLength: 10,
              maxLines: 18,
            ),
            FilledButton(
              onPressed: _saving ? null : _create,
              child: const Text('حفظ كمسودة'),
            ),
          ],
        ),
    ),
  );
  Widget _field(
    TextEditingController c,
    String label, {
    bool required = false,
    int minLength = 2,
    int maxLines = 1,
    bool readOnly = false,
    TextAlign textAlign = TextAlign.right,
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: TextFormField(
      controller: c,
      maxLines: maxLines,
      readOnly: readOnly,
      textAlign: textAlign,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      validator:
          validator ??
          (s) => required && (s == null || s.trim().length < minLength)
              ? 'أدخل بيانات صحيحة'
              : null,
    ),
  );

  Widget _dateField(
    TextEditingController controller,
    String label, {
    bool required = false,
    DateTime? earliest,
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: TextFormField(
      controller: controller,
      readOnly: true,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 14),
      onTap: () => _pickDate(
        controller,
        earliest: earliest,
      ),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        labelStyle: const TextStyle(fontSize: 12),
        suffixIcon: IconButton(
          tooltip: 'اختيار التاريخ',
          onPressed: () => _pickDate(
            controller,
            earliest: earliest,
          ),
          icon: const Icon(Icons.calendar_month_outlined),
        ),
      ),
      validator: validator ??
          (value) => required && (value == null || value.trim().isEmpty)
              ? 'أدخل التاريخ'
              : null,
    ),
  );

  Widget _agreementCard(Map<String, dynamic> a) {
    final id = a['id'].toString(), status = a['status'].toString();
    final version = a['version'] is Map
        ? Map<String, dynamic>.from(a['version'])
        : null;
    final approval = a['approval'] is Map
        ? Map<String, dynamic>.from(a['approval'])
        : null;
    final own = a['membership_id']?.toString() == _profile?['id']?.toString();
    final terms = version?['terms'] is Map
        ? Map<String, dynamic>.from(version!['terms'])
        : <String, dynamic>{};
    final clauses = terms['clauses'] is List
        ? (terms['clauses'] as List).map((e) => e.toString()).toList()
        : <String>[];
    final duties = version?['responsibilities'] is List
        ? (version!['responsibilities'] as List)
              .map((e) => e.toString())
              .toList()
        : <String>[];
    final note = _notes.putIfAbsent(id, TextEditingController.new);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              a['title']?.toString() ?? 'اتفاقية',
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppColors.navy,
              ),
            ),
            Text(
              'الحالة: ${_status(status)} · رقم الاتفاقية: ${a['agreement_no']} · الإصدار ${a['current_version_no']}',
              textAlign: TextAlign.right,
            ),
            Text(
              'سارية من ${_date(a['effective_from'])}${a['effective_to'] == null ? '' : ' إلى ${_date(a['effective_to'])}'}',
              textAlign: TextAlign.right,
            ),
            if (version != null) ...[
              if (duties.isNotEmpty)
                const Text(
                  'المهام والمسؤوليات',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ...duties.asMap().entries.map(
                (e) => Text(
                  '${e.key + 1}. ${e.value}',
                  textAlign: TextAlign.right,
                ),
              ),
              const Text(
                'بنود وشروط الاتفاقية',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              if (clauses.isEmpty)
                const Text('لا توجد بنود معروضة.')
              else
                ...clauses.asMap().entries.map(
                  (e) => Text(
                    '${e.key + 1}. ${e.value}',
                    textAlign: TextAlign.right,
                  ),
                ),
            ],
            if (approval != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'اعتماد الموظف: ${_status(approval['employee_status']?.toString() ?? 'pending')} · اعتماد المدير: ${_status(approval['manager_status']?.toString() ?? 'pending')}',
                    textAlign: TextAlign.right,
                  ),
                  if (approval['employee_note'] != null)
                    Text(
                      'ملاحظة الموظف: ${approval['employee_note']}',
                      textAlign: TextAlign.right,
                    ),
                  if (approval['manager_note'] != null)
                    Text(
                      'ملاحظة المدير: ${approval['manager_note']}',
                      textAlign: TextAlign.right,
                    ),
                  if (approval['employee_approved_at'] != null)
                    Text(
                      'وقت قرار الموظف: ${_date(approval['employee_approved_at'])}',
                      textAlign: TextAlign.right,
                    ),
                  if (approval['manager_approved_at'] != null)
                    Text(
                      'وقت قرار المدير: ${_date(approval['manager_approved_at'])}',
                      textAlign: TextAlign.right,
                    ),
                ],
              ),
            if (own &&
                status == 'published' &&
                version != null &&
                approval?['employee_status'] == 'pending') ...[
              _field(note, 'ملاحظة اختيارية عند الرفض'),
              FilledButton(
                onPressed: _saving
                    ? null
                    : () => _employeeResponse(
                        version['id'].toString(),
                        'accepted',
                        id,
                      ),
                child: const Text('أوافق على الاتفاقية'),
              ),
              OutlinedButton(
                onPressed: _saving
                    ? null
                    : () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (c) => AlertDialog(
                            title: const Text('رفض الاتفاقية'),
                            content: const Text(
                              'سيتم تسجيل رفضك مع الملاحظة المدخلة. هل تريد المتابعة؟',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(c, false),
                                child: const Text('إلغاء'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(c, true),
                                child: const Text('تأكيد الرفض'),
                              ),
                            ],
                          ),
                        );
                        if (ok == true)
                          await _employeeResponse(
                            version['id'].toString(),
                            'rejected',
                            id,
                          );
                      },
                child: const Text('رفض مع ملاحظة'),
              ),
            ],
            if (_has('employee_agreements.manage') && status == 'draft')
              OutlinedButton(
                onPressed: _saving
                    ? null
                    : () => _action('تم إرسال الاتفاقية للاعتماد.', () async {
                        await _db.rpc(
                          'submit_employee_agreement_for_approval',
                          params: {'p_agreement_id': id},
                        );
                      }),
                child: const Text('إرسال للاعتماد'),
              ),
            if (_has('employee_agreements.publish') &&
                status == 'pending_approval')
              FilledButton(
                onPressed: _saving
                    ? null
                    : () => _action('تم نشر الاتفاقية للموظف.', () async {
                        await _db.rpc(
                          'publish_employee_agreement',
                          params: {'p_agreement_id': id},
                        );
                      }),
                child: const Text('نشر الاتفاقية'),
              ),
            if (_has('employee_agreements.approve') &&
                status == 'published' &&
                approval?['manager_status'] == 'pending') ...[
              _field(note, 'ملاحظة اعتماد المدير (اختياري)'),
              FilledButton(
                onPressed: _saving
                    ? null
                    : () => _managerDecision(id, 'approved'),
                child: const Text('اعتماد المدير'),
              ),
              OutlinedButton(
                onPressed: _saving
                    ? null
                    : () => _managerDecision(id, 'rejected'),
                child: const Text('رفض الاتفاقية'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    for (final c in _notes.values) {
      c.dispose();
    }
    _no.dispose();
    _title.dispose();
    _from.dispose();
    _to.dispose();
    _terms.dispose();
    _duties.dispose();
    super.dispose();
  }
}
