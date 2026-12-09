import 'package:flutter/material.dart';

bool reportMatchesDateRange(
  Map<String, dynamic> row,
  DateTimeRange? range, {
  required bool taskReport,
}) {
  if (range == null) return true;

  final rawDate = taskReport
      ? row['submitted_at'] ??
            row['report_submitted_at'] ??
            row['updated_at'] ??
            row['report_date']
      : row['report_date'] ?? row['submitted_at'] ?? row['created_at'];
  final parsed = rawDate is DateTime
      ? rawDate
      : DateTime.tryParse(rawDate?.toString() ?? '');
  if (parsed == null) return false;

  final localDate = parsed.toLocal();
  final day = DateTime(localDate.year, localDate.month, localDate.day);
  final start = DateTime(range.start.year, range.start.month, range.start.day);
  final endExclusive = DateTime(
    range.end.year,
    range.end.month,
    range.end.day + 1,
  );
  return !day.isBefore(start) && day.isBefore(endExclusive);
}
