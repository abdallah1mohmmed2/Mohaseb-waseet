import 'dart:convert';

class SafeMergeResult {
  const SafeMergeResult({required this.documents, required this.conflicts});
  final Map<String, String> documents;
  final List<String> conflicts;
  bool get safe => conflicts.isEmpty;
}

/// Merges snapshots conservatively. UI-only preferences may prefer local values,
/// but financial rows remain fail-closed when the same stable ID has divergent
/// accounting content. Canonicalization ignores harmless numeric/date encoding
/// differences between SQLite JSON and Firestore JSON.
class SafeTenantMerge {
  static SafeMergeResult merge(
    Map<String, String> local,
    Map<String, String> cloud,
  ) {
    final keys = <String>{...local.keys, ...cloud.keys};
    final merged = <String, String>{};
    final conflicts = <String>[];
    for (final key in keys) {
      final l = local[key], c = cloud[key];
      if (l == null) { merged[key] = c!; continue; }
      if (c == null) { merged[key] = l; continue; }
      try {
        final lv = jsonDecode(l), cv = jsonDecode(c);
        if (_isUiPreferenceDocument(key)) {
          // Appearance settings are non-accounting; keep local and continue.
          merged[key] = jsonEncode(lv);
        } else if (lv is List && cv is List) {
          final result = _mergeRows(key, lv, cv);
          if (result.conflicts.isNotEmpty) conflicts.addAll(result.conflicts);
          merged[key] = jsonEncode(result.rows);
        } else if (_canonical(lv) == _canonical(cv)) {
          merged[key] = jsonEncode(lv);
        } else {
          conflicts.add(key);
        }
      } catch (_) {
        if (l == c) merged[key] = l;
        else conflicts.add(key);
      }
    }
    return SafeMergeResult(documents: merged, conflicts: conflicts);
  }

  static ({List<Map<String, dynamic>> rows, List<String> conflicts})
      _mergeRows(String key, List local, List cloud) {
    final rows = <String, Map<String, dynamic>>{};
    final conflicts = <String>[];
    for (final source in [local, cloud]) {
      for (final item in source) {
        if (item is! Map) {
          conflicts.add('$key (invalid row)');
          continue;
        }
        final id = _stableId(key, item);
        if (id == null || id.isEmpty) {
          conflicts.add('$key (row without stable id)');
          continue;
        }
        final normalized = Map<String, dynamic>.from(item);
        if (rows.containsKey(id) &&
            _canonical(rows[id]) != _canonical(normalized)) {
          if (key == 'app_settings' && _isLocalPreferenceKey(id)) {
            continue; // local UI preference wins; business settings conflict.
          }
          conflicts.add('$key/$id');
        } else {
          rows[id] = normalized;
        }
      }
    }
    return (rows: rows.values.toList(), conflicts: conflicts);
  }

  /// Stable key exceptions for relational tables whose SQLite primary key is
  /// represented by a natural key in exported JSON (not an `id` field).
  static String? _stableId(String documentKey, Map item) {
    final id = item['id'];
    if (id != null && '$id'.trim().isNotEmpty) return '$id';
    switch (documentKey) {
      case 'fiscal_years':
        final year = item['year'];
        return year == null ? null : '$year';
      case 'app_settings':
        final key = item['key'];
        return key == null || '$key'.trim().isEmpty ? null : '$key';
      default:
        return null;
    }
  }

  static bool _isUiPreferenceDocument(String key) =>
      const {'accentColorValue', 'themePreset', 'app_settings/accentColorValue',
        'app_settings/themePreset'}.contains(key);

  static bool _isLocalPreferenceKey(String key) =>
      const {'accentColorValue', 'themePreset'}.contains(key);

  static String _canonical(dynamic value) => jsonEncode(_canonicalValue(value));

  static dynamic _canonicalValue(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((k) => '$k').toList()..sort();
      return {for (final key in keys) key: _canonicalValue(value[key])};
    }
    if (value is List) return value.map(_canonicalValue).toList();
    if (value is num) {
      return value == value.round() ? value.round() : value.toDouble();
    }
    if (value is String && value.length >= 10 &&
        value[4] == '-' && value[7] == '-') {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed.toUtc().toIso8601String();
    }
    return value;
  }
}
