import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../state/production_operations_controller.dart';
import 'production_form_screen.dart';
import 'production_reservation_screen.dart';

enum ProductionControl {
  pools,
  lines,
  rules,
  slots,
  templates,
  blackouts,
  alerts,
}

extension ProductionControlInfo on ProductionControl {
  String get collection =>
      this == ProductionControl.templates ? 'slot-templates' : name;
  String get title => switch (this) {
    ProductionControl.pools => 'Kitchen limits',
    ProductionControl.lines => 'Kitchen lines',
    ProductionControl.rules => 'Limits by day and time',
    ProductionControl.slots => 'Cooking slots',
    ProductionControl.templates => 'Weekly slot plans',
    ProductionControl.blackouts => 'Closed times',
    ProductionControl.alerts => 'Kitchen alerts',
  };
  String get one => switch (this) {
    ProductionControl.pools => 'limit',
    ProductionControl.lines => 'line',
    ProductionControl.rules => 'rule',
    ProductionControl.slots => 'slot',
    ProductionControl.templates => 'weekly plan',
    ProductionControl.blackouts => 'closed time',
    ProductionControl.alerts => 'alert',
  };
  String get idKey => switch (this) {
    ProductionControl.pools => 'poolId',
    ProductionControl.lines => 'lineId',
    ProductionControl.rules => 'ruleId',
    ProductionControl.slots => 'slotId',
    ProductionControl.templates => 'templateId',
    ProductionControl.blackouts => 'blackoutId',
    ProductionControl.alerts => 'alertId',
  };
  IconData get icon => switch (this) {
    ProductionControl.pools => Icons.donut_large_rounded,
    ProductionControl.lines => Icons.precision_manufacturing_outlined,
    ProductionControl.rules => Icons.rule_rounded,
    ProductionControl.slots => Icons.calendar_month_rounded,
    ProductionControl.templates => Icons.event_repeat_rounded,
    ProductionControl.blackouts => Icons.event_busy_rounded,
    ProductionControl.alerts => Icons.notification_important_outlined,
  };
  String get purpose => switch (this) {
    ProductionControl.pools => 'How much each part of the kitchen can make',
    ProductionControl.lines => 'Stations like grill, bakery or packing',
    ProductionControl.rules => 'Lower or higher limits on certain days',
    ProductionControl.slots => 'Times the kitchen takes jobs',
    ProductionControl.templates => 'Repeat the same slots every week',
    ProductionControl.blackouts => 'Holidays, repairs and closures',
    ProductionControl.alerts => 'Problems that need a look',
  };
}

const productionCapabilities = {
  'RESTAURANT': 'Restaurant',
  'FAST_FOOD': 'Fast food',
  'CLOUD_KITCHEN': 'Cloud kitchen',
  'PASTRY_BAKERY': 'Pastry & bakery',
};

class ProductionControlsHub extends StatelessWidget {
  const ProductionControlsHub({super.key, required this.runtime});
  final VendorRuntime runtime;
  @override
  Widget build(BuildContext context) {
    void go(Widget w) => Navigator.push(context, setupRoute<void>(w));
    SettingsRow row(ProductionControl k) => SettingsRow(
      k.title,
      icon: k.icon,
      subtitle: k.purpose,
      onTap: () => go(ProductionControlsScreen(runtime: runtime, kind: k)),
    );
    return GrowPage(
      children: [
        const GrowTitle(
          'Set up capacity',
          subtitle:
              'Tell us what your kitchen can handle, so it never takes on too much.',
        ),
        SettingsGroup(
          title: 'Your kitchen',
          children: [
            row(ProductionControl.pools),
            row(ProductionControl.lines),
            row(ProductionControl.rules),
          ],
        ),
        SettingsGroup(
          title: 'When it cooks',
          children: [
            row(ProductionControl.slots),
            row(ProductionControl.templates),
            row(ProductionControl.blackouts),
            SettingsRow(
              'Booked kitchen time',
              icon: Icons.bookmarks_outlined,
              subtitle: 'Time set aside for jobs',
              onTap: () => go(ProductionReservationScreen(runtime: runtime)),
            ),
          ],
        ),
        SettingsGroup(children: [row(ProductionControl.alerts)]),
      ],
    );
  }
}

