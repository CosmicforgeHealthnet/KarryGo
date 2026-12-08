import 'package:flutter/foundation.dart';

import '../data/referral_api.dart';
import '../data/referral_models.dart';

/// Loads the rider's referral dashboard.
class RiderReferralController extends ChangeNotifier {
  RiderReferralController({
    required ReferralApi api,
    required String? Function() accessToken,
  }) : _api = api,
       _accessToken = accessToken;

  final ReferralApi _api;
  final String? Function() _accessToken;

  ReferralDashboard? _dashboard;
  ReferralDashboard? get dashboard => _dashboard;

  bool _loading = false;
  bool get loading => _loading;

  String? _error;
  String? get error => _error;

  Future<void> load() async {
    final token = _accessToken();
    if (token == null || token.isEmpty || _loading) return;
    _loading = true;
    _error = null;
    notifyListeners();
    final result = await _api.getDashboard(token);
    result.when(
      success: (dashboard) {
        _dashboard = dashboard;
        _error = null;
      },
      failure: (error) {
        _error = error.message;
      },
    );
    _loading = false;
    notifyListeners();
  }
}
