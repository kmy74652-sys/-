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
    final taskTitle = employeeReportSafeText('${snapshot['task_title'] ?? ''}');
    if (taskTitle.isNotEmpty) return taskTitle;
    final value = employeeReportSafeText('${snapshot['title'] ?? ''}');
    return value.isEmpty ? 'نموذج تقرير' : value;
  }
}

String employeeReportTaskSetKey(Iterable<String> taskIds) {
  final normalized =
      taskIds
          .map((taskId) => taskId.trim())
          .where((taskId) => taskId.isNotEmpty)
          .toSet()
          .toList()
        ..sort();
  return normalized.join('\u001f');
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

String employeeReportSafeText(String raw) {
  return raw
      .replaceAll(RegExp(r'الجدول\s+الموحد\s*(?:[-–—:]\s*)?المحاسب'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[\s•·|,:;.!؟–—-]+|[\s•·|,:;.!؟–—-]+$'), '')
      .trim();
}

bool _containsLatinText(String value) => RegExp(r'[A-Za-z]').hasMatch(value);

String _arabicFieldLabel(String key, int index, {bool extra = false}) {
  const labels = <String, String>{
    'name': 'الاسم',
    'employee_name': 'اسم الموظف',
    'branch': 'الفرع',
    'date': 'التاريخ',
    'time': 'الوقت',
    'amount': 'المبلغ',
    'quantity': 'الكمية',
    'status': 'الحالة',
    'result': 'النتيجة',
    'answer': 'الإجابة',
    'notes': 'ملاحظات',
    'comment': 'ملاحظات',
    'description': 'الوصف',
    'reason': 'السبب',
    'location': 'الموقع',
    'duration': 'المدة',
    'hours': 'الساعات',
    'count': 'العدد',
    'phone': 'رقم الهاتف',
    'email': 'البريد الإلكتروني',
    'signature': 'التوقيع',
    'attachment': 'المرفق',
    'file': 'المرفق',
    'reference': 'المرجع',
  };
  return labels[key.toLowerCase()] ??
      '${extra ? 'حقل إضافي' : 'حقل'} ${index + 1}';
}

String employeeReportFieldLabel(Map<String, dynamic> field, int index) {
  final label = employeeReportSafeText('${field['label'] ?? ''}');
  if (label.isNotEmpty && !_containsLatinText(label)) return label;
  final key = '${field['key'] ?? field['field_key'] ?? ''}'.trim();
  return _arabicFieldLabel(key, index);
}

String employeeReportExtraFieldLabel(String key, int index) =>
    _arabicFieldLabel(key.trim(), index, extra: true);

bool employeeReportTimestampWithinRange(
  String? raw,
  DateTime start,
  DateTime end,
) {
  final submitted = DateTime.tryParse(raw ?? '')?.toLocal();
  if (submitted == null) return false;
  final firstDay = DateTime(start.year, start.month, start.day);
  final afterLastDay = DateTime(
    end.year,
    end.month,
    end.day,
  ).add(const Duration(days: 1));
  return !submitted.isBefore(firstDay) && submitted.isBefore(afterLastDay);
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

String employeeReportTableColumnLabel(Map<String, dynamic> column, int index) {
  final key = '${column['key'] ?? ''}'.trim();
  final label = employeeReportSafeText('${column['label'] ?? key}');
  final generated = RegExp(
    r'^(?:column|col)_(\d+)$',
    caseSensitive: false,
  ).firstMatch(label.isEmpty ? key : label);
  if (generated != null) return 'عمود ${generated.group(1)}';
  if (_containsLatinText(label)) return 'عمود ${index + 1}';
  return label.isEmpty ? 'عمود ${index + 1}' : label;
}

String formatEmployeeReportTableCellValue(
  Map<String, dynamic> column,
  dynamic value,
) {
  final type = '${column['type'] ?? column['field_type'] ?? ''}'
      .trim()
      .toLowerCase();
  final inputType = '${column['input_type'] ?? ''}'.trim().toLowerCase();
  if (type == 'date' || inputType == 'date') {
    final raw = value is DateTime ? value.toIso8601String() : '$value'.trim();
    final dateOnly = RegExp(r'^(\d{4})[-/](\d{2})[-/](\d{2})').firstMatch(raw);
    if (dateOnly != null) {
      return '${dateOnly.group(1)}/${dateOnly.group(2)}/${dateOnly.group(3)}';
    }
    final parsed = DateTime.tryParse(raw)?.toLocal();
    if (parsed != null) {
      return '${parsed.year.toString().padLeft(4, '0')}/'
          '${parsed.month.toString().padLeft(2, '0')}/'
          '${parsed.day.toString().padLeft(2, '0')}';
    }
  }
  return formatEmployeeReportValue(value);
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
    final taskTitle = employeeReportSafeText('${task['title'] ?? ''}');

    return EmployeeReportFormDetail(
      snapshot: <String, dynamic>{
        ...snapshot,
        'task_title': taskTitle.isEmpty
            ? snapshot['task_title']
            : taskTitle,
      },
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
  if (visible is String) {
    final text = employeeReportSafeText(visible);
    if (text.isEmpty) return '—';
    if (_containsLatinText(text)) {
      final translated = _knownArabicValue(text);
      return translated.isEmpty ? 'قيمة محفوظة' : translated;
    }
    return _formatSequentialNumberedText(text);
  }
  if (visible is Map && visible.isEmpty) return 'مرفق محفوظ';
  if (visible is List && visible.isEmpty) return '—';
  if (visible is Map) {
    final values = _stringKeyedMap(visible);
    const attachmentKeys = <String>{
      'file_name',
      'path',
      'url',
      'storage_path',
      'bucket_id',
      'signature_attachment_id',
    };
    if (values.keys.any((key) => attachmentKeys.contains(key.toLowerCase()))) {
      return 'مرفق محفوظ';
    }
    final candidates = values.entries
        .where(
          (entry) => !const {
            'id',
            'uuid',
            'path',
            'url',
            'data',
            'created_at',
            'updated_at',
            'bucket_id',
            'storage_path',
            'signature_attachment_id',
          }.contains(entry.key.toLowerCase()),
        )
        .map((entry) => entry.value);
    final parts = candidates
        .map(formatEmployeeReportValue)
        .where((text) => text != '—' && text != 'مرفق محفوظ')
        .toList();
    return parts.isEmpty ? 'بيانات محفوظة' : parts.join('، ');
  }
  if (visible is List) {
    final parts = visible
        .map(formatEmployeeReportValue)
        .where((text) => text != '—')
        .toList();
    return parts.isEmpty ? '—' : parts.join('، ');
  }
  return '$visible';
}

String _formatSequentialNumberedText(String text) {
  final normalized = text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .trim();
  final markers = RegExp(r'(?<!\S)(\d+)\.\s+').allMatches(normalized).toList();
  for (var start = 0; start < markers.length; start++) {
    if (markers[start].group(1) != '1') continue;
    var end = start;
    var expected = 2;
    while (end + 1 < markers.length &&
        int.tryParse(markers[end + 1].group(1) ?? '') == expected) {
      end++;
      expected++;
    }
    if (end == start) continue;

    final prefix = normalized.substring(0, markers[start].start).trim();
    final items = <String>[];
    for (var index = start; index <= end; index++) {
      final itemEnd = index == end
          ? normalized.length
          : markers[index + 1].start;
      items.add(normalized.substring(markers[index].start, itemEnd).trim());
    }
    return [if (prefix.isNotEmpty) prefix, ...items].join('\n');
  }
  return normalized;
}

String _knownArabicValue(String value) => switch (value.trim().toLowerCase()) {
  'true' || 'yes' || '1' => 'نعم',
  'false' || 'no' || '0' => 'لا',
  'active' => 'نشط',
  'inactive' => 'غير نشط',
  'pending' => 'قيد الانتظار',
  'approved' => 'معتمد',
  'rejected' => 'مرفوض',
  'completed' => 'مكتمل',
  'low' => 'منخفضة',
  'normal' => 'عادية',
  'high' => 'عالية',
  'urgent' => 'عاجلة',
  'male' || 'm' => 'ذكر',
  'female' || 'f' => 'أنثى',
  _ => '',
};

List<Map<String, String>> employeeReportChoiceOptions(
  Map<String, dynamic> field,
) {
  final config = _stringKeyedMap(field['config']);
  final rawOptions = field['options'] is List
      ? field['options'] as List
      : config['options'] is List
      ? config['options'] as List
      : const <dynamic>[];
  final options = <Map<String, String>>[];
  for (final item in rawOptions) {
    final row = item is Map ? _stringKeyedMap(item) : <String, dynamic>{};
    final value = item is String
        ? item.trim()
        : '${row['value'] ?? row['key'] ?? row['code'] ?? row['id'] ?? ''}'
              .trim();
    if (value.isEmpty) continue;
    var label = employeeReportSafeText(
      item is String
          ? item
          : '${row['label'] ?? row['name'] ?? row['title'] ?? value}',
    );
    if (label.isEmpty || _containsLatinText(label)) {
      label = _knownArabicValue(value);
      if (label.isEmpty) label = 'خيار ${options.length + 1}';
    }
    options.add({'value': value, 'label': label});
  }
  return options;
}

/// Returns the exact value stored in the published schema, preserving spaces.
/// The UI may display a trimmed label, but RPC validation compares the value
/// against the original JSON option and therefore requires an exact match.
String? employeeReportStoredChoiceValue(
  Map<String, dynamic> field,
  Object? rawValue,
) {
  final config = _stringKeyedMap(field['config']);
  final rawOptions = field['options'] is List
      ? field['options'] as List
      : config['options'] is List
      ? config['options'] as List
      : const <dynamic>[];
  final rawCandidate = rawValue is Map
      ? rawValue['value'] ??
            rawValue['key'] ??
            rawValue['code'] ??
            rawValue['id'] ??
            rawValue['label']
      : rawValue;
  final candidate = rawCandidate?.toString().trim() ?? '';
  if (candidate.isEmpty) return null;
  for (final item in rawOptions) {
    if (item is String && item.trim() == candidate) return item;
    if (item is Map) {
      final row = _stringKeyedMap(item);
      final stored =
          '${row['value'] ?? row['key'] ?? row['code'] ?? row['id'] ?? ''}';
      final label = '${row['label'] ?? row['name'] ?? row['title'] ?? ''}';
      if (stored.trim() == candidate || label.trim() == candidate) {
        return stored.isEmpty ? null : stored;
      }
    }
  }
  return null;
}

String? employeeReportChoiceValue(
  Map<String, dynamic> field,
  Object? rawValue,
) {
  final value = rawValue is Map
      ? '${rawValue['value'] ?? rawValue['key'] ?? rawValue['code'] ?? rawValue['id'] ?? rawValue['label'] ?? ''}'.trim()
      : rawValue?.toString().trim() ?? '';
  if (value.isEmpty) return null;
  for (final option in employeeReportChoiceOptions(field)) {
    if (option['value'] == value || option['label'] == value) {
      return option['value'];
    }
  }
  return null;
}

String _employeeReportOptionLabel(Map<String, dynamic> field, dynamic value) {
  for (final option in employeeReportChoiceOptions(field)) {
    if (option['value'] == '$value') return option['label']!;
  }
  return formatEmployeeReportValue(value);
}

String formatEmployeeReportFieldValue(
  Map<String, dynamic> field,
  dynamic value,
) {
  final type = '${field['field_type'] ?? field['type'] ?? ''}'
      .trim()
      .toLowerCase();
  if (value == null) return '—';
  if (type == 'table') return formatEmployeeReportValue(value);
  if (type == 'signature') {
    return value == '' || value == false ? '—' : 'تم حفظ التوقيع';
  }
  if (type.contains('attachment') ||
      type.contains('file') ||
      type.contains('image')) {
    return value == '' || value == false ? '—' : 'مرفق محفوظ';
  }
  if (type == 'boolean') {
    if (value == true || value == 1 || '$value'.toLowerCase() == 'true') {
      return 'نعم';
    }
    if (value == false || value == 0 || '$value'.toLowerCase() == 'false') {
      return 'لا';
    }
  }
  if (type == 'select' || type == 'multiselect' || type == 'multi_select') {
    if (type != 'select') {
      dynamic values = value;
      if (value is String) {
        try {
          values = jsonDecode(value);
        } catch (_) {}
      }
      if (values is List) {
        final labels = values
            .map((item) => _employeeReportOptionLabel(field, item))
            .where((label) => label != '—')
            .toList();
        return labels.isEmpty ? '—' : labels.join('، ');
      }
    }
    return _employeeReportOptionLabel(field, value);
  }
  if (type == 'system_reference' && value is Map) {
    return formatEmployeeReportValue(value);
  }
  if ((type == 'date' || type == 'datetime' || type == 'timestamp') &&
      value is String) {
    final parsed = DateTime.tryParse(value)?.toLocal();
    if (parsed != null) {
      final date =
          '${parsed.year.toString().padLeft(4, '0')}/${parsed.month.toString().padLeft(2, '0')}/${parsed.day.toString().padLeft(2, '0')}';
      if (type == 'date') return date;
      final time =
          '${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
      return '$date $time';
    }
  }
  return formatEmployeeReportValue(value);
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
