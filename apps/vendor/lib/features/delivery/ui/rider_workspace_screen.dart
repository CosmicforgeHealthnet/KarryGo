import '../../chat/ui/rider_chat_contacts.dart';
import 'package:karryam_chat/karryam_chat.dart';
import 'dart:async';
import 'dart:io' show Platform;
import '../../settings/state/settings_controller.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../../core/theme/vendor_appearance.dart';
import '../../dashboard/ui/vendor_tab_bar.dart' show RiderTabBar;
import '../../dashboard/ui/home_v2.dart' show V2Chat;
import '../../settings/ui/settings_screen.dart'
    show
        AccountGroup,
        AccountRow,
        AppVersionLine,
        VendorLinks,
        editMyName,
        leaveBusiness,
        requestAccountDeletion;
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../settings/ui/business_switcher.dart';
import 'rider_map.dart';
import 'rider_qr_scanner.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../../onboarding/ui/setup_design.dart';
import '../state/rider_location_sharer.dart';
import '../state/rider_workspace_controller.dart';

String riderActionLabel(String action) => switch (action) {
  'acknowledge' => 'Accept the job',
  'start-pickup' => 'Head to the shop',
  'arrive-pickup' => 'I’m at the shop',
  'complete-pickup' => 'I have the order',
  'start-receiver' => 'Head to the customer',
  'arrive-receiver' => 'I’ve arrived',
  'complete-delivery' => 'Hand it to the customer',
  'receiver-unavailable' => 'Customer isn’t there',
  'start-return' => 'Take it back to the shop',
  _ => 'Confirm the return',
};

String riderStage(Object? stage) => switch ('$stage') {
  'ASSIGNED' => 'New job',
  'ACKNOWLEDGED' => 'Accepted',
  'EN_ROUTE_PICKUP' => 'Going to the shop',
  'ARRIVED_PICKUP' => 'At the shop',
  'IN_CUSTODY' => 'Order picked up',
  'EN_ROUTE_RECEIVER' => 'On the way to the customer',
  'ARRIVED_RECEIVER' => 'At the customer',
  'RECEIVER_UNAVAILABLE' => 'Customer not there',
  'RETURNING' => 'Bringing it back',
  'COMPLETED' => 'Delivered',
  'RETURNED' => 'Returned to the shop',
  'FAILED' => 'Didn’t go through',
  'FALLBACK_STARTED' || 'FALLBACK_COMPLETED' => 'Given to a Karryam rider',
  'PLANNED' => 'Coming up',
  _ => dashboardLabel(stage),
};

class RiderWorkspaceScreen extends StatefulWidget {
  const RiderWorkspaceScreen({
    super.key,
    required this.runtime,
    this.id,
    this.onSignOut,
  });
  final VendorRuntime runtime;
  final String? id;

  /// Set when this is a rider's whole app: shows Sign out under the jobs.
  final Future<void> Function()? onSignOut;
  @override
  State<RiderWorkspaceScreen> createState() => _RiderWorkspaceScreenState();
}

