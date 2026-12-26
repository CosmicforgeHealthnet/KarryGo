import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../dashboard/ui/dashboard_format.dart';
import '../../settings/state/settings_controller.dart';
import '../state/promotion_rules.dart';
import '../state/promotions_workspace_controller.dart';
import 'promotion_reference_picker.dart';
import 'promotions_design.dart';
import '../../settings/ui/settings_design.dart';

class PromotionEditor extends StatefulWidget {
  const PromotionEditor({
    super.key,
    required this.runtime,
    required this.controller,
    this.record,
  });
  final VendorRuntime runtime;
  final PromotionsWorkspaceController controller;
  final JsonObject? record;
  @override
  State<PromotionEditor> createState() => _PromotionEditorState();
}

class _PromotionEditorState extends State<PromotionEditor> {
  final fields = <String, TextEditingController>{};
  final form = GlobalKey<FormState>();
  late String type, combination;
  late bool percentage, couponRequired;
  late DateTime start, end;
  List<JsonObject> branches = [], scopes = [], bundles = [], tiers = [];
  bool loadingBranches = true;
  String? branchError;
  bool get mock => widget.runtime.mode == VendorDataMode.mock;
  PromotionsWorkspaceController get c => widget.controller;
  @override
  void initState() {
    super.initState();
    final row = widget.record;
    final now = DateTime.now();
    type = row?['promotion_type'] ?? 'PERCENTAGE_DISCOUNT';
    combination = row?['combinability'] ?? 'EXCLUSIVE';
    percentage = row == null || (row['percentage_bps'] as int? ?? 0) > 0;
    couponRequired = row?['coupon_required'] == true;
    start =
        DateTime.tryParse(row?['starts_at']?.toString() ?? '')?.toLocal() ??
        now;
    end =
        DateTime.tryParse(row?['ends_at']?.toString() ?? '')?.toLocal() ??
        now.add(const Duration(days: 7));
    for (final key in [
      'name',
      'currency',
      'percentage_bps',
      'fixed_amount_minor',
      'minimum_order_minor',
      'max_discount_minor',
      'global_usage_limit',
      'per_customer_usage_limit',
      'priority',
    ]) {
      String value;
      if ([
        'percentage_bps',
        'fixed_amount_minor',
        'minimum_order_minor',
        'max_discount_minor',
      ].contains(key)) {
        value = row == null
            ? switch (key) {
                'percentage_bps' => mock ? '10' : '',
                'minimum_order_minor' => '0',
                _ => '',
              }
            : promotionAmount(row[key]);
      } else {
        value =
            row?[key]?.toString() ??
            switch (key) {
              'name' => mock ? 'Lunch offer' : '',
              'currency' => mock ? 'NGN' : '',
              'priority' => '100',
              _ => '',
            };
      }
      fields[key] = TextEditingController(text: value);
    }
    scopes = (row?['scopes'] as List? ?? []).map(jsonObject).toList();
    bundles = (row?['bundle_requirements'] as List? ?? [])
        .map(jsonObject)
        .toList();
    tiers = (row?['quantity_tiers'] as List? ?? []).map(jsonObject).toList()
      ..sort(
        (a, b) => (a['minimum_quantity'] as int).compareTo(
          b['minimum_quantity'] as int,
        ),
      );
    unawaited(loadBranches());
  }

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> loadBranches() async {
    if (!loadingBranches && mounted) {
      setState(() {
        loadingBranches = true;
        branchError = null;
      });
    }
    final settings = SettingsController(
      widget.runtime.backend,
      SettingsKind.branches,
    );
    try {
      final rows = await settings.all(
        '${SettingsController.business}/branches',
        settings.scope,
      );
      if (!mounted) return;
      setState(() {
        branches = rows;
        if (widget.record == null && scopes.isEmpty && rows.isNotEmpty) {
          final selected =
              rows
                  .where(
                    (r) => r['id'] == widget.runtime.backend.scope.branchId,
                  )
                  .firstOrNull ??
              rows.first;
          scopes.add({'type': 'BRANCH', 'ref': selected['id']});
        }
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => branchError =
              'Branches could not be loaded. Retry or use an existing branch reference.',
        );
      }
    } finally {
      settings.dispose();
      if (mounted) setState(() => loadingBranches = false);
    }
    if (widget.record == null && fields['currency']!.text.isEmpty) {
      try {
        final response = await widget.runtime.backend.businessApi.request(
          'GET',
          SettingsController.business,
          pathParameters: {
            'businessId': widget.runtime.backend.scope.vendorId!,
          },
        );
        if (mounted &&
            fields['currency']!.text.isEmpty &&
            response.object['currency'] is String) {
          fields['currency']!.text = response.object['currency'];
        }
      } catch (_) {}
    }
  }

