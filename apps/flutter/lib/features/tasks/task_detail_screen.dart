import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:alshaeri_mobile/shared/task_display_text.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:mime/mime.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme.dart';
import '../../core/offline_attachment_store.dart';
import '../../core/offline_queue.dart';
import '../../core/task_attachment_storage_path.dart';
import '../../shared/app_shell.dart';
import '../../shared/user_error_messages.dart';
import '../../shared/form_widgets.dart';
import '../../shared/report_number_input.dart';
import '../../shared/task_time_format.dart';
import '../../shared/report_pdf_theme.dart';
import 'task_report_display.dart';

class TaskDetailScreen extends StatefulWidget {
  const TaskDetailScreen({super.key, required this.taskId});
  final String taskId;
  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  bool _busy = true, _saving = false;
  bool _canReviewTask = false;
  String? _error;
  Map<String, dynamic>? _task;
  List<Map<String, dynamic>> _fields = [], _steps = [];
  final Map<String, TextEditingController> _inputs = {};
  final Map<String, List<String>> _evidenceIds = {};
  List<Map<String, dynamic>> _forms = [];
  final Map<String, TextEditingController> _formInputs = {};
  final Map<String, Uint8List> _snapshotBytesCache = {};
  RealtimeChannel? _taskChannel;
  String _formInputKey(String snapshot, String field) => '$snapshot:$field';

  String _displayTaskTime(String value) {
    return formatArabicTaskTimeRange(value);
  }

  List<Map<String, String>> _unifiedRows(String value) {
    final rows = <Map<String, String>>[];
    final pattern = RegExp(
      r'^صف الجدول:\s*(.*?)\s*\|\s*(.*?)\s*\|\s*(.*?)\s*$',
      multiLine: true,
    );
    for (final match in pattern.allMatches(value)) {
      rows.add({
        'time': _displayTaskTime(match.group(1)?.trim() ?? 'غير محدد'),
        'task': match.group(2)?.trim() ?? '—',
        'output': match.group(3)?.trim() ?? '—',
      });
    }
    return rows;
  }

  String _taskStatusLabel(Object? value) =>
      const {
        'pending': 'لم تبدأ',
        'new': 'جديدة',
        'received': 'مستلمة',
        'in_progress': 'قيد التنفيذ',
        'on_hold': 'متوقفة مؤقتًا',
        'submitted': 'بانتظار المراجعة',
        'report_submitted': 'التقرير بانتظار المراجعة',
        'completed': 'مكتملة',
        'completed_approved': 'مكتملة ومعتمدة',
        'approved': 'معتمدة',
        'late': 'متأخرة',
        'needs_revision': 'تحتاج إلى تعديل',
        'returned': 'معادة للموظف',
      }['$value'] ??
      'غير محددة';

  bool get _isRolledTaskBlocked {
    final rolloverCount = int.tryParse('${_task?['rollover_count'] ?? 0}') ?? 0;
    return rolloverCount > 0 &&
        ['late', 'on_hold'].contains('${_task?['status']}');
  }

  bool get _usesSnapshotReports => taskHasSnapshotReport(
    _task ?? const <String, dynamic>{},
    hasSnapshotRows: _forms.isNotEmpty,
  );

  String _priorityLabel(Object? value) =>
      const {
        'low': 'منخفضة',
        'normal': 'عادية',
        'high': 'عالية',
        'urgent': 'عاجلة',
      }['$value'] ??
      'عادية';

  String _localDateTime(Object? value) {
    final parsed = DateTime.tryParse('${value ?? ''}');
    if (parsed == null) return 'غير محدد';
    return formatArabicDateTime(parsed.toLocal());
  }

  String _taskTitle() {
    return taskDisplayText(_task?['title'], fallback: 'مهمة');
  }

  String _reportCardTitle(Map<String, dynamic> form) {
    final snapshotTitle = '${form['title'] ?? ''}'.trim();
    if (snapshotTitle.isEmpty) return 'نموذج تقرير';

    final taskTitle = _taskTitle();
    if (taskTitle.isNotEmpty) {
      final normalizedTaskTitle = taskTitle
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final normalizedSnapshotTitle = snapshotTitle
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final reportTitle = normalizedSnapshotTitle
          .replaceFirst(
            RegExp(RegExp.escape(normalizedTaskTitle), caseSensitive: false),
            '',
          )
          .replaceAll(RegExp(r'^[\s·•:：\-–—]+|[\s·•:：\-–—]+$'), '')
          .trim();
      if (reportTitle.isNotEmpty) return reportTitle;
    }
    return snapshotTitle == taskTitle ? 'نموذج تقرير' : snapshotTitle;
  }

