import 'package:alshaeri_mobile/features/tasks/task_display_window.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shows only the initial page without changing complete results', () {
    final window = TaskDisplayWindow(pageSize: 20);
    final completeResults = List<int>.generate(57, (index) => index);

    final firstPage = window.page('tasks|all', completeResults);

    expect(firstPage, List<int>.generate(20, (index) => index));
    expect(completeResults, hasLength(57));
    expect(window.hasMore('tasks|all', completeResults.length), isTrue);
  });

  test('expands by a page and caps at the full result count', () {
    final window = TaskDisplayWindow(pageSize: 20);

    expect(window.showMore('ledger|all', 57), 40);
    expect(window.showMore('ledger|all', 57), 57);
    expect(window.hasMore('ledger|all', 57), isFalse);
  });

  test('resets the displayed page when the filter key changes', () {
    final window = TaskDisplayWindow(pageSize: 20);

    window.showMore('tasks|all', 100);
    expect(window.visibleCount('tasks|all', 100), 40);
    expect(window.visibleCount('tasks|late', 100), 20);
  });

  test('handles totals smaller than one page', () {
    final window = TaskDisplayWindow(pageSize: 20);

    expect(window.visibleCount('reports|employee-a', 3), 3);
    expect(window.hasMore('reports|employee-a', 3), isFalse);
  });
}
