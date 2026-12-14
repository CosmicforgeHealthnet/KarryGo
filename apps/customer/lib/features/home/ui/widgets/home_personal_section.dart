import '../../../../shared/design/customer_colors.dart';
import 'package:flutter/material.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../auth/data/customer_auth_api.dart';
import '../../../auth/models/customer_auth_models.dart';
import '../../../wallet/data/wallet_api.dart';
import '../../../wallet/models/wallet_models.dart';

class HomePersonalSection extends StatefulWidget {
  const HomePersonalSection({
    super.key,
    required this.authApi,
    required this.walletApi,
    required this.token,
    this.places,
    this.onPlaces,
    this.onPlaceSelected,
    this.onWallet,
    this.showPlaces = true,
    this.showWallet = true,
  });
  final CustomerAuthApi authApi;
  final WalletApi walletApi;
  final String token;
  final bool showPlaces, showWallet;

  /// Saved places already being fetched by the home tab; fetched here when
  /// absent.
  final Future<List<SavedLocation>>? places;
  final VoidCallback? onPlaces, onWallet;
  final ValueChanged<SavedLocation>? onPlaceSelected;
  @override
  State<HomePersonalSection> createState() => _HomePersonalSectionState();
}

class _HomePersonalSectionState extends State<HomePersonalSection> {
  late Future<List<SavedLocation>> _places;
  Future<WalletSummary>? _wallet;
  bool _balanceVisible = true;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant HomePersonalSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.token != oldWidget.token) {
      _load();
    } else if (widget.places != oldWidget.places) {
      _load();
    }
  }

  void _load() {
    _places =
        widget.places ??
        widget.authApi.getSavedLocations(accessToken: widget.token);
    if (widget.showWallet)
      _wallet = widget.walletApi.getWallet(accessToken: widget.token);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.showPlaces) ...[
        Row(
          children: [
            Expanded(
              child: Text(
                'Saved Places',
                style: TextStyle(
                  color: customerColor(
                    context,
                    Color(0xFF092339),
                    role: CustomerColorRole.foreground,
                  ),
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.5,
                ),
              ),
            ),
            TextButton(
              onPressed: widget.onPlaces,
              child: Text(
                'Manage',
                style: TextStyle(
                  color: customerColor(
                    context,
                    Color(0xFF007C70),
                    role: CustomerColorRole.foreground,
                  ),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        FutureBuilder<List<SavedLocation>>(
          future: _places,
          builder: (context, snapshot) {
            final places = snapshot.data ?? [];
            if (snapshot.hasError) {
              return _retry(
                'Your saved places could not load.',
                () => setState(
                  () => _places = widget.authApi.getSavedLocations(
                    accessToken: widget.token,
                  ),
                ),
              );
            }
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const LinearProgressIndicator(minHeight: 2);
            }
            if (places.isEmpty) {
              return Column(
                children: [
                  _place('Add home', 'Save your home address.'),
                  const SizedBox(height: 8),
                  _place('Add work', 'Save your work address.'),
                ],
              );
            }
            return Column(
              children: [
                for (var i = 0; i < places.length.clamp(0, 2); i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 9),
                    child: _place(
                      places[i].title,
                      places[i].address,
                      onTap: widget.onPlaceSelected == null
                          ? widget.onPlaces
                          : () => widget.onPlaceSelected!(places[i]),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 24),
      ],
      if (widget.showWallet)
        FutureBuilder<WalletSummary>(
          future: _wallet,
          builder: (context, snapshot) => snapshot.hasError
              ? _retry(
                  'Your wallet balance could not load.',
                  () => setState(
                    () => _wallet = widget.walletApi.getWallet(
                      accessToken: widget.token,
                    ),
                  ),
                )
              : _walletCard(snapshot),
        ),
    ],
  );

  Widget _walletCard(AsyncSnapshot<WalletSummary> snapshot) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: widget.onWallet,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: .45),
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact =
                  constraints.maxWidth < 300 ||
                  MediaQuery.textScalerOf(context).scale(14) > 18;
              final amount = Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Your Wallet Balance',
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 3),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _balanceVisible
                            ? snapshot.data?.formattedBalance ?? 'Loading...'
                            : '\u2022\u2022\u2022\u2022\u2022\u2022',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.6,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              );
              final eye = IconButton(
                tooltip: _balanceVisible ? 'Hide balance' : 'Show balance',
                visualDensity: VisualDensity.compact,
                onPressed: () =>
                    setState(() => _balanceVisible = !_balanceVisible),
                icon: Icon(
                  _balanceVisible
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 20,
                  color: colors.onSurface,
                ),
              );
              final topUp = FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: colors.primary,
                  foregroundColor: colors.onPrimary,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: widget.onWallet,
                icon: const Icon(Icons.add, size: 17),
                label: const Text('Top Up'),
              );
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      CustomerIcon(
                        CustomerSymbol.wallet,
                        size: 28,
                        color: colors.primary,
                        accent: colors.primary,
                      ),
                      const SizedBox(width: 10),
                      amount,
                      eye,
                      if (!compact) ...[const SizedBox(width: 4), topUp],
                    ],
                  ),
                  if (compact)
                    Align(alignment: Alignment.centerRight, child: topUp),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _place(String title, String address, {VoidCallback? onTap}) =>
      Material(
        color: customerColor(
          context,
          Colors.white,
          role: CustomerColorRole.surface,
        ),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap ?? widget.onPlaces,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Row(
              children: [
                Icon(
                  title.toLowerCase().contains('home')
                      ? Icons.home_outlined
                      : title.toLowerCase().contains('work')
                      ? Icons.work_outline_rounded
                      : Icons.location_on_outlined,
                  size: 28,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: customerColor(
                            context,
                            Color(0xFF092339),
                            role: CustomerColorRole.foreground,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: customerColor(
                            context,
                            Color(0xFF677784),
                            role: CustomerColorRole.foreground,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 23,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ],
            ),
          ),
        ),
      );
  Widget _retry(String message, VoidCallback retry) => Row(
    children: [
      Expanded(
        child: Text(
          message,
          style: TextStyle(
            fontSize: 12,
            color: customerColor(
              context,
              Color(0xFF677784),
              role: CustomerColorRole.foreground,
            ),
          ),
        ),
      ),
      TextButton(onPressed: retry, child: const Text('Retry')),
    ],
  );
}