  @override
  void initState() {
    super.initState();
    _load();
    _taskChannel =
        Supabase.instance.client
            .channel('task-detail-${widget.taskId}-${identityHashCode(this)}')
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
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'task_report_drafts',
              callback: (_) {
                if (mounted) _load();
              },
            )
          ..subscribe();
  }

  @override
  void dispose() {
    for (final controller in _inputs.values) {
      controller.dispose();
    }
    for (final controller in _formInputs.values) {
      controller.dispose();
    }
    if (_taskChannel != null) {
      Supabase.instance.client.removeChannel(_taskChannel!);
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _busy = true);
    try {
      final db = Supabase.instance.client;
      final rawDetails = await db.rpc(
        'get_visible_task_details',
        params: {'p_task_id': widget.taskId},
      );
      if (rawDetails is! Map || rawDetails['task'] is! Map) {
        throw Exception('task_details_invalid_response');
      }
      final details = Map<String, dynamic>.from(rawDetails);
      _task = Map<String, dynamic>.from(details['task'] as Map);
      try {
        final profile = await db.rpc('mobile_my_profile');
        final employee = profile is Map ? profile['employee'] : null;
        final permissions = employee is Map ? employee['permissions'] : null;
        _canReviewTask =
            permissions is List &&
            permissions
                .map((item) => item.toString())
                .any(
                  (permission) =>
                      permission == 'tasks.review' ||
                      permission == 'tasks.manage',
                );
      } catch (_) {
        _canReviewTask = false;
      }
      List<Map<String, dynamic>> mapList(dynamic value) => value is List
          ? value
                .whereType<Map>()
                .map((row) => Map<String, dynamic>.from(row))
                .toList()
          : <Map<String, dynamic>>[];
      _fields = mapList(details['fields']);
      _steps = mapList(details['steps']);
      _forms = [];
      final snapshots = mapList(details['snapshots']);
      if (taskHasSnapshotReport(
        _task!,
        hasSnapshotRows: snapshots.isNotEmpty,
      )) {
        final reportRows = mapList(details['reports']);
        final draftRows = mapList(details['drafts']);
        // Keep a second client-side guard as defense in depth. A report form
        // must never be rendered unless its immutable snapshot belongs to the
        // task currently open, even if a future query or view changes.
        final taskSnapshots = List<Map<String, dynamic>>.from(snapshots)
            .where((snapshot) => '${snapshot['task_id']}' == widget.taskId)
            .toList();
        _forms = taskSnapshots.map((snapshot) {
          final sid = '${snapshot['id']}';
          final matchingReports = reportRows.where(
            (r) => r['report_form_snapshot_id'] == sid,
          );
          final matchingDrafts = draftRows.where(
            (r) => r['snapshot_id'] == sid,
          );
          final report = matchingReports.isEmpty ? null : matchingReports.first;
          final draft = matchingDrafts.isEmpty ? null : matchingDrafts.first;
          final schema = (snapshot['schema'] is List)
              ? List<Map<String, dynamic>>.from(
                  (snapshot['schema'] as List).map(
                    (f) => Map<String, dynamic>.from(f as Map),
                  ),
                )
              : <Map<String, dynamic>>[];
          final values = Map<String, dynamic>.from(
            (draft?['values'] as Map?) ?? (report?['values'] as Map?) ?? {},
          );
          for (final field in schema) {
            final name = '${field['key'] ?? ''}';
            final initial = values[name];
            final text = initial == null
                ? ''
                : (initial is String &&
                          ![
                            'attachment',
                            'file',
                            'image',
                            'multi_image',
                            'signature',
                          ].contains('${field['type']}')
                      ? initial
                      : jsonEncode(initial));
            final inputKey = _formInputKey(sid, name);
            if (_formInputs.containsKey(inputKey)) {
              _formInputs[inputKey]!.text = text;
            } else {
              _formInputs[inputKey] = TextEditingController(text: text);
            }
          }
          return {
            ...snapshot,
            'schema': schema,
            'report_id': report?['id'],
            'status': report?['status'],
            'submitted_at':
                report?['submitted_at'] ??
                report?['report_date'] ??
                draft?['updated_at'] ??
                snapshot['created_at'],
            'values': report?['values'],
            'review_note': report?['review_note'],
          };
        }).toList();
      }
      for (final field in _fields) {
        _inputs.putIfAbsent('${field['field_key']}', TextEditingController.new);
      }
      // Opening telemetry must never hide an otherwise readable task.
      try {
        await db.rpc(
          'mobile_mark_task_opened',
          params: {'p_task_id': widget.taskId},
        );
      } catch (_) {
        // The task details are already loaded; status telemetry can retry on
        // the next open without blocking the employee.
      }
      _error = null;
    } catch (error) {
      _error =
          'تعذر تحميل تفاصيل المهمة. ${userErrorMessage(error, fallback: 'تحقق من صلاحيات الحساب والاتصال ثم حاول مرة أخرى.')}';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _status(String status) async {
    setState(() => _saving = true);
    try {
      try {
        await Supabase.instance.client.rpc(
          'mobile_record_task_update',
          params: {
            'p_task_id': widget.taskId,
            'p_status': status,
            'p_note': null,
          },
        );
        await _load();
        if (mounted)
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('تم تحديث حالة المهمة')));
      } catch (error) {
        if (!await OfflineQueue.isNetworkError(error)) rethrow;
        await OfflineQueue.enqueue(OfflineQueueKind.status, {
          'taskId': widget.taskId,
          'status': status,
          'note': null,
          'idempotencyKey':
              'status:$status:${DateTime.now().microsecondsSinceEpoch}',
        });
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('تم حفظ الطلب؛ بانتظار المزامنة عند عودة الاتصال'),
            ),
          );
      }
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _operationError(
                error,
                'تعذر تحديث المهمة. تحقق من حالة المهمة أو صلاحيات الحساب.',
              ),
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _submitReport() async {
    final missing = _fields.where(
      (field) =>
          field['is_required'] == true &&
          (_inputs['${field['field_key']}']?.text.trim().isEmpty ?? true),
    );
    if (missing.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'أكمل الحقول المطلوبة: ${missing.map((e) => e['label']).join('، ')}',
          ),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      var values = <String, dynamic>{
        for (final field in _fields)
          '${field['field_key']}': _convert(
            _inputs['${field['field_key']}']?.text ?? '',
            '${field['field_type']}',
          ),
      };
      final idempotencyKey =
          'flutter:${widget.taskId}:${DateTime.now().microsecondsSinceEpoch}';
      try {
        values = await OfflineQueue.resolvePendingAttachments(
          values,
          widget.taskId,
        );
        await Supabase.instance.client.rpc(
          'mobile_submit_task_report',
          params: {
            'p_task_id': widget.taskId,
            'p_values': values,
            'p_idempotency_key': idempotencyKey,
          },
        );
        await _load();
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم إرسال التقرير للمراجعة')),
          );
      } catch (error) {
        if (!await OfflineQueue.isNetworkError(error)) rethrow;
        await OfflineQueue.enqueue(OfflineQueueKind.report, {
          'taskId': widget.taskId,
          'values': values,
          'idempotencyKey': idempotencyKey,
        });
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'تم حفظ التقرير؛ بانتظار المزامنة عند عودة الاتصال',
              ),
            ),
          );
      }
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _operationError(
                error,
                'تعذر إرسال التقرير. ابدأ تنفيذ المهمة أولاً ثم راجع الحقول المطلوبة أو الاتصال.',
              ),
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _submitTaskForReview() async {
    // The administration's report_required flag decides whether a report is
    // needed. Optional-report tasks go through the secured status RPC directly.
    if (_task?['report_required'] != true) {
      await _status('submitted');
      return;
    }
    if (_usesSnapshotReports && _forms.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'نموذج التقرير الموحد غير متاح لهذه المهمة. تواصل مع الإدارة لإعادة إرفاق النموذج قبل الإرسال.',
            ),
          ),
        );
      }
      return;
    }
    if (_forms.isNotEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('أكمل إرسال نماذج التقرير أولًا')),
        );
      }
      return;
    }
    await _submitReport();
  }

  Future<void> _reviewTask(String decision) async {
    if (!_canReviewTask || _saving || _task == null) return;
    final isReturn = decision == 'returned' || decision == 'rejected';
    final noteController = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(isReturn ? 'إعادة المهمة للموظف' : 'اعتماد المهمة'),
          content: TextField(
            controller: noteController,
            maxLines: 3,
            textAlign: TextAlign.right,
            decoration: InputDecoration(
              labelText: isReturn ? 'سبب الإعادة' : 'ملاحظة الإدارة (اختياري)',
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () {
                final value = noteController.text.trim();
                if (isReturn && value.isEmpty) return;
                Navigator.pop(dialogContext, value);
              },
              child: Text(isReturn ? 'تأكيد الإعادة' : 'تأكيد الاعتماد'),
            ),
          ],
        ),
      ),
    );
    noteController.dispose();
    if (note == null || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (_usesSnapshotReports) {
        final submittedForm = _forms.where(
          (form) =>
              form['status'] == 'submitted' &&
              '${form['report_id'] ?? ''}'.isNotEmpty,
        );
        if (submittedForm.isEmpty) {
          throw Exception('لا يوجد تقرير مرسل للمراجعة لهذه المهمة.');
        }
        await Supabase.instance.client.rpc(
          'mobile_review_task_form_report',
          params: {
            'p_report_id': submittedForm.first['report_id'],
            'p_decision': isReturn ? 'returned' : 'approved',
            'p_note': note.trim().isEmpty ? null : note.trim(),
          },
        );
      } else {
        await Supabase.instance.client.rpc(
          'mobile_review_task',
          params: {
            'p_task_id': widget.taskId,
            'p_decision': isReturn ? 'rejected' : 'approved',
            'p_note': note.trim().isEmpty ? null : note.trim(),
          },
        );
      }
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isReturn ? 'تمت إعادة المهمة للموظف.' : 'تم اعتماد المهمة بنجاح.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'تعذر تنفيذ الاعتماد: ${_operationError(error, 'تحقق من الصلاحية وحالة المهمة.')}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Object? _convert(String value, String type) {
    if (value.isEmpty) return null;
    if ({
      'integer',
      'number',
      'decimal',
      'percentage',
      'quantity',
      'money',
      'progress',
    }.contains(type)) {
      return parseReportNumberInput(value);
    }
    if (type == 'boolean') return value == 'true';
    return value;
  }

  DateTime? _parseFlexibleDate(String value) {
    final normalized = value
        .replaceAll('٠', '0')
        .replaceAll('١', '1')
        .replaceAll('٢', '2')
        .replaceAll('٣', '3')
        .replaceAll('٤', '4')
        .replaceAll('٥', '5')
        .replaceAll('٦', '6')
        .replaceAll('٧', '7')
        .replaceAll('٨', '8')
        .replaceAll('٩', '9')
        .trim();
    final parsed = DateTime.tryParse(normalized);
    if (parsed != null) return parsed;
    final match = RegExp(
      r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})(?:\s*[·T ]\s*(\d{1,2}):?(\d{2})?)?',
    ).firstMatch(normalized);
    if (match == null) return null;
    return DateTime.tryParse(
      '${match.group(3)}-${match.group(2)!.padLeft(2, '0')}-${match.group(1)!.padLeft(2, '0')}'
      '${match.group(4) == null ? '' : 'T${match.group(4)!.padLeft(2, '0')}:${(match.group(5) ?? '00').padLeft(2, '0')}'}',
    );
  }

  String? _canonicalDateValue(String value, String type) {
    final parsed = _parseFlexibleDate(value);
    if (parsed == null) return null;
    if (type == 'date') {
      final local = parsed.toLocal();
      return '${local.year.toString().padLeft(4, '0')}-'
          '${local.month.toString().padLeft(2, '0')}-'
          '${local.day.toString().padLeft(2, '0')}';
    }
    return parsed.toUtc().toIso8601String();
  }

  String _automaticDateLabel(String value, String type) {
    final parsed = _parseFlexibleDate(value);
    if (parsed == null) return value;
    final local = parsed.toLocal();
    final date =
        '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}';
    return type == 'date' ? date : '$date · ${formatArabicTime(local)}';
  }

  String _snapshotDisplayValue(Map<String, dynamic> field, Object? value) {
    final type = '${field['type'] ?? ''}';
    if (value == null || '$value'.trim().isEmpty) return '—';
    if (type == 'date' || type == 'datetime') {
      return _automaticDateLabel('$value', type);
    }
    if (['attachment', 'file', 'image', 'multi_image'].contains(type)) {
      return reportPdfAttachmentText(value);
    }
    if (type == 'signature') {
      Map<String, dynamic> signature = {};
      if (value is Map) {
        signature = _obj(value);
      } else {
        try {
          signature = _obj(jsonDecode('$value'));
        } catch (_) {}
      }
      final strokes = signature['strokes'] is List
          ? (signature['strokes'] as List).whereType<String>().length
          : 0;
      final hasAttachment = '${signature['signature_attachment_id'] ?? ''}'
          .trim()
          .isNotEmpty;
      final signedAt = '${signature['signed_at'] ?? ''}'.trim();
      if (strokes == 0 && !hasAttachment && signedAt.isEmpty) {
        return 'لم يتم التوقيع';
      }
      final signedLabel = signedAt.isEmpty
          ? 'تم التوقيع'
          : 'تم التوقيع · ${_localDateTime(signedAt)}';
      return signature['acknowledged'] == true
          ? '$signedLabel · تمت الموافقة'
          : signedLabel;
    }
    return formatEmployeeReportFieldValue(field, value);
  }

  Future<String?> _snapshotAttachmentPath(Map<String, dynamic> item) async {
    var path =
        '${item['storagePath'] ?? item['storage_path'] ?? item['path'] ?? ''}'
            .trim();
    final attachmentId = '${item['id'] ?? item['attachment_id'] ?? ''}'.trim();
    if (path.isEmpty && attachmentId.isNotEmpty) {
      try {
        final row = await Supabase.instance.client
            .from('task_attachments')
            .select('storage_path, file_name, mime_type')
            .eq('id', attachmentId)
            .limit(1)
            .maybeSingle();
        path = '${row?['storage_path'] ?? ''}'.trim();
      } catch (_) {}
    }
    if (path.isEmpty) return null;
    path = path.replaceFirst(RegExp(r'^/+'), '');
    if (path.startsWith('task-attachments/')) {
      path = path.substring('task-attachments/'.length);
    }
    return path.isEmpty ? null : path;
  }

  Future<String?> _snapshotAttachmentUrl(Map<String, dynamic> item) async {
    final direct = '${item['url'] ?? item['publicUrl'] ?? ''}'.trim();
    if (direct.startsWith('http://') || direct.startsWith('https://')) {
      return direct;
    }
    final path = await _snapshotAttachmentPath(item);
    if (path == null) return null;
    try {
      return await Supabase.instance.client.storage
          .from('task-attachments')
          .createSignedUrl(path, 3600);
    } catch (_) {
      return null;
    }
  }

  bool _snapshotAttachmentIsImage(Map<String, dynamic> item) {
    final mime = '${item['mimeType'] ?? item['mime_type'] ?? ''}'.toLowerCase();
    if (mime.startsWith('image/')) return true;
    final name = '${item['name'] ?? item['path'] ?? ''}'.toLowerCase();
    return RegExp(r'\.(png|jpe?g|webp|gif|bmp)$').hasMatch(name);
  }

  bool _snapshotAttachmentIsPdf(Map<String, dynamic> item) {
    final mime = '${item['mimeType'] ?? item['mime_type'] ?? ''}'.toLowerCase();
    if (mime == 'application/pdf') return true;
    final name = '${item['name'] ?? item['path'] ?? ''}'.toLowerCase();
    return name.endsWith('.pdf');
  }

  Uint8List _normalizeSnapshotImage(Uint8List bytes) {
    try {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return bytes;
      final oriented = img.bakeOrientation(decoded);
      // صور هذا المسار تصل من المصدر معكوسة أفقيًا، لذلك نعكسها بعد
      // تطبيق اتجاه EXIF حتى تظهر الكتابة العربية والواجهة بشكل صحيح.
      return Uint8List.fromList(img.encodePng(img.flipHorizontal(oriented)));
    } catch (_) {
      return bytes;
    }
  }

  String _snapshotAttachmentCacheKey(Map<String, dynamic> item, String url) {
    final id = '${item['id'] ?? item['attachment_id'] ?? ''}'.trim();
    return id.isEmpty ? url : id;
  }

  Future<Uint8List?> _snapshotBytes(
    Map<String, dynamic> item,
    String url,
  ) async {
    final key = _snapshotAttachmentCacheKey(item, url);
    final cached = _snapshotBytesCache[key];
    if (cached != null) return cached;
    try {
      final path = await _snapshotAttachmentPath(item);
      if (path != null) {
        try {
          final bytes = await Supabase.instance.client.storage
              .from('task-attachments')
              .download(path)
              .timeout(const Duration(seconds: 30));
          _snapshotBytesCache[key] = bytes;
          return bytes;
        } catch (_) {
          // Fall back to the signed URL for older storage policies/sessions.
        }
      }
      final response = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      _snapshotBytesCache[key] = response.bodyBytes;
      return response.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _snapshotImageBytes(
    Map<String, dynamic> item,
    String url,
  ) async {
    final bytes = await _snapshotBytes(item, url);
    return bytes == null ? null : _normalizeSnapshotImage(bytes);
  }

  Future<void> _openSnapshotAttachment(
    Map<String, dynamic> item,
    String url,
  ) async {
    try {
      final bytes = await _snapshotBytes(item, url);
      if (bytes == null) throw Exception('attachment_download_failed');
      if (!mounted) return;
      final name = '${item['name'] ?? 'المرفق'}'.trim();
      if (_snapshotAttachmentIsImage(item)) {
        final displayBytes = _normalizeSnapshotImage(bytes);
        await showDialog<void>(
          context: context,
          builder: (_) => Dialog.fullscreen(
            child: Scaffold(
              appBar: AppBar(
                title: Text(name.isEmpty ? 'معاينة الصورة' : name),
                leading: IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ),
              body: Center(
                child: InteractiveViewer(
                  minScale: 0.5,
                  maxScale: 5,
                  child: Image.memory(
                    displayBytes,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) =>
                        const Text('تعذر عرض الصورة.'),
                  ),
                ),
              ),
            ),
          ),
        );
        return;
      }
      if (_snapshotAttachmentIsPdf(item)) {
        await showDialog<void>(
          context: context,
          builder: (_) => Dialog.fullscreen(
            child: Scaffold(
              appBar: AppBar(
                title: Text(name.isEmpty ? 'معاينة PDF' : name),
                leading: IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ),
              body: PdfPreview(
                canChangeOrientation: false,
                canChangePageFormat: false,
                allowPrinting: true,
                allowSharing: true,
                pdfFileName: name.isEmpty ? 'attachment.pdf' : name,
                build: (_) async => bytes,
              ),
            ),
          ),
        );
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('معاينة المرفق'),
          content: Text(
            name.isEmpty
                ? 'هذا النوع من الملفات لا يدعم المعاينة الداخلية حاليًا.'
                : 'لا تتوفر معاينة داخلية لهذا النوع من الملفات:\n$name',
            textAlign: TextAlign.right,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إغلاق'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر تحميل المرفق للمعاينة داخل التطبيق.'),
        ),
      );
    }
  }

  Widget _snapshotAttachmentPreview(Object? raw) {
    final items = reportPdfAttachmentItems(raw);
    if (items.isEmpty) return const Text('لا يوجد', textAlign: TextAlign.right);
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final item in items)
          FutureBuilder<String?>(
            future: _snapshotAttachmentUrl(item),
            builder: (context, snapshot) {
              final url = snapshot.data;
              final name = '${item['name'] ?? ''}'.trim();
              if (snapshot.connectionState != ConnectionState.done) {
                return const SizedBox(
                  width: 34,
                  height: 34,
                  child: Padding(
                    padding: EdgeInsets.all(7),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                );
              }
              if (url == null || url.isEmpty) {
                return Chip(
                  avatar: const Icon(Icons.attach_file, size: 18),
                  label: Text(name.isEmpty ? 'مرفق' : name),
                );
              }
              if (_snapshotAttachmentIsImage(item)) {
                return InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _openSnapshotAttachment(item, url),
                  child: Tooltip(
                    message: name.isEmpty ? 'عرض الصورة' : name,
                    child: FutureBuilder<Uint8List?>(
                      future: _snapshotImageBytes(item, url),
                      builder: (context, imageSnapshot) {
                        final imageBytes = imageSnapshot.data;
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: imageBytes == null
                              ? const SizedBox(
                                  width: 76,
                                  height: 62,
                                  child: Icon(Icons.broken_image_outlined),
                                )
                              : Image.memory(
                                  imageBytes,
                                  width: 76,
                                  height: 62,
                                  fit: BoxFit.cover,
                                ),
                        );
                      },
                    ),
                  ),
                );
              }
              return OutlinedButton.icon(
                onPressed: () => _openSnapshotAttachment(item, url),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(name.isEmpty ? 'فتح المرفق' : name),
              );
            },
          ),
      ],
    );
  }

  String _operationError(Object error, String fallback) {
    return userErrorMessage(error, fallback: fallback);
  }

  Object? _snapshotValue(Map<String, dynamic> field, String snapshotId) {
    final key = '${field['key'] ?? ''}';
    final raw = _formInputs[_formInputKey(snapshotId, key)]?.text.trim() ?? '';
    final type = '${field['type'] ?? ''}';
    if (type == 'calculated') return _calculatedValue(field, snapshotId);
    if (raw.isEmpty) return null;
    if (type == 'date' || type == 'datetime') {
      return _canonicalDateValue(raw, type) ?? raw;
    }
    if ([
      'table',
      'multiselect',
      'date_range',
      'attachment',
      'file',
      'image',
      'multi_image',
      'signature',
    ].contains(type)) {
      try {
        final decoded = jsonDecode(raw);
        if (type == 'table' && decoded is List) {
          final columns = _cols(field);
          return decoded.map((entry) {
            if (entry is! Map) return entry;
            final row = Map<String, dynamic>.from(entry);
            for (final column in columns) {
              final key = '${column['key']}';
              if ({
                    'number',
                    'integer',
                    'decimal',
                    'percentage',
                    'quantity',
                    'money',
                  }.contains(column['type']) &&
                  row[key] is String) {
                row[key] = parseReportNumberInput(row[key] as String);
              }
            }
            return row;
          }).toList();
        }
        return decoded;
      } catch (_) {
        return null;
      }
    }
    if ([
      'integer',
      'number',
      'decimal',
      'percentage',
      'quantity',
      'money',
      'progress',
      'calculated',
    ].contains(type))
      return parseReportNumberInput(raw);
    if (type == 'boolean' || type == 'checkbox')
      return raw == 'true'
          ? true
          : raw == 'false'
          ? false
          : null;
    return raw;
  }

  num? _calculatedValue(Map<String, dynamic> field, String snapshotId) {
    final formula = '${_obj(field['config'])['formula'] ?? ''}';
    try {
      final sum = RegExp(r'^sum_rows\(([a-z][a-z0-9_]*)\.([a-z][a-z0-9_]*)\)$')
          .firstMatch(formula);
      if (sum != null) {
        final rows = _rows(
          _formInputs[_formInputKey(snapshotId, sum.group(1)!)]?.text ?? '[]',
        );
        return rows.fold<num>(
          0,
          (total, row) =>
              total + (num.tryParse('${row[sum.group(2)] ?? ''}') ?? 0),
        );
      }
      var expression = formula;
      for (final match in RegExp(
        r'\{([a-z][a-z0-9_]*)\}',
      ).allMatches(formula)) {
        final value = num.tryParse(
          _formInputs[_formInputKey(snapshotId, match.group(1)!)]?.text ?? '',
        );
        if (value == null) return null;
        expression = expression.replaceAll(match.group(0)!, '$value');
      }
      return _arithmetic(expression);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _obj(dynamic v) =>
      v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
  List<Map<String, dynamic>> _rows(String raw) {
    try {
      final v = jsonDecode(raw);
      return v is List
          ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : [];
    } catch (_) {
      return [];
    }
  }

  List<Map<String, dynamic>> _cols(Map<String, dynamic> f) {
    final raw = _obj(f['config'])['columns'];
    if (raw is! List) return [];
    return raw.asMap().entries.map((e) {
      if (e.value is String)
        return {
          'key': e.value,
          'label': e.value,
          'type': 'short_text',
          'required': false,
        };
      final c = _obj(e.value);
      return {
        'key': '${c['key'] ?? 'column_${e.key + 1}'}',
        'label': '${c['label'] ?? c['name'] ?? c['key'] ?? 'عمود'}',
        'type': '${c['type'] ?? c['field_type'] ?? 'short_text'}',
        'required': c['required'] == true || c['is_required'] == true,
        'options': c['options'] is List ? c['options'] : <dynamic>[],
      };
    }).toList();
  }

  String? _validateSnapshot(Map<String, dynamic> f, String sid) {
    final v = _snapshotValue(f, sid),
        type = '${f['type']}',
        label = '${f['label'] ?? f['key']}';
    if (v == null) {
      final raw =
          _formInputs[_formInputKey(sid, '${f['key']}')]?.text.trim() ?? '';
      return raw.isNotEmpty
          ? 'تحقق من صيغة الحقل «$label».'
          : (f['required'] == true ? 'أكمل الحقل «$label».' : null);
    }
    if (type == 'signature') {
      final sig = _obj(v),
          strokes = sig['strokes'],
          consent = '${_obj(f['config'])['consent_text'] ?? ''}'.trim();
      if (strokes is! List ||
          ((f['required'] == true || consent.isNotEmpty) && strokes.isEmpty) ||
          strokes.length > 200 ||
          strokes.any(
            (x) =>
                x is! String ||
                x.length > 15000 ||
                !RegExp(r'^[ML0-9 .+\-]+$').hasMatch(x),
          ) ||
          strokes.fold<int>(0, (n, x) => n + (x is String ? x.length : 0)) >
              200000)
        return 'التوقيع في «$label» غير صالح.';
      if (consent.isNotEmpty && sig['acknowledged'] != true)
        return 'يرجى الموافقة على «$label».';
    }
    if (['attachment', 'file', 'image', 'multi_image'].contains(type)) {
      if (v is! List ||
          v.length > 20 ||
          v.any(
            (x) => x is! Map || x['path'] is! String || x['id'] is! String,
          ) ||
          (type == 'image' && v.length > 1))
        return 'المرفقات في «$label» غير صالحة.';
    }
    if ([
          'integer',
          'number',
          'decimal',
          'percentage',
          'quantity',
          'money',
          'progress',
        ].contains(type) &&
        (v is! num || !v.isFinite || (type == 'integer' && v % 1 != 0)))
      return 'أدخل رقمًا صالحًا في «$label». ${type == 'integer' ? 'يجب أن يكون عددًا صحيحًا.' : ''}';
    final allowedOptions = employeeReportChoiceOptions(f)
        .map((option) => option['value'])
        .toSet();
    if (type == 'select' && !allowedOptions.contains('$v'))
      return 'اختر قيمة متاحة في «$label».';
    if (type == 'multiselect' &&
        (v is! List ||
            (f['required'] == true && v.isEmpty) ||
            v.any((x) => !allowedOptions.contains('$x'))))
      return 'تحقق من الاختيارات في «$label».';
    if ((type == 'boolean' || type == 'checkbox') && v is! bool)
      return 'اختر نعم أو لا في «$label».';
    if ((type == 'date' || type == 'datetime') &&
        (v is! String || _parseFlexibleDate(v) == null))
      return 'أدخل تاريخًا صالحًا في «$label».';
    if (type == 'date_range') {
      final r = _obj(v);
      final a = DateTime.tryParse('${r['from'] ?? ''}'),
          b = DateTime.tryParse('${r['to'] ?? ''}');
      if (a == null || b == null)
        return 'حدد تاريخ البداية والنهاية في «$label».';
      if (a.isAfter(b))
        return 'تاريخ البداية يجب ألا يتجاوز النهاية في «$label».';
    }
    if (type == 'table') {
      if (v is! List) return 'بيانات الجدول «$label» غير صالحة.';
      final cfg = _obj(f['config']);
      final min = int.tryParse('${cfg['min_rows'] ?? 0}') ?? 0,
          max = int.tryParse('${cfg['max_rows'] ?? 0}') ?? 0;
      if (v.length < min) return 'أضف $min صفوفًا على الأقل إلى «$label».';
      if (max > 0 && v.length > max)
        return 'الحد الأقصى لجدول «$label» هو $max صفًا.';
      final cols = _cols(f);
      for (var i = 0; i < v.length; i++) {
        final row = _obj(v[i]);
        for (final c in cols) {
          final cell = row['${c['key']}'],
              str = '${cell ?? ''}'.trim(),
              ct = '${c['type']}';
          if (str.isEmpty && c['required'] == true)
            return 'أكمل «${c['label']}» في الصف ${i + 1}.';
          if (str.isEmpty) continue;
          if ([
                'integer',
                'number',
                'decimal',
                'percentage',
                'quantity',
                'money',
              ].contains(ct) &&
              parseReportNumberInput(str) == null)
            return 'أدخل رقمًا صالحًا في «${c['label']}» بالصف ${i + 1}.';
          if (ct == 'select' && !(c['options'] as List).contains(str))
            return 'اختر خيارًا صالحًا في «${c['label']}» بالصف ${i + 1}.';
          if (ct == 'boolean' &&
              cell != true &&
              cell != false &&
              cell != 'true' &&
              cell != 'false')
            return 'اختر نعم أو لا في «${c['label']}» بالصف ${i + 1}.';
        }
      }
    }
    return null;
  }

  double? _arithmetic(String src) {
    final s = src.replaceAll(' ', '');
    if (!RegExp(r'^[0-9.+*/()\-]+$').hasMatch(s)) throw const FormatException();
    final t = RegExp(r'\d+(?:\.\d+)?|[()+*/-]')
        .allMatches(s)
        .map((m) => m.group(0)!)
        .toList();
    var i = 0;
    late double Function() expr;
    double primary() {
      if (i >= t.length) throw const FormatException();
      final x = t[i++];
      if (x == '-') return -primary();
      if (x == '+') return primary();
      if (x == '(') {
        final n = expr();
        if (i >= t.length || t[i++] != ')') throw const FormatException();
        return n;
      }
      return double.parse(x);
    }

    double term() {
      var n = primary();
      while (i < t.length && (t[i] == '*' || t[i] == '/')) {
        final o = t[i++], r = primary();
        if (o == '/' && r == 0) throw const FormatException();
        n = o == '*' ? n * r : n / r;
      }
      return n;
    }

    double expression() {
      var n = term();
      while (i < t.length && (t[i] == '+' || t[i] == '-')) {
        final o = t[i++], r = term();
        n = o == '+' ? n + r : n - r;
      }
      return n;
    }

    expr = expression;
    final n = expr();
    if (i != t.length || !n.isFinite) throw const FormatException();
    return n;
  }

  Widget _tableField(Map<String, dynamic> f, String sid, String title) {
    final ctl = _formInputs[_formInputKey(sid, '${f['key']}')]!,
        cols = _cols(f),
        cfg = _obj(f['config']),
        rows = _rows(ctl.text);
    final max = int.tryParse('${cfg['max_rows'] ?? 0}') ?? 0,
        min = int.tryParse('${cfg['min_rows'] ?? 0}') ?? 0;
    void save(List<Map<String, dynamic>> r) {
      ctl.text = jsonEncode(r);
      setState(() {});
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, textAlign: TextAlign.right),
        for (var i = 0; i < rows.length; i++)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('صف ${i + 1}'),
                      IconButton(
                        onPressed: _saving || rows.length <= min
                            ? null
                            : () {
                                FocusManager.instance.primaryFocus?.unfocus();
                                final n = [...rows]..removeAt(i);
                                save(n);
                              },
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                  for (final c in cols)
                    _tableCell(c, rows[i]['${c['key']}'], (v) {
                      final n = [...rows];
                      n[i] = {...n[i], '${c['key']}': v};
                      save(n);
                    }, key: ValueKey('${sid}_${f['key']}_${i}_${c['key']}')),
                ],
              ),
            ),
          ),
        if (cols.any(
              (c) => [
                'integer',
                'decimal',
                'quantity',
                'money',
              ].contains(c['type']),
            ) &&
            rows.isNotEmpty)
          for (final c in cols.where(
            (c) =>
                ['integer', 'decimal', 'quantity', 'money'].contains(c['type']),
          ))
            Text(
              'إجمالي ${c['label']}: ${rows.fold<double>(0, (a, r) => a + (num.tryParse('${r[c['key']] ?? ''}') ?? 0))}',
              textAlign: TextAlign.right,
            ),
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(
            onPressed: _saving || (max > 0 && rows.length >= max)
                ? null
                : () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    save([
                      ...rows,
                      {
                        for (final c in cols)
                          '${c['key']}': c['type'] == 'boolean' ? null : '',
                      },
                    ]);
                  },
            icon: const Icon(Icons.add),
            label: Text(
              max > 0 && rows.length >= max ? 'بلغت الحد الأعلى' : 'إضافة صف',
            ),
          ),
        ),
      ],
    );
  }

  Widget _tableCell(
    Map<String, dynamic> c,
    dynamic value,
    ValueChanged<dynamic> onChange, {
    Key? key,
  }) {
    final type = '${c['type']}',
        label = '${c['label']}${c['required'] == true ? ' *' : ''}';
    if (type == 'select')
      return DropdownButtonFormField<String>(
        value:
            (c['options'] as List).map((e) => '$e').contains(value?.toString())
            ? value.toString()
            : null,
        decoration: InputDecoration(labelText: label),
        items: (c['options'] as List)
            .map((e) => DropdownMenuItem(value: '$e', child: Text('$e')))
            .toList(),
        onChanged: onChange,
      );
    if (type == 'boolean')
      return CheckboxListTile(
        tristate: true,
        value: value == true || value == 'true'
            ? true
            : value == false || value == 'false'
            ? false
            : null,
        title: Text(label),
        controlAffinity: ListTileControlAffinity.leading,
        onChanged: onChange,
      );
    return TextFormField(
      key: key,
      initialValue: '${value ?? ''}',
      maxLines: type == 'long_text' ? 3 : 1,
      inputFormatters:
          [
            'integer',
            'number',
            'decimal',
            'percentage',
            'quantity',
            'money',
          ].contains(type)
          ? [reportNumberInputFormatter]
          : null,
      keyboardType: TextInputType.text,
      decoration: InputDecoration(labelText: label),
      textInputAction: type == 'long_text'
          ? TextInputAction.newline
          : TextInputAction.next,
      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      onChanged: onChange,
    );
  }

  Future<void> _saveSnapshotDraft(
    String snapshotId,
    List<Map<String, dynamic>> schema,
  ) async {
    var values = <String, dynamic>{};
    for (final field in schema) {
      final value = _snapshotValue(field, snapshotId);
      if (value != null) values['${field['key']}'] = value;
    }
    setState(() => _saving = true);
    try {
      values = await OfflineQueue.resolvePendingAttachments(
        values,
        widget.taskId,
      );
      await Supabase.instance.client.rpc(
        'save_task_report_draft',
        params: {
          'p_task_id': widget.taskId,
          'p_snapshot_id': snapshotId,
          'p_values': values,
        },
      );
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('تم حفظ مسودة النموذج')));
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر حفظ المسودة. تحقق من الاتصال.')),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _submitSnapshot(
    String snapshotId,
    List<Map<String, dynamic>> schema,
  ) async {
    for (final f in schema) {
      final issue = _validateSnapshot(f, snapshotId);
      if (issue != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(issue)));
        return;
      }
    }
    var values = <String, dynamic>{};
    for (final field in schema) {
      final value = _snapshotValue(field, snapshotId);
      if (value != null) values['${field['key']}'] = value;
    }
    setState(() => _saving = true);
    final idempotencyKey =
        'report:$snapshotId:${widget.taskId}:${DateTime.now().millisecondsSinceEpoch}';
    try {
      try {
        values = await OfflineQueue.resolvePendingAttachments(
          values,
          widget.taskId,
        );
        await Supabase.instance.client.rpc(
          'mobile_submit_task_report_form',
          params: {
            'p_task_id': widget.taskId,
            'p_snapshot_id': snapshotId,
            'p_values': values,
            'p_idempotency_key': idempotencyKey,
          },
        );
        final currentForm = _forms.firstWhere(
          (form) => '${form['id']}' == snapshotId,
          orElse: () => <String, dynamic>{'title': 'نموذج تقرير'},
        );
        await _shareSnapshotPdf(
          title: _taskTitle(),
          reportTitle: '${currentForm['title'] ?? 'نموذج تقرير'}',
          schema: schema,
          values: values,
          status: 'مرسل للمراجعة',
          dateValue: '${currentForm['submitted_at'] ?? ''}',
        );
        await _load();
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم إرسال النموذج للمراجعة')),
          );
      } catch (error) {
        if (!await OfflineQueue.isNetworkError(error)) rethrow;
        await OfflineQueue.enqueue(OfflineQueueKind.report, {
          'taskId': widget.taskId,
          'snapshotId': snapshotId,
          'values': values,
          'idempotencyKey': idempotencyKey,
        });
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'تم حفظ النموذج؛ بانتظار المزامنة عند عودة الاتصال',
              ),
            ),
          );
      }
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _operationError(
                error,
                'تعذر إرسال النموذج. ابدأ تنفيذ المهمة أولاً ثم راجع الحقول المطلوبة أو الاتصال.',
              ),
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _pdfValue(dynamic value) {
    if (value == null || '$value'.trim().isEmpty) return 'لا يوجد';
    if (value is bool) return value ? 'نعم' : 'لا';
    if (reportPdfIsAttachment(value)) {
      return reportPdfAttachmentText(value);
    }
    if (value is String) {
      final parsedDate = DateTime.tryParse(value.trim());
      if (parsedDate != null) {
        return formatArabicDateTime(parsedDate.toLocal());
      }
      return value;
    }
    if (value is List) return value.map(_pdfValue).join('، ');
    if (value is Map) {
      return value.entries
          .map((entry) => '${entry.key}: ${_pdfValue(entry.value)}')
          .join('، ');
    }
    return '$value';
  }

  String _taskPdfFileName(String title) {
    var fileTitle = reportPdfSafeText(title)
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ');
    fileTitle = fileTitle.replaceAll(RegExp(r'\s+'), ' ').trim();
    fileTitle = fileTitle.replaceFirst(
      RegExp(r'\.pdf$', caseSensitive: false),
      '',
    );
    if (fileTitle.isEmpty) fileTitle = 'تقرير المهمة';
    return '$fileTitle.pdf';
  }

  bool _pdfLooksLikeSignature(dynamic value) {
    if (value is! Map) return false;
    return value['strokes'] is List ||
        value['signature_attachment_id'] != null ||
        value['signed_at'] != null ||
        value['acknowledged'] != null;
  }

  String _pdfFieldLabel(Map<String, dynamic> field, int index) {
    final label = '${field['label'] ?? ''}'.trim();
    final key = '${field['key'] ?? ''}'.trim();
    final candidate = label.isNotEmpty ? label : key;
    final looksLikeCode =
        candidate.isEmpty ||
        candidate.contains(RegExp(r'dlef', caseSensitive: false)) ||
        RegExp(r'^[_:\-\d]+$').hasMatch(candidate);
    if (!looksLikeCode) return reportPdfSafeText(candidate);
    return switch ('${field['type'] ?? ''}') {
      'date' => 'التاريخ',
      'datetime' => 'التاريخ والوقت',
      'signature' => 'التوقيع',
      'calculated' => 'القيمة المحسوبة',
      'attachment' => 'المرفق',
      'select' => 'الحالة',
      'number' => 'القيمة',
      _ => 'الحقل ${index + 1}',
    };
  }

  pw.Widget _pdfSnapshotTable(Map<String, dynamic> field, dynamic rawValue) {
    final configuredColumns = _cols(field);
    final rows = rawValue is List
        ? rawValue
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList()
        : <Map<String, dynamic>>[];
    final keys = configuredColumns
        .map((column) => '${column['key'] ?? ''}')
        .where((key) => key.isNotEmpty)
        .toList();
    final actualKeys = keys.isNotEmpty
        ? keys
        : rows.expand((row) => row.keys.map((key) => '$key')).toSet().toList();
    if (actualKeys.isEmpty) {
      return pw.Text(
        'لا توجد صفوف قابلة للعرض.',
        textDirection: pw.TextDirection.rtl,
        textAlign: pw.TextAlign.right,
      );
    }
    String columnLabel(String key) {
      for (final column in configuredColumns) {
        if ('${column['key'] ?? ''}' == key) {
          final label = '${column['label'] ?? ''}'.trim();
          if (label.isNotEmpty) return label;
        }
      }
      return key;
    }

    pw.Widget cell(String value, {bool bold = false}) => pw.Padding(
      padding: const pw.EdgeInsets.all(4),
      child: pw.Container(
        width: double.infinity,
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          reportPdfSafeText(value),
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          style: pw.TextStyle(
            fontSize: 8,
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          ),
        ),
      ),
    );
    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.Table(
        border: pw.TableBorder.all(
          color: ReportPdfTheme.officialBorder,
          width: .5,
        ),
        children: [
          pw.TableRow(
            decoration: pw.BoxDecoration(
              color: ReportPdfTheme.officialLightBlue,
            ),
            children: [
              for (final key in actualKeys.reversed)
                cell(columnLabel(key), bold: true),
            ],
          ),
          for (final row in rows)
            pw.TableRow(
              children: [
                for (final key in actualKeys.reversed)
                  cell(_pdfValue(row[key])),
              ],
            ),
        ],
      ),
    );
  }

  pw.TextDirection _pdfValueDirection(String value) =>
      value.trim().isNotEmpty &&
          RegExp(r'^[\x00-\x7F]+$').hasMatch(value.trim())
      ? pw.TextDirection.ltr
      : pw.TextDirection.rtl;

  pw.Widget _pdfSnapshotFieldCell(
    Map<String, dynamic> field,
    int index,
    dynamic value,
  ) {
    final type = '${field['type'] ?? ''}';
    final displayValue = (type == 'date' || type == 'datetime') && value != null
        ? _automaticDateLabel('$value', type)
        : _pdfValue(value);
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Text(
            reportPdfSafeText(_pdfFieldLabel(field, index)),
            textDirection: pw.TextDirection.rtl,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              color: ReportPdfTheme.officialNavy,
            ),
          ),
          pw.SizedBox(height: 3),
          pw.Container(
            width: double.infinity,
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              reportPdfSafeText(
                displayValue.trim().isEmpty ? '—' : displayValue,
              ),
              textDirection: _pdfValueDirection(displayValue),
              textAlign: pw.TextAlign.right,
              style: const pw.TextStyle(fontSize: 9),
            ),
          ),
        ],
      ),
    );
  }

  pw.Widget _pdfSnapshotComplexField(String label, pw.Widget child) =>
      pw.Container(
        padding: const pw.EdgeInsets.all(8),
        decoration: pw.BoxDecoration(
          color: PdfColors.white,
          border: pw.Border(
            bottom: pw.BorderSide(
              color: ReportPdfTheme.officialBorder,
              width: .45,
            ),
          ),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text(
              reportPdfSafeText(label),
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                fontSize: 8.5,
                fontWeight: pw.FontWeight.bold,
                color: ReportPdfTheme.officialNavy,
              ),
            ),
            pw.SizedBox(height: 5),
            child,
          ],
        ),
      );

  pw.Widget _pdfSnapshotMetaCell(String label, String value) => pw.Container(
    padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    color: PdfColor.fromHex('#F3F7FC'),
    alignment: pw.Alignment.centerRight,
    child: pw.Text(
      reportPdfSafeText('$label: ${value.trim().isEmpty ? '—' : value}'),
      textDirection: pw.TextDirection.rtl,
      textAlign: pw.TextAlign.right,
      style: const pw.TextStyle(fontSize: 8.5),
    ),
  );

  Future<void> _shareSnapshotPdf({
    required String title,
    required String reportTitle,
    required List<Map<String, dynamic>> schema,
    required Map<String, dynamic> values,
    required String status,
    String? dateValue,
  }) async {
    try {
      final reportTheme = await ReportPdfTheme.load();
      final document = pw.Document(theme: await ReportPdfTheme.pdfTheme());
      document.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (_) {
            final normalFields = <pw.Widget>[];
            final reportDate =
                DateTime.tryParse(dateValue ?? '')?.toLocal() ?? DateTime.now();
            final employeeName = '${_task?['employee_name'] ?? ''}'.trim();
            final widgets = <pw.Widget>[
              reportTheme.header(
                'التقرير الموحد',
                metadataOverride: [
                  ['التاريخ', formatArabicDateTime(reportDate)],
                  ['اسم الموظف', employeeName],
                ],
              ),
              pw.SizedBox(height: 8),
              pw.Container(
                padding: const pw.EdgeInsets.fromLTRB(11, 9, 11, 8),
                decoration: pw.BoxDecoration(
                  color: reportTheme.primary,
                  borderRadius: const pw.BorderRadius.only(
                    topLeft: pw.Radius.circular(8),
                    topRight: pw.Radius.circular(8),
                  ),
                ),
                child: pw.Row(
                  children: [
                    pw.Container(
                      width: 24,
                      height: 24,
                      alignment: pw.Alignment.center,
                      decoration: pw.BoxDecoration(
                        color: PdfColors.white,
                        borderRadius: pw.BorderRadius.circular(12),
                      ),
                      child: pw.Text(
                        '1',
                        textDirection: pw.TextDirection.ltr,
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(
                          color: reportTheme.primary,
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                    pw.SizedBox(width: 8),
                    pw.Expanded(
                      child: pw.Text(
                        reportPdfSafeText(
                          reportTitle.trim().isEmpty
                              ? 'نموذج تقرير'
                              : reportTitle,
                        ),
                        textDirection: pw.TextDirection.rtl,
                        textAlign: pw.TextAlign.right,
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 12,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              pw.Container(
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(
                    color: ReportPdfTheme.officialBorder,
                    width: .45,
                  ),
                ),
                child: _pdfSnapshotMetaCell('المهمة', title),
              ),
              pw.Table(
                border: pw.TableBorder.all(
                  color: ReportPdfTheme.officialBorder,
                  width: .45,
                ),
                columnWidths: const {
                  0: pw.FlexColumnWidth(1),
                  1: pw.FlexColumnWidth(1),
                },
                children: [
                  pw.TableRow(
                    children: [
                      _pdfSnapshotMetaCell('الحالة', status),
                      _pdfSnapshotMetaCell('النموذج', reportTitle),
                    ],
                  ),
                ],
              ),
            ];
            void flushNormalFields() {
              if (normalFields.isEmpty) return;
              for (var i = 0; i < normalFields.length; i += 2) {
                final right = normalFields[i];
                final left = i + 1 < normalFields.length
                    ? normalFields[i + 1]
                    : pw.SizedBox();
                widgets.add(
                  pw.Table(
                    border: pw.TableBorder.all(
                      color: ReportPdfTheme.officialBorder,
                      width: .45,
                    ),
                    columnWidths: const {
                      0: pw.FlexColumnWidth(1),
                      1: pw.FlexColumnWidth(1),
                    },
                    // In PDF tables the first cell is visually leftmost; put
                    // the first Arabic field in the right-hand cell.
                    children: [
                      pw.TableRow(children: [left, right]),
                    ],
                  ),
                );
              }
              normalFields.clear();
            }

            for (var index = 0; index < schema.length; index++) {
              final field = schema[index];
              final key = '${field['key']}';
              final type = '${field['type'] ?? ''}';
              final value = values[key];
              final label = _pdfFieldLabel(field, index);
              if (type == 'table') {
                flushNormalFields();
                widgets.add(
                  _pdfSnapshotComplexField(
                    label,
                    _pdfSnapshotTable(field, value),
                  ),
                );
                continue;
              }
              if (type == 'signature' || _pdfLooksLikeSignature(value)) {
                flushNormalFields();
                widgets.add(
                  _pdfSnapshotComplexField(
                    label,
                    pw.Container(
                      padding: const pw.EdgeInsets.all(3),
                      decoration: pw.BoxDecoration(
                        color: PdfColor.fromHex('#FBFCFE'),
                        border: pw.Border.all(
                          color: ReportPdfTheme.officialBorder,
                          width: .5,
                        ),
                        borderRadius: pw.BorderRadius.circular(5),
                      ),
                      child: reportPdfSignatureWidget(value),
                    ),
                  ),
                );
                continue;
              }
              if (type == 'attachment' || reportPdfIsAttachment(value)) {
                flushNormalFields();
                widgets.add(
                  _pdfSnapshotComplexField(
                    label,
                    pw.Text(
                      reportPdfSafeText(_pdfValue(value)),
                      textDirection: pw.TextDirection.rtl,
                      textAlign: pw.TextAlign.right,
                      style: const pw.TextStyle(fontSize: 9),
                    ),
                  ),
                );
                continue;
              }
              normalFields.add(_pdfSnapshotFieldCell(field, index, value));
            }
            flushNormalFields();
            if (schema.isEmpty) {
              widgets.add(
                _pdfSnapshotComplexField(
                  'البيانات',
                  pw.Text(
                    'لا توجد بيانات مدخلة.',
                    textDirection: pw.TextDirection.rtl,
                    textAlign: pw.TextAlign.right,
                    style: const pw.TextStyle(fontSize: 9),
                  ),
                ),
              );
            }
            return widgets;
          },
          footer: (context) => reportTheme.footer(context),
        ),
      );
      final bytes = await document.save();
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              backgroundColor: Colors.white,
              appBar: AppBar(
                title: const Text('معاينة التقرير قبل التصدير'),
                leading: IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
              body: PdfPreview(
                canChangeOrientation: false,
                canChangePageFormat: false,
                allowPrinting: true,
                allowSharing: true,
                pdfFileName: _taskPdfFileName(title),
                build: (_) async => bytes,
              ),
            ),
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'تم إرسال التقرير، وتعذر فتح تصدير PDF تلقائيًا. يمكنك المحاولة من زر تصدير PDF.',
            ),
          ),
        );
      }
    }
  }

  List<Map<String, dynamic>> _attachmentList(TextEditingController? ctl) {
    try {
      final x = jsonDecode(ctl?.text ?? '[]');
      return x is List
          ? x.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : [];
    } catch (_) {
      return [];
    }
  }

  bool _isExpiredSessionError(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('jwt expired') ||
        text.contains('token expired') ||
        text.contains('token has expired') ||
        text.contains('expired token') ||
        text.contains('invalid jwt') ||
        text.contains('invalid refresh token') ||
        text.contains('refresh token not found') ||
        text.contains('refresh_token_not_found') ||
        text.contains('refresh_token_already_used') ||
        text.contains('invalid_grant') ||
        text.contains('not_authenticated') ||
        text.contains('unauthorized') ||
        RegExp(r'\b401\b').hasMatch(text);
  }

  Future<T> _withSessionRefresh<T>(
    SupabaseClient db,
    Future<T> Function() operation,
  ) async {
    try {
      return await operation();
    } catch (error) {
      if (!_isExpiredSessionError(error)) rethrow;
      try {
        if (db.auth.currentSession == null) {
          throw Exception('session_refresh_failed');
        }
        final refreshed = await db.auth.refreshSession();
        if (refreshed.session == null) {
          throw Exception('session_refresh_failed');
        }
      } catch (refreshError) {
        if (_isExpiredSessionError(refreshError)) {
          throw Exception('session_refresh_failed');
        }
        rethrow;
      }
      return operation();
    }
  }

  Future<void> _pickReportFiles(TextEditingController? ctl, String type) async {
    if (_saving || ctl == null) return;
    try {
      final multi = type == 'multi_image';
      final allowMultiple = multi || type == 'file' || type == 'attachment';
      final pickerType = multi ? FileType.image : FileType.any;
      final files = allowMultiple
          ? await FilePicker.pickFiles(type: pickerType)
          : [
              if (await FilePicker.pickFile(type: pickerType) case final file?)
                file,
            ];
      if (files.isEmpty) return;
      final db = Supabase.instance.client, user = db.auth.currentUser;
      if (user == null) throw Exception('سجّل الدخول مجددًا.');
      final current = _attachmentList(ctl);
      var deferredAttachments = false;
      if (current.length + files.length > 20 ||
          (type == 'image' && current.length + files.length > 1))
        throw Exception('الحد 20 مرفقًا ويسمح بصورة واحدة لهذا الحقل.');
      for (final file in files) {
        final size = await file.length() ?? 0;
        if (size <= 0 || size > 20 * 1024 * 1024)
          throw Exception('الحد الأعلى لكل ملف 20 ميجابايت.');
        final mime = lookupMimeType(file.name) ?? 'application/octet-stream';
        if ((multi || type == 'image') && !mime.startsWith('image/'))
          throw Exception('اختر ملف صورة.');
        final bytes = await file.readAsBytes();
        final path = buildTaskAttachmentStoragePath(
          taskId: widget.taskId,
          userId: user.id,
          uniqueId:
              '${DateTime.now().microsecondsSinceEpoch}-${math.Random.secure().nextInt(1 << 32)}',
          fileName: file.name,
        );
        try {
          await _withSessionRefresh(
            db,
            () => db.storage
                .from('task-attachments')
                .uploadBinary(
                  path,
                  bytes,
                  fileOptions: FileOptions(contentType: mime, upsert: false),
                ),
          );
        } catch (error) {
          if (await OfflineQueue.isNetworkError(error) ||
              error.toString().contains('session_refresh_failed') ||
              _isExpiredSessionError(error)) {
            final localPath = await OfflineAttachmentStore.save(
              ownerUid: user.id,
              attachmentId: path.split('/').last,
              bytes: bytes,
            );
            current.add({
              'pendingUpload': true,
              'localPath': localPath,
              'name': file.name,
              'mimeType': mime,
              'size': size,
            });
            deferredAttachments = true;
            continue;
          }
          rethrow;
        }
        try {
          final row = await _withSessionRefresh(
            db,
            () => db
                .from('task_attachments')
                .insert({
                  'task_id': widget.taskId,
                  'execution_step_id': null,
                  'uploaded_by': user.id,
                  'file_name': file.name,
                  'storage_path': path,
                  'mime_type': mime,
                  'size_bytes': size,
                })
                .select('id')
                .single(),
          );
          current.add({
            'id': '${row['id']}',
            'path': path,
            'name': file.name,
            'mimeType': mime,
            'size': size,
          });
        } catch (_) {
          await db.storage.from('task-attachments').remove([path]);
          rethrow;
        }
      }
      ctl.text = jsonEncode(current);
      if (mounted) setState(() {});
      if (deferredAttachments && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'حُفظ المرفق على الجهاز مؤقتًا. سجّل الدخول مجددًا ثم أعد إرسال التقرير لرفعه.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'تعذر رفع المرفق: ${userErrorMessage(e, fallback: 'تحقق من الاتصال وحجم الملف ثم حاول مرة أخرى.')}',
            ),
          ),
        );
    }
  }

  Widget _snapshotField(
    Map<String, dynamic> field,
    String snapshotId, {
    int index = 0,
  }) {
    final type = '${field['type'] ?? 'short_text'}';
    final title =
        '${employeeReportFieldLabel(field, index)}${field['required'] == true ? ' *' : ''}';
    final controller =
        _formInputs[_formInputKey(snapshotId, '${field['key'] ?? ''}')];
    if ((type == 'date' || type == 'datetime') &&
        controller != null &&
        controller.text.trim().isNotEmpty) {
      final display = _automaticDateLabel(controller.text, type);
      if (display != controller.text) controller.text = display;
    }
    final options = employeeReportChoiceOptions(field);
    if (type == 'table') return _tableField(field, snapshotId, title);
    if (type == 'date') {
      final selected = _parseFlexibleDate(controller?.text ?? '')?.toLocal();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, textAlign: TextAlign.right),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: _saving
                ? null
                : () async {
                    final today = DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: selected ?? today,
                      firstDate: DateTime(1900),
                      lastDate: DateTime(2100),
                    );
                    if (picked == null || !mounted) return;
                    controller?.text =
                        '${picked.year.toString().padLeft(4, '0')}-'
                        '${picked.month.toString().padLeft(2, '0')}-'
                        '${picked.day.toString().padLeft(2, '0')}';
                    setState(() {});
                  },
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text(
              selected == null
                  ? 'اختر التاريخ'
                  : _automaticDateLabel(controller?.text ?? '', 'date'),
            ),
          ),
        ],
      );
    }
    if (type == 'multiselect') {
      List<String> selected = [];
      try {
        final v = jsonDecode(controller?.text ?? '[]');
        if (v is List) selected = v.map((x) => '$x').toList();
      } catch (_) {}
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, textAlign: TextAlign.right),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 6,
            children: options
                .map(
                  (option) => FilterChip(
                    label: Text(option['label']!),
                    selected: selected.contains(option['value']),
                    onSelected: (yes) {
                      if (yes) {
                        selected.add(option['value']!);
                      } else {
                        selected.remove(option['value']);
                      }
                      controller?.text = jsonEncode(selected);
                      setState(() {});
                    },
                  ),
                )
                .toList(),
          ),
        ],
      );
    }
    if (['attachment', 'file', 'image', 'multi_image'].contains(type)) {
      final items = _attachmentList(controller);
      final max = type == 'image' ? 1 : 20;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, textAlign: TextAlign.right),
          for (var i = 0; i < items.length; i++)
            ListTile(
              title: Text(
                '${items[i]['name'] ?? items[i]['path']}',
                textAlign: TextAlign.right,
              ),
              trailing: IconButton(
                onPressed: _saving
                    ? null
                    : () {
                        items.removeAt(i);
                        controller?.text = jsonEncode(items);
                        setState(() {});
                      },
                icon: const Icon(Icons.remove_circle_outline),
              ),
            ),
          OutlinedButton.icon(
            onPressed: _saving || items.length >= max
                ? null
                : () => _pickReportFiles(controller, type),
            icon: const Icon(Icons.upload_file),
            label: const Text('إضافة مرفق'),
          ),
        ],
      );
    }
    if (type == 'signature') {
      Map<String, dynamic> v = {};
      try {
        v = _obj(jsonDecode(controller?.text ?? '{}'));
      } catch (_) {}
      final consent = '${_obj(field['config'])['consent_text'] ?? ''}';
      final st = v['strokes'] is List
          ? (v['strokes'] as List).whereType<String>().toList()
          : <String>[];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, textAlign: TextAlign.right),
          if (consent.trim().isNotEmpty)
            Text(consent, textAlign: TextAlign.right),
          SignatureCapture(
            strokes: st,
            enabled: !_saving,
            onChanged: (paths) {
              v['strokes'] = paths;
              v.putIfAbsent('acknowledged', () => false);
              controller?.text = jsonEncode(v);
              if (mounted) setState(() {});
            },
          ),
          if (consent.trim().isNotEmpty)
            CheckboxListTile(
              value: v['acknowledged'] == true,
              title: const Text('أوافق على النص أعلاه'),
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: _saving
                  ? null
                  : (b) {
                      v['acknowledged'] = b == true;
                      controller?.text = jsonEncode(v);
                      setState(() {});
                    },
            ),
          TextButton(
            onPressed: _saving
                ? null
                : () {
                    v = {'strokes': <String>[], 'acknowledged': false};
                    controller?.text = jsonEncode(v);
                    setState(() {});
                  },
            child: const Text('مسح التوقيع'),
          ),
        ],
      );
    }
    if (type == 'system_reference')
      return TextField(
        controller: controller,
        decoration: InputDecoration(
          labelText: title,
          helperText: 'أدخل معرّف السجل المرتبط يدويًا',
        ),
      );
    if (type == 'date_range') {
      Map<String, dynamic> r = {};
      try {
        r = _obj(jsonDecode(controller?.text ?? '{}'));
      } catch (_) {}
      return Column(
        children: [
          Text(title, textAlign: TextAlign.right),
          Row(
            children: ['from', 'to']
                .map(
                  (k) => Expanded(
                    child: TextField(
                      key: ValueKey('${snapshotId}_${field['key']}_$k'),
                      controller: TextEditingController(text: '${r[k] ?? ''}')
                        ..selection = TextSelection.collapsed(
                          offset: '${r[k] ?? ''}'.length,
                        ),
                      decoration: InputDecoration(
                        labelText: k == 'from'
                            ? 'من (YYYY-MM-DD)'
                            : 'إلى (YYYY-MM-DD)',
                      ),
                      onChanged: (v) {
                        r[k] = v;
                        controller?.text = jsonEncode(r);
                      },
                    ),
                  ),
                )
                .toList(),
          ),
        ],
      );
    }
    if (type == 'calculated') {
      final formula = '${_obj(field['config'])['formula'] ?? ''}';
      String? error;
      double? result;
      try {
        final sum = RegExp(
          r'^sum_rows\(([a-z][a-z0-9_]*)\.([a-z][a-z0-9_]*)\)$',
        ).firstMatch(formula);
        if (sum != null) {
          final rows = _rows(
            _formInputs[_formInputKey(snapshotId, sum.group(1)!)]?.text ?? '[]',
          );
          result = rows.fold<double>(
            0,
            (a, r) => a + (num.tryParse('${r[sum.group(2)] ?? ''}') ?? 0),
          );
        } else {
          var expr = formula;
          for (final m in RegExp(
            r'\{([a-z][a-z0-9_]*)\}',
          ).allMatches(formula)) {
            final n = num.tryParse(
              _formInputs[_formInputKey(snapshotId, m.group(1)!)]?.text ?? '',
            );
            if (n == null) throw const FormatException();
            expr = expr.replaceAll(m.group(0)!, '$n');
          }
          result = _arithmetic(expr);
        }
      } catch (_) {
        error = 'تعذر حساب النتيجة. تأكد من إدخال الحقول المرتبطة بصورة صحيحة ثم حاول مرة أخرى.';
      }
      return ListTile(
        title: Text(title, textAlign: TextAlign.right),
        subtitle: Text(
          error ?? (result?.toString() ?? 'أكمل الحقول المرتبطة'),
          textAlign: TextAlign.right,
        ),
      );
    }
    if (type == 'select' && options.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, textAlign: TextAlign.right),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: options
                .map(
                  (option) => ChoiceChip(
                    label: Text(option['label']!),
                    selected: controller?.text == option['value'],
                    onSelected: _saving
                        ? null
                        : (_) {
                            controller?.text = option['value']!;
                            setState(() {});
                          },
                  ),
                )
                .toList(),
          ),
        ],
      );
    }
    if (type == 'rating') {
      const ratings = ['1', '2', '3', '4', '5'];
      return DropdownButtonFormField<String>(
        value: ratings.contains(controller?.text) ? controller!.text : null,
        decoration: InputDecoration(labelText: title),
        items: ratings
            .map(
              (value) =>
                  DropdownMenuItem(value: value, child: Text('$value / 5')),
            )
            .toList(),
        onChanged: (value) {
          if (value != null) {
            controller?.text = value;
            setState(() {});
          }
        },
      );
    }
    if (type == 'boolean' || type == 'checkbox')
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, textAlign: TextAlign.right),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('نعم'),
                selected: controller?.text == 'true',
                onSelected: _saving
                    ? null
                    : (_) {
                        controller?.text = 'true';
                        setState(() {});
                      },
              ),
              ChoiceChip(
                label: const Text('لا'),
                selected: controller?.text == 'false',
                onSelected: _saving
                    ? null
                    : (_) {
                        controller?.text = 'false';
                        setState(() {});
                      },
              ),
            ],
          ),
        ],
      );
    const supported = [
      'text',
      'short_text',
      'textarea',
      'long_text',
      'notes',
      'decision_notes',
      'number',
      'integer',
      'decimal',
      'percentage',
      'quantity',
      'money',
      'progress',
      'date',
      'datetime',
      'barcode',
      'status',
    ];
    if (!supported.contains(type))
      return ListTile(
        title: Text(title),
        subtitle: const Text('نوع هذا الحقل غير مدعوم في هذا الإصدار.'),
      );
    if ((type == 'date' || type == 'datetime') &&
        (controller?.text.isEmpty ?? true))
      controller?.text = DateTime.now().toUtc().toIso8601String();
    return TextField(
      controller: controller,
      readOnly: type == 'date' || type == 'datetime',
      textAlign: TextAlign.right,
      textAlignVertical: TextAlignVertical.center,
      minLines:
          ['textarea', 'long_text', 'notes', 'decision_notes'].contains(type)
          ? 7
          : 1,
      maxLines:
          ['textarea', 'long_text', 'notes', 'decision_notes'].contains(type)
          ? 7
          : 1,
      inputFormatters:
          [
            'number',
            'integer',
            'decimal',
            'percentage',
            'quantity',
            'money',
            'progress',
          ].contains(type)
          ? [reportNumberInputFormatter]
          : null,
      keyboardType:
          const {
            'number',
            'integer',
            'decimal',
            'percentage',
            'quantity',
            'money',
          }.contains(type)
          ? const TextInputType.numberWithOptions(decimal: true, signed: true)
          : TextInputType.text,
      decoration: InputDecoration(
        labelText: title,
        helperText: '${field['description'] ?? ''}',
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 20,
        ),
      ),
    );
  }

  Future<void> _uploadEvidence(String stepId) async {
    PlatformFile? selectedFile;
    Uint8List? selectedBytes;
    String? ownerUid;
    String? storagePath;
    String? mime;
    try {
      final file = await FilePicker.pickFile(type: FileType.any);
      if (file == null) return;
      selectedFile = file;
      final size = await file.length() ?? 0;
      if (size <= 0 || size > 20 * 1024 * 1024)
        throw Exception('الحد الأعلى لحجم المرفق 20 ميجابايت.');
      final bytes = await file.readAsBytes();
      selectedBytes = bytes;
      final db = Supabase.instance.client;
      final user = db.auth.currentUser;
      if (user == null) throw Exception('سجّل الدخول مجددًا.');
      ownerUid = user.id;
      final path = buildTaskAttachmentStoragePath(
        taskId: widget.taskId,
        userId: user.id,
        uniqueId: DateTime.now().microsecondsSinceEpoch.toString(),
        fileName: file.name,
      );
      storagePath = path;
      final contentType = switch (file.extension?.toLowerCase()) {
        'pdf' => 'application/pdf',
        'png' => 'image/png',
        'jpg' || 'jpeg' => 'image/jpeg',
        'webp' => 'image/webp',
        'txt' => 'text/plain',
        _ => 'application/octet-stream',
      };
      mime = contentType;
      await _withSessionRefresh(
        db,
        () => db.storage
            .from('task-attachments')
            .uploadBinary(
              path,
              bytes,
              fileOptions: FileOptions(contentType: contentType, upsert: false),
            ),
      );
      try {
        final metadata = await _withSessionRefresh(
          db,
          () => db
              .from('task_attachments')
              .insert({
                'task_id': widget.taskId,
                'execution_step_id': stepId,
                'uploaded_by': user.id,
                'file_name': file.name,
                'storage_path': path,
                'mime_type': contentType,
                'size_bytes': size,
              })
              .select('id')
              .single(),
        );
        _evidenceIds.putIfAbsent(stepId, () => []).add('${metadata['id']}');
        if (mounted) setState(() {});
      } catch (_) {
        await db.storage.from('task-attachments').remove([path]);
        rethrow;
      }
    } catch (error) {
      if (ownerUid != null &&
          selectedFile != null &&
          selectedBytes != null &&
          storagePath != null &&
          mime != null &&
          (await OfflineQueue.isNetworkError(error) ||
              error.toString().contains('session_refresh_failed') ||
              _isExpiredSessionError(error))) {
        try {
          final localPath = await OfflineAttachmentStore.save(
            ownerUid: ownerUid,
            attachmentId: storagePath.split('/').last,
            bytes: selectedBytes,
          );
          await OfflineQueue.enqueue(OfflineQueueKind.attachment, {
            'taskId': widget.taskId,
            'stepId': stepId,
            'idempotencyKey': 'evidence:$storagePath',
            'localPath': localPath,
            'storagePath': storagePath,
            'fileName': selectedFile.name,
            'mimeType': mime,
            'size': selectedBytes.length,
          });
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'تم حفظ الدليل محليًا وسيُرفع عند توفر الاتصال وجلسة دخول صالحة.',
                ),
              ),
            );
          }
          return;
        } catch (_) {}
      }
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'تعذر رفع المرفق: ${userErrorMessage(error, fallback: 'تحقق من الاتصال وحجم الملف ثم حاول مرة أخرى.')}',
            ),
          ),
        );
    }
  }

  Future<void> _completeStep(String id) async {
    final step = _steps.firstWhere(
      (row) => '${row['id']}' == id,
      orElse: () => <String, dynamic>{},
    );
    final evidenceRequired = step['evidence_required'] == true;
    final evidence = _evidenceIds[id] ?? const <String>[];
    if (evidenceRequired && evidence.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('هذه الخطوة تتطلب رفع إثبات قبل إكمالها.'),
          ),
        );
      }
      return;
    }
    try {
      await Supabase.instance.client.rpc(
        'mobile_complete_task_step',
        params: {
          'p_step_id': id,
          'p_evidence_attachment_ids': _evidenceIds[id] ?? <String>[],
        },
      );
      await _load();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'تعذر إكمال الخطوة. أضف الدليل المطلوب أو تحقق من الصلاحية.',
            ),
          ),
        );
    }
  }

  Widget _taskOverviewCard() {
    final status = '${_task?['status'] ?? ''}';
    final unifiedRows = _unifiedRows('${_task?['description'] ?? ''}');
    final outputs = unifiedRows
        .map((row) => row['output']?.trim() ?? '')
        .where((output) => output.isNotEmpty && output != '—')
        .toSet()
        .join('، ');
    final statusColor = status == 'completed_approved'
        ? AppColors.green
        : status == 'late'
        ? const Color(0xFFC2413A)
        : AppColors.navy;
    final priorityColor = '${_task?['priority'] ?? ''}' == 'high'
        ? const Color(0xFFC2413A)
        : const Color(0xFFB7791F);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 18, 14, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFD7E1EC)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D17324D),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            textDirection: TextDirection.rtl,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF1F8),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.check_circle_outline,
                  color: AppColors.navy,
                  size: 25,
                ),
              ),
              if (unifiedRows.isNotEmpty) ...[
                const SizedBox(width: 6),
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0F3F6),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.view_agenda_outlined,
                    color: AppColors.navy,
                    size: 24,
                  ),
                ),
              ],
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _taskTitle(),
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    color: AppColors.navy,
                    fontSize: 12,
                    height: 1.45,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 15),
            child: Divider(height: 1),
          ),
          if (outputs.isNotEmpty)
            Text(
              'المخرج: $outputs',
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: AppColors.navy,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          if (outputs.isNotEmpty) const SizedBox(height: 4),
          if (unifiedRows.isNotEmpty) ...[
            Text(
              'الوقت: ${unifiedRows.map((row) => row['time']).join('، ')}',
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: AppColors.navy,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
          ],
          Wrap(
            alignment: WrapAlignment.end,
            textDirection: TextDirection.rtl,
            spacing: 8,
            runSpacing: 8,
            children: [
              _detailBadge(
                icon: Icons.flag_outlined,
                label: 'الأولوية: ${_priorityLabel(_task?['priority'])}',
                color: priorityColor,
              ),
              _detailBadge(
                icon: Icons.timelapse_outlined,
                label: 'الحالة: ${_taskStatusLabel(_task?['status'])}',
                color: statusColor,
              ),
            ],
          ),
          if (_task?['due_at'] != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF7FAFD),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE0E8EF)),
              ),
              child: Row(
                textDirection: TextDirection.rtl,
                children: [
                  const Icon(
                    Icons.event_outlined,
                    size: 16,
                    color: AppColors.navy,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'موعد الاستحقاق: ${_localDateTime(_task!['due_at'])}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 10,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: AppColors.navy,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_isRolledTaskBlocked) ...[
            const SizedBox(height: 6),
            Text(
              _task?['status'] == 'on_hold' ? 'المهمة متوقفة من الإدارة.' : 'تم ترحيل المهمة كمتأخرة؛ يلزم إعادة إصدارها من الإدارة قبل بدء التنفيذ.',
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Color(0xFFB42318),
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _detailBadge({
    required IconData icon,
    required String label,
    required Color color,
  }) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .07),
      borderRadius: BorderRadius.circular(11),
      border: Border.all(color: color.withValues(alpha: .28)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      textDirection: TextDirection.rtl,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 10,
            height: 1.2,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );

  List<Map<String, dynamic>> _snapshotTableRows(dynamic value) {
    dynamic decoded = value;
    if (value is String) {
      try {
        decoded = jsonDecode(value);
      } catch (_) {
        return <Map<String, dynamic>>[];
      }
    }
    if (decoded is! List) return <Map<String, dynamic>>[];
    return decoded
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  String _snapshotTableCellText(dynamic value) {
    if (value == null) return '—';
    if (value is bool) return value ? 'نعم' : 'لا';
    if (value is List) {
      return value.map(_snapshotTableCellText).join('، ');
    }
    if (value is Map) {
      return value.entries
          .map(
            (entry) => '${entry.key}: ${_snapshotTableCellText(entry.value)}',
          )
          .join('، ');
    }
    final text = '$value'.trim();
    return text.isEmpty ? '—' : text;
  }

  Widget _snapshotReadOnlyTable(Map<String, dynamic> field, dynamic value) {
    final rows = _snapshotTableRows(value);
    final configuredColumns = _cols(field);
    final columns = configuredColumns.isNotEmpty
        ? configuredColumns
        : rows.isEmpty
        ? <Map<String, dynamic>>[]
        : rows.first.keys
              .map((key) => <String, dynamic>{'key': key, 'label': key})
              .toList();
    if (rows.isEmpty || columns.isEmpty) {
      return const Text(
        'لا توجد صفوف قابلة للعرض.',
        textAlign: TextAlign.right,
        style: TextStyle(color: Color(0xFF718394), fontSize: 13),
      );
    }

    String columnLabel(Map<String, dynamic> column, int index) {
      final key = '${column['key'] ?? ''}'.trim();
      final label = '${column['label'] ?? key}'.trim();
      final generatedKey = RegExp(
        r'^(?:column|col)_(\d+)$',
        caseSensitive: false,
      ).firstMatch(label);
      if (generatedKey != null) return 'عمود ${generatedKey.group(1)}';
      return label.isEmpty ? 'عمود ${index + 1}' : label;
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: const Color(0xFFD7E1EC)),
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 42,
            dataRowMinHeight: 42,
            dataRowMaxHeight: 76,
            horizontalMargin: 10,
            columnSpacing: 14,
            columns: [
              for (var i = 0; i < columns.length; i++)
                DataColumn(
                  label: Text(
                    columnLabel(columns[i], i),
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      color: Color(0xFF0B3458),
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
                            _snapshotTableCellText(
                              row['${column['key'] ?? ''}'],
                            ),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              color: Color(0xFF3F4247),
                              fontSize: 12,
                              height: 1.35,
                            ),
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

  Widget _snapshotReadOnlyField(
    Map<String, dynamic> field,
    dynamic value, {
    int index = 0,
  }) {
    final type = '${field['type'] ?? ''}';
    final label = employeeReportFieldLabel(field, index);
    final isLong = [
      'textarea',
      'long_text',
      'notes',
      'decision_notes',
    ].contains(type);
    final isAttachment = [
      'attachment',
      'file',
      'image',
      'multi_image',
    ].contains(type);
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(minHeight: isLong ? 150 : 76),
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE0E4E8), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            textAlign: TextAlign.right,
            style: const TextStyle(
              color: Color(0xFF718394),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          if (type == 'table')
            _snapshotReadOnlyTable(field, value)
          else if (isAttachment)
            _snapshotAttachmentPreview(value)
          else
            Text(
              _snapshotDisplayValue(field, value),
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Color(0xFF3F4247),
                fontSize: 17,
                height: 1.5,
                fontWeight: FontWeight.w500,
              ),
            ),
        ],
      ),
    );
  }

  Widget? _taskReportTitleActions(BuildContext context) {
    final hasMultiForm =
        _task?['report_required'] == true &&
        _usesSnapshotReports &&
        _forms.isNotEmpty;
    final canStart = [
      'pending',
      'new',
      'received',
      'needs_revision',
      'returned',
    ].contains('${_task?['status']}');
    if (!hasMultiForm && !canStart) return null;

    final form = hasMultiForm ? _forms.first : null;
    final snapshotId = '${form?['id'] ?? ''}';
    final schema = form == null
        ? <Map<String, dynamic>>[]
        : List<Map<String, dynamic>>.from(form['schema'] as List);
    final status = form?['status'];
    final locked = status == 'submitted' || status == 'approved';
    final canSubmit =
        [
          'in_progress',
          'on_hold',
          'needs_revision',
          'returned',
        ].contains('${_task?['status']}') &&
        !_isRolledTaskBlocked;
    final savedValues = Map<String, dynamic>.from(
      (form?['values'] as Map?) ?? {},
    );
    final compact = MediaQuery.sizeOf(context).width < 390;
    final actionSize = compact ? 34.0 : 36.0;
    final iconStyle = IconButton.styleFrom(
      fixedSize: Size.square(actionSize),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      textDirection: TextDirection.rtl,
      spacing: compact ? 0 : 2,
      runSpacing: 0,
      children: [
        if (canStart)
          SizedBox(
            height: actionSize,
            child: FilledButton(
              style: FilledButton.styleFrom(
                padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 10),
                minimumSize: Size.zero,
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _saving ? null : () => _status('in_progress'),
              child: Text(
                'بدء التنفيذ',
                style: TextStyle(
                  fontSize: compact ? 10 : 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        if (hasMultiForm && !locked)
          IconButton.filled(
            tooltip: 'إرسال النموذج',
            style: iconStyle,
            onPressed: _saving || !canSubmit
                ? null
                : () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    _submitSnapshot(snapshotId, schema);
                  },
            icon: const Icon(Icons.send_outlined, size: 18),
          ),
        if (hasMultiForm && !locked)
          IconButton.outlined(
            tooltip: 'حفظ المسودة',
            style: iconStyle,
            onPressed: _saving || _isRolledTaskBlocked
                ? null
                : () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    _saveSnapshotDraft(snapshotId, schema);
                  },
            icon: const Icon(Icons.save_outlined, size: 19),
          ),
        if (hasMultiForm)
          IconButton.outlined(
            tooltip: 'تصدير PDF',
            style: iconStyle,
            onPressed: _saving
                ? null
                : () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    final values = locked
                        ? savedValues
                        : <String, dynamic>{
                            for (final field in schema)
                              '${field['key']}': _snapshotValue(
                                field,
                                snapshotId,
                              ),
                          };
                    _shareSnapshotPdf(
                      title: _taskTitle(),
                      reportTitle: '${form!['title'] ?? 'نموذج تقرير'}',
                      schema: schema,
                      values: values,
                      status: locked
                          ? '${status == 'approved' ? 'معتمد' : 'مرسل للمراجعة'}'
                          : 'مسودة',
                      dateValue: '${form['submitted_at'] ?? ''}',
                    );
                  },
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 19),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AppShell(
    title: 'المهام',
    titleBarActions: _taskReportTitleActions(context),
    child: _busy
        ? const Center(child: CircularProgressIndicator())
        : _error != null
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_error!, textAlign: TextAlign.center),
                TextButton(
                  onPressed: _load,
                  child: const Text('إعادة المحاولة'),
                ),
              ],
            ),
          )
        : ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 30),
            children: [
              _taskOverviewCard(),
              if ('${_task?['task_instructions'] ?? ''}'.trim().isNotEmpty)
                SectionCard(
                  title: 'تعليمات التنفيذ',
                  child: Text(
                    '${_task!['task_instructions']}',
                    textAlign: TextAlign.right,
                  ),
                ),
              if (_steps.isNotEmpty)
                SectionCard(
                  title: 'خطوات التنفيذ',
                  child: Column(
                    children: [
                      for (final step in _steps)
                        Column(
                          children: [
                            CheckboxListTile(
                              value: step['completed_at'] != null,
                              onChanged: step['completed_at'] != null
                                  ? null
                                  : (_) => _completeStep('${step['id']}'),
                              title: Text(
                                '${step['title']}',
                                textAlign: TextAlign.right,
                              ),
                              subtitle: Text(
                                '${step['instructions'] ?? ''}',
                                textAlign: TextAlign.right,
                              ),
                              controlAffinity: ListTileControlAffinity.leading,
                            ),
                            if (step['evidence_required'] == true &&
                                step['completed_at'] == null)
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(
                                  onPressed: () =>
                                      _uploadEvidence('${step['id']}'),
                                  icon: const Icon(Icons.attach_file),
                                  label: Text(
                                    'رفع دليل (${_evidenceIds['${step['id']}']?.length ?? 0})',
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              if (_task?['report_required'] == true &&
                  _usesSnapshotReports &&
                  _forms.isEmpty)
                const SectionCard(
                  title: 'نموذج التقرير',
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: Text(
                      'نموذج التقرير المختار غير متاح لهذه المهمة حاليًا. لن يتم إرسال المهمة دون التقرير؛ تواصل مع الإدارة لإعادة إرفاق النموذج.',
                      textAlign: TextAlign.right,
                    ),
                  ),
                ),
              if (_usesSnapshotReports)
                for (final form in _forms)
                  Builder(
                    builder: (context) {
                      final snapshotId = '${form['id']}';
                      final schema = List<Map<String, dynamic>>.from(
                        form['schema'] as List,
                      );
                      final status = form['status'];
                      final canSubmitTaskReport = [
                        'in_progress',
                        'on_hold',
                        'needs_revision',
                        'returned',
                      ].contains('${_task?['status']}');
                      final locked =
                          status == 'submitted' || status == 'approved';
                      final actionsInTitleBar =
                          _forms.isNotEmpty &&
                          snapshotId == '${_forms.first['id']}';
                      final reportTitle = _reportCardTitle(form);
                      final savedValues = Map<String, dynamic>.from(
                        (form['values'] as Map?) ?? {},
                      );
                      return SectionCard(
                        title: reportTitle,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (status == 'approved' || status == 'submitted')
                              Align(
                                alignment: Alignment.centerRight,
                                child: Chip(
                                  avatar: Icon(
                                    status == 'approved'
                                        ? Icons.verified_outlined
                                        : Icons.schedule_outlined,
                                    size: 18,
                                  ),
                                  label: Text(
                                    status == 'approved'
                                        ? 'معتمد'
                                        : 'مرسل للمراجعة',
                                  ),
                                ),
                              ),
                            if (form['review_note'] != null)
                              Text(
                                'ملاحظة المراجعة: ${form['review_note']}',
                                textAlign: TextAlign.right,
                              ),
                            if (schema.isEmpty)
                              const Text(
                                'لا يحتوي هذا النموذج على حقول.',
                                textAlign: TextAlign.right,
                              ),
                            for (final entry in schema.asMap().entries)
                              locked || _isRolledTaskBlocked
                                  ? _snapshotReadOnlyField(
                                      entry.value,
                                      savedValues[entry.value['key']],
                                      index: entry.key,
                                    )
                                  : Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 12,
                                      ),
                                      child: _snapshotField(
                                        entry.value,
                                        snapshotId,
                                        index: entry.key,
                                      ),
                                    ),
                            if (!actionsInTitleBar)
                              Wrap(
                                alignment: WrapAlignment.center,
                                textDirection: TextDirection.rtl,
                                spacing: 8,
                                children: [
                                  IconButton.outlined(
                                    tooltip: 'تصدير PDF',
                                    onPressed: _saving
                                        ? null
                                        : () {
                                            FocusManager.instance.primaryFocus
                                                ?.unfocus();
                                            final values = locked
                                                ? savedValues
                                                : <String, dynamic>{
                                                    for (final field in schema)
                                                      '${field['key']}':
                                                          _snapshotValue(
                                                            field,
                                                            snapshotId,
                                                          ),
                                                  };
                                            _shareSnapshotPdf(
                                              title: _taskTitle(),
                                              reportTitle:
                                                  '${form['title'] ?? 'نموذج تقرير'}',
                                              schema: schema,
                                              values: values,
                                              status: locked
                                                  ? '${status == 'approved' ? 'معتمد' : 'مرسل للمراجعة'}'
                                                  : 'مسودة',
                                              dateValue:
                                                  '${form['submitted_at'] ?? ''}',
                                            );
                                          },
                                    icon: const Icon(
                                      Icons.picture_as_pdf_outlined,
                                    ),
                                  ),
                                  if (!locked && !_isRolledTaskBlocked) ...[
                                    IconButton.outlined(
                                      tooltip: 'حفظ المسودة',
                                      onPressed: _saving
                                          ? null
                                          : () {
                                              FocusManager.instance.primaryFocus
                                                  ?.unfocus();
                                              _saveSnapshotDraft(
                                                snapshotId,
                                                schema,
                                              );
                                            },
                                      icon: const Icon(Icons.save_outlined),
                                    ),
                                    IconButton.filled(
                                      tooltip: 'إرسال النموذج',
                                      onPressed: _saving || !canSubmitTaskReport
                                          ? null
                                          : () {
                                              FocusManager.instance.primaryFocus
                                                  ?.unfocus();
                                              _submitSnapshot(
                                                snapshotId,
                                                schema,
                                              );
                                            },
                                      icon: const Icon(Icons.send_outlined),
                                    ),
                                  ],
                                ],
                              ),
                          ],
                        ),
                      );
                    },
                  ),
              if (_task?['report_required'] == true &&
                  !_usesSnapshotReports &&
                  _fields.isNotEmpty)
                SectionCard(
                  title: 'تقرير المهمة',
                  child: Column(
                    children: [
                      for (final field in _fields)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: TextField(
                            controller: _inputs['${field['field_key']}'],
                            readOnly: field['field_type'] == 'date',
                            onTap: field['field_type'] == 'date'
                                ? () async {
                                    final controller =
                                        _inputs['${field['field_key']}'];
                                    if (controller == null) return;
                                    final initial =
                                        DateTime.tryParse(controller.text) ??
                                        DateTime.now();
                                    final picked = await showDatePicker(
                                      context: context,
                                      initialDate: initial,
                                      firstDate: DateTime(1900),
                                      lastDate: DateTime(2100),
                                    );
                                    if (picked == null || !mounted) return;
                                    controller.text =
                                        '${picked.year.toString().padLeft(4, '0')}-'
                                        '${picked.month.toString().padLeft(2, '0')}-'
                                        '${picked.day.toString().padLeft(2, '0')}';
                                    setState(() {});
                                  }
                                : null,
                            maxLines: field['field_type'] == 'long_text'
                                ? 4
                                : 1,
                            keyboardType:
                                const [
                                  'integer',
                                  'number',
                                  'decimal',
                                  'money',
                                  'percentage',
                                  'quantity',
                                ].contains(field['field_type'])
                                ? const TextInputType.numberWithOptions(
                                    decimal: true,
                                    signed: true,
                                  )
                                : TextInputType.text,
                            inputFormatters:
                                const {
                                  'integer',
                                  'number',
                                  'decimal',
                                  'money',
                                  'percentage',
                                  'quantity',
                                }.contains(field['field_type'])
                                ? [reportNumberInputFormatter]
                                : null,
                            decoration: InputDecoration(
                              labelText:
                                  '${employeeReportFieldLabel(field, 0)}${field['is_required'] == true ? ' *' : ''}',
                              hintText: 'اكتب الإجابة هنا',
                            ),
                            enabled: !_isRolledTaskBlocked,
                          ),
                        ),
                      FilledButton(
                        onPressed:
                            _saving ||
                                _isRolledTaskBlocked ||
                                ![
                                  'in_progress',
                                  'on_hold',
                                  'needs_revision',
                                  'returned',
                                ].contains('${_task?['status']}')
                            ? null
                            : _submitReport,
                        child: const Text('إرسال التقرير للمراجعة'),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (['in_progress', 'on_hold'].contains(_task?['status']) &&
                      !_isRolledTaskBlocked)
                    FilledButton(
                      onPressed: _saving ? null : _submitTaskForReview,
                      child: const Text('تم الإنجاز · إرسال للمراجعة'),
                    ),
                  if (_task?['status'] == 'report_submitted' &&
                      _task?['report_required'] == true)
                    const Chip(
                      avatar: Icon(Icons.hourglass_top_outlined, size: 17),
                      label: Text('التقرير بانتظار المراجعة'),
                    ),
                  if (_task?['status'] == 'submitted' ||
                      (_task?['status'] == 'report_submitted' &&
                          _task?['report_required'] != true))
                    const Chip(
                      avatar: Icon(Icons.hourglass_top_outlined, size: 17),
                      label: Text('بانتظار اعتماد الإدارة'),
                    ),
                  if ([
                    'completed_approved',
                    'approved',
                  ].contains(_task?['status']))
                    const Chip(
                      avatar: Icon(Icons.verified_outlined, size: 17),
                      label: Text('مكتملة ومعتمدة'),
                    ),
                  if (_canReviewTask &&
                      !_saving &&
                      [
                        'submitted',
                        'report_submitted',
                      ].contains(_task?['status'])) ...[
                    FilledButton.icon(
                      onPressed: () => _reviewTask('approved'),
                      icon: const Icon(Icons.verified_outlined),
                      label: const Text('اعتماد الإدارة'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _reviewTask('returned'),
                      icon: const Icon(Icons.replay_outlined),
                      label: const Text('إعادة للموظف'),
                    ),
                  ],
                ],
              ),
            ],
          ),
  );
}

class SignatureCapture extends StatefulWidget {
  const SignatureCapture({
    super.key,
    required this.strokes,
    required this.enabled,
    required this.onChanged,
  });
  final List<String> strokes;
  final bool enabled;
  final ValueChanged<List<String>> onChanged;
  @override
  State<SignatureCapture> createState() => _SignatureCaptureState();
}

class _SignatureCaptureState extends State<SignatureCapture> {
  late List<String> paths;
  List<Offset> active = [];
  @override
  void initState() {
    super.initState();
    paths = [...widget.strokes];
  }

  @override
  void didUpdateWidget(covariant SignatureCapture oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed =
        oldWidget.strokes.length != widget.strokes.length ||
        oldWidget.strokes.asMap().entries.any(
          (entry) => entry.value != widget.strokes[entry.key],
        );
    if (changed) {
      paths = [...widget.strokes];
      active = [];
    }
  }

  String _encode(List<Offset> p) => p.isEmpty
      ? ''
      : 'M ${p.first.dx.toStringAsFixed(1)} ${p.first.dy.toStringAsFixed(1)}' +
            p
                .skip(1)
                .map(
                  (x) =>
                      ' L ${x.dx.toStringAsFixed(1)} ${x.dy.toStringAsFixed(1)}',
                )
                .join();
  @override
  Widget build(BuildContext c) => Container(
    height: 170,
    decoration: BoxDecoration(
      border: Border.all(color: Colors.grey),
      borderRadius: BorderRadius.circular(8),
    ),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: widget.enabled
          ? (d) => setState(() => active = [d.localPosition])
          : null,
      onPanUpdate: widget.enabled
          ? (d) => setState(() => active = [...active, d.localPosition])
          : null,
      onPanEnd: widget.enabled
          ? (_) {
              final p = _encode(active);
              if (p.isNotEmpty && paths.length < 200) {
                paths = [...paths, p];
                widget.onChanged(paths);
              }
              setState(() => active = []);
            }
          : null,
      child: CustomPaint(
        painter: SignaturePainter([
          ...paths,
          if (active.isNotEmpty) _encode(active),
        ]),
        size: Size.infinite,
      ),
    ),
  );
}

class SignaturePainter extends CustomPainter {
  SignaturePainter(this.paths);
  final List<String> paths;
  @override
  void paint(Canvas c, Size s) {
    final p = Paint()
      ..color = Colors.black
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final x in paths) {
      final n = RegExp(r'\d+(?:\.\d+)?')
          .allMatches(x)
          .map((m) => double.parse(m.group(0)!))
          .toList();
      if (n.length < 2) continue;
      final q = Path()..moveTo(n[0], n[1]);
      for (var i = 2; i + 1 < n.length; i += 2) q.lineTo(n[i], n[i + 1]);
      c.drawPath(q, p);
    }
  }

  @override
  bool shouldRepaint(covariant SignaturePainter o) => true;
}
