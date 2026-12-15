import 'package:flutter/material.dart';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import '../../../wallet/models/wallet_models.dart';
import '../../models/dispatch_models.dart';

/// Asks how to send the parcel: by bike, or by car in a Taxi class. Prices
/// come from the server; the best fit is preselected. Returns the choice, or
/// null when the sheet is dismissed.
Future<ParcelOption?> showParcelSendBySheet(
  BuildContext context,
  Future<ParcelOptions> Function() load,
) => showModalBottomSheet<ParcelOption>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _SendBySheet(load: load),
);

class _SendBySheet extends StatefulWidget {
  const _SendBySheet({required this.load});
  final Future<ParcelOptions> Function() load;

  @override
  State<_SendBySheet> createState() => _SendBySheetState();
}

class _SendBySheetState extends State<_SendBySheet> {
  late Future<ParcelOptions> _future = widget.load();
  int? _selected;

  void _retry() => setState(() {
    _selected = null;
    _future = widget.load();
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: FutureBuilder<ParcelOptions>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 220,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snap.hasError) {
              final e = snap.error;
              return _Message(
                text: e is ApiException
                    ? e.message
                    : 'Could not load prices. Check your connection.',
                onRetry: _retry,
              );
            }
            final data = snap.data!;
            if (data.options.isEmpty) {
              return _Message(
                text: 'No way to send this parcel right now.',
                onRetry: _retry,
              );
            }
            final selected =
                _selected ?? (data.recommended >= 0 ? data.recommended : null);
            final choice = selected == null ? null : data.options[selected];
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Send by', style: theme.textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(
                  'Pick a bike or a car. We suggest the best fit for your parcel.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (var i = 0; i < data.options.length; i++)
                        _OptionTile(
                          option: data.options[i],
                          selected: i == selected,
                          best: i == data.recommended,
                          onTap: data.options[i].canChoose
                              ? () => setState(() => _selected = i)
                              : null,
                        ),
                      if (!data.options.any((o) => o.canChoose))
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'No riders or drivers are free near your pickup right now. Try again in a few minutes.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ),
                      if (data.carError.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            data.carError,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: choice != null && choice.canChoose
                      ? () => Navigator.of(context).pop(choice)
                      : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: Text(
                    choice == null
                        ? 'Continue'
                        : 'Continue with ${choice.isBike ? 'bike' : choice.label}',
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.option,
    required this.selected,
    required this.best,
    required this.onTap,
  });

  final ParcelOption option;
  final bool selected, best;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = onTap != null;
    final detail = !option.fits
        ? option.reason
        : !option.available
        ? 'None nearby right now'
        : option.isBike
        ? (option.eta.isEmpty ? 'Motorbike rider' : 'About ${option.eta}')
        : option.durationMin > 0
        ? 'Car · about ${option.durationMin} min'
        : 'Car';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Opacity(
        opacity: enabled ? 1 : .5,
        child: Material(
          color: selected
              ? scheme.primary.withValues(alpha: .08)
              : scheme.surface,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: selected ? scheme.primary : scheme.outlineVariant,
                  width: selected ? 1.8 : 1,
                ),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: scheme.primary.withValues(alpha: .10),
                    child: Icon(
                      option.isBike
                          ? Icons.two_wheeler_rounded
                          : Icons.directions_car_rounded,
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                option.isBike ? 'Bike' : option.label,
                                style: theme.textTheme.titleMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (best && enabled) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primary,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  'Best fit',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: scheme.onPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          detail,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (option.fits)
                    Text(
                      formatKobo(option.fareKobo),
                      style: theme.textTheme.titleMedium,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, required this.onRetry});
  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 220,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(text, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    ),
  );
}
