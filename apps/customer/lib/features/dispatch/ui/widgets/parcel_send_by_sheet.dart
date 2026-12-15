import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../../shared/design/customer_colors.dart';
import '../../../../shared/design/customer_icons.dart';
import '../../../../shared/design/customer_journey.dart';
import '../../../wallet/models/wallet_models.dart';
import '../../models/dispatch_models.dart';

/// Asks how to send the parcel: by bike, or by car in a Taxi class. Prices
/// come from the server and the best fit is preselected. Returns the choice,
/// or null when the sheet is dismissed.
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
    // At most 85% of the screen; the list scrolls and the button stays put.
    final maxHeight = MediaQuery.sizeOf(context).height * .85;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: FutureBuilder<ParcelOptions>(
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const _Loading();
              }
              if (snap.hasError) {
                final e = snap.error;
                return _Failure(
                  message: e is ApiException && e.message.isNotEmpty
                      ? e.message
                      : 'We could not load prices. Check your connection and try again.',
                  onRetry: _retry,
                );
              }
              return _options(context, snap.data!);
            },
          ),
        ),
      ),
    );
  }

  Widget _options(BuildContext context, ParcelOptions data) {
    final selected =
        _selected ?? (data.recommended >= 0 ? data.recommended : null);
    final choice = selected == null ? null : data.options[selected];
    final nothingFree = !data.options.any((o) => o.canChoose);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const JourneyHeading(
          'How should we send it?',
          caption: 'We picked the best fit for your parcel. You can change it.',
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              if (nothingFree)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: JourneyNotice(
                    'No riders or drivers are free near your pickup right now. Try again in a few minutes.',
                    tone: JourneyTone.warning,
                  ),
                ),
              for (var i = 0; i < data.options.length; i++)
                _OptionRow(
                  option: data.options[i],
                  selected: i == selected,
                  best: i == data.recommended,
                  onTap: () => setState(() => _selected = i),
                ),
              if (data.carError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: JourneyNotice(data.carError),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (nothingFree)
          OutlinedButton(
            onPressed: _retry,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            child: const Text('Check again'),
          )
        else
          JourneyButton(
            label: choice == null
                ? 'Choose an option'
                : choice.isBike
                ? 'Continue with bike'
                : 'Continue with ${choice.label}',
            onPressed: choice != null && choice.canChoose
                ? () => Navigator.of(context).pop(choice)
                : null,
          ),
      ],
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.option,
    required this.selected,
    required this.best,
    required this.onTap,
  });

  final ParcelOption option;
  final bool selected, best;
  final VoidCallback onTap;

  String get _detail {
    if (!option.fits) return option.reason;
    if (!option.available) return 'None free nearby right now';
    if (option.isBike) {
      return option.eta.isEmpty
          ? 'Motorbike rider'
          : 'Arrives in ${option.eta}';
    }
    return option.durationMin > 0
        ? 'Car · ${option.durationMin} min trip'
        : 'Car';
  }

  @override
  Widget build(BuildContext context) {
    final enabled = option.canChoose;
    final price = option.fits
        ? Text(
            formatKobo(option.fareKobo),
            style: customerTextStyle(
              context,
              journeyTitle,
            ).copyWith(fontSize: 16, fontWeight: FontWeight.w700),
          )
        : const SizedBox.shrink();
    return Semantics(
      enabled: enabled,
      child: Opacity(
        opacity: enabled ? 1 : .55,
        child: IgnorePointer(
          ignoring: !enabled,
          child: JourneyChoice(
            title: option.isBike ? 'Bike' : option.label,
            subtitle: best && enabled ? 'Best fit · $_detail' : _detail,
            symbol: option.isBike ? CustomerSymbol.bike : CustomerSymbol.car,
            selected: selected && enabled,
            onTap: onTap,
            trailing: price,
          ),
        ),
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 64),
    child: Center(
      child: Semantics(
        label: 'Loading prices',
        child: const CircularProgressIndicator(),
      ),
    ),
  );
}

class _Failure extends StatelessWidget {
  const _Failure({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        JourneyNotice(message, tone: JourneyTone.error),
        const SizedBox(height: 16),
        JourneyButton(label: 'Try again', onPressed: onRetry),
      ],
    ),
  );
}
