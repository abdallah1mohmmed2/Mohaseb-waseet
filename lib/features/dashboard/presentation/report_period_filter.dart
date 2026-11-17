import 'package:flutter/material.dart';

class ReportPeriodFilter extends StatelessWidget {
  const ReportPeriodFilter({
    super.key,
    required this.from,
    required this.to,
    required this.onChanged,
    this.compact = false,
  });

  final DateTime? from;
  final DateTime? to;
  final void Function(DateTime? from, DateTime? to) onChanged;
  final bool compact;

  static DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

  static DateTime _subtractMonths(DateTime date, int months) {
    final targetMonth = date.month - months;
    final year = date.year + ((targetMonth - 1) ~/ 12);
    final month = ((targetMonth - 1) % 12) + 1;
    final lastDay = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, date.day > lastDay ? lastDay : date.day);
  }

  static const presets = <String>[
    'اليوم',
    'آخر يومين',
    'آخر 3 أيام',
    'آخر أسبوع',
    'آخر أسبوعين',
    'آخر 3 أسابيع',
    'آخر شهر',
    'آخر شهرين',
    'آخر 3 أشهر',
    'آخر 6 أشهر',
    'آخر سنة',
    'فترة مخصصة',
  ];

  String _date(DateTime? value) => value == null
      ? 'غير محدد'
      : '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  String _selectedPreset() {
    if (from == null && to == null) return 'كل الفترات';
    if (from == null || to == null) return 'فترة مخصصة';
    final start = _day(from!);
    final end = _day(to!);
    final today = _day(DateTime.now());
    if (end != today) return 'فترة مخصصة';
    final candidates = <String, DateTime>{
      'اليوم': today,
      'آخر يومين': today.subtract(const Duration(days: 1)),
      'آخر 3 أيام': today.subtract(const Duration(days: 2)),
      'آخر أسبوع': today.subtract(const Duration(days: 6)),
      'آخر أسبوعين': today.subtract(const Duration(days: 13)),
      'آخر 3 أسابيع': today.subtract(const Duration(days: 20)),
      'آخر شهر': _subtractMonths(today, 1),
      'آخر شهرين': _subtractMonths(today, 2),
      'آخر 3 أشهر': _subtractMonths(today, 3),
      'آخر 6 أشهر': _subtractMonths(today, 6),
      'آخر سنة': _subtractMonths(today, 12),
    };
    for (final entry in candidates.entries) {
      if (entry.value == start) return entry.key;
    }
    return 'فترة مخصصة';
  }

  void _preset(String label) {
    final now = DateTime.now();
    final today = _day(now);
    DateTime start;
    switch (label) {
      case 'اليوم': start = today; break;
      case 'آخر يومين': start = today.subtract(const Duration(days: 1)); break;
      case 'آخر 3 أيام': start = today.subtract(const Duration(days: 2)); break;
      case 'آخر أسبوع': start = today.subtract(const Duration(days: 6)); break;
      case 'آخر أسبوعين': start = today.subtract(const Duration(days: 13)); break;
      case 'آخر 3 أسابيع': start = today.subtract(const Duration(days: 20)); break;
      case 'آخر شهر': start = _subtractMonths(today, 1); break;
      case 'آخر شهرين': start = _subtractMonths(today, 2); break;
      case 'آخر 3 أشهر': start = _subtractMonths(today, 3); break;
      case 'آخر 6 أشهر': start = _subtractMonths(today, 6); break;
      case 'آخر سنة': start = _subtractMonths(today, 12); break;
      default: return;
    }
    onChanged(start, today);
  }

  Future<void> _custom(BuildContext context) async {
    final start = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDate: from ?? DateTime.now(),
    );
    if (start == null || !context.mounted) return;
    final end = await showDatePicker(
      context: context,
      firstDate: start,
      lastDate: DateTime(2100),
      initialDate: to ?? start,
    );
    if (end != null) onChanged(start, end);
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selectedPreset();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.date_range_outlined),
            const SizedBox(width: 8),
            const Expanded(child: Text('الفترة الزمنية', style: TextStyle(fontWeight: FontWeight.w800))),
            if (from != null || to != null)
              IconButton(
                tooltip: 'مسح الفترة',
                onPressed: () => onChanged(null, null),
                icon: const Icon(Icons.clear),
              ),
          ]),
          DropdownButtonFormField<String>(
            initialValue: selected == 'فترة مخصصة' ? 'فترة مخصصة' : selected,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'اختيار الفترة',
              prefixIcon: Icon(Icons.filter_alt_outlined),
              border: OutlineInputBorder(),
            ),
            items: [
              const DropdownMenuItem<String>(value: 'كل الفترات', child: Text('كل الفترات')),
              ...presets.map((value) => DropdownMenuItem<String>(value: value, child: Text(value))),
            ],
            onChanged: (value) {
              if (value == null || value == 'كل الفترات') {
                onChanged(null, null);
              } else if (value == 'فترة مخصصة') {
                _custom(context);
              } else {
                _preset(value);
              }
            },
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: Text('من: ${_date(from)}')),
            Expanded(child: Text('إلى: ${_date(to)}')),
          ]),
        ]),
      ),
    );
  }
}
