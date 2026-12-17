import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'campaign_calculator.dart';

class CampaignCalculatorScreen extends StatefulWidget {
  const CampaignCalculatorScreen({super.key});

  @override
  State<CampaignCalculatorScreen> createState() =>
      _CampaignCalculatorScreenState();
}

class _CampaignCalculatorScreenState extends State<CampaignCalculatorScreen> {
  static const _monthsKey = 'campaign_calculator_period_months';
  static const _defaultPackageKey = 'campaign_calculator_default_package';

  final _withdrawalsController = TextEditingController();
  final _itemPackageController = TextEditingController();
  final _monthsController = TextEditingController(text: '1');
  final _defaultPackageController = TextEditingController(text: '1');
  bool _quantityByPackage = false;

  CampaignCalculation get _calculation => calculateCampaign(
        netWithdrawals: _withdrawalsController.text,
        quantityByPackage: _quantityByPackage,
        itemPackage: _itemPackageController.text,
        periodMonths: _monthsController.text,
        defaultPackage: _defaultPackageController.text,
      );

  @override
  void initState() {
    super.initState();
    unawaited(_restoreSavedSettings());
  }

  Future<void> _restoreSavedSettings() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!mounted) return;
      final months = preferences.getString(_monthsKey);
      final defaultPackage = preferences.getString(_defaultPackageKey);
      if (months != null) _monthsController.text = months;
      if (defaultPackage != null) _defaultPackageController.text = defaultPackage;
      setState(() {});
    } catch (_) {
      // The calculator remains usable with its default values if local
      // preferences are unavailable.
    }
  }

  Future<void> _saveSetting(String key, String value) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(key, value);
    } catch (_) {
      // Saving these optional calculator defaults must not block calculation.
    }
  }

  void _reset() {
    setState(() {
      _withdrawalsController.clear();
      _itemPackageController.clear();
      _monthsController.text = '1';
      _defaultPackageController.text = '1';
      _quantityByPackage = false;
    });
    unawaited(_saveSetting(_monthsKey, '1'));
    unawaited(_saveSetting(_defaultPackageKey, '1'));
  }

  @override
  void dispose() {
    _withdrawalsController.dispose();
    _itemPackageController.dispose();
    _monthsController.dispose();
    _defaultPackageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final calculation = _calculation;
    return ColoredBox(
      color: const Color(0xFFF5F6F8),
      child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE3E5E8)),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x18000000),
                      blurRadius: 7,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'حاسبة الحملة',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF222222),
                        ),
                      ),
                      const SizedBox(height: 28),
                      _field(
                        label: 'صافي المسحوبات',
                        controller: _withdrawalsController,
                        invalid: calculation.invalidField == 'withdrawals',
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Checkbox(
                            value: _quantityByPackage,
                            onChanged: (value) => setState(
                              () => _quantityByPackage = value ?? false,
                            ),
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                          const Text(
                            'الكمية بالعبوة',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                          const Spacer(),
                        ],
                      ),
                      const Padding(
                        padding: EdgeInsets.only(top: 1),
                        child: Text(
                          'فعّلها إذا كان الرقم المُدخل بالعبوة وليس بالوحدة',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            color: Color(0xFF777777),
                            fontSize: 13,
                          ),
                        ),
                      ),
                      if (_quantityByPackage) ...[
                        const SizedBox(height: 8),
                        _field(
                          label: 'عبوة الصنف',
                          placeholder: 'اختياري',
                          controller: _itemPackageController,
                          invalid: calculation.invalidField == 'itemPackage',
                          onChanged: (_) => setState(() {}),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: _field(
                              label: 'أشهر الفترة',
                              controller: _monthsController,
                              invalid: calculation.invalidField == 'period',
                              onChanged: (value) {
                                setState(() {});
                                unawaited(_saveSetting(_monthsKey, value));
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _field(
                              label: 'عبوة افتراضية',
                              controller: _defaultPackageController,
                              invalid: calculation.invalidField ==
                                  'defaultPackage',
                              onChanged: (value) {
                                setState(() {});
                                unawaited(
                                  _saveSetting(_defaultPackageKey, value),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'أشهر الفترة: المدة التي تغطيها المسحوبات. العبوة الافتراضية تُستخدم إن تُركت عبوة الصنف فارغة.',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          color: Color(0xFF666666),
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                      if (calculation.netInUnits != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          '${calculation.netInUnits} (العبوة ${calculation.effectivePackage})',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFF555555),
                            fontSize: 13,
                          ),
                        ),
                      ],
                      if (calculation.warning != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          calculation.warning!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFFB06000),
                            fontSize: 13,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: _resultCard(
                              label: 'حملة 10 أيام',
                              value: calculation.tenDayCampaign,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _resultCard(
                              label: 'حملة شهرية',
                              value: calculation.monthlyCampaign,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: calculation.isError
                              ? const Color(0xFFFDECEA)
                              : const Color(0xFFF1F3F4),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Column(
                          children: [
                            if (calculation.statusTitle.isNotEmpty)
                              Text(
                                calculation.statusTitle,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: calculation.isError
                                      ? const Color(0xFFB3261E)
                                      : const Color(0xFF222222),
                                  fontWeight: calculation.statusMessage.isEmpty
                                      ? FontWeight.normal
                                      : FontWeight.w700,
                                  fontSize: 16,
                                ),
                              ),
                            if (calculation.statusMessage.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                calculation.statusMessage,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Color(0xFF333333),
                                  fontSize: 15,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 48,
                        child: FilledButton(
                          onPressed: _reset,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFFD93025),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                          child: const Text(
                            'إعادة تعيين',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ),
    );
  }

  Widget _field({
    required String label,
    required TextEditingController controller,
    required bool invalid,
    required ValueChanged<String> onChanged,
    String? placeholder,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Text(
              label,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Color(0xFF222222),
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
          ),
          TextField(
            controller: controller,
            onChanged: onChanged,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true, signed: true),
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 17, color: Color(0xFF222222)),
            decoration: InputDecoration(
              hintText: placeholder,
              isDense: true,
              filled: invalid,
              fillColor: invalid ? const Color(0xFFFDECEA) : Colors.white,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(9),
                borderSide: BorderSide(
                  color: invalid
                      ? const Color(0xFFD93025)
                      : const Color(0xFFBBBBBB),
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(9),
                borderSide: BorderSide(
                  color: invalid
                      ? const Color(0xFFD93025)
                      : const Color(0xFFBBBBBB),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(9),
                borderSide: BorderSide(
                  color: invalid
                      ? const Color(0xFFD93025)
                      : const Color(0xFF1A73E8),
                  width: 1.5,
                ),
              ),
            ),
          ),
        ],
      );

  Widget _resultCard({required String label, required String value}) =>
      Container(
        height: 94,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFE8F0FE),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15, color: Color(0xFF222222)),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 30,
                height: 1.1,
                fontWeight: FontWeight.w800,
                color: Color(0xFF1A73E8),
              ),
            ),
          ],
        ),
      );
}
