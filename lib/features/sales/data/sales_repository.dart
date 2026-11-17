import '../../../core/api/api_client.dart';

class SalesRepository {
  const SalesRepository(this._client);
  final ApiClient _client;

  Future<Map<String, dynamic>> createSale({
    required String sellerId,
    required String customerId,
    required int quantity,
    required int unitPriceMinor,
    required int paidAmountMinor,
    required String paymentMethod,
    required String idempotencyKey,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '/sales',
      data: {
        'seller_id': sellerId,
        'customer_id': customerId,
        'items': [
          {'quantity': quantity, 'unit_price_minor': unitPriceMinor},
        ],
        'paid_amount_minor': paidAmountMinor,
        'payment_method': paymentMethod,
        'idempotency_key': idempotencyKey,
      },
    );
    return response.data ?? const {};
  }

  Future<List<Map<String, dynamic>>> listSales({
    int page = 1,
    int pageSize = 20,
    String? query,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '/sales',
      query: {
        'page': page,
        'page_size': pageSize,
        if (query != null) 'q': query
      },
    );
    final data = response.data?['items'];
    return data is List
        ? data.whereType<Map<String, dynamic>>().toList()
        : const [];
  }
}
