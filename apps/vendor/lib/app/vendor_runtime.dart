import 'package:karryam_chat/karryam_chat.dart';
import '../features/chat/vendor_chat_backend.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import '../core/config/vendor_app_config.dart';
import '../core/contracts/vendor_contract.dart';
import '../features/auth/data/vendor_session_store.dart';
import '../features/auth/state/vendor_auth_controller.dart';
import 'data/vendor_preferences.dart';
import 'vendor_app.dart';

enum VendorDataMode { mock, live }

enum VendorPage {
  splash,
  onboarding,
  signIn,
  code,
  invites,
  vendorChoice,
  signedIn,
  accessUnavailable,
  connectionError,
}

class VendorRuntime extends ChangeNotifier {
  VendorRuntime({
    VendorPreferences? preferences,
    this.liveSessionStore,
    this.liveClientFactory,
  }) : preferences = preferences ?? VendorPreferences();
  final VendorPreferences preferences;
  final VendorPreferences mockSupportPreferences = VendorPreferences(
    inMemory: true,
  );
  final VendorSessionStore? liveSessionStore;
  final http.Client Function()? liveClientFactory;
  bool introCompleted = false;
  bool balancesVisible = true;

  /// What the signed-in staff member may do, from their access grants. Null
  /// until read (or if the read failed): then everything shows and the
  /// server still refuses what isn't allowed.
  Set<String>? permissions;

  /// The signed-in staff member's own name; null until read or not set.
  String? myName;
  bool can(String code) => permissions == null || permissions!.contains(code);
  bool canAny(Iterable<String> codes) => codes.any(can);

  /// The businesses this person can open, read after sign-in. More than one
  /// shows "Switch business".
  List<JsonObject> businesses = const [];

  /// True once [businesses] has been read for this sign-in.
  bool businessesLoaded = false;

  Future<void> loadBusinesses() async {
    try {
      businesses = await auth.businesses();
    } catch (_) {
      businesses = const [];
    }
    businessesLoaded = true;
    _emit();
  }

  /// Moves to another business without signing out. The workspace reloads
  /// for the new business (its roles, tabs and data).
  Future<void> switchBusiness(String vendorId) async {
    if (busy || auth.session?.vendorId == vendorId) return;
    await _perform(() async {
      await auth.switchBusiness(vendorId);
      if (_disposed) return;
      permissions = null;
      myName = null;
      businessesLoaded = false;
      page = VendorPage.signedIn;
    });
  }

  void toggleBalances() {
    balancesVisible = !balancesVisible;
    _emit();
  }

  VendorDataMode get mode => VendorDataMode.live;
  @protected
  http.Client? createTransport() => liveClientFactory?.call();
  String? get testVerificationCode => null;
  VendorPage page = VendorPage.splash;
  String liveOrigin = const String.fromEnvironment(
    'VENDOR_API_ORIGIN',
    defaultValue: kReleaseMode ? '' : 'https://vendor-api.staging.karryam.com',
  );
  String identifier = '';
  bool useEmail = true;
  String? error;
  String? selectedVendorId;
  DateTime? _expiresAt, _retryAt;
  VendorApp? _app;
  http.Client? _transport;
  Timer? _ticker;
  bool _working = false, _disposed = false;
  int revision = 0;
  Future<void> Function()? _retry;
  VendorPage _retryPage = VendorPage.signIn;

  http.Client? get mockUploadTransport =>
      mode == VendorDataMode.mock ? _transport : null;
  VendorApp get backend => _app!;

  /// Customer chat and calls for the selected branch; live only while signed
  /// in to the live service.
  ChatHub? chat;

  /// The staff member's own chats as a rider (customer and branch, per
  /// delivery). Connected only for staff who are riders at some branch.
  ChatHub? riderChat;

  /// Whether the signed-in staff member is a rider, by staff id; null while
  /// unknown. Checked once per sign-in.
  final Map<String, bool> _riderStaff = {};

