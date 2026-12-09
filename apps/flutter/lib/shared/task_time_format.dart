final RegExp _taskClockTimePattern = RegExp(
  r'(\d{1,2}):(\d{2})\s*(ص|م|am|pm)?',
  caseSensitive: false,
);

class _TaskClockTime {
  const _TaskClockTime(this.hour, this.minute);

  final int hour;
  final int minute;

  int get minutesSinceMidnight => hour * 60 + minute;
}

_TaskClockTime? _parseTaskClockTime(RegExpMatch match) {
  var hour = int.tryParse(match.group(1) ?? '');
  final minute = int.tryParse(match.group(2) ?? '');
  if (hour == null || minute == null || hour > 23 || minute > 59) return null;

  final marker = match.group(3)?.toLowerCase();
  if (marker != null && hour <= 12) {
    hour = (hour % 12) + (marker == 'م' || marker == 'pm' ? 12 : 0);
  }
  return _TaskClockTime(hour, minute);
}

String _formatTaskClockTime(_TaskClockTime time) {
  final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
  final minute = time.minute.toString().padLeft(2, '0');
  final marker = time.hour < 12 ? 'ص' : 'م';
  return '$hour:$minute $marker';
}

/// Converts 24-hour clock values in a task execution range to Arabic 12-hour text.
String formatArabicTaskTimeRange(Object? raw) {
  final value = raw?.toString().trim() ?? '';
  if (value.isEmpty) return value;

  final matches = _taskClockTimePattern.allMatches(value).toList();
  if (matches.isEmpty) return value;

  var formatted = value;
  for (final match in matches.reversed) {
    final time = _parseTaskClockTime(match);
    if (time == null) return value;
    formatted = formatted.replaceRange(
      match.start,
      match.end,
      _formatTaskClockTime(time),
    );
  }
  return formatted;
}

/// Returns the start of an execution window as UTC.
DateTime taskStartAtExecutionWindow(String dateText, String timeRange) {
  final parsedDate = DateTime.tryParse(dateText.trim());
  final date = parsedDate ?? DateTime.now();
  final matches = _taskClockTimePattern.allMatches(timeRange).toList();
  final start = matches.isEmpty ? null : _parseTaskClockTime(matches.first);
  if (start == null) {
    return DateTime(date.year, date.month, date.day).toUtc();
  }
  return DateTime(date.year, date.month, date.day, start.hour, start.minute)
      .toUtc();
}

/// Returns the local deadline at the end of the execution window as UTC.
/// If a range crosses midnight, the ending time belongs to the following day.
DateTime taskDeadlineAtExecutionEnd(String dateText, String timeRange) {
  final parsedDate = DateTime.tryParse(dateText.trim());
  final date = parsedDate ?? DateTime.now();
  final matches = _taskClockTimePattern.allMatches(timeRange).toList();
  final end = matches.isEmpty ? null : _parseTaskClockTime(matches.last);
  if (end == null) {
    return DateTime(date.year, date.month, date.day).toUtc();
  }

  var deadline = DateTime(date.year, date.month, date.day, end.hour, end.minute);
  if (matches.length > 1) {
    final start = _parseTaskClockTime(matches.first);
    if (start != null && end.minutesSinceMidnight < start.minutesSinceMidnight) {
      deadline = deadline.add(const Duration(days: 1));
    }
  }
  return deadline.toUtc();
}
