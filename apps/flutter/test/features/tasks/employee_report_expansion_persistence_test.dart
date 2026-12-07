import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'employee report ExpansionTile does not read the ledger scroll offset as bool',
    (tester) async {
      final bucket = PageStorageBucket();
      const taskId = 'task-1';

      await tester.pumpWidget(
        MaterialApp(
          home: PageStorage(
            bucket: bucket,
            child: Scaffold(
              body: CustomScrollView(
                key: const PageStorageKey<String>('tasks-ledger'),
                slivers: [
                  SliverToBoxAdapter(
                    child: Builder(
                      builder: (context) {
                        // A Scrollable stores its numeric offset under this
                        // ancestor key. The report tile needs its own storage
                        // key so it cannot cast that double to bool.
                        PageStorage.of(context).writeState(context, 42.0);
                        return ExpansionTile(
                          key: const PageStorageKey<String>(
                            'employee-report-$taskId',
                          ),
                          title: const Text('تقرير الموظف'),
                          children: const [Text('تفاصيل التقرير')],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('تقرير الموظف'), findsOneWidget);
    },
  );
}