  /// When each staff member's rider status was last looked at, and whether a
  /// look is under way, so it is re-checked now and then but never in a loop.
  final Map<String, DateTime> _riderCheckedAt = {};
  final Set<String> _riderChecking = {};
  VendorAuthController get auth => backend.auth;
  bool get busy => _working || (_app?.auth.busy ?? false);
  int get remainingSeconds => _secondsUntil(_expiresAt);
  int get retrySeconds => _secondsUntil(_retryAt);
  bool get codeExpired => _expiresAt != null && remainingSeconds == 0;
  bool get canRetry => _retry != null && canRequest;
  bool get canRequest => !busy && retrySeconds == 0;
  bool get suspended => error?.toLowerCase().contains('suspended') ?? false;
  bool get noBusinessAccess =>
      error?.startsWith('No active business is linked') == true ||
      error?.startsWith('You do not have active staff access') == true;
  String get maskedIdentifier {
    if (useEmail) {
      final parts = identifier.split('@');
      return '${parts.first.isEmpty ? '' : parts.first[0]}•••@${parts.length > 1 ? parts.last : ''}';
    }
    if (identifier.length < 5) return identifier;
    return '${identifier.substring(0, 4)} ••• ••• ${identifier.substring(identifier.length - 4)}';
  }

  Future<void> initialize() async {
    if (_disposed) return;
    await _connect();
  }

  Future<void> _connect() async {
    _working = true;
    page = VendorPage.splash;
    error = null;
    _retry = null;
    _expiresAt = null;
    _retryAt = null;
    selectedVendorId = null;
    registrationDraft = null;
    identifier = '';
    _ticker?.cancel();
    _emit();
    _app?.auth.removeListener(_emit);
    chat?.dispose();
    chat = null;
    riderChat?.dispose();
    riderChat = null;
    _riderStaff.clear();
    _riderCheckedAt.clear();
    _app?.dispose();
    _app = null;
    _transport?.close();
    try {
      _transport = createTransport();
      _app = VendorApp(
        config: VendorAppConfig(
          origin: mode == VendorDataMode.mock
              ? 'https://mock.karryam.invalid'
              : liveOrigin,
        ),
        sessions: mode == VendorDataMode.mock
            ? MemoryVendorSessionStore()
            : liveSessionStore ??
                  SecureVendorSessionStore(
                    namespace: Uri.parse(liveOrigin).origin,
                  ),
        httpClient: _transport,
      );
      revision++;
      chat = ChatHub(
        storage: VendorChatStorage(preferences),
        copy: ChatCopy.vendor,
      );
      riderChat = ChatHub(
        storage: VendorChatStorage(preferences),
        copy: ChatCopy.rider,
      );
      backend.scope.addListener(_syncChat);
      auth.addListener(_emit);
      await backend.initialize();
      if (_disposed) return;
      if (mode == VendorDataMode.live && auth.session != null) {
        await backend.client.refreshSession();
      }
      if (_disposed) return;
      final toured = await preferences.read('vendor.intro.completed') == 'true';
      if (_disposed) return;
      introCompleted = toured || auth.session != null;
      page = auth.session != null
          ? VendorPage.signedIn
          : toured
          ? VendorPage.signIn
          : VendorPage.onboarding;
    } catch (e) {
      if (_disposed) return;
      page = VendorPage.signIn;
      _handleError(e);
      if (_app == null) {
        page = VendorPage.connectionError;
        error =
            'The app could not connect to its configured service. Try again or update the app.';
      }
      _retry = _connect;
    } finally {
      _working = false;
      _emit();
    }
  }

  Future<void> finishIntro({bool registering = true}) async {
    if (busy) return;
    introCompleted = true;
    registrationDraft = registering ? <String, dynamic>{} : null;
    page = VendorPage.signIn;
    _emit();
    try {
      await preferences.write('vendor.intro.completed', 'true');
    } catch (_) {}
  }

  void showIntro() {
    if (busy) return;
    error = null;
    page = VendorPage.onboarding;
    _emit();
  }

  void createAccount() {
    editContact();
    registrationDraft = <String, dynamic>{};
    _emit();
  }

  void editContact() {
    if (busy) return;
    _app?.auth.sessionChanged(null);
    _expiresAt = null;
    _retry = null;
    error = null;
    page = VendorPage.signIn;
    _emit();
  }

  Map<String, dynamic>? registrationDraft;

