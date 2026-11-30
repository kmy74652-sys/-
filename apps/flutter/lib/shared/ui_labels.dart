class UiLabels {
  static String reportStatus(String status) {
    switch (status) {
      case 'draft': return 'مسودة';
      case 'submitted': return 'بانتظار المراجعة';
      case 'approved': return 'معتمد';
      case 'rejected': return 'مرفوض';
      case 'returned': return 'معاد للتعديل';
      case 'in_progress': return 'قيد التنفيذ';
      case 'completed': return 'مكتمل';
      default: return status.trim().isEmpty ? 'غير محدد' : status;
    }
  }
}


String formatArabicTime(DateTime value) {
  final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
  final marker = value.hour < 12 ? 'ص' : 'م';
  return '$hour:${value.minute.toString().padLeft(2, '0')} $marker';
}
String formatArabicDateTime(DateTime value) => '${value.year}/${value.month.toString().padLeft(2, '0')}/${value.day.toString().padLeft(2, '0')} · ${formatArabicTime(value)}';
String uiRoleLabel(String value) {
  const labels = {'employee': 'موظف', 'manager': 'مدير', 'admin': 'مدير', 'supervisor': 'مشرف'};
  return labels[value.trim().toLowerCase()] ?? value;
}
String uiActivityLabel(String value) => value.trim().isEmpty ? 'إجراء' : value;
String uiStatusLabel(String value) => UiLabels.reportStatus(value);
