class CampaignCalculation {
  const CampaignCalculation({
    required this.tenDayCampaign,
    required this.monthlyCampaign,
    required this.statusTitle,
    required this.statusMessage,
    required this.errorMessage,
    required this.invalidField,
    required this.warning,
    required this.netInUnits,
    required this.effectivePackage,
  });

  final String tenDayCampaign;
  final String monthlyCampaign;
  final String statusTitle;
  final String statusMessage;
  final String? errorMessage;
  final String? invalidField;
  final String? warning;
  final String? netInUnits;
  final String? effectivePackage;

  bool get isError => errorMessage != null;
}

CampaignCalculation calculateCampaign({
  required String netWithdrawals,
  required bool quantityByPackage,
  required String itemPackage,
  required String periodMonths,
  required String defaultPackage,
}) {
  const empty = '-';

  CampaignCalculation result({
    String tenDay = empty,
    String monthly = empty,
    String title = '',
    String message = '',
    String? error,
    String? invalidField,
    String? warning,
    String? netInUnits,
    String? effectivePackage,
  }) =>
      CampaignCalculation(
        tenDayCampaign: tenDay,
        monthlyCampaign: monthly,
        statusTitle: title,
        statusMessage: message,
        errorMessage: error,
        invalidField: invalidField,
        warning: warning,
        netInUnits: netInUnits,
        effectivePackage: effectivePackage,
      );

  CampaignCalculation invalid(String field, String message) => result(
        error: message,
        invalidField: field,
        title: message,
        message: '',
      );

  final months = _parseCampaignNumber(periodMonths);
  if (months == null || months < 0.1 || months > 120) {
    return invalid('period', 'أشهر الفترة يجب أن تكون بين 0.1 و120');
  }

  if (netWithdrawals.trim().isEmpty) {
    return result(title: 'أدخل صافي المسحوبات');
  }

  var units = _parseCampaignNumber(netWithdrawals);
  if (units == null) {
    return invalid('withdrawals', 'رقم غير صالح في صافي المسحوبات');
  }
  if (units.abs() > 1e9) {
    return invalid('withdrawals', 'الرقم كبير جداً');
  }

  String? warning;
  double? effectivePackage;
  if (quantityByPackage) {
    final itemPackageRaw = itemPackage.trim();
    final parsedItemPackage = itemPackageRaw.isEmpty
        ? null
        : _parseCampaignNumber(itemPackageRaw);
    if (parsedItemPackage != null && parsedItemPackage > 0) {
      effectivePackage = parsedItemPackage;
    } else {
      final parsedDefault = _parseCampaignNumber(defaultPackage);
      if (parsedDefault == null || parsedDefault <= 0) {
        return invalid(
          itemPackageRaw.isEmpty ? 'defaultPackage' : 'itemPackage',
          'العبوة يجب أن تكون أكبر من صفر',
        );
      }
      effectivePackage = parsedDefault;
      if (itemPackageRaw.isNotEmpty) {
        warning = 'عبوة الصنف غير صالحة، استُخدمت العبوة الافتراضية';
      }
    }
    units *= effectivePackage!;
  }

  if (units == 0) {
    return result(
      tenDay: '0',
      monthly: '0',
      title: 'لا توجد حركة (صفر) - لا يُحمّل',
      warning: warning,
      netInUnits: quantityByPackage
          ? 'بوحدة الصرف = ${_formatCampaignNumber(units)}'
          : null,
      effectivePackage: effectivePackage == null
          ? null
          : _formatCampaignNumber(effectivePackage),
    );
  }

  final tenDayAverage = units / (months * 3);
  final monthlyAverage = units / months;
  final tenDay = units <= 0
      ? 0
      : tenDayAverage >= 0.45
          ? tenDayAverage.round()
          : tenDayAverage >= 0.25
              ? 1
              : 0;
  final monthly = units <= 0
      ? 0
      : monthlyAverage >= 0.55
          ? monthlyAverage.round()
          : 0;

  final statusTitle = units < 0
      ? 'D - مرتجع'
      : tenDay > 0
          ? 'A - أساسي (كل 10 أيام)'
          : monthly > 0
              ? 'B - متوسط (شهري)'
              : 'C - بطيء / بالطلب';
  final statusMessage = units < 0
      ? 'مرتجع بالكامل - لا يُحمّل'
      : tenDay > 0
          ? 'أساسي في حملة 10 أيام'
          : monthly > 0
              ? 'يُضاف في الحملة الشهرية'
              : 'بالطلب فقط';

  return result(
    tenDay: tenDay.toString(),
    monthly: monthly.toString(),
    title: statusTitle,
    message: statusMessage,
    warning: warning,
    netInUnits: quantityByPackage
        ? 'بوحدة الصرف = ${_formatCampaignNumber(units)}'
        : null,
    effectivePackage: effectivePackage == null
        ? null
        : _formatCampaignNumber(effectivePackage),
  );
}

double? _parseCampaignNumber(String input) {
  var normalized = input.trim();
  const arabicDigits = '٠١٢٣٤٥٦٧٨٩';
  const persianDigits = '۰۱۲۳۴۵۶۷۸۹';
  normalized = normalized.replaceAllMapped(
    RegExp('[٠-٩]'),
    (match) => arabicDigits.indexOf(match.group(0)!).toString(),
  );
  normalized = normalized.replaceAllMapped(
    RegExp('[۰-۹]'),
    (match) => persianDigits.indexOf(match.group(0)!).toString(),
  );
  normalized = normalized.replaceAll(RegExp('[٫,،]'), '.');
  if (!RegExp(r'^-?\d+(\.\d+)?$|^-?\.\d+$').hasMatch(normalized)) {
    return null;
  }
  final value = double.tryParse(normalized);
  return value != null && value.isFinite ? value : null;
}

String _formatCampaignNumber(double value) =>
    value.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
