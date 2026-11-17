class ApiException implements Exception {
  const ApiException(
      {required this.code, required this.message, this.statusCode, this.field});

  final String code;
  final String message;
  final int? statusCode;
  final String? field;

  @override
  String toString() => 'ApiException($code): $message';
}
