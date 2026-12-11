import 'package:supabase_flutter/supabase_flutter.dart';

import 'user_error_messages.dart';

/// Turns task-delete failures into actionable Arabic explanations without
/// changing the server-side deletion rules or retrying the operation.
String taskDeleteErrorMessage(Object error) {
  final raw = _rawPostgrestError(error).toLowerCase();
  if (raw.contains('management_role_required')) {
    return 'رفض الخادم حذف المهمة: يشترط وجود عضوية نشطة في هذه المؤسسة بدور «صاحب المؤسسة» أو «المدير التنفيذي». لم تُحذف المهمة.';
  }
  if (raw.contains('signed_report_immutable')) {
    return 'رفض الخادم حذف المهمة لأن تقريرًا موقّعًا مرتبطًا بها، وحمى التوقيع من الحذف. لم تُحذف المهمة.';
  }
  if (raw.contains('task_not_found')) {
    return 'لم تُحذف المهمة لأنها غير موجودة في المؤسسة الحالية أو لم تعد متاحة.';
  }
  return _fallback(error, item: 'المهمة');
}

/// Turns report-template delete failures into actionable Arabic explanations.
/// The detailed server message is kept for otherwise-unrecognized failures so
/// the screen does not hide the actual cause behind a generic notice.
String reportTemplateDeleteErrorMessage(Object error) {
  final raw = _rawPostgrestError(error).toLowerCase();
  if (raw.contains('management_role_required')) {
    return 'رفض الخادم حذف القالب: يشترط وجود عضوية نشطة في هذه المؤسسة بدور «صاحب المؤسسة» أو «المدير التنفيذي». لم يُحذف القالب.';
  }
  if (raw.contains('report_template_not_found')) {
    return 'لم يُحذف القالب لأنه غير موجود في المؤسسة الحالية أو لم يعد متاحًا.';
  }
  if (raw.contains('report_template_has_snapshots')) {
    return 'لا يمكن حذف القالب لأنه مستخدم في نماذج محفوظة مرتبطة بمهام سابقة. أبقيناه لحماية سجل التقارير.';
  }
  if (raw.contains('report_template_has_submissions')) {
    return 'لا يمكن حذف القالب لوجود تقارير مرسلة محفوظة مرتبطة به. أبقيناه لحماية السجل التاريخي.';
  }
  if (raw.contains('report_template_has_dynamic_reports')) {
    return 'لا يمكن حذف القالب لوجود تقارير موظفين محفوظة مرتبطة به. أبقيناه لحماية السجل التاريخي.';
  }
  if (error is PostgrestException && error.code == '23503') {
    return 'لا يمكن حذف القالب لوجود سجلات مرتبطة به. لم يُحذف القالب حفاظًا على البيانات.';
  }
  if (error is PostgrestException && error.code == 'PGRST202') {
    return 'تعذر حذف القالب لأن خدمة قاعدة البيانات لا تتعرف على إجراء الحذف. يلزم مزامنة نسخة الخدمة مع التطبيق؛ لم يُحذف القالب.';
  }
  return _fallback(error, item: 'القالب');
}

String _rawPostgrestError(Object error) {
  if (error is! PostgrestException) return error.toString();
  return [error.code, error.message, error.details, error.hint]
      .whereType<String>()
      .where((part) => part.trim().isNotEmpty)
      .join(' ');
}

String _fallback(Object error, {required String item}) {
  if (error is PostgrestException && error.code == '42501') {
    final details = [error.message, error.details, error.hint]
        .whereType<String>()
        .map(_oneLine)
        .where((part) => part.isNotEmpty)
        .join(' — ');
    final reason = details.isEmpty
        ? 'رفض الخادم العملية بسبب قاعدة حماية لم يذكر تفاصيلها'
        : details;
    return 'رفض الخادم حذف $item. السبب الذي أعاده: $reason (رمز الخدمة: 42501).';
  }

  final friendly = userErrorMessage(error, fallback: '');
  if (friendly.isNotEmpty) return '$friendly لم يتم حذف $item.';

  if (error is PostgrestException) {
    final code = error.code?.trim() ?? '';
    final details = [error.message, error.details, error.hint]
        .whereType<String>()
        .map(_oneLine)
        .where((part) => part.isNotEmpty)
        .join(' — ');
    final reason = details.isEmpty ? 'لم يرسل الخادم تفاصيل إضافية' : details;
    final codeLabel = code.isEmpty ? '' : ' (رمز الخدمة: $code)';
    return 'تعذر حذف $item. السبب الذي أعاده الخادم: $reason$codeLabel.';
  }

  final reason = _oneLine(error.toString().replaceFirst('Exception: ', ''));
  if (reason.isNotEmpty) return 'تعذر حذف $item. السبب: $reason';
  return 'تعذر حذف $item لسبب غير محدد. لم تُحذف بيانات.';
}

String _oneLine(String value) {
  final cleaned = value
      .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();
  return cleaned.length > 240 ? cleaned.substring(0, 240) : cleaned;
}
