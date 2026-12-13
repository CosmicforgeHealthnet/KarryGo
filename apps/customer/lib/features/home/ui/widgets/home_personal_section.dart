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
  });
  final CustomerAuthApi authApi;
  final WalletApi walletApi;
  final String token;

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
  late Future<WalletSummary> _wallet;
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
    _wallet = widget.walletApi.getWallet(accessToken: widget.token);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              'Saved places',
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
            return Column(children: [
              _place('Add home', 'Save your home address.'),
              const SizedBox(height: 8),
              _place('Add work', 'Save your work address.'),
            ]);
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
      const Text('Wallet', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      FutureBuilder<WalletSummary>(
        future: _wallet,
        builder: (context, snapshot) => snapshot.hasError ? _retry('Your wallet balance could not load.', () => setState(() => _wallet = widget.walletApi.getWallet(accessToken: widget.token))) : Material(
          color: customerColor(
            context,
            const Color(0xFFE5F2EC),
            role: CustomerColorRole.brandSurface,
          ),
          borderRadius: BorderRadius.circular(21),
          child: InkWell(
            onTap: widget.onWallet,
            borderRadius: BorderRadius.circular(21),
            child: Padding(
              padding: const EdgeInsets.all(19),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: customerColor(
                        context,
                        Colors.white.withValues(alpha: .7),
                        role: CustomerColorRole.surface,
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const CustomerIcon(CustomerSymbol.wallet, size: 25),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Available balance',
                          style: TextStyle(
                            color: customerColor(
                              context,
                              Color(0xFF49665D),
                              role: CustomerColorRole.foreground,
                            ),
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          snapshot.data?.formattedBalance ??
                              (snapshot.hasError
                                  ? 'View wallet'
                                  : 'Loading balance...'),
                          style: TextStyle(
                            color: customerColor(
                              context,
                              Color(0xFF092339),
                              role: CustomerColorRole.foreground,
                            ),
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(onPressed: widget.onWallet, child: const Text('Top up')),
                ],
              ),
            ),
          ),
        ),
      ),
    ],
  );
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
                CustomerIcon(
                  title.toLowerCase() == 'home'
                      ? CustomerSymbol.home
                      : CustomerSymbol.pin,
                  size: 23,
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
                CustomerIcon(
                  CustomerSymbol.arrow,
                  size: 17,
                  color: customerColor(
                    context,
                    Color(0xFF677784),
                    role: CustomerColorRole.foreground,
                  ),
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
