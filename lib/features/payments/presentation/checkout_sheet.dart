import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_error.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../courses/data/course_models.dart';
import '../data/payment_repository.dart';

/// Bottom sheet handling paid course checkout with authoritative order
/// verification (`GET /orders/{id}`) before unlocking content.
class CheckoutSheet extends ConsumerStatefulWidget {
  const CheckoutSheet({super.key, required this.course});

  final CourseItem course;

  @override
  ConsumerState<CheckoutSheet> createState() => _CheckoutSheetState();
}

class _CheckoutSheetState extends ConsumerState<CheckoutSheet> {
  CheckoutSession? _session;
  bool _loading = true;
  bool _processing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(_initCheckout);
  }

  Future<void> _initCheckout() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final session = await ref
          .read(paymentRepositoryProvider)
          .createCheckout(widget.course.id);
      if (mounted) {
        setState(() {
          _session = session;
          _loading = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.userMessage;
        });
      }
    }
  }

  Future<void> _payNow() async {
    final session = _session;
    if (session == null || _processing) return;

    setState(() {
      _processing = true;
      _error = null;
    });

    try {
      final repo = ref.read(paymentRepositoryProvider);
      if (session.order.isMock) {
        final verified = await repo.completeMockPayment(session);
        if (verified.isPaid) {
          await ref.read(syncControllerProvider.notifier).syncNow();
          if (mounted) Navigator.pop(context, true);
          return;
        }
        setState(() {
          _processing = false;
          _error = 'Payment status is "${verified.status}". Please try again.';
        });
      } else {
        final uri = Uri.tryParse(session.paymentUrl);
        if (uri != null) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
        setState(() => _processing = false);
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _processing = false;
          _error = e.userMessage;
        });
      }
    }
  }

  Future<void> _verifyOrderStatus() async {
    final session = _session;
    if (session == null) return;
    setState(() => _processing = true);

    try {
      final order =
          await ref.read(paymentRepositoryProvider).getOrder(session.order.id);
      if (order.isPaid) {
        await ref.read(syncControllerProvider.notifier).syncNow();
        if (mounted) Navigator.pop(context, true);
      } else if (mounted) {
        setState(() {
          _processing = false;
          _error = 'Order is currently "${order.status}".';
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _processing = false;
          _error = e.userMessage;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Enroll in Course',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              widget.course.title,
              style: const TextStyle(
                fontSize: 14.5,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null && _session == null) ...[
              Text(
                _error!,
                style: const TextStyle(color: AppTheme.danger, fontSize: 14),
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _initCheckout,
                child: const Text('Retry'),
              ),
            ] else if (_session != null) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Row(
                  children: [
                    const Text(
                      'Total amount',
                      style: TextStyle(
                        fontSize: 14,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${_session!.order.currency} ${_session!.order.amount}',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: const TextStyle(color: AppTheme.danger, fontSize: 13.5),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _processing ? null : _payNow,
                child: _processing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        _session!.order.isMock
                            ? 'Complete test payment'
                            : 'Proceed to SSLCommerz',
                      ),
              ),
              if (!_session!.order.isMock) ...[
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: _processing ? null : _verifyOrderStatus,
                  child: const Text('I finished paying — check status'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
