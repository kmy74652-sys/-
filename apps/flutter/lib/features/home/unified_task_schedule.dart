/// Converts a unified-table execution time or time range into its deadline.
///
/// For a range, the deadline is the range end. If the end clock time is earlier
/// than the start clock time, the range crosses midnight and ends the next day.
/// A single time retains its previous meaning and is used as-is.
DateTime unifiedTaskDueAt(
  String startDate,
  String executionTime, {
  DateTime? now,
}) {
  final date = DateTime.tryParse(startDate) ?? now ?? DateTime.now();
  final normalized = executionTime
      .trim()
      .replaceAll('صباحًا', 'ص')
      .replaceAll('صباحا', 'ص')
      .replaceAll('مساءً', 'م')
      .replaceAll('مساءا', 'م');
  final matches = RegExp(r'(\d{1,2}):(\d{2})\s*([صم])?')
      .allMatches(normalized)
      .toList();
  final start = matches.isEmpty ? null : _parseUnifiedClock(matches.first);
  final end = matches.length > 1 ? _parseUnifiedClock(matches.last) : start;
  final dueClock = end ?? start;
  final hour = dueClock?.hour ?? 0;
  final minute = dueClock?.minute ?? 0;
  final crossesMidnight = start != null && end != null &&
      (end.hour * 60 + end.minute) < (start.hour * 60 + start.minute);
  final localDue = DateTime(
    date.year,
    date.month,
    date.day + (crossesMidnight ? 1 : 0),
    hour,
    minute,
  );
  return localDue.toUtc();
}

/// Restores the original local appointment date when editing a saved row.
/// Older descriptions without that field fall back to the local date of dueAt.
String unifiedTaskAppointmentDateFromDescription(
  String description,
  String dueAt,
) {
  final savedDate = RegExp(
    r'^موعد المهمة:\s*(.*?)\s*$',
    multiLine: true,
  ).firstMatch(description)?.group(1)?.trim();
  if (savedDate != null && savedDate.isNotEmpty) return savedDate;

  final localDue = DateTime.tryParse(dueAt)?.toLocal();
  if (localDue == null) return '';
  return '${localDue.year.toString().padLeft(4, '0')}-'
      '${localDue.month.toString().padLeft(2, '0')}-'
      '${localDue.day.toString().padLeft(2, '0')}';
}

({int hour, int minute})? _parseUnifiedClock(RegExpMatch match) {
  final rawHour = int.tryParse(match.group(1) ?? '');
  final minute = int.tryParse(match.group(2) ?? '');
  final marker = match.group(3);
  if (rawHour == null || minute == null || minute > 59 || rawHour > 23) {
    return null;
  }
  if (marker != null && rawHour > 12) return null;
  final hour = marker == null
      ? rawHour
      : (rawHour % 12) + (marker == 'م' ? 12 : 0);
  return (hour: hour, minute: minute);
}