class ProductionControlsScreen extends StatefulWidget {
  const ProductionControlsScreen({
    super.key,
    required this.runtime,
    required this.kind,
    this.id,
  });
  final VendorRuntime runtime;
  final ProductionControl kind;
  final String? id;
  @override
  State<ProductionControlsScreen> createState() =>
      _ProductionControlsScreenState();
}

class _ProductionControlsScreenState extends State<ProductionControlsScreen> {
  ProductionControl get kind => widget.kind;
  bool get collectionDetail =>
      [ProductionControl.blackouts, ProductionControl.alerts].contains(kind);
  String get base => '$productionBase/${kind.collection}';
  String get detail => '$base/{${kind.idKey}}';
  late final c = ProductionOperationsController(
    widget.runtime,
    widget.id == null || collectionDetail ? base : detail,
    parameters: {if (widget.id != null) kind.idKey: widget.id!},
  );
  JsonObject? get record {
    if (!collectionDetail) return c.record;
    for (final row in c.rows) {
      if (row['id'] == widget.id) return row;
    }
    return null;
  }

  bool preparing = false;
  String? action;
  @override
  void initState() {
    super.initState();
    c.addListener(changed);
    c.load();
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

  Future<void> save(
    String method,
    String route,
    JsonObject body, {
    JsonObject? row,
  }) async {
    setState(() => action = route);
    final result = await c.save(
      method: method,
      route: route,
      body: body,
      params: row == null ? {} : {kind.idKey: '${row['id']}'},
    );
    if (!mounted) return;
    if (result != null) {
      await settingsFeedback(
        context,
        title: route.endsWith('/generate')
            ? '${growCount(result['created'] ?? 0, 'slot')} added'
            : 'Saved',
        message: '',
        success: true,
      );
      await c.load();
    }
    if (mounted) setState(() => action = null);
  }

  Future<void> edit([JsonObject? row]) async {
    if (preparing) return;
    setState(() => preparing = true);
    final discovery = SettingsController(
      widget.runtime.backend,
      SettingsKind.branches,
    );
    try {
      JsonObject scope = row ?? {};
      if (row == null) {
        final branches = await discovery.all(
          '${SettingsController.business}/branches',
          discovery.scope,
        );
        if (!mounted) return;
        final chosen = await purchaseForm(
          context,
          'New ${kind.one}',
          [
            PurchaseField(
              'branch_id',
              'Which branch',
              kind: 'select',
              required: true,
              options: {
                for (final b in branches)
                  '${b['id']}': '${b['display_name'] ?? b['name'] ?? 'Branch'}',
              },
            ),
            PurchaseField(
              'capability',
              'Which kitchen',
              kind: 'select',
              required: kind != ProductionControl.blackouts,
              options: productionCapabilities,
            ),
          ],
          subtitle: kind.purpose,
          submitLabel: 'Next',
        );
        if (chosen == null) return;
        scope = chosen;
      }
      final refs = await Future.wait([
        c.fetch('$productionBase/pools'),
        c.fetch('$productionBase/lines'),
      ]);
      if (!mounted) return;
      final pools = c
          .collection(refs[0])
          .where(
            (p) =>
                p['branch_id'] == scope['branch_id'] &&
                p['capability'] == scope['capability'] &&
                (p['status'] == 'ACTIVE' ||
                    p['id'] == row?['capacity_pool_id']),
          )
          .toList();
      final lines = c
          .collection(refs[1])
          .where(
            (p) =>
                p['branch_id'] == scope['branch_id'] &&
                p['capability'] == scope['capability'] &&
                (p['status'] == 'ACTIVE' ||
                    p['id'] == row?['production_line_id']),
          )
          .toList();
      final fields = fieldsFor(scope, row, pools, lines);
      final body = await productionForm(
        context,
        row == null ? 'New ${kind.one}' : 'Edit ${kind.one}',
        fields,
        submitLabel: 'Save',
        validate: (b) => validateFields(b),
      );
      if (body == null) return;
      final payload = <String, dynamic>{
        ...body,
        'branch_id': scope['branch_id'],
        'capability': scope['capability'],
        if (row != null) 'expected_version': row['version'],
      };
      if (kind == ProductionControl.templates && row != null) {
        payload['capacity_pool_id'] = row['capacity_pool_id'];
        payload['production_line_id'] = row['production_line_id'];
      }
      if (kind == ProductionControl.rules) {
        for (final key in [
          'start_local_time',
          'end_local_time',
          'effective_start_date',
          'effective_end_date',
        ]) {
          payload[key] ??= '';
        }
      }
      if (kind == ProductionControl.lines) {
        payload['capacity_pool_id'] = body['capacity_pool_id'];
      }
      if (kind == ProductionControl.templates) {
        payload['timezone'] = row?['timezone'] ?? '';
      }
      await save(
        row == null ? 'POST' : 'PATCH',
        row == null ? base : detail,
        payload,
        row: row,
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => c.error =
              'Couldn’t load what this needs. Pull down and try again.',
        );
      }
    } finally {
      discovery.dispose();
      if (mounted) setState(() => preparing = false);
    }
  }

