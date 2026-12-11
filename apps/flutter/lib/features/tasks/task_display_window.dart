/// Controls how much of an already-filtered collection is built in the UI.
///
/// It deliberately does not mutate or truncate the source collection. Search,
/// filters, counts, grouping and exports must continue to use the full results.
class TaskDisplayWindow {
  TaskDisplayWindow({this.pageSize = 50}) : assert(pageSize > 0);

  final int pageSize;
  String? _queryKey;
  int _visibleCount = 0;

  int visibleCount(String queryKey, int totalCount) {
    _syncQuery(queryKey);
    return _visibleCount < totalCount ? _visibleCount : totalCount;
  }

  bool hasMore(String queryKey, int totalCount) =>
      visibleCount(queryKey, totalCount) < totalCount;

  int showMore(String queryKey, int totalCount) {
    final currentCount = visibleCount(queryKey, totalCount);
    final expandedCount = currentCount + pageSize;
    _visibleCount = expandedCount < totalCount ? expandedCount : totalCount;
    return _visibleCount;
  }

  List<T> page<T>(String queryKey, List<T> completeResults) =>
      completeResults.take(visibleCount(queryKey, completeResults.length)).toList();

  void _syncQuery(String queryKey) {
    if (_queryKey == queryKey) return;
    _queryKey = queryKey;
    _visibleCount = pageSize;
  }
}
