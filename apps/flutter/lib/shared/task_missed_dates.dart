/// Returns distinct local calendar dates on which a task was missed, excluding
/// any stale due date that predates the dispatch represented by this task.
List<String> missedTaskDatesForDispatch(
  Iterable<String> candidateDates, {
  required String sentAt,
}) {
  DateTime? localDay(String raw) {
    final parsed = DateTime.tryParse(raw)?.toLocal();
    return parsed == null ? null : DateTime(parsed.year, parsed.month, parsed.day);
  }

  final dispatchDay = localDay(sentAt);
  final byDay = <String, String>{};
  for (final raw in candidateDates.where((value) => value.isNotEmpty)) {
    final day = localDay(raw);
    if (day == null) continue;
    if (dispatchDay != null && day.isBefore(dispatchDay)) continue;
    final key = '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    byDay.putIfAbsent(key, () => raw);
  }
  final dates = byDay.values.toList()
    ..sort((a, b) {
      final left = DateTime.tryParse(a)?.toLocal();
      final right = DateTime.tryParse(b)?.toLocal();
      if (left == null || right == null) return a.compareTo(b);
      return left.compareTo(right);
    });
  return dates;
}