  Future<void> start(
    String contact, {
    required bool email,
    Map<String, dynamic>? registration,
  }) async {
    if (!canRequest) return;
    registrationDraft = registration == null ? null : Map.of(registration);
    useEmail = email;
    identifier = email
        ? contact.trim()
        : contact.replaceAll(RegExp(r'[\s()-]'), '');
    await _perform(() async {
      final challenge = await auth.start(
        phone: email ? null : identifier,
        email: email ? identifier : null,
        registration: registration,
      );
      if (_disposed) return;
      _expiresAt = DateTime.now().add(Duration(seconds: challenge.expiresIn));
      _startTicker();
      page = VendorPage.code;
    });
  }

  Future<void> resend() async {
    if (!canRequest) return;
    await _perform(() async {
      final challenge = await auth.resend();
      if (_disposed) return;
      _expiresAt = DateTime.now().add(Duration(seconds: challenge.expiresIn));
      selectedVendorId = null;
      _startTicker();
      page = VendorPage.code;
    });
  }

  Future<void> verify(String code) async {
    if (!canRequest || codeExpired) return;
    await _perform(() async {
      await auth.verify(otp: code);
      if (_disposed) return;
      _afterVerification();
    });
  }

  void selectVendor(String id) {
    if (busy || !auth.availableVendorIds.contains(id)) return;
    selectedVendorId = id;
    _emit();
  }

  /// Accepts and declines invitations, then carries on signing in.
  Future<void> answerInvites({
    required List<String> accept,
    required List<String> decline,
  }) async {
    if (!canRequest || codeExpired) return;
    await _perform(() async {
      await auth.answerInvites(accept: accept, decline: decline);
      if (_disposed) return;
      _afterVerification();
    });
  }

  Future<void> chooseVendor() async {
    final id = selectedVendorId;
    if (!canRequest || id == null || codeExpired) return;
    await _perform(() async {
      await auth.chooseVendor(id);
      if (_disposed) return;
      _afterVerification();
    });
  }

  void _afterVerification() {
    if (auth.phase == VendorAuthPhase.inviteDecision) {
      page = VendorPage.invites;
    } else if (auth.phase == VendorAuthPhase.vendorChoice) {
      selectedVendorId = auth.availableVendorIds.firstOrNull;
      page = VendorPage.vendorChoice;
    } else {
      introCompleted = true;
      registrationDraft = null;
      unawaited(
        preferences
            .write('vendor.intro.completed', 'true')
            .catchError((Object _) {}),
      );
      _expiresAt = null;
      page = VendorPage.signedIn;
    }
  }

  Future<void> signOut() async {
    if (busy) return;
    await chat?.hangUpCalls();
    await riderChat?.hangUpCalls();
    await _perform(() async {
      try {
        await auth.logout();
      } finally {
        page = VendorPage.signIn;
        _expiresAt = null;
        permissions = null;
        myName = null;
        businesses = const [];
        businessesLoaded = false;
      }
    });
  }

  Future<void> retry() async {
    if (!canRequest) return;
    final action = _retry;
    if (action != null) {
      page = _retryPage;
      await _perform(action);
    }
  }

  Future<void> _perform(Future<void> Function() action) async {
    _working = true;
    error = null;
    _retry = null;
    _emit();
    try {
      await action();
    } catch (e) {
      if (_disposed) return;
      _retryPage = page;
      _handleError(e);
      if (e is ApiException && e.isRetryable) _retry = action;
    } finally {
      _working = false;
      _emit();
    }
  }

  void _handleError(Object value) {
    if (value is ApiException) {
      error = value.code == ApiErrorCode.network
          ? 'We couldn’t complete your request. Check your connection and try again.'
          : value.message;
      if (value.hasFieldErrors) {
        error = value.fields.map((f) => f.message).join('\n');
      }
      if (value.statusCode == 403) page = VendorPage.accessUnavailable;
      if (value.code == ApiErrorCode.network ||
          ((value.statusCode ?? 0) >= 500 &&
              value.code != ApiErrorCode.serviceUnavailable)) {
        _retryPage = page;
        page = VendorPage.connectionError;
      }
      final retryAfter = value.details['retry_after']?.toString();
      if (retryAfter != null) {
        _retryAt = _parseRetryAfter(retryAfter);
        _startTicker();
      }
      if (value.statusCode == 404 && page == VendorPage.code) {
        _expiresAt = null;
        page = VendorPage.signIn;
      }
    } else {
      error = 'We couldn’t complete your request. Please try again.';
    }
  }

