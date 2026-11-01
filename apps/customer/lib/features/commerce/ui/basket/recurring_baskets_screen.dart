import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:flutter/material.dart';

import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../../shared/widgets/figma_customer_widgets.dart';
import '../../models/basket.dart';
import '../../models/storefront.dart';
import '../../state/commerce_controller.dart';
import '../commerce_scope.dart';
import '../widgets/commerce_widgets.dart';

/// Saved shop baskets that vendor-service re-shops on a schedule.
class RecurringBasketsScreen extends StatefulWidget {
  const RecurringBasketsScreen({super.key, required this.scope});

  final CommerceScope scope;

  @override
  State<RecurringBasketsScreen> createState() => _RecurringBasketsScreenState();
}

class _RecurringBasketsScreenState extends State<RecurringBasketsScreen> {
  CommerceController get _controller => widget.scope.controller;

  List<RecurringBasket>? _baskets;
  String? _error;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = _controller.accessToken();
    if (token == null) return;
    try {
      final baskets = await _controller.api.listRecurringBaskets(
        accessToken: token,
      );
      if (mounted) setState(() => (_baskets = baskets, _error = null));
    } catch (error) {
      if (mounted) {
        setState(() => _error = CommerceController.errorMessage(error));
      }
    }
  }

  Future<void> _run(
    String id,
    Future<void> Function(String token) action,
  ) async {
    final token = _controller.accessToken();
    if (token == null || _busy.contains(id)) return;
    setState(() => _busy.add(id));
    try {
      await action(token);
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() => _error = CommerceController.errorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _create() async {
    final cart = _controller.cart(CommerceDomain.shop);
    final address = cart?.deliveryAddress;
    if (cart == null || cart.isEmpty || address == null) {
      await showJourneyResponse(
        context,
        title: 'Start from your basket',
        message:
            'Add items and a delivery address to your shop basket, then save it as a repeat order.',
        error: true,
      );
      return;
    }
    final draft = await showModalBottomSheet<RecurringBasketDraft>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: customerColor(
        context,
        Colors.white,
        role: CustomerColorRole.surface,
      ),
      builder: (_) => _CreateSheet(
        requirements: [
          for (final item in cart.items) BasketRequirement.fromCartItem(item),
        ],
        addressRef: address.sourceAddressRef,
      ),
    );
    if (draft == null) return;
    await _run('new', (token) async {
      await _controller.api.createRecurringBasket(
        accessToken: token,
        draft: draft,
      );
    });
  }

  Future<void> _generate(RecurringBasket basket) =>
      _run(basket.id, (token) async {
        final occurrence = await _controller.api.generateRecurringBasket(
          accessToken: token,
          templateId: basket.id,
        );
        if (!mounted) return;
        await showJourneyResponse(
          context,
          title: occurrence.stateLabel,
          message: occurrence.optimizedTotalMinor > 0
              ? 'This run costs about ${money(occurrence.optimizedTotalMinor)}.'
              : (occurrence.reason.isNotEmpty
                    ? occurrence.reason
                    : 'Check its history for details.'),
          error: occurrence.state == 'UNFULFILLABLE',
        );
      });

  @override
  Widget build(BuildContext context) {
    final baskets = _baskets;
    return Scaffold(
      backgroundColor: customerColor(
        context,
        CustomerFigmaColors.surface,
        role: CustomerColorRole.surface,
      ),
      appBar: commerceAppBar(context, 'Repeat orders'),
      body: baskets == null
          ? (_error != null
                ? CommerceMessage(
                    icon: Icons.error_outline,
                    title: 'Could not load repeat orders',
                    body: _error,
                    actionLabel: 'Try again',
                    onAction: _load,
                  )
                : const CommerceMessage.loading())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                children: [
                  Text(
                    'We re-shop these on schedule and ask before buying.',
                    style: customerTextStyle(context, journeyBody),
                  ),
                  if (_error != null) InlineError(_error!),
                  if (baskets.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 40),
                      child: CommerceMessage(
                        icon: Icons.event_repeat,
                        title: 'No repeat orders yet',
                        body: 'Save your current shop basket to repeat it.',
                      ),
                    ),
                  for (final basket in baskets)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _BasketCard(
                        basket: basket,
                        busy: _busy.contains(basket.id),
                        onToggle: (enabled) => _run(
                          basket.id,
                          (token) => _controller.api.setRecurringBasketEnabled(
                            accessToken: token,
                            basket: basket,
                            enabled: enabled,
                          ),
                        ),
                        onGenerate: () => _generate(basket),
                        onHistory: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => _OccurrencesScreen(
                              controller: _controller,
                              basket: basket,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FigmaPrimaryButton(
            label: 'Save current basket',
            isLoading: _busy.contains('new'),
            onPressed: _busy.contains('new') ? null : _create,
          ),
        ),
      ),
    );
  }
}

class _BasketCard extends StatelessWidget {
  const _BasketCard({
    required this.basket,
    required this.busy,
    required this.onToggle,
    required this.onGenerate,
    required this.onHistory,
  });

