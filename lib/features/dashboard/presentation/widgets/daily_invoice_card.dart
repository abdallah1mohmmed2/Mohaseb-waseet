import 'package:flutter/material.dart';
import '../../../../core/utils/number_formatters.dart';

/// صف بيع واحد داخل بطاقة فاتورة البيع اليومية.
class DailyInvoiceSaleLine {
  const DailyInvoiceSaleLine({
    required this.note,
    required this.quantity,
    required this.unitPrice,
    required this.total,
  });

  final String note;
  final double quantity;
  final double unitPrice;
  final double total;
}

/// بيانات بطاقة فاتورة البيع اليومية.
class DailyInvoiceCardData {
  const DailyInvoiceCardData({
    required this.date,
    required this.accountName,
    required this.companyTitle,
    required this.previousBalance,
    required this.lines,
    required this.commission,
    required this.dailyMovement,
    required this.closingBalance,
    this.currency = 'ريال',
    this.movementDescription = '',
    this.amountInWords = '',
  });

  final DateTime date;
  final String accountName;
  final String companyTitle;
  final double previousBalance;
  final List<DailyInvoiceSaleLine> lines;
  final double commission;
  final double dailyMovement;
  final double closingBalance;
  final String currency;
  final String movementDescription;
  final String amountInWords;

  double get quantityTotal =>
      lines.fold<double>(0, (sum, line) => sum + line.quantity);

  double get salesTotal =>
      lines.fold<double>(0, (sum, line) => sum + line.total);

  double get grandTotal => salesTotal + commission;
}

/// بطاقة فاتورة بيع يومي RTL.
///
/// ترتيب رأس البطاقة بصريًا من اليمين إلى اليسار:
/// التاريخ ← فاتورة بيع يومي ← الحساب: اسم صاحب الحساب.
///
/// لا يوجد ارتفاع ثابت للبطاقة؛ إذ يتمدد الجدول تلقائيًا حسب عدد السطور.
class DailyInvoiceCard extends StatelessWidget {
  const DailyInvoiceCard({
    super.key,
    required this.data,
    this.showBorder = true,
    this.onTap,
  });

  final DailyInvoiceCardData data;
  final bool showBorder;
  final VoidCallback? onTap;

  static const _red = Color(0xFFD10A0A);
  static const _blue = Color(0xFF071A9B);
  static const _grey = Color(0xFFD9DDE3);
  static const _border = Color(0xFF555555);
  static const _borderWidth = 0.65;
  static const _pageBackground = Color(0xFFFFFFFF);

  String _formatDate(DateTime date) {
    const weekdays = <String>[
      'الاثنين',
      'الثلاثاء',
      'الأربعاء',
      'الخميس',
      'الجمعة',
      'السبت',
      'الأحد',
    ];
    final weekday = weekdays[date.weekday - 1];
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    return '$weekday ${date.year}-$month-$day';
  }

  String _number(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : formatWholeDown(value);

  String _money(double value) => '${_number(value)} ${data.currency}';

  TextStyle _textStyle({
    double size = 12,
    FontWeight weight = FontWeight.w400,
    Color color = Colors.black,
  }) {
    return TextStyle(
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: 1.15,
    );
  }

  TableBorder get _tableBorder => TableBorder.all(
        color: _border,
        width: _borderWidth,
      );

  Widget _cell(
    String text, {
    Color? color,
    Color? background,
    FontWeight weight = FontWeight.w400,
    double fontSize = 11,
    Alignment alignment = Alignment.center,
    EdgeInsets padding = const EdgeInsets.symmetric(
      horizontal: 6,
      vertical: 5,
    ),
  }) {
    return Container(
      color: background,
      alignment: alignment,
      padding: padding,
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: _textStyle(
          size: fontSize,
          weight: weight,
          color: color ?? Colors.black,
        ),
      ),
    );
  }

  Widget _header() {
    return Table(
      border: _tableBorder,
      columnWidths: const <int, TableColumnWidth>{
        0: FlexColumnWidth(1.15),
        1: FlexColumnWidth(2.25),
        2: FlexColumnWidth(1.15),
      },
      children: <TableRow>[
        TableRow(
          children: <Widget>[
            // RTL: الخلية الأولى تظهر بصريًا في أقصى اليمين.
            _cell(
              _formatDate(data.date),
              color: _red,
              weight: FontWeight.w700,
              fontSize: 11,
            ),
            _cell(
              data.companyTitle.isEmpty
                  ? 'فاتورة بيع يومي'
                  : 'فاتورة بيع يومي — ${data.companyTitle}',
              color: _blue,
              weight: FontWeight.w700,
              fontSize: 11,
            ),
            _cell(
              'الحساب: ${data.accountName}',
              color: _red,
              weight: FontWeight.w700,
              fontSize: 11,
            ),
          ],
        ),
      ],
    );
  }

  Widget _previousBalance() {
    return Table(
      border: _tableBorder,
      columnWidths: const <int, TableColumnWidth>{
        0: FlexColumnWidth(3.5),
        1: FlexColumnWidth(1.3),
      },
      children: <TableRow>[
        TableRow(
          children: <Widget>[
            _cell(
              _money(data.previousBalance),
              color: _red,
              weight: FontWeight.w700,
              alignment: Alignment.centerLeft,
            ),
            _cell(
              'رصيد سابق',
              color: _blue,
              weight: FontWeight.w700,
              alignment: Alignment.centerRight,
            ),
          ],
        ),
      ],
    );
  }