  Widget field(
    String key,
    String label, {
    bool optional = false,
    bool integer = false,
    bool text = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: TextFormField(
      controller: fields[key],
      keyboardType: text
          ? TextInputType.text
          : integer
          ? TextInputType.number
          : const TextInputType.numberWithOptions(decimal: true),
      textCapitalization: key == 'currency'
          ? TextCapitalization.characters
          : TextCapitalization.none,
      decoration: InputDecoration(
        labelText: label,
        hintText: optional ? 'Optional' : null,
      ),
      validator: (value) {
        final input = value?.trim() ?? '';
        if (input.isEmpty) return optional ? null : 'Required';
        if (!text &&
            (integer
                ? int.tryParse(input) == null
                : promotionDecimal(input) == null)) {
          return integer
              ? 'Use a whole number'
              : 'Use up to two decimal places';
        }
        return null;
      },
    ),
  );
  Future<void> date(bool first) async {
    final current = first ? start : end;
    final selected = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(current.year - 10),
      lastDate: DateTime(current.year + 20),
    );
    if (selected == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (time == null || !mounted) return;
    final at = DateTime(
      selected.year,
      selected.month,
      selected.day,
      time.hour,
      time.minute,
    );
    setState(() {
      if (first) {
        start = at;
      } else {
        end = at;
      }
    });
  }

  String scopeLabel(JsonObject target) => target['type'] == 'BRANCH'
      ? (branches
                    .where((b) => b['id'] == target['ref'])
                    .firstOrNull?['display_name'] ??
                target['ref'])
            .toString()
      : '${dashboardLabel(target['type'])} · ${target['label'] ?? target['ref']}';
  Future<void> scope() async {
    final target = await showModalBottomSheet<JsonObject>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => _ScopeSheet(runtime: widget.runtime, branches: branches),
    );
    if (target == null || !mounted) return;
    if (scopes.any(
      (row) => row['type'] == target['type'] && row['ref'] == target['ref'],
    )) {
      return;
    }
    setState(() => scopes.add(target));
  }

