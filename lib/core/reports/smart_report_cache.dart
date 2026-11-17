import 'dart:typed_data';

/// Cache ذكي داخل الذاكرة لنتائج التقارير الثقيلة.
///
/// الخصائص:
/// - مفتاح مستقل لكل تقرير وفلاتر.
/// - إبطال جماعي بواسطة dataRevision عند تغير البيانات.
/// - حد أقصى للعناصر مع سياسة LRU.
/// - مدة صلاحية اختيارية TTL.
/// - منع تنفيذ نفس التقرير مرتين في الوقت نفسه Single-flight.
/// - دعم نتائج الجداول وملفات PDF.
class SmartReportCache<T> {
  SmartReportCache({
    this.maxEntries = 12,
    this.ttl = const Duration(minutes: 10),
  }) : assert(maxEntries > 0);

  final int maxEntries;
  final Duration? ttl;
  final LinkedHashMap<String, _CacheEntry<T>> _entries = LinkedHashMap();
  final Map<String, Future<T>> _pending = <String, Future<T>>{};
  int _dataRevision = 0;

  int get dataRevision => _dataRevision;
  int get length => _entries.length;

  /// يغير إصدار البيانات ويجعل كل النتائج القديمة غير صالحة.
  void invalidateAll() {
    _dataRevision++;
    _entries.clear();
  }

  /// يمكن استخدامه عند استعادة نسخة احتياطية أو عند معرفة إصدار خارجي.
  void setRevision(int revision) {
    if (revision == _dataRevision) return;
    _dataRevision = revision;
    _entries.clear();
  }

  void remove(String key) => _entries.remove(key);
  void clear() => _entries.clear();

  T? get(String key) {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    if (!_isValid(entry)) return null;
    _entries[key] = entry;
    return entry.value;
  }

  Future<T> getOrCompute(
    String key,
    Future<T> Function() compute, {
    int? revision,
  }) async {
    final effectiveKey = _versionedKey(key, revision);
    final cached = get(effectiveKey);
    if (cached != null) return cached;

    final running = _pending[effectiveKey];
    if (running != null) return running;

    final future = compute();
    _pending[effectiveKey] = future;
    try {
      final value = await future;
      _putEffective(effectiveKey, value, revision ?? _dataRevision);
      return value;
    } finally {
      _pending.remove(effectiveKey);
    }
  }

  void put(String key, T value, {int? revision}) {
    _putEffective(
        _versionedKey(key, revision), value, revision ?? _dataRevision);
  }

  void _putEffective(String effectiveKey, T value, int revision) {
    _entries.remove(effectiveKey);
    _entries[effectiveKey] = _CacheEntry(
      value: value,
      revision: revision,
      createdAt: DateTime.now(),
    );
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  bool _isValid(_CacheEntry<T> entry) {
    if (entry.revision != _dataRevision) return false;
    if (ttl == null) return true;
    return DateTime.now().difference(entry.createdAt) <= ttl!;
  }

  String _versionedKey(String key, int? revision) =>
      '${revision ?? _dataRevision}:$key';
}

class _CacheEntry<T> {
  const _CacheEntry({
    required this.value,
    required this.revision,
    required this.createdAt,
  });

  final T value;
  final int revision;
  final DateTime createdAt;
}

/// Dart SDK لا يوفر LinkedHashMap في dart:core؛ هذا الاسم يوضح أن Map
/// العادية في Dart تحفظ ترتيب الإدخال، ولذلك تُستخدم هنا كـ LRU بسيط.
typedef LinkedHashMap<K, V> = Map<K, V>;

class ReportCacheKey {
  const ReportCacheKey({
    required this.reportId,
    this.from,
    this.to,
    this.query = '',
    this.partyId,
    this.cashBoxId,
    this.productType,
    this.productSubtype,
    this.movementType = 'الكل',
    this.minAmount,
    this.maxAmount,
    this.showReferences = false,
    this.template = '',
  });

  final String reportId;
  final DateTime? from;
  final DateTime? to;
  final String query;
  final String? partyId;
  final String? cashBoxId;
  final String? productType;
  final String? productSubtype;
  final String movementType;
  final double? minAmount;
  final double? maxAmount;
  final bool showReferences;
  final String template;

  String get value => <Object?>[
        reportId,
        from?.toIso8601String() ?? '',
        to?.toIso8601String() ?? '',
        query.trim().toLowerCase(),
        partyId ?? '',
        cashBoxId ?? '',
        productType ?? '',
        productSubtype ?? '',
        movementType,
        minAmount ?? '',
        maxAmount ?? '',
        showReferences,
        template,
      ].join('|');
}

final SmartReportCache<Object> globalReportCache = SmartReportCache<Object>();

/// Cache مخصص لنتائج ReportTable في المشروع.
/// استخدم ReportTable بدل Object إذا كان الملف يستورد report_export_service.dart.
final SmartReportCache<Object> reportTableCache = SmartReportCache<Object>();

/// Cache مخصص لملفات PDF الجاهزة للمشاركة أو الطباعة.
final SmartReportCache<Uint8List> reportPdfCache = SmartReportCache<Uint8List>(
  maxEntries: 4,
  ttl: const Duration(minutes: 5),
);