  static DateTime? _parseRetryAfter(String value) {
    final seconds = int.tryParse(value);
    if (seconds != null) {
      return DateTime.now().add(Duration(seconds: seconds < 0 ? 0 : seconds));
    }
    final match = RegExp(
      r'\w+, (\d{2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT',
    ).firstMatch(value);
    if (match == null) return DateTime.tryParse(value);
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final month = months.indexOf(match[2]!) + 1;
    if (month == 0) return null;
    return DateTime.utc(
      int.parse(match[3]!),
      month,
      int.parse(match[1]!),
      int.parse(match[4]!),
      int.parse(match[5]!),
      int.parse(match[6]!),
    );
  }

  int _secondsUntil(DateTime? value) {
    if (value == null) return 0;
    final seconds = (value.difference(DateTime.now()).inMilliseconds / 1000)
        .ceil();
    return seconds > 0 ? seconds : 0;
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if ((page == VendorPage.vendorChoice || page == VendorPage.invites) &&
          codeExpired) {
        page = VendorPage.code;
      }
      _emit();
      if (remainingSeconds == 0 && retrySeconds == 0) _ticker?.cancel();
    });
  }

  void _emit() {
    if (_disposed) return;
    _syncChat();
    notifyListeners();
  }

  /// Chat follows the selected branch while signed in to the live service,
  /// and stops on sign-out.
  void _syncChat() {
    final hub = chat, app = _app;
    if (hub == null || app == null) return;
    // Store logos and rider photos in chat load from this server.
    chatMediaOrigin = Uri.tryParse(liveOrigin)?.origin;
    final branch = app.scope.branchId;
    final live =
        page == VendorPage.signedIn &&
        mode == VendorDataMode.live &&
        app.auth.session != null;
    unawaited(
      hub.connect(
        live && branch != null ? VendorChatBackend(app.chatApi, branch) : null,
      ),
    );
    final riderHub = riderChat;
    final staffId = app.auth.session?.staffId;
    if (riderHub == null) return;
    if (!live || staffId == null) {
      unawaited(riderHub.connect(null));
      return;
    }
    if (_riderStaff[staffId] == true) {
      unawaited(riderHub.connect(VendorRiderChatBackend(app.chatApi, staffId)));
    } else {
      unawaited(riderHub.connect(null));
    }
    // A rider role can be given or taken away while signed in: look again
    // every 15 minutes (a minute after a failed look).
    final checked = _riderCheckedAt[staffId];
    final wait = _riderStaff.containsKey(staffId)
        ? const Duration(minutes: 15)
        : const Duration(minutes: 1);
    if (!_riderChecking.contains(staffId) &&
        (checked == null || DateTime.now().difference(checked) >= wait)) {
      unawaited(_checkRider(app, staffId));
    }
  }

  bool get _hasRiderRole =>
      permissions?.contains('vendor.delivery.execute_assigned') == true;

  /// Called once this person's access has been read, so a rider's chat
  /// connects straight away rather than at the next check.
  void accessRead() {
    final staffId = _app?.auth.session?.staffId;
    if (staffId == null || !_hasRiderRole) return;
    _riderStaff[staffId] = true;
    _syncChat();
  }

  /// One quiet look at whether the staff member rides for any branch; only
  /// riders get a rider chat connection. A failed look keeps the last answer.
  Future<void> _checkRider(VendorApp app, String staffId) async {
    _riderChecking.add(staffId);
    _riderCheckedAt[staffId] = DateTime.now();
    try {
      final r = await app.deliveryApi.getDeliveryRiderBranches(
        query: {'limit': '1'},
      );
      final items = r.object['items'];
      // A rider has their chat even while the shop is still under review
      // (no branch is open for deliveries yet).
      _riderStaff[staffId] = items is List && items.isNotEmpty || _hasRiderRole;
    } catch (_) {
      return;
    } finally {
      _riderChecking.remove(staffId);
    }
    if (!_disposed) _syncChat();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _app?.auth.removeListener(_emit);
    chat?.dispose();
    riderChat?.dispose();
    _app?.dispose();
    _transport?.close();
    super.dispose();
  }
}
