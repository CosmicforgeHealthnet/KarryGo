import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/vendor_runtime.dart';
import '../../../core/contracts/vendor_contract.dart';
import '../../../core/network/vendor_command.dart';
import '../../../core/ui/vendor_toast.dart';
import '../../dashboard/state/catalogue_entries.dart';
import '../../dashboard/ui/home_sample.dart';
import '../../media/ui/vendor_media_screen.dart';
import '../../onboarding/data/document_upload_client.dart';
import '../../orders/ui/order_design.dart' show orderPage;
import 'item_modifier_screen.dart';

// ===================== Look =====================

class _M {
  _M(BuildContext context)
    : dark = Theme.of(context).brightness == Brightness.dark;
  final bool dark;
  Color get ink => dark ? const Color(0xFFF2F2F3) : const Color(0xFF092339);
  Color get muted => dark ? const Color(0xFFBABDC3) : const Color(0xFF586B76);
  Color get line => dark ? const Color(0xFF43464D) : const Color(0xFFE3E4E8);
  Color get card => dark ? const Color(0xFF202124) : Colors.white;
  Color get canvas => dark ? const Color(0xFF141517) : const Color(0xFFF8FAF8);
  Color get teal => dark ? const Color(0xFF45D7C4) : const Color(0xFF00808A);
  Color get tint => dark ? const Color(0xFF173430) : const Color(0xFFE2F2F3);
  Color get amber => dark ? const Color(0xFFF5B85C) : const Color(0xFFB45309);
  Color get red => dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
  Color get onTeal => dark ? const Color(0xFF06201D) : Colors.white;
  TextStyle t(double size, {FontWeight w = FontWeight.w400, Color? c}) =>
      TextStyle(fontSize: size, fontWeight: w, color: c ?? ink, height: 1.3);
  BoxDecoration box() => BoxDecoration(
    color: card,
    borderRadius: BorderRadius.circular(20),
    boxShadow: dark
        ? null
        : const [
            BoxShadow(
              color: Color(0x0F000000),
              blurRadius: 16,
              offset: Offset(0, 4),
            ),
          ],
  );
}

String menuMoney(int? minor) {
  if (minor == null) return 'No price';
  final naira = minor / 100;
  final whole = naira.truncate();
  final digits = whole.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  final kobo = ((naira - whole) * 100).round();
  return '₦$digits${kobo == 0 ? '' : '.${kobo.toString().padLeft(2, '0')}'}';
}

int? parseNaira(String text) {
  final clean = text.replaceAll(RegExp(r'[^0-9.]'), '');
  if (clean.isEmpty) return null;
  final value = double.tryParse(clean);
  return value == null ? null : (value * 100).round();
}

// ===================== Data =====================

/// The food catalogue in the vendor's terms. Menus and drafts are handled
/// here so the vendor never meets them: a menu is created and published
/// when needed, and new dishes are published as they are added.
class MenuKit {
  MenuKit(this.runtime);
  final VendorRuntime runtime;

  Future<JsonObject> _food(
    String method,
    String path, {
    Map<String, String> params = const {},
    Map<String, String> query = const {},
    JsonObject? body,
  }) async => (await runtime.backend.foodCatalogueApi.request(
    method,
    path,
    pathParameters: params,
    query: query,
    body: body == null ? null : VendorPayload(body),
    command: method == 'GET' ? null : VendorCommand.create(),
  )).object;

  static List<JsonObject> _list(Object? data, String key) {
    final list = data is List ? data : (data is Map ? data[key] : null);
    return list is List ? list.map(jsonObject).toList() : [];
  }

  /// The branch's live menu, creating and publishing "Main menu" if the
  /// branch has none yet.
  Future<String> ensureMenu(String branchId, List<JsonObject> menus) async {
    final live = menus.where((m) => m['status'] != 'ARCHIVED').toList();
    final active = live.where((m) => m['status'] == 'ACTIVE').firstOrNull;
    if (active != null) return active['id'].toString();
    var menu = live.firstOrNull;
    if (menu == null) {
      JsonObject? created;
      for (final type in const ['RESTAURANT', 'FAST_FOOD']) {
        try {
          created = await _food(
            'POST',
            '/api/v1/vendor/food/menus',
            body: {
              'branch_id': branchId,
              'capability_type': type,
              'name': 'Main menu',
              'description': '',
            },
          );
          break;
        } catch (_) {
          if (type == 'FAST_FOOD') rethrow;
        }
      }
      menu = created!;
    }
    final id = menu['id'].toString();
    try {
      await _food(
        'POST',
        '/api/v1/vendor/food/menus/{menuId}/activate',
        params: {'menuId': id},
        body: {'expected_version': (menu['version'] as num?)?.toInt() ?? 1},
      );
    } catch (_) {
      // Publishing needs an active business and branch; the dish is still
      // saved and goes live when they are.
    }
    return id;
  }

  Future<List<JsonObject>> sections(String menuId) async => _list(
    await _food(
      'GET',
      '/api/v1/vendor/food/menus/{menuId}/sections',
      params: {'menuId': menuId},
    ),
    'sections',
  ).where((s) => s['status'] != 'ARCHIVED').toList();

  Future<String> addSection(String menuId, String name) async => (await _food(
    'POST',
    '/api/v1/vendor/food/menus/{menuId}/sections',
    params: {'menuId': menuId},
    body: {'name': name, 'description': ''},
  ))['id'].toString();

  Future<void> renameSection(String menuId, JsonObject section, String name) =>
      _food(
        'PATCH',
        '/api/v1/vendor/food/menus/{menuId}/sections/{sectionId}',
        params: {'menuId': menuId, 'sectionId': section['id'].toString()},
        body: {'name': name, 'expected_version': section['version']},
      );

  Future<void> reorderSections(String menuId, List<String> ids) => _food(
    'POST',
    '/api/v1/vendor/food/menus/{menuId}/sections/reorder',
    params: {'menuId': menuId},
    body: {'ordered_ids': ids},
  );

  Future<JsonObject> item(String itemId) => _food(
    'GET',
    '/api/v1/vendor/food/items/{itemId}',
    params: {'itemId': itemId},
  );

  /// Adds a dish and publishes it, with its sizes, extras and photo.
  Future<String> addDish({
    required String menuId,
    required String sectionId,
    required String name,
    required int priceMinor,
    String description = '',
    List<(String, int?)> sizes = const [],
    List<String> extras = const [],
    (Uint8List, String, String)? photo,
  }) async {
    final created = await _food(
      'POST',
      '/api/v1/vendor/food/menus/{menuId}/sections/{sectionId}/items',
      params: {'menuId': menuId, 'sectionId': sectionId},
      body: {
        'name': name,
        'description': description,
        'base_price_minor': priceMinor,
        'dietary_codes': <String>[],
        'allergen_codes': <String>[],
      },
    );
    final id = created['id'].toString();
    var version = (created['version'] as num?)?.toInt() ?? 1;
    final live = await _food(
      'PATCH',
      '/api/v1/vendor/food/items/{itemId}',
      params: {'itemId': id},
      body: {'status': 'ACTIVE', 'expected_version': version},
    );
    version = (live['version'] as num?)?.toInt() ?? version + 1;
    for (final (sizeName, price) in sizes) {
      await _food(
        'POST',
        '/api/v1/vendor/food/items/{itemId}/variants',
        params: {'itemId': id},
        body: {'name': sizeName, 'price_override_minor': ?price},
      );
    }
    for (final group in extras) {
      await _food(
        'PUT',
        '/api/v1/vendor/food/items/{itemId}/modifier-groups/{groupId}',
        params: {'itemId': id, 'groupId': group},
      );
    }
    if (photo != null) {
      try {
        final ref = await uploadPhoto('FOOD_ITEM', id, photo);
        final fresh = await item(id);
        await _food(
          'PUT',
          '/api/v1/vendor/food/items/{itemId}/media',
          params: {'itemId': id},
          body: {
            'expected_version': fresh['version'],
            'media': [
              {'media_ref': ref, 'is_primary': true},
            ],
          },
        );
      } catch (_) {
        // The dish is saved; the photo can be added from its page.
      }
    }
    return id;
  }