class _RiderWorkspaceScreenState extends State<RiderWorkspaceScreen>
    with WidgetsBindingObserver {
  late final c = RiderWorkspaceController(widget.runtime, id: widget.id);

  /// The rider's own app (signed in as a rider only): Home, Jobs, Account.
  bool get _shell => widget.onSignOut != null && widget.id == null;
  int _tab = 0;

  static const _finished = {
    'COMPLETED',
    'RETURNED',
    'FAILED',
    'FALLBACK_STARTED',
    'FALLBACK_COMPLETED',
  };
  List<JsonObject> get _active => [
    for (final m in c.missions)
      if (!_finished.contains('${m['stage']}')) m,
  ];
  List<JsonObject> get _done => [
    for (final m in c.missions)
      if (_finished.contains('${m['stage']}')) m,
  ];
  Timer? checkIn;

  /// Shares the rider's position with the customer while they're on a job.
  late final _location = RiderLocationSharer(widget.runtime);
  static final _underTest = Platform.environment.containsKey('FLUTTER_TEST');

  /// Looks for new jobs while the rider's list is open.
  Timer? _poll;
  bool _foreground = true;

  /// The jobs already seen, so only a new one rings.
  Set<String>? _known;

  /// The shop's phone, for "Call the shop" on a job.
  String? _shopPhone;
  @override
  void initState() {
    super.initState();
    c.load();
    if (widget.id == null) {
      WidgetsBinding.instance.addObserver(this);
      checkIn = Timer.periodic(const Duration(minutes: 10), (_) => c.checkIn());
      c.addListener(_watchJobs);
      // The header waits for the shop's name rather than guessing it.
      if (!widget.runtime.businessesLoaded) {
        unawaited(widget.runtime.loadBusinesses());
      }
      if (!_underTest) {
        _location.start();
        _poll = Timer.periodic(const Duration(seconds: 15), (_) {
          if (_foreground && !c.busy && !c.loading) c.load(quiet: true);
        });
      }
    } else if (!_underTest) {
      // Keep the screen on while the rider is out on this job.
      WakelockPlus.enable().catchError((_) {});
      _loadShopPhone();
    }
  }

  Future<void> _loadShopPhone() async {
    try {
      final r = await widget.runtime.backend.businessApi
          .getBusinessesBusinessId(
            businessId: widget.runtime.auth.session?.vendorId ?? '',
          );
      final business = jsonObject(r.object['business'] ?? r.object);
      final phone = '${business['support_phone'] ?? ''}'.trim();
      if (mounted && phone.isNotEmpty) setState(() => _shopPhone = phone);
    } catch (_) {
      // No phone to show: the row stays hidden.
    }
  }

  /// Rings and shows the job when the shop gives the rider a new one.
  void _watchJobs() {
    if (c.loading || c.stale) return;
    String idOf(JsonObject m) =>
        '${jsonObject(m['mission'])['vendor_mission_id']}';
    final ids = {for (final m in _active) idOf(m)};
    final known = _known;
    _known = ids;
    if (known == null || !mounted) return;
    final fresh = _active.where((m) => !known.contains(idOf(m))).firstOrNull;
    if (fresh != null) unawaited(_announce(fresh));
  }

  Future<void> _announce(JsonObject job) async {
    final st = SettingsStyle(context);
    final mission = jsonObject(job['mission']);
    final drop = (mission['stops'] as List? ?? const [])
        .map(jsonObject)
        .where((x) => x['stop_type'] != 'PICKUP')
        .lastOrNull;
    unawaited(SystemSound.play(SystemSoundType.alert));
    for (var i = 0; i < 3; i++) {
      unawaited(
        Future<void>.delayed(
          Duration(milliseconds: 350 * i),
          HapticFeedback.heavyImpact,
        ),
      );
    }
    final open = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black54,
      pageBuilder: (context, _, _) => Scaffold(
        backgroundColor: st.canvas,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Spacer(),
                Center(child: _bigIcon(Icons.delivery_dining_rounded)),
                const SizedBox(height: 24),
                Text(
                  'New delivery',
                  textAlign: TextAlign.center,
                  style: st.t(28, w: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  drop == null
                      ? '$_shopName has a delivery for you.'
                      : '$_shopName has a delivery for you to ${drop['address'] ?? 'a customer'}.',
                  textAlign: TextAlign.center,
                  style: st.t(15, c: st.muted).copyWith(height: 1.45),
                ),
                const Spacer(),
                SettingsAction(
                  'Open job',
                  onPressed: () => Navigator.pop(context, true),
                ),
                const SizedBox(height: 10),
                SettingsAction(
                  'Later',
                  secondary: true,
                  onPressed: () => Navigator.pop(context, false),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (open == true && mounted) await openJob(mission);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      c.checkIn();
      c.load(quiet: true);
    }
  }

  @override
  void dispose() {
    checkIn?.cancel();
    _poll?.cancel();
    c.removeListener(_watchJobs);
    if (widget.id != null && !_underTest) {
      WakelockPlus.disable().catchError((_) {});
    }
    _location.stop();
    WidgetsBinding.instance.removeObserver(this);
    c.dispose();
    super.dispose();
  }

  Future<void> feedback(bool ok) async {
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: ok ? 'Done' : 'Couldn’t update',
      message: ok ? '' : c.error ?? 'Please try again.',
      success: ok,
    );
  }

  Future<void> action(String action) async {
    final secure = ['complete-delivery', 'return'].contains(action);
    // Dispatch resolves the live challenge for delivery and return. Preserve
    // a saved reference only when retrying an older pending command.
    final pending = c.attempt.pending;
    final saved = pending == null
        ? <String, dynamic>{}
        : jsonObject(pending['body']);
    final mock = widget.runtime.mode == VendorDataMode.mock;
    final evidence = saved['evidence_ref']?.toString();
    final credential = TextEditingController(text: mock ? '654321' : '');
    final reason = TextEditingController(
      text:
          saved['reason_code']?.toString() ??
          (mock ? 'Receiver could not be reached' : ''),
    );
    // The rider types the 6-digit code, or scans the customer's QR code.
    JsonObject? input = {};
    if (secure || action == 'receiver-unavailable') {
      input = await settingsSheet<JsonObject>(
        context,
        StatefulBuilder(
          builder: (context, set) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                riderActionLabel(action),
                style: SettingsStyle(context).t(20, w: FontWeight.w700),
              ),
              if (secure) ...[
                const SizedBox(height: 6),
                Text(
                  action == 'return'
                      ? 'Enter the return code from the shop.'
                      : 'Ask the customer for their delivery code.',
                  style: SettingsStyle(
                    context,
                  ).t(14, c: SettingsStyle(context).muted),
                ),
              ],
              const SizedBox(height: 20),
              if (action == 'complete-delivery') ...[
                SettingsAction(
                  'Scan their QR code',
                  icon: Icons.qr_code_scanner_rounded,
                  secondary: true,
                  onPressed: () async {
                    final token = await scanDeliveryQr(context);
                    if (token == null || !context.mounted) return;
                    Navigator.pop(context, {
                      'evidence': ?evidence,
                      'method': 'QR',
                      'credential': token,
                    });
                  },
                ),
                const SizedBox(height: 14),
                Text(
                  'Or type the code they tell you',
                  style: SettingsStyle(
                    context,
                  ).t(13, c: SettingsStyle(context).muted),
                ),
                const SizedBox(height: 6),
              ],
              if (secure) ...[
                TextField(
                  controller: credential,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: action == 'return'
                        ? 'Return code'
                        : 'Delivery code',
                  ),
                  onChanged: (_) => set(() {}),
                ),
              ] else
                TextField(
                  controller: reason,
                  maxLines: 3,
                  readOnly: pending != null,
                  decoration: const InputDecoration(labelText: 'What happened'),
                  onChanged: (_) => set(() {}),
                ),
              const SizedBox(height: 24),
              SettingsAction(
                'Continue',
                onPressed: secure
                    ? (credential.text.isEmpty
                          ? null
                          : () => Navigator.pop(context, {
                              'evidence': ?evidence,
                              'method': 'OTP',
                              'credential': credential.text,
                            }))
                    : reason.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(context, {
                        'reason': reason.text.trim(),
                      }),
              ),
            ],
          ),
        ),
      );
    }
    credential.dispose();
    reason.dispose();
    if (input == null || !mounted) return;
    if (pending == null) {
      final confirm = await confirmSettings(
        context,
        riderActionLabel(action),
        action == 'complete-pickup'
            ? 'Only confirm once the shop has handed you the order.'
            : action == 'start-return'
            ? 'You’ll get a return code to show at the shop.'
            : secure
            ? 'This completes the handover.'
            : input['reason']?.toString() ?? 'Update this delivery?',
      );
      if (!confirm || !mounted) return;
    }
    final ok = await c.execute(
      action,
      evidence: input['evidence'] as String?,
      method: input['method'] as String?,
      credential: input['credential'] as String?,
      reason: input['reason'] as String?,
    );
    if (ok && (action == 'complete-delivery' || action == 'return')) {
      if (!mounted) return;
      await settingsFeedback(
        context,
        title: action == 'return' ? 'Back at the shop' : 'Delivered',
        message: action == 'return'
            ? 'The order is back with the shop.'
            : 'Nice work. The customer has their order.',
        success: true,
      );
      return;
    }
    await feedback(ok);
  }

  /// The rider picks what's wrong; it goes straight into the shop's chat
  /// for this job, which opens so they see it sent and the shop's reply.
  Future<void> _reportProblem(String missionId) async {
    final text = await settingsSheet<String>(context, const _ProblemSheet());
    if (text == null || !mounted) return;
    final hub = widget.runtime.riderChat;
    final thread = hub?.inbox?.byReference(missionId, kind: 'VENDOR_RIDER');
    if (hub == null || hub.session == null || thread == null) {
      await settingsFeedback(
        context,
        title: 'Couldn\u2019t reach the shop\u2019s chat',
        message: _shopPhone == null
            ? 'Check your connection and try again.'
            : 'Call the shop on $_shopPhone instead.',
      );
      return;
    }
    await Navigator.push(
      context,
      chatRoute<void>(
        ChatRoomScreen(hub: hub, thread: thread, initialMessage: text),
      ),
    );
  }

  Future<void> availability() async {
    final pending = c.attempt.pending;
    if (pending != null) {
      final body = jsonObject(pending['body']);
      await feedback(
        await c.setAvailability(
          body['branch_id'] as String,
          body['state'] as String,
        ),
      );
      return;
    }
    String? branch = c.availability?['branch_id'] as String?;
    if (!c.branches.any((b) => b['id'] == branch)) {
      branch = c.branches.length == 1
          ? c.branches.single['id'] as String
          : await growPick(context, 'Which branch are you at?', {
              for (final b in c.branches)
                b['id'] as String: '${b['display_name'] ?? 'Branch'}',
            });
    }
    if (branch == null || branch.isEmpty || !mounted) return;
    await feedback(
      await c.setAvailability(
        branch,
        c.availability?['state'] == 'AVAILABLE' ? 'OFFLINE' : 'AVAILABLE',
      ),
    );
  }

  Future<void> openJob(JsonObject mission) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        RiderWorkspaceScreen(
          runtime: widget.runtime,
          id: mission['vendor_mission_id'] as String,
        ),
      ),
    );
    if (mounted) await c.load();
  }

  Widget code(String title, JsonObject? value, String? error, String help) {
    final st = SettingsStyle(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      padding: const EdgeInsets.all(20),
      decoration: st.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: st.t(15, c: st.muted)),
          const SizedBox(height: 8),
          if (value != null) ...[
            Text(
              '${value['otp']}',
              style: st.t(32, w: FontWeight.w800).copyWith(letterSpacing: 6),
            ),
            const SizedBox(height: 8),
            Text(help, style: st.t(13, c: st.muted)),
          ] else
            Text(
              error ?? '',
              style: st.t(14, c: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }

  /// One job as a row: what's happening and where it's going.
  Widget jobRow(JsonObject value) {
    final mission = jsonObject(value['mission']);
    final stops = (mission['stops'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    final drop = stops.where((x) => x['stop_type'] != 'PICKUP');
    return SettingsRow(
      riderStage(value['stage']),
      subtitle: drop.isEmpty ? null : '${drop.last['address'] ?? ''}',
      onTap: () => openJob(mission),
    );
  }

  /// The shop this rider works for right now.
  String get _shopName =>
      '${widget.runtime.businesses.where((b) => b['id'] == widget.runtime.auth.session?.vendorId).firstOrNull?['name'] ?? 'Your shop'}';

  /// The branch the rider works from, shown only when the shop has more
  /// than one to choose from.
  String? get _branchName {
    if (c.branches.length < 2) return null;
    final id = c.availability?['branch_id'];
    final name = c.branches
        .where((b) => b['id'] == id)
        .firstOrNull?['display_name'];
    return name == null || '$name'.trim().isEmpty ? null : '$name';
  }

  /// The shop's logo, read once for the header.
  Uint8List? _logo;
  bool _logoAsked = false, _logoDone = false;
  Future<void> _loadLogo() async {
    if (_logoAsked) return;
    _logoAsked = true;
    final brands = SettingsController(
      widget.runtime.backend,
      SettingsKind.brands,
    );
    try {
      await brands.load();
      final brand = brands.rows.firstOrNull;
      final ref = (brand?['media_refs'] as List? ?? const [])
          .map(jsonObject)
          .where((e) => e['kind'] == 'LOGO')
          .firstOrNull?['media_ref']
          ?.toString();
      if (brand == null || ref == null) return;
      final bytes = await widget.runtime.backend.client.mediaFile(
        ref,
        'BRAND',
        '${brand['id']}',
      );
      if (mounted) setState(() => _logo = bytes);
    } catch (_) {
      // No logo: the header shows the shop's initials.
    } finally {
      brands.dispose();
      if (mounted) setState(() => _logoDone = true);
    }
  }

  /// A big, calm icon on a soft circle, for empty and alert screens.
  Widget _bigIcon(IconData icon) {
    final st = SettingsStyle(context);
    return Container(
      width: 120,
      height: 120,
      decoration: BoxDecoration(color: st.tint, shape: BoxShape.circle),
      child: Icon(icon, size: 60, color: st.teal),
    );
  }

  bool get _availabilityLocked {
    final state = c.availability?['state'];
    return c.busy ||
        c.loading ||
        c.attempt.blocked ||
        c.branchError != null && c.attempt.pending == null ||
        c.attempt.pending == null &&
            (state == 'BUSY' ||
                c.availability?['current_vendor_mission_id']
                        ?.toString()
                        .isNotEmpty ==
                    true);
  }

  /// Home: the whole screen is the map. The header floats on top, alerts
  /// sit under it, and Go (or the job in hand) sits at the bottom.
  Widget homeScreen() {
    final st = SettingsStyle(context);
    final current = _active.firstOrNull;
    final mission = current == null ? null : jsonObject(current['mission']);
    final stops = mission == null
        ? const <JsonObject>[]
        : (mission['stops'] as List? ?? const []).map(jsonObject).toList();
    final top = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: st.canvas,
      // The map runs under the frosted tab bar, as the shop app's tabs do.
      extendBody: true,
      body: Builder(
        builder: (context) {
          final barSpace = MediaQuery.paddingOf(context).bottom;
          return Stack(
            children: [
              Positioned.fill(
                child: RiderMap(
                  stops: stops,
                  fill: true,
                  padding: EdgeInsets.only(
                    top: top + 96,
                    bottom: 200 + barSpace,
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Column(
                      children: [
                        _homeHeader(st),
                        const RiderLocationNotice(pill: true),
                        if (c.loadedOnce &&
                            c.branchError != null &&
                            c.attempt.pending == null)
                          RiderAlertPill(
                            c.shopOpen
                                ? 'No branch yet. Ask your manager'
                                : 'Your shop is still under review',
                            onTap: () => settingsFeedback(
                              context,
                              title: c.shopOpen
                                  ? 'No branch yet'
                                  : 'Shop under review',
                              message: c.branchError!,
                            ),
                          ),
                        if (c.attempt.pending != null)
                          RiderAlertPill(
                            'Your last change didn’t go through. Tap to retry',
                            onTap: _availabilityLocked ? null : availability,
                          ),
                        if (c.error != null)
                          RiderAlertPill(c.error!, onTap: c.load),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 16 + barSpace,
                child: !c.loadedOnce
                    ? _panelSkeleton(st)
                    : current == null
                    ? _goPanel(st)
                    : _jobPanel(st, current),
              ),
            ],
          );
        },
      ),
      bottomNavigationBar: RiderTabBar(
        selected: _tab,
        onTap: (i) => setState(() => _tab = i),
      ),
    );
  }

  BoxDecoration _floating(SettingsStyle st, double radius) => BoxDecoration(
    color: st.card,
    borderRadius: BorderRadius.circular(radius),
    boxShadow: const [
      BoxShadow(color: Color(0x22000000), blurRadius: 18, offset: Offset(0, 6)),
    ],
  );

  /// Shop name and today's count on the left, chat and the rider on the right.
  Widget _homeHeader(SettingsStyle st) {
    unawaited(_loadLogo());
    final branch = _branchName;
    final loading = !widget.runtime.businessesLoaded || !_logoDone;
    if (loading) {
      return Container(
        padding: const EdgeInsets.all(10),
        decoration: _floating(st, 20),
        child: const SkeletonPulse(
          child: Row(
            children: [
              SkeletonBlock(width: 40, height: 40, radius: 12),
              SizedBox(width: 12),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SkeletonBlock(width: 140, height: 14),
                ),
              ),
              SkeletonBlock(height: 40, circle: true),
            ],
          ),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      decoration: _floating(st, 20),
      child: Row(
        children: [
          // The shop's logo beside its name; the circle on the right is you.
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 40,
              height: 40,
              child: _logo == null
                  ? GrowAvatar(_shopName, size: 40)
                  : Image.memory(_logo!, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _shopName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: st.t(16, w: FontWeight.w700),
                ),
                if (branch != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    branch,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: st.t(13, c: st.muted),
                  ),
                ],
              ],
            ),
          ),
          if (widget.runtime.riderChat case final hub?)
            ListenableBuilder(
              listenable: hub,
              builder: (context, _) => _chatButton(st, hub),
            ),
        ],
      ),
    );
  }

  /// The vendor app's chat button: always there, with the unread count.
  Widget _chatButton(SettingsStyle st, ChatHub hub) => Semantics(
    button: true,
    label: hub.unread > 0 ? 'Messages, ${hub.unread} unread' : 'Messages',
    child: Material(
      color: st.card,
      shape: CircleBorder(side: BorderSide(color: st.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => hub.inbox == null
            ? settingsFeedback(
                context,
                title: 'Chat is connecting',
                message: 'Try again in a moment.',
              )
            : Navigator.push(
                context,
                chatRoute<void>(ChatListScreen(hub: hub)),
              ),
        child: SizedBox.square(
          dimension: 40,
          child: Center(
            child: Badge(
              isLabelVisible: hub.unread > 0,
              label: Text(hub.unread > 99 ? '99+' : '${hub.unread}'),
              backgroundColor: const Color(0xFFE5484D),
              textColor: Colors.white,
              child: const V2Chat(size: 21),
            ),
          ),
        ),
      ),
    ),
  );

  /// The bottom panel's shape while the rider's state loads.
  Widget _panelSkeleton(SettingsStyle st) => SkeletonPulse(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SkeletonBlock(height: 84, circle: true),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: _floating(st, 22),
          child: const Row(
            children: [
              SkeletonBlock(height: 44, circle: true),
              SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBlock(width: 120, height: 14),
                    SizedBox(height: 8),
                    SkeletonBlock(width: 190, height: 10),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  /// Offline: a big round Go. Online: what's happening and how to stop.
  Widget _goPanel(SettingsStyle st) {
    final state = c.availability?['state'];
    final online = state == 'AVAILABLE' || state == 'BUSY';
    final locked = _availabilityLocked;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!online) ...[
          Semantics(
            button: true,
            label: 'Go online',
            child: Material(
              color: locked ? st.muted.withValues(alpha: .18) : st.teal,
              shape: const CircleBorder(),
              elevation: locked ? 0 : 6,
              shadowColor: st.teal.withValues(alpha: .5),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: locked ? null : availability,
                child: SizedBox(
                  width: 84,
                  height: 84,
                  child: Center(
                    child: c.busy
                        ? const SizedBox(
                            width: 26,
                            height: 26,
                            child: CircularProgressIndicator(
                              strokeWidth: 3,
                              color: Colors.white,
                            ),
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'GO',
                                style: st.t(
                                  24,
                                  w: FontWeight.w800,
                                  c: locked
                                      ? st.muted.withValues(alpha: .7)
                                      : Colors.white,
                                ),
                              ),
                              if (locked)
                                Icon(
                                  Icons.lock_rounded,
                                  size: 14,
                                  color: st.muted.withValues(alpha: .7),
                                ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
        Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
          decoration: _floating(st, 22),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: online ? st.tint : st.canvas,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  state == 'BUSY'
                      ? Icons.delivery_dining_rounded
                      : online
                      ? Icons.wifi_tethering_rounded
                      : Icons.power_settings_new_rounded,
                  size: 22,
                  color: online ? st.teal : st.muted,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      state == 'BUSY'
                          ? 'You’re on a job'
                          : online
                          ? 'You’re online'
                          : 'You’re offline',
                      style: st.t(17, w: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      state == 'BUSY'
                          ? 'Finish this delivery to go offline.'
                          : online
                          ? 'Waiting for jobs from $_shopName'
                          : locked && c.branchError != null
                          ? (c.shopOpen
                                ? 'You need a branch before you can go online.'
                                : 'You can go online once Karryam approves your shop.')
                          : 'Tap GO when you’re ready for deliveries.',
                      style: st.t(13, c: st.muted),
                    ),
                  ],
                ),
              ),
              if (online && state != 'BUSY')
                TextButton(
                  onPressed: locked ? null : availability,
                  child: const Text('Go offline'),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// The job in hand, floating at the bottom of the map.
  Widget _jobPanel(SettingsStyle st, JsonObject current) {
    final mission = jsonObject(current['mission']);
    final stops = (mission['stops'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    final drop = stops.where((x) => x['stop_type'] != 'PICKUP').lastOrNull;
    final fresh = current['stage'] == 'ASSIGNED';
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: _floating(st, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  fresh ? 'New delivery' : 'Current job',
                  style: st.t(13, w: FontWeight.w600, c: st.muted),
                ),
              ),
              if (_active.length > 1)
                GrowTag('${_active.length - 1} more', level: 0),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            riderStage(current['stage']),
            style: st.t(19, w: FontWeight.w700),
          ),
          if (drop != null) ...[
            const SizedBox(height: 4),
            Text(
              '${drop['address'] ?? ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: st.t(14, c: st.muted),
            ),
          ],
          const SizedBox(height: 14),
          SettingsAction('Open job', onPressed: () => openJob(mission)),
        ],
      ),
    );
  }

  /// A centred spot illustration with a title and one line, no box.
  Widget _empty(IconData icon, String title, String message) {
    final st = SettingsStyle(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
      child: Column(
        children: [
          _bigIcon(icon),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: st.t(17, w: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: st.t(14, c: st.muted).copyWith(height: 1.45),
          ),
        ],
      ),
    );
  }

  /// Jobs: what's on now, then what's done.
  List<Widget> jobsTab() => [
    const GrowTitle('Jobs'),
    if (c.missions.isEmpty && c.error == null)
      _empty(
        Icons.delivery_dining_rounded,
        'No jobs yet',
        'When your shop gives you a delivery, it shows here.',
      ),
    if (_active.isNotEmpty)
      SettingsGroup(
        title: 'Active',
        children: [for (final m in _active) jobRow(m)],
      ),
    if (_done.isNotEmpty)
      SettingsGroup(
        title: 'Done',
        children: [for (final m in _done) jobRow(m)],
      ),
  ];

  Future<void> _signOut() async {
    final sure = await confirmSettings(
      context,
      'Sign out of Karryam?',
      'You can sign back in whenever you need to.',
      danger: true,
    );
    if (sure && mounted) await widget.onSignOut!();
  }

  /// Account: the shop, switching, the app's settings and help, signing out.
  List<Widget> accountTab() {
    final st = SettingsStyle(context);
    final appearance = AppearanceScope.maybeOf(context);
    return [
      const GrowTitle('Account'),
      Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () async {
            if (await editMyName(context, widget.runtime) && mounted) {
              setState(() {});
            }
          },
          child: Container(
            margin: const EdgeInsets.only(bottom: 24),
            padding: const EdgeInsets.all(18),
            decoration: st.box(),
            child: Row(
              children: [
                GrowAvatar(widget.runtime.myName ?? 'Rider', size: 52),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.runtime.myName ?? 'Add your name',
                        style: st.t(17, w: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      if (widget.runtime.businessesLoaded)
                        Text(
                          'Rider at $_shopName',
                          style: st.t(14, c: st.muted),
                        )
                      else
                        const SkeletonPulse(
                          child: SkeletonBlock(width: 140, height: 12),
                        ),
                    ],
                  ),
                ),
                Icon(Icons.edit_outlined, size: 20, color: st.muted),
              ],
            ),
          ),
        ),
      ),
      AccountGroup(
        title: 'Business',
        rows: [
          if (widget.runtime.businesses.length > 1)
            AccountRow(
              Icons.swap_horiz_rounded,
              'Switch business',
              subtitle:
                  'You work with ${widget.runtime.businesses.length} businesses',
              onTap: () => showBusinessSwitcher(context, widget.runtime),
            ),
          AccountRow(
            Icons.exit_to_app_rounded,
            'Leave this business',
            subtitle: 'Stop working as $_shopName\u2019s rider',
            onTap: () => leaveBusiness(context, widget.runtime),
          ),
        ],
      ),
      AccountGroup(
        title: 'App',
        rows: [
          if (appearance != null)
            AccountRow(
              Icons.contrast_rounded,
              'Appearance',
              trailing: switch (appearance.mode.name) {
                'dark' => 'Dark',
                'light' => 'Light',
                _ => 'System',
              },
              onTap: () => showAppearance(context),
            ),
          if (VendorLinks.support.isNotEmpty)
            AccountRow(
              Icons.support_agent_rounded,
              'Help & support',
              onTap: () => VendorLinks.open(VendorLinks.support),
            ),
          if (VendorLinks.terms.isNotEmpty)
            AccountRow(
              Icons.description_outlined,
              'Terms of service',
              onTap: () => VendorLinks.open(VendorLinks.terms),
            ),
          if (VendorLinks.privacy.isNotEmpty)
            AccountRow(
              Icons.privacy_tip_outlined,
              'Privacy policy',
              onTap: () => VendorLinks.open(VendorLinks.privacy),
            ),
        ],
      ),
      AccountGroup(
        rows: [
          AccountRow(
            Icons.logout_rounded,
            'Sign out',
            danger: true,
            chevron: false,
            onTap: _signOut,
          ),
        ],
      ),
      SettingsAction(
        'Delete account',
        danger: true,
        onPressed: () => requestAccountDeletion(context, widget.runtime),
      ),
      const SizedBox(height: 20),
      const AppVersionLine(),
    ];
  }

  List<Widget> availabilityCard() {
    final st = SettingsStyle(context);
    final state = c.availability?['state'];
    final on = state == 'AVAILABLE' || state == 'BUSY';
    final locked =
        c.busy ||
        c.loading ||
        c.attempt.blocked ||
        c.branchError != null && c.attempt.pending == null ||
        c.attempt.pending == null &&
            (state == 'BUSY' ||
                c.availability?['current_vendor_mission_id']
                        ?.toString()
                        .isNotEmpty ==
                    true);
    return [
      Container(
        margin: const EdgeInsets.only(bottom: 24),
        padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
        decoration: on
            ? BoxDecoration(
                color: st.tint,
                borderRadius: BorderRadius.circular(22),
              )
            : st.box(),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state == 'BUSY'
                        ? 'You’re on a job'
                        : on
                        ? 'You’re available'
                        : 'You’re offline',
                    style: st.t(17, w: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    state == 'BUSY'
                        ? 'Finish this delivery to go offline.'
                        : on
                        ? 'You can get new deliveries.'
                        : 'Turn on when you can take deliveries.',
                    style: st.t(14, c: on ? st.ink : st.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch.adaptive(
              value: on,
              onChanged: locked ? null : (_) => availability(),
            ),
          ],
        ),
      ),
      if (c.branchError != null) GrowNotice(c.branchError!),
      if (c.attempt.pending != null)
        GrowNotice(
          'Your last change hasn’t been confirmed yet.',
          tone: GrowTone.attention,
          action: locked ? null : 'Try again',
          onAction: availability,
        ),
    ];
  }

  List<Widget> listPage() {
    return [
      const GrowTitle(
        'My delivery jobs',
        subtitle: 'Deliveries your shop has given you.',
      ),
      ...availabilityCard(),
      if (c.missions.isEmpty && c.error == null)
        const GrowEmpty(
          icon: Icons.delivery_dining_outlined,
          title: 'No jobs right now',
          message: 'When your shop gives you a delivery, it shows here.',
        )
      else if (c.missions.isNotEmpty)
        SettingsGroup(
          title: 'Your jobs',
          children: [for (final value in c.missions) jobRow(value)],
        ),
    ];
  }

  List<Widget> jobPage(JsonObject value) {
    final mission = jsonObject(value['mission']);
    final stage = value['stage'];
    final stops = (mission['stops'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    final done = stage == 'COMPLETED' || stage == 'RETURNED';
    return [
      GrowTitle(
        riderStage(stage),
        subtitle: done ? 'This job is finished.' : 'Follow the steps below.',
        trailing: done ? const GrowTag('Done', level: 0) : null,
      ),
      // The code is what the rider needs most right now: above the map.
      if (c.pickupCode != null || c.pickupCodeError != null)
        code(
          'Your pickup code',
          c.pickupCode,
          c.pickupCodeError,
          'Show this to the shop staff before they hand you the order.',
        ),
      if (c.returnCode != null || c.returnCodeError != null)
        code(
          'Your return code',
          c.returnCode,
          c.returnCodeError,
          'Use this to confirm the return when you’re back at the shop.',
        ),
      if (!done) RiderMap(stops: stops, height: 240),
      if (stops.isNotEmpty)
        SettingsGroup(
          title: 'Route',
          children: [
            for (final (i, stop) in stops.indexed)
              SettingsRow(
                switch ('${stop['stop_type']}') {
                  'PICKUP' => 'Pick up',
                  'DROPOFF' || 'DELIVERY' || 'RECEIVER' => 'Deliver to',
                  'RETURN' => 'Return to',
                  _ => 'Stop ${i + 1}',
                },
                subtitle: '${stop['address'] ?? 'No address given'}',
                trailingWidget: done
                    ? null
                    : TextButton.icon(
                        onPressed: () => openDirections(context, stop),
                        icon: const Icon(Icons.near_me_rounded, size: 18),
                        label: const Text('Directions'),
                      ),
              ),
          ],
        ),
      if (value['receiver_unavailable_reason'] != null)
        GrowNotice(
          '${value['receiver_unavailable_reason']}',
          title: 'Customer wasn’t there',
          tone: GrowTone.attention,
        ),
      if (_shopPhone case final phone? when !done)
        SettingsGroup(
          children: [
            SettingsRow(
              'Call the shop',
              subtitle: phone,
              icon: Icons.call_rounded,
              onTap: () => launchUrl(Uri(scheme: 'tel', path: phone)),
            ),
          ],
        ),
      if (!done)
        SettingsGroup(
          children: [
            SettingsRow(
              'Report a problem',
              subtitle: 'Tell the shop straight away',
              icon: Icons.report_problem_outlined,
              onTap: () => _reportProblem(
                mission['vendor_mission_id']?.toString() ?? widget.id!,
              ),
            ),
          ],
        ),
      if (widget.runtime.riderChat case final hub?)
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: RiderChatContacts(
            hub: hub,
            missionId: mission['vendor_mission_id']?.toString() ?? widget.id!,
          ),
        ),
      if (c.attempt.pending != null)
        GrowNotice(
          'Your last step hasn’t been confirmed yet.',
          tone: GrowTone.attention,
          action: c.busy || c.loading || c.attempt.blocked ? null : 'Try again',
          onAction: () => action(
            jsonObject(c.attempt.pending!['params'])['action'] as String,
          ),
        ),
      if (c.attempt.blocked)
        GrowNotice(c.attempt.error ?? 'Close this page and open it again.'),
    ];
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      if (_shell && _tab == 0) return homeScreen();
      final steps = widget.id == null || c.attempt.pending != null
          ? const <String>[]
          : c.actions;
      return PopScope(
        canPop: !c.busy,
        child: GrowPage(
          onRefresh: c.load,
          actions: [
            // The rider app keeps chat on Home only; this is for staff who
            // open their delivery jobs from the shop app's More screen.
            if (widget.id == null &&
                !_shell &&
                widget.runtime.riderChat != null)
              ListenableBuilder(
                listenable: widget.runtime.riderChat!,
                builder: (_, _) => widget.runtime.riderChat!.inbox == null
                    ? const SizedBox.shrink()
                    : ChatHeaderButton(hub: widget.runtime.riderChat!),
              ),
          ],
          bottomBar: _shell
              ? RiderTabBar(
                  selected: _tab,
                  onTap: (i) => setState(() => _tab = i),
                )
              : null,
          bottom: _shell || steps.isEmpty
              ? null
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (i, a) in steps.indexed) ...[
                      if (i > 0) const SizedBox(height: 10),
                      SettingsAction(
                        riderActionLabel(a),
                        busy: c.busy && i == 0,
                        secondary:
                            a == 'receiver-unavailable' || a == 'start-return',
                        onPressed: c.busy ? null : () => action(a),
                      ),
                    ],
                  ],
                ),
          children: [
            if (!c.loadedOnce ||
                c.loading && c.record == null && c.missions.isEmpty)
              const PremiumSkeleton(detail: true)
            else ...[
              if (c.error != null)
                GrowNotice(
                  c.error!,
                  tone: GrowTone.danger,
                  action: c.busy || c.loading ? null : 'Try again',
                  onAction: c.load,
                ),
              if (_shell)
                ...switch (_tab) {
                  1 => jobsTab(),
                  _ => accountTab(),
                }
              else if (widget.id == null)
                ...listPage()
              else if (c.record != null)
                ...jobPage(c.record!),
            ],
          ],
        ),
      );
    },
  );
}

