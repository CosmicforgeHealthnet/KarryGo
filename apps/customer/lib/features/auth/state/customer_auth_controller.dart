import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';

import '../../media/data/media_upload_service.dart';
import '../data/customer_auth_api.dart';
import '../data/customer_session_store.dart';
import '../models/customer_auth_models.dart';

enum CustomerAuthStatus {
  checking,
  onboarding,
  phoneEntry,
  otpVerification,
  profileDetails,
  photoUpload,
  allSet,
  setupComplete,
  authenticated,
}

enum CustomerAuthIdentifierType { phone, email }

class CustomerAuthState {
  const CustomerAuthState({
    required this.status,
    this.isLoading = false,
    this.identifierType = CustomerAuthIdentifierType.phone,
    this.phone = '',
    this.email = '',
    this.challengeId,
    this.otpExpiresIn = 0,
    this.debugOtp,
    this.session,
    this.customer,
    this.profileName = '',
    this.profileFirstName = '',
    this.profileLastName = '',
    this.profileEmail = '',
    this.profilePhotoUrl,
    this.profilePhotoAssetId,
    this.error,
  });

  const CustomerAuthState.checking()
    : this(status: CustomerAuthStatus.checking);

  final CustomerAuthStatus status;
  final bool isLoading;
  final CustomerAuthIdentifierType identifierType;
  final String phone;
  final String email;
  final String? challengeId;
  final int otpExpiresIn;
  final String? debugOtp;
  final CustomerSession? session;
  final CustomerProfile? customer;
  final String profileName;
  final String profileFirstName;
  final String profileLastName;
  final String profileEmail;
  final String? profilePhotoUrl;
  final String? profilePhotoAssetId;
  final ApiException? error;

  bool get hasProfilePhoto => profilePhotoUrl != null;

  String get activeIdentifier {
    return switch (identifierType) {
      CustomerAuthIdentifierType.phone => phone,
      CustomerAuthIdentifierType.email => email,
    };
  }

  CustomerAuthState copyWith({
    CustomerAuthStatus? status,
    bool? isLoading,
    CustomerAuthIdentifierType? identifierType,
    String? phone,
    String? email,
    String? challengeId,
    int? otpExpiresIn,
    String? debugOtp,
    CustomerSession? session,
    CustomerProfile? customer,
    String? profileName,
    String? profileFirstName,
    String? profileLastName,
    String? profileEmail,
    String? profilePhotoUrl,
    String? profilePhotoAssetId,
    ApiException? error,
    bool clearChallenge = false,
    bool clearDebugOtp = false,
    bool clearSession = false,
    bool clearCustomer = false,
    bool clearError = false,
    bool clearPhoto = false,
  }) {
    return CustomerAuthState(
      status: status ?? this.status,
      isLoading: isLoading ?? this.isLoading,
      identifierType: identifierType ?? this.identifierType,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      challengeId: clearChallenge ? null : challengeId ?? this.challengeId,
      otpExpiresIn: otpExpiresIn ?? this.otpExpiresIn,
      debugOtp: clearDebugOtp ? null : debugOtp ?? this.debugOtp,
      session: clearSession ? null : session ?? this.session,
      customer: clearCustomer ? null : customer ?? this.customer,
      profileName: profileName ?? this.profileName,
      profileFirstName: profileFirstName ?? this.profileFirstName,
      profileLastName: profileLastName ?? this.profileLastName,
      profileEmail: profileEmail ?? this.profileEmail,
      profilePhotoUrl: clearPhoto
          ? null
          : profilePhotoUrl ?? this.profilePhotoUrl,
      profilePhotoAssetId: clearPhoto
          ? null
          : profilePhotoAssetId ?? this.profilePhotoAssetId,
      error: clearError ? null : error ?? this.error,
    );
  }
}

class CustomerAuthController extends ChangeNotifier {
  CustomerAuthController({
    required CustomerAuthApi api,
    required CustomerSessionStore sessionStore,
    required MediaUploadService mediaUploadService,
    this.isMock = false,
  }) : _api = api,
       _sessionStore = sessionStore,
       _mediaUploadService = mediaUploadService;

  final bool isMock;
  final CustomerAuthApi _api;
  static const _introStorage = FlutterSecureStorage();
  bool _introSeen = false;

  Future<bool> _readIntroSeen() async {
    if (isMock || _sessionStore is MemoryCustomerSessionStore) {
      return _introSeen;
    }
    try {
      return await _introStorage.read(key: 'customer.introduction.seen') ==
          'true';
    } catch (_) {
      return false;
    }
  }

