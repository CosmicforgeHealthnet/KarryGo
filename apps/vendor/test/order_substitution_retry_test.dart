import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:vendor/features/orders/ui/order_substitution_screen.dart';
import 'dashboard_test.dart' show flush;
import 'finance_test.dart' show FinanceTransport, financeApp;
import 'order_support_test.dart' show SupportRuntime;

class RetryListingsTransport extends FinanceTransport {
  int listingReads = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.endsWith('/listings')) return super.send(request);
    listingReads++;
    final failed = listingReads == 1;
    return http.StreamedResponse(
      Stream.value(
        utf8.encode(
          jsonEncode(
            failed
                ? {
                    'success': false,
                    'error': {
                      'code': 'unavailable',
                      'message': 'Temporary outage',
                    },
                  }
                : {
                    'success': true,
                    'data': {'items': []},
                  },
          ),
        ),
      ),
      failed ? 503 : 200,
      headers: {'content-type': 'application/json'},
    );
  }
}

void main() {
  testWidgets(
    'replacement list retries an outage and renders the recovered response',
    (tester) async {
      final transport = RetryListingsTransport();
      final app = (await tester.runAsync(() => financeApp(transport)))!;
      final runtime = SupportRuntime(app);
      addTearDown(runtime.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: OrderSubstitutionScreen(
            runtime: runtime,
            branchId: 'mock-branch',
          ),
        ),
      );
      await flush(tester);
      expect(find.text('Replacements unavailable'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await flush(tester);
      expect(transport.listingReads, 2);
      expect(find.text('Replacements unavailable'), findsNothing);
      expect(find.text('Suggest a replacement'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
