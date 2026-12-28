import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/karryam_theme.dart';
import '../../../core/widgets/karryam_kit.dart';
import '../data/support_api.dart';

/// Report a problem to support. Pops `true` once filed.
class ReportProblemScreen extends StatefulWidget {
  const ReportProblemScreen({super.key, required this.api, this.tripId});
  final SupportApi api;

  /// The ride this is about, when reported from a trip.
  final String? tripId;

  @override
  State<ReportProblemScreen> createState() => _ReportProblemScreenState();
}

class _ReportProblemScreenState extends State<ReportProblemScreen> {
  static const topics = [
    'Payment or earnings',
    'Passenger behaviour',
    'Trip or route problem',
    'App not working',
    'Account or documents',
    'Something else',
  ];
  String? _topic;
  final _details = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _details.addListener(() => setState(() {}));
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _details.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.report(
        subject: _topic!,
        description: _details.text.trim(),
        tripId: widget.tripId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Thanks. Support will reply in the app.')),
      );
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    final safe = MediaQuery.paddingOf(context);
    final ready = _topic != null && _details.text.trim().length >= 10;
    Widget title(String text) => Padding(
      padding: EdgeInsets.only(top: 24.kp, bottom: 12.kp),
      child: Text(
        text,
        style: KarryamType.h3(tokens.textPrimary).copyWith(fontSize: 22.kp),
      ),
    );
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                28.kp,
                safe.top + 20.kp,
                28.kp,
                24.kp,
              ),
              children: [
                KarryamHeader(
                  'Report a problem',
                  subtitle: widget.tripId == null ? null : 'About this trip',
                ),
                title('What is it about?'),
                KarryamCard(
                  padding: EdgeInsets.symmetric(
                    horizontal: 20.kp,
                    vertical: 2.kp,
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < topics.length; i++)
                        _TopicRow(
                          label: topics[i],
                          selected: _topic == topics[i],
                          divider: i > 0,
                          onTap: () => setState(() => _topic = topics[i]),
                        ),
                    ],
                  ),
                ),
                title('What happened?'),
                GestureDetector(
                  onTap: _focus.requestFocus,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    constraints: BoxConstraints(minHeight: 130.kp),
                    padding: EdgeInsets.symmetric(
                      horizontal: 20.kp,
                      vertical: 18.kp,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.surface,
                      borderRadius: BorderRadius.circular(18.kp),
                      border: Border.all(
                        color: _focus.hasFocus ? tokens.accent : tokens.border,
                      ),
                    ),
                    child: TextField(
                      controller: _details,
                      focusNode: _focus,
                      minLines: 3,
                      maxLines: 8,
                      textCapitalization: TextCapitalization.sentences,
                      cursorColor: tokens.accent,
                      style: KarryamType.size(
                        19,
                        height: 1.45,
                        color: tokens.textPrimary,
                      ),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                        hintText: 'Tell us what happened',
                        hintStyle: KarryamType.size(
                          19,
                          height: 1.45,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
                if (_error != null) ...[
                  SizedBox(height: 14.kp),
                  KarryamNotice(_error!),
                ],
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(28.kp, 0, 28.kp, safe.bottom + 40.kp),
            child: KarryamAction(
              'Send report',
              busy: _busy,
              onPressed: ready ? _submit : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _TopicRow extends StatelessWidget {
  const _TopicRow({
    required this.label,
    required this.selected,
    required this.divider,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool divider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KarryamDesignTokens.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(vertical: 15.kp),
          decoration: BoxDecoration(
            border: divider
                ? Border(top: BorderSide(color: tokens.border))
                : null,
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 24.kp,
                height: 24.kp,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? tokens.accent : tokens.line2,
                    width: selected ? 7.kp : 2.kp,
                  ),
                ),
              ),
              SizedBox(width: 16.kp),
              Expanded(
                child: Text(
                  label,
                  style: KarryamType.size(
                    19,
                    weight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
