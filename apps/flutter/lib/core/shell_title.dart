String shellTitleForUri(Uri uri) {
  final path = uri.path;
  if (path == '/') return 'الرئيسية';
  if (path == '/campaign-calculator') return 'حاسبة الحملة';
  if (path == '/tasks' || path.startsWith('/tasks/')) return 'المهام';
  if (path == '/admin/unified-tasks') return 'المهام';
  if (path == '/attachments') return 'مكتبة المرفقات';
  if (path == '/settings') return 'إعدادات التطبيق والحساب';
  if (path.startsWith('/reports')) return 'التقارير';
  if (path == '/hr') return 'الموارد البشرية';
  if (path == '/admin/performance') return 'تحليلات أداء الموظفين والفروع';
  if (path == '/admin/report-designer') return 'مصمم التقارير';
  if (path == '/admin') {
    switch (uri.queryParameters['section']) {
      case 'employees':
        return 'الموظفون';
      case 'activity':
        return 'سجل النشاط';
    }
  }
  return 'الرئيسية';
}
