import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/widgets.dart' as pw;

class PdfResourceCache {
  PdfResourceCache._({
    required this.regular,
    required this.bold,
    required this.latin,
  });

  final pw.Font regular;
  final pw.Font bold;
  final pw.Font latin;

  static Future<PdfResourceCache>? _loading;

  static Future<PdfResourceCache> load() {
    return _loading ??= _load();
  }

  static Future<PdfResourceCache> _load() async {
    try {
      final regular = pw.Font.ttf(
        await rootBundle.load('assets/fonts/NotoSansArabic-Regular.ttf'),
      );
      final bold = pw.Font.ttf(
        await rootBundle.load('assets/fonts/NotoSansArabic-Bold.ttf'),
      );
      final latin = pw.Font.ttf(
        await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'),
      );
      return PdfResourceCache._(
        regular: regular,
        bold: bold,
        latin: latin,
      );
    } catch (_) {
      _loading = null;
      rethrow;
    }
  }

  static void clear() {
    _loading = null;
  }
}