  Future<void> updateDish(String itemId, JsonObject changes) async {
    final now = await item(itemId);
    await _food(
      'PATCH',
      '/api/v1/vendor/food/items/{itemId}',
      params: {'itemId': itemId},
      body: {...changes, 'expected_version': now['version']},
    );
  }

  Future<void> removeDish(String itemId) async {
    final now = await item(itemId);
    await _food(
      'POST',
      '/api/v1/vendor/food/items/{itemId}/archive',
      params: {'itemId': itemId},
      body: {'expected_version': now['version']},
    );
  }

  Future<void> setAvailable(String itemId, bool available) async {
    final now = await _food(
      'GET',
      '/api/v1/vendor/food/items/{itemId}/availability',
      params: {'itemId': itemId},
    );
    await _food(
      'PUT',
      '/api/v1/vendor/food/items/{itemId}/availability',
      params: {'itemId': itemId},
      body: {
        'status': available ? 'AVAILABLE' : 'SOLD_OUT',
        'expected_version': (now['version'] as num?)?.toInt() ?? 0,
      },
    );
  }

  Future<List<JsonObject>> variants(String itemId) async => _list(
    await _food(
      'GET',
      '/api/v1/vendor/food/items/{itemId}/variants',
      params: {'itemId': itemId},
    ),
    'variants',
  ).where((v) => v['status'] != 'ARCHIVED').toList();

  Future<void> addSize(String itemId, String name, int? price) => _food(
    'POST',
    '/api/v1/vendor/food/items/{itemId}/variants',
    params: {'itemId': itemId},
    body: {'name': name, 'price_override_minor': ?price},
  );

  Future<List<JsonObject>> extrasGroups() async => _list(
    await _food(
      'GET',
      '/api/v1/vendor/food/modifier-groups',
      query: const {'limit': '100'},
    ),
    'modifier_groups',
  ).where((g) => g['status'] != 'ARCHIVED').toList();

  /// "Choose a side": a group and its options, in one go.
  Future<String> addExtras(
    String name,
    int maxPick,
    List<(String, int)> options,
  ) async {
    final group = await _food(
      'POST',
      '/api/v1/vendor/food/modifier-groups',
      body: {
        'name': name,
        'description': '',
        'min_select': 0,
        'max_select': maxPick,
      },
    );
    final id = group['id'].toString();
    for (final (option, price) in options) {
      await _food(
        'POST',
        '/api/v1/vendor/food/modifier-groups/{groupId}/modifiers',
        params: {'groupId': id},
        body: {'name': option, 'price_delta_minor': price},
      );
    }
    return id;
  }

  /// Uploads one photo for a dish or product and returns its media ref.
  Future<String> uploadPhoto(
    String targetType,
    String targetRef,
    (Uint8List, String, String) photo,
  ) async {
    final (bytes, fileName, mime) = photo;
    final target = {'target_type': targetType, 'target_ref': targetRef};
    final grant = (await runtime.backend.businessApi.request(
      'POST',
      '/api/v1/vendor/media/uploads',
      body: VendorPayload({
        ...target,
        'file_name': fileName,
        'mime_type': mime,
        'byte_size': bytes.length,
      }),
      command: VendorCommand.create(),
    )).object;
    await DocumentUploadClient().upload(
      grant,
      bytes,
      mime,
      transport: runtime.mockUploadTransport,
    );
    final ref = grant['media_ref'].toString();
    for (var i = 0; i < 12; i++) {
      final status = (await runtime.backend.businessApi.request(
        'GET',
        '/api/v1/vendor/media/objects/{mediaRef}',
        pathParameters: {'mediaRef': ref},
        query: target,
      )).object;
      if (status['usable'] == true) break;
      await Future<void>.delayed(const Duration(milliseconds: 1200));
    }
    return ref;
  }
}

/// Lets the vendor pick a photo: bytes, file name and type, or null.
Future<(Uint8List, String, String)?> pickMenuPhoto() async {
  final file = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
    withData: true,
  );
  final picked = file?.files.single;
  if (picked?.bytes == null) return null;
  final mime = switch (picked!.extension?.toLowerCase()) {
    'png' => 'image/png',
    'webp' => 'image/webp',
    _ => 'image/jpeg',
  };
  if (picked.bytes!.length > 10 * 1024 * 1024) return null;
  return (picked.bytes!, picked.name, mime);
}

// ===================== List =====================

/// The Menu (or Products) tab: a calm list grouped by category, with the
/// everyday jobs on each row: switch a dish off when it runs out, or change
/// a product's stock.
class MenuListView extends StatefulWidget {
  const MenuListView({
    super.key,
    required this.runtime,
    required this.food,
    required this.entries,
    required this.onAdd,
    required this.onOpen,
    this.onToggle,
    this.onStockTap,
    this.isCounted,
    this.onCategories,
    this.onExtras,
    this.typeSwitch,
  });
  final VendorRuntime runtime;
  final bool food;
  final List<CatalogueItem> entries;
  final VoidCallback? onAdd;
  final ValueChanged<CatalogueItem> onOpen;
  final Future<bool> Function(CatalogueItem, bool available)? onToggle;
  final ValueChanged<CatalogueItem>? onStockTap;

  /// Whether a shop product's stock is counted; uncounted ones get a switch.
  final bool Function(CatalogueItem)? isCounted;
  final VoidCallback? onCategories, onExtras;
  final Widget? typeSwitch;
  @override
  State<MenuListView> createState() => _MenuListViewState();
}

class _MenuListViewState extends State<MenuListView> {
  String _query = '';
  bool _searching = false;
  String? _category;
  bool _soldOutOnly = false;
  final Map<String, bool> _override = {};
  final Set<String> _busy = {};

  bool _available(CatalogueItem e) =>
      _override[e.id] ?? e.tone != EntryTone.out;

