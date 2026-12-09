import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alshaeri_mobile/shared/task_display_text.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/app_shell.dart';
import '../../shared/user_error_messages.dart';

class EmployeeAttachmentLibraryScreen extends StatefulWidget {
  const EmployeeAttachmentLibraryScreen({super.key});

  @override
  State<EmployeeAttachmentLibraryScreen> createState() =>
      _EmployeeAttachmentLibraryScreenState();
}

class _EmployeeAttachmentLibraryScreenState
    extends State<EmployeeAttachmentLibraryScreen> {
  final _db = Supabase.instance.client;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _attachments = const [];
  Map<String, String> _taskTitles = const {};
  List<Map<String, dynamic>> _employees = const [];
  String? _selectedEmployeeId;
  String? _currentUserId;
  bool _canChooseEmployee = false;
  String? _openingAttachmentId;
  final _bytesCache = <String, Uint8List>{};
  final _searchController = TextEditingController();
  String _search = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      if (mounted) setState(() => _search = _searchController.text.trim().toLowerCase());
    });
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final user = _db.auth.currentUser;
      if (user == null) throw Exception('سجّل الدخول مجددًا.');
      _currentUserId = user.id;
      await _loadEmployees(user.id);
      final employeeId = _selectedEmployeeId ?? user.id;
      final taskRows = await _db
          .from('tasks')
          .select('id,title,assigned_to')
          .eq('assigned_to', employeeId)
          .isFilter('deleted_at', null)
          .order('created_at', ascending: false)
          .limit(500);
      final titles = <String, String>{};
      final taskIds = <String>[];
      for (final task in (taskRows as List).whereType<Map>()) {
        final id = '${task['id'] ?? ''}';
        if (id.isEmpty) continue;
        taskIds.add(id);
        titles[id] = taskDisplayText(task['title'], fallback: 'مهمة');
      }
      final attachments = <Map<String, dynamic>>[];
      if (taskIds.isNotEmpty) {
        final rows = await _db
            .from('task_attachments')
            .select('id,task_id,report_id,uploaded_by,file_name,storage_path,mime_type,size_bytes,created_at')
            .inFilter('task_id', taskIds)
            .order('created_at', ascending: false)
            .limit(500);
        attachments.addAll(
          (rows as List)
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row)),
        );
      }
      if (!mounted) return;
      setState(() {
        _attachments = attachments;
        _taskTitles = titles;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'تعذر تحميل مكتبة المرفقات. ${userErrorMessage(error, fallback: 'تحقق من الاتصال والصلاحيات ثم حاول مرة أخرى.')}';
        _loading = false;
      });
    }
  }

  Future<void> _loadEmployees(String userId) async {
    try {
      final raw = await _db.rpc('mobile_my_profile');
      final root = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
      final employee = root['employee'];
      if (employee is! Map) {
        _selectedEmployeeId ??= userId;
        return;
      }
      final profile = Map<String, dynamic>.from(employee);
      final permissions = profile['permissions'] is List
          ? (profile['permissions'] as List).map((value) => '$value').toSet()
          : <String>{};
      final canChoose = permissions.contains('tasks.manage') ||
          permissions.contains('tasks.review') ||
          permissions.contains('reports.read_all');
      final organization = (profile['institutionId'] ??
              profile['institution_id'] ??
              profile['organization_id'])
          ?.toString();
      var employees = <Map<String, dynamic>>[];
      if (canChoose && organization != null && organization.isNotEmpty) {
        final rows = await _db
            .from('organization_memberships')
            .select('user_id,display_name,employee_no')
            .eq('organization_id', organization)
            .eq('is_active', true)
            .order('display_name');
        employees = (rows as List)
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .where((row) => '${row['user_id'] ?? ''}'.isNotEmpty)
            .toList();
      }
      _canChooseEmployee = canChoose && employees.isNotEmpty;
      _employees = employees;
      _selectedEmployeeId ??= userId;
    } catch (_) {
      _canChooseEmployee = false;
      _employees = const [];
      _selectedEmployeeId ??= userId;
    }
  }

  String _employeeName(String id) {
    for (final employee in _employees) {
      if ('${employee['user_id']}' == id) {
        final name = '${employee['display_name'] ?? ''}'.trim();
        if (name.isNotEmpty) return name;
        final number = '${employee['employee_no'] ?? ''}'.trim();
        if (number.isNotEmpty) return number;
      }
    }
    return id == _currentUserId ? 'موظفي' : 'الموظف المحدد';
  }

  List<Map<String, dynamic>> get _visibleAttachments {
    if (_search.isEmpty) return _attachments;
    return _attachments.where((item) {
      final taskId = '${item['task_id'] ?? ''}';
      final fileName = '${item['file_name'] ?? ''}'.toLowerCase();
      final taskTitle = (_taskTitles[taskId] ?? '').toLowerCase();
      return fileName.contains(_search) || taskTitle.contains(_search);
    }).toList();
  }

  String _selectedEmployeeLabel() {
    final id = _selectedEmployeeId ?? _currentUserId ?? '';
    return _canChooseEmployee ? _employeeName(id) : 'مرفقاتي الشخصية';
  }

  String _date(Object? value) {
    final parsed = DateTime.tryParse('${value ?? ''}')?.toLocal();
    if (parsed == null) return 'تاريخ غير محدد';
    return '${parsed.year}/${parsed.month.toString().padLeft(2, '0')}/${parsed.day.toString().padLeft(2, '0')} · ${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
  }

  String _size(Object? value) {
    final bytes = int.tryParse('${value ?? 0}') ?? 0;
    if (bytes < 1024) return '$bytes بايت';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} كيلوبايت';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} ميجابايت';
  }

  bool _isImage(Map<String, dynamic> item) =>
      '${item['mime_type'] ?? ''}'.startsWith('image/');

  bool _isPdf(Map<String, dynamic> item) =>
      '${item['mime_type'] ?? ''}'.toLowerCase() == 'application/pdf' ||
      '${item['file_name'] ?? ''}'.toLowerCase().endsWith('.pdf');

  String _cacheKey(Map<String, dynamic> item) {
    final path = '${item['storage_path'] ?? item['id'] ?? ''}';
    return base64Url.encode(utf8.encode(path)).replaceAll('=', '');
  }

  Future<Uint8List?> _bytes(Map<String, dynamic> item) async {
    final key = _cacheKey(item);
    final memory = _bytesCache[key];
    if (memory != null) return memory;
    try {
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/alshaeri_attachment_$key');
      if (await file.exists()) {
        final cached = await file.readAsBytes();
        if (cached.isNotEmpty) {
          _bytesCache[key] = cached;
          return cached;
        }
      }
      final url = await _db.storage
          .from('task-attachments')
          .createSignedUrl('${item['storage_path']}', 3600);
      final response = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 25));
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final bytes = response.bodyBytes;
      if (bytes.isEmpty) return null;
      _bytesCache[key] = bytes;
      try {
        await file.writeAsBytes(bytes, flush: false);
      } catch (_) {
        // The in-memory cache still keeps the current session fast.
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> _preview(Map<String, dynamic> item) async {
    final attachmentId = '${item['id'] ?? item['storage_path'] ?? ''}';
    if (_openingAttachmentId != null) return;
    if (mounted) setState(() => _openingAttachmentId = attachmentId);
    try {
      final bytes = await _bytes(item);
      if (!mounted) return;
      if (bytes == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر تحميل المرفق للمعاينة.')),
        );
        return;
      }
      final name = '${item['file_name'] ?? 'مرفق'}';
      if (_isImage(item)) {
        final normalized = _normalizeImage(bytes);
        await showDialog<void>(
          context: context,
          useRootNavigator: true,
          builder: (dialogContext) => Dialog.fullscreen(
            child: Scaffold(
              appBar: AppBar(
                title: Text(name),
                leading: IconButton(
                  onPressed: () => Navigator.of(
                    dialogContext,
                    rootNavigator: true,
                  ).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
              body: Center(
                child: InteractiveViewer(
                  child: Image.memory(normalized, fit: BoxFit.contain),
                ),
              ),
            ),
          ),
        );
        return;
      }
      if (_isPdf(item)) {
        await showDialog<void>(
          context: context,
          useRootNavigator: true,
          builder: (dialogContext) => Dialog.fullscreen(
            child: Scaffold(
              appBar: AppBar(
                title: Text(name),
                leading: IconButton(
                  onPressed: () => Navigator.of(
                    dialogContext,
                    rootNavigator: true,
                  ).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
              body: PdfPreview(
                canChangeOrientation: false,
                canChangePageFormat: false,
                allowPrinting: true,
                allowSharing: true,
                pdfFileName: name,
                build: (_) async => bytes,
              ),
            ),
          ),
        );
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('المعاينة الداخلية غير متاحة لهذا النوع من الملفات.')),
      );
    } finally {
      if (mounted && _openingAttachmentId == attachmentId) {
        setState(() => _openingAttachmentId = null);
      }
    }
  }
  Uint8List _normalizeImage(Uint8List bytes) {
    try {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return bytes;
      return Uint8List.fromList(img.encodePng(img.bakeOrientation(decoded)));
    } catch (_) {
      return bytes;
    }
  }

  IconData _icon(Map<String, dynamic> item) {
    if (_isImage(item)) return Icons.image_outlined;
    if (_isPdf(item)) return Icons.picture_as_pdf_outlined;
    return Icons.insert_drive_file_outlined;
  }

  @override
  Widget build(BuildContext context) => AppShell(
        title: 'مكتبة المرفقات',
        subtitle: _canChooseEmployee
            ? 'اختر الموظف لعرض مرفقاته وتقاريره'
            : 'مرفقات تقاريرك محفوظة ومنظمة باسمك',
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('إعادة المحاولة'),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: [
                      if (_canChooseEmployee)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                          child: DropdownButtonFormField<String>(
                            value: _selectedEmployeeId,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'مكتبة الموظف',
                              prefixIcon: Icon(Icons.person_outline),
                              border: OutlineInputBorder(),
                            ),
                            items: [
                              for (final employee in _employees)
                                DropdownMenuItem<String>(
                                  value: '${employee['user_id']}',
                                  child: Text(
                                    _employeeName('${employee['user_id']}'),
                                    textAlign: TextAlign.right,
                                  ),
                                ),
                            ],
                            onChanged: (value) {
                              if (value == null || value == _selectedEmployeeId) return;
                              setState(() => _selectedEmployeeId = value);
                              _load();
                            },
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: Card(
                          margin: EdgeInsets.zero,
                          color: const Color(0xFFEAF3FB),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            child: Row(
                              textDirection: TextDirection.rtl,
                              children: [
                                const CircleAvatar(
                                  backgroundColor: Color(0xFF0A2E63),
                                  child: Icon(Icons.folder_copy_outlined, color: Colors.white),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        _selectedEmployeeLabel(),
                                        textAlign: TextAlign.right,
                                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                                      ),
                                      Text(
                                        '${_attachments.length} مرفق محفوظ',
                                        textAlign: TextAlign.right,
                                        style: TextStyle(color: Colors.blueGrey.shade700, fontSize: 12),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                        child: TextField(
                          controller: _searchController,
                          textDirection: TextDirection.rtl,
                          decoration: InputDecoration(
                            labelText: 'البحث في المرفقات',
                            hintText: 'اسم الملف أو المهمة',
                            prefixIcon: const Icon(Icons.search),
                            suffixIcon: _search.isEmpty
                                ? null
                                : IconButton(
                                    onPressed: _searchController.clear,
                                    icon: const Icon(Icons.clear),
                                  ),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      Expanded(
                        child: RefreshIndicator(
                          onRefresh: _load,
                          child: _visibleAttachments.isEmpty
                        ? ListView(
                            children: [
                              const SizedBox(height: 180),
                              const Icon(Icons.folder_open_outlined, size: 64),
                              const SizedBox(height: 12),
                              Text(
                                _attachments.isEmpty
                                    ? 'لا توجد مرفقات محفوظة لهذا الموظف بعد.'
                                    : 'لا توجد نتائج مطابقة للبحث.',
                                textAlign: TextAlign.center,
                              ),
                            ],
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 30),
                            itemCount: _visibleAttachments.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (context, index) {
                              final item = _visibleAttachments[index];
                              final taskId = '${item['task_id'] ?? ''}';
                              return Card(
                                child: ListTile(
                                  leading: Icon(_icon(item)),
                                  title: Text('${item['file_name'] ?? 'مرفق'}', textAlign: TextAlign.right),
                                  subtitle: Text(
                                    'المهمة: ${_taskTitles[taskId] ?? 'مهمة'}\n${item['report_id'] == null ? 'مرفق تنفيذ' : 'مرفق تقرير'} · ${_date(item['created_at'])} · ${_size(item['size_bytes'])}',
                                    textAlign: TextAlign.right,
                                  ),
                                  isThreeLine: true,
                                  trailing: _openingAttachmentId ==
                                          '${item['id'] ?? item['storage_path'] ?? ''}'
                                      ? const SizedBox(
                                          width: 92,
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              SizedBox(
                                                width: 18,
                                                height: 18,
                                                child: CircularProgressIndicator(strokeWidth: 2),
                                              ),
                                              SizedBox(width: 6),
                                              Flexible(child: Text('جاري الفتح', textAlign: TextAlign.right)),
                                            ],
                                          ),
                                        )
                                      : IconButton(
                                          tooltip: 'معاينة',
                                          onPressed: _openingAttachmentId == null
                                              ? () => _preview(item)
                                              : null,
                                          icon: const Icon(Icons.visibility_outlined),
                                        ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
      );
}
