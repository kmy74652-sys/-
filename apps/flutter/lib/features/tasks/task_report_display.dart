import 'dart:convert';

class EmployeeReportFormDetail {
  const EmployeeReportFormDetail({
    required this.snapshot,
    required this.schema,
    required this.values,
    required this.status,
    required this.submittedAt,
    required this.isDraft,
  });

  final Map<String, dynamic> snapshot;
  final List<Map<String, dynamic>> schema;
  final Map<String, dynamic> values;
  final String status;
  final String? submittedAt;
  final bool isDraft;

  String get title {
    final taskTitle = '${snapshot['task_title'] ?? ''}'.trim();
    if (taskTitle.isNotEmpty) return taskTitle;
    final value = '${snapshot['title'] ?? ''}'.trim();
    return value.isEmpty ? 'نموذج تقرير' : value;
  }
}

Map<String, dynamic> _stringKeyedMap(dynamic value) {
  if (value is! Map) return <String, dynamic>{};
  return <String, dynamic>{
    for (final entry in value.entries) '${entry.key}': entry.value,
  };
}

List<Map<String, dynamic>> _mapList(dynamic value) {
  if (value is! List) return <Map<String, dynamic>>[];
  return value.whereType<Map>().map(_stringKeyedMap).toList();
}

/// Identifies a consolidated report record so task UIs can hide it without
/// deleting or mutating its historical database row.
bool isConsolidatedReportTaskRecord(
  Map<String, dynamic> task, {
  Set<String> linkedReportTaskIds = const <String>{},
}) {
  final taskId = '${task['id'] ?? ''}'.trim();
  final title = '${task['title'] ?? ''}'.trim();
  final description = '${task['description'] ?? ''}'.trim();
  return (taskId.isNotEmpty && linkedReportTaskIds.contains(taskId)) ||
      title.startsWith('التقرير الموحد لمهام') ||
      description.contains('تقرير واحد موحد يغطي جميع مهام الجدول للموظف.');
}

bool taskHasSnapshotReport(
  Map<String, dynamic> task, {
  bool hasSnapshotRows = false,
}) {
  return '${task['report_flow'] ?? ''}'.trim() == 'multi_form' ||
      task['report_form_snapshot_id'] != null ||
      hasSnapshotRows;
}

/// True only when the task and its independent report are both approved.
/// Unified-report tasks and unsubmitted/returned reports are never included.
bool isApprovedIndependentEmployeeReportTask(
  Map<String, dynamic> task,
  Map<String, dynamic>? report, {
  bool isUnifiedReportTask = false,
}) {
  if (report == null || isUnifiedReportTask) return false;
  final taskStatus = '${task['status'] ?? ''}'.trim();
  return taskHasSnapshotReport(task) &&
      const {
        'completed_approved',
        'completed',
        'approved',
      }.contains(taskStatus) &&
      '${report['status'] ?? ''}'.trim() == 'approved';
}

/// Splits large employee histories into batches accepted by the read-only RPC.
List<List<String>> employeeReportTaskIdChunks(
  List<String> taskIds, {
  int chunkSize = 50,
}) {
  if (chunkSize <= 0) {
    throw ArgumentError.value(chunkSize, 'chunkSize', 'must be positive');
  }
  final chunks = <List<String>>[];
  for (var start = 0; start < taskIds.length; start += chunkSize) {
    final candidateEnd = start + chunkSize;
    final end = candidateEnd < taskIds.length ? candidateEnd : taskIds.length;
    chunks.add(taskIds.sublist(start, end));
  }
  return chunks;
}

/// Parses the batch RPC response. Rows contain report fields and the task title;
/// task IDs and task dates are not returned or displayed.
List<EmployeeReportFormDetail> employeeReportFormsFromApprovedBatch(
  dynamic raw,
) {
  return _mapList(raw)
      .where((row) => '${row['status'] ?? ''}'.trim() == 'approved')
      .map((row) {
        final rawSchema = row['schema'];
        final schema = rawSchema is List
            ? rawSchema.whereType<Map>().map(_stringKeyedMap).toList()
            : <Map<String, dynamic>>[];
        return EmployeeReportFormDetail(
          snapshot: <String, dynamic>{
            'title': row['title'],
            'task_title': row['task_title'],
          },
          schema: schema,
          values: _stringKeyedMap(row['values']),
          status: 'approved',
          submittedAt: row['submitted_at'] == null
              ? null
              : '${row['submitted_at']}',
          isDraft: false,
        );
      })
      .toList();
}

List<Map<String, dynamic>> employeeReportTableRows(dynamic raw) {
  dynamic decoded = raw;
  if (raw is String) {
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }
  if (decoded is Map && decoded['rows'] is List) {
    decoded = decoded['rows'];
  }
  if (decoded is List) return _mapList(decoded);
  if (decoded is Map && decoded.isNotEmpty) {
    return <Map<String, dynamic>>[_stringKeyedMap(decoded)];
  }
  return <Map<String, dynamic>>[];
}

