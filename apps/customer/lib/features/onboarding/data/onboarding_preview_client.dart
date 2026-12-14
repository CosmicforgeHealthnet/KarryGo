import 'dart:convert';
import 'package:http/http.dart' as http;

class OnboardingPreviewClient extends http.BaseClient {
  OnboardingPreviewClient({String? initialPhotoUrl})
    : _photoUrl = initialPhotoUrl;
  String _phone = '+2348012345678';
  String _email = '';
  String? _firstName;
  String? _lastName;
  String? _challenge;
  String? _linkChallenge;
  String? _photoUrl;
  int _sequence = 0;

  Map<String, Object?> get _profile => {
    'profile_photo_url': _photoUrl,
    'id': '00000000-0000-4000-8000-000000000001',
    'phone': _phone,
    'email': _email,
    'first_name': _firstName,
    'last_name': _lastName,
    'onboarding_status': _firstName == null ? 'profile_required' : 'complete',
    'status': 'active',
  };

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bytes = await request.finalize().toBytes();
    final body = bytes.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    final path = request.url.path;
    Object? data;
    var status = 200;
    String? error;
    if (path.endsWith('/auth/start')) {
      _phone = body['phone']?.toString() ?? '';
      _email = body['email']?.toString() ?? '';
      _challenge = 'preview-challenge-${++_sequence}';
      data = {
        'challenge_id': _challenge,
        'expires_in': 300,
        'debug_otp': '123456',
      };
    } else if (path.endsWith('/auth/verify') ||
        path.endsWith('/auth/refresh')) {
      if (path.endsWith('/auth/verify') &&
          (body['otp'] != '123456' || body['challenge_id'] != _challenge)) {
        status = 422;
        error = 'Use 123456 for this Mock preview.';
      } else {
        data = {
          'access_token': 'mock-access-token',
          'refresh_token': 'mock-refresh-token',
          'expires_in': 900,
          'customer': _profile,
        };
      }
    } else if (path.endsWith('/profile/email/start')) {
      _linkChallenge = 'preview-email-${++_sequence}';
      data = {
        'challenge_id': _linkChallenge,
        'expires_in': 300,
        'debug_otp': '123456',
      };
    } else if (path.endsWith('/profile/email/verify')) {
      if (body['otp'] != '123456' || body['challenge_id'] != _linkChallenge) {
        status = 422;
        error = 'Use 123456 for this Mock preview.';
      } else {
        _email = body['email']?.toString() ?? _email;
        data = _profile;
      }
    } else if (path.endsWith('/profile') && request.method == 'PUT') {
      _firstName = body['first_name']?.toString();
      _lastName = body['last_name']?.toString();
      data = _profile;
    } else if (path.endsWith('/me') || path.endsWith('/profile')) {
      data = _profile;
    } else if (path.endsWith('/profile/photo-url')) {
      _photoUrl = body['photo_url']?.toString();
      data = <String, Object?>{};
    } else if (path.endsWith('/auth/logout')) {
      data = <String, Object?>{};
    } else {
      status = 404;
      error = 'This preview covers onboarding only.';
    }
    final payload = error == null
        ? {'success': true, 'data': data}
        : {
            'success': false,
            'error': {
              'code': status == 422 ? 'validation_failed' : 'not_found',
              'message': error,
              'retryable': false,
            },
          };
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(payload))),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}
