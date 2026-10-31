import '../../../../shared/design/customer_colors.dart';
import '../../../mock/customer_mock_scope.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../state/wallet_funding_controller.dart';
import '../../models/wallet_models.dart';
import '../widgets/wallet_flow_scaffold.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../../shared/design/customer_journey.dart';

/// Hosts the Paystack checkout in an in-app WebView. When the WebView navigates
/// to the payment callback (or a Paystack completion URL), it tells the
/// controller to verify the wallet credit.
class WalletCheckoutView extends StatefulWidget {
  const WalletCheckoutView({super.key, required this.controller});

  final WalletFundingController controller;

  @override
  State<WalletCheckoutView> createState() => _WalletCheckoutViewState();
}

class _WalletCheckoutViewState extends State<WalletCheckoutView> {
  late final WebViewController _webController;
  bool _loading = true;
  bool _completed = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    final url = widget.controller.topUp!.authorizationUrl;
    if (url.startsWith('https://mock.karryam.invalid/')) return;
    _webController = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _loading = true);
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onProgress: (progress) {
            // Some pages never fire onPageFinished cleanly; clear the spinner
            // once content is essentially loaded.
            if (progress >= 90 && mounted && _loading) {
              setState(() => _loading = false);
            }
          },
          onWebResourceError: (error) {
            // Only surface errors for the main document, not sub-resources.
            if (error.isForMainFrame == true && mounted) {
              setState(() {
                _loading = false;
                _loadError =
                    'Could not load the payment page. Check your connection and try again.';
              });
            }
          },
          onNavigationRequest: (request) {
            if (_isReturnUrl(request.url)) {
              _handleCompletion();
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      )
      ..loadRequest(Uri.parse(url));
  }

  /// Paystack redirects to the merchant callback URL (our `/topups/...` path,
  /// with `?trxref=...&reference=...`) on completion, and to a close URL on
  /// cancel. The initial checkout URL is `checkout.paystack.com/<code>`, which
  /// matches none of these.
  bool _isReturnUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains('/topups/') ||
        lower.contains('trxref=') ||
        lower.contains('reference=') ||
        lower.contains('paystack.co/close') ||
        lower.contains('/standard/success');
  }

  void _handleCompletion() {
    if (_completed) return;
    _completed = true;
    widget.controller.onCheckoutReturned();
  }

  void _retry() {
    setState(() {
      _loadError = null;
      _loading = true;
    });
    _webController.reload();
  }

  @override
  Widget build(BuildContext context) {
    if (CustomerMockScope.maybeOf(context) != null) {
      return WalletFlowScaffold(
        title: 'Complete payment',
        onBack: widget.controller.backToAmount,
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: ListView(
            children: [
              const SizedBox(height: 24),
              const Center(
                child: CustomerIcon(CustomerSymbol.wallet, size: 48),
              ),
              const SizedBox(height: 24),
              const Text(
                'Review your payment',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              const Text(
                'Choose a payment outcome. No card details or real money are needed.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              JourneyCard(
                child: Column(
                  children: [
                    Text(
                      'Amount to add',
                      style: customerTextStyle(context, journeyBody),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      formatKobo(widget.controller.amountKobo),
                      style: customerTextStyle(context, journeyTitle),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              FilledButton(
                onPressed: _handleCompletion,
                child: const Text('Payment successful'),
              ),
              OutlinedButton(
                onPressed: widget.controller.onCheckoutFailed,
                child: const Text('Payment declined'),
              ),
              TextButton(
                onPressed: widget.controller.backToAmount,
                child: const Text('Cancel payment'),
              ),
            ],
          ),
        ),
      );
    }
    return WalletFlowScaffold(
      title: 'Complete payment',
      onBack: widget.controller.backToAmount,
      body: Stack(
        children: [
          if (_loadError == null) WebViewWidget(controller: _webController),
          if (_loading && _loadError == null)
            ColoredBox(
              color: customerColor(
                context,
                Colors.white,
                role: CustomerColorRole.surface,
              ),
              child: Center(
                child: CircularProgressIndicator(
                  color: customerColor(
                    context,
                    CustomerFigmaColors.primary,
                    role: CustomerColorRole.surface,
                  ),
                ),
              ),
            ),
          if (_loadError != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CustomerOutcomeArt(error: true),
                    const SizedBox(height: 16),
                    Text(
                      _loadError!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: customerColor(
                          context,
                          CustomerFigmaColors.text,
                          role: CustomerColorRole.foreground,
                        ),
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 20),
                    FigmaPrimaryButton(label: 'Try again', onPressed: _retry),
                    const SizedBox(height: 10),
                    FigmaSecondaryButton(
                      label: 'Back',
                      onPressed: widget.controller.backToAmount,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
