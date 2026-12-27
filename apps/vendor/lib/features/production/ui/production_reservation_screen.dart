import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/network/vendor_command.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../orders/ui/order_feedback_dialog.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/production_operations_controller.dart';
import 'production_capacity_controls_screen.dart' show productionCapabilities;
import 'production_form_screen.dart';

class ProductionReservationScreen extends StatefulWidget {
  const ProductionReservationScreen({
    super.key,
    required this.runtime,
    this.pool,
    this.reservationId,
  });
  final VendorRuntime runtime;
  final JsonObject? pool;
  final String? reservationId;
  @override
  State<ProductionReservationScreen> createState() =>
      _ProductionReservationScreenState();
}

class _ProductionReservationScreenState
    extends State<ProductionReservationScreen> {
  String? id;
  late final c = ProductionOperationsController(
    widget.runtime,
    widget.reservationId == null
        ? '$productionBase/pools'
        : '$productionBase/reservations/{reservationId}',
    parameters: {
      if (widget.reservationId != null) 'reservationId': widget.reservationId!,
    },
  );
  JsonObject? reservation;
  bool reading = false, preparing = false;
  String? action;
  String get bookmarksKey => '${c.recoveryKey}.reservation-references';
  List<String> bookmarks = [];

  /// Kitchen limit names, so bookings never show raw ids.
  Map<String, String> poolNames = {};
  @override
  void initState() {
    super.initState();
    id = widget.reservationId;
    c.addListener(changed);
    load();
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    c.removeListener(changed);
    c.dispose();
    super.dispose();
  }

  Future<void> remember(String ref) async {
    try {
      final raw = await c.storage.read(bookmarksKey);
      final old = raw == null ? <String>[] : List<String>.from(jsonDecode(raw));
      final next = [ref, ...old.where((r) => r != ref)].take(30).toList();
      await c.storage.write(bookmarksKey, jsonEncode(next));
      if (mounted) setState(() => bookmarks = next);
    } catch (_) {}
  }

  Future<void> load() async {
    await c.load();
    if (!mounted) return;
    try {
      poolNames = {
        for (final p in c.collection(await c.fetch('$productionBase/pools')))
          '${p['id']}': '${p['name']}',
      };
    } catch (_) {}
    if (!mounted) return;
    try {
      final raw = await c.storage.read(bookmarksKey);
      bookmarks = raw == null ? [] : List<String>.from(jsonDecode(raw));
    } catch (_) {
      bookmarks = [];
    }
    if (id != null && !c.stale) await readReservation(id!);
    if (mounted) setState(() {});
  }

  Future<void> readReservation(String ref) async {
    if (reading) return;
    setState(() {
      reading = true;
      reservation = null;
      c.error = null;
    });
    try {
      final row = jsonObject(
        await c.fetch(
          '$productionBase/reservations/{reservationId}',
          params: {'reservationId': ref},
        ),
      );
      c.validate(row);
      if (mounted) {
        setState(() {
          reservation = row;
          id = ref;
        });
      }
      await remember(ref);
    } catch (_) {
      if (mounted) {
        setState(
          () => c.error = 'Couldn’t load this booking. Pull down to try again.',
        );
      }
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }

  String? windowError(JsonObject b) =>
      !DateTime.parse(
        b['window_end'],
      ).isAfter(DateTime.parse(b['window_start']))
      ? 'The end must be after the start.'
      : DateTime.parse(
              b['window_end'],
            ).difference(DateTime.parse(b['window_start'])) >
            const Duration(days: 366)
      ? 'Choose a time of up to a year.'
      : null;
  Future<void> create() async {
    final pool = widget.pool!;
    setState(() => preparing = true);
    try {
      final poolRows = c.rows
          .where(
            (p) =>
                p['branch_id'] == pool['branch_id'] &&
                p['capability'] == pool['capability'] &&
                p['status'] == 'ACTIVE',
          )
          .toList();
      final allLines = c.collection(await c.fetch('$productionBase/lines'));
      final fields = <PurchaseField>[
        const PurchaseField(
          'window_start',
          'From',
          kind: 'date',
          required: true,
        ),
        const PurchaseField('window_end', 'To', kind: 'date', required: true),
        const PurchaseField(
          'priority',
          'Priority',
          kind: 'select',
          required: true,
          initial: 'NORMAL',
          options: {'NORMAL': 'Normal', 'HIGH': 'High', 'URGENT': 'Urgent'},
        ),
        const PurchaseField(
          'hold_for_minutes',
          'Hold for how many minutes (0 books it now)',
          kind: 'number',
          required: true,
          initial: 0,
        ),
        const PurchaseField('note', 'Note', kind: 'notes'),
        for (final p in poolRows) ...[
          PurchaseField(
            'quantity:${p['id']}',
            '${p['name']} (${dashboardLabel('${p['unit_type']}')})',
            kind: 'number',
            required: true,
            initial: p['id'] == pool['id'] ? 1 : 0,
            max: 1000000,
          ),
          PurchaseField(
            'line:${p['id']}',
            'Line for ${p['name']}',
            kind: 'select',
            options: {
              for (final l in allLines.where(
                (l) =>
                    l['branch_id'] == pool['branch_id'] &&
                    l['capability'] == pool['capability'] &&
                    l['status'] == 'ACTIVE' &&
                    (l['capacity_pool_id'] == null ||
                        l['capacity_pool_id'] == p['id']),
              ))
                '${l['id']}': '${l['name']}',
            },
          ),
          PurchaseField('family:${p['id']}', 'Kind of item for ${p['name']}'),
        ],
      ];
      if (!mounted) return;
      final entered = await productionForm(
        context,
        'Book kitchen time',
        fields,
        validate: (b) =>
            windowError(b) ??
            (!poolRows.any((p) => (b['quantity:${p['id']}'] as int) > 0)
                ? 'Book at least 1 on one of the limits.'
                : null),
      );
      if (entered == null || !mounted) return;
      final body = <String, dynamic>{
        'branch_id': pool['branch_id'],
        'capability': pool['capability'],
        'source_type': 'MANUAL',
        'window_start': entered['window_start'],
        'window_end': entered['window_end'],
        'priority': entered['priority'],
        'hold_for_minutes': entered['hold_for_minutes'],
        'note': entered['note'] ?? '',
        'allocations': [
          for (final p in poolRows)
            if ((entered['quantity:${p['id']}'] as int) > 0)
              {
                'capacity_pool_id': p['id'],
                'quantity': entered['quantity:${p['id']}'],
                if (entered['line:${p['id']}'] != null)
                  'production_line_id': entered['line:${p['id']}'],
                if (entered['family:${p['id']}'] != null)
                  'item_family': entered['family:${p['id']}'],
              },
        ],
      };
      final preview = (await widget.runtime.backend.productionApi.request(
        'POST',
        '$productionBase/capacity/preview',
        body: VendorPayload(body),
        command: VendorCommand.create(),
      )).object;
      if (!mounted) return;
      if (preview['available'] != true) {
        await showOrderFeedback(
          context,
          title: 'Not enough room',
          message:
              '${preview['blocking_reason'] ?? 'The kitchen is already full for that time.'}',
          success: false,
          warning: true,
        );
        return;
      }
      if (!await confirmSettings(
        context,
        'Book this time?',
        'We check there’s still room before saving it.',
      )) {
        return;
      }
      await command('$productionBase/reservations', body);
    } catch (_) {
      if (mounted) {
        setState(() => c.error = 'Couldn’t check the kitchen. Try again.');
      }
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  Future<void> command(String route, JsonObject body) async {
    setState(() => action = route);
    final result = await c.save(
      method: 'POST',
      route: route,
      body: body,
      params: {'reservationId': ?id},
    );
    if (!mounted) return;
    if (result != null) {
      id = '${result['id']}';
      await readReservation(id!);
      if (mounted) {
        await showOrderFeedback(
          context,
          title: 'Saved',
          message: '',
          success: true,
        );
      }
    }
    if (mounted) setState(() => action = null);
  }

  Future<void> retry() async {
    final result = await c.save();
    if (result != null && mounted) {
      id = '${result['id']}';
      await readReservation(id!);
    }
  }

  Future<void> reschedule() async {
    final entered = await productionForm(context, 'Change the time', [
      PurchaseField(
        'window_start',
        'Window start',
        kind: 'date',
        required: true,
        initial: reservation!['window_start'],
      ),
      PurchaseField(
        'window_end',
        'Window end',
        kind: 'date',
        required: true,
        initial: reservation!['window_end'],
      ),
    ], validate: windowError);
    if (entered != null) {
      await command('$productionBase/reservations/{reservationId}/reschedule', {
        ...entered,
        'expected_version': reservation!['version'],
      });
    }
  }

  Future<void> release({bool partial = false}) async {
    final allocations = c.collection(reservation!['allocations']);
    JsonObject body = {'expected_version': reservation!['version']};
    if (partial) {
      final entered = await productionForm(
        context,
        'Give some back',
        [
          for (final a in allocations)
            PurchaseField(
              '${a['capacity_pool_id']}',
              poolNames['${a['capacity_pool_id']}'] ?? 'Kitchen limit',
              kind: 'number',
              required: true,
              initial: 0,
              max: (a['quantity'] as int) - (a['released_quantity'] as int),
            ),
          const PurchaseField('reason', 'Reason', kind: 'notes'),
        ],
        validate: (b) =>
            allocations.any((a) => (b['${a['capacity_pool_id']}'] as int) > 0)
            ? null
            : 'Give back at least 1.',
      );
      if (entered == null) return;
      body = {
        ...body,
        'reason': entered['reason'] ?? '',
        'partial': [
          for (final a in allocations)
            if ((entered['${a['capacity_pool_id']}'] as int) > 0)
              {
                'capacity_pool_id': a['capacity_pool_id'],
                'quantity': entered['${a['capacity_pool_id']}'],
              },
        ],
      };
    }
    if (!mounted) return;
    if (!await confirmSettings(
      context,
      partial ? 'Give these back?' : 'Cancel this booking?',
      partial
          ? 'The kitchen can use this time for other jobs.'
          : 'The whole booking is freed for other jobs.',
      danger: true,
    )) {
      return;
    }
    await command('$productionBase/reservations/{reservationId}/release', body);
  }

  Future<void> find() async {
    // Offer reservations the vendor can actually reach: ones linked to
    // production jobs plus ones opened on this device. No raw IDs to type.
    final choices = <String, String>{};
    try {
      final jobs = c.collection(
        await c.fetch('$productionBase/jobs', query: {'limit': '100'}),
      );
      for (final job in jobs) {
        final ref = job['reservation_id'];
        if (ref is String && ref.isNotEmpty) {
          choices[ref] = 'For ${job['title'] ?? 'a job'}';
        }
      }
    } catch (_) {}
    for (final ref in bookmarks) {
      choices.putIfAbsent(ref, () => 'Recently opened booking');
    }
    if (!mounted) return;
    if (choices.isEmpty) {
      await showOrderFeedback(
        context,
        title: 'Nothing booked yet',
        message:
            'Book time from a kitchen limit or a job and it will show here.',
        warning: true,
      );
      return;
    }
    final body = await purchaseForm(context, 'Find a booking', [
      PurchaseField(
        'reservation_id',
        'Booking',
        kind: 'select',
        required: true,
        options: choices,
      ),
    ]);
    if (body != null) await readReservation('${body['reservation_id']}');
  }

  @override
  Widget build(BuildContext context) {
    final r = reservation;
    final active =
        r != null &&
        ['HELD', 'CONFIRMED'].contains(r['status']) &&
        r['consuming_capacity'] == true;
    String route(String v) => '$productionBase/reservations/{reservationId}/$v';
    final (word, level) = switch ('${r?['status']}') {
      'HELD' => ('On hold', 1),
      'CONFIRMED' => ('Booked', 0),
      'RELEASED' => ('Released', 1),
      'EXPIRED' => ('Expired', 1),
      'CANCELLED' => ('Cancelled', 1),
      _ => (dashboardLabel(r?['status']), 1),
    };
    return GrowPage(
      onRefresh: load,
      children: [
        if (c.error != null) GrowNotice(c.error!, tone: GrowTone.danger),
        if (c.pending != null)
          GrowNotice(
            'Your last change hasn’t been confirmed yet.',
            tone: GrowTone.attention,
            action: c.busy ? null : 'Try again',
            onAction: retry,
          ),
        if (c.loading || reading)
          const PremiumSkeleton(detail: true)
        else if (r != null) ...[
          GrowTitle(
            'Booked kitchen time',
            subtitle:
                '${growWhen(r['window_start'])} to ${growWhen(r['window_end']).toLowerCase()}',
            trailing: GrowTag(word, level: level),
          ),
          if (r['status'] == 'HELD' && r['hold_expires_at'] != null)
            GrowNotice(
              'This is only held until ${growWhen(r['hold_expires_at']).toLowerCase()}. Confirm it to keep it.',
              tone: GrowTone.attention,
            ),
          GrowFacts([
            (
              'Kitchen',
              productionCapabilities[r['capability']] ??
                  dashboardLabel('${r['capability']}'),
            ),
            ('Priority', dashboardLabel('${r['priority']}')),
          ]),
          if (c.collection(r['allocations']).isNotEmpty)
            SettingsGroup(
              title: 'What’s booked',
              children: [
                for (final a in c.collection(r['allocations']))
                  SettingsRow(
                    poolNames['${a['capacity_pool_id']}'] ?? 'Kitchen limit',
                    trailing: '${a['quantity']} booked',
                    subtitle: (a['released_quantity'] as num? ?? 0) > 0
                        ? '${a['released_quantity']} given back'
                        : null,
                  ),
              ],
            ),
          if (active && r['status'] == 'HELD') ...[
            SettingsAction(
              'Confirm booking',
              busy: c.busy && action?.endsWith('/confirm') == true,
              onPressed: c.allowed('POST', route('confirm'))
                  ? () => command(route('confirm'), {
                      'expected_version': r['version'],
                    })
                  : null,
            ),
            const SizedBox(height: 24),
          ],
          if (active) ...[
            SettingsGroup(
              children: [
                SettingsRow(
                  'Change the time',
                  onTap: c.allowed('POST', route('reschedule'))
                      ? reschedule
                      : null,
                ),
                SettingsRow(
                  'Give some back',
                  subtitle: 'Free part of the booking',
                  onTap: c.allowed('POST', route('release'))
                      ? () => release(partial: true)
                      : null,
                ),
              ],
            ),
            SettingsGroup(
              children: [
                SettingsRow(
                  'Cancel booking',
                  danger: true,
                  onTap: c.allowed('POST', route('release'))
                      ? () => release()
                      : null,
                ),
              ],
            ),
          ],
        ] else ...[
          GrowTitle(
            widget.pool == null ? 'Booked kitchen time' : 'Book kitchen time',
            subtitle: widget.pool == null
                ? 'Time you’ve set aside for jobs.'
                : 'Set aside time on ${widget.pool!['name']} for a job.',
          ),
          if (widget.pool != null) ...[
            SettingsAction(
              'Book a time',
              busy: preparing,
              onPressed:
                  c.allowed('POST', '$productionBase/reservations') &&
                      !preparing
                  ? create
                  : null,
            ),
            const SizedBox(height: 24),
          ],
          if (bookmarks.isEmpty && widget.pool == null)
            GrowEmpty(
              icon: Icons.bookmarks_outlined,
              title: 'Nothing booked yet',
              message:
                  'Book time from a kitchen limit in Set up capacity, or from a job.',
              action: 'Find a booking',
              onAction: c.loading || c.busy ? null : find,
            )
          else ...[
            if (bookmarks.isNotEmpty)
              SettingsGroup(
                title: 'Recently opened',
                children: [
                  for (final (i, ref) in bookmarks.indexed)
                    SettingsRow(
                      'Booking ${bookmarks.length - i}',
                      onTap: () => readReservation(ref),
                    ),
                ],
              ),
            SettingsAction(
              'Find a booking',
              secondary: true,
              onPressed: c.loading || c.busy ? null : find,
            ),
          ],
        ],
      ],
    );
  }
}