  Future<void> bundle([int? index]) async {
    final value = await showModalBottomSheet<JsonObject>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => _BundleSheet(
        runtime: widget.runtime,
        record: index == null ? null : bundles[index],
      ),
    );
    if (value != null && mounted) {
      setState(() {
        if (index == null) {
          bundles.add(value);
        } else {
          bundles[index] = value;
        }
      });
    }
  }

  Future<void> tier([int? index]) async {
    final value = await showModalBottomSheet<JsonObject>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => _TierSheet(
        currency: fields['currency']!.text,
        record: index == null ? null : tiers[index],
        nextMinimum: tiers.isEmpty
            ? 1
            : (tiers.last['maximum_quantity'] as int? ??
                      tiers.last['minimum_quantity'] as int) +
                  1,
        mock: mock,
      ),
    );
    if (value != null && mounted) {
      setState(() {
        if (index == null) {
          tiers.add(value);
        } else {
          tiers[index] = value;
        }
        tiers.sort(
          (a, b) => (a['minimum_quantity'] as int).compareTo(
            b['minimum_quantity'] as int,
          ),
        );
      });
    }
  }

  JsonObject payload() {
    final percentType =
        [
          'PERCENTAGE_DISCOUNT',
          'DELIVERY_PERCENTAGE_DISCOUNT',
        ].contains(type) ||
        ['COUPON', 'BUNDLE'].contains(type) && percentage;
    final fixedType =
        ['FIXED_DISCOUNT', 'DELIVERY_FLAT_DISCOUNT'].contains(type) ||
        ['COUPON', 'BUNDLE'].contains(type) && !percentage;
    return {
      'name': fields['name']!.text.trim(),
      'promotion_type': type,
      'currency': fields['currency']!.text.trim().toUpperCase(),
      'percentage_bps': percentType
          ? promotionDecimal(fields['percentage_bps']!.text)
          : 0,
      'fixed_amount_minor': fixedType
          ? promotionDecimal(fields['fixed_amount_minor']!.text)
          : 0,
      'minimum_order_minor': promotionDecimal(
        fields['minimum_order_minor']!.text,
      ),
      'max_discount_minor': fields['max_discount_minor']!.text.trim().isEmpty
          ? null
          : promotionDecimal(fields['max_discount_minor']!.text),
      'starts_at': start.toUtc().toIso8601String(),
      'ends_at': end.toUtc().toIso8601String(),
      'funding_sponsor': 'VENDOR',
      'vendor_funding_bps': 10000,
      'coupon_required': type == 'COUPON' || couponRequired,
      'global_usage_limit': int.tryParse(
        fields['global_usage_limit']!.text.trim(),
      ),
      'per_customer_usage_limit': int.tryParse(
        fields['per_customer_usage_limit']!.text.trim(),
      ),
      'combinability': combination,
      'priority': int.tryParse(fields['priority']!.text.trim()),
      'scopes': [
        for (final target in scopes)
          {'type': target['type'], 'ref': target['ref']},
      ],
      'bundle_requirements': type == 'BUNDLE'
          ? [
              for (final row in bundles)
                {
                  'item_ref': row['item_ref'],
                  'variant_ref': row['variant_ref'] ?? '',
                  'minimum_quantity': row['minimum_quantity'],
                },
            ]
          : <JsonObject>[],
      'quantity_tiers': type == 'QUANTITY_BREAK' ? tiers : <JsonObject>[],
    };
  }

  Future<void> review() async {
    if (!form.currentState!.validate()) return;
    final body = payload();
    final error = validatePromotion(body);
    if (error != null) {
      await settingsFeedback(
        context,
        title: 'Check your offer',
        message: error,
        warning: true,
      );
      return;
    }
    final st = SettingsStyle(context);
    final confirm = await settingsSheet<bool>(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsHeading(
            promotionBenefit(body),
            subtitle: body['name']?.toString(),
          ),
          SettingsCard(
            child: Column(
              children: [
                SettingsFact(
                  'Where',
                  scopes.isEmpty
                      ? 'All branches'
                      : scopes.map(scopeLabel).join(', '),
                ),
                Divider(height: 1, color: st.line),
                SettingsFact(
                  'Starts',
                  promotionDate(body['starts_at'], time: true),
                ),
                Divider(height: 1, color: st.line),
                SettingsFact(
                  'Ends',
                  promotionDate(body['ends_at'], time: true),
                ),
                Divider(height: 1, color: st.line),
                SettingsFact(
                  'Minimum order',
                  dashboardMoney(body['minimum_order_minor'], body['currency']),
                ),
                if (body['max_discount_minor'] != null) ...[
                  Divider(height: 1, color: st.line),
                  SettingsFact(
                    'Most it takes off',
                    dashboardMoney(
                      body['max_discount_minor'],
                      body['currency'],
                    ),
                  ),
                ],
                Divider(height: 1, color: st.line),
                const SettingsFact('Who pays', 'Your business'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            widget.record == null
                ? 'It’s saved as a draft. Turn it on from the offer when you’re ready.'
                : 'Its on or off state stays as it is.',
            style: st.t(13, c: st.muted),
          ),
        ],
      ),
      footer: Builder(
        builder: (context) => SettingsAction(
          widget.record == null ? 'Save draft' : 'Save changes',
          onPressed: () => Navigator.pop(context, true),
        ),
      ),
    );
    if (confirm != true || !mounted) return;
    final saved = await c.save(
      method: widget.record == null ? 'POST' : 'PATCH',
      path: widget.record == null
          ? promotionBase
          : '$promotionBase/{promotionId}',
      body: body,
      promotionId: widget.record?['id'],
      version: widget.record?['version'],
    );
    if (!mounted) return;
    await settingsFeedback(
      context,
      title: saved != null ? 'Offer saved' : 'Offer not saved',
      message: saved != null
          ? c.error ??
                (widget.record == null
                    ? 'Your draft is ready. Activate or schedule it when you are ready.'
                    : 'Your changes have been saved.')
          : c.error ?? 'Try again.',
      success: saved != null && c.error == null,
      warning: c.pending != null || saved != null && c.error != null,
    );
    if (mounted && (saved != null || c.pending != null || c.stale)) {
      Navigator.pop(context, saved != null);
    }
  }

  /// Short, plain names for the offer type cards.
  static const _typeCards = [
    ('PERCENTAGE_DISCOUNT', '% off', 'Percent off the order'),
    ('FIXED_DISCOUNT', '₦ off', 'An amount off the order'),
    ('FREE_DELIVERY', 'Free delivery', 'You cover delivery'),
    ('COUPON', 'Promo code', 'Customers type a code'),
    ('QUANTITY_BREAK', 'Buy more, save', 'Cheaper in bigger amounts'),
    ('BUNDLE', 'Bundle deal', 'Buy items together'),
    ('DELIVERY_PERCENTAGE_DISCOUNT', '% off delivery', 'Part of delivery'),
    ('DELIVERY_FLAT_DISCOUNT', '₦ off delivery', 'An amount off delivery'),
  ];

  Widget _title(SettingsStyle st, String text, {String? note}) => Padding(
    padding: const EdgeInsets.only(left: 4, top: 6, bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text, style: st.t(17, w: FontWeight.w700)),
        if (note != null) ...[
          const SizedBox(height: 2),
          Text(note, style: st.t(13, c: st.muted)),
        ],
      ],
    ),
  );

  Widget _card(SettingsStyle st, List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 24),
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    decoration: st.box(),
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );

  Widget _typePicker(SettingsStyle st) => LayoutBuilder(
    builder: (context, box) {
      final width = (box.maxWidth - 10) / 2;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final (code, name, note) in _typeCards)
            SizedBox(
              width: width,
              child: Material(
                color: type == code ? st.tint : st.card,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                    color: type == code ? const Color(0xFF00A3A3) : st.line,
                    width: type == code ? 1.6 : 1,
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => setState(() => type = code),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(promotionIcon(code), size: 22, color: st.teal),
                        const SizedBox(height: 10),
                        Text(name, style: st.t(15, w: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(note, maxLines: 2, style: st.t(12, c: st.muted)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _dateTile(SettingsStyle st, bool first) => Expanded(
    child: Material(
      color: st.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: st.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => date(first),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(first ? 'Starts' : 'Ends', style: st.t(13, c: st.muted)),
              const SizedBox(height: 4),
              Text(
                promotionDate(
                  (first ? start : end).toIso8601String(),
                  time: true,
                ),
                style: st.t(15, w: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    final flexible = ['COUPON', 'BUNDLE'].contains(type);
    final percentType =
        [
          'PERCENTAGE_DISCOUNT',
          'DELIVERY_PERCENTAGE_DISCOUNT',
        ].contains(type) ||
        flexible && percentage;
    final fixedType =
        ['FIXED_DISCOUNT', 'DELIVERY_FLAT_DISCOUNT'].contains(type) ||
        flexible && !percentage;
    final allBranches = !scopes.any((s) => s['type'] == 'BRANCH');
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) => Scaffold(
        backgroundColor: st.canvas,
        appBar: settingsBar(context),
        body: Form(
          key: form,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
            children: [
              SettingsHeading(
                widget.record == null ? 'New offer' : 'Edit offer',
                subtitle: widget.record == null
                    ? 'Pick a type, set the discount and choose when it runs.'
                    : null,
              ),
              _title(st, 'Type'),
              _typePicker(st),
              const SizedBox(height: 24),
              _title(st, 'Discount'),
              _card(st, [
                field('name', 'Offer name', text: true),
                // Prices are always naira; the field stays for the request.
                Offstage(child: field('currency', 'Currency', text: true)),
                if (flexible) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      SettingsChip(
                        'Percent off',
                        selected: percentage,
                        onTap: () => setState(() => percentage = true),
                      ),
                      SettingsChip(
                        'Amount off',
                        selected: !percentage,
                        onTap: () => setState(() => percentage = false),
                      ),
                    ],
                  ),
                ],
                if (percentType) field('percentage_bps', 'Discount (%)'),
                if (fixedType)
                  field('fixed_amount_minor', 'Discount amount (₦)'),
                if (type == 'FREE_DELIVERY')
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(
                      'Customers pay no delivery fee; your business covers it.',
                      style: st.t(14, c: st.muted),
                    ),
                  ),
                field('minimum_order_minor', 'Minimum order (₦)'),
                field(
                  'max_discount_minor',
                  'Most it can take off (₦)',
                  optional: true,
                ),
                if (type != 'COUPON')
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Needs a promo code',
                                style: st.t(15, w: FontWeight.w500),
                              ),
                              Text(
                                'Only customers with the code get it',
                                style: st.t(13, c: st.muted),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: couponRequired,
                          activeThumbColor: Colors.white,
                          activeTrackColor: const Color(0xFF00A3A3),
                          onChanged: (value) =>
                              setState(() => couponRequired = value),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
              ]),
              if (type == 'BUNDLE') ...[
                _title(
                  st,
                  'Items in the bundle',
                  note: 'Customers must buy each one.',
                ),
                SettingsGroup(
                  children: [
                    for (var i = 0; i < bundles.length; i++)
                      SettingsRow(
                        (bundles[i]['label'] ?? bundles[i]['item_ref'])
                            .toString(),
                        subtitle: '${bundles[i]['minimum_quantity']} needed',
                        onTap: () => bundle(i),
                        trailingWidget: IconButton(
                          tooltip: 'Remove item',
                          icon: Icon(
                            Icons.close_rounded,
                            color: st.muted,
                            size: 20,
                          ),
                          onPressed: () => setState(() => bundles.removeAt(i)),
                        ),
                      ),
                    SettingsRow(
                      'Add an item',
                      icon: Icons.add_rounded,
                      onTap: bundle,
                    ),
                  ],
                ),
              ],
              if (type == 'QUANTITY_BREAK') ...[
                _title(
                  st,
                  'Price breaks',
                  note: 'Leave the last “up to” empty for no limit.',
                ),
                SettingsGroup(
                  children: [
                    for (var i = 0; i < tiers.length; i++)
                      SettingsRow(
                        'Buy ${tiers[i]['minimum_quantity']}${tiers[i]['maximum_quantity'] == null ? '+' : '–${tiers[i]['maximum_quantity']}'}',
                        subtitle: promotionBenefit({
                          ...tiers[i],
                          'promotion_type': 'COUPON',
                          'currency': fields['currency']!.text,
                        }),
                        onTap: () => tier(i),
                        trailingWidget: IconButton(
                          tooltip: 'Remove break',
                          icon: Icon(
                            Icons.close_rounded,
                            color: st.muted,
                            size: 20,
                          ),
                          onPressed: () => setState(() => tiers.removeAt(i)),
                        ),
                      ),
                    SettingsRow(
                      'Add a price break',
                      icon: Icons.add_rounded,
                      onTap: tier,
                    ),
                  ],
                ),
              ],
              _title(st, 'Where it applies'),
              if (loadingBranches)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (branchError != null) ...[
                SettingsNote(branchError!, warning: true),
                SettingsAction(
                  'Try again',
                  secondary: true,
                  onPressed: loadBranches,
                ),
                const SizedBox(height: 16),
              ],
              SettingsGroup(
                children: [
                  SettingsRow(
                    'All branches',
                    trailingWidget: SettingsTick(allBranches),
                    onTap: () => setState(
                      () => scopes.removeWhere((s) => s['type'] == 'BRANCH'),
                    ),
                  ),
                  for (final branch in branches)
                    SettingsRow(
                      (branch['display_name'] ?? 'Branch').toString(),
                      trailingWidget: SettingsTick(
                        scopes.any(
                          (s) =>
                              s['type'] == 'BRANCH' && s['ref'] == branch['id'],
                        ),
                      ),
                      onTap: () => setState(() {
                        final on = scopes.any(
                          (s) =>
                              s['type'] == 'BRANCH' && s['ref'] == branch['id'],
                        );
                        scopes.removeWhere(
                          (s) =>
                              s['type'] == 'BRANCH' && s['ref'] == branch['id'],
                        );
                        if (!on)
                          scopes.add({'type': 'BRANCH', 'ref': branch['id']});
                      }),
                    ),
                  for (final target in scopes.where(
                    (s) => s['type'] != 'BRANCH',
                  ))
                    SettingsRow(
                      scopeLabel(target),
                      trailingWidget: IconButton(
                        tooltip: 'Remove',
                        icon: Icon(
                          Icons.close_rounded,
                          color: st.muted,
                          size: 20,
                        ),
                        onPressed: () => setState(() => scopes.remove(target)),
                      ),
                    ),
                  SettingsRow(
                    'Only for some customers or items',
                    icon: Icons.add_rounded,
                    onTap: scope,
                  ),
                ],
              ),
              _title(
                st,
                'When it runs',
                note: 'Times are in your phone’s time zone.',
              ),
              Row(
                children: [
                  _dateTile(st, true),
                  const SizedBox(width: 12),
                  _dateTile(st, false),
                ],
              ),
              const SizedBox(height: 24),
              _title(st, 'Limits'),
              _card(st, [
                field(
                  'global_usage_limit',
                  'How many times in total',
                  integer: true,
                  optional: true,
                ),
                field(
                  'per_customer_usage_limit',
                  'How many times per customer',
                  integer: true,
                  optional: true,
                ),
                const SizedBox(height: 8),
              ]),
              _title(st, 'With other offers'),
              SettingsGroup(
                children: [
                  SettingsRow(
                    'Use on its own',
                    subtitle: 'Not combined with other offers',
                    trailingWidget: SettingsTick(combination == 'EXCLUSIVE'),
                    onTap: () => setState(() => combination = 'EXCLUSIVE'),
                  ),
                  SettingsRow(
                    'Can combine',
                    subtitle: 'Works alongside other combinable offers',
                    trailingWidget: SettingsTick(combination == 'STACKABLE'),
                    onTap: () => setState(() => combination = 'STACKABLE'),
                  ),
                ],
              ),
              _card(st, [
                field(
                  'priority',
                  'Order to apply in (1 goes first)',
                  integer: true,
                ),
                const SizedBox(height: 8),
              ]),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(20, 10, 20, 14),
          child: SettingsAction(
            'Review offer',
            busy: c.busy,
            onPressed:
                c.writable &&
                    (widget.record == null ||
                        widget.record!['funding_sponsor'] == 'VENDOR')
                ? review
                : null,
          ),
        ),
      ),
    );
  }
}

class _ScopeSheet extends StatefulWidget {
  const _ScopeSheet({required this.runtime, required this.branches});
  final VendorRuntime runtime;
  final List<JsonObject> branches;
  @override
  State<_ScopeSheet> createState() => _ScopeSheetState();
}

class _ScopeSheetState extends State<_ScopeSheet> {
  String type = 'ITEM';
  final ref = TextEditingController();
  String? label, error, optionError;
  bool loadingOptions = false;
  Map<String, String> options = {};
  int _optionLoad = 0;

  Future<void> loadOptions(String kind) async {
    if (!['CATEGORY', 'CAPABILITY', 'CUSTOMER_SEGMENT'].contains(kind)) return;
    final token = ++_optionLoad;
    setState(() {
      loadingOptions = true;
      optionError = null;
      options = {};
    });
    final app = widget.runtime.backend;
    try {
      final next = <String, String>{};
      List rows(Object? data) => data is List
          ? data
          : (data is Map ? data['items'] as List? : null) ?? [];
      switch (kind) {
        case 'CATEGORY':
          final r = await app.shopCatalogueApi.request(
            'GET',
            '/api/v1/vendor/shop/categories',
            query: {'limit': '100'},
          );
          for (final row in rows(r.data).map(jsonObject)) {
            if (row['status'] == 'ARCHIVED') continue;
            next['${row['id']}'] = '${row['name'] ?? row['id']}';
          }
        case 'CUSTOMER_SEGMENT':
          final r = await app.crmApi.request(
            'GET',
            '/api/v1/vendor/crm/segments',
            query: {'limit': '200'},
          );
          for (final row in rows(r.data).map(jsonObject)) {
            if (row['status'] == 'ARCHIVED') continue;
            next['${row['id']}'] = '${row['name'] ?? row['id']}';
          }
        case 'CAPABILITY':
          final r = await app.businessApi.request(
            'GET',
            '/api/v1/vendor/businesses/{businessId}/capabilities',
            pathParameters: {'businessId': app.scope.vendorId!},
            query: {'limit': '100'},
          );
          for (final row in rows(r.data).map(jsonObject)) {
            final code = row['capability_type']?.toString();
            if (code == null || row['status'] == 'ARCHIVED') continue;
            next[code] = dashboardLabel(code);
          }
      }
      if (!mounted || token != _optionLoad) return;
      setState(() => options = next);
    } catch (e) {
      if (!mounted || token != _optionLoad) return;
      setState(
        () => optionError = e is ApiException && e.statusCode == 403
            ? 'You do not have access to this list.'
            : 'This list could not be loaded. Check your connection and retry.',
      );
    } finally {
      if (mounted && token == _optionLoad) {
        setState(() => loadingOptions = false);
      }
    }
  }

  @override
  void dispose() {
    ref.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _EditSheet(
    title: 'Audience rule',
    children: [
      DropdownButtonFormField<String>(
        initialValue: type,
        decoration: const InputDecoration(labelText: 'Applies to'),
        items: [
          for (final value in promotionScopeTypes)
            DropdownMenuItem(value: value, child: Text(dashboardLabel(value))),
        ],
        onChanged: (value) {
          setState(() {
            type = value!;
            ref.clear();
            label = null;
            error = null;
          });
          loadOptions(value!);
        },
      ),
      const SizedBox(height: 16),
      if (type == 'BRANCH' && widget.branches.isNotEmpty)
        DropdownButtonFormField<String>(
          key: const ValueKey('branch'),
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Branch'),
          items: [
            for (final row in widget.branches)
              DropdownMenuItem(
                value: row['id'] as String,
                child: Text(
                  (row['display_name'] ?? row['id']).toString(),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) => ref.text = value!,
        ),
      if (type == 'BRANCH' && widget.branches.isEmpty)
        const Text(
          'Your branches could not be loaded. Close this sheet and try again.',
        ),
      if (['ITEM', 'VARIANT'].contains(type)) ...[
        if (label != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              label!,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        OutlinedButton.icon(
          onPressed: () async {
            final result = await pickPromotionItem(
              context,
              widget.runtime,
              variant: type == 'VARIANT',
            );
            if (result == null || !mounted) return;
            final picked = type == 'VARIANT'
                ? result['variant_ref']
                : result['item_ref'];
            if (picked is! String || picked.isEmpty) {
              setState(
                () => error = type == 'VARIANT'
                    ? 'Choose a specific option of this item.'
                    : 'Choose an item.',
              );
              return;
            }
            setState(() {
              ref.text = picked;
              label = result['label']?.toString();
              error = null;
            });
          },
          icon: const Icon(Icons.search_rounded),
          label: Text(
            label == null
                ? (type == 'VARIANT'
                      ? 'Choose an item option'
                      : 'Choose an item')
                : 'Change selection',
          ),
        ),
      ],
      if (['CATEGORY', 'CAPABILITY', 'CUSTOMER_SEGMENT'].contains(type))
        if (loadingOptions)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: LinearProgressIndicator(),
          )
        else if (optionError != null)
          Row(
            children: [
              Expanded(
                child: Text(
                  optionError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
              TextButton(
                onPressed: () => loadOptions(type),
                child: const Text('Retry'),
              ),
            ],
          )
        else if (options.isEmpty)
          Text(switch (type) {
            'CATEGORY' =>
              'You have no product categories yet. Create one in your Shop catalogue first.',
            'CUSTOMER_SEGMENT' =>
              'You have no customer segments yet. Create one in Customers first.',
            _ => 'None of your branches offer a service yet.',
          })
        else
          DropdownButtonFormField<String>(
            key: ValueKey('options-$type'),
            isExpanded: true,
            decoration: InputDecoration(labelText: dashboardLabel(type)),
            items: [
              for (final e in options.entries)
                DropdownMenuItem(
                  value: e.key,
                  child: Text(e.value, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) => setState(() {
              ref.text = value!;
              label = options[value];
            }),
          ),
      if (error != null)
        Text(
          error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: () {
          if (ref.text.trim().isEmpty) {
            setState(() => error = 'Choose who this offer applies to.');
            return;
          }
          Navigator.pop(context, <String, dynamic>{
            'type': type,
            'ref': ref.text.trim(),
            if (label != null) 'label': label,
          });
        },
        child: const Text('Add rule'),
      ),
    ],
  );
}

class _BundleSheet extends StatefulWidget {
  const _BundleSheet({required this.runtime, this.record});
  final VendorRuntime runtime;
  final JsonObject? record;
  @override
  State<_BundleSheet> createState() => _BundleSheetState();
}

class _BundleSheetState extends State<_BundleSheet> {
  late final item = TextEditingController(text: widget.record?['item_ref']);
  late final variant = TextEditingController(
    text: widget.record?['variant_ref'],
  );
  late final quantity = TextEditingController(
    text: widget.record?['minimum_quantity']?.toString() ?? '1',
  );
  late String? label = widget.record?['label'];
  String? error;
  @override
  void dispose() {
    item.dispose();
    variant.dispose();
    quantity.dispose();
    super.dispose();
  }

  Future<void> pick(bool withVariant) async {
    final result = await pickPromotionItem(
      context,
      widget.runtime,
      variant: withVariant,
    );
    if (result == null || !mounted) return;
    setState(() {
      item.text = result['item_ref'];
      variant.text = result['variant_ref'];
      label = result['label'];
    });
  }

  @override
  Widget build(BuildContext context) => _EditSheet(
    title: 'Required bundle item',
    children: [
      if (label != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            label!,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      Wrap(
        spacing: 8,
        children: [
          TextButton.icon(
            onPressed: () => pick(false),
            icon: const Icon(Icons.restaurant_outlined),
            label: const Text('Choose item'),
          ),
          TextButton.icon(
            onPressed: () => pick(true),
            icon: const Icon(Icons.style_outlined),
            label: const Text('Choose variant'),
          ),
        ],
      ),
      if (label == null)
        Text(
          item.text.trim().isEmpty
              ? 'Choose the item a customer must buy.'
              : 'Item selected.',
        ),
      const SizedBox(height: 14),
      TextField(
        controller: quantity,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'Required quantity'),
      ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: () {
          final min = int.tryParse(quantity.text.trim());
          if (item.text.trim().isEmpty || min == null || min < 1) {
            setState(
              () => error = 'Choose an item and enter a positive quantity.',
            );
            return;
          }
          Navigator.pop(context, <String, dynamic>{
            'item_ref': item.text.trim(),
            'variant_ref': variant.text.trim(),
            'minimum_quantity': min,
            if (label != null) 'label': label,
          });
        },
        child: const Text('Save item'),
      ),
    ],
  );
}

class _TierSheet extends StatefulWidget {
  const _TierSheet({
    required this.currency,
    required this.nextMinimum,
    required this.mock,
    this.record,
  });
  final String currency;
  final int nextMinimum;
  final bool mock;
  final JsonObject? record;
  @override
  State<_TierSheet> createState() => _TierSheetState();
}

class _TierSheetState extends State<_TierSheet> {
  late final min = TextEditingController(
    text: '${widget.record?['minimum_quantity'] ?? widget.nextMinimum}',
  );
  late final max = TextEditingController(
    text: widget.record?['maximum_quantity']?.toString(),
  );
  late bool percent =
      widget.record == null || (widget.record!['percentage_bps'] as int) > 0;
  late final discount = TextEditingController(
    text: widget.record == null
        ? widget.mock
              ? '10'
              : ''
        : promotionAmount(
            widget.record![percent ? 'percentage_bps' : 'fixed_amount_minor'],
          ),
  );
  String? error;
  @override
  void dispose() {
    min.dispose();
    max.dispose();
    discount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _EditSheet(
    title: 'Quantity tier',
    children: [
      TextField(
        controller: min,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'Minimum quantity'),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: max,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
          labelText: 'Maximum quantity (optional)',
        ),
      ),
      const SizedBox(height: 14),
      Wrap(
        spacing: 8,
        children: [
          ChoiceChip(
            label: const Text('Percentage'),
            selected: percent,
            onSelected: (_) => setState(() {
              percent = true;
              discount.clear();
            }),
          ),
          ChoiceChip(
            label: const Text('Fixed amount'),
            selected: !percent,
            onSelected: (_) => setState(() {
              percent = false;
              discount.clear();
            }),
          ),
        ],
      ),
      const SizedBox(height: 14),
      TextField(
        controller: discount,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: percent ? 'Discount (%)' : 'Discount (${widget.currency})',
        ),
      ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: () {
          final lower = int.tryParse(min.text.trim()),
              upper = int.tryParse(max.text.trim()),
              amount = promotionDecimal(discount.text);
          if (lower == null ||
              lower < 1 ||
              max.text.trim().isNotEmpty && (upper == null || upper < lower) ||
              amount == null ||
              amount <= 0 ||
              percent && amount > 10000) {
            setState(() => error = 'Check the quantity range and discount.');
            return;
          }
          Navigator.pop(context, <String, dynamic>{
            'minimum_quantity': lower,
            'maximum_quantity': upper,
            'percentage_bps': percent ? amount : 0,
            'fixed_amount_minor': percent ? 0 : amount,
          });
        },
        child: const Text('Save tier'),
      ),
    ],
  );
}

class _EditSheet extends StatelessWidget {
  const _EditSheet({required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      20,
      0,
      20,
      MediaQuery.viewInsetsOf(context).bottom + 24,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [SettingsHeading(title), ...children],
    ),
  );
}
