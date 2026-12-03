import 'dart:convert';
import 'dart:typed_data';


import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme.dart';
import '../../shared/app_shell.dart';
import '../../shared/user_error_messages.dart';
import '../../shared/form_widgets.dart';
import '../../shared/ui_labels.dart';
import '../../shared/report_pdf_theme.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, this.initialFilter});

  final String? initialFilter;
  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final _client = Supabase.instance.client;
  bool _busy = true;
  String? _error;
  String? _submissionError;
  String? _roleReportError;
  List<Map<String, dynamic>> _rows = [];
  List<Map<String, dynamic>> _submissionRows = [];
  List<Map<String, dynamic>> _roleReportRows = [];
  Map<String, Map<String, dynamic>> _tasksById = {};
  Map<String, String> _employeeNames = {};
  Map<String, Map<String, dynamic>> _snapshotsById = {};
  Map<String, Map<String, String>> _submissionFieldLabels = {};
  Map<String, Map<String, String>> _submissionFieldLabelsByVersion = {};
  Map<String, Map<String, Map<String, dynamic>>> _submissionFieldMetaByVersion = {};
  bool _canRead = false;
  bool _canReview = false;
  bool _canReviewRoleReports = false;
  bool _canReviewSubmissions = false;
  bool _canApproveSubmissions = false;
  bool _canFilterEmployees = false;
  String _employeeFilter = 'all';
  final Set<String> _saving = {};
  final Set<String> _openingAttachments = {};
  final Map<String, Uint8List> _submissionAttachmentCache = {};
  String _filter = 'all';
  String _stream = 'tasks';
  bool _filtersExpanded = false;
  final _searchController = TextEditingController();
  String _search = '';
  final Map<String, TextEditingController> _submissionNotes = {};

  @override
  void initState() {
    super.initState();
    const supportedFilters = {
      'all',
      'submitted',
      'reviewed',
      'approved',
      'returned',
      'rejected',
    };
    if (supportedFilters.contains(widget.initialFilter)) {
      _filter = widget.initialFilter!;
    }
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    for (final controller in _submissionNotes.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _resetFilters() {
    setState(() {
      _filter = 'all';
      _employeeFilter = 'all';
      _search = '';
      _searchController.clear();
    });
  }

  List<Map<String, dynamic>> _maps(Object? value) => value is List
      ? value
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList()
      : <Map<String, dynamic>>[];

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _busy = true;
        _error = null;
        _submissionError = null;
        _roleReportError = null;
      });
    }
    try {
      final rawProfile = await _client.rpc('mobile_my_profile');
      final root = rawProfile is Map ? rawProfile : const <dynamic, dynamic>{};
      final employee = root['employee'];
      final rawPermissions = employee is Map ? employee['permissions'] : null;
      final organizationId = employee is Map
          ? (employee['institutionId'] ??
                  employee['institution_id'] ??
                  employee['organization_id'])
              ?.toString() ??
              ''
          : '';
      final permissions = rawPermissions is List
          ? rawPermissions.map((e) => e.toString()).toSet()
          : <String>{};
      _canRead =
          permissions.contains('reports.read_all') ||
          permissions.contains('tasks.review') ||
          permissions.contains('tasks.manage') ||
          permissions.contains('report_submissions.review') ||
          permissions.contains('report_submissions.approve');
      _canReview =
          permissions.contains('tasks.review') ||
          permissions.contains('tasks.manage');
      _canReviewRoleReports =
          permissions.contains('tasks.review') ||
          permissions.contains('reports.read_all');
      _canReviewSubmissions = permissions.contains('report_submissions.review');
      _canApproveSubmissions = permissions.contains(
        'report_submissions.approve',
      );
      _canFilterEmployees = permissions.contains('tasks.manage') ||
          permissions.contains('tasks.review') ||
          permissions.contains('reports.read_all') ||
          permissions.contains('report_submissions.review') ||
          permissions.contains('report_submissions.approve');
      if (!_canRead) {
        _rows = [];
        _submissionRows = [];
        _roleReportRows = [];
      } else {
        final data = await _client
            .from('task_reports')
            .select(
              'id,task_id,submitted_by,report_form_snapshot_id,status,submitted_at,review_note,values',
            )
            .order('submitted_at', ascending: false)
            .limit(100);
        _rows = _maps(data);
        try {
          final contextRows = await Future.wait<dynamic>([
            _client
                .from('tasks')
                .select('id,title,assigned_to,due_at,status,report_required,report_form_snapshot_id,report_submitted_at,updated_at')
                .eq('organization_id', organizationId)
                .isFilter('deleted_at', null)
                .limit(1000),
            _client
                .from('organization_memberships')
                .select('user_id,display_name,employee_no')
                .eq('organization_id', organizationId)
                .eq('is_active', true)
                .limit(500),
            _client
                .from('task_report_form_snapshots')
                .select('id,task_id,title,schema')
                .limit(1000),
          ]);
          _tasksById = {
            for (final task in _maps(contextRows[0]))
              if (task['id'] != null) task['id'].toString(): task,
          };
          // Optional-report tasks are reviewed as tasks, not as reports.
          // Add a presentation row only; no task_reports row is created.
          for (final task in _maps(contextRows[0])) {
            if (task['report_required'] == false &&
                task['status'] == 'report_submitted' &&
                task['report_form_snapshot_id'] == null) {
              _rows.add({
                'id': task['id'],
                'task_id': task['id'],
                'submitted_by': task['assigned_to'],
                'status': 'submitted',
                'values': <String, dynamic>{},
                'submitted_at': task['report_submitted_at'] ?? task['updated_at'],
                '_source': 'no_report_task',
              });
            }
          }
          _employeeNames = {
            for (final member in _maps(contextRows[1]))
              if (member['user_id'] != null)
                member['user_id'].toString():
                    (member['display_name'] ?? member['employee_no'] ?? 'موظف')
                        .toString(),
          };
          _snapshotsById = {
            for (final snapshot in _maps(contextRows[2]))
              if (snapshot['id'] != null)
                snapshot['id'].toString(): snapshot,
          };
        } catch (_) {
          _tasksById = {};
          _employeeNames = {};
          _snapshotsById = {};
        }
        try {
          final submissions = await _client
              .from('report_submissions')
              .select(
                'id,form_id,employee_id,employee_name,branch_name,report_date,answers,status,review_note,reviewed_by_name,approved_by_name,created_at,submitted_at,form:report_form_templates(title)',
              )
              .order('report_date', ascending: false)
              .limit(200);
          _submissionRows = _maps(submissions).map((row) {
            final employeeId = row['employee_id']?.toString() ?? '';
            final storedName = row['employee_name']?.toString().trim() ?? '';
            return {
              ...row,
              if (storedName.isEmpty && employeeId.isNotEmpty)
                'employee_name': _employeeNames[employeeId] ?? 'موظف غير معروف',
            };
          }).toList();
          try {
            final dynamicRows = _maps(await _client
                .from('employee_dynamic_reports')
                .select('id,template_id,version_id,employee_user_id,role_code,branch_id,report_date,values,status,review_note,created_at,submitted_at,template:report_form_templates(title)')
                .eq('organization_id', organizationId)
                .order('submitted_at', ascending: false)
                .limit(200));
            _submissionRows.addAll(dynamicRows.map((row) => {
                  ...row,
                  '_source': 'dynamic',
                  'form_id': row['template_id'],
                  'employee_name': _employeeNames[row['employee_user_id']?.toString()] ?? 'موظف',
                  'branch_name': 'غير محدد',
                  'answers': row['values'],
                  'form_title': row['template'] is Map ? row['template']['title'] : null,
                  'created_at': row['created_at'],
                  'submitted_at': row['submitted_at'],
                }));
          } catch (_) {
            // لا نمنع عرض مسار report_submissions إذا كانت بنية المسار الديناميكي غير منشورة.
          }
          _submissionFieldLabels = {};
          _submissionFieldLabelsByVersion = {};
          _submissionFieldMetaByVersion = {};
          try {
            final formIds = _submissionRows
                .map((row) => row['form_id']?.toString() ?? '')
                .where((id) => id.isNotEmpty)
                .toSet()
                .toList();
            if (formIds.isNotEmpty) {
              final versions = _maps(await _client
                  .from('report_form_versions')
                  .select('id,template_id,version_no,status,approved_by,approved_at')
                  .inFilter('template_id', formIds)
                  .order('version_no', ascending: false)
                  .limit(1000));
              final latestPublished = <String, Map<String, dynamic>>{};
              for (final version in versions) {
                final templateId = version['template_id']?.toString() ?? '';
                if (templateId.isNotEmpty &&
                    version['status'] == 'published' &&
                    !latestPublished.containsKey(templateId)) {
                  latestPublished[templateId] = version;
                }
              }
              final versionIds = versions
                  .map((version) => version['id']?.toString() ?? '')
                  .where((id) => id.isNotEmpty)
                  .toList();
              if (versionIds.isNotEmpty) {
                final fields = _maps(await _client
                    .from('report_form_version_fields')
                    .select('version_id,field_key,label,sort_order,field_type,config')
                    .inFilter('version_id', versionIds)
                    .order('sort_order')
                    .limit(5000));
                final labelsByVersion = <String, Map<String, String>>{};
                final metaByVersion = <String, Map<String, Map<String, dynamic>>>{};
                for (final field in fields) {
                  final versionId = field['version_id']?.toString() ?? '';
                  final key = field['field_key']?.toString() ?? '';
                  final label = field['label']?.toString().trim() ?? '';
                  if (versionId.isNotEmpty && key.isNotEmpty) {
                    final labels = labelsByVersion.putIfAbsent(versionId, () => {});
                    final meta = metaByVersion.putIfAbsent(versionId, () => {});
                    if (label.isNotEmpty) labels[key] = label;
                    meta[key] = field;
                    // بعض التقارير القديمة حفظت الإجابات بمفتاح رقمي بدل
                    // field_key. اربط الرقم بترتيب الحقل، مع إبقاء المفتاح
                    // الصريح هو الأولوية عند وجوده.
                    final order = int.tryParse('${field['sort_order'] ?? ''}');
                    if (order != null) {
                      if (label.isNotEmpty) {
                        labels.putIfAbsent('$order', () => label);
                        labels.putIfAbsent('${order + 1}', () => label);
                      }
                      meta.putIfAbsent('$order', () => field);
                      meta.putIfAbsent('${order + 1}', () => field);
                    }
                  }
                }
                _submissionFieldLabelsByVersion = labelsByVersion;
                _submissionFieldMetaByVersion = metaByVersion;
                for (final entry in latestPublished.entries) {
                  final versionId = entry.value['id']?.toString() ?? '';
                  final labels = labelsByVersion[versionId];
                  if (labels != null) _submissionFieldLabels[entry.key] = labels;
                }
              }
            }
          } catch (_) {
            // لا نوقف عرض التقرير عند تعذر تحميل تعريف الحقول.
          }
          _submissionError = null;
        } catch (_) {
          _submissionRows = [];
          _submissionError = 'تعذر تحميل التقارير المستقلة من قاعدة البيانات. تحقق من الاتصال وسياسات الوصول ثم حدّث القائمة.';
        }
        try {
          final roleReports = await _client
              .from('employee_role_reports')
              .select(
                'id,organization_id,employee_user_id,role_code,branch_id,report_date,report_title,values,status,submitted_at,review_note',
              )
              .order('submitted_at', ascending: false)
              .limit(200);
          _roleReportRows = _maps(roleReports);
          _roleReportError = null;
        } catch (_) {
          _roleReportRows = [];
          _roleReportError = 'تعذر تحميل تقارير الأدوار اليومية. تحقق من الاتصال وسياسات الوصول ثم حدّث القائمة.';
        }
        if (_stream == 'tasks' &&
            _rows.isEmpty &&
            (_submissionRows.isNotEmpty || _roleReportRows.isNotEmpty)) {
          _stream = _submissionRows.isNotEmpty ? 'submissions' : 'role_reports';
        }
      }
      _error = null;
    } catch (_) {
      _error = 'تعذر تحميل تقارير المهام. تحقق من الاتصال وصلاحيات حسابك.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _safeId(Object? raw) {
    final id = raw?.toString() ?? '';
    if (id.isEmpty) return 'غير متاح';
    return id.length <= 8 ? id : '${id.substring(0, 8)}…';
  }

  Map<String, dynamic>? _taskFor(Map<String, dynamic> row) {
    final id = row['task_id']?.toString();
    return id == null ? null : _tasksById[id];
  }

  String _employeeForTask(Map<String, dynamic> row) {
    final explicitName = row['employee_name']?.toString().trim() ?? '';
    if (explicitName.isNotEmpty && explicitName != 'غير محدد') return explicitName;
    final employeeId = row['employee_id']?.toString();
    final employeeName = employeeId == null ? null : _employeeNames[employeeId];
    if (employeeName != null && employeeName.trim().isNotEmpty) return employeeName;
    final task = _taskFor(row);
    final assignedId = task?['assigned_to']?.toString();
    final submittedId = row['submitted_by']?.toString();
    final assignedName = assignedId == null ? null : _employeeNames[assignedId];
    final submittedName =
        submittedId == null ? null : _employeeNames[submittedId];
    final knownName = assignedName ?? submittedName;
    if (knownName != null && knownName.trim().isNotEmpty) return knownName;
    return (assignedId ?? submittedId ?? '').isEmpty
        ? 'غير محدد'
        : 'موظف غير معروف';
  }

  String _formattedDate(Object? value) {
    final raw = value?.toString().trim() ?? '';
    if (raw.isEmpty) return 'غير متاح';
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) return raw;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    final local = parsed.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${formatArabicTime(local)}';
  }

  String _snapshotTitle(Map<String, dynamic> row) {
    final snapshotId = row['report_form_snapshot_id']?.toString();
    final snapshot = snapshotId == null ? null : _snapshotsById[snapshotId];
    final title = snapshot?['title']?.toString().trim() ?? '';
    return title.isEmpty ? 'تقرير المهمة' : title;
  }

  String _label(Map<String, dynamic> row) {
    final explicitTitle = row['report_title'] ?? row['form_title'];
    if (explicitTitle is String && explicitTitle.trim().isNotEmpty) {
      return explicitTitle.trim();
    }
    final template = row['template'];
    if (template is Map && '${template['title'] ?? ''}'.trim().isNotEmpty) {
      return '${template['title']}'.trim();
    }
    final task = _taskFor(row);
    if (task == null) {
      return row['task_id'] == null
          ? 'تقرير مستقل'
          : 'تقرير المهمة ${_safeId(row['task_id'])}';
    }
    return task['title']?.toString().trim().isNotEmpty == true
        ? task['title'].toString()
        : 'مهمة ${_safeId(row['task_id'])}';
  }

  String _statusLabel(String status) => UiLabels.reportStatus(status);

  static const Map<String, String> _technicalReportFieldLabels = {
    'notes': 'ملاحظات',
    'note': 'ملاحظة',
    'actual_result': 'النتيجة الفعلية',
    'execution_status': 'حالة التنفيذ',
    'execution_date': 'تاريخ التنفيذ',
    'execution_time': 'وقت التنفيذ',
    'evidence_completion': 'إثبات الإنجاز',
    'completion_evidence': 'إثبات الإنجاز',
    'task_result': 'نتيجة المهمة',
    'result': 'النتيجة',
    'status': 'الحالة',
    'priority': 'الأولوية',
    'due_at': 'موعد الاستحقاق',
    'start_time': 'وقت البدء',
    'end_time': 'وقت الانتهاء',
    'attachments': 'المرفقات',
    'attachment': 'المرفق',
    'signature': 'التوقيع',
    'employee_signature': 'توقيع الموظف',
  };

  String _reportFieldLabel(Map<String, dynamic> row, Object? key) {
    final rawKey = key?.toString() ?? '';
    final schemaLabel = _taskReportFieldLabel(row, rawKey);
    if (schemaLabel != 'حقل التقرير') return schemaLabel;
    return _technicalReportFieldLabels[rawKey] ?? rawKey;
  }

  bool _isLeftToRightPdfValue(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return false;
    // File names, identifiers, URLs and JSON-like values must not be reordered
    // by the RTL paragraph direction.
    return RegExp(r'^[\x00-\x7F]+$').hasMatch(trimmed) &&
        (trimmed.contains(RegExp(r'[A-Za-z0-9_.:/\\-]')) ||
            trimmed.contains('{') ||
            trimmed.contains('['));
  }

  String _pdfFileName(List<Map<String, dynamic>> rows) {
    final titles = rows.map(_label).map((value) => value.trim()).where((value) => value.isNotEmpty).toSet();
    final title = titles.length == 1 ? titles.single : 'تقارير الموظفين';
    final safe = title
        .replaceAll(RegExp(r'[\\/:*?"<>|\n\r]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return '${safe.isEmpty ? 'تقارير الموظفين' : safe}.pdf';
  }

  Widget _statusBadge(String status) {
    final color = switch (status) {
      'approved' => Colors.green,
      'returned' || 'rejected' => Colors.deepOrange,
      'submitted' || 'reviewed' => Colors.indigo,
      'draft' => Colors.amber.shade800,
      _ => AppColors.muted,
    };
    return Chip(
      avatar: Icon(Icons.circle, size: 10, color: color),
      label: Text(_statusLabel(status)),
      labelStyle: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 11),
      backgroundColor: color.withAlpha(24),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }

  bool _matchesSearch(Map<String, dynamic> row) {
    final query = _search.trim().toLowerCase();
    if (query.isEmpty) return true;
    final values = <Object?>[
      row['id'],
      row['task_id'],
      row['employee_name'],
      row['branch_name'],
      row['role_code'],
      row['report_title'],
      row['report_date'],
      row['status'],
      row['values'],
      row['answers'],
      _label(row),
      _employeeForTask(row),
      _taskFor(row)?['due_at'],
    ];
    return values.any(
      (value) => value.toString().toLowerCase().contains(query),
    );
  }

  String _readableExportText(List<Map<String, dynamic>> rows) {
    final buffer = StringBuffer('تقارير الموظفين\n\n');
    for (var index = 0; index < rows.length; index++) {
      final row = rows[index];
      buffer
        ..writeln('تقرير ${index + 1}')
        ..writeln('العنوان: ${_label(row)}')
        ..writeln('الموظف: ${_employeeForTask(row)}')
        ..writeln('التاريخ: ${_formattedDate(row['submitted_at'] ?? row['report_date'])}')
        ..writeln('الحالة: ${_statusLabel(row['status']?.toString() ?? '')}');
      final values = row['values'] ?? row['answers'];
      if (values is Map) {
        for (final entry in values.entries) {
          buffer.writeln('${_pdfSubmissionFieldLabel(row, entry.key)}: ${_displayValue(entry.value)}');
        }
      }
      buffer.writeln();
    }
    return buffer.toString();
  }

  Future<void> _copyReports(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا توجد تقارير مطابقة للتصدير.')),
      );
      return;
    }
    await Clipboard.setData(
      ClipboardData(text: _readableExportText(rows)),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم نسخ ${rows.length} تقرير إلى الحافظة بصيغة مقروءة.'),
        ),
      );
    }
  }

  Future<Uint8List?> _buildPdfBytes(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return null;
    final reportTheme = await ReportPdfTheme.load();
    final document = pw.Document(theme: await ReportPdfTheme.pdfTheme());
    document.addPage(
      pw.MultiPage(
        margin: const pw.EdgeInsets.fromLTRB(28, 24, 28, 30),
        build: (context) => [
          reportTheme.header('تقارير الموظفين', status: 'تصدير جماعي'),
          pw.SizedBox(height: 8),
          for (var index = 0; index < rows.length; index++) ...[
            _pdfReportBlock(rows[index], index + 1, reportTheme),
            pw.SizedBox(height: 12),
          ],
        ],
        footer: (context) => reportTheme.footer(context),
      ),
    );
    return document.save();
  }

  pw.Widget _pdfReportBlock(
    Map<String, dynamic> row,
    int number,
    ReportPdfTheme reportTheme,
  ) {
    final rawValues = row['values'] ?? row['answers'];
    final entries = rawValues is Map ? rawValues.entries.toList() : <MapEntry>[];
    final content = <pw.Widget>[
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
                '$number',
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
                _pdfSafeText(_label(row)),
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
      _pdfReportMetaTable(row, reportTheme),
    ];
    final normalFields = <pw.Widget>[];
    void flushNormalFields() {
      if (normalFields.isEmpty) return;
      for (var i = 0; i < normalFields.length; i += 2) {
        final right = normalFields[i];
        final left = i + 1 < normalFields.length ? normalFields[i + 1] : pw.SizedBox();
        content.add(pw.Table(
          border: pw.TableBorder.all(color: ReportPdfTheme.officialBorder, width: .45),
          columnWidths: const {0: pw.FlexColumnWidth(1), 1: pw.FlexColumnWidth(1)},
          // PDF tables paint children from left to right. The first report
          // field must therefore be the visual right-hand field in Arabic.
          children: [pw.TableRow(children: [left, right])],
        ));
      }
      normalFields.clear();
    }
    for (final entry in entries) {
      final key = entry.key;
      final value = entry.value;
      final meta = _submissionFieldMeta(row, key);
      if (meta?['field_type'] == 'table' && value is List) {
        flushNormalFields();
        content.add(_pdfComplexField(
          _pdfSubmissionFieldLabel(row, key),
          _pdfSubmissionTable(row, key, value),
        ));
      } else if (reportPdfIsSignature(value)) {
        flushNormalFields();
        content.add(_pdfComplexField(
          _pdfSubmissionFieldLabel(row, key),
          pw.Container(
            padding: const pw.EdgeInsets.all(6),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromHex('#FBFCFE'),
              border: pw.Border.all(color: ReportPdfTheme.officialBorder, width: .5),
              borderRadius: pw.BorderRadius.circular(5),
            ),
            child: reportPdfSignatureWidget(value),
          ),
        ));
      } else {
        normalFields.add(_pdfFieldCell(
          _pdfSubmissionFieldLabel(row, key),
          _displayValue(value),
        ));
      }
    }
    flushNormalFields();
    if (entries.isEmpty) {
      content.add(_pdfComplexField('البيانات', _pdfTextBox('لا توجد بيانات مدخلة.')));
    }
    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.Container(
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: reportTheme.primary, width: .8),
          borderRadius: pw.BorderRadius.circular(8),
        ),
        child: pw.ClipRRect(
          horizontalRadius: 8,
          verticalRadius: 8,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: content,
          ),
        ),
      ),
    );
  }

  pw.Widget _pdfReportMetaTable(
    Map<String, dynamic> row,
    ReportPdfTheme reportTheme,
  ) {
    // The PDF table is laid out left-to-right by the PDF engine even inside
    // Directionality. Build each visual row in reverse order so the right
    // column is always: employee/status, while the left column is:
    // date/branch. This matches the Arabic report reading order.
    final rightColumn = <List<String>>[
      if (reportTheme.settings.reportShowEmployee)
        ['الموظف', _employeeForTask(row)],
      if (reportTheme.settings.reportShowStatus)
        ['الحالة', _statusLabel(row['status']?.toString() ?? '')],
    ];
    final leftColumn = <List<String>>[
      if (reportTheme.settings.reportShowExportDate)
        ['التاريخ', _formattedDate(row['submitted_at'] ?? row['report_date'])],
      if ((row['branch_name']?.toString().trim() ?? '').isNotEmpty)
        ['الفرع', row['branch_name'].toString()],
    ];
    final rowCount = rightColumn.length > leftColumn.length
        ? rightColumn.length
        : leftColumn.length;
    final rows = <pw.TableRow>[];
    for (var i = 0; i < rowCount; i++) {
      rows.add(pw.TableRow(children: [
        i < leftColumn.length
            ? _pdfMetaCell(leftColumn[i][0], leftColumn[i][1])
            : pw.SizedBox(),
        i < rightColumn.length
            ? _pdfMetaCell(rightColumn[i][0], rightColumn[i][1])
            : pw.SizedBox(),
      ]));
    }
    return pw.Table(
      border: pw.TableBorder.all(color: ReportPdfTheme.officialBorder, width: .45),
      columnWidths: const {0: pw.FlexColumnWidth(1), 1: pw.FlexColumnWidth(1)},
      children: rows,
    );
  }

  pw.Widget _pdfMetaCell(String label, String value) => pw.Container(
    padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    color: PdfColor.fromHex('#F3F7FC'),
    child: pw.Row(
      children: [
        pw.Expanded(
          child: pw.Container(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              _pdfSafeText(value),
              textDirection: pw.TextDirection.rtl,
              textAlign: pw.TextAlign.right,
              style: const pw.TextStyle(fontSize: 8.5),
            ),
          ),
        ),
        pw.SizedBox(width: 5),
        pw.Text(_pdfSafeText('$label:'), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: ReportPdfTheme.officialNavy)),
      ],
    ),
  );

  pw.Widget _pdfFieldCell(String label, String value) => pw.Container(
    padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Text(_pdfSafeText(label), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: ReportPdfTheme.officialNavy)),
        pw.SizedBox(height: 3),
        pw.Container(
          width: double.infinity,
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            _pdfSafeText(value.trim().isEmpty ? '—' : value),
            textDirection: _isLeftToRightPdfValue(value) ? pw.TextDirection.ltr : pw.TextDirection.rtl,
            textAlign: pw.TextAlign.right,
            style: const pw.TextStyle(fontSize: 9),
          ),
        ),
      ],
    ),
  );

  pw.Widget _pdfComplexField(String label, pw.Widget child) => pw.Container(
    padding: const pw.EdgeInsets.all(8),
    decoration: pw.BoxDecoration(color: PdfColors.white, border: pw.Border(bottom: pw.BorderSide(color: ReportPdfTheme.officialBorder, width: .45))),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Text(_pdfSafeText(label), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: ReportPdfTheme.officialNavy)),
        pw.SizedBox(height: 5),
        child,
      ],
    ),
  );

  pw.Widget _pdfTextBox(String value) => pw.Container(
    padding: const pw.EdgeInsets.all(7),
    decoration: pw.BoxDecoration(color: PdfColor.fromHex('#FBFCFE'), border: pw.Border.all(color: ReportPdfTheme.officialBorder, width: .5), borderRadius: pw.BorderRadius.circular(5)),
    child: pw.Container(
      width: double.infinity,
      alignment: pw.Alignment.centerRight,
      child: pw.Text(_pdfSafeText(value), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: const pw.TextStyle(fontSize: 9)),
    ),
  );

  Future<void> _savePdf(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا توجد تقارير مطابقة للتصدير.')));
      return;
    }
    try {
      final bytes = await _buildPdfBytes(rows);
      if (bytes == null || bytes.isEmpty) throw Exception('pdf_empty');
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
                pdfFileName: _pdfFileName(rows),
                build: (_) async => bytes,
              ),
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر فتح معاينة PDF. حاول مرة أخرى.')));
    }
  }

  Future<void> _sharePdf(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا توجد تقارير مطابقة للمشاركة.')));
      return;
    }
    try {
      final bytes = await _buildPdfBytes(rows);
      if (bytes == null || bytes.isEmpty) throw Exception('pdf_empty');
      try {
        await Printing.sharePdf(bytes: bytes, filename: _pdfFileName(rows));
      } catch (_) {
        // بعض إصدارات Android لا تتعامل مع اسم ملف عربي في Intent المشاركة.
        await Printing.sharePdf(bytes: bytes, filename: 'dounhi_report.pdf');
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذرت مشاركة ملف PDF. حاول مرة أخرى.')));
    }
  }

  Future<void> _review(Map<String, dynamic> row, String decision) async {
    final id = row['id']?.toString();
    if (id == null || id.isEmpty || _saving.contains(id)) return;
    final isFormReport = row['report_form_snapshot_id'] != null;
    final noteController = TextEditingController(
      text: row['review_note']?.toString() ?? '',
    );
    final isReturn = decision == 'returned' || decision == 'rejected';
    final note = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(isReturn ? 'إعادة التقرير للموظف' : 'اعتماد التقرير'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isReturn
                  ? 'اكتب سبب الإعادة ليتمكن الموظف من استكمال التقرير.'
                  : 'يمكنك إضافة ملاحظة للمراجعة (اختياري).',
              textAlign: TextAlign.right,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteController,
              autofocus: true,
              maxLines: 4,
              textAlign: TextAlign.right,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'ملاحظة المراجعة',
              ),
            ),
          ],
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
    );
    noteController.dispose();
    if (note == null || !mounted) return;
    if (isReturn && note.trim().isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('اكتب سبب إعادة التقرير.')));
      return;
    }
    setState(() {
      _saving.add(id);
      _error = null;
    });
    try {
      if (isFormReport) {
        await _client.rpc(
          'mobile_review_task_form_report',
          params: {
            'p_report_id': id,
            'p_decision': decision,
            'p_note': note.trim().isEmpty ? null : note.trim(),
          },
        );
      } else {
        await _client.rpc(
          'mobile_review_task',
          params: {
            'p_task_id': row['task_id'],
            'p_decision': decision,
            'p_note': note.trim().isEmpty ? null : note.trim(),
          },
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isReturn ? 'تمت إعادة التقرير للموظف.' : 'تم اعتماد التقرير.',
          ),
        ),
      );
      await _load();
    } catch (_) {
      if (mounted)
        setState(
          () => _error = 'تعذر تنفيذ المراجعة. قد لا تملك الصلاحية المطلوبة أو ربما تغيرت حالة التقرير؛ حدّث القائمة وحاول مجددًا.',
        );
    } finally {
      if (mounted) setState(() => _saving.remove(id));
    }
  }

  Future<void> _changeSubmissionStatus(
    Map<String, dynamic> row,
    String status,
  ) async {
    final id = row['id']?.toString();
    if (id == null || id.isEmpty || _saving.contains(id)) return;
    final note =
        (_submissionNotes[id]?.text ?? row['review_note']?.toString() ?? '')
            .trim();
    if (status == 'returned' && note.isEmpty) {
      setState(() => _submissionError = 'اكتب سبب إعادة التقرير.');
      return;
    }
    setState(() {
      _saving.add(id);
      _submissionError = null;
    });
    try {
      await _client
          .from('report_submissions')
          .update({'status': status, 'review_note': note.isEmpty ? null : note})
          .eq('id', id)
          .select('id')
          .single();
      if (!mounted) return;
      final message = status == 'reviewed'
          ? 'تمت المراجعة وإحالة التقرير للاعتماد.'
          : status == 'approved'
          ? 'تم الاعتماد النهائي.'
          : 'تمت إعادة التقرير للموظف.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      await _load();
    } catch (_) {
      if (mounted)
        setState(
          () => _submissionError = 'تعذر تنفيذ الإجراء؛ قد تمنع سياسات قاعدة البيانات الحفظ أو لا تملك الصلاحية، أو ربما تغيرت حالة التقرير. حدّث القائمة وحاول مجددًا.',
        );
    } finally {
      if (mounted) setState(() => _saving.remove(id));
    }
  }

  Future<void> _reviewRoleReport(
    Map<String, dynamic> row,
    String decision,
  ) async {
    final id = row['id']?.toString();
    if (id == null || id.isEmpty || _saving.contains(id)) return;
    final isReturn = decision == 'returned';
    final noteController = TextEditingController(
      text: row['review_note']?.toString() ?? '',
    );
    final note = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          isReturn ? 'إعادة تقرير الدور للموظف' : 'اعتماد تقرير الدور',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isReturn
                  ? 'اكتب سبب الإعادة (حرفان على الأقل) ليتمكن الموظف من استكمال التقرير.'
                  : 'يمكنك إضافة ملاحظة للمراجعة (اختياري).',
              textAlign: TextAlign.right,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteController,
              autofocus: true,
              maxLines: 4,
              textAlign: TextAlign.right,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'ملاحظة المراجعة',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () {
              final value = noteController.text.trim();
              if (isReturn && value.length < 2) return;
              Navigator.pop(dialogContext, value);
            },
            child: Text(isReturn ? 'تأكيد الإعادة' : 'تأكيد الاعتماد'),
          ),
        ],
      ),
    );
    noteController.dispose();
    if (note == null || !mounted) return;
    if (isReturn && note.trim().length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اكتب سبب الإعادة بحرفين على الأقل.')),
      );
      return;
    }
    setState(() {
      _saving.add(id);
      _roleReportError = null;
    });
    try {
      await _client.rpc(
        'review_employee_role_report',
        params: {
          'p_report_id': id,
          'p_decision': decision,
          'p_note': note.trim().isEmpty ? null : note.trim(),
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isReturn
                ? 'تمت إعادة تقرير الدور للموظف.'
                : 'تم اعتماد تقرير الدور.',
          ),
        ),
      );
      await _load();
    } catch (_) {
      if (mounted)
        setState(
          () => _roleReportError = 'تعذر تنفيذ مراجعة تقرير الدور. تحقق من الصلاحية أو حالة التقرير، ثم حدّث القائمة وحاول مجددًا.',
        );
    } finally {
      if (mounted) setState(() => _saving.remove(id));
    }
  }

  bool _pastDraftDeadline(Map<String, dynamic> row) {
    final raw = row['created_at'] ?? row['submitted_at'];
    final created = raw == null ? null : DateTime.tryParse(raw.toString());
    return created != null && DateTime.now().toUtc().isAfter(
      created.toUtc().add(const Duration(hours: 24)),
    );
  }

  Future<void> _finalizeDraft(Map<String, dynamic> row) async {
    final id = row['id']?.toString();
    if (id == null || id.isEmpty || _saving.contains(id)) return;
    final isDynamic = row['_source'] == 'dynamic';
    if (isDynamic ? !_canReview : !_canReviewSubmissions) return;
    if (!_pastDraftDeadline(row)) {
      setState(() => _submissionError = 'لا يمكن الترحيل النيابي قبل مرور 24 ساعة على إنشاء المسودة.');
      return;
    }
    setState(() {
      _saving.add(id);
      _submissionError = null;
    });
    try {
      await _client.rpc(
        isDynamic ? 'finalize_employee_dynamic_report' : 'finalize_report_submission',
        params: {'p_report_id': id},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم ترحيل التقرير نهائيًا نيابةً عن الموظف وإحالته للمراجعة.')),
      );
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() => _submissionError = 'تعذر الترحيل النهائي النيابي: ${userErrorMessage(error, fallback: 'تحقق من صلاحية التقرير وحالته ثم حاول مرة أخرى.')}');
      }
    } finally {
      if (mounted) setState(() => _saving.remove(id));
    }
  }

  String _displayValue(Object? value) {
    if (value == null) return '—';
    if (value is bool) return value ? 'نعم' : 'لا';
    if (reportPdfIsAttachment(value)) {
      return reportPdfAttachmentText(value);
    }
    if (value is String) {
      final raw = value.trim();
      final parsedDate = DateTime.tryParse(raw);
      if (parsedDate != null) {
        final local = parsedDate.toLocal();
        return formatArabicDateTime(local);
      }
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map || decoded is List) return _displayValue(decoded);
      } catch (_) {}
      return value;
    }
    if (value is Map &&
        (value['strokes'] is List ||
            value['signature_attachment_id'] != null ||
            value['signed_at'] != null)) {
      final signedAt = value['signed_at']?.toString().trim() ?? '';
      final dateLabel = signedAt.isEmpty ? '' : ' · ${_displayValue(signedAt)}';
      final signedLabel = value['acknowledged'] == true
          ? 'تم التوقيع والموافقة'
          : 'تم التوقيع';
      return '$signedLabel$dateLabel';
    }
    if (value is Map || value is List) {
      try {
        return const JsonEncoder.withIndent('  ').convert(value);
      } catch (_) {
        return 'قيمة غير قابلة للعرض';
      }
    }
    return value.toString();
  }

  String _pdfSafeText(String value) {
    return reportPdfSafeText(value);
  }

  String _pdfSubmissionFieldLabel(Map<String, dynamic> row, Object? key) {
    final isDynamic = row['_source'] == 'dynamic' || row['version_id'] != null;
    return isDynamic ? _submissionFieldLabel(row, key) : _reportFieldLabel(row, key);
  }

  String _pdfColumnLabel(String key, List<Map<String, dynamic>> columns) {
    for (final column in columns) {
      if ('${column['key'] ?? column['field_key'] ?? ''}' == key) {
        final label = '${column['label'] ?? ''}'.trim();
        if (label.isNotEmpty) return label;
      }
    }
    final match = RegExp(r'^(?:column|عمود)_?(\d+)$', caseSensitive: false).firstMatch(key);
    return match == null ? key : 'العمود ${match.group(1)}';
  }

  pw.Widget _pdfSubmissionTable(Map<String, dynamic> row, Object? fieldKey, List<dynamic> rawRows) {
    final meta = _submissionFieldMeta(row, fieldKey);
    final config = meta?['config'];
    final columns = config is Map && config['columns'] is List
        ? (config['columns'] as List).whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
        : <Map<String, dynamic>>[];
    final rows = rawRows.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
    final keys = columns.isNotEmpty
        ? columns.map((column) => '${column['key'] ?? column['field_key'] ?? ''}').where((key) => key.isNotEmpty).toList()
        : rows.expand((item) => item.keys.map((key) => '$key')).toSet().toList();
    if (keys.isEmpty) return pw.Text('لا توجد صفوف قابلة للعرض.', textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right);
    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.Table(
        border: pw.TableBorder.all(color: ReportPdfTheme.officialBorder, width: .5),
        children: [
          pw.TableRow(
            decoration: pw.BoxDecoration(color: ReportPdfTheme.officialLightBlue),
            children: [
              for (final key in keys.reversed)
                pw.Padding(
                  padding: const pw.EdgeInsets.all(4),
                  child: pw.Text(_pdfSafeText(_pdfColumnLabel(key, columns)), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8)),
                ),
            ],
          ),
          for (final item in rows)
            pw.TableRow(
              children: [
                for (final key in keys.reversed)
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(4),
                    child: pw.Container(
                      width: double.infinity,
                      alignment: pw.Alignment.centerRight,
                      child: pw.Text(_pdfSafeText(_displayValue(item[key])), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: const pw.TextStyle(fontSize: 8)),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  String _taskReportFieldLabel(Map<String, dynamic> row, Object? key) {
    final snapshotId = row['report_form_snapshot_id']?.toString();
    final schema = snapshotId == null ? null : _snapshotsById[snapshotId]?['schema'];
    if (schema is List) {
      for (final rawField in schema) {
        if (rawField is! Map) continue;
        final field = Map<String, dynamic>.from(rawField);
        final fieldKey = field['key'] ?? field['field_key'];
        if ('$fieldKey' == '$key') {
          final label = field['label']?.toString().trim() ?? '';
          if (label.isNotEmpty) return label;
        }
      }
    }
    return 'حقل التقرير';
  }

  String _submissionFieldLabel(Map<String, dynamic> row, Object? key) {
    final versionId = row['version_id']?.toString() ?? '';
    final formId = row['form_id']?.toString() ?? '';
    final labels = versionId.isNotEmpty
        ? _submissionFieldLabelsByVersion[versionId]
        : _submissionFieldLabels[formId];
    final label = labels?[key.toString()]?.trim() ?? '';
    if (label.isNotEmpty) return label;
    return _technicalReportFieldLabels[key.toString()] ?? 'حقل التقرير';
  }

  Map<String, dynamic>? _submissionFieldMeta(Map<String, dynamic> row, Object? key) {
    final versionId = row['version_id']?.toString() ?? '';
    final dynamicMeta = _submissionFieldMetaByVersion[versionId]?[key.toString()];
    if (dynamicMeta != null) return dynamicMeta;
    final snapshotId = row['report_form_snapshot_id']?.toString() ?? '';
    final schema = snapshotId.isEmpty ? null : _snapshotsById[snapshotId]?['schema'];
    if (schema is List) {
      for (final rawField in schema) {
        if (rawField is! Map) continue;
        final field = Map<String, dynamic>.from(rawField);
        final fieldKey = field['key'] ?? field['field_key'];
        if ('$fieldKey' == '${key ?? ''}') {
          return {
            ...field,
            'field_type': field['field_type'] ?? field['type'] ?? 'short_text',
            'config': field['config'] is Map ? field['config'] : <String, dynamic>{},
          };
        }
      }
    }
    return null;
  }

  Widget _submissionFieldCard(Map<String, dynamic> row, Object? key, Object? value) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.blueGrey.withAlpha(45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _submissionFieldLabel(row, key),
            textDirection: TextDirection.rtl,
            textAlign: TextAlign.right,
            style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.navy),
          ),
          const SizedBox(height: 8),
          _submissionValueWidget(value, row: row, fieldKey: key),
        ],
      ),
    );
  }

  Widget _submissionTableWidget(Map<String, dynamic> row, Object? fieldKey, List<dynamic> rows) {
    final meta = _submissionFieldMeta(row, fieldKey);
    final config = meta?['config'];
    final columns = config is Map && config['columns'] is List ? (config['columns'] as List).whereType<Map>().map((c) => Map<String, dynamic>.from(c)).toList() : <Map<String, dynamic>>[];
    final keys = columns.isNotEmpty ? columns.map((c) => '${c['key'] ?? ''}').where((k) => k.isNotEmpty).toList() : rows.whereType<Map>().expand((r) => r.keys.map((k) => '$k')).toSet().toList();
    if (keys.isEmpty) return const Text('لا توجد صفوف قابلة للعرض.', textAlign: TextAlign.right);
    String columnLabel(String key) {
      final configured = columns.where((c) => '${c['key'] ?? ''}' == key).firstOrNull?['label']?.toString().trim() ?? '';
      if (configured.isNotEmpty) return configured;
      final match = RegExp(r'^(?:column|عمود)_?(\d+)$', caseSensitive: false).firstMatch(key);
      return match == null ? key : 'العمود ${match.group(1)}';
    }
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(border: Border.all(color: Colors.blueGrey.withAlpha(55)), borderRadius: BorderRadius.circular(8)),
      child: Column(
        children: [
          Container(color: AppColors.navy.withAlpha(18), padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7), child: Row(children: [for (final key in keys) Expanded(child: Text(columnLabel(key), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.bold)))])),
          for (final raw in rows.whereType<Map>())
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: Colors.blueGrey.withAlpha(35)))),
              child: Row(children: [for (final key in keys) Expanded(child: Text(_structuredSubmissionText(raw[key]), textAlign: TextAlign.right))]),
            ),
        ],
      ),
    );
  }

  String _structuredSubmissionText(Object? value) {
    if (value is Map) {
      return value.entries
          .map((entry) => '${entry.key}: ${_structuredSubmissionText(entry.value)}')
          .join('، ');
    }
    if (value is List) {
      return value.map(_structuredSubmissionText).join('، ');
    }
    return _displayValue(value);
  }

  String _submissionAttachmentKey(Map<String, dynamic> item) =>
      '${item['id'] ?? item['attachment_id'] ?? item['name'] ?? item['contentBase64']?.hashCode ?? identityHashCode(item)}';

  Future<Uint8List?> _submissionAttachmentBytes(Map<String, dynamic> item) async {
    final key = _submissionAttachmentKey(item);
    final cached = _submissionAttachmentCache[key];
    if (cached != null) return cached;
    try {
      final encoded = '${item['contentBase64'] ?? item['content_base64'] ?? ''}'.trim();
      Uint8List? bytes;
      if (encoded.isNotEmpty) {
        final clean = encoded.contains(',') ? encoded.substring(encoded.indexOf(',') + 1) : encoded;
        bytes = Uint8List.fromList(base64Decode(clean));
      } else {
        final url = '${item['url'] ?? item['publicUrl'] ?? ''}'.trim();
        if (url.startsWith('http://') || url.startsWith('https://')) {
          final response = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
          if (response.statusCode >= 200 && response.statusCode < 300) bytes = response.bodyBytes;
        }
      }
      if (bytes != null && bytes.isNotEmpty) _submissionAttachmentCache[key] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  bool _submissionAttachmentIsImage(Map<String, dynamic> item) {
    final mime = '${item['mimeType'] ?? item['mime_type'] ?? ''}'.toLowerCase();
    final name = '${item['name'] ?? item['file_name'] ?? ''}'.toLowerCase();
    return mime.startsWith('image/') || RegExp(r'\.(png|jpe?g|webp|gif|bmp)$').hasMatch(name);
  }

  bool _submissionAttachmentIsPdf(Map<String, dynamic> item) {
    final mime = '${item['mimeType'] ?? item['mime_type'] ?? ''}'.toLowerCase();
    final name = '${item['name'] ?? item['file_name'] ?? ''}'.toLowerCase();
    return mime == 'application/pdf' || name.endsWith('.pdf');
  }

  Future<void> _openSubmissionAttachment(Map<String, dynamic> item) async {
    final key = _submissionAttachmentKey(item);
    if (_openingAttachments.contains(key)) return;
    setState(() => _openingAttachments.add(key));
    try {
      final bytes = await _submissionAttachmentBytes(item);
      if (!mounted) return;
      if (bytes == null) throw Exception('attachment_download_failed');
      final name = '${item['name'] ?? item['file_name'] ?? 'المرفق'}'.trim();
      if (_submissionAttachmentIsImage(item)) {
        await showDialog<void>(
          context: context,
          useSafeArea: true,
          builder: (dialogContext) => Dialog.fullscreen(
            child: Scaffold(
              appBar: AppBar(
                title: Text(name.isEmpty ? 'معاينة الصورة' : name),
                leading: IconButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
              body: Center(
                child: InteractiveViewer(
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.contain,
                    cacheWidth: (MediaQuery.sizeOf(dialogContext).width *
                            MediaQuery.devicePixelRatioOf(dialogContext) *
                            2)
                        .round(),
                    errorBuilder: (_, __, ___) =>
                        const Text('تعذر عرض الصورة.'),
                  ),
                ),
              ),
            ),
          ),
        );
      } else if (_submissionAttachmentIsPdf(item)) {
        await showDialog<void>(
          context: context,
          useSafeArea: true,
          builder: (dialogContext) => Dialog.fullscreen(
            child: Scaffold(
              appBar: AppBar(
                title: Text(name.isEmpty ? 'معاينة المستند' : name),
                leading: IconButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
              body: PdfPreview(canChangeOrientation: false, canChangePageFormat: false, allowPrinting: true, allowSharing: true, pdfFileName: name.isEmpty ? 'attachment.pdf' : name, build: (_) async => bytes),
            ),
          ),
        );
      } else {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('المرفق جاهز'),
            content: Text('تم تحميل الملف داخل التطبيق: ${name.isEmpty ? 'مرفق' : name}\nالحجم: ${bytes.length} بايت', textAlign: TextAlign.right),
            actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('إغلاق'))],
          ),
        );
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر تحميل المرفق للمعاينة داخل التطبيق.')));
    } finally {
      if (mounted) setState(() => _openingAttachments.remove(key));
    }
  }

  Widget _submissionValueWidget(Object? raw, {Map<String, dynamic>? row, Object? fieldKey}) {
    final meta = row == null ? null : _submissionFieldMeta(row, fieldKey);
    if (meta?['field_type'] == 'table' && raw is List) return _submissionTableWidget(row!, fieldKey, raw);
    if (reportPdfIsSignature(raw)) {
      final value = raw is Map ? raw : const <dynamic, dynamic>{};
      final acknowledged = value['acknowledged'] == true;
      final signedAt = '${value['signed_at'] ?? ''}'.trim();
      return Text(
        acknowledged
            ? 'تم التوقيع والإقرار${signedAt.isEmpty ? '' : ' · ${_displayValue(signedAt)}'}'
            : 'تم التوقيع${signedAt.isEmpty ? '' : ' · ${_displayValue(signedAt)}'}',
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.right,
      );
    }
    final items = reportPdfAttachmentItems(raw);
    if (items.isNotEmpty) {
      return Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: [for (final item in items) _submissionAttachmentButton(item)],
      );
    }
    return Text(
      _structuredSubmissionText(raw),
      textDirection: TextDirection.rtl,
      textAlign: TextAlign.right,
    );
  }

  Widget _submissionAttachmentButton(Map<String, dynamic> item) {
    final key = _submissionAttachmentKey(item);
    final name = '${item['name'] ?? item['file_name'] ?? 'المرفق'}'.trim();
    final opening = _openingAttachments.contains(key);
    return OutlinedButton.icon(
      onPressed: opening ? null : () => _openSubmissionAttachment(item),
      icon: opening ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(_submissionAttachmentIsImage(item) ? Icons.image_outlined : Icons.attach_file),
      label: Text(opening ? 'جارٍ فتح المرفق…' : (name.isEmpty ? 'فتح المرفق' : name)),
    );
  }


  bool _matchesEmployee(Map<String, dynamic> row) {
    if (!_canFilterEmployees || _employeeFilter == 'all') return true;
    final selectedName = _employeeNames[_employeeFilter];
    final ids = <String?>[
      row['employee_user_id']?.toString(),
      row['submitted_by']?.toString(),
      row['employee_id']?.toString(),
      _tasksById[row['task_id']?.toString()]?['assigned_to']?.toString(),
    ];
    return ids.contains(_employeeFilter) ||
        (selectedName != null &&
            row['employee_name']?.toString() == selectedName);
  }

  String _streamTitle() => switch (_stream) {
        'submissions' => 'تقارير النماذج',
        'role_reports' => 'تقارير الأدوار اليومية',
        _ => 'تقارير المهام',
      };

  Widget _summaryMetric({
    required String label,
    required int value,
    required IconData icon,
    required Color color,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        decoration: BoxDecoration(
          color: color.withAlpha(18),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withAlpha(55)),
        ),
        child: Column(
          children: [
            Icon(icon, size: 19, color: color),
            const SizedBox(height: 3),
            Text('$value', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: color)),
            Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AppShell(
    title: 'مراجعة التقارير',
    subtitle: 'مراجعة تقارير المهام والنماذج والتقارير اليومية وفق الصلاحيات',
    child: RefreshIndicator(
      onRefresh: _load,
      child: _busy
          ? const Center(child: CircularProgressIndicator())
          : !_canRead
          ? ListView(
              children: const [
                SizedBox(height: 100),
                Center(child: Text('لا تملك صلاحية قراءة تقارير المؤسسة.')),
              ],
            )
          : _buildReportList(),
    ),
  );

  Widget _buildReportList() {
    final rows = _rows
        .where((row) => _filter == 'all' || row['status'] == _filter)
        .where(_matchesEmployee)
        .where(_matchesSearch)
        .toList();
    final submissions = _submissionRows
        .where((row) => _filter == 'all' || row['status'] == _filter)
        .where(_matchesEmployee)
        .where(_matchesSearch)
        .toList();
    final roleReports = _roleReportRows
        .where((row) => _filter == 'all' || row['status'] == _filter)
        .where(_matchesEmployee)
        .where(_matchesSearch)
        .toList();
    final exportRows = _stream == 'tasks'
        ? rows
        : _stream == 'submissions'
        ? submissions
        : roleReports;
    final allRows = _stream == 'tasks'
        ? _rows
        : _stream == 'submissions'
        ? _submissionRows
        : _roleReportRows;
    final pendingCount = allRows.where((row) => row['status'] == 'submitted' || row['status'] == 'reviewed').length;
    final approvedCount = allRows.where((row) => row['status'] == 'approved').length;
    final error = _stream == 'tasks'
        ? _error
        : _stream == 'submissions'
        ? _submissionError
        : _roleReportError;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          textDirection: TextDirection.rtl,
          children: [
            Expanded(
              child: Text(
                _streamTitle(),
                textAlign: TextAlign.right,
                style: const TextStyle(color: AppColors.navy, fontSize: 20, fontWeight: FontWeight.w900),
              ),
            ),
            IconButton(
              tooltip: 'تحديث التقارير',
              onPressed: _busy ? null : _load,
              icon: const Icon(Icons.refresh_outlined, color: AppColors.navy),
            ),
          ],
        ),
        Card(
          margin: const EdgeInsets.only(top: 4, bottom: 10),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                textDirection: TextDirection.rtl,
                children: [
                ChoiceChip(
                  label: const Text('تقارير المهام'),
                  selected: _stream == 'tasks',
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  onSelected: (_) => setState(() => _stream = 'tasks'),
                ),
                ChoiceChip(
                  label: const Text('تقارير النماذج'),
                  selected: _stream == 'submissions',
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  onSelected: (_) => setState(() => _stream = 'submissions'),
                ),
                ChoiceChip(
                  label: const Text('تقارير الأدوار اليومية'),
                  selected: _stream == 'role_reports',
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  onSelected: (_) => setState(() => _stream = 'role_reports'),
                ),
                ],
              ),
            ),
          ),
        ),
        Row(
          textDirection: TextDirection.rtl,
          children: [
            _summaryMetric(label: 'المعروض', value: exportRows.length, icon: Icons.article_outlined, color: AppColors.navy),
            const SizedBox(width: 8),
            _summaryMetric(label: 'بانتظار المراجعة', value: pendingCount, icon: Icons.rate_review_outlined, color: Colors.indigo),
            const SizedBox(width: 8),
            _summaryMetric(label: 'معتمدة', value: approvedCount, icon: Icons.verified_outlined, color: Colors.green),
          ],
        ),
        const SizedBox(height: 10),
        if (error != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              error,
              textAlign: TextAlign.right,
              style: const TextStyle(color: Colors.red),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _load,
              child: const Text('إعادة المحاولة'),
            ),
          ),
        ],
        Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      (_filter == 'all' && _employeeFilter == 'all')
                          ? 'تصفية التقارير'
                          : 'تصفية التقارير · نشطة: ${(_filter == 'all' ? 0 : 1) + (_employeeFilter == 'all' ? 0 : 1)}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    tooltip: 'إعادة ضبط الفلاتر',
                    onPressed: _resetFilters,
                    icon: const Icon(Icons.restart_alt, color: AppColors.navy),
                  ),
                  IconButton(
                    tooltip: _filtersExpanded ? 'إخفاء الفلاتر' : 'إظهار الفلاتر',
                    onPressed: () => setState(() => _filtersExpanded = !_filtersExpanded),
                    icon: Icon(_filtersExpanded ? Icons.expand_less : Icons.expand_more),
                  ),
                ],
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                child: !_filtersExpanded
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_canFilterEmployees && _employeeNames.isNotEmpty) ...[
                              DropdownButtonFormField<String>(
                                value: _employeeFilter,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'عرض التقارير حسب الموظف',
                                  prefixIcon: Icon(Icons.person_outline),
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: [
                                  const DropdownMenuItem(
                                    value: 'all',
                                    child: Text('كل الموظفين'),
                                  ),
                                  ..._employeeNames.entries.map(
                                    (entry) => DropdownMenuItem<String>(
                                      value: entry.key,
                                      child: Text(
                                        entry.value,
                                        overflow: TextOverflow.ellipsis,
                                        textDirection: TextDirection.rtl,
                                      ),
                                    ),
                                  ),
                                ],
                                onChanged: (value) => setState(
                                  () => _employeeFilter = value ?? 'all',
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                            Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 6,
                              children:
                                  (_stream == 'tasks'
                                          ? <(String, String)>[
                                              ('all', 'الكل'),
                                              ('submitted', 'بانتظار المراجعة'),
                                              ('approved', 'معتمدة'),
                                              ('returned', 'معادة'),
                                              ('rejected', 'مرفوضة'),
                                            ]
                                          : <(String, String)>[
                                              ('all', 'الكل'),
                                              ('submitted', 'بانتظار المراجعة'),
                                              if (_stream == 'submissions')
                                                ('reviewed', 'بانتظار الاعتماد'),
                                              ('approved', 'معتمدة'),
                                              ('returned', 'معادة'),
                                            ])
                                      .map(
                                        (item) => ChoiceChip(
                                          label: Text(item.$2),
                                          selected: _filter == item.$1,
                                          onSelected: (_) => setState(() => _filter = item.$1),
                                        ),
                                      )
                                      .toList(),
                            ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _searchController,
          textAlign: TextAlign.right,
          onChanged: (value) => setState(() => _search = value),
          decoration: InputDecoration(
            labelText: 'البحث في التقارير',
            hintText: 'اسم الموظف أو المهمة أو قيمة التقرير',
            prefixIcon: _search.isEmpty
                ? const Icon(Icons.search)
                : IconButton(
                    tooltip: 'مسح البحث',
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _search = '');
                    },
                    icon: const Icon(Icons.clear),
                  ),
            border: const OutlineInputBorder(),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: () => _savePdf(exportRows),
                icon: const Icon(Icons.download_outlined),
                label: const Text('تصدير PDF'),
              ),
              TextButton.icon(
                onPressed: () => _sharePdf(exportRows),
                icon: const Icon(Icons.share_outlined),
                label: const Text('مشاركة PDF'),
              ),
              TextButton.icon(
                onPressed: () => _copyReports(exportRows),
                icon: const Icon(Icons.content_copy_outlined),
                label: const Text('نسخ النتائج'),
              ),
            ],
          ),
        ),
        if (_stream == 'tasks') ...[
          if (_error == null && rows.isEmpty)
            const Padding(
              padding: EdgeInsets.all(30),
              child: Center(child: Text('لا توجد تقارير في هذه القائمة.')),
            ),
          for (final row in rows) _reportCard(row),
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'نطاق تقارير المهام: تقارير المهام legacy ومتعددة النماذج. التقارير اليومية المستقلة والتحليلات وإرساليات التقارير الديناميكية ليست ضمن هذا المسار.',
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ),
        ] else if (_stream == 'submissions') ...[
          if (_submissionError == null && submissions.isEmpty)
            const Padding(
              padding: EdgeInsets.all(30),
              child: Center(child: Text('لا توجد تقارير في هذه القائمة.')),
            ),
          for (final row in submissions) _submissionCard(row),
        ] else ...[
          if (_roleReportError == null && roleReports.isEmpty)
            const Padding(
              padding: EdgeInsets.all(30),
              child: Center(child: Text('لا توجد تقارير في هذه القائمة.')),
            ),
          for (final row in roleReports) _roleReportCard(row),
        ],
      ],
    );
  }

  Widget _roleReportCard(Map<String, dynamic> row) {
    final id = row['id']?.toString() ?? '';
    final status = row['status']?.toString() ?? 'غير معروف';
    final values = row['values'];
    final actionable =
        status == 'submitted' && _canReviewRoleReports && id.isNotEmpty;
    return Card(
      child: ExpansionTile(
        title: Text(
          row['report_title']?.toString() ?? 'تقرير دور',
          textAlign: TextAlign.right,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.navy,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'الموظف: ${_employeeNames[row['employee_user_id']?.toString()] ?? 'موظف غير معروف'} · الفرع: ${_safeId(row['branch_id'])}',
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              'التاريخ: ${_formattedDate(row['report_date'])} · الدور: ${uiRoleLabel('${row['role_code'] ?? ''}').isEmpty ? 'غير محدد' : uiRoleLabel('${row['role_code'] ?? ''}')}',
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Align(alignment: Alignment.centerRight, child: _statusBadge(status)),
          ],
        ),
        trailing: const _DetailsAffordance(),
        children: [
          if (values is Map && values.isNotEmpty)
            for (final entry in values.entries)
              ListTile(
                title: Text(entry.key.toString(), textAlign: TextAlign.right),
                subtitle: Text(
                  _displayValue(entry.value),
                  textAlign: TextAlign.right,
                ),
              ),
          if (values is! Map || values.isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'لا توجد قيم قابلة للعرض.',
                textAlign: TextAlign.right,
              ),
            ),
          if ((row['review_note'] ?? '').toString().trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'ملاحظة المراجعة: ${row['review_note']}',
                textAlign: TextAlign.right,
              ),
            ),
          if (actionable)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _saving.contains(id)
                        ? null
                        : () => _reviewRoleReport(row, 'returned'),
                    child: const Text('إعادة مع ملاحظة'),
                  ),
                  FilledButton(
                    onPressed: _saving.contains(id)
                        ? null
                        : () => _reviewRoleReport(row, 'approved'),
                    child: Text(
                      _saving.contains(id) ? 'جارٍ الحفظ…' : 'اعتماد التقرير',
                    ),
                  ),
                ],
              ),
            ),
          if (status == 'submitted' && !_canReviewRoleReports)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'للقراءة فقط: لا تملك صلاحية مراجعة تقارير الأدوار.',
                textAlign: TextAlign.right,
              ),
            ),
        ],
      ),
    );
  }

  Widget _submissionCard(Map<String, dynamic> row) {
    if (row['_source'] == 'dynamic') return _dynamicSubmissionCard(row);
    final status = row['status']?.toString() ?? 'غير معروف';
    final id = row['id']?.toString() ?? '';
    final formValue = row['form'];
    final form = formValue is Map ? formValue : const <dynamic, dynamic>{};
    final canReview = status == 'submitted' && _canReviewSubmissions;
    final canApprove = status == 'reviewed' && _canApproveSubmissions;
    final actionable = (canReview || canApprove) && id.isNotEmpty;
    final noteController = _submissionNotes.putIfAbsent(
      id,
      () => TextEditingController(text: row['review_note']?.toString() ?? ''),
    );
    return Card(
      child: ExpansionTile(
        title: Text(
          (form['title'] ?? 'نموذج تقرير').toString(),
          textAlign: TextAlign.right,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.navy,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'الموظف: ${row['employee_name'] ?? 'غير محدد'} · الفرع: ${row['branch_name'] ?? 'غير محدد'}',
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              'التاريخ: ${_formattedDate(row['report_date'])}',
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Align(alignment: Alignment.centerRight, child: _statusBadge(status)),
          ],
        ),
        trailing: const _DetailsAffordance(),
        children: [
          if (row['answers'] is Map)
            for (final entry in (row['answers'] as Map).entries)
              _submissionFieldCard(row, entry.key, entry.value),
          if (row['answers'] is! Map || (row['answers'] as Map).isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'لا توجد إجابات قابلة للعرض.',
                textAlign: TextAlign.right,
              ),
            ),
          if ((row['reviewed_by_name'] ?? '').toString().trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                'المراجع: ${row['reviewed_by_name']}',
                textAlign: TextAlign.right,
              ),
            ),
          if ((row['approved_by_name'] ?? '').toString().trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                'المعتمد: ${row['approved_by_name']}',
                textAlign: TextAlign.right,
              ),
            ),
          if ((row['review_note'] ?? '').toString().trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                'ملاحظة: ${row['review_note']}',
                textAlign: TextAlign.right,
              ),
            ),
          if (actionable)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: noteController,
                    maxLines: 3,
                    textAlign: TextAlign.right,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      hintText: 'ملاحظة أو سبب الإعادة',
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (canReview)
                    FilledButton(
                      onPressed: _saving.contains(id)
                          ? null
                          : () => _changeSubmissionStatus(row, 'reviewed'),
                      child: Text(
                        _saving.contains(id)
                            ? 'جارٍ الحفظ…'
                            : 'اعتماد المراجعة وإحالة التقرير',
                      ),
                    ),
                  if (canApprove)
                    FilledButton(
                      onPressed: _saving.contains(id)
                          ? null
                          : () => _changeSubmissionStatus(row, 'approved'),
                      child: Text(
                        _saving.contains(id)
                            ? 'جارٍ الحفظ…'
                            : 'اعتماد التقرير نهائياً',
                      ),
                    ),
                  OutlinedButton(
                    onPressed:
                        _saving.contains(id) ||
                            noteController.text.trim().isEmpty
                        ? null
                        : () => _changeSubmissionStatus(row, 'returned'),
                    child: const Text('إعادة التقرير للموظف'),
                  ),
                ],
              ),
            ),
          if (status == 'draft' && _canReviewSubmissions)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _pastDraftDeadline(row)
                        ? 'مضى أكثر من 24 ساعة — التقرير غير مرحّل نهائيًا.'
                        : 'تبقى المسودة قابلة للإكمال لدى الموظف حتى مرور 24 ساعة.',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: _pastDraftDeadline(row) ? Colors.deepOrange : Colors.black54,
                      fontWeight: _pastDraftDeadline(row) ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                  OutlinedButton(
                    onPressed: id.isEmpty || _saving.contains(id) || !_pastDraftDeadline(row)
                        ? null
                        : () => _finalizeDraft(row),
                    child: const Text('ترحيل نهائي نيابةً عن الموظف'),
                  ),
                ],
              ),
            ),
          if (status == 'submitted' && !_canReviewSubmissions)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'للقراءة فقط: لا تملك صلاحية report_submissions.review.',
                textAlign: TextAlign.right,
              ),
            ),
          if (status == 'reviewed' && !_canApproveSubmissions)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'للقراءة فقط: لا تملك صلاحية report_submissions.approve.',
                textAlign: TextAlign.right,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _changeDynamicStatus(Map<String, dynamic> row, String status) async {
    final id = row['id']?.toString() ?? '';
    if (id.isEmpty || _saving.contains(id)) return;
    final note = (_submissionNotes[id]?.text ?? row['review_note']?.toString() ?? '').trim();
    if (status == 'returned' && note.isEmpty) {
      setState(() => _submissionError = 'اكتب سبب إعادة التقرير.');
      return;
    }
    setState(() { _saving.add(id); _submissionError = null; });
    try {
      await _client.rpc('review_employee_dynamic_report', params: {
        'p_report_id': id,
        'p_decision': status,
        'p_note': note.isEmpty ? null : note,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
        status == 'reviewed' ? 'تمت مراجعة التقرير وإحالته للاعتماد.' :
        status == 'approved' ? 'تم اعتماد التقرير نهائيًا.' : 'تمت إعادة التقرير للموظف.',
      )));
      await _load();
    } catch (error) {
      if (mounted) setState(() => _submissionError = 'تعذر تنفيذ اعتماد التقرير الديناميكي: ${userErrorMessage(error, fallback: 'تحقق من صلاحية التقرير وحالته ثم حاول مرة أخرى.')}');
    } finally {
      if (mounted) setState(() => _saving.remove(id));
    }
  }

  Widget _dynamicSubmissionCard(Map<String, dynamic> row) {
    final answers = row['answers'];
    final id = row['id']?.toString() ?? '';
    final status = row['status']?.toString() ?? 'غير معروف';
    return Card(
      child: ExpansionTile(
        title: Text(
          (row['form_title']?.toString().trim().isNotEmpty == true)
              ? row['form_title'].toString()
              : 'تقرير النموذج',
          textAlign: TextAlign.right,
          style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.navy),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'الموظف: ${row['employee_name'] ?? 'غير محدد'} · الدور: ${uiRoleLabel('${row['role_code'] ?? ''}').isEmpty ? 'غير محدد' : uiRoleLabel('${row['role_code'] ?? ''}')}\nالتاريخ: ${_formattedDate(row['report_date'])}',
              textAlign: TextAlign.right,
            ),
            const SizedBox(height: 5),
            Align(
              alignment: Alignment.centerRight,
              child: Chip(
                avatar: Icon(
                  status == 'approved'
                      ? Icons.verified_outlined
                      : status == 'returned'
                      ? Icons.edit_note_outlined
                      : status == 'submitted'
                      ? Icons.rate_review_outlined
                      : Icons.pending_actions_outlined,
                  size: 16,
                ),
                label: Text(_statusLabel(status)),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ],
        ),
        trailing: const _DetailsAffordance(),
        children: [
          if (answers is Map)
            for (final entry in answers.entries)
              _submissionFieldCard(row, entry.key, entry.value),
          if (answers is! Map || answers.isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('لا توجد إجابات قابلة للعرض.', textAlign: TextAlign.right),
            ),
          if (status == 'draft' && _canReview)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _pastDraftDeadline(row)
                        ? 'مضى أكثر من 24 ساعة — التقرير غير مرحّل نهائيًا.'
                        : 'تبقى المسودة قابلة للإكمال لدى الموظف حتى مرور 24 ساعة.',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: _pastDraftDeadline(row) ? Colors.deepOrange : Colors.black54,
                      fontWeight: _pastDraftDeadline(row) ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                  OutlinedButton(
                    onPressed: id.isEmpty || _saving.contains(id) || !_pastDraftDeadline(row)
                        ? null
                        : () => _finalizeDraft(row),
                    child: const Text('ترحيل نهائي نيابةً عن الموظف'),
                  ),
                ],
              ),
            ),
          if (status == 'submitted' && (_canReviewSubmissions || _canReview) ||
              status == 'reviewed' && _canApproveSubmissions)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _submissionNotes.putIfAbsent(id, () => TextEditingController(text: row['review_note']?.toString() ?? '')),
                    maxLines: 3,
                    textAlign: TextAlign.right,
                    decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'ملاحظة أو سبب الإعادة'),
                  ),
                  const SizedBox(height: 8),
                  if (status == 'submitted') FilledButton(
                    onPressed: _saving.contains(id) ? null : () => _changeDynamicStatus(row, 'reviewed'),
                    child: Text(_saving.contains(id) ? 'جارٍ الحفظ…' : 'اعتماد المراجعة وإحالة التقرير'),
                  ),
                  if (status == 'reviewed') FilledButton(
                    onPressed: _saving.contains(id) ? null : () => _changeDynamicStatus(row, 'approved'),
                    child: Text(_saving.contains(id) ? 'جارٍ الحفظ…' : 'اعتماد التقرير نهائيًا'),
                  ),
                  OutlinedButton(
                    onPressed: _saving.contains(id) ? null : () => _changeDynamicStatus(row, 'returned'),
                    child: const Text('إعادة التقرير للموظف'),
                  ),
                ],
              ),
            ),
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('هذا التقرير محفوظ عبر المسار الديناميكي. تبقى المسودة قابلة للتعديل، ثم تُحال للمراجعة بعد الترحيل النهائي.', textAlign: TextAlign.right),
          ),
        ],
      ),
    );
  }

  Widget _reportCard(Map<String, dynamic> row) {
    final status = row['status']?.toString() ?? 'غير معروف';
    final id = row['id']?.toString() ?? '';
    final isNoReportTask = row['_source'] == 'no_report_task';
    final canAct =
        _canReview &&
        status == 'submitted' &&
        id.isNotEmpty &&
        row['task_id'] != null;
    final isForm = row['report_form_snapshot_id'] != null;
    final task = _taskFor(row);
    final employeeName = _employeeForTask(row);
    return Card(
      child: ExpansionTile(
        title: Text(
          _label(row),
          textAlign: TextAlign.right,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.navy,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'الموظف: $employeeName',
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              'الإرسال: ${_formattedDate(row['submitted_at'])} · الاستحقاق: ${_formattedDate(task?['due_at'])}',
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Align(
              alignment: Alignment.centerRight,
              child: isNoReportTask
                  ? const Chip(
                      avatar: Icon(Icons.fact_check_outlined, size: 15),
                      label: Text('بانتظار اعتماد المهمة'),
                    )
                  : _statusBadge(status),
            ),
          ],
        ),
        trailing: const _DetailsAffordance(),
        children: [
          if (isForm)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                'القالب: ${_snapshotTitle(row)}',
                textAlign: TextAlign.right,
              ),
            ),
          if (row['review_note'] != null &&
              row['review_note'].toString().trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'ملاحظة المراجعة: ${row['review_note']}',
                textAlign: TextAlign.right,
              ),
            ),
          if (row['values'] is Map)
            for (final entry in (row['values'] as Map).entries)
              ListTile(
                title: Text(
                  _taskReportFieldLabel(row, entry.key),
                  textAlign: TextAlign.right,
                ),
                subtitle: Text(
                  _displayValue(entry.value),
                  textAlign: TextAlign.right,
                ),
              ),
          if (row['values'] is! Map)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'لا توجد إجابات قابلة للعرض.',
                textAlign: TextAlign.right,
              ),
            ),
          if (canAct && isForm)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _saving.contains(id)
                        ? null
                        : () => _review(row, 'returned'),
                    child: const Text('إعادة مع ملاحظة'),
                  ),
                  FilledButton(
                    onPressed: _saving.contains(id)
                        ? null
                        : () => _review(row, 'approved'),
                    child: Text(
                      _saving.contains(id) ? 'جارٍ الحفظ…' : 'اعتماد التقرير',
                    ),
                  ),
                ],
              ),
            ),
          if (canAct && !isForm)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _saving.contains(id)
                        ? null
                        : () => _review(row, 'rejected'),
                    child: Text(isNoReportTask ? 'إعادة المهمة' : 'رفض مع ملاحظة'),
                  ),
                  FilledButton(
                    onPressed: _saving.contains(id)
                        ? null
                        : () => _review(row, 'approved'),
                    child: Text(
                      _saving.contains(id)
                          ? 'جارٍ الحفظ…'
                          : isNoReportTask
                              ? 'اعتماد المهمة'
                              : 'اعتماد التقرير',
                    ),
                  ),
                ],
              ),
            ),
          if (status == 'submitted' && !_canReview)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'للقراءة فقط: لا تملك صلاحية مراجعة تقارير المهام.',
                textAlign: TextAlign.right,
              ),
            ),
        ],
      ),
    );
  }
}

class _DetailsAffordance extends StatelessWidget {
  const _DetailsAffordance();

  @override
  Widget build(BuildContext context) => const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.expand_more, size: 19, color: AppColors.navy),
          Text(
            'عرض التفاصيل',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 9, color: AppColors.muted),
          ),
        ],
      );
}
