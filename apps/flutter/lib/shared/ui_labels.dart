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
