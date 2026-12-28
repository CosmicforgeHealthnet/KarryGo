import 'dart:convert';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:taxi_provider/app/taxi_provider_app.dart';
import 'package:taxi_provider/features/auth/data/provider_auth_api.dart';
import 'package:taxi_provider/features/auth/data/provider_session_store.dart';
import 'package:taxi_provider/features/auth/state/provider_auth_controller.dart';

void main() {
  ProviderAuthController buildAuth(
    Future<http.Response> Function(http.Request) handler,
  ) {
    return ProviderAuthController(
      api: ProviderAuthApi(
        config: ApiCoreConfig(baseUrl: 'http://localhost:8102/api/v1/taxi'),
        client: MockClient(handler),
      ),
      sessionStore: MemoryProviderSessionStore(),
    );
  }

  testWidgets('a signed-out driver lands on phone entry', (tester) async {
    final auth = buildAuth((_) async => http.Response('{}', 500));
    await auth.initialize();

    await tester.pumpWidget(TaxiProviderApp(authController: auth));
    await tester.pumpAndSettle();

    expect(find.text('Drive with Karryam'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
  });

  testWidgets('phone sign-in is offered but greyed out, and email is the '
      'default', (tester) async {
    final auth = buildAuth((request) async => http.Response('{}', 404));
    await auth.initialize();

    await tester.pumpWidget(TaxiProviderApp(authController: auth));
    await tester.pumpAndSettle();

    // Visible, so a driver expecting phone sign-in sees why it is missing,
    // but not tappable: a phone code would need an SMS sender the platform
    // does not have, so the OTP screen it leads to could never be passed.
    expect(find.text('Phone sign-in coming soon'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('Phone sign-in coming soon'),
        matching: find.byType(InkWell),
      ),
      findsNothing,
    );
    expect(find.text('Use phone number instead'), findsNothing);
    expect(
      find.text('Sign in with the email address on your driver account.'),
      findsOneWidget,
    );
  });

  testWidgets('submitting a code request moves to the OTP screen', (
    tester,
  ) async {
    final auth = buildAuth((request) async {
      if (request.url.path.endsWith('/provider/auth/start')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'challenge_id': 'ch-1',
              'expires_in': 600,
              'debug_otp': '123456',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    await auth.initialize();

    await tester.pumpWidget(TaxiProviderApp(authController: auth));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'ada@example.com');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Enter your code'), findsOneWidget);
    // Debug builds surface the code so a local run needs no log tailing.
    expect(find.text('123456'), findsOneWidget);
  });

  testWidgets('a driver can sign in with an email address', (tester) async {
    Map<String, dynamic>? startBody;
    final auth = buildAuth((request) async {
      if (request.url.path.endsWith('/provider/auth/start')) {
        startBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {'challenge_id': 'ch-1', 'expires_in': 600},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    await auth.initialize();

    await tester.pumpWidget(TaxiProviderApp(authController: auth));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, ' Ada@Example.com ');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(startBody, {'email': 'ada@example.com'});
    expect(find.text('Enter your code'), findsOneWidget);
    expect(find.textContaining('ada@example.com'), findsOneWidget);
  });
}
