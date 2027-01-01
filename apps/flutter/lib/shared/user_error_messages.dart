import 'package:supabase_flutter/supabase_flutter.dart';

/// يحوّل أخطاء الخدمات وقاعدة البيانات إلى رسائل مفهومة للمستخدم.
/// التفاصيل التقنية لا تُعرض في الواجهة، وتبقى مخصصة للسجل الداخلي فقط.
String userErrorMessage(Object error, {String fallback = 'تعذر إكمال العملية. حاول مرة أخرى.'}) {
  final raw = error is PostgrestException
      ? '${error.code ?? ''} ${error.message} ${error.details ?? ''}'
      : error.toString();
  final text = raw.toLowerCase();
  if (text.contains('not_authenticated') ||
      text.contains('session_refresh_failed') ||
      text.contains('unauthorized') ||
      text.contains('jwt expired') ||
      text.contains('token expired') ||
      text.contains('token has expired') ||
      text.contains('expired token') ||
      text.contains('invalid jwt') ||
      text.contains('session expired') ||
      text.contains('انتهت جلسة الدخول') ||
      text.contains('سجّل الدخول مجددًا') ||
      text.contains('سجل الدخول مرة أخرى') ||
      text.contains('401')) {
    return 'انتهت جلسة الدخول. سجّل الدخول مرة أخرى ثم حاول.';
  }
  if (text.contains('permission_denied') || text.contains('42501') || text.contains('forbidden') || text.contains('403')) {
    return 'ليست لديك صلاحية تنفيذ هذا الإجراء.';
  }
  if (text.contains('not_found') || text.contains('task_not_found') || text.contains('pgrst116')) {
    return 'العنصر المطلوب غير موجود أو لم يعد متاحًا.';
  }
  if (text.contains('employee_not_active')) {
    return 'حساب الموظف غير نشط حاليًا.';
  }
  if (text.contains('assignment_invalid') || text.contains('role_assignment')) {
    return 'لا يوجد إسناد صالح لهذا الإجراء على حسابك. تواصل مع الإدارة.';
  }
  if (text.contains('dynamic_report_form_not_available')) {
    return 'نموذج التقرير غير متاح حاليًا أو لم يعد معتمدًا.';
  }
  if (text.contains('dynamic_report_required_field')) {
    return 'أكمل الحقول المطلوبة في التقرير ثم حاول مرة أخرى.';
  }
  if (text.contains('report_form_version_requires_approval') ||
      text.contains('report_form_version_required')) {
    return 'قالب التقرير لا يملك إصدارًا منشورًا ومعتمدًا. اعتمد الإصدار ثم حاول مرة أخرى.';
  }
  if (text.contains('report_form_fields_required')) {
    return 'قالب التقرير المعتمد لا يحتوي على حقول قابلة للتعبئة.';
  }
  if (text.contains('report_template_role_mismatch')) {
    return 'قالب التقرير لا يطابق الدور الوظيفي المحدد للمهمة.';
  }
  if (text.contains('report_form_version_without_template')) {
    return 'تعذر ربط إصدار التقرير بالقالب المحدد. اختر القالب مرة أخرى.';
  }
  if (text.contains('consolidated_report_tasks_required')) {
    return 'حدد مهمة واحدة على الأقل لإنشاء التقرير الموحد.';
  }
  if (text.contains('consolidated_report_task_invalid')) {
    return 'إحدى المهام المحددة لا تخص الموظف المختار أو لم تعد متاحة.';
  }
  if (text.contains('consolidated_report_task_already_grouped')) {
    return 'إحدى المهام مرتبطة مسبقًا بتقرير موحد آخر.';
  }
  if (text.contains('consolidated_report_task_has_report')) {
    return 'لا يمكن نقل مهمة أُرسل تقريرها سابقًا إلى تقرير موحد جديد.';
  }
  if (text.contains('consolidated_report_duplicate_tasks')) {
    return 'لا يمكن تكرار المهمة داخل التقرير الموحد.';
  }
  if (text.contains('task_role_missing')) {
    return 'حدد الدور الوظيفي للمهمة قبل اختيار قالب التقرير.';
  }
  if (text.contains('already_approved')) {
    return 'تم اعتماد هذا العنصر ولا يمكن تعديله.';
  }
  if (text.contains('already_submitted')) {
    return 'تم إرسال هذا التقرير مسبقًا ولا يمكن إرساله مرة أخرى.';
  }
  if (text.contains('invalid_progress_status')) {
    return 'لا يمكن تغيير الحالة من المرحلة الحالية. حدّث الشاشة وحاول مرة أخرى.';
  }
  if (text.contains('task_report_required')) {
    return 'أكمل التقرير المطلوب وأرسله قبل إنهاء المهمة.';
  }
  if (text.contains('invalid_report_table_option') ||
      text.contains('invalid_report_field_option') ||
      text.contains('duplicate_report_field_option')) {
    return 'إحدى قيم القوائم في نموذج التقرير لا تطابق خيارات القالب المعتمد. اختر الخيار مجددًا ثم أعد الإرسال.';
  }
  if (text.contains('duplicate') || text.contains('23505')) {
    return 'هذه البيانات موجودة مسبقًا. راجع القيم ثم حاول مرة أخرى.';
  }
  if (text.contains('network') || text.contains('socket') || text.contains('timeout') || text.contains('connection')) {
    return 'تعذر الاتصال بالخدمة. تحقق من الإنترنت ثم حاول مرة أخرى.';
  }
  if (text.contains('pdf_empty')) return 'تعذر إنشاء ملف PDF لأن البيانات فارغة.';
  if (text.contains('attachment_download_failed')) return 'تعذر تحميل المرفق للمعاينة داخل التطبيق.';
  if (text.contains('storage') || text.contains('upload')) return 'تعذر رفع المرفق. تحقق من الاتصال وحجم الملف ثم حاول مرة أخرى.';
  return fallback;
}
