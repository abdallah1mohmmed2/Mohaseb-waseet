import 'package:dio/dio.dart';

import '../errors/api_exception.dart';

typedef IdTokenProvider = Future<String?> Function();

class ApiClient {
  ApiClient({required String baseUrl, required IdTokenProvider tokenProvider})
      : _tokenProvider = tokenProvider,
        _dio = Dio(BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 30),
          headers: {'Accept': 'application/json'},
        ));

  final Dio _dio;
  final IdTokenProvider _tokenProvider;

  Future<Response<T>> get<T>(String path, {Map<String, dynamic>? query}) async {
    return _request(() async {
      final token = await _tokenProvider();
      return _dio.get<T>(path,
          queryParameters: query,
          options: Options(
              headers: {if (token != null) 'Authorization': 'Bearer $token'}));
    });
  }

  Future<Response<T>> post<T>(String path, {Object? data}) async {
    return _request(() async {
      final token = await _tokenProvider();
      return _dio.post<T>(path,
          data: data,
          options: Options(
              headers: {if (token != null) 'Authorization': 'Bearer $token'}));
    });
  }

  Future<Response<T>> _request<T>(
      Future<Response<T>> Function() request) async {
    try {
      return await request();
    } on DioException catch (error) {
      final data = error.response?.data;
      final errorData = data is Map<String, dynamic> ? data['error'] : null;
      if (errorData is Map<String, dynamic>) {
        throw ApiException(
          code: '${errorData['code'] ?? 'API_ERROR'}',
          message: '${errorData['message'] ?? 'تعذر تنفيذ الطلب.'}',
          field: errorData['field'] as String?,
          statusCode: error.response?.statusCode,
        );
      }
      throw ApiException(
        code: 'NETWORK_ERROR',
        message: 'تعذر الاتصال بالخادم. تحقق من الاتصال وحاول مرة أخرى.',
        statusCode: error.response?.statusCode,
      );
    }
  }
}
