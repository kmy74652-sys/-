import 'package:flutter/material.dart';

import 'report_designer_field_types.dart';

class ReportFieldOptionsEditor extends StatelessWidget {
  const ReportFieldOptionsEditor({
    super.key,
    required this.options,
    required this.onChanged,
    required this.keyPrefix,
    this.label = 'خيارات القائمة',
  });

  final List<String> options;
  final ValueChanged<List<String>> onChanged;
  final String keyPrefix;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, textAlign: TextAlign.right),
      for (var index = 0; index < options.length; index++)
        Row(
          children: [
            Expanded(
              child: TextFormField(
                key: ValueKey('$keyPrefix-${options.length}-$index'),
                initialValue: options[index],
                textAlign: TextAlign.right,
                decoration: InputDecoration(
                  labelText: 'خيار ${index + 1}',
                  isDense: true,
                ),
                onChanged: (value) {
                  final next = [...options];
                  next[index] = value;
                  onChanged(next);
                },
              ),
            ),
            IconButton(
              tooltip: 'إزالة الخيار',
              onPressed: () => onChanged(
                options
                    .asMap()
                    .entries
                    .where((entry) => entry.key != index)
                    .map((entry) => entry.value)
                    .toList(),
              ),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () => onChanged([...options, '']),
          icon: const Icon(Icons.add),
          label: const Text('إضافة خيار'),
        ),
      ),
    ],
  );
}

class ReportTableColumnsEditor extends StatelessWidget {
  const ReportTableColumnsEditor({
    super.key,
    required this.columns,
    required this.onChanged,
    required this.keyPrefix,
  });

  final List<Map<String, dynamic>> columns;
  final ValueChanged<List<Map<String, dynamic>>> onChanged;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    void updateColumn(int index, Map<String, dynamic> patch) {
      final next = columns
          .map((column) => Map<String, dynamic>.from(column))
          .toList();
      next[index] = {...next[index], ...patch};
      onChanged(next);
    }

    void addColumn() {
      var suffix = 1;
      final existingKeys = columns.map((column) => '${column['key']}').toSet();
      while (existingKeys.contains('column_$suffix')) {
        suffix++;
      }
      onChanged([
        ...columns,
        {
          'key': 'column_$suffix',
          'label': 'عمود $suffix',
          'type': 'short_text',
          'required': false,
          'options': <String>[],
          'validation': <String, dynamic>{},
        },
      ]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        const Text(
          'أعمدة الجدول',
          textAlign: TextAlign.right,
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        for (var index = 0; index < columns.length; index++)
          Card(
            key: ValueKey(
              '$keyPrefix-${columns.length}-${columns[index]['key'] ?? index}',
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  TextFormField(
                    key: ValueKey(
                      '$keyPrefix-label-${columns.length}-$index',
                    ),
                    initialValue: '${columns[index]['label'] ?? ''}',
                    textAlign: TextAlign.right,
                    decoration: const InputDecoration(
                      labelText: 'اسم العمود',
                      isDense: true,
                    ),
                    onChanged: (value) =>
                        updateColumn(index, {'label': value}),
                  ),
                  TextFormField(
                    key: ValueKey(
                      '$keyPrefix-key-${columns.length}-$index',
                    ),
                    initialValue: '${columns[index]['key'] ?? ''}',
                    textAlign: TextAlign.right,
                    decoration: const InputDecoration(
                      labelText: 'المفتاح (إنجليزي)',
                      isDense: true,
                    ),
                    onChanged: (value) => updateColumn(index, {'key': value}),
                  ),
                  DropdownButtonFormField<String>(
                    value: canonicalReportDesignerTableColumnType(
                      columns[index]['type'] ?? columns[index]['field_type'],
                    ),
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'نوع العمود',
                      isDense: true,
                    ),
                    items: reportDesignerTableColumnTypes.entries
                        .map(
                          (entry) => DropdownMenuItem(
                            value: entry.key,
                            child: Text(entry.value),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        updateColumn(index, {'type': value});
                      }
                    },
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'عمود مطلوب',
                      textAlign: TextAlign.right,
                    ),
                    value: columns[index]['required'] == true ||
                        columns[index]['is_required'] == true,
                    onChanged: (value) => updateColumn(
                      index,
                      {'required': value == true},
                    ),
                  ),
                  if (canonicalReportDesignerTableColumnType(
                        columns[index]['type'] ?? columns[index]['field_type'],
                      ) ==
                      'select')
                    ReportFieldOptionsEditor(
                      key: ValueKey(
                        '$keyPrefix-options-${columns.length}-$index',
                      ),
                      options: (columns[index]['options'] as List? ?? const [])
                          .map((option) => option.toString())
                          .toList(),
                      keyPrefix: '$keyPrefix-column-$index-options',
                      label: 'خيارات العمود',
                      onChanged: (options) => updateColumn(
                        index,
                        {'options': options},
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => onChanged(
                        columns
                            .asMap()
                            .entries
                            .where((entry) => entry.key != index)
                            .map(
                              (entry) => Map<String, dynamic>.from(entry.value),
                            )
                            .toList(),
                      ),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('إزالة العمود'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: columns.length >= 20 ? null : addColumn,
            icon: const Icon(Icons.add),
            label: Text(
              columns.length >= 20 ? 'بلغ الحد الأعلى للأعمدة' : 'إضافة عمود',
            ),
          ),
        ),
      ],
    );
  }
}
