/// Removes the internal unified-task role prefix from user-facing text.
///
/// Task records keep their original title in storage; this helper only changes
/// the text rendered by the Flutter client.
String taskDisplayText(Object? value, {String fallback = ''}) {
  var text = (value ?? '').toString();
  text = text.replaceAll(
    RegExp(
      r'الجدول\s+الموحد\s*[-–—:]\s*[^·•\n]+\s*[·•]\s*',
      caseSensitive: false,
    ),
    '',
  );
  text = text.replaceAll(
    RegExp(r'الجدول\s+الموحد\s*[-–—:]\s*المحاسب', caseSensitive: false),
    '',
  );
  text = text.replaceAll(
    RegExp(r'^الجدول\s+الموحد\s*[-–—:]\s*', caseSensitive: false),
    '',
  );
  text = text.replaceAll(
    RegExp(r'^الجدول\s+الموحد\s*[•]\s*', caseSensitive: false),
    '',
  );
  text = text
      .replaceAll(RegExp(r'\s+([،,.؛!؟»])'), r'$1')
      .replaceAll(RegExp(r'([«"“])\s+'), r'$1')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();
  return text.isEmpty ? fallback : text;
}
