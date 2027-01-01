class TaskRouteFilter {
  const TaskRouteFilter({required this.view, required this.status});

  final String view;
  final String status;
}

TaskRouteFilter resolveTaskRouteFilter({
  required String previousView,
  required String previousStatus,
  required String? requestedView,
  required String? requestedStatus,
}) {
  const supportedViews = {'tasks', 'ledger'};
  const supportedStatuses = {
    'all',
    'pending',
    'in_progress',
    'submitted',
    'approved',
    'rejected',
    'late',
  };
  final hasRequestedView = supportedViews.contains(requestedView);
  final view = hasRequestedView ? requestedView! : previousView;
  final status = supportedStatuses.contains(requestedStatus)
      ? requestedStatus!
      : hasRequestedView && view != previousView
          ? 'all'
          : previousStatus;
  return TaskRouteFilter(view: view, status: status);
}
