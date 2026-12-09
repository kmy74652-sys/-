import 'package:flutter/services.dart';

final reportNumberInputFormatter = FilteringTextInputFormatter.allow(
  RegExp(r'[0-9٠-٩۰-۹.,،٬٫%()\-\s]'),
);

num? parseReportNumberInput(String raw) {
  var value = raw
      .replaceAll('٠', '0')
      .replaceAll('١', '1')
      .replaceAll('٢', '2')
      .replaceAll('٣', '3')
      .replaceAll('٤', '4')
      .replaceAll('٥', '5')
      .replaceAll('٦', '6')
      .replaceAll('٧', '7')
      .replaceAll('٨', '8')
      .replaceAll('٩', '9')
      .replaceAll('۰', '0')
      .replaceAll('۱', '1')
      .replaceAll('۲', '2')
      .replaceAll('۳', '3')
      .replaceAll('۴', '4')
      .replaceAll('۵', '5')
      .replaceAll('۶', '6')
      .replaceAll('۷', '7')
      .replaceAll('۸', '8')
      .replaceAll('۹', '9')
      .replaceAll('٫', '.')
      .trim();
  if (value.isEmpty) return null;

  var negative = false;
  if (value.startsWith('(') || value.endsWith(')')) {
    if (!(value.startsWith('(') && value.endsWith(')'))) return null;
    negative = true;
    value = value.substring(1, value.length - 1).trim();
  }
  if (value.endsWith('%')) value = value.substring(0, value.length - 1).trim();
  value = value.replaceAll(RegExp(r'[\s,،٬]'), '');
  if (!RegExp(r'^(?:\d+(?:\.\d*)?|\.\d+)$').hasMatch(value)) {
    if (negative || !value.startsWith('-')) return null;
    value = value.substring(1);
    if (!RegExp(r'^(?:\d+(?:\.\d*)?|\.\d+)$').hasMatch(value)) {
      return null;
    }
    negative = true;
  }
  final parsed = num.tryParse(value);
  if (parsed == null || !parsed.isFinite) return null;
  return negative ? -parsed : parsed;
}
