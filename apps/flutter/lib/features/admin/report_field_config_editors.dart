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
                textDirection: TextDirection.rtl,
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
    this.taskEditorStyle = false,
    this.blankNewColumnName = false,
  });

  final List<Map<String, dynamic>> columns;
  final ValueChanged<List<Map<String, dynamic>>> onChanged;
  final String keyPrefix;
  final bool taskEditorStyle;
  final bool blankNewColumnName;

  @override
  Widget build(BuildContext context) {
    void updateColumn(int index, Map<String, dynamic> patch) {
      final next = columns
          .map((column) => Map<String, dynamic>.from(column))
          .toList();
      next[index] = {...next[index], ...patch};
      onChanged(next);
    }

    String columnTypeForEditor(Map<String, dynamic> column) {
      final rawType = column['type'] ?? column['field_type'];
      if (blankNewColumnName &&
          (rawType == null || rawType.toString().trim().isEmpty)) {
        return '';
      }
      return canonicalReportDesignerTableColumnType(
        rawType,
        inputType: column['input_type'],
      );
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
          'label': blankNewColumnName || taskEditorStyle ? '' : 'عمود $suffix',
          'type': blankNewColumnName ? '' : 'short_text',
          'required': false,
          'options': <String>[],
          'validation': <String, dynamic>{},
        },
      ]);
    }

    Widget taskColumnCard(int index) {
      final column = columns[index];
      final type = columnTypeForEditor(column);
      final label = '${column['label'] ?? ''}';
      final isGeneratedDefault = RegExp(r'^عمود\s+\d+$').hasMatch(label.trim());
      return Card(
        key: ValueKey(
          '$keyPrefix-${columns.length}-${column['key'] ?? index}',
        ),
        margin: const EdgeInsets.only(top: 8),
        elevation: 0,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Color(0xffe2e4e7)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                textDirection: TextDirection.rtl,
                children: [
                  Expanded(
                    child: TextFormField(
                      key: ValueKey('$keyPrefix-label-${columns.length}-$index'),
                      initialValue: isGeneratedDefault ? '' : label,
                      textDirection: TextDirection.rtl,
                      textAlign: TextAlign.right,
                      decoration: InputDecoration(
                        labelText: 'اسم العمود',
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onChanged: (value) => updateColumn(index, {'label': value}),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: 'عمود مطلوب',
                    child: Checkbox(
                      value: column['required'] == true ||
                          column['is_required'] == true,
                      onChanged: (value) => updateColumn(
                        index,
                        {'required': value == true},
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: type.isEmpty ? null : type,
                isExpanded: true,
                hint: const Text('اختر النوع'),
                decoration: InputDecoration(
                  labelText: 'نوع العمود',
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                items: reportDesignerTableColumnTypes.entries
                    .map(
                      (entry) => DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value, textDirection: TextDirection.rtl),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    updateColumn(index, {
                      'type': value,
                      'input_type': value == 'date' ? 'date' : null,
                      if (column.containsKey('field_type')) 'field_type': value,
                    });
                  }
                },
              ),
              if (type == 'select')
                ReportFieldOptionsEditor(
                  key: ValueKey('$keyPrefix-options-${columns.length}-$index'),
                  options: (column['options'] as List? ?? const [])
                      .map((option) => option.toString())
                      .toList(),
                  keyPrefix: '$keyPrefix-column-$index-options',
                  label: 'خيارات العمود',
                  onChanged: (options) => updateColumn(index, {'options': options}),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => onChanged(
                    columns
                        .asMap()
                        .entries
                        .where((entry) => entry.key != index)
                        .map((entry) => Map<String, dynamic>.from(entry.value))
                        .toList(),
                  ),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('إزالة العمود'),
                ),
              ),
            ],
          ),
        ),
      );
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
          if (taskEditorStyle)
            taskColumnCard(index)
          else
          Card(
            key: ValueKey(
              '$keyPrefix-${columns.length}-${columns[index]['key'] ?? index}',
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  TextFormField(
                    key: ValueKey('$keyPrefix-label-${columns.length}-$index'),
                    initialValue: '${columns[index]['label'] ?? ''}',
                    textDirection: TextDirection.rtl,
                    textAlign: TextAlign.right,
                    decoration: const InputDecoration(
                      labelText: 'اسم العمود',
                      isDense: true,
                    ),
                    onChanged: (value) => updateColumn(index, {'label': value}),
                  ),
                  DropdownButtonFormField<String>(
                    value: columnTypeForEditor(columns[index]).isEmpty
                        ? null
                        : columnTypeForEditor(columns[index]),
                    isExpanded: true,
                    hint: const Text('اختر النوع'),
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
                        updateColumn(index, {
                          'type': value,
                          'input_type': value == 'date' ? 'date' : null,
                          if (columns[index].containsKey('field_type'))
                            'field_type': value,
                        });
                      }
                    },
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('عمود مطلوب', textAlign: TextAlign.right),
                    value: columns[index]['required'] == true ||
                        columns[index]['is_required'] == true,
                    onChanged: (value) => updateColumn(
                      index,
                      {'required': value == true},
                    ),
                  ),
                  if (canonicalReportDesignerTableColumnType(
                        columns[index]['type'] ?? columns[index]['field_type'],
                        inputType: columns[index]['input_type'],
                      ) ==
                      'select')
                    ReportFieldOptionsEditor(
                      key: ValueKey('$keyPrefix-options-${columns.length}-$index'),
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
