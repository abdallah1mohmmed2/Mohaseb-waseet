import 'dart:convert';

class SafeMergeResult {
  const SafeMergeResult({required this.documents, required this.conflicts});
  final Map<String, String> documents;
  final List<String> conflicts;
  bool get safe => conflicts.isEmpty;
}

/// Merges document snapshots conservatively: list rows are unioned by stable ID.
/// Same-ID rows must be byte-structure equivalent after canonicalization;
/// divergent values are reported rather than overwritten.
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
        if (lv is List && cv is List) {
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
        if (item is! Map || item['id'] == null || '${item['id']}'.isEmpty) {
          conflicts.add('$key (row without stable id)');
          continue;
        }
        final id = '${item['id']}';
        final normalized = Map<String, dynamic>.from(item);
        if (rows.containsKey(id) &&
            _canonical(rows[id]) != _canonical(normalized)) {
          conflicts.add('$key/$id');
        } else {
          rows[id] = normalized;
        }
      }
    }
    return (rows: rows.values.toList(), conflicts: conflicts);
  }

  static String _canonical(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((k) => '$k').toList()..sort();
      return jsonEncode({for (final key in keys) key: _canonicalValue(value[key])});
    }
    return jsonEncode(_canonicalValue(value));
  }

  static dynamic _canonicalValue(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((k) => '$k').toList()..sort();
      return {for (final key in keys) key: _canonicalValue(value[key])};
    }
    if (value is List) return value.map(_canonicalValue).toList();
    return value;
  }
}