  final CustomerSessionStore _sessionStore;
  final MediaUploadService _mediaUploadService;

  CustomerAuthState _state = const CustomerAuthState.checking();
  bool _handlingAuthFailure = false;
  bool _disposed = false;

  CustomerAuthState get state => _state;

  /// Forces the controller into [status] without going through the network
  /// flow. Exists only so tests can exercise state-dependent behaviour such as
  /// [handleAuthFailure].
  @visibleForTesting
  void debugSetStatus(CustomerAuthStatus status) {
    _setState(_state.copyWith(status: status));
  }

  Future<void> initialize() async {
    _setState(const CustomerAuthState.checking());

    try {
      _introSeen = await _readIntroSeen();
      final savedSession = await _sessionStore.readSession();
      if (savedSession == null) {
        _setState(
          CustomerAuthState(
            status: _introSeen
                ? CustomerAuthStatus.phoneEntry
                : CustomerAuthStatus.onboarding,
            phone: isMock ? '+2348012345678' : '',
            email: isMock ? 'ada@example.com' : '',
          ),
        );
        return;
      }

      final activeSession = savedSession.isAccessTokenExpired
          ? await _refreshSession(savedSession)
          : savedSession;

      final customer = await _api.me(accessToken: activeSession.accessToken);
      final session = activeSession.copyWith(customer: customer);
      await _sessionStore.saveSession(session);
      _setAuthenticatedSession(session);
    } on ApiException catch (error) {
      if (error.isAuthFailure) {
        await _sessionStore.clearSession();
      }
      _setState(
        CustomerAuthState(
          status: _introSeen
              ? CustomerAuthStatus.phoneEntry
              : CustomerAuthStatus.onboarding,
          error: error.isAuthFailure ? null : error,
        ),
      );
    } catch (error) {
      _setState(
        CustomerAuthState(
          status: _introSeen
              ? CustomerAuthStatus.phoneEntry
              : CustomerAuthStatus.onboarding,
          error: ApiException.network(error),
        ),
      );
    }
  }

  /// Reacts to an authentication failure (expired or revoked session) detected
  /// on any bearer-authenticated API call while the user is active in the app.
  ///
  /// Access tokens are short-lived (15 minutes) while refresh tokens last 30
  /// days, so the common case here is simply an expired access token during
  /// normal use — not a revoked session. Try to refresh first and keep the user
  /// where they are; only sign them out when the refresh itself is rejected,
  /// which means the session is genuinely gone.
  ///
  /// No-op during the pre-authentication flow (onboarding/phone/OTP), where a
  /// 401 is part of the normal challenge handshake and handled inline.
  Future<void> handleAuthFailure() async {
    if (_handlingAuthFailure) return;

    switch (_state.status) {
      case CustomerAuthStatus.checking:
      case CustomerAuthStatus.onboarding:
      case CustomerAuthStatus.phoneEntry:
      case CustomerAuthStatus.otpVerification:
        return;
      case CustomerAuthStatus.profileDetails:
      case CustomerAuthStatus.photoUpload:
      case CustomerAuthStatus.allSet:
      case CustomerAuthStatus.setupComplete:
      case CustomerAuthStatus.authenticated:
        break;
    }

    _handlingAuthFailure = true;
    try {
      if (await _tryRecoverSession()) return;
      await _sessionStore.clearSession();
      _setState(
        const CustomerAuthState(
          status: CustomerAuthStatus.phoneEntry,
          error: ApiException(
            code: ApiErrorCode.unauthorized,
            message: 'Your session has expired. Please sign in again.',
          ),
        ),
      );
    } finally {
      _handlingAuthFailure = false;
    }
  }

