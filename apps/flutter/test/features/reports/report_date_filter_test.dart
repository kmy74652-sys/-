import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/features/reports/report_date_filter.dart';

void main() {
  final range = DateTimeRange(
    start: DateTime(2026, 12, 1),
    end: DateTime(2026, 12, 7),
  );

  group('reportMatchesDateRange', () {
    test('includes both boundary dates for task reports', () {
      expect(
        reportMatchesDateRange(
          {'submitted_at': '2026-12-01T00:00:00'},
          range,
          taskReport: true,
        ),
        isTrue,
      );
      expect(
        reportMatchesDateRange(
          {'submitted_at': '2026-12-07T23:59:59'},
          range,
          taskReport: true,
        ),
        isTrue,
      );
    });

    test('uses report_date for form reports', () {
      expect(
        reportMatchesDateRange(
          {
            'report_date': '2026-12-05',
            'submitted_at': '2026-11-30T23:00:00',
          },
          range,
          taskReport: false,
        ),
        isTrue,
      );
    });

    test('excludes dates outside the period and reports without dates', () {
      expect(
        reportMatchesDateRange(
          {'submitted_at': '2026-11-30T23:59:59'},
          range,
          taskReport: true,
        ),
        isFalse,
      );
      expect(
        reportMatchesDateRange(
          {'status': 'approved'},
          range,
          taskReport: false,
        ),
        isFalse,
      );
    });

    test('accepts every report when no period is selected', () {
      expect(
        reportMatchesDateRange({}, null, taskReport: false),
        isTrue,
      );
    });
  });
}