  List<PurchaseField> fieldsFor(
    JsonObject scope,
    JsonObject? row,
    List<JsonObject> pools,
    List<JsonObject> lines,
  ) {
    final mock = row == null && widget.runtime.mode == VendorDataMode.mock;
    final defaults = <String, Object>{
      'name': kind == ProductionControl.pools
          ? 'Kitchen capacity'
          : 'Preparation station',
      'code': kind == ProductionControl.pools ? 'KITCHEN_2' : 'PREPARATION',
      'label': 'Daily production',
      'start_local_time': '09:00',
      'end_local_time': '17:00',
      'note': 'Scheduled maintenance',
      'start_at': DateTime.now()
          .toUtc()
          .add(const Duration(days: 1))
          .toIso8601String(),
      'end_at': DateTime.now()
          .toUtc()
          .add(const Duration(days: 1, hours: 1))
          .toIso8601String(),
    };
    PurchaseField text(
      String key,
      String label, {
      bool required = false,
      String type = 'text',
    }) => PurchaseField(
      key,
      label,
      required: required,
      kind: type,
      initial: type == 'clock' && row?[key] != null
          ? '${row![key]}'.substring(0, 5)
          : row?[key] ?? (mock ? defaults[key] : null),
    );
    PurchaseField number(
      String key,
      String label, {
      int max = 1000000,
      bool required = true,
      Object? initial = 0,
    }) => PurchaseField(
      key,
      label,
      kind: 'number',
      required: required,
      max: max,
      initial: row?[key] ?? (mock && key == 'default_capacity' ? 80 : initial),
    );
    final pool = PurchaseField(
      'capacity_pool_id',
      'Kitchen limit',
      kind: 'select',
      required: ![
        ProductionControl.lines,
        ProductionControl.blackouts,
      ].contains(kind),
      initial: row?['capacity_pool_id'],
      options: {for (final p in pools) '${p['id']}': '${p['name']}'},
    );
    final line = PurchaseField(
      'production_line_id',
      'Kitchen line',
      kind: 'select',
      initial: row?['production_line_id'],
      options: {for (final p in lines) '${p['id']}': '${p['name']}'},
    );
    final buffers = [
      number('setup_buffer_minutes', 'Minutes to set up first', max: 480),
      number('cleanup_buffer_minutes', 'Minutes to clean after', max: 480),
    ];
    final calendars = [
      text('effective_start_date', 'Starting from', type: 'calendar'),
      text('effective_end_date', 'Until', type: 'calendar'),
    ];
    switch (kind) {
      case ProductionControl.pools:
        return [
          text('name', 'Name', required: true),
          if (row == null) ...[
            const PurchaseField(
              'unit_type',
              'Counted in',
              kind: 'select',
              required: true,
              initial: 'MEAL',
              options: {
                'MEAL': 'Meals',
                'ITEM': 'Items',
                'TRAY': 'Trays',
                'PACKAGE': 'Packages',
                'PRODUCTION_UNIT': 'Kitchen units',
                'WORKLOAD_UNIT': 'Work units',
              },
            ),
            const PurchaseField(
              'scope_type',
              'Covers',
              kind: 'select',
              required: true,
              initial: 'CAPABILITY',
              options: {
                'CAPABILITY': 'This whole kitchen',
                'BRANCH': 'The whole branch',
                'PRODUCTION_LINE': 'One line',
                'ITEM_FAMILY': 'One kind of item',
                'CUSTOM_CLASS': 'Something else',
              },
            ),
            text('scope_ref', 'Which one'),
            text('code', 'Short code', required: true),
          ],
          number('default_capacity', 'How many it can make at once'),
          ...buffers,
        ];
      case ProductionControl.lines:
        return [
          text('name', 'Name', required: true),
          text('code', 'Short code', required: true),
          PurchaseField(
            'production_class',
            'Type of station',
            kind: 'select',
            required: true,
            initial: row?['production_class'] ?? 'GENERAL',
            options: {
              for (final value in [
                'GENERAL',
                'HOT',
                'COLD',
                'BAKERY',
                'DECORATION',
                'PACKING',
                'CHILLING',
              ])
                value: dashboardLabel(value),
            },
          ),
          pool,
          ...buffers,
        ];
      case ProductionControl.rules:
        return [
          pool,
          line,
          text('item_family', 'Kind of item'),
          number('max_quantity', 'Most it can make'),
          PurchaseField(
            'days_of_week',
            'Days',
            kind: 'days',
            initial: row?['days_of_week'] ?? [],
          ),
          text('start_local_time', 'From', type: 'clock'),
          text('end_local_time', 'To', type: 'clock'),
          ...calendars,
          number('specificity', 'Priority over other rules', max: 100),
        ];
      case ProductionControl.templates:
        return [
          text('label', 'Name', required: true),
          if (row == null) ...[pool, line],
          PurchaseField(
            'days_of_week',
            'Days',
            kind: 'days',
            required: true,
            initial: row?['days_of_week'] ?? [1, 2, 3, 4, 5],
          ),
          text('start_local_time', 'From', type: 'clock', required: true),
          text('end_local_time', 'To', type: 'clock', required: true),
          number(
            'capacity_override',
            'How many it can make (if different)',
            required: false,
            initial: null,
          ),
          ...calendars,
          PurchaseField(
            'generation_horizon_days',
            'Plan how many days ahead',
            kind: 'number',
            min: 1,
            max: 366,
            required: true,
            initial: row?['generation_horizon_days'] ?? 30,
          ),
        ];
      case ProductionControl.slots:
        return [
          pool,
          line,
          text('label', 'Name', required: true),
          text('start_at', 'Starts', type: 'date', required: true),
          text('end_at', 'Ends', type: 'date', required: true),
          number(
            'capacity_override',
            'How many it can make (if different)',
            required: false,
            initial: null,
          ),
        ];
      case ProductionControl.blackouts:
        return [
          pool,
          line,
          text('start_at', 'From', type: 'date', required: true),
          text('end_at', 'To', type: 'date', required: true),
          const PurchaseField(
            'reason_code',
            'Why',
            kind: 'select',
            required: true,
            options: {
              'MAINTENANCE': 'Maintenance',
              'STAFF_SHORTAGE': 'Staff shortage',
              'PRIVATE_PRODUCTION': 'Private event',
              'HOLIDAY': 'Holiday',
              'EQUIPMENT_FAILURE': 'Equipment failure',
              'CLOSURE': 'Closure',
              'OTHER': 'Other',
            },
          ),
          text('note', 'Note', type: 'notes'),
        ];
      case ProductionControl.alerts:
        return [];
    }
  }

