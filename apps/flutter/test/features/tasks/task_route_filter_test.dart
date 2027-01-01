import 'package:flutter_test/flutter_test.dart';

import '../../../lib/features/tasks/task_route_filter.dart';

void main() {
  test('late ledger route overrides a remembered approved filter', () {
    final result = resolveTaskRouteFilter(
      previousView: 'ledger',
      previousStatus: 'approved',
      requestedView: 'ledger',
      requestedStatus: 'late',
    );

    expect(result.view, 'ledger');
    expect(result.status, 'late');
  });

  test('changing to a new view without a status does not inherit another view filter', () {
    final result = resolveTaskRouteFilter(
      previousView: 'tasks',
      previousStatus: 'approved',
      requestedView: 'ledger',
      requestedStatus: null,
    );

    expect(result.view, 'ledger');
    expect(result.status, 'all');
  });

  test('unsupported query values preserve the current selection', () {
    final result = resolveTaskRouteFilter(
      previousView: 'ledger',
      previousStatus: 'late',
      requestedView: 'unknown',
      requestedStatus: 'unknown',
    );

    expect(result.view, 'ledger');
    expect(result.status, 'late');
  });
}