  /// Attempts to swap an expired access token for a fresh one using the stored
  /// refresh token, leaving the user on whatever screen they were on.
  ///
  /// Returns false when there is nothing to refresh with, when the refresh is
  /// rejected (revoked/expired session), or on a network error — the caller
  /// then falls back to signing the user out. A network failure is treated as
  /// unrecoverable here deliberately: callers have already surfaced their own
  /// error, and silently keeping a session that cannot make requests would be
  /// more confusing than asking for a fresh sign-in.
  Future<bool> _tryRecoverSession() async {
    final current = _state.session;
    if (current == null || current.refreshToken.isEmpty) return false;

    try {
      final refreshed = await _refreshSession(current);
      // Keep the customer profile we already hold: /auth/refresh returns tokens,
      // and re-fetching /me here would just be another call that can fail.
      _setAuthenticatedSession(refreshed.copyWith(customer: current.customer));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> completeOnboarding() async {
    _introSeen = true;
    if (!isMock && _sessionStore is! MemoryCustomerSessionStore) {
      try {
        await _introStorage.write(
          key: 'customer.introduction.seen',
          value: 'true',
        );
      } catch (_) {}
    }
    _setState(
      _state.copyWith(status: CustomerAuthStatus.phoneEntry, clearError: true),
    );
  }

  void backToPhoneEntry() {
    _setState(
      _state.copyWith(
        status: CustomerAuthStatus.phoneEntry,
        clearChallenge: true,
        clearDebugOtp: true,
        clearError: true,
      ),
    );
  }

  void dismissError() {
    _setState(_state.copyWith(clearError: true));
  }

  String _referralCode = '';

  /// Optional invite code typed on sign-up. Only counts for a new account.
  String get referralCode => _referralCode;
  void setReferralCode(String value) =>
      _referralCode = value.trim().toUpperCase();

  Future<void> startAuth({
    required CustomerAuthIdentifierType type,
    required String value,
    CustomerAuthStatus loadingStatus = CustomerAuthStatus.phoneEntry,
  }) async {
    final normalizedValue = value.trim();
    if (normalizedValue.isEmpty) {
      _setState(
        _state.copyWith(
          status: CustomerAuthStatus.phoneEntry,
          identifierType: type,
          error: ApiException(
            code: ApiErrorCode.validationFailed,
            message: type == CustomerAuthIdentifierType.email
                ? 'Enter your email address to continue.'
                : 'Enter your phone number to continue.',
            fields: [
              ApiFieldError(
                field: type == CustomerAuthIdentifierType.email
                    ? 'email'
                    : 'phone',
                message: type == CustomerAuthIdentifierType.email
                    ? 'Email address is required.'
                    : 'Phone number is required.',
              ),
            ],
          ),
        ),
      );
      return;
    }

    _setState(
      _state.copyWith(
        status: loadingStatus,
        identifierType: type,
        phone: type == CustomerAuthIdentifierType.phone
            ? normalizedValue
            : _state.phone,
        email: type == CustomerAuthIdentifierType.email
            ? normalizedValue
            : _state.email,
        profileEmail: type == CustomerAuthIdentifierType.email
            ? normalizedValue
            : _state.profileEmail,
        isLoading: true,
        clearError: true,
        clearDebugOtp: true,
      ),
    );

    try {
      final result = await _api.startAuth(
        phone: type == CustomerAuthIdentifierType.phone
            ? normalizedValue
            : null,
        email: type == CustomerAuthIdentifierType.email
            ? normalizedValue
            : null,
      );
      _setState(
        _state.copyWith(
          status: CustomerAuthStatus.otpVerification,
          isLoading: false,
          challengeId: result.challengeId,
          otpExpiresIn: result.expiresIn,
          debugOtp: result.debugOtp,
          clearError: true,
        ),
      );
    } on ApiException catch (error) {
      _setState(_state.copyWith(isLoading: false, error: error));
    }
  }

  Future<void> resendOtp() async {
    if (_state.activeIdentifier.isEmpty) {
      backToPhoneEntry();
      return;
    }
    await startAuth(
      type: _state.identifierType,
      value: _state.activeIdentifier,
      loadingStatus: CustomerAuthStatus.otpVerification,
    );
  }

  Future<void> verifyOtp(String otp) async {
    if (_state.isLoading) return;
    final code = otp.trim();
    final challengeId = _state.challengeId;
    if (!RegExp(r'^\d{6}$').hasMatch(code) ||
        challengeId == null ||
        challengeId.isEmpty) {
      _setState(
        _state.copyWith(
          error: const ApiException(
            code: ApiErrorCode.validationFailed,
            message: 'Enter the verification code we sent you.',
            fields: [
              ApiFieldError(
                field: 'otp',
                message: 'Verification code is required.',
              ),
            ],
          ),
        ),
      );
      return;
    }

    _setState(_state.copyWith(isLoading: true, clearError: true));

    try {
      final deviceId = await _sessionStore.readOrCreateDeviceId();
      final result = await _api.verifyAuth(
        phone: _state.identifierType == CustomerAuthIdentifierType.phone
            ? _state.phone
            : null,
        email: _state.identifierType == CustomerAuthIdentifierType.email
            ? _state.email
            : null,
        otp: code,
        challengeId: challengeId,
        deviceId: deviceId,
        referralCode: _referralCode,
      );
      final session = result.toSession(DateTime.now());
      await _sessionStore.saveSession(session);
      _setAuthenticatedSession(session);
      if (isMock && _state.status == CustomerAuthStatus.profileDetails) {
        _setState(
          _state.copyWith(
            profileName: 'Chidex Okafor',
            profileFirstName: 'Chidex',
            profileLastName: 'Okafor',
            profileEmail: _state.email,
          ),
        );
      }
    } on ApiException catch (error) {
      _setState(_state.copyWith(isLoading: false, error: error));
    } catch (_) {
      _setState(
        _state.copyWith(
          isLoading: false,
          error: const ApiException(
            code: ApiErrorCode.unknown,
            message: 'We could not complete verification. Please try again.',
          ),
        ),
      );
    }
  }

  void completeProfileDetails({
    String? fullName,
    String? firstName,
    String? lastName,
    String email = '',
  }) {
    if (_state.isLoading) return;
    final legacy = (fullName ?? '').trim().split(RegExp(r'\s+'));
    final first = (firstName ?? legacy.first).trim();
    final last = (lastName ?? legacy.skip(1).join(' ')).trim();
    if (first.isEmpty) return;
    _setState(
      _state.copyWith(
        status: CustomerAuthStatus.photoUpload,
        profileName: [first, last].where((part) => part.isNotEmpty).join(' '),
        profileFirstName: first,
        profileLastName: last,
        profileEmail: email.trim(),
        clearError: true,
      ),
    );
  }

  void removeProfilePhoto() {
    if (_state.isLoading) return;
    _setState(_state.copyWith(clearPhoto: true, clearError: true));
  }

  void goToPhotoUpload() {
    if (_state.isLoading) return;
    _setState(
      _state.copyWith(status: CustomerAuthStatus.photoUpload, clearError: true),
    );
  }

  void completeSetup() {
    if (_state.status != CustomerAuthStatus.setupComplete ||
        _state.session == null) {
      return;
    }
    _setState(_state.copyWith(status: CustomerAuthStatus.authenticated));
  }

  void goToProfileDetails() {
    _setState(
      _state.copyWith(
        status: CustomerAuthStatus.profileDetails,
        clearError: true,
      ),
    );
  }

  Future<void> uploadProfilePhoto(ImageSource source) async {
    if (_state.isLoading) return;
    if (isMock && !_mediaUploadService.isSimulated) {
      _setState(
        _state.copyWith(
          profilePhotoUrl: 'assets/onboarding/everyday.png',
          profilePhotoAssetId: 'mock-profile-photo',
          clearError: true,
        ),
      );
      return;
    }

    final session = _state.session;
    final customer = _state.customer;
    if (session == null || customer == null) return;

    _setState(_state.copyWith(isLoading: true, clearError: true));
    try {
      final result = await _mediaUploadService.pickAndUpload(
        ownerId: customer.id,
        purpose: 'profile_photo',
        source: source,
      );
      if (result == null) {
        _setState(_state.copyWith(isLoading: false));
        return;
      }
      _setState(
        _state.copyWith(
          isLoading: false,
          profilePhotoUrl: isMock
              ? 'assets/onboarding/everyday.png'
              : result.url,
          profilePhotoAssetId: result.id,
          clearError: true,
        ),
      );
    } on ApiException catch (error) {
      _setState(_state.copyWith(isLoading: false, error: error));
    } catch (_) {
      _setState(
        _state.copyWith(
          isLoading: false,
          error: const ApiException(
            code: ApiErrorCode.unknown,
            message:
                'We could not open or upload your photo. Check photo permissions, try again, or skip for now.',
          ),
        ),
      );
    }
  }

  void completePhotoUpload() {
    if (_state.isLoading) return;
    _setState(
      _state.copyWith(status: CustomerAuthStatus.allSet, clearError: true),
    );
  }

  Future<void> finishProfileSetup() async {
    if (_state.isLoading || _state.status != CustomerAuthStatus.allSet) return;
    final session = _state.session;
    if (session == null) {
      backToPhoneEntry();
      return;
    }

    _setState(_state.copyWith(isLoading: true, clearError: true));
    try {
      final firstName = _state.profileFirstName.trim();
      final lastName = _state.profileLastName.trim();
      if (firstName.isEmpty) {
        goToProfileDetails();
        _setState(_state.copyWith(isLoading: false));
        return;
      }
      final photoUrl = _state.profilePhotoUrl;
      final assetId = _state.profilePhotoAssetId;
      if (photoUrl != null && assetId != null) {
        await _api.saveProfilePhotoUrl(
          accessToken: session.accessToken,
          photoUrl: photoUrl,
          assetId: assetId,
        );
      }

      final updatedCustomer = await _api.updateProfile(
        accessToken: session.accessToken,
        firstName: firstName,
        lastName: lastName,
      );
      if (updatedCustomer.id != session.customer.id ||
          updatedCustomer.requiresProfile) {
        throw const ApiException(
          code: ApiErrorCode.unknown,
          message: 'Your details could not be confirmed. Please try again.',
        );
      }
      final updatedSession = session.copyWith(customer: updatedCustomer);
      await _sessionStore.saveSession(updatedSession);
      _setState(
        _state.copyWith(
          status: CustomerAuthStatus.setupComplete,
          session: updatedSession,
          customer: updatedCustomer,
          isLoading: false,
          clearError: true,
        ),
      );
    } on ApiException catch (error) {
      _setState(_state.copyWith(isLoading: false, error: error));
    } catch (_) {
      _setState(
        _state.copyWith(
          isLoading: false,
          error: const ApiException(
            code: ApiErrorCode.unknown,
            message: 'We could not finish saving your setup. Please try again.',
          ),
        ),
      );
    }
  }

  /// Applies a customer record the server just returned (for example after a
  /// verified email change) to the live session, so every screen that reads
  /// the session -- the wallet's card top-up in particular -- sees it at
  /// once. Tokens are kept; a record for a different customer is ignored.
  Future<void> applyCustomerUpdate(CustomerProfile customer) async {
    final session = _state.session;
    if (session == null || customer.id != session.customer.id) return;
    final updatedSession = session.copyWith(customer: customer);
    await _sessionStore.saveSession(updatedSession);
    _setState(
      _state.copyWith(
        session: updatedSession,
        customer: customer,
        email: customer.email,
        profileEmail: customer.email,
      ),
    );
  }

  Future<void> logout() async {
    final refreshToken = _state.session?.refreshToken;
    _setState(_state.copyWith(isLoading: true, clearError: true));

    try {
      if (refreshToken != null && refreshToken.isNotEmpty) {
        await _api.logout(refreshToken: refreshToken);
      }
    } on ApiException {
      // The local session should still be cleared when server logout fails.
    } finally {
      await _sessionStore.clearSession();
      _setState(const CustomerAuthState(status: CustomerAuthStatus.phoneEntry));
    }
  }

  /// Test builds only: signs out, forgets the introduction and starts the
  /// app from the very first screen, as on a fresh install.
  Future<void> resetApp() async {
    final refreshToken = _state.session?.refreshToken;
    try {
      if (refreshToken != null && refreshToken.isNotEmpty) {
        await _api.logout(refreshToken: refreshToken);
      }
    } catch (_) {
      // Reset locally even when the server cannot be reached.
    }
    await _sessionStore.clearSession();
    _introSeen = false;
    try {
      await _introStorage.delete(key: 'customer.introduction.seen');
    } catch (_) {}
    _setState(const CustomerAuthState(status: CustomerAuthStatus.onboarding));
  }

  Future<void> clearAndRestart() async {
    await _sessionStore.clearSession();
    _setState(const CustomerAuthState(status: CustomerAuthStatus.onboarding));
  }

  Future<CustomerSession> _refreshSession(CustomerSession session) async {
    final deviceId = await _sessionStore.readOrCreateDeviceId();
    final result = await _api.refresh(
      refreshToken: session.refreshToken,
      deviceId: deviceId,
    );
    final refreshed = result.toSession(DateTime.now());
    await _sessionStore.saveSession(refreshed);
    return refreshed;
  }

  void _setAuthenticatedSession(CustomerSession session) {
    _setState(
      CustomerAuthState(
        status: session.customer.requiresProfile
            ? CustomerAuthStatus.profileDetails
            : CustomerAuthStatus.authenticated,
        session: session,
        customer: session.customer,
        phone: session.customer.phone,
        identifierType: session.customer.phone.isEmpty
            ? CustomerAuthIdentifierType.email
            : _state.identifierType,
        email: session.customer.email,
        profileEmail: session.customer.email,
        profileName: [
          session.customer.firstName,
          session.customer.lastName,
        ].whereType<String>().where((part) => part.isNotEmpty).join(' '),
        profileFirstName: session.customer.firstName ?? '',
        profileLastName: session.customer.lastName ?? '',
      ),
    );
  }

  void _setState(CustomerAuthState state) {
    if (_disposed) return;
    _state = state;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _api.close();
    _mediaUploadService.close();
    super.dispose();
  }
}