  Future<void> _toggle(CatalogueItem e, bool on) async {
    if (_busy.contains(e.id) || widget.onToggle == null) return;
    HapticFeedback.selectionClick();
    setState(() {
      _busy.add(e.id);
      _override[e.id] = on;
    });
    final ok = await widget.onToggle!(e, on);
    if (!mounted) return;
    setState(() {
      _busy.remove(e.id);
      if (!ok) _override[e.id] = !on;
    });
    if (!ok) {
      showVendorToast(context, 'Couldn’t update ${e.name}. Try again.');
    } else {
      showVendorToast(
        context,
        on ? '${e.name} is available again' : '${e.name} is sold out',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final q = _query.trim().toLowerCase();
    final sections = <String>[];
    for (final e in [
      ...widget.entries,
    ]..sort((a, b) => a.sectionOrder.compareTo(b.sectionOrder))) {
      if (!sections.contains(e.section)) sections.add(e.section);
    }
    final soldOut = widget.entries.where((e) => !_available(e)).length;
    final visible = widget.entries.where((e) {
      if (q.isNotEmpty && !e.name.toLowerCase().contains(q)) return false;
      if (_category != null && e.section != _category) return false;
      if (_soldOutOnly && _available(e)) return false;
      return true;
    }).toList();
    final grouped = <String, List<CatalogueItem>>{};
    for (final s in sections) {
      final rows = visible.where((e) => e.section == s).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      if (rows.isNotEmpty) grouped[s] = rows;
    }
    final noun = widget.food ? 'dish' : 'product';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Title, search, more and Add.
        Row(
          children: [
            Expanded(
              child: Text(
                widget.food ? 'Menu' : 'Products',
                style: m
                    .t(28, w: FontWeight.w700)
                    .copyWith(letterSpacing: -.8, height: 1.1),
              ),
            ),
            IconButton(
              tooltip: _searching ? 'Close search' : 'Search',
              onPressed: () => setState(() {
                _searching = !_searching;
                if (!_searching) _query = '';
              }),
              icon: Icon(
                _searching ? Icons.close_rounded : Icons.search_rounded,
                color: m.ink,
              ),
            ),
            if (widget.onCategories != null || widget.onExtras != null)
              PopupMenuButton<String>(
                tooltip: 'More',
                icon: Icon(Icons.more_horiz_rounded, color: m.ink),
                onSelected: (v) => v == 'categories'
                    ? widget.onCategories?.call()
                    : widget.onExtras?.call(),
                itemBuilder: (_) => [
                  if (widget.onCategories != null)
                    const PopupMenuItem(
                      value: 'categories',
                      child: Text('Categories'),
                    ),
                  if (widget.onExtras != null)
                    const PopupMenuItem(value: 'extras', child: Text('Extras')),
                ],
              ),
            if (widget.onAdd != null) ...[
              const SizedBox(width: 4),
              Tooltip(
                message: widget.food ? 'Add a dish' : 'Add a product',
                child: Material(
                  color: m.teal,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: widget.onAdd,
                    child: SizedBox.square(
                      dimension: 42,
                      child: Icon(Icons.add_rounded, color: m.onTeal, size: 24),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        if (widget.entries.isNotEmpty) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                '${widget.entries.length} $noun${widget.entries.length == 1 ? '' : (widget.food ? 'es' : 's')}',
                style: m.t(14, c: m.muted),
              ),
              if (soldOut > 0) ...[
                Text(' · ', style: m.t(14, c: m.muted)),
                InkWell(
                  onTap: () => setState(() => _soldOutOnly = !_soldOutOnly),
                  borderRadius: BorderRadius.circular(6),
                  child: Text(
                    _soldOutOnly ? 'Show all' : '$soldOut sold out',
                    style: m.t(14, w: FontWeight.w600, c: m.amber),
                  ),
                ),
              ],
            ],
          ),
        ],
        if (_searching) ...[
          const SizedBox(height: 12),
          TextField(
            autofocus: true,
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: widget.food ? 'Search dishes' : 'Search products',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              filled: true,
              fillColor: m.card,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: m.line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: m.line),
              ),
            ),
          ),
        ],
        if (widget.typeSwitch != null) ...[
          const SizedBox(height: 12),
          widget.typeSwitch!,
        ],
        if (sections.length > 1) ...[
          const SizedBox(height: 14),
          SizedBox(
            height: 38,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final s in [null, ...sections])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(s ?? 'All'),
                      selected: _category == s,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _category = s),
                      selectedColor: m.teal,
                      labelStyle: m.t(
                        14,
                        w: FontWeight.w600,
                        c: _category == s ? m.onTeal : m.ink,
                      ),
                      backgroundColor: m.card,
                      side: BorderSide(color: _category == s ? m.teal : m.line),
                      shape: const StadiumBorder(),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (widget.entries.isNotEmpty &&
            soldOut == widget.entries.length &&
            widget.food)
          Container(
            margin: const EdgeInsets.only(top: 14),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: m.amber.withValues(alpha: m.dark ? .16 : .09),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              'Everything is sold out, so customers can’t order.',
              style: m.t(14, w: FontWeight.w500),
            ),
          ),
        if (widget.entries.isEmpty)
          _MenuEmpty(food: widget.food, onAdd: widget.onAdd)
        else if (grouped.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 56),
            child: Column(
              children: [
                Text('No matches', style: m.t(17, w: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(
                  'Try another name or category.',
                  style: m.t(14, c: m.muted),
                ),
              ],
            ),
          )
        else
          for (final section in grouped.entries) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 24, 2, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      section.key,
                      style: m.t(16, w: FontWeight.w700),
                    ),
                  ),
                  Text('${section.value.length}', style: m.t(14, c: m.muted)),
                ],
              ),
            ),
            Container(
              decoration: m.box(),
              clipBehavior: Clip.antiAlias,
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  children: [
                    for (var i = 0; i < section.value.length; i++) ...[
                      if (i > 0) Divider(height: 1, indent: 84, color: m.line),
                      _row(context, m, section.value[i]),
                    ],
                  ],
                ),
              ),
            ),
          ],
      ],
    );
  }

  Widget _row(BuildContext context, _M m, CatalogueItem e) {
    final available = _available(e);
    final counted = !widget.food && (widget.isCounted?.call(e) ?? false);
    final sample = e.row['sample_photo']?.toString();
    Widget photo;
    if (sample != null) {
      photo = Image.asset(sample, fit: BoxFit.cover);
    } else if (e.mediaRef != null) {
      photo = IgnorePointer(
        child: MediaPreview(
          runtime: widget.runtime,
          targetType: e.mediaTarget,
          targetRef: e.id,
          ref: e.mediaRef!,
        ),
      );
    } else {
      photo = Container(
        decoration: BoxDecoration(
          border: Border.all(color: m.line, width: 1.5),
          borderRadius: BorderRadius.circular(14),
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_a_photo_outlined, size: 18, color: m.teal),
            const SizedBox(height: 2),
            Text(
              'Photo',
              style: m.t(10.5, w: FontWeight.w600, c: m.teal),
            ),
          ],
        ),
      );
    }
    final (stockText, stockTone) = (e.status, e.tone);
    return InkWell(
      onTap: () => widget.onOpen(e),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          children: [
            Opacity(
              opacity: available ? 1 : .45,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox.square(
                  dimension: 58,
                  child: ColoredBox(
                    color: e.mediaRef == null && sample == null
                        ? Colors.transparent
                        : m.tint,
                    child: photo,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: m.t(
                      15.5,
                      w: FontWeight.w600,
                      c: available ? m.ink : m.muted,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Text(menuMoney(e.priceMinor), style: m.t(14, c: m.muted)),
                      if (!counted && !available) ...[
                        Text(' · ', style: m.t(14, c: m.muted)),
                        Text(
                          'Sold out',
                          style: m.t(13.5, w: FontWeight.w600, c: m.amber),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            if (!counted)
              _busy.contains(e.id)
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : MenuSwitch(
                      value: available,
                      onChanged: (v) => _toggle(e, v),
                    )
            else
              InkWell(
                onTap: widget.onStockTap == null
                    ? null
                    : () => widget.onStockTap!(e),
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 2, 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 104),
                        child: Text(
                          stockText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: m.t(
                            14,
                            w: FontWeight.w700,
                            c: switch (stockTone) {
                              EntryTone.out => m.red,
                              EntryTone.low => m.amber,
                              _ => m.ink,
                            },
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: m.muted,
                        size: 20,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MenuEmpty extends StatelessWidget {
  const _MenuEmpty({required this.food, this.onAdd});
  final bool food;
  final VoidCallback? onAdd;
  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 48, 16, 24),
      child: Column(
        children: [
          Container(
            width: 104,
            height: 104,
            decoration: BoxDecoration(color: m.tint, shape: BoxShape.circle),
            child: Icon(
              food ? Icons.restaurant_menu_rounded : Icons.storefront_outlined,
              size: 46,
              color: m.teal,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            food ? 'Add your first dish' : 'Add your first product',
            style: m.t(19, w: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            food
                ? 'A photo, a name and a price. Your menu goes live as soon as you add it.'
                : 'A photo, a name, a price and how many you have.',
            textAlign: TextAlign.center,
            style: m.t(14.5, c: m.muted).copyWith(height: 1.45),
          ),
          if (onAdd != null) ...[
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onAdd,
              style: FilledButton.styleFrom(
                backgroundColor: m.teal,
                foregroundColor: m.onTeal,
                minimumSize: const Size(220, 50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.add_a_photo_outlined, size: 20),
              label: Text(food ? 'Add a dish' : 'Add a product'),
            ),
          ],
        ],
      ),
    );
  }
}

// ===================== Add a dish =====================

/// One sheet for a new dish: photo, name, price and category up front;
/// description, sizes and extras folded away until wanted.
Future<bool> showAddDishSheet(
  BuildContext context, {
  required VendorRuntime runtime,
  required String branchId,
  required List<JsonObject> menus,
}) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) =>
          _AddDish(runtime: runtime, branchId: branchId, menus: menus),
    ) ??
    false;

class _AddDish extends StatefulWidget {
  const _AddDish({
    required this.runtime,
    required this.branchId,
    required this.menus,
  });
  final VendorRuntime runtime;
  final String branchId;
  final List<JsonObject> menus;
  @override
  State<_AddDish> createState() => _AddDishState();
}

class _AddDishState extends State<_AddDish> {
  late final kit = MenuKit(widget.runtime);
  final _name = TextEditingController();
  final _price = TextEditingController();
  final _about = TextEditingController();
  (Uint8List, String, String)? _photo;
  String? _menuId;
  List<JsonObject> _sections = [];
  String? _section;
  List<JsonObject> _groups = [];
  final Set<String> _extras = {};
  final List<(TextEditingController, TextEditingController)> _sizes = [];
  bool _more = false, _loading = true, _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (HomeSample.on) {
      setState(() {
        _sections = [
          {'id': 's1', 'name': 'Main meals'},
          {'id': 's2', 'name': 'Sides'},
          {'id': 's3', 'name': 'Drinks'},
        ];
        _section = 's1';
        _loading = false;
      });
      return;
    }
    try {
      final menuId = await kit.ensureMenu(widget.branchId, widget.menus);
      final sections = await kit.sections(menuId);
      final groups = await kit.extrasGroups().catchError((_) => <JsonObject>[]);
      if (!mounted) return;
      setState(() {
        _menuId = menuId;
        _sections = sections;
        _section = sections.firstOrNull?['id']?.toString();
        _groups = groups;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Couldn’t open your menu. Check your connection.';
        });
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _about.dispose();
    for (final (a, b) in _sizes) {
      a.dispose();
      b.dispose();
    }
    super.dispose();
  }

  Future<void> _newCategory() async {
    final name = await _askText(context, 'New category', 'e.g. Rice dishes');
    if (name == null || name.trim().length < 2) return;
    if (HomeSample.on) {
      setState(() {
        final id = 's${_sections.length + 1}';
        _sections = [
          ..._sections,
          {'id': id, 'name': name.trim()},
        ];
        _section = id;
      });
      return;
    }
    try {
      final id = await kit.addSection(_menuId!, name.trim());
      if (!mounted) return;
      setState(() {
        _sections = [
          ..._sections,
          {'id': id, 'name': name.trim()},
        ];
        _section = id;
      });
    } catch (_) {
      if (mounted) showVendorToast(context, 'Couldn’t add that category.');
    }
  }

  Future<void> _newExtras() async {
    final made = await showModalBottomSheet<(String, int, List<(String, int)>)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => const _ExtrasForm(),
    );
    if (made == null || HomeSample.on) return;
    try {
      final id = await kit.addExtras(made.$1, made.$2, made.$3);
      if (!mounted) return;
      setState(() {
        _groups = [
          ..._groups,
          {'id': id, 'name': made.$1},
        ];
        _extras.add(id);
      });
    } catch (_) {
      if (mounted) showVendorToast(context, 'Couldn’t save those extras.');
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final price = parseNaira(_price.text);
    if (name.length < 2 || price == null || _section == null) {
      setState(
        () => _error = name.length < 2
            ? 'Give the dish a name.'
            : price == null
            ? 'Add a price.'
            : 'Choose a category.',
      );
      return;
    }
    if (HomeSample.on) {
      showVendorToast(context, 'Sample menu. Nothing was saved.');
      Navigator.pop(context, false);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await kit.addDish(
        menuId: _menuId!,
        sectionId: _section!,
        name: name,
        priceMinor: price,
        description: _about.text.trim(),
        sizes: [
          for (final (n, p) in _sizes)
            if (n.text.trim().isNotEmpty) (n.text.trim(), parseNaira(p.text)),
        ],
        extras: _extras.toList(),
        photo: _photo,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Couldn’t add the dish. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    InputDecoration field(String hint, {String? prefix}) => InputDecoration(
      hintText: hint,
      prefixText: prefix,
      filled: true,
      fillColor: m.dark ? const Color(0xFF282A2D) : const Color(0xFFF4F6F7),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .88,
        child: Column(
          children: [
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                      children: [
                        Text('New dish', style: m.t(22, w: FontWeight.w700)),
                        const SizedBox(height: 16),
                        // Photo first: it sells the dish.
                        InkWell(
                          onTap: () async {
                            final p = await pickMenuPhoto();
                            if (p != null && mounted) {
                              setState(() => _photo = p);
                            }
                          },
                          borderRadius: BorderRadius.circular(18),
                          child: Container(
                            height: 170,
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              color: m.tint.withValues(alpha: .6),
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: _photo != null
                                ? Image.memory(_photo!.$1, fit: BoxFit.cover)
                                : Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.add_a_photo_outlined,
                                        color: m.teal,
                                        size: 30,
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        'Add a photo',
                                        style: m.t(15, w: FontWeight.w700),
                                      ),
                                      Text(
                                        'Dishes with a photo sell more',
                                        style: m.t(13, c: m.muted),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _name,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: field('Dish name'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _price,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: field('Price', prefix: '₦ '),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          'Category',
                          style: m.t(13.5, w: FontWeight.w600, c: m.muted),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final s in _sections)
                              ChoiceChip(
                                label: Text(s['name'].toString()),
                                selected: _section == s['id'].toString(),
                                showCheckmark: false,
                                selectedColor: m.teal,
                                labelStyle: m.t(
                                  14,
                                  w: FontWeight.w600,
                                  c: _section == s['id'].toString()
                                      ? m.onTeal
                                      : m.ink,
                                ),
                                onSelected: (_) => setState(
                                  () => _section = s['id'].toString(),
                                ),
                              ),
                            ActionChip(
                              avatar: Icon(Icons.add_rounded, color: m.teal),
                              label: const Text('New'),
                              onPressed: _newCategory,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: () => setState(() => _more = !_more),
                          style: TextButton.styleFrom(
                            foregroundColor: m.teal,
                            padding: EdgeInsets.zero,
                          ),
                          icon: Icon(
                            _more
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                          ),
                          label: const Text('Description, sizes and extras'),
                        ),
                        if (_more) ...[
                          TextField(
                            controller: _about,
                            maxLines: 3,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: field('What makes it good? (optional)'),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            'Sizes',
                            style: m.t(13.5, w: FontWeight.w600, c: m.muted),
                          ),
                          for (final (n, p) in _sizes)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: TextField(
                                      controller: n,
                                      decoration: field('e.g. Large'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    flex: 2,
                                    child: TextField(
                                      controller: p,
                                      keyboardType: TextInputType.number,
                                      decoration: field('Price', prefix: '₦ '),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          TextButton.icon(
                            onPressed: () => setState(
                              () => _sizes.add((
                                TextEditingController(),
                                TextEditingController(),
                              )),
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: m.teal,
                            ),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Add a size'),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Extras',
                            style: m.t(13.5, w: FontWeight.w600, c: m.muted),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final g in _groups)
                                FilterChip(
                                  label: Text(g['name'].toString()),
                                  selected: _extras.contains(
                                    g['id'].toString(),
                                  ),
                                  selectedColor: m.tint,
                                  checkmarkColor: m.teal,
                                  onSelected: (on) => setState(
                                    () => on
                                        ? _extras.add(g['id'].toString())
                                        : _extras.remove(g['id'].toString()),
                                  ),
                                ),
                              ActionChip(
                                avatar: Icon(Icons.add_rounded, color: m.teal),
                                label: const Text('New extras'),
                                onPressed: _newExtras,
                              ),
                            ],
                          ),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 14),
                          Text(_error!, style: m.t(14, c: m.red)),
                        ],
                      ],
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: FilledButton(
                  onPressed: _saving || _loading ? null : _save,
                  style: FilledButton.styleFrom(
                    backgroundColor: m.teal,
                    foregroundColor: m.onTeal,
                    minimumSize: const Size.fromHeight(54),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  child: _saving
                      ? SizedBox.square(
                          dimension: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: m.onTeal,
                          ),
                        )
                      : const Text('Add to menu'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Choose a side · pick 1 · Plantain +₦500, Coleslaw +₦300".
class _ExtrasForm extends StatefulWidget {
  const _ExtrasForm();
  @override
  State<_ExtrasForm> createState() => _ExtrasFormState();
}

class _ExtrasFormState extends State<_ExtrasForm> {
  final _name = TextEditingController();
  int _pick = 1;
  final List<(TextEditingController, TextEditingController)> _options = [
    (TextEditingController(), TextEditingController()),
    (TextEditingController(), TextEditingController()),
  ];

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    InputDecoration field(String hint, {String? prefix}) => InputDecoration(
      hintText: hint,
      prefixText: prefix,
      filled: true,
      fillColor: m.dark ? const Color(0xFF282A2D) : const Color(0xFFF4F6F7),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('New extras', style: m.t(20, w: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              'A choice customers make, like a side or a drink.',
              style: m.t(14, c: m.muted),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.sentences,
              decoration: field('e.g. Choose a side'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text('Customers can pick up to', style: m.t(14.5)),
                const Spacer(),
                IconButton(
                  onPressed: _pick > 1 ? () => setState(() => _pick--) : null,
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                ),
                Text('$_pick', style: m.t(16, w: FontWeight.w700)),
                IconButton(
                  onPressed: () => setState(() => _pick++),
                  icon: Icon(Icons.add_circle_outline_rounded, color: m.teal),
                ),
              ],
            ),
            for (final (n, p) in _options)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: n,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: field('e.g. Plantain'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: p,
                        keyboardType: TextInputType.number,
                        decoration: field('Extra', prefix: '+₦ '),
                      ),
                    ),
                  ],
                ),
              ),
            TextButton.icon(
              onPressed: () => setState(
                () => _options.add((
                  TextEditingController(),
                  TextEditingController(),
                )),
              ),
              style: TextButton.styleFrom(foregroundColor: m.teal),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add an option'),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () {
                final options = [
                  for (final (n, p) in _options)
                    if (n.text.trim().isNotEmpty)
                      (n.text.trim(), parseNaira(p.text) ?? 0),
                ];
                if (_name.text.trim().length < 2 || options.isEmpty) return;
                Navigator.pop(context, (
                  _name.text.trim(),
                  _pick.clamp(1, options.length),
                  options,
                ));
              },
              style: FilledButton.styleFrom(
                backgroundColor: m.teal,
                foregroundColor: m.onTeal,
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const Text('Save extras'),
            ),
          ],
        ),
      ),
    );
  }
}

Future<String?> _askText(
  BuildContext context,
  String title,
  String hint, {
  String initial = '',
  bool money = false,
}) {
  final text = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: text,
        autofocus: true,
        keyboardType: money
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          hintText: hint,
          prefixText: money ? '₦ ' : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, text.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}

// ===================== Dish page =====================

/// One calm page for a dish: its photo, name, price and availability, then
/// sizes, extras and description, each edited in place.
class DishScreen extends StatefulWidget {
  const DishScreen({super.key, required this.runtime, required this.entry});
  final VendorRuntime runtime;
  final CatalogueItem entry;
  @override
  State<DishScreen> createState() => _DishScreenState();
}

class _DishScreenState extends State<DishScreen> {
  late final kit = MenuKit(widget.runtime);
  late JsonObject _item = widget.entry.row;
  late bool _available = widget.entry.tone != EntryTone.out;
  List<JsonObject> _sizes = [];
  bool _changed = false, _busy = false;
  bool get _sample => HomeSample.on || widget.entry.id.startsWith('sample');

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_sample) return;
    try {
      final fresh = await kit.item(widget.entry.id);
      final sizes = await kit.variants(widget.entry.id);
      if (mounted) {
        setState(() {
          _item = fresh;
          _sizes = sizes;
        });
      }
    } catch (_) {}
  }

  Future<void> _change(JsonObject fields, String done) async {
    if (_sample) {
      showVendorToast(context, 'Sample menu. Nothing was saved.');
      return;
    }
    setState(() => _busy = true);
    try {
      await kit.updateDish(widget.entry.id, fields);
      _changed = true;
      await _load();
      if (mounted) showVendorToast(context, done);
    } catch (_) {
      if (mounted) showVendorToast(context, 'Couldn’t save. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _photo() async {
    if (_sample) {
      showVendorToast(context, 'Sample menu. Nothing was saved.');
      return;
    }
    final media = (_item['media'] as List? ?? const [])
        .map(jsonObject)
        .toList();
    await vendorMedia(
      context,
      runtime: widget.runtime,
      targetType: 'FOOD_ITEM',
      targetRef: widget.entry.id,
      entries: media,
      save: (entries) async {
        final fresh = await kit.item(widget.entry.id);
        return MediaSave(
          widget.runtime.backend.foodCatalogueApi,
          'PUT',
          '/api/v1/vendor/food/items/{itemId}/media',
          {'itemId': widget.entry.id},
          {
            'expected_version': fresh['version'],
            'media': [
              for (var i = 0; i < entries.length; i++)
                {'media_ref': entries[i]['media_ref'], 'is_primary': i == 0},
            ],
          },
        );
      },
    );
    _changed = true;
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final price = (_item['base_price_minor'] as num?)?.toInt();
    final about = (_item['description'] ?? '').toString();
    final sample = widget.entry.row['sample_photo']?.toString();
    final ref = widget.entry.mediaRef;
    Widget row(String label, String value, VoidCallback onTap) => InkWell(
      onTap: _busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            SizedBox(
              width: 96,
              child: Text(label, style: m.t(14, c: m.muted)),
            ),
            Expanded(
              child: Text(value, style: m.t(_Type.value, w: FontWeight.w500)),
            ),
            Icon(Icons.chevron_right_rounded, size: 20, color: m.muted),
          ],
        ),
      ),
    );
    return PopScope(
      onPopInvokedWithResult: (_, _) {},
      child: Scaffold(
        backgroundColor: m.canvas,
        appBar: AppBar(
          backgroundColor: m.canvas,
          surfaceTintColor: Colors.transparent,
          leading: IconButton(
            onPressed: () => Navigator.pop(context, _changed),
            icon: Icon(Icons.arrow_back_rounded, color: m.ink),
          ),
          actions: [
            PopupMenuButton<String>(
              icon: Icon(Icons.more_horiz_rounded, color: m.ink),
              onSelected: (v) async {
                if (v != 'remove') return;
                final sure = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text('Remove ${widget.entry.name}?'),
                    content: const Text(
                      'It comes off your menu. Past orders keep it.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Keep'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: m.red),
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Remove'),
                      ),
                    ],
                  ),
                );
                if (sure != true || !context.mounted) return;
                if (_sample) {
                  showVendorToast(context, 'Sample menu. Nothing was saved.');
                  return;
                }
                try {
                  await kit.removeDish(widget.entry.id);
                  if (context.mounted) {
                    showVendorToast(context, '${widget.entry.name} removed');
                    Navigator.pop(context, true);
                  }
                } catch (_) {
                  if (context.mounted) {
                    showVendorToast(context, 'Couldn’t remove it. Try again.');
                  }
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'remove',
                  child: Text(
                    'Remove from menu',
                    style: TextStyle(color: m.red),
                  ),
                ),
              ],
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
          children: [
            // Photo.
            GestureDetector(
              onTap: _photo,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  height: 220,
                  color: m.tint,
                  child: sample != null
                      ? Image.asset(sample, fit: BoxFit.cover)
                      : ref != null
                      ? IgnorePointer(
                          child: MediaPreview(
                            runtime: widget.runtime,
                            targetType: 'FOOD_ITEM',
                            targetRef: widget.entry.id,
                            ref: ref,
                          ),
                        )
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.add_a_photo_outlined,
                              color: m.teal,
                              size: 32,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Add a photo',
                              style: m.t(15, w: FontWeight.w700),
                            ),
                          ],
                        ),
                ),
              ),
            ),
            if (sample != null || ref != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _photo,
                  style: TextButton.styleFrom(foregroundColor: m.teal),
                  child: const Text('Change photo'),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              (_item['name'] ?? widget.entry.name).toString(),
              style: m
                  .t(_Type.title, w: FontWeight.w700)
                  .copyWith(letterSpacing: -.4),
            ),
            const SizedBox(height: 4),
            Text(widget.entry.section, style: m.t(_Type.note, c: m.muted)),
            const SizedBox(height: 18),
            // Availability.
            Container(
              padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
              decoration: m.box(),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _available ? 'Available' : 'Sold out',
                          style: m.t(
                            _Type.figure,
                            w: FontWeight.w700,
                            c: _available ? m.ink : m.amber,
                          ),
                        ),
                        Text(
                          _available
                              ? 'Customers can order it'
                              : 'Hidden from ordering until you switch it on',
                          style: m.t(13, c: m.muted),
                        ),
                      ],
                    ),
                  ),
                  MenuSwitch(
                    value: _available,
                    onChanged: (v) async {
                      setState(() => _available = v);
                      if (_sample) return;
                      try {
                        await kit.setAvailable(widget.entry.id, v);
                        _changed = true;
                      } catch (_) {
                        if (!mounted) return;
                        setState(() => _available = !v);
                        showVendorToast(
                          this.context,
                          'Couldn’t update. Try again.',
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: m.box(),
              child: Column(
                children: [
                  row('Name', (_item['name'] ?? '').toString(), () async {
                    final v = await _askText(
                      context,
                      'Dish name',
                      'Dish name',
                      initial: (_item['name'] ?? '').toString(),
                    );
                    if (v != null && v.trim().length >= 2) {
                      await _change({'name': v.trim()}, 'Name saved');
                    }
                  }),
                  Divider(height: 1, color: m.line),
                  row('Price', menuMoney(price), () async {
                    final v = await _askText(
                      context,
                      'Price',
                      '0',
                      initial: price == null
                          ? ''
                          : (price / 100).toStringAsFixed(0),
                      money: true,
                    );
                    final minor = v == null ? null : parseNaira(v);
                    if (minor != null) {
                      await _change({'base_price_minor': minor}, 'Price saved');
                    }
                  }),
                  Divider(height: 1, color: m.line),
                  row(
                    'Description',
                    about.isEmpty ? 'Add a short description' : about,
                    () async {
                      final v = await _askText(
                        context,
                        'Description',
                        'What makes it good?',
                        initial: about,
                      );
                      if (v != null) {
                        await _change({'description': v.trim()}, 'Saved');
                      }
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Text('Sizes', style: m.t(_Type.section, w: FontWeight.w600)),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              decoration: m.box(),
              child: Column(
                children: [
                  if (_sizes.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'One size, at ${menuMoney(price)}',
                              style: m.t(14.5, c: m.muted),
                            ),
                          ),
                        ],
                      ),
                    ),
                  for (final s in _sizes)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              s['name'].toString(),
                              style: m.t(15, w: FontWeight.w600),
                            ),
                          ),
                          Text(
                            menuMoney(
                              (s['price_override_minor'] as num?)?.toInt() ??
                                  price,
                            ),
                            style: m.t(15, c: m.muted),
                          ),
                        ],
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () async {
                        final name = await _askText(
                          context,
                          'New size',
                          'e.g. Large',
                        );
                        if (name == null || name.trim().isEmpty || !mounted) {
                          return;
                        }
                        final p = await _askText(
                          this.context,
                          'Price for ${name.trim()}',
                          '0',
                          money: true,
                        );
                        if (_sample) {
                          if (mounted) {
                            showVendorToast(
                              this.context,
                              'Sample menu. Nothing was saved.',
                            );
                          }
                          return;
                        }
                        try {
                          await kit.addSize(
                            widget.entry.id,
                            name.trim(),
                            p == null ? null : parseNaira(p),
                          );
                          _changed = true;
                          await _load();
                        } catch (_) {
                          if (mounted) {
                            showVendorToast(
                              this.context,
                              'Couldn’t add that size.',
                            );
                          }
                        }
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: m.teal,
                        padding: EdgeInsets.zero,
                      ),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add a size'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Text('Extras', style: m.t(_Type.section, w: FontWeight.w600)),
            const SizedBox(height: 8),
            Material(
              color: m.card,
              borderRadius: BorderRadius.circular(20),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                title: Text(
                  'Sides, drinks and add-ons',
                  style: m.t(15, w: FontWeight.w600),
                ),
                subtitle: Text(
                  'Choices customers can add to this dish',
                  style: m.t(13, c: m.muted),
                ),
                trailing: Icon(Icons.chevron_right_rounded, color: m.muted),
                onTap: _sample
                    ? () => showVendorToast(
                        context,
                        'Sample menu. Nothing was saved.',
                      )
                    : () async {
                        await orderPage<void>(
                          context,
                          ItemModifierScreen(
                            runtime: widget.runtime,
                            item: _item,
                            currency: 'NGN',
                          ),
                        );
                        _changed = true;
                      },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ===================== Shared controls =====================

/// A switch with a calm off state: grey track, white thumb, no outline.
class MenuSwitch extends StatelessWidget {
  const MenuSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    return Switch(
      value: value,
      onChanged: onChanged,
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? m.onTeal
            : (m.dark ? const Color(0xFFBABDC3) : Colors.white),
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? m.teal
            : (m.dark ? const Color(0xFF43464D) : const Color(0xFFD5DADD)),
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      thumbIcon: const WidgetStatePropertyAll(null),
    );
  }
}

/// "How many do you have?": the exact number, with quick steps, saved once.
Future<int?> showStockCountSheet(
  BuildContext context, {
  required String name,
  required int current,
}) => showModalBottomSheet<int>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (_) => _StockSheet(name: name, current: current),
);

class _StockSheet extends StatefulWidget {
  const _StockSheet({required this.name, required this.current});
  final String name;
  final int current;
  @override
  State<_StockSheet> createState() => _StockSheetState();
}

class _StockSheetState extends State<_StockSheet> {
  late int _count = widget.current;
  late final _text = TextEditingController(text: '${widget.current}');

  void _set(int value) {
    setState(() => _count = value < 0 ? 0 : value);
    _text.text = '$_count';
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    Widget step(String label, int delta) => Expanded(
      child: OutlinedButton(
        onPressed: () => _set(_count + delta),
        style: OutlinedButton.styleFrom(
          foregroundColor: m.ink,
          side: BorderSide(color: m.line),
          minimumSize: const Size(0, 46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Text(label, style: m.t(15, w: FontWeight.w700)),
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Stock',
            style: m.t(13.5, w: FontWeight.w600, c: m.muted),
          ),
          const SizedBox(height: 2),
          Text(
            'How many ${widget.name} do you have?',
            style: m.t(19, w: FontWeight.w700),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _text,
            autofocus: true,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            style: m.t(34, w: FontWeight.w800),
            onChanged: (v) => _count = int.tryParse(v) ?? _count,
            decoration: const InputDecoration(border: InputBorder.none),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              step('−1', -1),
              const SizedBox(width: 8),
              step('+1', 1),
              const SizedBox(width: 8),
              step('+6', 6),
              const SizedBox(width: 8),
              step('+12', 12),
            ],
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: () => _set(0),
            style: TextButton.styleFrom(foregroundColor: m.red),
            child: const Text('Mark out of stock'),
          ),
          const SizedBox(height: 6),
          FilledButton(
            onPressed: () => Navigator.pop(context, _count),
            style: FilledButton.styleFrom(
              backgroundColor: m.teal,
              foregroundColor: m.onTeal,
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}

// ===================== Product page =====================

/// The page type scale, shared by the dish and product pages.
abstract final class _Type {
  static const title = 24.0, figure = 20.0, section = 16.0, value = 15.0;
  static const label = 14.0, note = 13.0;
}

/// One calm page for a shop product, laid out like a dish: the photo, the
/// name, what customers can buy right now, then the details. Sizes appear
/// only when there is more than one.
class ProductScreen extends StatefulWidget {
  const ProductScreen({
    super.key,
    required this.runtime,
    required this.entry,
    this.stock,
    this.onSetStock,
    this.soldOut,
    this.onSetSoldOut,
  });
  final VendorRuntime runtime;
  final CatalogueItem entry;

  /// Counted products: how many are left, and how to change it.
  final int? stock;
  final Future<String?> Function(int quantity)? onSetStock;

  /// Products whose stock is not counted: sold out or not, and the switch.
  final bool? soldOut;
  final Future<String?> Function(bool soldOut)? onSetSoldOut;
  @override
  State<ProductScreen> createState() => _ProductScreenState();
}

class _ProductScreenState extends State<ProductScreen> {
  late JsonObject _product = widget.entry.row;
  List<JsonObject> _sizes = [];
  late int? _stock = widget.stock;
  late bool _soldOut = widget.soldOut ?? false;
  bool _changed = false, _busy = false;

  Future<JsonObject> _shop(
    String method,
    String path, {
    Map<String, String> params = const {},
    JsonObject? body,
  }) async => (await widget.runtime.backend.shopCatalogueApi.request(
    method,
    path,
    pathParameters: params,
    body: body == null ? null : VendorPayload(body),
    command: method == 'GET' ? null : VendorCommand.create(),
  )).object;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final id = {'productId': widget.entry.id};
      final product = await _shop(
        'GET',
        '/api/v1/vendor/shop/products/{productId}',
        params: id,
      );
      final variants = MenuKit._list(
        await _shop(
          'GET',
          '/api/v1/vendor/shop/products/{productId}/variants',
          params: id,
        ),
        'items',
      ).where((v) => v['status'] != 'ARCHIVED').toList();
      if (mounted) {
        setState(() {
          _product = product;
          _sizes = variants;
        });
      }
    } catch (_) {}
  }

  Future<void> _patch(JsonObject fields, String done) async {
    setState(() => _busy = true);
    try {
      final now = await _shop(
        'GET',
        '/api/v1/vendor/shop/products/{productId}',
        params: {'productId': widget.entry.id},
      );
      await _shop(
        'PATCH',
        '/api/v1/vendor/shop/products/{productId}',
        params: {'productId': widget.entry.id},
        body: {...fields, 'expected_version': now['version']},
      );
      _changed = true;
      await _load();
      if (mounted) showVendorToast(context, done);
    } catch (_) {
      if (mounted) showVendorToast(context, 'Couldn’t save. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _price(JsonObject size) async {
    final now = (size['retail_price_minor'] as num?)?.toInt();
    final v = await _askText(
      context,
      _sizes.length > 1 ? 'Price for ${size['name']}' : 'Price',
      '0',
      initial: now == null ? '' : (now / 100).toStringAsFixed(0),
      money: true,
    );
    final minor = v == null ? null : parseNaira(v);
    if (minor == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _shop(
        'PATCH',
        '/api/v1/vendor/shop/products/{productId}/variants/{variantId}',
        params: {
          'productId': widget.entry.id,
          'variantId': size['id'].toString(),
        },
        body: {
          'retail_price_minor': minor,
          'expected_version': size['version'],
        },
      );
      _changed = true;
      await _load();
      if (mounted) showVendorToast(context, 'Price saved');
    } catch (_) {
      if (mounted) showVendorToast(context, 'Couldn’t save. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _photo() async {
    final refs = (_product['media_refs'] as List? ?? const [])
        .map((r) => {'media_ref': r.toString()})
        .toList();
    await vendorMedia(
      context,
      runtime: widget.runtime,
      targetType: 'SHOP_PRODUCT',
      targetRef: widget.entry.id,
      entries: refs,
      save: (entries) async {
        final now = await _shop(
          'GET',
          '/api/v1/vendor/shop/products/{productId}',
          params: {'productId': widget.entry.id},
        );
        return MediaSave(
          widget.runtime.backend.shopCatalogueApi,
          'PATCH',
          '/api/v1/vendor/shop/products/{productId}',
          {'productId': widget.entry.id},
          {
            'expected_version': now['version'],
            'media_refs': [for (final e in entries) e['media_ref']],
          },
        );
      },
    );
    _changed = true;
    await _load();
  }

  Future<void> _editStock() async {
    if (widget.onSetStock == null || _stock == null) return;
    final next = await showStockCountSheet(
      context,
      name: widget.entry.name,
      current: _stock!,
    );
    if (next == null || next == _stock || !mounted) return;
    final before = _stock;
    setState(() => _stock = next);
    final error = await widget.onSetStock!(next);
    if (!mounted) return;
    if (error != null) {
      setState(() => _stock = before);
      showVendorToast(context, error);
    } else {
      _changed = true;
      showVendorToast(context, 'Stock saved');
    }
  }

  Future<void> _setAvailable(bool available) async {
    if (widget.onSetSoldOut == null) return;
    setState(() => _soldOut = !available);
    final error = await widget.onSetSoldOut!(!available);
    if (!mounted) return;
    if (error != null) {
      setState(() => _soldOut = available);
      showVendorToast(context, error);
    } else {
      _changed = true;
      showVendorToast(
        context,
        available
            ? '${widget.entry.name} is on sale again'
            : '${widget.entry.name} is sold out',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final refs = (_product['media_refs'] as List? ?? const [])
        .map((r) => r.toString())
        .where((r) => r.isNotEmpty)
        .toList();
    final ref = refs.firstOrNull ?? widget.entry.mediaRef;
    final about = (_product['description'] ?? '').toString();
    final brand = (_product['brand'] ?? '').toString();
    final single = _sizes.length <= 1;
    final price = single
        ? ((_sizes.firstOrNull?['retail_price_minor'] as num?)?.toInt() ??
              widget.entry.priceMinor)
        : null;
    final counted = _stock != null;

    Widget row(String label, String value, VoidCallback? onTap) => InkWell(
      onTap: _busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            SizedBox(
              width: 104,
              child: Text(label, style: m.t(_Type.label, c: m.muted)),
            ),
            Expanded(
              child: Text(value, style: m.t(_Type.value, w: FontWeight.w500)),
            ),
            if (onTap != null)
              Icon(Icons.chevron_right_rounded, size: 20, color: m.muted),
          ],
        ),
      ),
    );

    return Scaffold(
      backgroundColor: m.canvas,
      appBar: AppBar(
        backgroundColor: m.canvas,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.pop(context, _changed),
          icon: Icon(Icons.arrow_back_rounded, color: m.ink),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          // 1. The photo, full width.
          GestureDetector(
            onTap: _photo,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Container(
                height: 240,
                color: m.tint,
                child: ref != null
                    ? IgnorePointer(
                        child: SizedBox.expand(
                          child: FittedBox(
                            fit: BoxFit.cover,
                            clipBehavior: Clip.hardEdge,
                            child: MediaPreview(
                              runtime: widget.runtime,
                              targetType: 'SHOP_PRODUCT',
                              targetRef: widget.entry.id,
                              ref: ref,
                            ),
                          ),
                        ),
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.add_a_photo_outlined,
                            color: m.teal,
                            size: 30,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Add a photo',
                            style: m.t(_Type.value, w: FontWeight.w600),
                          ),
                          Text(
                            'Products with a photo sell more',
                            style: m.t(_Type.note, c: m.muted),
                          ),
                        ],
                      ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          // 2. Name, category and brand.
          Text(
            (_product['name'] ?? widget.entry.name).toString(),
            style: m
                .t(_Type.title, w: FontWeight.w700)
                .copyWith(letterSpacing: -.4),
          ),
          const SizedBox(height: 4),
          Text(
            [widget.entry.section, if (brand.isNotEmpty) brand].join(' · '),
            style: m.t(_Type.note, c: m.muted),
          ),
          if (ref != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _photo,
                style: TextButton.styleFrom(
                  foregroundColor: m.teal,
                  padding: EdgeInsets.zero,
                  textStyle: TextStyle(
                    fontSize: _Type.label,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: Text(
                  refs.length > 1 ? 'Photos (${refs.length})' : 'Change photo',
                ),
              ),
            ),
          const SizedBox(height: 14),
          // 3. What customers can buy right now.
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
            decoration: m.box(),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        counted
                            ? (_stock == 0 ? 'Out of stock' : '$_stock left')
                            : (_soldOut ? 'Sold out' : 'Available'),
                        style: m.t(
                          _Type.figure,
                          w: FontWeight.w700,
                          c: counted
                              ? (_stock == 0
                                    ? m.red
                                    : _stock! <= 5
                                    ? m.amber
                                    : m.ink)
                              : (_soldOut ? m.amber : m.ink),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        counted
                            ? 'Your stock at this branch'
                            : _soldOut
                            ? 'Customers can’t buy it until you switch it on'
                            : 'Customers can buy it',
                        style: m.t(_Type.note, c: m.muted),
                      ),
                    ],
                  ),
                ),
                if (counted)
                  TextButton(
                    onPressed: widget.onSetStock == null ? null : _editStock,
                    style: TextButton.styleFrom(
                      foregroundColor: m.teal,
                      textStyle: TextStyle(
                        fontSize: _Type.value,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: const Text('Update'),
                  )
                else
                  MenuSwitch(
                    value: !_soldOut,
                    onChanged: widget.onSetSoldOut == null
                        ? null
                        : _setAvailable,
                  ),
              ],
            ),
          ),
          // 4. Details, each edited in place.
          const SizedBox(height: 26),
          Text('Details', style: m.t(_Type.section, w: FontWeight.w600)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: m.box(),
            child: Column(
              children: [
                row('Name', (_product['name'] ?? '').toString(), () async {
                  final v = await _askText(
                    context,
                    'Product name',
                    'Product name',
                    initial: (_product['name'] ?? '').toString(),
                  );
                  if (v != null && v.trim().length >= 2) {
                    await _patch({'name': v.trim()}, 'Name saved');
                  }
                }),
                if (single) ...[
                  Divider(height: 1, color: m.line),
                  row(
                    'Price',
                    menuMoney(price),
                    _sizes.isEmpty ? null : () => _price(_sizes.first),
                  ),
                ],
                Divider(height: 1, color: m.line),
                row(
                  'Description',
                  about.isEmpty ? 'Add a short description' : about,
                  () async {
                    final v = await _askText(
                      context,
                      'Description',
                      'What is it?',
                      initial: about,
                    );
                    if (v != null) {
                      await _patch({'description': v.trim()}, 'Saved');
                    }
                  },
                ),
                Divider(height: 1, color: m.line),
                row('Brand', brand.isEmpty ? 'Add the brand' : brand, () async {
                  final v = await _askText(
                    context,
                    'Brand',
                    'e.g. Golden Penny',
                    initial: brand,
                  );
                  if (v != null) {
                    await _patch({'brand': v.trim()}, 'Saved');
                  }
                }),
              ],
            ),
          ),
          // 5. Sizes, only when there is a choice.
          if (!single) ...[
            const SizedBox(height: 26),
            Text('Sizes', style: m.t(_Type.section, w: FontWeight.w600)),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: m.box(),
              child: Column(
                children: [
                  for (var i = 0; i < _sizes.length; i++) ...[
                    if (i > 0) Divider(height: 1, color: m.line),
                    row(
                      _sizes[i]['name'].toString(),
                      menuMoney(
                        (_sizes[i]['retail_price_minor'] as num?)?.toInt(),
                      ),
                      () => _price(_sizes[i]),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
