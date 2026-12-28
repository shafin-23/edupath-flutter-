import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_error.dart';
import '../../../core/providers.dart';

class OrderInfo {
  const OrderInfo({
    required this.id,
    required this.courseId,
    required this.courseTitle,
    required this.amount,
    required this.currency,
    required this.provider,
    required this.status,
  });

  final String id;
  final String courseId;
  final String courseTitle;
  final int amount;
  final String currency;
  final String provider; // sslcommerz | mock
  final String status; // pending | paid | failed | cancelled

  bool get isPaid => status == 'paid';
  bool get isMock => provider == 'mock';

  factory OrderInfo.fromJson(Map<String, dynamic> json) {
    return OrderInfo(
      id: json['id'] as String,
      courseId: json['courseId'] as String,
      courseTitle: json['courseTitle'] as String? ?? '',
      amount: (json['amount'] as num?)?.toInt() ?? 0,
      currency: json['currency'] as String? ?? 'BDT',
      provider: json['provider'] as String? ?? 'mock',
      status: json['status'] as String? ?? 'pending',
    );
  }
}

class CheckoutSession {
  const CheckoutSession({
    required this.order,
    required this.paymentUrl,
  });

  final OrderInfo order;
  final String paymentUrl;
}

final paymentRepositoryProvider = Provider<PaymentRepository>((ref) {
  return PaymentRepository(api: ref.watch(apiClientProvider));
});

class PaymentRepository {
  PaymentRepository({required ApiClient api}) : _api = api;

  final ApiClient _api;

  Future<CheckoutSession> createCheckout(String courseId) async {
    final data = await _api.post<Map<String, dynamic>>(
      '/courses/$courseId/checkout',
    );
    return CheckoutSession(
      order: OrderInfo.fromJson(data['order'] as Map<String, dynamic>),
      paymentUrl: data['paymentUrl'] as String? ?? '',
    );
  }

  /// Always re-reads `GET /orders/{id}` as the authoritative source of truth
  /// instead of trusting redirect URL parameters.
  Future<OrderInfo> getOrder(String orderId) async {
    final data = await _api.get<Map<String, dynamic>>('/orders/$orderId');
    return OrderInfo.fromJson(data);
  }

  /// Completes a development mock payment and verifies order status via API.
  Future<OrderInfo> completeMockPayment(CheckoutSession session) async {
    try {
      await _api.dio.post<dynamic>(
        session.paymentUrl,
        options: Options(
          extra: const {'skipAuth': true},
          followRedirects: false,
          validateStatus: (status) => status != null && status < 400,
        ),
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
    return getOrder(session.order.id);
  }
}
