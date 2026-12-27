import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/ui/premium_loading.dart';
import '../../onboarding/ui/setup_design.dart';
import '../../production/ui/production_form_screen.dart';
import '../../purchasing/ui/purchasing_forms.dart';
import '../../settings/state/settings_controller.dart';
import '../../settings/ui/grow_kit.dart';
import '../../settings/ui/settings_design.dart';
import '../../settings/ui/settings_verification_screen.dart';
import '../state/crm_export_controller.dart';
import '../state/crm_workspace_controller.dart';
import 'crm_editors.dart';
import 'export_file_save.dart';

class CrmExportsScreen extends StatefulWidget {
  const CrmExportsScreen({super.key, required this.runtime, this.id});
  final VendorRuntime runtime;
  final String? id;
  @override
  State<CrmExportsScreen> createState() => _CrmExportsScreenState();
}

class _CrmExportsScreenState extends State<CrmExportsScreen> {
  late final c = CrmExportController(widget.runtime, id: widget.id);
  bool acting = false;
  String? action, status;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({bool more = false}) async {
    c.readQuery = {
      'limit': '50',
      'offset': more ? '${c.rows.length}' : '0',
      'status': ?status,
    };
    await c.load(append: more);
  }

  Future<void> message(String title, String text, {bool success = false}) =>
      settingsFeedback(
        context,
        title: title,
        message: text,
        success: success,
        warning: !success,
      );
  Future<String?> verify(String purpose, String title) =>
      Navigator.push<String>(
        context,
        setupRoute<String>(
          SettingsVerificationScreen(
            runtime: widget.runtime,
            purpose: purpose,
            title: title,
            actionLabel: 'Continue',
          ),
        ),
      );
  Future<List<JsonObject>> choices(String route, String wrapper) async {
    final rows = <JsonObject>[];
    while (true) {
      final value = jsonObject(
        await c.fetch(
          route,
          query: {'limit': '100', 'offset': '${rows.length}'},
        ),
      );
      final page = (value[wrapper] as List).map(jsonObject).toList();
      rows.addAll(page);
      if (value['has_more'] != true &&
          value['pagination']?['has_more'] != true) {
        return rows;
      }
      if (page.isEmpty) {
        throw const FormatException('Incomplete reference list');
      }
    }
  }

