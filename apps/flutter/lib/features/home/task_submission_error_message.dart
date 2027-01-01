import '../../shared/user_error_messages.dart';

String taskSubmissionErrorDetail(
  Object error, {
  String fallback = 'تعذر إرسال المهام. تحقق من البيانات والصلاحيات ثم حاول مرة أخرى.',
}) {
  final text = error.toString().replaceFirst('Exception: ', '').trim();
  final containsArabic = RegExp(r'[\u0600-\u06FF]').hasMatch(text);
  final isTechnicalError = text.startsWith('PostgrestException') ||
      text.startsWith('SocketException') ||
      text.startsWith('TimeoutException') ||
      text.startsWith('ClientException');
  if (containsArabic && !isTechnicalError) {
    return text;
  }
  return userErrorMessage(error, fallback: fallback);
}

String taskSubmissionErrorMessage(Object error) {
  return 'تعذر إرسال الجدول: ${taskSubmissionErrorDetail(error)}';
}