  final RecurringBasket basket;
  final bool busy;
  final ValueChanged<bool> onToggle;
  final VoidCallback onGenerate;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    return CommerceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  basket.name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 17,
                  ),
                ),
              ),
              Switch(value: basket.enabled, onChanged: busy ? null : onToggle),
            ],
          ),
          Text(
            '${basket.cadence.label} · ${basket.itemCount} item'
            '${basket.itemCount == 1 ? '' : 's'}',
            style: customerTextStyle(context, journeyBody),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FigmaSecondaryButton(
                  label: 'History',
                  onPressed: onHistory,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FigmaPrimaryButton(
                  label: 'Shop it now',
                  isLoading: busy,
                  onPressed: busy || !basket.enabled ? null : onGenerate,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CreateSheet extends StatefulWidget {
  const _CreateSheet({required this.requirements, required this.addressRef});

  final List<BasketRequirement> requirements;
  final String addressRef;

  @override
  State<_CreateSheet> createState() => _CreateSheetState();
}

class _CreateSheetState extends State<_CreateSheet> {
  final _name = TextEditingController(text: 'My weekly basket');
  var _cadence = BasketCadence.weekly;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    // The server requires an IANA zone; use the phone's, falling back to
    // Lagos where the platform operates if the device cannot say.
    var timezone = 'Africa/Lagos';
    try {
      final zone = (await FlutterTimezone.getLocalTimezone()).identifier;
      if (zone.contains('/')) timezone = zone;
    } catch (_) {}
    if (!mounted) return;
    Navigator.pop(
      context,
      RecurringBasketDraft(
        name: name,
        currency: 'NGN',
        addressRef: widget.addressRef,
        requirements: widget.requirements,
        cadence: _cadence,
        timezone: timezone,
        weekday: DateTime.now().weekday % 7,
        dayOfMonth: DateTime.now().day.clamp(1, 28),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Repeat this basket',
              style: customerTextStyle(context, journeyTitle),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 8),
            ChoiceList<BasketCadence>(
              options: BasketCadence.values,
              selected: _cadence,
              onChanged: (value) => setState(() => _cadence = value),
              title: (option) => option.label,
            ),
            const SizedBox(height: 8),
            FigmaPrimaryButton(label: 'Save', onPressed: _save),
          ],
        ),
      ),
    );
  }
}

class _OccurrencesScreen extends StatelessWidget {
  const _OccurrencesScreen({required this.controller, required this.basket});

  final CommerceController controller;
  final RecurringBasket basket;

  Future<List<BasketOccurrence>> _load() async {
    final token = controller.accessToken();
    if (token == null) return const [];
    return controller.api.listBasketOccurrences(
      accessToken: token,
      templateId: basket.id,
    );
  }

  Future<void> _addToBasket(
    BuildContext context,
    BasketOccurrence occurrence,
  ) async {
    final confirm = await showJourneyConfirm(
      context,
      title: 'Add this run to your basket?',
      message: 'Your shop basket will be replaced with these items.',
      action: 'Add to basket',
    );
    if (!confirm) return;
    final ok = await controller.acceptBasket(occurrence.proposalId);
    if (!context.mounted) return;
    await showJourneyResponse(
      context,
      title: ok ? 'Added to your basket' : 'Could not add these items',
      message: ok
          ? 'Review your shop basket and check out when ready.'
          : controller.cartError ?? 'Please try again.',
      error: !ok,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: customerColor(
        context,
        CustomerFigmaColors.surface,
        role: CustomerColorRole.surface,
      ),
      appBar: commerceAppBar(context, basket.name),
      body: FutureBuilder<List<BasketOccurrence>>(
        future: _load(),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const CommerceMessage.loading();
          }
          if (snapshot.hasError) {
            return CommerceMessage(
              icon: Icons.error_outline,
              title: 'Could not load history',
              body: CommerceController.errorMessage(snapshot.error!),
            );
          }
          final occurrences = snapshot.data!;
          if (occurrences.isEmpty) {
            return const CommerceMessage(
              icon: Icons.history,
              title: 'Nothing yet',
              body: 'Runs of this basket will appear here.',
            );
          }
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              for (final occurrence in occurrences)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: CommerceCard(
                    onTap: occurrence.needsApproval
                        ? () => _addToBasket(context, occurrence)
                        : null,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            occurrence.occurrenceAt == null
                                ? 'Run'
                                : MaterialLocalizations.of(
                                    context,
                                  ).formatMediumDate(occurrence.occurrenceAt!),
                          ),
                        ),
                        if (occurrence.optimizedTotalMinor > 0)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Text(money(occurrence.optimizedTotalMinor)),
                          ),
                        StatusPill(
                          occurrence.stateLabel,
                          tone: occurrence.needsApproval
                              ? PillTone.warning
                              : occurrence.state == 'UNFULFILLABLE'
                              ? PillTone.bad
                              : PillTone.good,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