  Future<void> create({bool retry = false}) async {
    if (acting || c.busy || c.loading || c.blocked || (!retry && !c.writable)) {
      return;
    }
    setState(() {
      acting = true;
      action = 'create';
    });
    try {
      JsonObject? body;
      if (!retry) {
        final sc = SettingsController(c.app, SettingsKind.branches);
        Map<String, String> branches = const {};
        try {
          if (c.app.scope.branchId == null) {
            final rows = await sc.all(
              '/api/v1/vendor/businesses/{businessId}/branches',
              sc.scope,
            );
            branches = {
              for (final b in rows)
                '${b['id']}': '${b['display_name'] ?? b['name'] ?? 'Branch'}',
            };
          }
        } finally {
          sc.dispose();
        }
        if (!mounted) return;
        final config = await productionForm(
          context,
          'New download',
          [
            const PurchaseField(
              'export_type',
              'What to download',
              kind: 'select',
              required: true,
              initial: 'CUSTOMER_SUMMARY',
              options: _kinds,
            ),
            if (branches.length > 1)
              PurchaseField(
                'branch',
                'Which branch',
                kind: 'select',
                options: branches,
                hint: 'Leave empty for all branches.',
              ),
            const PurchaseField(
              'archived',
              'Include archived',
              kind: 'bool',
              hint: 'Customers or accounts you have archived.',
            ),
            const PurchaseField(
              'format',
              'File type',
              kind: 'select',
              required: true,
              initial: 'CSV',
              options: {
                'CSV': 'Spreadsheet (opens in Excel)',
                'JSONL': 'JSON file (for developers)',
              },
            ),
          ],
          subtitle: 'Choose what you need. We’ll prepare the file for you.',
          submitLabel: 'Continue',
        );
        if (config == null || !mounted) return;
        final type = '${config['export_type']}';
        final branch = c.app.scope.branchId ?? config['branch'] as String?;
        body = {
          'export_type': type,
          'format': config['format'],
          'scope_type': branch == null ? 'BUSINESS' : 'BRANCH',
          'branch_ref': ?branch,
          'row_limit': 100000,
          'filter': <String, dynamic>{},
        };
        final filter = body['filter'] as JsonObject;
        if (config['archived'] != true) {
          if (type == 'CUSTOMER_SUMMARY') filter['statuses'] = ['ACTIVE'];
          if (type == 'CORPORATE_CUSTOMERS') {
            filter['statuses'] = ['PROSPECT', 'ACTIVE', 'ON_HOLD', 'INACTIVE'];
          }
        }
        if (type == 'SEGMENT_MEMBERS') {
          final rows = await choices('$crmBase/segments', 'segments');
          if (!mounted) return;
          final selected = await crmChoose(context, 'Which group', {
            for (final r in rows)
              if (r['status'] != 'ARCHIVED')
                '${r['segment_ref']}': '${r['name']}',
          });
          if (selected == null || selected.isEmpty || !mounted) return;
          filter['segment_ref'] = selected.single;
        }
        if (type == 'CAMPAIGN_PERFORMANCE_SUMMARY') {
          final rows = await choices('$crmBase/campaigns', 'campaigns');
          if (!mounted) return;
          final selected = await crmChoose(
            context,
            'Which campaign',
            {for (final r in rows) '${r['campaign_ref']}': '${r['name']}'},
            optional: true,
            subtitle: 'Pick none to get every campaign.',
          );
          if (selected == null || !mounted) return;
          if (selected.isNotEmpty) filter['campaign_ref'] = selected.single;
        }
      }
      final grant = await verify('crm.export.create', 'Confirm it’s you');
      if (grant == null || !mounted) return;
      final result = await c.createExport(grant, settings: body);
      if (!mounted) return;
      if (result == null) {
        await message(
          'Couldn’t start the download',
          c.error ?? 'Please try again.',
        );
      }
      if (!mounted) return;
      if (result != null) {
        await load();
        if (!mounted) return;
        await Navigator.push(
          context,
          setupRoute<void>(
            CrmExportsScreen(runtime: widget.runtime, id: result['export_ref']),
          ),
        );
        if (mounted) await load();
      } else if (c.pending == null && !c.blocked) {
        await load();
      }
    } catch (_) {
      if (mounted) {
        await message(
          'Couldn’t start the download',
          'Pull down to refresh, then try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          acting = false;
          action = null;
        });
      }
    }
  }

  Future<void> cancel({bool retry = false}) async {
    if (acting || c.busy || c.loading) return;
    setState(() {
      acting = true;
      action = 'cancel';
    });
    try {
      if (!retry) {
        final ready = c.record?['status'] == 'READY';
        final confirm = await confirmSettings(
          context,
          ready ? 'Delete this file?' : 'Stop preparing?',
          ready
              ? 'It can’t be downloaded after this. You can always make a new one.'
              : 'The file won’t be made. You can always start a new one.',
          danger: true,
        );
        if (!confirm || !mounted) return;
      }
      final result = await c.save(
        method: retry ? null : 'POST',
        route: retry ? null : '$crmBase/exports/{exportId}/cancel',
        params: retry ? const {} : {'exportId': widget.id!},
        body: retry ? null : {'expected_version': c.record!['version']},
      );
      if (!mounted) return;
      await message(
        result == null ? 'Couldn’t stop it' : 'Done',
        result == null ? c.error ?? 'Please try again.' : '',
        success: result != null,
      );
      if (mounted) await load();
    } finally {
      if (mounted) {
        setState(() {
          acting = false;
          action = null;
        });
      }
    }
  }

  Future<void> download() async {
    if (acting || !c.writable) return;
    setState(() {
      acting = true;
      action = 'download';
    });
    try {
      final grant = await verify('crm.export.download', 'Confirm it’s you');
      if (grant == null || !mounted) return;
      final bytes = await c.app.client.crmExportFile(widget.id!, grant);
      if (!mounted) return;
      final saved = await saveExportFile(
        bytes,
        'karryam-${c.record!['export_type'].toString().toLowerCase()}-${DateTime.now().millisecondsSinceEpoch}.${c.record!['format'] == 'CSV' ? 'csv' : 'jsonl'}',
      );
      if (saved && mounted) {
        await message('File saved', '', success: true);
      }
    } catch (_) {
      if (mounted) {
        await message(
          'Couldn’t save the file',
          'Pull down to refresh, then try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          acting = false;
          action = null;
        });
        await load();
      }
    }
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  static const _kinds = {
    'CUSTOMER_SUMMARY': 'All customers',
    'SEGMENT_MEMBERS': 'People in one group',
    'CORPORATE_CUSTOMERS': 'Business customers',
    'LOYALTY_SUMMARY': 'Points balances',
    'CAMPAIGN_PERFORMANCE_SUMMARY': 'Campaign results',
    'INTELLIGENCE_SCORES': 'Customer insights',
  };

  (String, int) _state(Object? s) => switch ('$s') {
    'QUEUED' => ('Waiting', 1),
    'RUNNING' => ('Preparing', 1),
    'READY' => ('Ready', 0),
    'FAILED' => ('Failed', 2),
    'CANCELLED' => ('Cancelled', 1),
    'EXPIRED' => ('Expired', 1),
    _ => ('$s', 1),
  };

  List<Widget> _list() {
    final st = SettingsStyle(context);
    return [
      const GrowTitle(
        'Download customer list',
        subtitle:
            'Get your customers as a spreadsheet you can open in Excel or Google Sheets.',
      ),
      if (c.rows.isNotEmpty || status != null) ...[
        SettingsAction(
          'New download',
          busy: acting && action == 'create',
          onPressed: acting || !c.writable ? null : () => create(),
        ),
        const SizedBox(height: 20),
        GrowFilters(
          const {
            '': 'All',
            'READY': 'Ready',
            'RUNNING': 'Preparing',
            'FAILED': 'Failed',
          },
          selected: status ?? '',
          onSelect: (s) {
            setState(() => status = s.isEmpty ? null : s);
            load();
          },
        ),
      ],
      if (c.rows.isEmpty && !c.loading && c.error == null)
        status == null
            ? GrowEmpty(
                icon: Icons.download_outlined,
                title: 'No downloads yet',
                message:
                    'Make one to get your customers, their orders and spend in a spreadsheet.',
                action: 'Make a download',
                onAction: acting || !c.writable ? null : () => create(),
              )
            : Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'No downloads match this filter.',
                  textAlign: TextAlign.center,
                  style: st.t(14, c: st.muted),
                ),
              )
      else if (c.rows.isNotEmpty)
        SettingsGroup(
          children: [
            for (final row in c.rows)
              Builder(
                builder: (context) {
                  final (word, level) = _state(row['status']);
                  return SettingsRow(
                    _kinds[row['export_type']] ?? 'Download',
                    subtitle: [
                      row['format'] == 'CSV' ? 'Spreadsheet' : 'JSON file',
                      growWhen(row['requested_at']),
                    ].join(' · '),
                    oneLine: true,
                    trailingWidget: GrowTag(word, level: level),
                    onTap: acting
                        ? null
                        : () async {
                            await Navigator.push(
                              context,
                              setupRoute<void>(
                                CrmExportsScreen(
                                  runtime: widget.runtime,
                                  id: row['export_ref'],
                                ),
                              ),
                            );
                            if (mounted) await load();
                          },
                  );
                },
              ),
          ],
        ),
      if (c.hasMore)
        SettingsAction(
          'Show more',
          secondary: true,
          busy: c.loading,
          onPressed: c.loading || acting ? null : () => load(more: true),
        ),
      if (c.rows.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4, left: 4),
          child: Text(
            'Files are kept for a short time, then removed to protect your customers.',
            style: st.t(13, c: st.muted),
          ),
        ),
    ];
  }

  List<Widget> _detail(JsonObject r) {
    final st = SettingsStyle(context);
    final s = '${r['status']}';
    final (word, level) = _state(s);
    final fields = [
      for (final f in r['fields'] as List? ?? const [])
        '$f'
            .replaceAll('_', ' ')
            .replaceFirstMapped(RegExp(r'^\w'), (m) => m[0]!.toUpperCase()),
    ];
    return [
      GrowTitle(
        _kinds[r['export_type']] ?? 'Download',
        subtitle: 'Asked for ${growWhen(r['requested_at']).toLowerCase()}',
        trailing: GrowTag(word, level: level),
      ),
      if (['QUEUED', 'RUNNING'].contains(s))
        const GrowNotice(
          'We’re preparing your file. This usually takes a minute. Pull down to check.',
          tone: GrowTone.attention,
        ),
      if (s == 'FAILED')
        const GrowNotice(
          'This download didn’t finish. Make a new one to try again.',
          tone: GrowTone.danger,
        ),
      if (s == 'EXPIRED')
        const GrowNotice(
          'This file was removed after a while to protect your customers. Make a new one if you need it.',
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: GrowStats([
          (growNumber(r['row_count'] ?? 0), 'Rows'),
          (r['format'] == 'CSV' ? 'Spreadsheet' : 'JSON', 'File type'),
        ]),
      ),
      GrowFacts([
        ('Covers', r['scope'] == 'BRANCH' ? 'One branch' : 'All branches'),
        if (r['completed_at'] != null) ('Ready', growWhen(r['completed_at'])),
        if (r['expires_at'] != null && s == 'READY')
          ('Available until', growWhen(r['expires_at'])),
      ]),
      if (s == 'READY') ...[
        SettingsAction(
          'Download file',
          busy: acting && action == 'download',
          onPressed: acting || !c.writable ? null : download,
        ),
        const SizedBox(height: 8),
        Text(
          'We’ll ask you to confirm it’s you first.',
          textAlign: TextAlign.center,
          style: st.t(13, c: st.muted),
        ),
        const SizedBox(height: 24),
      ],
      if (fields.isNotEmpty) ...[
        const GrowSectionTitle('What’s in the file'),
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: GrowTags(fields),
        ),
      ],
      if (['QUEUED', 'RUNNING', 'READY'].contains(s))
        SettingsGroup(
          children: [
            SettingsRow(
              s == 'READY' ? 'Delete this file' : 'Stop preparing',
              danger: true,
              onTap: acting || !c.writable ? null : () => cancel(),
            ),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) => GrowPage(
      onRefresh: () => load(),
      children: [
        if (c.error != null)
          GrowNotice(
            c.error!,
            tone: GrowTone.danger,
            action: acting || c.loading ? null : 'Try again',
            onAction: () => load(),
          ),
        if (c.blocked)
          const GrowNotice(
            'A saved change is stuck. Close this page and open it again.',
            tone: GrowTone.attention,
          ),
        if (c.pending != null)
          GrowNotice(
            'Your last request hasn’t been confirmed yet.',
            tone: GrowTone.attention,
            action: acting
                ? null
                : c.pendingCreation
                ? 'Confirm and try again'
                : RegExp(
                    r'^/api/v1/vendor/crm/exports/[^/]+/cancel$',
                  ).hasMatch(c.pending!['path'] as String)
                ? 'Try again'
                : null,
            onAction: () =>
                c.pendingCreation ? create(retry: true) : cancel(retry: true),
          ),
        if (c.loading && c.data == null)
          const PremiumSkeleton(detail: true)
        else if (widget.id == null)
          ..._list()
        else if (c.record != null)
          ..._detail(c.record!),
      ],
    ),
  );
}
