import '../../shared/user_error_messages.dart';

String taskSubmissionErrorMessage(Object error) {
  final text = error.toString().replaceFirst('Exception: ', '').trim();
  final containsArabic = RegExp(r'[\u0600-\u06FF]').hasMatch(text);
  final isTechnicalError = text.startsWith('PostgrestException') ||
      text.startsWith('SocketException') ||
      text.startsWith('TimeoutException') ||
      text.startsWith('ClientException');
  if (containsArabic && !isTechnicalError) {
    return 'تعذر إرسال الجدول: $text';
  }
  return 'تعذر إرسال الجدول: ${userErrorMessage(error)}';
}