  String? validateFields(JsonObject body) {
    if (body['name'] != null &&
        ('${body['name']}'.length < 2 || '${body['name']}'.length > 160)) {
      return 'Use a name of 2 to 160 letters.';
    }
    if (body['code'] != null &&
        !RegExp(r'^[A-Za-z0-9_]{2,60}$').hasMatch('${body['code']}')) {
      return 'Short codes use 2 to 60 letters or numbers, no spaces.';
    }
    if (body['start_at'] != null &&
        !DateTime.parse(
          body['end_at'],
        ).isAfter(DateTime.parse(body['start_at']))) {
      return 'The end must be after the start.';
    }
    final start = body['start_local_time'], end = body['end_local_time'];
    if ((start == null) != (end == null) || start != null && start == end) {
      return 'Choose a “From” and “To” time that are different.';
    }
    if (body['effective_start_date'] != null &&
        body['effective_end_date'] != null &&
        '${body['effective_end_date']}'.compareTo(
              '${body['effective_start_date']}',
            ) <
            0) {
      return '“Until” can’t be before “Starting from”.';
    }
    return null;
  }

  Future<void> change(JsonObject row, String verb) async {
    JsonObject extra = {};
    if (kind == ProductionControl.alerts) {
      final note = await purchaseForm(
        context,
        verb == 'acknowledge' ? 'I’ve seen it' : 'It’s sorted',
        [const PurchaseField('note', 'Note', kind: 'notes')],
        submitLabel: 'Save',
        validate: (b) => '${b['note']}'.length > 280
            ? 'Keep the note under 280 letters.'
            : null,
      );
      if (note == null) return;
      extra = note;
    } else if (!await confirmSettings(
      context,
      '${verbLabel(verb)}?',
      switch (verb) {
        'generate' =>
          'We’ll add cooking slots for the coming days from this plan.',
        'archive' => 'It won’t be used any more.',
        'close' => 'No new jobs will go into this slot.',
        'blackout' => 'The kitchen will be treated as closed for this slot.',
        'cancel' => 'The kitchen will be open again for this time.',
        _ => 'Jobs can go into this slot again.',
      },
      danger: ['archive', 'cancel', 'blackout', 'close'].contains(verb),
    )) {
      return;
    }
    await save('POST', '$detail/$verb', {
      ...extra,
      if (verb != 'generate') 'expected_version': row['version'],
    }, row: row);
  }