  Widget _detailsTable() {
    final rows = <TableRow>[
      TableRow(
        children: <Widget>[
          _cell('ملاحظات', background: _grey, weight: FontWeight.w700),
          _cell('الكمية', background: _grey, weight: FontWeight.w700),
          _cell('السعر', background: _grey, weight: FontWeight.w700),
          _cell('الإجمالي', background: _grey, weight: FontWeight.w700),
        ],
      ),
      ...data.lines.map(
        (line) => TableRow(
          children: <Widget>[
            _cell(line.note, alignment: Alignment.centerRight),
            _cell(_number(line.quantity)),
            _cell(_number(line.unitPrice)),
            _cell(_number(line.total)),
          ],
        ),
      ),
      TableRow(
        children: <Widget>[
          _cell('الإجمالي', color: _blue, weight: FontWeight.w700),
          _cell(_number(data.quantityTotal),
              color: _blue, weight: FontWeight.w700),
          _cell('', color: _blue, weight: FontWeight.w700),
          _cell(_number(data.salesTotal),
              color: _blue, weight: FontWeight.w700),
        ],
      ),
    ];

    return Table(
      border: _tableBorder,
      columnWidths: const <int, TableColumnWidth>{
        0: FlexColumnWidth(2.5),
        1: FlexColumnWidth(0.9),
        2: FlexColumnWidth(1.0),
        3: FlexColumnWidth(1.15),
      },
      children: rows,
    );
  }

  Widget _summaryTable() {
    return Table(
      border: _tableBorder,
      columnWidths: const <int, TableColumnWidth>{
        0: FlexColumnWidth(1.4),
        1: FlexColumnWidth(2.6),
      },
      children: <TableRow>[
        TableRow(
          children: <Widget>[
            _cell(_number(data.commission),
                color: _blue, weight: FontWeight.w700),
            _cell('العمولة',
                color: _blue,
                weight: FontWeight.w700,
                alignment: Alignment.centerRight),
          ],
        ),
        TableRow(
          children: <Widget>[
            _cell(_number(data.grandTotal),
                color: _blue, weight: FontWeight.w700),
            _cell('الإجمالي الكلي',
                color: _blue,
                weight: FontWeight.w700,
                alignment: Alignment.centerRight),
          ],
        ),
      ],
    );
  }

  Widget _dailyMovement() {
    return Table(
      border: _tableBorder,
      columnWidths: const <int, TableColumnWidth>{
        0: FlexColumnWidth(1.2),
        1: FlexColumnWidth(3.3),
      },
      children: <TableRow>[
        TableRow(
          children: <Widget>[
            _cell(_money(data.dailyMovement), color: Colors.black),
            _cell(
              'حركة الحساب بتاريخ اليوم',
              color: _blue,
              weight: FontWeight.w700,
              alignment: Alignment.centerRight,
            ),
          ],
        ),
        if (data.movementDescription.isNotEmpty)
          TableRow(
            children: <Widget>[
              _cell('', color: Colors.black),
              _cell(
                data.movementDescription,
                alignment: Alignment.centerRight,
                fontSize: 10,
              ),
            ],
          ),
      ],
    );
  }

  Widget _closingBalance() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Table(
          border: _tableBorder,
          children: <TableRow>[
            TableRow(
              children: <Widget>[
                _cell(
                  _money(data.closingBalance),
                  color: _blue,
                  weight: FontWeight.w700,
                  fontSize: 12,
                  alignment: Alignment.centerLeft,
                ),
                _cell(
                  'الرصيد الكلي',
                  color: _blue,
                  weight: FontWeight.w700,
                  fontSize: 12,
                  alignment: Alignment.centerRight,
                ),
              ],
            ),
          ],
        ),
        if (data.amountInWords.isNotEmpty)
          Container(
            decoration: BoxDecoration(
                border: Border.all(color: _border, width: _borderWidth)),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            alignment: Alignment.center,
            child: Text(
              data.amountInWords,
              textAlign: TextAlign.center,
              style: _textStyle(size: 10),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final card = Container(
      color: _pageBackground,
      decoration: showBorder
          ? BoxDecoration(
              border: Border.all(color: _border, width: _borderWidth),
            )
          : null,
      padding: const EdgeInsets.all(6),
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _header(),
            _previousBalance(),
            _detailsTable(),
            _summaryTable(),
            _dailyMovement(),
            _closingBalance(),
          ],
        ),
      ),
    );

    if (onTap == null) return card;
    return InkWell(onTap: onTap, child: card);
  }
}

/// مثال استخدام:
///
/// ```dart
/// DailyInvoiceCard(
///   data: DailyInvoiceCardData(
///     date: DateTime.now(),
///     accountName: 'محمد أحمد',
///     companyTitle: 'الفرع - سوق الثلوث',
///     previousBalance: 392075,
///     commission: 0,
///     dailyMovement: 15500,
///     closingBalance: 391975,
///     amountInWords: 'ثلاثمائة وواحد وتسعون ألفًا وتسعمائة وخمسة وسبعون',
///     lines: const [
///       DailyInvoiceSaleLine(
///         note: 'مجاهد عامر',
///         quantity: 8,
///         unitPrice: 800,
///         total: 6400,
///       ),
///     ],
///   ),
/// )
/// ```