List<Map<String, dynamic>> employeeReportTableColumns(
  Map<String, dynamic> field,
  List<Map<String, dynamic>> rows,
) {
  final config = _stringKeyedMap(field['config']);
  final rawColumns = config['columns'];
  if (rawColumns is List) {
    return rawColumns.asMap().entries.map((entry) {
      if (entry.value is String) {
        final key = entry.value.toString();
        return <String, dynamic>{'key': key, 'label': key};
      }
      final column = _stringKeyedMap(entry.value);
      final key = '${column['key'] ?? 'column_${entry.key + 1}'}';
      return <String, dynamic>{
        ...column,
        'key': key,
        'label': '${column['label'] ?? column['name'] ?? key}',
      };
    }).toList();
  }
  if (rows.isEmpty) return <Map<String, dynamic>>[];
  return rows.first.keys
      .map((key) => <String, dynamic>{'key': key, 'label': key})
      .toList();
}

String employeeReportTableColumnLabel(
  Map<String, dynamic> column,
  int index,
) {
  final key = '${column['key'] ?? ''}'.trim();
  final label = '${column['label'] ?? key}'.trim();
  final generated = RegExp(r'^(?:column|col)_(\d+)$', caseSensitive: false)
      .firstMatch(label.isEmpty ? key : label);
  if (generated != null) return 'عمود ${generated.group(1)}';
  return label.isEmpty ? 'عمود ${index + 1}' : label;
}

/// Reads the immutable report-form snapshot and its latest submitted answers.
/// The server response is untrusted JSON, so every shape/type is checked.
List<EmployeeReportFormDetail> employeeReportFormsFromDetails(dynamic raw) {
  final details = _stringKeyedMap(raw);
  final task = _stringKeyedMap(details['task']);
  final snapshots = _mapList(details['snapshots']);
  if (!taskHasSnapshotReport(task, hasSnapshotRows: snapshots.isNotEmpty)) {
    return const <EmployeeReportFormDetail>[];
  }

  final taskId = '${task['id'] ?? ''}';
  final taskSnapshots = snapshots
      .where(
        (snapshot) =>
            taskId.isNotEmpty && '${snapshot['task_id'] ?? ''}' == taskId,
      )
      .toList();
  final reports = _mapList(details['reports']);
  final drafts = _mapList(details['drafts']);

  return taskSnapshots.map((snapshot) {
    final snapshotId = '${snapshot['id'] ?? ''}';
    final reportRows = reports.where(
      (row) => '${row['report_form_snapshot_id'] ?? ''}' == snapshotId,
    );
    final draftRows = drafts.where(
      (row) => '${row['snapshot_id'] ?? ''}' == snapshotId,
    );
    final report = reportRows.isEmpty ? null : reportRows.first;
    final draft = draftRows.isEmpty ? null : draftRows.first;
    final rawSchema = snapshot['schema'];
    final schema = rawSchema is List
        ? rawSchema.whereType<Map>().map(_stringKeyedMap).toList()
        : <Map<String, dynamic>>[];
    final reportValues = _stringKeyedMap(report?['values']);
    final draftValues = _stringKeyedMap(draft?['values']);
    final values = report != null ? reportValues : draftValues;
    final timestamp = report?['submitted_at'] ?? draft?['updated_at'];

    return EmployeeReportFormDetail(
      snapshot: snapshot,
      schema: schema,
      values: values,
      status:
          '${report?['status'] ?? (draft == null ? 'not_submitted' : 'draft')}',
      submittedAt: timestamp == null ? null : '$timestamp',
      isDraft: report == null && draft != null,
    );
  }).toList();
}

String formatEmployeeReportValue(dynamic value) {
  final visible = _stripBinaryPayload(value);
  if (visible == null) return '—';
  if (visible is bool) return visible ? 'نعم' : 'لا';
  if (visible is String) return visible.trim().isEmpty ? '—' : visible;
  if (visible is Map && visible.isEmpty) return 'مرفق محفوظ';
  if (visible is List && visible.isEmpty) return '—';
  if (visible is Map || visible is List) {
    return const JsonEncoder.withIndent('  ').convert(visible);
  }
  return '$visible';
}

dynamic _stripBinaryPayload(dynamic value) {
  if (value is String && _looksLikeBinaryPayload(value)) {
    return 'مرفق محفوظ (تم إخفاء البيانات الثنائية)';
  }
  if (value is Map) {
    const hiddenPayloadKeys = <String>{
      'base64',
      'base64_data',
      'bytes',
      'binary',
      'content_base64',
      'file_bytes',
    };
    return <String, dynamic>{
      for (final entry in value.entries)
        if (!_isHiddenPayload('${entry.key}', entry.value, hiddenPayloadKeys))
          '${entry.key}': _stripBinaryPayload(entry.value),
    };
  }
  if (value is List) return value.map(_stripBinaryPayload).toList();
  return value;
}

bool _isHiddenPayload(
  String key,
  dynamic value,
  Set<String> hiddenPayloadKeys,
) {
  final normalizedKey = key.toLowerCase();
  if (hiddenPayloadKeys.contains(normalizedKey)) return true;
  if (normalizedKey != 'data' || value is! String || value.length < 256) {
    return false;
  }
  return _looksLikeBinaryPayload(value);
}

bool _looksLikeBinaryPayload(String value) {
  final normalized = value.trim();
  if (normalized.length < 256) return false;
  if (normalized.toLowerCase().startsWith('data:') &&
      normalized.toLowerCase().contains(';base64,')) {
    return true;
  }
  return normalized.length >= 4096 &&
      RegExp(r'^[A-Za-z0-9+/=\s]+$').hasMatch(normalized);
}
