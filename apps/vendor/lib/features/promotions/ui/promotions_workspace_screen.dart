import 'dart:async';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../orders/ui/order_feedback_dialog.dart';
import '../state/promotion_rules.dart';
import '../state/promotions_workspace_controller.dart';
import 'promotion_editor.dart';
import 'promotions_design.dart';

class PromotionsWorkspaceScreen extends StatefulWidget {
  const PromotionsWorkspaceScreen({super.key, required this.runtime, this.id});
  final VendorRuntime runtime;
  final String? id;
  @override
  State<PromotionsWorkspaceScreen> createState() =>
      _PromotionsWorkspaceScreenState();
}

class _PromotionsWorkspaceScreenState extends State<PromotionsWorkspaceScreen> {
  late final c = PromotionsWorkspaceController(widget.runtime, id: widget.id);
  String? filter;
  @override
  void initState() {
    super.initState();
    unawaited(c.load());
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> open(JsonObject row) async {
    await Navigator.push(
      context,
      setupRoute<void>(
        PromotionsWorkspaceScreen(runtime: widget.runtime, id: row['id']),
      ),
    );
    await c.load();
  }

  Future<void> edit() async {
    await Navigator.push(
      context,
      setupRoute<bool>(
        PromotionEditor(
          runtime: widget.runtime,
          controller: c,
          record: c.record,
        ),
      ),
    );
    await c.load();
  }

  Future<void> feedback(
    JsonObject? result, {
    String? coupon,
    String done = 'Saved',
  }) async {
    if (!mounted) return;
    if (result != null && coupon == null && c.error == null) {
      await settingsFeedback(context, title: done, message: '', success: true);
      await c.load();
      return;
    }
    final ok = await showOrderFeedback(
      context,
      title: result == null
          ? 'Couldn’t save'
          : coupon != null
          ? 'Promo code ready'
          : 'Saved',
      message: result == null
          ? c.error ?? 'Pull down to refresh, then try again.'
          : coupon != null
          ? '$coupon\nShare it with your customers.'
          : c.error ?? '',
      success: result != null && c.error == null,
      warning: c.pending != null || result != null && c.error != null,
      action: result != null && coupon != null ? 'Copy code' : null,
    );
    if (ok == true && coupon != null) {
      await Clipboard.setData(ClipboardData(text: coupon));
    }
    if (result != null) await c.load();
  }

  Future<void> retry() async {
    final attempt = c.pending!;
    final code = (attempt['path'] as String).endsWith('/coupons')
        ? attempt['body']['code'] as String?
        : null;
    if (!await confirmSettings(
          context,
          'Try your last change again?',
          'We’ll send exactly the same change again. It won’t be applied twice.',
        ) ||
        !mounted) {
      return;
    }
    await feedback(await c.save(), coupon: code);
  }

  Future<void> status() async {
    final row = c.record!;
    final options = promotionTransitions[row['status']] ?? <String>[];
    final next = await settingsSheet<String>(
      context,
      Builder(
        builder: (context) {
          final st = SettingsStyle(context);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Text(
                  'Offer status',
                  style: st.t(20, w: FontWeight.w700),
                ),
              ),
              SettingsGroup(
                children: [
                  for (final value in options)
                    SettingsRow(
                      switch (value) {
                        'ACTIVE' => 'Turn on now',
                        'SCHEDULED' => 'Start on its start date',
                        'PAUSED' => 'Pause',
                        'ENDED' => 'End it now',
                        _ => 'Archive',
                      },
                      subtitle: switch (value) {
                        'ACTIVE' => 'Customers can use it straight away',
                        'SCHEDULED' => promotionDate(
                          row['starts_at'],
                          time: true,
                        ),
                        'PAUSED' => 'Stop it for now, turn on again later',
                        'ENDED' => 'It can’t be turned on again',
                        _ => 'Hide it from your list',
                      },
                      danger: value == 'ENDED' || value == 'ARCHIVED',
                      onTap: () => Navigator.pop(context, value),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
    if (next == null || !mounted) return;
    if (['ENDED', 'ARCHIVED'].contains(next) &&
        !await confirmSettings(
          context,
          next == 'ENDED' ? 'End this offer?' : 'Archive this offer?',
          next == 'ENDED'
              ? 'Customers can’t use it after this, and it can’t be turned back on.'
              : 'It moves out of your list and can’t be reopened.',
          danger: true,
        )) {
      return;
    }
    if (!mounted) return;
    await feedback(
      await c.save(
        method: 'POST',
        path: '$promotionBase/{promotionId}/status',
        body: {'status': next},
        promotionId: row['id'],
        version: row['version'],
      ),
      done: switch (next) {
        'ACTIVE' => 'Offer is on',
        'SCHEDULED' => 'Offer scheduled',
        'PAUSED' => 'Offer paused',
        'ENDED' => 'Offer ended',
        _ => 'Offer archived',
      },
    );
  }

  Future<void> coupon() async {
    final body = await settingsSheet<JsonObject>(
      context,
      _CouponSheet(mock: widget.runtime.mode == VendorDataMode.mock),
    );
    if (body == null || !mounted) return;
    await feedback(
      await c.save(
        method: 'POST',
        path: '$promotionBase/{promotionId}/coupons',
        body: body,
        promotionId: c.record!['id'],
      ),
      coupon: body['code'],
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) => GrowPage(
      onRefresh: c.load,
      children: [
        if (c.blocked)
          GrowNotice(
            c.error ??
                'Close this page and open it again to finish your last change.',
            title: 'Your last change needs attention',
            tone: GrowTone.attention,
          )
        else if (c.pending != null)
          GrowNotice(
            'Your last change hasn’t been confirmed yet.',
            tone: GrowTone.attention,
            action: c.busy ? null : 'Try again',
            onAction: retry,
          ),
        if (c.loading)
          const PremiumSkeleton(detail: true)
        else if (c.error != null && c.pending == null && !c.blocked)
          GrowEmpty(
            icon: Icons.cloud_off_rounded,
            title: 'Couldn’t load your offers',
            message: c.error!,
            action: 'Try again',
            onAction: c.load,
          )
        else if (widget.id == null)
          ...list()
        else if (c.record != null)
          ...detail(),
      ],
    ),
  );

  List<Widget> list() {
    final visible = c.rows
        .where((row) => filter == null || row['status'] == filter)
        .toList();
    final canAdd = c.allowed('POST', promotionBase);
    return [
      const GrowTitle(
        'Discounts & offers',
        subtitle:
            'Price cuts, promo codes and free delivery for your customers.',
      ),
      if (c.rows.isNotEmpty) ...[
        SettingsAction('Create an offer', onPressed: canAdd ? edit : null),
        const SizedBox(height: 20),
        GrowFilters(
          {
            '': 'All',
            'ACTIVE': 'On',
            'SCHEDULED': 'Scheduled',
            'DRAFT': 'Drafts',
            'PAUSED': 'Paused',
            'ENDED': 'Ended',
          },
          selected: filter ?? '',
          onSelect: (v) => setState(() => filter = v.isEmpty ? null : v),
        ),
      ],
      if (c.rows.isEmpty)
        GrowEmpty(
          icon: Icons.local_offer_outlined,
          title: 'No offers yet',
          message:
              'Try 10% off a first order, a promo code for your regulars, or free delivery over a set amount.',
          action: 'Create an offer',
          onAction: canAdd ? edit : null,
        )
      else if (visible.isEmpty)
        GrowEmpty(
          icon: Icons.filter_alt_off_outlined,
          title: 'Nothing here',
          message: 'No offers match this filter.',
          action: 'Show all',
          onAction: () => setState(() => filter = null),
        )
      else
        for (final row in visible)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: PromotionTicket(row: row, onTap: () => open(row)),
          ),
    ];
  }

  String scopeName(JsonObject target) {
    final label = '${target['label'] ?? ''}';
    return switch ('${target['type']}') {
      'BRANCH' => label.isEmpty ? 'A branch' : label,
      'ITEM' || 'VARIANT' => label.isEmpty ? 'An item' : label,
      'CATEGORY' => label.isEmpty ? 'A category' : label,
      'CUSTOMER_SEGMENT' =>
        label.isEmpty ? 'A customer group' : 'Group: $label',
      'CAPABILITY' => businessTypeName(target['ref']),
      _ => label,
    };
  }

  List<Widget> detail() {
    final st = SettingsStyle(context);
    final row = c.record!;
    final s = '${row['status']}';
    final vendor = row['funding_sponsor'] == 'VENDOR';
    final canEdit =
        vendor && c.allowed('PATCH', '$promotionBase/{promotionId}');
    final canStatus = c.allowed('POST', '$promotionBase/{promotionId}/status');
    final transitions = promotionTransitions[s] ?? const <String>[];
    final scopes = (row['scopes'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    final branches = scopes.where((x) => x['type'] == 'BRANCH').toList();
    final targets = scopes.where((x) => x['type'] != 'BRANCH').toList();
    final ends = growTime(row['ends_at']);
    final daysLeft = ends?.difference(DateTime.now()).inDays;
    final total = row['global_usage_limit'];
    final code =
        row['coupon_required'] == true || row['promotion_type'] == 'COUPON';
    final (word, level) = switch (s) {
      'ACTIVE' => ('On', 0),
      'SCHEDULED' => ('Scheduled', 0),
      'DRAFT' => ('Draft', 1),
      'PAUSED' => ('Paused', 1),
      'ENDED' => ('Ended', 1),
      _ => ('Archived', 1),
    };
    return [
      GrowTitle(
        promotionBenefit(row),
        subtitle: '${row['name']}',
        trailing: GrowTag(word, level: level),
      ),
      if (!vendor)
        const GrowNotice(
          'Karryam runs and pays for this offer, so it can’t be changed here.',
        ),
      if (s == 'DRAFT' && canStatus && transitions.contains('ACTIVE'))
        GrowNotice(
          'Customers can’t see this offer yet.',
          tone: GrowTone.attention,
          action: 'Turn it on',
          onAction: status,
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: GrowStats([
          (c.used == null ? '–' : growNumber(c.used), 'Times used'),
          if (total is num)
            (
              growNumber(((total - (c.used ?? 0)).clamp(0, total))),
              'Uses left',
            ),
          if (daysLeft != null && ['ACTIVE', 'SCHEDULED', 'PAUSED'].contains(s))
            (
              daysLeft <= 0 ? 'Today' : growNumber(daysLeft),
              daysLeft <= 0
                  ? 'Last day'
                  : daysLeft == 1
                  ? 'Day left'
                  : 'Days left',
            ),
        ], footer: c.usageError),
      ),
      GrowFacts(title: 'How it works', [
        ('Type', promotionTypes[row['promotion_type']] ?? ''),
        ('Starts', promotionDate(row['starts_at'], time: true)),
        ('Ends', promotionDate(row['ends_at'], time: true)),
        (
          'Minimum order',
          row['minimum_order_minor'] is num && row['minimum_order_minor'] > 0
              ? growMoney(row['minimum_order_minor'], row['currency'])
              : 'None',
        ),
        if (row['max_discount_minor'] != null)
          (
            'Biggest discount',
            growMoney(row['max_discount_minor'], row['currency']),
          ),
        ('Uses in total', total == null ? 'No limit' : growNumber(total)),
        (
          'Uses per customer',
          row['per_customer_usage_limit'] == null
              ? 'No limit'
              : growNumber(row['per_customer_usage_limit']),
        ),
        ('Promo code', code ? 'Needed' : 'Not needed'),
        (
          'With other offers',
          row['combinability'] == 'EXCLUSIVE'
              ? 'Can’t be combined'
              : 'Can be combined',
        ),
      ]),
      const GrowSectionTitle('Where it works'),
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              branches.isEmpty
                  ? 'All branches'
                  : branches.map(scopeName).join(', '),
              style: st.t(15, w: FontWeight.w500),
            ),
            const SizedBox(height: 10),
            if (targets.isEmpty)
              Text('On everything you sell', style: st.t(14, c: st.muted))
            else
              GrowTags([for (final t in targets) scopeName(t)]),
          ],
        ),
      ),
      if (row['promotion_type'] == 'BUNDLE')
        GrowFacts(title: 'Bundle needs', [
          for (final item
              in (row['bundle_requirements'] as List? ?? const []).map(
                jsonObject,
              ))
            (
              '${item['variant_label'] ?? item['item_label'] ?? 'An item'}',
              '× ${item['minimum_quantity']}',
            ),
        ]),
      if (row['promotion_type'] == 'QUANTITY_BREAK')
        GrowFacts(title: 'Buy more, save more', [
          for (final tier in (row['quantity_tiers'] as List? ?? const []).map(
            jsonObject,
          ))
            (
              tier['maximum_quantity'] == null
                  ? '${tier['minimum_quantity']} or more'
                  : '${tier['minimum_quantity']} to ${tier['maximum_quantity']}',
              promotionBenefit({...row, ...tier, 'promotion_type': 'COUPON'}),
            ),
        ]),
      if (transitions.contains('ACTIVE') && s != 'DRAFT' && canStatus) ...[
        SettingsAction('Turn on now', busy: c.busy, onPressed: status),
        const SizedBox(height: 12),
      ],
      SettingsGroup(
        children: [
          if (canEdit) SettingsRow('Edit offer', onTap: edit),
          if (!['ENDED', 'ARCHIVED'].contains(s))
            SettingsRow(
              'Add a promo code',
              subtitle: 'A code customers type at checkout',
              onTap: c.allowed('POST', '$promotionBase/{promotionId}/coupons')
                  ? coupon
                  : null,
            ),
          if (transitions.isNotEmpty)
            SettingsRow(
              'Change status',
              subtitle: 'Turn on, pause, end or archive',
              onTap: canStatus ? status : null,
            ),
        ],
      ),
    ];
  }
}

class _CouponSheet extends StatefulWidget {
  const _CouponSheet({required this.mock});
  final bool mock;
  @override
  State<_CouponSheet> createState() => _CouponSheetState();
}

class _CouponSheetState extends State<_CouponSheet> {
  late final code = TextEditingController(
    text: widget.mock
        ? 'WELCOME${DateTime.now().millisecondsSinceEpoch % 100000}'
        : '',
  );
  final total = TextEditingController(), customer = TextEditingController();
  final form = GlobalKey<FormState>();
  @override
  void dispose() {
    code.dispose();
    total.dispose();
    customer.dispose();
    super.dispose();
  }

  Widget limit(String label, TextEditingController controller) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: TextFormField(
      controller: controller,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: '$label (optional)',
        helperText: 'Leave empty for no limit.',
      ),
      validator: (value) =>
          value!.isNotEmpty &&
              (int.tryParse(value) == null || int.parse(value) < 1)
          ? 'Enter a whole number, 1 or more.'
          : null,
    ),
  );
  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    return Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Add a promo code', style: st.t(20, w: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            'Customers type this at checkout to get the offer. Write it down: for safety you won’t see it here again.',
            style: st.t(14, c: st.muted).copyWith(height: 1.45),
          ),
          const SizedBox(height: 20),
          TextFormField(
            controller: code,
            textCapitalization: TextCapitalization.characters,
            style: st.t(16, w: FontWeight.w600),
            decoration: const InputDecoration(
              labelText: 'Promo code',
              helperText: 'Letters and numbers, e.g. WELCOME10.',
            ),
            validator: (value) =>
                value == null || value.trim().isEmpty ? 'Enter a code.' : null,
          ),
          limit('Uses in total', total),
          limit('Uses per customer', customer),
          const SizedBox(height: 24),
          SettingsAction(
            'Save promo code',
            onPressed: () {
              if (!form.currentState!.validate()) return;
              Navigator.pop(context, <String, dynamic>{
                'code': code.text.trim().toUpperCase(),
                if (total.text.isNotEmpty) 'usage_limit': int.parse(total.text),
                if (customer.text.isNotEmpty)
                  'per_customer_usage_limit': int.parse(customer.text),
              });
            },
          ),
        ],
      ),
    );
  }
}