/// What went wrong on a delivery, with an optional note. Returns the message
/// for the shop, or null when closed.
class _ProblemSheet extends StatefulWidget {
  const _ProblemSheet();
  @override
  State<_ProblemSheet> createState() => _ProblemSheetState();
}

class _ProblemSheetState extends State<_ProblemSheet> {
  static const _reasons = [
    'I can\u2019t find the address',
    'The customer isn\u2019t answering',
    'Problem with my bike',
    'The order is damaged or spilled',
    'Something else',
  ];
  String? _reason;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final other = _reason == 'Something else';
    final note = _note.text.trim();
    final ready = _reason != null && (!other || note.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsHeading(
          'What\u2019s wrong?',
          subtitle: 'We\u2019ll send it to the shop in your chat right away.',
        ),
        SettingsGroup(
          children: [
            for (final r in _reasons)
              SettingsRow(
                r,
                oneLine: true,
                trailingWidget: SettingsTick(_reason == r),
                onTap: () => setState(() => _reason = r),
              ),
          ],
        ),
        TextField(
          controller: _note,
          maxLength: 300,
          maxLines: 2,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: other
                ? 'Tell the shop what happened'
                : 'Add a note (optional)',
          ),
        ),
        const SizedBox(height: 16),
        SettingsAction(
          'Send to the shop',
          onPressed: !ready
              ? null
              : () => Navigator.pop(
                  context,
                  other
                      ? 'Problem: $note'
                      : note.isEmpty
                      ? 'Problem: $_reason.'
                      : 'Problem: $_reason. $note',
                ),
        ),
      ],
    );
  }
}
