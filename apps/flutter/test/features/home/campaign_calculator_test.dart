import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alshaeri_mobile/features/home/campaign_calculator.dart';
import 'package:alshaeri_mobile/features/home/campaign_calculator_screen.dart';

void main() {
  group('calculateCampaign', () {
    test('calculates 10-day and monthly quantities from the reference example', () {
      final result = calculateCampaign(
        netWithdrawals: '755',
        quantityByPackage: false,
        itemPackage: '',
        periodMonths: '11',
        defaultPackage: '1',
      );

      expect(result.tenDayCampaign, '23');
      expect(result.monthlyCampaign, '69');
      expect(result.statusTitle, 'A - أساسي (كل 10 أيام)');
      expect(result.statusMessage, 'أساسي في حملة 10 أيام');
    });

    test('accepts Arabic-Indic digits and decimal separators', () {
      final result = calculateCampaign(
        netWithdrawals: '٧٥٥',
        quantityByPackage: false,
        itemPackage: '',
        periodMonths: '١١',
        defaultPackage: '١',
      );

      expect(result.tenDayCampaign, '23');
      expect(result.monthlyCampaign, '69');
    });

    test('converts package quantity using the item package size', () {
      final result = calculateCampaign(
        netWithdrawals: '10',
        quantityByPackage: true,
        itemPackage: '6',
        periodMonths: '1',
        defaultPackage: '12',
      );

      expect(result.netInUnits, 'بوحدة الصرف = 60');
      expect(result.effectivePackage, '6');
      expect(result.tenDayCampaign, '20');
      expect(result.monthlyCampaign, '60');
    });

    test('uses the default package and warns for an invalid item package', () {
      final result = calculateCampaign(
        netWithdrawals: '10',
        quantityByPackage: true,
        itemPackage: '0',
        periodMonths: '1',
        defaultPackage: '12',
      );

      expect(result.netInUnits, 'بوحدة الصرف = 120');
      expect(result.effectivePackage, '12');
      expect(result.warning, 'عبوة الصنف غير صالحة، استُخدمت العبوة الافتراضية');
      expect(result.tenDayCampaign, '40');
      expect(result.monthlyCampaign, '120');
    });

    test('rejects invalid periods and package sizes', () {
      final invalidPeriod = calculateCampaign(
        netWithdrawals: '10',
        quantityByPackage: false,
        itemPackage: '',
        periodMonths: '121',
        defaultPackage: '1',
      );
      expect(invalidPeriod.invalidField, 'period');
      expect(invalidPeriod.isError, isTrue);

      final invalidPackage = calculateCampaign(
        netWithdrawals: '10',
        quantityByPackage: true,
        itemPackage: '',
        periodMonths: '1',
        defaultPackage: '0',
      );
      expect(invalidPackage.invalidField, 'defaultPackage');
      expect(invalidPackage.isError, isTrue);
    });

    test('classifies monthly, by-request, return, and zero quantities', () {
      final monthly = _calculate('0.6');
      expect(monthly.monthlyCampaign, '1');
      expect(monthly.statusTitle, 'B - متوسط (شهري)');

      final byRequest = _calculate('0.2');
      expect(byRequest.tenDayCampaign, '0');
      expect(byRequest.monthlyCampaign, '0');
      expect(byRequest.statusTitle, 'C - بطيء / بالطلب');

      final returned = _calculate('-20');
      expect(returned.tenDayCampaign, '0');
      expect(returned.monthlyCampaign, '0');
      expect(returned.statusTitle, 'D - مرتجع');

      final zero = _calculate('0');
      expect(zero.tenDayCampaign, '0');
      expect(zero.monthlyCampaign, '0');
      expect(zero.statusTitle, 'لا توجد حركة (صفر) - لا يُحمّل');
    });
  });

  testWidgets('item package replaces the hidden default package field', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'campaign_calculator_default_package': '12',
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: CampaignCalculatorScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('عبوة افتراضية'), findsNothing);
    final itemPackageLabel = find.text('عبوة الصنف');
    final withdrawalsLabel = find.text('صافي المسحوبات');
    expect(itemPackageLabel, findsOneWidget);
    expect(
      tester.getTopLeft(itemPackageLabel).dy,
      tester.getTopLeft(withdrawalsLabel).dy,
    );

    await tester.enterText(find.byType(TextField).first, '10');
    await tester.pump();
    expect(find.text('بوحدة الصرف = 120 (العبوة 12)'), findsOneWidget);
  });
}

CampaignCalculation _calculate(String withdrawals) => calculateCampaign(
      netWithdrawals: withdrawals,
      quantityByPackage: false,
      itemPackage: '',
      periodMonths: '1',
      defaultPackage: '1',
    );
