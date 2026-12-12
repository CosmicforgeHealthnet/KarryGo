import 'package:flutter/material.dart';
import '../../../app/vendor_runtime.dart';
import '../../../core/theme/vendor_theme.dart';
import '../../media/ui/vendor_media_screen.dart';
import '../state/catalogue_entries.dart';
import 'dashboard_format.dart';

/// One tappable number in the summary strip; it filters the list.
class CatalogueSummary {
  const CatalogueSummary(this.label, this.count, this.tone);
  final String label;
  final int count;

  /// The tone it filters to, or null for "everything".
  final EntryTone? tone;
}

/// One entry of the header's more menu.
class CatalogueMenuAction {
  const CatalogueMenuAction(this.label, this.icon, this.onTap);
  final String label;
  final IconData icon;
  final VoidCallback onTap;
}

/// The Products and Menu screens: a title with Add, an always-visible
/// search, a summary strip that filters, and items grouped by section.
class CatalogueOverview extends StatefulWidget {
  const CatalogueOverview({
    super.key,
    required this.runtime,
    required this.title,
    required this.searchHint,
    required this.entries,
    required this.statusOf,
    required this.summaries,
    required this.actions,
    required this.onAdd,
    required this.onOpen,
    required this.currency,
    required this.emptyTitle,
    required this.emptyMessage,
    this.typeSwitch,
  });
  final VendorRuntime runtime;
  final String title, searchHint, currency, emptyTitle, emptyMessage;
  final List<CatalogueItem> entries;
  final (String, EntryTone) Function(CatalogueItem) statusOf;
  final List<CatalogueSummary> summaries;
  final List<CatalogueMenuAction> actions;
  final VoidCallback? onAdd;
  final ValueChanged<CatalogueItem> onOpen;
  final Widget? typeSwitch;
  @override
  State<CatalogueOverview> createState() => _CatalogueOverviewState();
}

class _CatalogueOverviewState extends State<CatalogueOverview> {
  String _query = '';
  EntryTone? _tone;
  bool _filtered = false;

  List<CatalogueItem> get _visible {
    final query = _query.trim().toLowerCase();
    return widget.entries.where((e) {
      if (query.isNotEmpty &&
          !e.name.toLowerCase().contains(query) &&
          !e.section.toLowerCase().contains(query)) {
        return false;
      }
      return !_filtered || widget.statusOf(e).$2 == _tone;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final sections = <String, List<CatalogueItem>>{};
    for (final entry in visible..sort(_bySection)) {
      (sections[entry.section] ??= []).add(entry);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context),
        const SizedBox(height: 16),
        _search(context),
        if (widget.typeSwitch != null) ...[
          const SizedBox(height: 14),
          widget.typeSwitch!,
        ],
        if (widget.entries.isNotEmpty) ...[
          const SizedBox(height: 14),
          _summaryStrip(context),
        ],
        if (widget.entries.isEmpty)
          _empty(context, widget.emptyTitle, widget.emptyMessage)
        else if (visible.isEmpty)
          _empty(context, 'Nothing matches', 'Try another search or filter.')
        else
          for (final section in sections.entries) ...[
            _sectionHeader(context, section.key, section.value.length),
            for (final entry in section.value) _row(context, entry),
          ],
      ],
    );
  }

  int _bySection(CatalogueItem a, CatalogueItem b) {
    final order = a.sectionOrder.compareTo(b.sectionOrder);
    if (order != 0) return order;
    final section = a.section.compareTo(b.section);
    return section != 0
        ? section
        : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }

  Widget _header(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          widget.title,
          style: const TextStyle(
            fontSize: 30,
            height: 1.08,
            letterSpacing: -1.4,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      if (widget.onAdd != null)
        FilledButton.icon(
          onPressed: widget.onAdd,
          style: FilledButton.styleFrom(
            // The app theme makes filled buttons full width; this is a pill.
            minimumSize: const Size(0, 40),
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
            shape: const StadiumBorder(),
          ),
          icon: const Icon(Icons.add_rounded, size: 20),
          label: const Text('Add'),
        ),
      if (widget.actions.isNotEmpty)
        PopupMenuButton<int>(
          tooltip: 'More',
          icon: const Icon(Icons.more_vert_rounded),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          onSelected: (i) => widget.actions[i].onTap(),
          itemBuilder: (_) => [
            for (var i = 0; i < widget.actions.length; i++)
              PopupMenuItem(
                value: i,
                child: Row(
                  children: [
                    Icon(widget.actions[i].icon, size: 20),
                    const SizedBox(width: 12),
                    Text(widget.actions[i].label),
                  ],
                ),
              ),
          ],
        ),
    ],
  );

  Widget _search(BuildContext context) => TextField(
    onChanged: (value) => setState(() => _query = value),
    textInputAction: TextInputAction.search,
    decoration: InputDecoration(
      hintText: widget.searchHint,
      prefixIcon: const Icon(Icons.search_rounded),
      filled: true,
      fillColor: Colors.white.forSurface(context),
      contentPadding: const EdgeInsets.symmetric(vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
    ),
  );

  Widget _summaryStrip(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.forSurface(context),
        borderRadius: BorderRadius.circular(18),
      ),
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          for (final summary in widget.summaries)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(() {
                  final same =
                      _filtered == (summary.tone != null) &&
                      _tone == summary.tone;
                  _filtered = !same && summary.tone != null;
                  _tone = _filtered ? summary.tone : null;
                }),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color:
                        (_filtered
                            ? _tone == summary.tone
                            : summary.tone == null)
                        ? _toneColor(
                            context,
                            summary.tone,
                          ).withValues(alpha: .12)
                        : Colors.transparent,
                  ),
                  child: Column(
                    children: [
                      Text(
                        '${summary.count}',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: summary.count > 0 && summary.tone != null
                              ? _toneColor(context, summary.tone)
                              : scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        summary.label,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title, int count) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 26, 4, 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title.toUpperCase(),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );

  Widget _row(BuildContext context, CatalogueItem entry) {
    final scheme = Theme.of(context).colorScheme;
    final (status, tone) = widget.statusOf(entry);
    final color = _toneColor(context, tone);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white.forSurface(context),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => widget.onOpen(entry),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    width: 56,
                    height: 56,
                    child: entry.mediaRef == null
                        ? ColoredBox(
                            color: scheme.surfaceContainerHigh,
                            child: Icon(
                              entry.food
                                  ? Icons.restaurant_menu_rounded
                                  : Icons.shopping_bag_outlined,
                              color: scheme.onSurfaceVariant,
                            ),
                          )
                        : MediaPreview(
                            runtime: widget.runtime,
                            targetType: entry.mediaTarget,
                            targetRef: entry.id,
                            ref: entry.mediaRef!,
                          ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        entry.priceMinor == null
                            ? 'No price yet'
                            : dashboardMoney(entry.priceMinor, widget.currency),
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    status,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty(BuildContext context, String title, String message) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
    child: Column(
      children: [
        Icon(
          Icons.inventory_2_outlined,
          size: 40,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(height: 12),
        Text(
          title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );

  Color _toneColor(BuildContext context, EntryTone? tone) => switch (tone) {
    EntryTone.good => KarryamColors.tealInk.forInk(context),
    EntryTone.low => const Color(0xFF986000).forInk(context),
    EntryTone.out => KarryamColors.error.forInk(context),
    _ => Theme.of(context).colorScheme.onSurfaceVariant,
  };
}
