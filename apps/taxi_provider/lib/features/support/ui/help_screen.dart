import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_icons.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../../../core/widgets/karryam_ui.dart'
    show KarryamPlaceholder, showApiError;
import '../../trips/ui/trips_screen.dart' show tripWhen;
import '../data/support_api.dart';
import 'case_chat_screen.dart';
import 'report_problem_screen.dart';

/// Help & support: talk to a person, report a problem, follow your
/// reports, and read the common answers.
class HelpScreen extends StatefulWidget {
  const HelpScreen({super.key, required this.api});
  final SupportApi api;

  @override
  State<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends State<HelpScreen> {
  List<Faq>? _faqs;
  List<SupportCase>? _cases;
  String? _error;
  bool _openingChat = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final results = await Future.wait([
        widget.api.faqs(),
        widget.api.cases(),
      ]);
      if (!mounted) return;
      setState(() {
        _faqs = results[0] as List<Faq>;
        // The live chat has its own button; list only reported problems.
        _cases = (results[1] as List<SupportCase>)
            .where((c) => c.subject != 'Support Chat')
            .toList();
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _chat() async {
    setState(() => _openingChat = true);
    try {
      final chat = await widget.api.startChat();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CaseChatScreen(
            api: widget.api,
            supportCase: chat,
            title: 'Chat with support',
          ),
        ),
      );
    } on ApiException catch (e) {
      if (mounted) showApiError(context, e);
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }

  Future<void> _report() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ReportProblemScreen(api: widget.api)),
    );
    if (created == true) _load();
  }

  Future<void> _openCase(SupportCase c) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            CaseChatScreen(api: widget.api, supportCase: c, title: c.subject),
      ),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final faqs = _faqs;
    final cases = _cases;
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            28.kp,
            safe.top + 20.kp,
            28.kp,
            safe.bottom + 32.kp,
          ),
          children: [
            const KarryamHeader('Help & support'),
            SizedBox(height: 24.kp),
            Center(
              child: KarryamHalo(
                size: 150,
                child: KarryamIcon(
                  KarryamIcons.headset,
                  size: 50.kp,
                  color: tokens.accent,
                  strokeWidth: 1.8,
                ),
              ),
            ),
            SizedBox(height: 24.kp),
            KarryamAction(
              'Chat with support',
              icon: KarryamIcons.chat,
              busy: _openingChat,
              onPressed: _chat,
            ),
            SizedBox(height: 10.kp),
            KarryamAction(
              'Report a problem',
              kind: KarryamButtonKind.soft,
              icon: KarryamIcons.alertc,
              onPressed: _report,
            ),
            if (_error != null && faqs == null)
              KarryamPlaceholder.error(message: _error!, onRetry: _load)
            else if (faqs == null || cases == null)
              const KarryamPlaceholder.loading()
            else ...[
              if (cases.isNotEmpty) ...[
                _title(tokens, 'Your reports'),
                for (final c in cases)
                  Padding(
                    padding: EdgeInsets.only(top: 12.kp),
                    child: _CaseCard(item: c, onTap: () => _openCase(c)),
                  ),
              ],
              _title(tokens, 'Common questions'),
              SizedBox(height: 12.kp),
              if (faqs.isEmpty)
                KarryamCard(
                  padding: EdgeInsets.symmetric(
                    horizontal: 20.kp,
                    vertical: 18.kp,
                  ),
                  child: Text(
                    'No answers here yet. Chat with support instead.',
                    style: KarryamType.size(17, color: tokens.textSecondary),
                  ),
                )
              else
                KarryamListRows(rowPadding: 14, [
                  for (final faq in faqs)
                    KarryamRowData(
                      title: faq.title,
                      icon: faqIcon(faq.title),
                      onTap: () => _showAnswer(faq),
                    ),
                ]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _title(KarryamDesignTokens tokens, String text) => Padding(
    padding: EdgeInsets.only(top: 26.kp),
    child: Text(
      text,
      style: KarryamType.h3(tokens.textPrimary).copyWith(fontSize: 22.kp),
    ),
  );

  Future<void> _showAnswer(Faq faq) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x59000000),
    builder: (context) {
      final tokens = KarryamDesignTokens.of(context);
      return KarryamFloatingSheet(
        padding: EdgeInsets.fromLTRB(24.kp, 16.kp, 24.kp, 24.kp),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(faq.title, style: KarryamType.h2(tokens.textPrimary)),
            SizedBox(height: 12.kp),
            Flexible(
              child: SingleChildScrollView(
                child: Text(
                  faq.body,
                  style: KarryamType.size(
                    18,
                    height: 1.45,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            ),
            SizedBox(height: 22.kp),
            KarryamAction(
              'Got it',
              height: 62,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      );
    },
  );
}

/// The icon for a common question, from what it is about.
KarryamIconData faqIcon(String title) {
  final t = title.toLowerCase();
  if (t.contains('withdraw') || t.contains('pay') || t.contains('earn')) {
    return KarryamIcons.coins;
  }
  if (t.contains('car') || t.contains('vehicle')) return KarryamIcons.car;
  if (t.contains('document') || t.contains('licen')) return KarryamIcons.file;
  if (t.contains('safe') || t.contains('sos')) return KarryamIcons.shield;
  return KarryamIcons.help;
}

/// The icon for a report, from its topic.
KarryamIconData reportIcon(String subject) {
  final t = subject.toLowerCase();
  if (t.contains('payment') || t.contains('earning')) {
    return KarryamIcons.wallet;
  }
  if (t.contains('passenger')) return KarryamIcons.user;
  if (t.contains('trip') || t.contains('route')) return KarryamIcons.route;
  if (t.contains('app')) return KarryamIcons.alertc;
  if (t.contains('account') || t.contains('document')) return KarryamIcons.file;
  return KarryamIcons.help;
}

class _CaseCard extends StatelessWidget {
  const _CaseCard({required this.item, required this.onTap});

  final SupportCase item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final where = item.reference.isNotEmpty
        ? item.reference
        : tripWhen(item.createdAt);
    final news = item.unread == 0
        ? ''
        : ' · ${item.unread} new ${item.unread == 1 ? 'reply' : 'replies'}';
    return KarryamCard(
      onTap: onTap,
      padding: EdgeInsets.symmetric(horizontal: 20.kp, vertical: 16.kp),
      child: Row(
        children: [
          KarryamIcon(
            reportIcon(item.subject),
            size: 26.kp,
            color: tokens.textSecondary,
          ),
          SizedBox(width: 14.kp),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.subject,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KarryamType.size(
                    19,
                    weight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                SizedBox(height: 3.kp),
                Text(
                  '$where$news',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KarryamType.size(15, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
          SizedBox(width: 14.kp),
          item.isOpen
              ? const KarryamTag('Open')
              : const KarryamTag('Resolved', kind: KarryamChipKind.neutral),
        ],
      ),
    );
  }
}
