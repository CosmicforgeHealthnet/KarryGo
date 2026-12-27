import 'package:flutter/material.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import 'purchasing_forms.dart';

class PurchasePolicyScreen extends StatefulWidget {
  const PurchasePolicyScreen({
    super.key,
    required this.policy,
    required this.branches,
  });
  final JsonObject? policy;
  final List<JsonObject> branches;
  @override
  State<PurchasePolicyScreen> createState() => _PurchasePolicyScreenState();
}

class _PurchasePolicyScreenState extends State<PurchasePolicyScreen> {
  late final name = TextEditingController(text: widget.policy?['name'] ?? '');
  late bool selfApproval = widget.policy?['allow_self_approval'] == true;
  late final rules = <JsonObject>[
    for (final r in (widget.policy?['rules'] as List? ?? []))
      {
        for (final key in [
          'branch_id',
          'minimum_amount_minor',
          'maximum_amount_minor',
          'required_approval_count',
          'approval_scope',
          'required_permission_code',
          'step_up_required',
        ])
          if (r[key] != null) key: r[key],
      },
  ];
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> edit([int? index]) async {
    final r = index == null ? null : rules[index];
    final result = await purchaseForm(
      context,
      'Approval rule',
      [
        PurchaseField(
          'branch_id',
          'Which branch',
          kind: 'select',
          options: purchaseChoices(widget.branches, label: 'display_name'),
          initial: r?['branch_id'],
        ),
        PurchaseField(
          'minimum_amount_minor',
          'Orders from',
          kind: 'money',
          required: true,
          initial: r?['minimum_amount_minor'] ?? 0,
        ),
        PurchaseField(
          'maximum_amount_minor',
          'Up to',
          kind: 'money',
          initial: r?['maximum_amount_minor'],
        ),
        PurchaseField(
          'required_approval_count',
          'How many approvals',
          kind: 'number',
          required: true,
          min: 1,
          max: 10,
          initial: r?['required_approval_count'] ?? 1,
        ),
        PurchaseField(
          'approval_scope',
          'Who can approve',
          kind: 'select',
          required: true,
          options: const {
            'BRANCH_OR_BUSINESS': 'Branch or business managers',
            'BUSINESS_ONLY': 'Business managers only',
          },
          initial: r?['approval_scope'] ?? 'BRANCH_OR_BUSINESS',
        ),
        PurchaseField(
          'required_permission_code',
          'Approver level',
          kind: 'select',
          required: true,
          options: {
            'vendor.purchasing.approve': 'Purchasing approver',
            'vendor.purchasing.approve.business': 'Business approver',
            'vendor.purchasing.approve.high_value': 'High-value approver',
          },
          initial:
              r?['required_permission_code'] ?? 'vendor.purchasing.approve',
        ),
        PurchaseField(
          'step_up_required',
          'Ask for a code to approve',
          kind: 'bool',
          initial: r?['step_up_required'],
        ),
      ],
      submitLabel: index == null ? 'Add rule' : 'Save rule',
      validate: (body) =>
          body['maximum_amount_minor'] != null &&
              body['maximum_amount_minor'] <= body['minimum_amount_minor']
          ? '“Up to” must be more than “Orders from”.'
          : null,
    );
    if (result != null && mounted) {
      setState(() {
        result.removeWhere((k, v) => v == null);
        if (index == null) {
          rules.add(result);
        } else {
          rules[index] = result;
        }
      });
    }
  }

  void finish() {
    for (var i = 0; i < rules.length; i++) {
      for (var j = i + 1; j < rules.length; j++) {
        final a = rules[i], b = rules[j];
        if (a['branch_id'] == b['branch_id'] &&
            (a['maximum_amount_minor'] == null ||
                b['minimum_amount_minor'] < a['maximum_amount_minor']) &&
            (b['maximum_amount_minor'] == null ||
                a['minimum_amount_minor'] < b['maximum_amount_minor'])) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Two rules for the same branch cover the same amounts.',
              ),
            ),
          );
          return;
        }
      }
    }
    Navigator.pop(context, {
      'name': name.text.trim(),
      'allow_self_approval': selfApproval,
      'expected_version': widget.policy?['version'] ?? 0,
      'rules': rules,
    });
  }

  @override
  Widget build(BuildContext context) {
    final st = SettingsStyle(context);
    String money(Object? m) => growMoney(m, 'NGN');
    return GrowPage(
      bottom: SettingsAction(
        'Save rules',
        onPressed: name.text.trim().isEmpty || rules.isEmpty ? null : finish,
      ),
      children: [
        const GrowTitle(
          'Approval rules',
          subtitle: 'Bigger orders can need someone to approve them first.',
        ),
        TextField(
          controller: name,
          onChanged: (_) => setState(() {}),
          style: st.t(16),
          decoration: const InputDecoration(
            labelText: 'Name',
            helperText: 'E.g. “Standard buying rules”.',
          ),
        ),
        const SizedBox(height: 18),
        Container(
          decoration: st.box(),
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          margin: const EdgeInsets.only(bottom: 24),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'People can approve their own orders',
                      style: st.t(15, w: FontWeight.w500),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Turn off so someone else always checks.',
                      style: st.t(13, c: st.muted),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: selfApproval,
                onChanged: (v) => setState(() => selfApproval = v),
              ),
            ],
          ),
        ),
        if (rules.isEmpty)
          GrowEmpty(
            icon: Icons.approval_outlined,
            title: 'No rules yet',
            message: 'For example: orders over ₦100,000 need 1 approval.',
            action: 'Add a rule',
            onAction: () => edit(),
          )
        else ...[
          SettingsGroup(
            title: 'Rules',
            children: [
              for (var i = 0; i < rules.length; i++)
                SettingsRow(
                  rules[i]['maximum_amount_minor'] == null
                      ? 'From ${money(rules[i]['minimum_amount_minor'])}'
                      : '${money(rules[i]['minimum_amount_minor'])} to ${money(rules[i]['maximum_amount_minor'])}',
                  subtitle: [
                    growCount(rules[i]['required_approval_count'], 'approval'),
                    rules[i]['branch_id'] == null
                        ? 'All branches'
                        : '${widget.branches.where((b) => b['id'] == rules[i]['branch_id']).firstOrNull?['display_name'] ?? 'One branch'}',
                    if (rules[i]['step_up_required'] == true) 'Code check',
                  ].join(' · '),
                  trailingWidget: IconButton(
                    tooltip: 'Remove',
                    onPressed: () => setState(() => rules.removeAt(i)),
                    icon: Icon(Icons.close_rounded, color: st.muted),
                  ),
                  onTap: () => edit(i),
                ),
            ],
          ),
          SettingsAction(
            'Add a rule',
            secondary: true,
            onPressed: () => edit(),
          ),
        ],
      ],
    );
  }
}