  List<String> actions(JsonObject row) => row['status'] == 'ARCHIVED'
      ? []
      : switch (kind) {
          ProductionControl.slots => [
            if (row['status'] != 'OPEN') 'open',
            if (row['status'] != 'CLOSED') 'close',
            if (row['status'] != 'BLACKOUT') 'blackout',
            'archive',
          ],
          ProductionControl.templates => ['generate', 'archive'],
          ProductionControl.blackouts =>
            row['status'] == 'ACTIVE' ? ['cancel'] : [],
          ProductionControl.alerts => [
            if (row['status'] == 'OPEN') 'acknowledge',
            if (row['status'] != 'RESOLVED') 'resolve',
          ],
          _ => ['archive'],
        };
  Future<void> open(JsonObject row) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        ProductionControlsScreen(
          runtime: widget.runtime,
          kind: kind,
          id: '${row['id']}',
        ),
      ),
    );
    await c.load();
  }

  String verbLabel(String v) => switch (v) {
    'open' => 'Open slot',
    'close' => 'Close slot',
    'blackout' => 'Mark as closed',
    'archive' => 'Archive',
    'generate' => 'Add slots from this plan',
    'cancel' => 'Cancel closed time',
    'acknowledge' => 'I’ve seen it',
    'resolve' => 'It’s sorted',
    _ => dashboardLabel(v),
  };

  (String, int) state(Object? s) => switch ('$s') {
    'ACTIVE' => ('Active', 0),
    'OPEN' => kind == ProductionControl.alerts ? ('New', 1) : ('Open', 0),
    'CLOSED' => ('Closed', 1),
    'BLACKOUT' => ('Closed', 2),
    'ARCHIVED' => ('Archived', 1),
    'ACKNOWLEDGED' => ('Seen', 0),
    'RESOLVED' => ('Sorted', 0),
    'CANCELLED' => ('Cancelled', 1),
    _ => (dashboardLabel(s), 1),
  };

  String days(Object? list) => list is List
      ? list
            .map(
              (d) => const [
                'Mon',
                'Tue',
                'Wed',
                'Thu',
                'Fri',
                'Sat',
                'Sun',
              ][(d as int) - 1],
            )
            .join(', ')
      : '';

  String clock(Object? t) {
    final p = '${t ?? ''}'.split(':');
    final h = int.tryParse(p.first), m = int.tryParse(p.length > 1 ? p[1] : '');
    return h == null || m == null
        ? '${t ?? ''}'
        : growClock(DateTime(2000, 1, 1, h, m));
  }

  String rowTitle(JsonObject row) =>
      '${row['name'] ?? row['label'] ?? (kind == ProductionControl.alerts ? dashboardLabel('${row['alert_type']}') : dashboardLabel('${row['reason_code']}'))}';

  String rowSubtitle(JsonObject r) => [
    if (r['default_capacity'] != null)
      'Up to ${r['default_capacity']} ${dashboardLabel('${r['unit_type']}').toLowerCase()}',
    if (r['production_class'] != null) dashboardLabel(r['production_class']),
    if (r['max_quantity'] != null) 'Up to ${r['max_quantity']}',
    if (r['days_of_week'] is List && (r['days_of_week'] as List).isNotEmpty)
      days(r['days_of_week']),
    if (r['start_local_time'] != null)
      '${clock(r['start_local_time'])}–${clock(r['end_local_time'])}',
    if (r['start_at'] != null) growWhen(r['start_at']),
    if (r['detected_at'] != null) growWhen(r['detected_at']),
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final row = record;
    final canAdd = c.allowed('POST', base) && !preparing;
    return GrowPage(
      onRefresh: c.load,
      children: [
        if (c.error != null) GrowNotice(c.error!, tone: GrowTone.danger),
        if (c.pending != null)
          GrowNotice(
            'Your last change hasn’t been confirmed yet.',
            tone: GrowTone.attention,
            action: c.busy || c.loading ? null : 'Try again',
            onAction: () async {
              await c.save();
              await c.load();
            },
          ),
        if (c.loading && c.data == null)
          const PremiumSkeleton(detail: true)
        else if (widget.id == null) ...[
          GrowTitle(kind.title, subtitle: kind.purpose),
          if (c.rows.isNotEmpty && kind != ProductionControl.alerts) ...[
            SettingsAction(
              'Add a ${kind.one}',
              busy: preparing,
              onPressed: canAdd ? () => edit() : null,
            ),
            const SizedBox(height: 20),
          ],
          if (c.rows.isEmpty && !c.stale)
            kind == ProductionControl.alerts
                ? const GrowEmpty(
                    icon: Icons.notifications_none_rounded,
                    title: 'All clear',
                    message: 'No kitchen alerts right now.',
                  )
                : GrowEmpty(
                    icon: kind.icon,
                    title: 'No ${kind.title.toLowerCase()} yet',
                    message: kind.purpose,
                    action: 'Add a ${kind.one}',
                    onAction: canAdd ? () => edit() : null,
                  )
          else if (c.rows.isNotEmpty)
            SettingsGroup(
              children: [
                for (final r in c.rows)
                  Builder(
                    builder: (context) {
                      final (w, l) = state(r['status']);
                      return SettingsRow(
                        rowTitle(r),
                        subtitle: rowSubtitle(r),
                        oneLine: true,
                        trailingWidget: l > 0 ? GrowTag(w, level: l) : null,
                        onTap: () => open(r),
                      );
                    },
                  ),
              ],
            ),
        ] else if (row != null && !c.stale) ...[
          GrowTitle(
            rowTitle(row),
            subtitle: kind.purpose,
            trailing: GrowTag(
              state(row['status']).$1,
              level: state(row['status']).$2,
            ),
          ),
          GrowFacts([
            if (row['capability'] != null)
              (
                'Kitchen',
                productionCapabilities[row['capability']] ??
                    dashboardLabel(row['capability']),
              ),
            if (row['default_capacity'] != null)
              (
                'Can make',
                'Up to ${row['default_capacity']} ${dashboardLabel('${row['unit_type']}').toLowerCase()}',
              ),
            if (row['production_class'] != null)
              ('Type of station', dashboardLabel(row['production_class'])),
            if (row['max_quantity'] != null)
              ('Most it can make', '${row['max_quantity']}'),
            if (row['days_of_week'] is List)
              ('Days', days(row['days_of_week'])),
            if (row['start_local_time'] != null)
              (
                'Time',
                '${clock(row['start_local_time'])} to ${clock(row['end_local_time'])}',
              ),
            if (row['start_at'] != null) ('Starts', growWhen(row['start_at'])),
            if (row['end_at'] != null) ('Ends', growWhen(row['end_at'])),
            if (row['effective_start_date'] != null)
              ('Starting from', growDate(row['effective_start_date'])),
            if (row['effective_end_date'] != null)
              ('Until', growDate(row['effective_end_date'])),
            if ((row['setup_buffer_minutes'] as num? ?? 0) > 0)
              ('Set up first', '${row['setup_buffer_minutes']} min'),
            if ((row['cleanup_buffer_minutes'] as num? ?? 0) > 0)
              ('Clean after', '${row['cleanup_buffer_minutes']} min'),
            if (row['generation_horizon_days'] != null)
              ('Plans ahead', '${row['generation_horizon_days']} days'),
            if (row['detected_at'] != null)
              ('Noticed', growWhen(row['detected_at'])),
            if (row['resolved_at'] != null)
              ('Sorted', growWhen(row['resolved_at'])),
            if ('${row['note'] ?? ''}'.isNotEmpty) ('Note', '${row['note']}'),
            if (row['code'] != null) ('Short code', '${row['code']}'),
          ]),
          if (kind == ProductionControl.pools && row['status'] == 'ACTIVE') ...[
            SettingsAction(
              'Book kitchen time',
              onPressed: c.writable
                  ? () => Navigator.push(
                      context,
                      setupRoute<void>(
                        ProductionReservationScreen(
                          runtime: widget.runtime,
                          pool: row,
                        ),
                      ),
                    )
                  : null,
            ),
            const SizedBox(height: 24),
          ],
          SettingsGroup(
            children: [
              if (![
                    ProductionControl.alerts,
                    ProductionControl.blackouts,
                  ].contains(kind) &&
                  row['status'] != 'ARCHIVED')
                SettingsRow(
                  'Edit details',
                  onTap: c.allowed('PATCH', detail) && !preparing
                      ? () => edit(row)
                      : null,
                ),
              for (final verb in actions(
                row,
              ).where((v) => !['archive', 'cancel', 'blackout'].contains(v)))
                SettingsRow(
                  verbLabel(verb),
                  onTap: c.allowed('POST', '$detail/$verb') && !preparing
                      ? () => change(row, verb)
                      : null,
                ),
            ],
          ),
          if (actions(
            row,
          ).any((v) => ['archive', 'cancel', 'blackout'].contains(v)))
            SettingsGroup(
              children: [
                for (final verb in actions(
                  row,
                ).where((v) => ['archive', 'cancel', 'blackout'].contains(v)))
                  SettingsRow(
                    verbLabel(verb),
                    danger: true,
                    onTap: c.allowed('POST', '$detail/$verb') && !preparing
                        ? () => change(row, verb)
                        : null,
                  ),
              ],
            ),
        ] else if (!c.loading && !c.stale)
          const GrowEmpty(
            icon: Icons.inbox_outlined,
            title: 'Not found',
            message: 'This was removed or moved.',
          ),
      ],
    );
  }
}
