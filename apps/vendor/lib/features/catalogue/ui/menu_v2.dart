import 'dart:async';

import 'package:cosmicforge_logistics_api_core/cosmicforge_logistics_api_core.dart'
    show ApiException;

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
import '../../taxonomy/ui/taxonomy_workspace_screen.dart';
import '../state/advanced_controller.dart';
import '../state/advanced_vocabulary.dart';
import 'shop_product_form.dart' show setShopStock;

part 'dish_extras.dart';
part 'menu_tools.dart';
part 'selling_options.dart';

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
  Color get teal => dark ? const Color(0xFF00A3A3) : const Color(0xFF009595);
  Color get fill => const Color(0xFF00A3A3);
  Color get tint => dark ? const Color(0xFF103A3A) : const Color(0xFFDDF5F5);
  Color get amber => dark ? const Color(0xFFF5B85C) : const Color(0xFFB45309);
  Color get red => dark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
  Color get onTeal => Colors.white;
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
    List<(String, int)> options, {
    bool required = false,
  }) async {
    final group = await _food(
      'POST',
      '/api/v1/vendor/food/modifier-groups',
      body: {
        'name': name,
        'description': '',
        'min_select': required ? 1 : 0,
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
    this.tools = const [],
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

  /// More list tools for the ⋯ menu: a label and what it opens.
  final List<(String, VoidCallback)> tools;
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

  /// The page's other tools, each with an icon and a line saying what it does.
  Future<void> _moreSheet() async {
    (IconData, String) about(String label) => switch (label) {
      'Opening hours' => (Icons.schedule_rounded, 'When customers can order'),
      'Find by barcode' => (
        Icons.qr_code_scanner_rounded,
        'Scan a product to find it',
      ),
      _ => (Icons.tune_rounded, ''),
    };
    final noun = widget.food ? 'dishes' : 'products';
    final actions = <(IconData, String, String, VoidCallback)>[
      for (final tool in widget.tools)
        (about(tool.$1).$1, tool.$1, about(tool.$1).$2, tool.$2),
      if (widget.onCategories != null)
        (
          Icons.category_outlined,
          'Categories & removed items',
          'Group your $noun and bring back removed ones',
          widget.onCategories!,
        ),
      if (widget.onExtras != null)
        (
          Icons.add_box_outlined,
          'Extras',
          'Add-ons customers can pick, like drinks or sides',
          widget.onExtras!,
        ),
    ];
    final picked = await showModalBottomSheet<VoidCallback>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: _M(context).canvas,
      builder: (context) {
        final m = _M(context);
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text('More', style: m.t(20, w: FontWeight.w700)),
                ),
                const SizedBox(height: 16),
                Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: m.box(),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Column(
                      children: [
                        for (final (i, (icon, label, text, run))
                            in actions.indexed) ...[
                          if (i > 0)
                            Divider(height: 1, indent: 72, color: m.line),
                          InkWell(
                            onTap: () => Navigator.pop(context, run),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                14,
                                12,
                                14,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: m.tint,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Icon(icon, color: m.teal, size: 21),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          label,
                                          style: m.t(15, w: FontWeight.w600),
                                        ),
                                        if (text.isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            text,
                                            style: m.t(13, c: m.muted),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    color: m.muted,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    picked?.call();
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
            // Nothing to search or add from the header while the menu is
            // empty: the empty state below has the one Add button.
            if (widget.entries.isNotEmpty)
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
            if (widget.onCategories != null ||
                widget.onExtras != null ||
                widget.tools.isNotEmpty)
              IconButton(
                tooltip: 'More',
                icon: Icon(Icons.more_horiz_rounded, color: m.ink),
                onPressed: _moreSheet,
              ),
            if (widget.onAdd != null && widget.entries.isNotEmpty) ...[
              const SizedBox(width: 4),
              Tooltip(
                message: widget.food ? 'Add a dish' : 'Add a product',
                child: Material(
                  color: m.fill,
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
                      selectedColor: m.fill,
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
                      Text(
                        ((e.row['size_count'] as num?) ?? 1) > 1
                            ? 'From ${menuMoney(e.priceMinor)}'
                            : menuMoney(e.priceMinor),
                        style: m.t(14, c: m.muted),
                      ),
                      if (((e.row['size_count'] as num?) ?? 1) > 1) ...[
                        Text(' \u00b7 ', style: m.t(14, c: m.muted)),
                        Text(
                          '${e.row['size_count']} sizes',
                          style: m.t(14, c: m.muted),
                        ),
                      ],
                      if (e.tone == EntryTone.neutral) ...[
                        Text(' · ', style: m.t(14, c: m.muted)),
                        Text(
                          'Tap to sell it here',
                          style: m.t(13.5, w: FontWeight.w600, c: m.teal),
                        ),
                      ] else if (!counted && !available) ...[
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
            if (e.tone == EntryTone.neutral)
              Icon(Icons.chevron_right_rounded, color: m.muted)
            else if (!counted)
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
                backgroundColor: m.fill,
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
    final made =
        await showModalBottomSheet<(String, int, List<(String, int)>, bool)>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          useSafeArea: true,
          builder: (_) => const _ExtrasForm(),
        );
    if (made == null || HomeSample.on) return;
    try {
      final id = await kit.addExtras(
        made.$1,
        made.$2,
        made.$3,
        required: made.$4,
      );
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
                                selectedColor: m.fill,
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
                    backgroundColor: m.fill,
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
  bool _required = false;
  String? _error;
  List<(TextEditingController, TextEditingController)> _options = [
    (TextEditingController(), TextEditingController()),
    (TextEditingController(), TextEditingController()),
  ];

  /// Ready-made starting points: the question, its options, the rule.
  static const _starters = [
    (
      'Side',
      Icons.rice_bowl_outlined,
      'Pick a side',
      [('Plantain', 50000), ('Coleslaw', 30000), ('Salad', 40000)],
      false,
      1,
    ),
    (
      'Drink',
      Icons.local_drink_outlined,
      'Add a drink',
      [('Coke', 50000), ('Fanta', 50000), ('Water', 20000)],
      false,
      1,
    ),
    (
      'Protein',
      Icons.set_meal_outlined,
      'Choose your protein',
      [('Chicken', 150000), ('Beef', 120000), ('Fish', 180000)],
      true,
      1,
    ),
    (
      'Spice',
      Icons.local_fire_department_outlined,
      'How spicy?',
      [('Mild', 0), ('Medium', 0), ('Hot', 0)],
      true,
      1,
    ),
    (
      'Toppings',
      Icons.add_circle_outline_rounded,
      'Add toppings',
      [('Extra cheese', 30000), ('Egg', 20000), ('Extra sauce', 15000)],
      false,
      3,
    ),
  ];

  void _start(int i) {
    final (_, _, question, options, required, pick) = _starters[i];
    setState(() {
      _name.text = question;
      _required = required;
      _pick = pick;
      _options = [
        for (final (n, p) in options)
          (
            TextEditingController(text: n),
            TextEditingController(text: p == 0 ? '' : '${p ~/ 100}'),
          ),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final filled = _options.where((o) => o.$1.text.trim().isNotEmpty).length;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .9,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                children: [
                  _sheetTitle(
                    m,
                    Icons.add_circle_outline_rounded,
                    'New extras',
                    'A question customers answer on the dish, like “Pick a side” with Plantain or Coleslaw.',
                  ),
                  _fieldLabel(m, 'Start from'),
                  SizedBox(
                    height: 44,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _starters.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, i) => ActionChip(
                        avatar: Icon(_starters[i].$2, size: 18, color: m.teal),
                        label: Text(_starters[i].$1),
                        labelStyle: m.t(14, w: FontWeight.w600),
                        backgroundColor: m.card,
                        side: BorderSide(color: m.line),
                        onPressed: () => _start(i),
                      ),
                    ),
                  ),
                  _fieldLabel(m, 'Question customers see'),
                  TextField(
                    controller: _name,
                    textCapitalization: TextCapitalization.sentences,
                    style: m.t(16, w: FontWeight.w600),
                    decoration: _input(m, 'e.g. Pick a side'),
                  ),
                  _fieldLabel(m, 'Options and their extra cost'),
                  for (var i = 0; i < _options.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextField(
                              controller: _options[i].$1,
                              textCapitalization: TextCapitalization.sentences,
                              onChanged: (_) => setState(() {}),
                              style: m.t(15.5, w: FontWeight.w600),
                              decoration: _input(m, 'e.g. Plantain'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: _options[i].$2,
                              keyboardType: TextInputType.number,
                              style: m.t(15.5, w: FontWeight.w600),
                              decoration: _input(m, 'Free', prefix: '+₦ '),
                            ),
                          ),
                          if (_options.length > 1)
                            IconButton(
                              onPressed: () =>
                                  setState(() => _options.removeAt(i)),
                              icon: Icon(Icons.close_rounded, color: m.muted),
                            ),
                        ],
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => setState(
                        () => _options.add((
                          TextEditingController(),
                          TextEditingController(),
                        )),
                      ),
                      style: TextButton.styleFrom(foregroundColor: m.teal),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add option'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
                    decoration: BoxDecoration(
                      color: m.tint.withValues(alpha: m.dark ? .5 : .55),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Customers must choose',
                                    style: m.t(15, w: FontWeight.w700),
                                  ),
                                  Text(
                                    _required
                                        ? 'They can’t order without it'
                                        : 'They can skip it',
                                    style: m.t(13, c: m.muted),
                                  ),
                                ],
                              ),
                            ),
                            MenuSwitch(
                              value: _required,
                              onChanged: (v) => setState(() => _required = v),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Most they can pick',
                                style: m.t(15, w: FontWeight.w700),
                              ),
                            ),
                            IconButton.filledTonal(
                              onPressed: _pick > 1
                                  ? () => setState(() => _pick--)
                                  : null,
                              icon: const Icon(Icons.remove_rounded),
                            ),
                            SizedBox(
                              width: 36,
                              child: Text(
                                '$_pick',
                                textAlign: TextAlign.center,
                                style: m.t(18, w: FontWeight.w800),
                              ),
                            ),
                            IconButton.filledTonal(
                              onPressed: _pick < (filled < 1 ? 1 : filled)
                                  ? () => setState(() => _pick++)
                                  : null,
                              icon: const Icon(Icons.add_rounded),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: m.t(14, c: m.red)),
                  ],
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: _sheetButton(m, 'Save extras', () {
                  final options = [
                    for (final (n, p) in _options)
                      if (n.text.trim().isNotEmpty)
                        (n.text.trim(), parseNaira(p.text) ?? 0),
                  ];
                  if (_name.text.trim().length < 2 || options.isEmpty) {
                    setState(
                      () =>
                          _error = 'Add the question and at least one option.',
                    );
                    return;
                  }
                  Navigator.pop(context, (
                    _name.text.trim(),
                    _pick.clamp(1, options.length),
                    options,
                    _required,
                  ));
                }),
              ),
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
            ? m.fill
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
              backgroundColor: m.fill,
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

// ===================== Page parts =====================

final Map<String, bool> _tagLists = {};

/// Whether the platform has published a tag list for food or shop. Tags
/// can't be added until it has, so the link stays hidden until then.
Future<bool> tagsPublished(VendorRuntime runtime, String namespace) async {
  final known = _tagLists[namespace];
  if (known != null) return known;
  try {
    await runtime.backend.taxonomyApi.request(
      'GET',
      '/api/v1/vendor/taxonomy/namespaces/{namespaceCode}/published-version',
      pathParameters: {'namespaceCode': namespace},
    );
    return _tagLists[namespace] = true;
  } catch (_) {
    return _tagLists[namespace] = false;
  }
}

/// The page type scale, shared by the dish and product pages.
abstract final class _Type {
  static const title = 24.0, figure = 20.0, section = 16.0, value = 15.0;
  static const label = 14.0, note = 13.0;
}

const _dietary = [
  ('VEGETARIAN', 'Vegetarian'),
  ('VEGAN', 'Vegan'),
  ('HALAL', 'Halal'),
  ('GLUTEN_FREE', 'Gluten free'),
  ('DAIRY_FREE', 'Dairy free'),
  ('SPICY', 'Spicy'),
];
const _allergens = [
  ('PEANUTS', 'Peanuts'),
  ('TREE_NUTS', 'Tree nuts'),
  ('MILK', 'Milk'),
  ('EGGS', 'Eggs'),
  ('FISH', 'Fish'),
  ('SHELLFISH', 'Shellfish'),
  ('SOY', 'Soy'),
  ('WHEAT', 'Wheat'),
  ('SESAME', 'Sesame'),
];

String _codeLabel(String code) {
  for (final (c, l) in [..._dietary, ..._allergens]) {
    if (c == code) return l;
  }
  final t = code.replaceAll('_', ' ').toLowerCase();
  return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
}

/// The photos at the top of a page: swipe between them, tap to manage.
class _PhotoHeader extends StatefulWidget {
  const _PhotoHeader({
    required this.runtime,
    required this.targetType,
    required this.targetRef,
    required this.refs,
    required this.onManage,
    this.sample,
    this.hint = 'They sell more with a photo',
  });
  final VendorRuntime runtime;
  final String targetType, targetRef, hint;
  final List<String> refs;
  final String? sample;
  final VoidCallback onManage;
  @override
  State<_PhotoHeader> createState() => _PhotoHeaderState();
}

class _PhotoHeaderState extends State<_PhotoHeader> {
  int _page = 0;
  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final count = widget.sample != null ? 1 : widget.refs.length;
    Widget photo(int i) => widget.sample != null
        ? Image.asset(widget.sample!, fit: BoxFit.cover)
        : IgnorePointer(
            child: SizedBox.expand(
              child: FittedBox(
                fit: BoxFit.cover,
                clipBehavior: Clip.hardEdge,
                child: MediaPreview(
                  runtime: widget.runtime,
                  targetType: widget.targetType,
                  targetRef: widget.targetRef,
                  ref: widget.refs[i],
                ),
              ),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          onTap: widget.onManage,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Container(
              height: 250,
              color: m.tint,
              child: count == 0
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: m.card,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.add_a_photo_outlined,
                            color: m.teal,
                            size: 26,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Add a photo',
                          style: m.t(_Type.value, w: FontWeight.w700),
                        ),
                        Text(widget.hint, style: m.t(_Type.note, c: m.muted)),
                      ],
                    )
                  : Stack(
                      children: [
                        PageView.builder(
                          itemCount: count,
                          onPageChanged: (i) => setState(() => _page = i),
                          itemBuilder: (_, i) => photo(i),
                        ),
                        Positioned(
                          right: 12,
                          bottom: 12,
                          child: Material(
                            color: Colors.black.withValues(alpha: .45),
                            borderRadius: BorderRadius.circular(99),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(99),
                              onTap: widget.onManage,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  10,
                                  6,
                                  12,
                                  6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.photo_library_outlined,
                                      size: 16,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      count > 1
                                          ? '${_page + 1} / $count'
                                          : 'Photos',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A titled group on a page, with an optional action on the right.
Widget _group(_M m, String title, {String? action, VoidCallback? onAction}) =>
    Padding(
      padding: const EdgeInsets.fromLTRB(2, 26, 2, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: m.t(_Type.section, w: FontWeight.w600)),
          ),
          if (action != null)
            InkWell(
              onTap: onAction,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Text(
                  action,
                  style: m.t(_Type.label, w: FontWeight.w600, c: m.teal),
                ),
              ),
            ),
        ],
      ),
    );

/// A tool row at the foot of a page: an icon in a soft circle, a title and
/// one line saying what it is for.
Widget _tool(
  _M m,
  IconData icon,
  String title,
  String note,
  VoidCallback onTap,
) => InkWell(
  onTap: onTap,
  child: Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: m.tint, shape: BoxShape.circle),
          child: Icon(icon, size: 20, color: m.teal),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: m.t(_Type.value, w: FontWeight.w600)),
              Text(note, style: m.t(_Type.note, c: m.muted)),
            ],
          ),
        ),
        Icon(Icons.chevron_right_rounded, size: 20, color: m.muted),
      ],
    ),
  ),
);

Widget _card(_M m, List<Widget> children) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 16),
  decoration: m.box(),
  child: Column(children: children),
);

InputDecoration _input(_M m, String hint, {String? prefix}) => InputDecoration(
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

Widget _fieldLabel(_M m, String text) => Padding(
  padding: const EdgeInsets.only(top: 18, bottom: 8),
  child: Text(
    text,
    style: m.t(13.5, w: FontWeight.w600, c: m.muted),
  ),
);

Widget _sheetButton(
  _M m,
  String label,
  VoidCallback? onPressed, {
  bool busy = false,
  Color? color,
}) => FilledButton(
  onPressed: busy ? null : onPressed,
  style: FilledButton.styleFrom(
    backgroundColor: color ?? m.fill,
    foregroundColor: m.onTeal,
    minimumSize: const Size.fromHeight(54),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
  ),
  child: busy
      ? SizedBox.square(
          dimension: 22,
          child: CircularProgressIndicator(strokeWidth: 2.4, color: m.onTeal),
        )
      : Text(label),
);

/// A bottom sheet page with a title, scrolling content and one button.
Future<T?> _sheet<T>(
  BuildContext context,
  Widget Function(BuildContext, StateSetter) builder,
) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (context) => StatefulBuilder(
    builder: (context, setState) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: builder(context, setState),
    ),
  ),
);

Widget _chips(
  _M m,
  List<(String, String)> options,
  Set<String> selected,
  void Function(String code, bool on) onChanged,
) => Wrap(
  spacing: 8,
  runSpacing: 8,
  children: [
    for (final (code, label) in options)
      FilterChip(
        label: Text(label),
        selected: selected.contains(code),
        showCheckmark: false,
        selectedColor: m.fill,
        backgroundColor: m.card,
        side: BorderSide(color: selected.contains(code) ? m.teal : m.line),
        labelStyle: m.t(
          14,
          w: FontWeight.w600,
          c: selected.contains(code) ? m.onTeal : m.ink,
        ),
        onSelected: (on) => onChanged(code, on),
      ),
  ],
);

// ===================== Dish page =====================

/// One page for a dish: photos, name and availability up top; details,
/// sizes, extras and dietary information below; expert tools at the foot.
class DishScreen extends StatefulWidget {
  const DishScreen({super.key, required this.runtime, required this.entry});
  final VendorRuntime runtime;
  final CatalogueItem entry;
  @override
  State<DishScreen> createState() => _DishScreenState();
}

class _DishScreenState extends State<DishScreen> {
  /// Tags show once the platform has published a tag list.
  bool _tags = false;
  late final kit = MenuKit(widget.runtime);
  late JsonObject _item = widget.entry.row;
  late bool _available = widget.entry.tone != EntryTone.out;
  late String _section = widget.entry.section;
  List<JsonObject> _sizes = [], _groups = [], _sections = [];
  bool _changed = false, _busy = false;
  bool get _sample => widget.entry.id.startsWith('sample');

  /// What this person's role allows here: editing the dish (its name and
  /// price) needs catalogue and pricing access; the kitchen may still show
  /// or hide it and set its prep time.
  bool get _canEdit =>
      _sample ||
      widget.runtime.can('vendor.food.catalogue.manage') &&
          widget.runtime.can('vendor.food.pricing.manage');
  bool get _canRemove =>
      _sample || widget.runtime.can('vendor.food.catalogue.manage');
  bool get _canSwitch =>
      _sample ||
      widget.runtime.canAny(const [
        'vendor.food.catalogue.manage',
        'vendor.food.operations.manage',
      ]);
  String get _id => widget.entry.id;
  String? get _menuId => widget.entry.parameters['menuId'];
  DishProfiles? _profiles;

  @override
  void initState() {
    super.initState();
    if (!_sample) {
      unawaited(
        tagsPublished(widget.runtime, 'FOOD').then((on) {
          if (mounted && on) setState(() => _tags = true);
        }),
      );
    }
    unawaited(_load());
    if (!_sample) unawaited(_loadProfiles());
  }

  Future<void> _loadProfiles() async {
    final p = DishProfiles(widget.runtime, _id);
    try {
      await p.load();
      if (mounted) setState(() => _profiles = p);
    } catch (_) {}
  }

  Future<void> _load() async {
    if (_sample) return;
    try {
      final results = await Future.wait([
        kit.item(_id),
        kit.variants(_id),
        loadDishExtras(widget.runtime, _id).catchError((_) => <JsonObject>[]),
        if (_menuId != null)
          kit.sections(_menuId!).catchError((_) => <JsonObject>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _item = results[0] as JsonObject;
        _sizes = results[1] as List<JsonObject>;
        _groups = results[2] as List<JsonObject>;
        if (results.length > 3) _sections = results[3] as List<JsonObject>;
      });
    } catch (_) {}
  }

  void _sampleNote() =>
      showVendorToast(context, 'Sample menu. Nothing was saved.');

  Future<bool> _save(JsonObject fields, String done) async {
    if (_sample) {
      _sampleNote();
      return false;
    }
    setState(() => _busy = true);
    try {
      await kit.updateDish(_id, fields);
      _changed = true;
      await _load();
      if (mounted) showVendorToast(context, done);
      return true;
    } catch (_) {
      if (mounted) showVendorToast(context, 'Couldn’t save. Try again.');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _photos() async {
    if (_sample) return _sampleNote();
    final refs = [
      for (final e in (_item['media'] as List? ?? const []))
        '${jsonObject(e)['media_ref']}',
    ].where((r) => r.isNotEmpty && r != 'null').toList();
    final changed = await orderPage<bool>(
      context,
      PhotosScreen(
        runtime: widget.runtime,
        targetType: 'FOOD_ITEM',
        targetRef: _id,
        refs: refs,
        save: (next) async {
          final fresh = await kit.item(_id);
          await kit._food(
            'PUT',
            '/api/v1/vendor/food/items/{itemId}/media',
            params: {'itemId': _id},
            body: {
              'expected_version': fresh['version'],
              'media': [
                for (var i = 0; i < next.length; i++)
                  {'media_ref': next[i], 'is_primary': i == 0},
              ],
            },
          );
        },
      ),
    );
    if (changed == true) _changed = true;
    await _load();
  }

  /// Everything about the dish in one sheet: one Save.
  Future<void> _edit() async {
    final m = _M(context);
    final name = TextEditingController(text: '${_item['name'] ?? ''}');
    final price = TextEditingController(
      text: ((_item['base_price_minor'] as num?)?.toInt() ?? 0) == 0
          ? ''
          : (((_item['base_price_minor'] as num).toInt()) / 100)
                .toStringAsFixed(0),
    );
    final about = TextEditingController(text: '${_item['description'] ?? ''}');
    final dietary = {
      for (final c in (_item['dietary_codes'] as List? ?? const [])) '$c',
    };
    final allergens = {
      for (final c in (_item['allergen_codes'] as List? ?? const [])) '$c',
    };
    String? section = _sections
        .where((s) => s['name'] == _section)
        .firstOrNull?['id']
        ?.toString();
    final startSection = section;
    var saving = false;
    await _sheet<void>(
      context,
      (context, setSheet) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .86,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                children: [
                  Text('Edit dish', style: m.t(22, w: FontWeight.w700)),
                  _fieldLabel(m, 'Name'),
                  TextField(
                    controller: name,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: _input(m, 'Dish name'),
                  ),
                  _fieldLabel(m, 'Price'),
                  TextField(
                    controller: price,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: _input(m, '0', prefix: '₦ '),
                  ),
                  _fieldLabel(m, 'Description'),
                  TextField(
                    controller: about,
                    maxLines: 3,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: _input(m, 'What makes it good?'),
                  ),
                  if (_sections.length > 1) ...[
                    _fieldLabel(m, 'Category'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final s in _sections)
                          ChoiceChip(
                            label: Text('${s['name']}'),
                            selected: section == '${s['id']}',
                            showCheckmark: false,
                            selectedColor: m.fill,
                            backgroundColor: m.card,
                            side: BorderSide(
                              color: section == '${s['id']}' ? m.teal : m.line,
                            ),
                            labelStyle: m.t(
                              14,
                              w: FontWeight.w600,
                              c: section == '${s['id']}' ? m.onTeal : m.ink,
                            ),
                            onSelected: (_) =>
                                setSheet(() => section = '${s['id']}'),
                          ),
                      ],
                    ),
                  ],
                  _fieldLabel(m, 'Dietary'),
                  _chips(
                    m,
                    _dietary,
                    dietary,
                    (c, on) =>
                        setSheet(() => on ? dietary.add(c) : dietary.remove(c)),
                  ),
                  _fieldLabel(m, 'Contains (allergens)'),
                  _chips(
                    m,
                    _allergens,
                    allergens,
                    (c, on) => setSheet(
                      () => on ? allergens.add(c) : allergens.remove(c),
                    ),
                  ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: _sheetButton(m, 'Save', () async {
                  final minor = parseNaira(price.text);
                  if (name.text.trim().length < 2 || minor == null) {
                    showVendorToast(context, 'Add a name and a price.');
                    return;
                  }
                  setSheet(() => saving = true);
                  final ok = await _save({
                    'name': name.text.trim(),
                    'base_price_minor': minor,
                    'description': about.text.trim(),
                    'dietary_codes': dietary.toList(),
                    'allergen_codes': allergens.toList(),
                    if (section != null && section != startSection)
                      'section_id': section,
                  }, 'Dish saved');
                  if (!context.mounted) return;
                  if (ok) {
                    if (section != startSection) {
                      _section =
                          '${_sections.firstWhere((s) => '${s['id']}' == section)['name']}';
                    }
                    Navigator.pop(context);
                  } else {
                    setSheet(() => saving = false);
                  }
                }, busy: saving),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _size([JsonObject? size]) async {
    if (_sample) return _sampleNote();
    final m = _M(context);
    final name = TextEditingController(text: '${size?['name'] ?? ''}');
    final current = (size?['price_override_minor'] as num?)?.toInt();
    final price = TextEditingController(
      text: current == null ? '' : (current / 100).toStringAsFixed(0),
    );
    var saving = false;
    await _sheet<void>(
      context,
      (context, setSheet) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sheetTitle(
              m,
              Icons.straighten_rounded,
              size == null ? 'New size' : 'Edit size',
              size == null ? 'Pick one or type your own.' : null,
            ),
            if (size == null) ...[
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in const [
                    'Small',
                    'Regular',
                    'Medium',
                    'Large',
                    'Extra large',
                    'Half portion',
                    'Full portion',
                    'Family size',
                  ])
                    if (!_sizes.any((x) => x['name'] == s))
                      ChoiceChip(
                        label: Text(s),
                        selected: name.text == s,
                        showCheckmark: false,
                        selectedColor: m.fill,
                        backgroundColor: m.card,
                        side: BorderSide(
                          color: name.text == s ? m.teal : m.line,
                        ),
                        labelStyle: m.t(
                          14,
                          w: FontWeight.w600,
                          c: name.text == s ? m.onTeal : m.ink,
                        ),
                        onSelected: (_) => setSheet(() => name.text = s),
                      ),
                ],
              ),
            ],
            _fieldLabel(m, 'Name'),
            TextField(
              controller: name,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setSheet(() {}),
              style: m.t(16, w: FontWeight.w600),
              decoration: _input(m, 'e.g. Large'),
            ),
            _fieldLabel(m, 'Price for this size'),
            TextField(
              controller: price,
              keyboardType: TextInputType.number,
              style: m.t(16, w: FontWeight.w600),
              decoration: _input(
                m,
                'Same as the dish (${menuMoney((_item['base_price_minor'] as num?)?.toInt())})',
                prefix: '₦ ',
              ),
            ),
            const SizedBox(height: 20),
            _sheetButton(m, 'Save', () async {
              if (name.text.trim().isEmpty) return;
              setSheet(() => saving = true);
              try {
                final minor = parseNaira(price.text);
                if (size == null) {
                  await kit.addSize(_id, name.text.trim(), minor);
                } else {
                  await kit._food(
                    'PATCH',
                    '/api/v1/vendor/food/items/{itemId}/variants/{variantId}',
                    params: {'itemId': _id, 'variantId': '${size['id']}'},
                    body: {
                      'name': name.text.trim(),
                      if (minor != null) 'price_override_minor': minor,
                      if (minor == null) 'clear_price_override': true,
                      'expected_version': size['version'],
                    },
                  );
                }
                _changed = true;
                await _load();
                if (context.mounted) Navigator.pop(context);
              } catch (_) {
                setSheet(() => saving = false);
                if (context.mounted) {
                  showVendorToast(context, 'Couldn’t save. Try again.');
                }
              }
            }, busy: saving),
            if (size != null)
              TextButton(
                onPressed: () async {
                  try {
                    await kit._food(
                      'POST',
                      '/api/v1/vendor/food/items/{itemId}/variants/{variantId}/archive',
                      params: {'itemId': _id, 'variantId': '${size['id']}'},
                      body: {'expected_version': size['version']},
                    );
                    _changed = true;
                    await _load();
                    if (context.mounted) Navigator.pop(context);
                  } catch (_) {
                    if (context.mounted) {
                      showVendorToast(context, 'Couldn’t remove it.');
                    }
                  }
                },
                style: TextButton.styleFrom(foregroundColor: m.red),
                child: const Text('Remove this size'),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _menu(String action) async {
    if (_sample) return _sampleNote();
    switch (action) {
      case 'pause':
      case 'resume':
        await _save({
          'status': action == 'pause' ? 'PAUSED' : 'ACTIVE',
        }, action == 'pause' ? 'Hidden from your menu' : 'Back on your menu');
      case 'remove':
        final sure = await showConfirmSheet(
          context,
          title: 'Remove ${widget.entry.name}?',
          message:
              'It comes off your menu straight away. Past orders still show it.',
          action: 'Remove',
        );
        if (!sure || !mounted) return;
        try {
          await kit.removeDish(_id);
          if (mounted) {
            showVendorToast(context, '${widget.entry.name} removed');
            Navigator.pop(context, true);
          }
        } catch (_) {
          if (mounted) showVendorToast(context, 'Couldn’t remove it.');
        }
    }
  }

  Future<void> _openExtras() async {
    if (_sample) return _sampleNote();
    final changed = await orderPage<bool>(
      context,
      DishExtrasScreen(
        runtime: widget.runtime,
        itemId: _id,
        name: '${_item['name'] ?? widget.entry.name}',
      ),
    );
    if (changed == true) _changed = true;
    await _load();
  }

  Future<void> _preview() async {
    if (_sample) return _sampleNote();
    await showDishPricePreview(
      context,
      runtime: widget.runtime,
      itemId: _id,
      name: '${_item['name'] ?? widget.entry.name}',
      basePrice: (_item['base_price_minor'] as num?)?.toInt() ?? 0,
      sizes: _sizes,
      groups: _groups,
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final price = (_item['base_price_minor'] as num?)?.toInt();
    final about = '${_item['description'] ?? ''}';
    final paused = _item['status'] == 'PAUSED';
    final refs = [
      for (final e in (_item['media'] as List? ?? const []))
        '${jsonObject(e)['media_ref']}',
    ].where((r) => r.isNotEmpty && r != 'null').toList();
    if (refs.isEmpty && widget.entry.mediaRef != null) {
      refs.add(widget.entry.mediaRef!);
    }
    final dietary = [
      for (final c in (_item['dietary_codes'] as List? ?? const []))
        _codeLabel('$c'),
    ];
    final allergens = [
      for (final c in (_item['allergen_codes'] as List? ?? const []))
        _codeLabel('$c'),
    ];
    final on = _available && !paused;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        backgroundColor: m.canvas,
        appBar: AppBar(
          backgroundColor: m.canvas,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          leading: IconButton(
            onPressed: () => Navigator.pop(context, _changed),
            icon: Icon(Icons.arrow_back_rounded, color: m.ink),
          ),
          actions: [
            if (_canEdit)
              TextButton.icon(
                onPressed: _busy ? null : _edit,
                style: TextButton.styleFrom(
                  foregroundColor: m.teal,
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('Edit'),
              ),
            if (_canSwitch || _canRemove)
              PopupMenuButton<String>(
                icon: Icon(Icons.more_horiz_rounded, color: m.ink),
                onSelected: _menu,
                itemBuilder: (_) => [
                  if (_canSwitch)
                    PopupMenuItem(
                      value: paused ? 'resume' : 'pause',
                      child: Text(paused ? 'Show on menu' : 'Hide from menu'),
                    ),
                  if (_canRemove)
                    PopupMenuItem(
                      value: 'remove',
                      child: Text(
                        'Remove dish',
                        style: TextStyle(color: m.red),
                      ),
                    ),
                ],
              ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
          children: [
            _PhotoHeader(
              runtime: widget.runtime,
              targetType: 'FOOD_ITEM',
              targetRef: _id,
              refs: refs,
              sample: widget.entry.row['sample_photo']?.toString(),
              onManage: _photos,
              hint: 'Dishes with a photo sell more',
            ),
            const SizedBox(height: 18),
            Text(
              '${_item['name'] ?? widget.entry.name}',
              style: m
                  .t(_Type.title + 2, w: FontWeight.w800)
                  .copyWith(letterSpacing: -.5, height: 1.15),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  menuMoney(price),
                  style: m.t(22, w: FontWeight.w800, c: m.teal),
                ),
                const SizedBox(width: 10),
                if (_section.isNotEmpty)
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: m.dark
                            ? const Color(0xFF2A2C30)
                            : const Color(0xFFF0F3F4),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        _section,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: m.t(13, w: FontWeight.w600, c: m.muted),
                      ),
                    ),
                  ),
              ],
            ),
            if (about.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                about,
                style: m.t(_Type.value, c: m.muted).copyWith(height: 1.5),
              ),
            ],
            const SizedBox(height: 18),
            // Taking orders: the daily switch. The card only changes colour
            // when it is the exception (sold out or hidden).
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              decoration: on
                  ? m.box()
                  : BoxDecoration(
                      color: m.amber.withValues(alpha: m.dark ? .16 : .08),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: m.amber.withValues(alpha: .35)),
                    ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          paused
                              ? 'Hidden from your menu'
                              : on
                              ? 'Taking orders'
                              : 'Sold out',
                          style: m.t(
                            16,
                            w: FontWeight.w700,
                            c: on ? m.ink : m.amber,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          paused
                              ? 'Customers can’t see it'
                              : on
                              ? 'Switch off when it runs out'
                              : 'Customers see it but can’t order',
                          style: m.t(_Type.note, c: m.muted),
                        ),
                      ],
                    ),
                  ),
                  if (paused)
                    TextButton(
                      onPressed: () => _menu('resume'),
                      child: const Text('Show'),
                    )
                  else
                    MenuSwitch(
                      value: _available,
                      onChanged: (v) async {
                        setState(() => _available = v);
                        if (_sample) return;
                        try {
                          await kit.setAvailable(_id, v);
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
            _OptionCard(
              icon: Icons.straighten_rounded,
              color: m.teal,
              title: 'Sizes',
              about: 'Let customers pick a size, like Regular or Large.',
              addLabel: _canEdit ? 'Add a size' : null,
              onAdd: () => _size(),
              children: [
                for (final s in _sizes)
                  _recordRow(
                    m,
                    title: '${s['name']}',
                    value: menuMoney(
                      (s['price_override_minor'] as num?)?.toInt() ?? price,
                    ),
                    onTap: _canEdit ? () => _size(s) : null,
                  ),
              ],
            ),
            _OptionCard(
              icon: Icons.add_circle_outline_rounded,
              color: m.teal,
              title: 'Extras',
              about: 'Sides and add-ons customers can choose.',
              addLabel: !_canEdit
                  ? null
                  : _groups.isEmpty
                  ? 'Add extras'
                  : 'Manage extras',
              onAdd: _openExtras,
              children: [
                for (final g in _groups)
                  _recordRow(
                    m,
                    title: '${g['name']}',
                    note: [
                      _ruleText(g),
                      for (final x in (g['modifiers'] as List? ?? const []))
                        '${jsonObject(x)['name']}',
                    ].join(' · '),
                    onTap: _canEdit ? _openExtras : null,
                  ),
              ],
            ),
            _OptionCard(
              icon: Icons.eco_outlined,
              color: m.teal,
              title: 'Dietary & allergens',
              about: 'Help customers with diets and allergies choose safely.',
              addLabel: !_canEdit
                  ? null
                  : dietary.isEmpty && allergens.isEmpty
                  ? 'Add dietary info'
                  : 'Edit',
              onAdd: _edit,
              children: [
                if (dietary.isNotEmpty)
                  _recordRow(
                    m,
                    title: 'Suits',
                    note: dietary.join(' · '),
                    onTap: _canEdit ? _edit : null,
                  ),
                if (allergens.isNotEmpty)
                  _recordRow(
                    m,
                    title: 'Contains',
                    note: allergens.join(' · '),
                    tag: _tag(m, 'Allergens'),
                    onTap: _canEdit ? _edit : null,
                  ),
              ],
            ),
            _OptionCard(
              icon: Icons.delivery_dining_outlined,
              color: m.teal,
              title: 'Kitchen & delivery',
              about: 'How long it takes and how riders should carry it.',
              onAdd: () {},
              children: [
                _recordRow(
                  m,
                  title: 'Prep time',
                  value: _profiles?.prepText ?? (_sample ? '10–20 min' : '…'),
                  onTap: !_canSwitch
                      ? null
                      : () async {
                          final p =
                              _profiles ?? DishProfiles(widget.runtime, _id);
                          if (await showPrepSheet(context, p)) {
                            if (mounted) {
                              showVendorToast(this.context, 'Prep time saved');
                            }
                            await _loadProfiles();
                          }
                        },
                ),
                _recordRow(
                  m,
                  title: 'Delivery',
                  value:
                      _profiles?.deliveryText ??
                      (_sample ? 'Hot · Small bag' : '…'),
                  onTap: !_canEdit
                      ? null
                      : () async {
                          final p =
                              _profiles ?? DishProfiles(widget.runtime, _id);
                          if (await showDeliverySheet(context, p)) {
                            if (mounted) {
                              showVendorToast(this.context, 'Delivery saved');
                            }
                            await _loadProfiles();
                          }
                        },
                ),
              ],
            ),
            const SizedBox(height: 16),
            _card(m, [
              _tool(
                m,
                Icons.receipt_long_outlined,
                'Price preview',
                'See exactly what customers pay',
                _preview,
              ),
              if (_tags) ...[
                Divider(height: 1, color: m.line),
                _tool(
                  m,
                  Icons.sell_outlined,
                  'Tags',
                  'Help customers find it in search',
                  () => orderPage<void>(
                    context,
                    TaxonomyWorkspaceScreen(
                      runtime: widget.runtime,
                      sourceType: 'FOOD_ITEM',
                      sourceRef: _id,
                      name: widget.entry.name,
                    ),
                  ),
                ),
              ],
            ]),
          ],
        ),
      ),
    );
  }
}

// ===================== Shop stock =====================

/// One size of a shop product at this branch: its listing and its stock.
class ShopSize {
  ShopSize({
    required this.variant,
    required this.name,
    required this.listingId,
    required this.listingVersion,
    required this.tracked,
    required this.soldOut,
    this.basisId,
    this.available = 0,
  });
  final JsonObject variant;
  final String name, listingId;
  int listingVersion;
  bool tracked, soldOut;
  String? basisId;
  int available;
}

/// Shop calls: sizes with stock, counting on and off, counts, sold out.
class ShopKit {
  ShopKit(this.runtime, this.branchId);
  final VendorRuntime runtime;
  final String branchId;

  Future<JsonObject> _shop(
    String method,
    String path, {
    Map<String, String> params = const {},
    Map<String, String> query = const {},
    JsonObject? body,
  }) async => (await runtime.backend.shopCatalogueApi.request(
    method,
    path,
    pathParameters: params,
    query: query,
    body: body == null ? null : VendorPayload(body),
    command: method == 'GET' ? null : VendorCommand.create(),
  )).object;

  Future<List<JsonObject>> _rows(
    String path, {
    Map<String, String> params = const {},
    Map<String, String> query = const {},
  }) async {
    final data = (await runtime.backend.shopCatalogueApi.request(
      'GET',
      path,
      pathParameters: params,
      query: query,
    )).data;
    return MenuKit._list(data, 'items');
  }

  Future<List<ShopSize>> sizes(String productId) async {
    final results = await Future.wait([
      _rows(
        '/api/v1/vendor/shop/products/{productId}/variants',
        params: {'productId': productId},
      ),
      _rows(
        '/api/v1/vendor/shop/branches/{branchId}/listings',
        params: {'branchId': branchId},
        query: {'product_id': productId, 'limit': '50'},
      ),
      _rows(
        '/api/v1/vendor/shop/branches/{branchId}/inventory/balances',
        params: {'branchId': branchId},
      ),
      runtime.backend.inventoryApi
          .request(
            'GET',
            '/api/v1/vendor/inventory/branches/{branchId}/balances',
            pathParameters: {'branchId': branchId},
          )
          .then((r) => MenuKit._list(r.data, 'items')),
    ]);
    final variants = {
      for (final v in results[0])
        if (v['status'] != 'ARCHIVED') '${v['id']}': v,
    };
    final basisOf = {
      for (final b in results[2])
        '${b['listing_ref']}': b['stock_basis_ref']?.toString(),
    };
    final live = {for (final b in results[3]) '${b['inventory_item_id']}': b};
    return [
      for (final l in results[1])
        if (variants.containsKey(l['variant_ref']) && l['status'] != 'ARCHIVED')
          ShopSize(
            variant: variants[l['variant_ref']]!,
            name: '${variants[l['variant_ref']]!['name']}',
            listingId: '${l['id']}',
            listingVersion: (l['version'] as num?)?.toInt() ?? 0,
            tracked: l['stock_tracking'] != 'UNTRACKED',
            soldOut: l['sold_out'] == true,
            basisId: basisOf['${l['id']}'],
            available:
                (live[basisOf['${l['id']}']]?['available'] as num?)?.toInt() ??
                0,
          ),
    ];
  }

  Future<void> _patchListing(ShopSize size, JsonObject changes) async {
    final saved = await _shop(
      'PATCH',
      '/api/v1/vendor/shop/listings/{listingId}',
      params: {'listingId': size.listingId},
      body: {...changes, 'expected_version': size.listingVersion},
    );
    size.listingVersion =
        (saved['version'] as num?)?.toInt() ?? size.listingVersion + 1;
  }

  Future<String> pieceMeasure() async {
    final all = await _rows(
      '/api/v1/vendor/shop/measurements',
      query: {'limit': '100'},
    );
    return '${all.firstWhere((m) => m['code'] == 'PIECE' && m['status'] == 'ACTIVE', orElse: () => all.firstWhere((m) => m['measurement_family'] == 'COUNT' && m['status'] == 'ACTIVE'))['id']}';
  }

  /// List every size of a product at this branch, reusing its sell units.
  Future<void> sellHere(String productId) async {
    final results = await Future.wait([
      _rows(
        '/api/v1/vendor/shop/products/{productId}/variants',
        params: {'productId': productId},
      ),
      _rows(
        '/api/v1/vendor/shop/products/{productId}/sell-units',
        params: {'productId': productId},
      ),
    ]);
    final model = await _sellingModel(this);
    String? measure;
    for (final v in results[0].where((v) => v['status'] != 'ARCHIVED')) {
      final units = [
        for (final u in results[1])
          if (u['variant_ref'] == v['id'] && u['status'] != 'ARCHIVED')
            '${u['id']}',
      ];
      if (units.isEmpty) {
        measure ??= await pieceMeasure();
        final unit = await _shop(
          'POST',
          '/api/v1/vendor/shop/products/{productId}/sell-units',
          params: {'productId': productId},
          body: {
            'variant_id': v['id'],
            'measure_id': measure,
            'display_name': '${v['name']}',
            'measurement_mode': 'FIXED',
            'price_minor': v['retail_price_minor'],
          },
        );
        units.add('${unit['id']}');
      }
      await _shop(
        'POST',
        '/api/v1/vendor/shop/branches/{branchId}/listings',
        params: {'branchId': branchId},
        body: {
          'variant_id': v['id'],
          'operating_model': model,
          'retail_enabled': true,
          'auto_hide_unavailable': false,
          'stock_tracking': 'UNTRACKED',
          'sell_unit_ids': units,
        },
      );
    }
  }

  Future<void> setSoldOut(ShopSize size, bool soldOut) async {
    await _patchListing(size, {'sold_out': soldOut});
    size.soldOut = soldOut;
  }

  /// Count stock for these sizes, or stop counting.
  Future<void> setCounting(List<ShopSize> sizes, bool counting) async {
    String? measure;
    for (final size in sizes.where((s) => s.tracked != counting)) {
      if (counting && size.basisId == null) {
        measure ??= await pieceMeasure();
        final basis = await _shop(
          'PUT',
          '/api/v1/vendor/shop/branches/{branchId}/inventory/stock-bases',
          params: {'branchId': branchId},
          body: {
            'listing_id': size.listingId,
            'measure_id': measure,
            'consumption_mode': 'SAME_UNIT',
            'allocation_policy': 'FIFO',
          },
        );
        size.basisId = '${basis['id']}';
      }
      await _patchListing(size, {
        'stock_tracking': counting ? 'TRACKED' : 'UNTRACKED',
        'sold_out': false,
      });
      size
        ..tracked = counting
        ..soldOut = false;
    }
  }

  Future<void> setCount(ShopSize size, int quantity) async {
    if (size.basisId == null) return;
    await setShopStock(
      runtime.backend.inventoryApi,
      branchId: branchId,
      itemId: size.basisId!,
      quantity: quantity,
    );
    size.available = quantity;
  }
}

// ===================== Product page =====================

/// One page for a shop product: photos, name and price up top; stock for
/// each size; sizes and prices; details; expert tools at the foot.
class ProductScreen extends StatefulWidget {
  const ProductScreen({
    super.key,
    required this.runtime,
    required this.entry,
    required this.branchId,
  });
  final VendorRuntime runtime;
  final CatalogueItem entry;
  final String branchId;
  @override
  State<ProductScreen> createState() => _ProductScreenState();
}

class _ProductScreenState extends State<ProductScreen> {
  /// Tags show once the platform has published a tag list.
  bool _tags = false;
  late final shop = ShopKit(widget.runtime, widget.branchId);
  late JsonObject _product = widget.entry.row;
  List<ShopSize>? _sizes;
  List<JsonObject> _categories = [];
  bool _changed = false, _busy = false;
  bool get _sample => widget.entry.id.startsWith('sample');

  /// What this person's role allows here: editing a product and its prices
  /// needs catalogue and pricing access; stock staff may show or hide it.
  bool get _canEdit =>
      _sample ||
      widget.runtime.can('vendor.shop.catalogue.manage') &&
          widget.runtime.can('vendor.shop.pricing.manage');
  bool get _canRemove =>
      _sample || widget.runtime.can('vendor.shop.catalogue.manage');
  bool get _canSwitch =>
      _sample ||
      widget.runtime.canAny(const [
        'vendor.shop.catalogue.manage',
        'vendor.shop.inventory.adjust',
      ]);
  String get _id => widget.entry.id;

  @override
  void initState() {
    super.initState();
    if (!_sample) {
      unawaited(
        tagsPublished(widget.runtime, 'SHOP').then((on) {
          if (mounted && on) setState(() => _tags = true);
        }),
      );
    }
    if (_sample) {
      _sizes = [
        for (final s in (widget.entry.row['sample_sizes'] as List? ?? const []))
          ShopSize(
            variant: {'retail_price_minor': jsonObject(s)['price']},
            name: '${jsonObject(s)['name']}',
            listingId: 'sample',
            listingVersion: 1,
            tracked: jsonObject(s)['count'] != null,
            soldOut: jsonObject(s)['sold_out'] == true,
            available: (jsonObject(s)['count'] as num?)?.toInt() ?? 0,
          ),
      ];
    } else {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        shop._shop(
          'GET',
          '/api/v1/vendor/shop/products/{productId}',
          params: {'productId': _id},
        ),
        shop.sizes(_id),
        shop._rows('/api/v1/vendor/shop/categories', query: {'limit': '100'}),
      ]);
      if (!mounted) return;
      setState(() {
        _product = results[0] as JsonObject;
        _sizes = results[1] as List<ShopSize>;
        _categories = (results[2] as List<JsonObject>)
            .where((c) => c['status'] != 'ARCHIVED')
            .toList();
      });
    } catch (_) {
      if (mounted) setState(() => _sizes ??= []);
    }
  }

  void _sampleNote() =>
      showVendorToast(context, 'Sample product. Nothing was saved.');

  Future<bool> _patch(JsonObject fields, String done) async {
    if (_sample) {
      _sampleNote();
      return false;
    }
    setState(() => _busy = true);
    try {
      final now = await shop._shop(
        'GET',
        '/api/v1/vendor/shop/products/{productId}',
        params: {'productId': _id},
      );
      await shop._shop(
        'PATCH',
        '/api/v1/vendor/shop/products/{productId}',
        params: {'productId': _id},
        body: {...fields, 'expected_version': now['version']},
      );
      _changed = true;
      await _load();
      if (mounted) showVendorToast(context, done);
      return true;
    } catch (_) {
      if (mounted) showVendorToast(context, 'Couldn’t save. Try again.');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _photos() async {
    if (_sample) return _sampleNote();
    final changed = await orderPage<bool>(
      context,
      PhotosScreen(
        runtime: widget.runtime,
        targetType: 'SHOP_PRODUCT',
        targetRef: _id,
        refs: [
          for (final r in (_product['media_refs'] as List? ?? const [])) '$r',
        ],
        save: (next) async {
          final now = await shop._shop(
            'GET',
            '/api/v1/vendor/shop/products/{productId}',
            params: {'productId': _id},
          );
          await shop._shop(
            'PATCH',
            '/api/v1/vendor/shop/products/{productId}',
            params: {'productId': _id},
            body: {'media_refs': next, 'expected_version': now['version']},
          );
        },
      ),
    );
    if (changed == true) _changed = true;
    await _load();
  }

  Future<void> _count(ShopSize size) async {
    final next = await showStockCountSheet(
      context,
      name: _sizes!.length > 1
          ? '${widget.entry.name} (${size.name})'
          : widget.entry.name,
      current: size.available,
    );
    if (next == null || next == size.available || !mounted) return;
    if (_sample) return _sampleNote();
    final before = size.available;
    setState(() => size.available = next);
    try {
      await shop.setCount(size, next);
      _changed = true;
      if (mounted) showVendorToast(context, 'Stock saved');
    } catch (_) {
      if (!mounted) return;
      setState(() => size.available = before);
      showVendorToast(context, 'Stock wasn’t saved. Try again.');
    }
  }

  Future<void> _soldOut(ShopSize size, bool available) async {
    if (_sample) {
      setState(() => size.soldOut = !available);
      return;
    }
    setState(() => size.soldOut = !available);
    try {
      await shop.setSoldOut(size, !available);
      _changed = true;
    } catch (_) {
      if (!mounted) return;
      setState(() => size.soldOut = available);
      showVendorToast(context, 'Couldn’t update. Try again.');
    }
  }

  final Map<ShopSize, Timer> _saves = {};
  bool _leaving = false;

  @override
  void dispose() {
    for (final t in _saves.values) {
      t.cancel();
    }
    super.dispose();
  }

  /// Leave the page: save any count still waiting, then tell the list.
  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    final waiting = [
      for (final e in _saves.entries)
        if (e.value.isActive) e.key,
    ];
    for (final t in _saves.values) {
      t.cancel();
    }
    if (waiting.isNotEmpty) setState(() => _busy = true);
    for (final size in waiting) {
      try {
        await shop.setCount(size, size.available);
      } catch (_) {
        if (mounted) {
          showVendorToast(context, 'Stock wasn\u2019t saved. Try again.');
        }
      }
    }
    if (mounted) Navigator.pop(context, _changed);
  }

  /// A tap on − or +: the number changes now and saves a moment after the
  /// last tap, so a run of taps is one save.
  void _step(ShopSize size, int delta) {
    final next = (size.available + delta).clamp(0, 99999);
    if (next == size.available) return;
    HapticFeedback.selectionClick();
    setState(() => size.available = next);
    if (_sample) return;
    _changed = true;
    _saves[size]?.cancel();
    _saves[size] = Timer(const Duration(milliseconds: 900), () async {
      try {
        await shop.setCount(size, size.available);
        _changed = true;
      } catch (_) {
        if (mounted) {
          showVendorToast(context, 'Stock wasn’t saved. Try again.');
        }
        await _load();
      }
    });
  }

  /// Put a product the business sells elsewhere on sale at this branch:
  /// every size, not counted, so it can be ordered straight away.
  Future<void> _sellHere() async {
    if (_sample) return _sampleNote();
    setState(() => _busy = true);
    try {
      await shop.sellHere(_id);
      _changed = true;
      await _load();
      if (mounted) showVendorToast(context, 'Now on sale at this branch');
    } catch (_) {
      if (mounted) {
        showVendorToast(context, 'Couldn\u2019t put it on sale. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Switch between counting stock and a plain on/off switch.
  Future<void> _mode(bool count) async {
    final sizes = _sizes ?? [];
    if (sizes.isEmpty || sizes.every((s) => s.tracked == count)) return;
    List<int>? counts;
    if (count) {
      counts = await _askCounts(sizes);
      if (counts == null || !mounted) return;
    }
    if (_sample) {
      setState(() {
        for (var i = 0; i < sizes.length; i++) {
          sizes[i]
            ..tracked = count
            ..soldOut = !count && sizes[i].available == 0;
          if (counts != null) sizes[i].available = counts[i];
        }
      });
      return;
    }
    setState(() => _busy = true);
    try {
      await shop.setCounting(sizes, count);
      if (counts != null) {
        for (var i = 0; i < sizes.length; i++) {
          await shop.setCount(sizes[i], counts[i]);
        }
      }
      _changed = true;
      if (mounted) {
        showVendorToast(
          context,
          count ? 'Now counting stock' : 'Switched to on or off',
        );
      }
    } catch (_) {
      if (mounted) {
        showVendorToast(context, 'Couldn’t change that. Try again.');
      }
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// One sheet: how many of each size there are right now.
  Future<List<int>?> _askCounts(List<ShopSize> sizes) {
    final m = _M(context);
    final fields = [for (final _ in sizes) TextEditingController()];
    return _sheet<List<int>>(
      context,
      (context, setSheet) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 52,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: m.tint, shape: BoxShape.circle),
              child: Icon(Icons.inventory_2_outlined, color: m.teal, size: 26),
            ),
            const SizedBox(height: 14),
            Text('How many do you have?', style: m.t(22, w: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              'We take one off with every order and mark it sold out at 0.',
              style: m.t(14, c: m.muted).copyWith(height: 1.4),
            ),
            const SizedBox(height: 18),
            for (var i = 0; i < sizes.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        sizes.length == 1 ? 'In stock now' : sizes[i].name,
                        style: m.t(15, w: FontWeight.w600),
                      ),
                    ),
                    SizedBox(
                      width: 120,
                      child: TextField(
                        controller: fields[i],
                        autofocus: i == 0,
                        textAlign: TextAlign.center,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        style: m.t(18, w: FontWeight.w700),
                        decoration: _input(m, '0'),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: _sheetButton(m, 'Start counting', () {
                Navigator.pop(context, [
                  for (final f in fields) int.tryParse(f.text.trim()) ?? 0,
                ]);
              }),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit() async {
    final m = _M(context);
    final name = TextEditingController(text: '${_product['name'] ?? ''}');
    final about = TextEditingController(
      text: '${_product['description'] ?? ''}',
    );
    final brand = TextEditingController(text: '${_product['brand'] ?? ''}');
    String? category = (_product['category_ref'] ?? _product['category_id'])
        ?.toString();
    var saving = false;
    await _sheet<void>(
      context,
      (context, setSheet) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                children: [
                  Text('Edit product', style: m.t(22, w: FontWeight.w700)),
                  _fieldLabel(m, 'Name'),
                  TextField(
                    controller: name,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: _input(m, 'Product name'),
                  ),
                  _fieldLabel(m, 'Brand'),
                  TextField(
                    controller: brand,
                    textCapitalization: TextCapitalization.words,
                    decoration: _input(m, 'e.g. Golden Penny'),
                  ),
                  _fieldLabel(m, 'Description'),
                  TextField(
                    controller: about,
                    maxLines: 3,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: _input(m, 'What is it?'),
                  ),
                  if (_categories.isNotEmpty) ...[
                    _fieldLabel(m, 'Category'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final c in _categories)
                          ChoiceChip(
                            label: Text('${c['name']}'),
                            selected: category == '${c['id']}',
                            showCheckmark: false,
                            selectedColor: m.fill,
                            backgroundColor: m.card,
                            side: BorderSide(
                              color: category == '${c['id']}' ? m.teal : m.line,
                            ),
                            labelStyle: m.t(
                              14,
                              w: FontWeight.w600,
                              c: category == '${c['id']}' ? m.onTeal : m.ink,
                            ),
                            onSelected: (_) =>
                                setSheet(() => category = '${c['id']}'),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: _sheetButton(m, 'Save', () async {
                  if (name.text.trim().length < 2) return;
                  setSheet(() => saving = true);
                  final ok = await _patch({
                    'name': name.text.trim(),
                    'brand': brand.text.trim(),
                    'description': about.text.trim(),
                    'category_id': ?category,
                  }, 'Product saved');
                  if (!context.mounted) return;
                  if (ok) {
                    Navigator.pop(context);
                  } else {
                    setSheet(() => saving = false);
                  }
                }, busy: saving),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _sizePrices(ShopSize size) async {
    if (_sample) return _sampleNote();
    final m = _M(context);
    final retail = (size.variant['retail_price_minor'] as num?)?.toInt();
    final name = TextEditingController(text: size.name);
    final price = TextEditingController(
      text: retail == null ? '' : (retail / 100).toStringAsFixed(0),
    );
    var saving = false;
    await _sheet<void>(
      context,
      (context, setSheet) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sheetTitle(m, Icons.straighten_rounded, 'Edit size'),
            _fieldLabel(m, 'Size'),
            TextField(
              controller: name,
              textCapitalization: TextCapitalization.sentences,
              style: m.t(16, w: FontWeight.w600),
              decoration: _input(m, 'e.g. 50cl'),
            ),
            _fieldLabel(m, 'Price'),
            TextField(
              controller: price,
              keyboardType: TextInputType.number,
              decoration: _input(m, '0', prefix: '₦ '),
            ),
            const SizedBox(height: 20),
            _sheetButton(m, 'Save', () async {
              final minor = parseNaira(price.text);
              if (minor == null) return;
              setSheet(() => saving = true);
              try {
                await shop._shop(
                  'PATCH',
                  '/api/v1/vendor/shop/products/{productId}/variants/{variantId}',
                  params: {
                    'productId': _id,
                    'variantId': '${size.variant['id']}',
                  },
                  body: {
                    if (name.text.trim().isNotEmpty) 'name': name.text.trim(),
                    'retail_price_minor': minor,
                    'expected_version': size.variant['version'],
                  },
                );
                _changed = true;
                await _load();
                if (context.mounted) Navigator.pop(context);
              } catch (_) {
                setSheet(() => saving = false);
                if (context.mounted) {
                  showVendorToast(context, 'Couldn’t save. Try again.');
                }
              }
            }, busy: saving),
            if ((_sizes?.length ?? 0) > 1)
              TextButton(
                onPressed: () async {
                  try {
                    await shop._shop(
                      'POST',
                      '/api/v1/vendor/shop/products/{productId}/variants/{variantId}/archive',
                      params: {
                        'productId': _id,
                        'variantId': '${size.variant['id']}',
                      },
                      body: {'expected_version': size.variant['version']},
                    );
                    _changed = true;
                    await _load();
                    if (context.mounted) Navigator.pop(context);
                  } catch (_) {
                    if (context.mounted) {
                      showVendorToast(context, 'Couldn’t remove it.');
                    }
                  }
                },
                style: TextButton.styleFrom(foregroundColor: m.red),
                child: const Text('Remove this size'),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _addSize() async {
    if (_sample) return _sampleNote();
    final m = _M(context);
    final name = TextEditingController();
    final price = TextEditingController();
    var saving = false;
    await _sheet<void>(
      context,
      (context, setSheet) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('New size', style: m.t(22, w: FontWeight.w700)),
            _fieldLabel(m, 'Name'),
            TextField(
              controller: name,
              autofocus: true,
              decoration: _input(m, 'e.g. 1 litre'),
            ),
            _fieldLabel(m, 'Price'),
            TextField(
              controller: price,
              keyboardType: TextInputType.number,
              decoration: _input(m, '0', prefix: '₦ '),
            ),
            const SizedBox(height: 20),
            _sheetButton(m, 'Add size', () async {
              final minor = parseNaira(price.text);
              if (name.text.trim().isEmpty || minor == null) return;
              setSheet(() => saving = true);
              try {
                await addShopSize(
                  widget.runtime,
                  branchId: widget.branchId,
                  productId: _id,
                  name: name.text.trim(),
                  priceMinor: minor,
                  counted: (_sizes ?? []).any((s) => s.tracked),
                );
                _changed = true;
                await _load();
                if (context.mounted) Navigator.pop(context);
              } catch (_) {
                setSheet(() => saving = false);
                if (context.mounted) {
                  showVendorToast(context, 'Couldn’t add that size.');
                }
              }
            }, busy: saving),
          ],
        ),
      ),
    );
  }

  Future<void> _menu(String action) async {
    if (_sample) return _sampleNote();
    switch (action) {
      case 'pause':
      case 'resume':
        await _patch({
          'status': action == 'pause' ? 'PAUSED' : 'ACTIVE',
        }, action == 'pause' ? 'Hidden from your shop' : 'Back in your shop');
      case 'remove':
        final sure = await showConfirmSheet(
          context,
          title: 'Remove ${widget.entry.name}?',
          message:
              'It comes off your shop straight away. Past orders still show it.',
          action: 'Remove',
        );
        if (!sure || !mounted) return;
        try {
          final now = await shop._shop(
            'GET',
            '/api/v1/vendor/shop/products/{productId}',
            params: {'productId': _id},
          );
          await shop._shop(
            'POST',
            '/api/v1/vendor/shop/products/{productId}/archive',
            params: {'productId': _id},
            body: {'expected_version': now['version']},
          );
          if (mounted) {
            showVendorToast(context, '${widget.entry.name} removed');
            Navigator.pop(context, true);
          }
        } catch (_) {
          if (mounted) showVendorToast(context, 'Couldn’t remove it.');
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final sizes = _sizes;
    final refs = [
      for (final r in (_product['media_refs'] as List? ?? const [])) '$r',
    ].where((r) => r.isNotEmpty).toList();
    if (refs.isEmpty && widget.entry.mediaRef != null) {
      refs.add(widget.entry.mediaRef!);
    }
    final about = '${_product['description'] ?? ''}';
    final brand = '${_product['brand'] ?? ''}';
    final paused = _product['status'] == 'PAUSED';
    final single = (sizes?.length ?? 0) <= 1;
    final firstPrice =
        (sizes?.firstOrNull?.variant['retail_price_minor'] as num?)?.toInt() ??
        widget.entry.priceMinor;
    final category =
        _categories
            .where(
              (c) =>
                  '${c['id']}' ==
                  '${_product['category_ref'] ?? _product['category_id']}',
            )
            .firstOrNull?['name']
            ?.toString() ??
        widget.entry.section;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: m.canvas,
        appBar: AppBar(
          backgroundColor: m.canvas,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          leading: IconButton(
            onPressed: _leave,
            icon: Icon(Icons.arrow_back_rounded, color: m.ink),
          ),
          actions: [
            if (_canEdit)
              TextButton(
                onPressed: _busy ? null : _edit,
                style: TextButton.styleFrom(
                  foregroundColor: m.teal,
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: const Text('Edit'),
              ),
            if (_canSwitch || _canRemove)
              PopupMenuButton<String>(
                icon: Icon(Icons.more_horiz_rounded, color: m.ink),
                onSelected: _menu,
                itemBuilder: (_) => [
                  if (_canSwitch)
                    PopupMenuItem(
                      value: paused ? 'resume' : 'pause',
                      child: Text(paused ? 'Show in shop' : 'Hide from shop'),
                    ),
                  if (_canRemove)
                    PopupMenuItem(
                      value: 'remove',
                      child: Text(
                        'Remove product',
                        style: TextStyle(color: m.red),
                      ),
                    ),
                ],
              ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
          children: [
            _PhotoHeader(
              runtime: widget.runtime,
              targetType: 'SHOP_PRODUCT',
              targetRef: _id,
              refs: refs,
              sample: widget.entry.row['sample_photo']?.toString(),
              onManage: _photos,
              hint: 'Products with a photo sell more',
            ),
            const SizedBox(height: 18),
            Text(
              '${_product['name'] ?? widget.entry.name}',
              style: m
                  .t(_Type.title, w: FontWeight.w700)
                  .copyWith(letterSpacing: -.4),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  single
                      ? menuMoney(firstPrice)
                      : 'From ${menuMoney(widget.entry.priceMinor)}',
                  style: m.t(_Type.figure, w: FontWeight.w700, c: m.teal),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    [category, if (brand.isNotEmpty) brand].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: m.t(_Type.note, c: m.muted),
                  ),
                ),
              ],
            ),
            if (paused)
              Container(
                margin: const EdgeInsets.only(top: 14),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: m.amber.withValues(alpha: m.dark ? .16 : .09),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.visibility_off_outlined,
                      size: 18,
                      color: m.amber,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Hidden from your shop',
                        style: m.t(_Type.label, w: FontWeight.w600),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _menu('resume'),
                      child: const Text('Show'),
                    ),
                  ],
                ),
              ),
            // Stock: the daily job, the same layout on every product.
            _group(m, 'Stock'),
            _StockPanel(
              sizes: sizes,
              single: single,
              busy: _busy,
              onMode: _mode,
              onStep: _step,
              onCount: _count,
              onSwitch: _soldOut,
              onSellHere: _sellHere,
            ),
            if (about.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text(
                about,
                style: m.t(_Type.value, c: m.muted).copyWith(height: 1.5),
              ),
            ],
            // Sizes: each bottle, pack or weight sold, with its price.
            _OptionCard(
              icon: Icons.straighten_rounded,
              color: m.teal,
              title: 'Sizes & prices',
              about: single
                  ? 'Sell it in more than one size? Like 35cl, 50cl and 1 litre.'
                  : 'Each size has its own price and its own stock.',
              addLabel: sizes == null || !_canEdit ? null : 'Add a size',
              onAdd: _addSize,
              children: [
                for (final s in sizes ?? const <ShopSize>[])
                  _recordRow(
                    m,
                    title: s.name,
                    value: menuMoney(
                      (s.variant['retail_price_minor'] as num?)?.toInt(),
                    ),
                    onTap: _canEdit ? () => _sizePrices(s) : null,
                  ),
              ],
            ),
            const SizedBox(height: 6),
            // Expert tools, together.
            _group(m, 'More'),
            _card(m, [
              _tool(
                m,
                Icons.tune_rounded,
                'Selling options',
                'Ways to buy, barcodes, packs and price breaks',
                () async {
                  await orderPage<void>(
                    context,
                    SellingOptionsScreen(
                      runtime: widget.runtime,
                      product: _product,
                      branchId: widget.branchId,
                      sizes: _sizes ?? const [],
                      sample: _sample,
                    ),
                  );
                  if (!_sample) await _load();
                },
              ),
              if (_tags) ...[
                Divider(height: 1, color: m.line),
                _tool(
                  m,
                  Icons.sell_outlined,
                  'Tags',
                  'Help customers find it in search',
                  () => _sample
                      ? _sampleNote()
                      : orderPage<void>(
                          context,
                          TaxonomyWorkspaceScreen(
                            runtime: widget.runtime,
                            sourceType: 'SHOP_PRODUCT',
                            sourceRef: _id,
                            name: widget.entry.name,
                          ),
                        ),
                ),
              ],
            ]),
          ],
        ),
      ),
    );
  }
}

/// The stock card on a product page. A two-way choice up top says how the
/// product is tracked; the rows below follow it, so every product reads
/// the same way.
class _StockPanel extends StatelessWidget {
  const _StockPanel({
    required this.sizes,
    required this.single,
    required this.busy,
    required this.onMode,
    required this.onStep,
    required this.onCount,
    required this.onSwitch,
    required this.onSellHere,
  });
  final VoidCallback onSellHere;
  final List<ShopSize>? sizes;
  final bool single, busy;
  final ValueChanged<bool> onMode;
  final void Function(ShopSize, int) onStep;
  final ValueChanged<ShopSize> onCount;
  final void Function(ShopSize, bool available) onSwitch;

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final sizes = this.sizes;
    if (sizes == null) {
      return Container(
        height: 150,
        decoration: m.box(),
        alignment: Alignment.center,
        child: const CircularProgressIndicator(),
      );
    }
    if (sizes.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: m.box(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: m.tint,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.storefront_outlined, color: m.teal),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Not sold at this branch',
                        style: m.t(_Type.value, w: FontWeight.w700),
                      ),
                      Text(
                        'Customers here can\u2019t see it yet.',
                        style: m.t(_Type.note, c: m.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: _sheetButton(m, 'Sell it here', onSellHere, busy: busy),
            ),
          ],
        ),
      );
    }
    final counted = sizes.any((s) => s.tracked);
    Widget segment(bool count, IconData icon, String label) {
      final on = counted == count;
      return Expanded(
        child: GestureDetector(
          onTap: busy || on ? null : () => onMode(count),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            height: 42,
            decoration: BoxDecoration(
              color: on ? m.card : Colors.transparent,
              borderRadius: BorderRadius.circular(11),
              boxShadow: on
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: m.dark ? .3 : .08,
                        ),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18, color: on ? m.teal : m.muted),
                const SizedBox(width: 7),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      style: m.t(
                        14,
                        w: FontWeight.w700,
                        c: on ? m.ink : m.muted,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: m.box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: m.dark
                    ? const Color(0xFF2A2C30)
                    : const Color(0xFFF0F3F4),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  segment(true, Icons.pin_outlined, 'Count it'),
                  segment(false, Icons.toggle_on_outlined, 'On or off'),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: Text(
                counted
                    ? 'Goes down with every order. Sells out by itself at 0.'
                    : 'No count. You switch it off when it runs out.',
                key: ValueKey(counted),
                style: m.t(_Type.note, c: m.muted).copyWith(height: 1.35),
              ),
            ),
          ),
          if (busy)
            const LinearProgressIndicator(minHeight: 2)
          else
            const SizedBox(height: 2),
          for (var i = 0; i < sizes.length; i++) ...[
            if (i > 0)
              Divider(height: 1, indent: 16, endIndent: 16, color: m.line),
            _line(m, sizes[i]),
          ],
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _pill(_M m, String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: m.dark ? .2 : .1),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          text,
          style: m.t(12, w: FontWeight.w700, c: color),
        ),
      ],
    ),
  );

  Widget _line(_M m, ShopSize s) {
    final (label, color) = s.tracked
        ? (s.available == 0
              ? ('Out of stock', m.red)
              : s.available <= 5
              ? ('Running low', m.amber)
              : ('In stock', m.teal))
        : (s.soldOut ? ('Sold out', m.amber) : ('In stock', m.teal));
    Widget round(IconData icon, VoidCallback? onTap) => Material(
      color: Colors.transparent,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox.square(
          dimension: 38,
          child: Icon(icon, size: 20, color: onTap == null ? m.line : m.ink),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  single
                      ? (s.tracked ? 'In stock now' : 'Selling now')
                      : s.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: m.t(_Type.value, w: FontWeight.w600),
                ),
                const SizedBox(height: 5),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: _pill(m, label, color),
                ),
              ],
            ),
          ),
          if (s.tracked)
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: m.line),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  round(
                    Icons.remove_rounded,
                    busy || s.available == 0 ? null : () => onStep(s, -1),
                  ),
                  InkWell(
                    onTap: busy ? null : () => onCount(s),
                    borderRadius: BorderRadius.circular(8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 44),
                      child: Text(
                        '${s.available}',
                        textAlign: TextAlign.center,
                        style: m
                            .t(
                              18,
                              w: FontWeight.w800,
                              c: color == m.teal ? m.ink : color,
                            )
                            .copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                    ),
                  ),
                  round(Icons.add_rounded, busy ? null : () => onStep(s, 1)),
                ],
              ),
            )
          else
            MenuSwitch(
              value: !s.soldOut,
              onChanged: busy ? (_) {} : (v) => onSwitch(s, v),
            ),
        ],
      ),
    );
  }
}

// ===================== Add a product =====================

/// The branch's selling model, set up once when a shop has none.
Future<String> _sellingModel(ShopKit shop) async {
  final config = await shop._shop(
    'GET',
    '/api/v1/vendor/shop/branches/{branchId}/operating-models',
    params: {'branchId': shop.branchId},
  );
  final models = [
    for (final m in (config['models'] as List? ?? const [])) '$m',
  ];
  if (config['primary_model'] != null) return '${config['primary_model']}';
  if (models.isNotEmpty) return models.first;
  final eligible = [
    for (final m in (config['eligible_models'] as List? ?? const [])) '$m',
  ];
  final model = eligible.isEmpty ? 'RETAIL' : eligible.first;
  await shop._shop(
    'PUT',
    '/api/v1/vendor/shop/branches/{branchId}/operating-models',
    params: {'branchId': shop.branchId},
    body: {
      'models': [model],
      'primary_model': model,
      'expected_version': (config['version'] as num?)?.toInt() ?? 0,
    },
  );
  return model;
}

/// A size of a product, on sale at this branch: the variant, its sell
/// unit, the branch listing and, when counted, its stock record.
Future<ShopSize> addShopSize(
  VendorRuntime runtime, {
  required String branchId,
  required String productId,
  required String name,
  required int priceMinor,
  required bool counted,
  String? model,
  String? measure,
}) async {
  final shop = ShopKit(runtime, branchId);
  model ??= await _sellingModel(shop);
  measure ??= await shop.pieceMeasure();
  final variant = await shop._shop(
    'POST',
    '/api/v1/vendor/shop/products/{productId}/variants',
    params: {'productId': productId},
    body: {
      'name': name,
      'package_level': 'EACH',
      'pack_quantity': 1,
      'retail_price_minor': priceMinor,
    },
  );
  final unit = await shop._shop(
    'POST',
    '/api/v1/vendor/shop/products/{productId}/sell-units',
    params: {'productId': productId},
    body: {
      'variant_id': variant['id'],
      'measure_id': measure,
      'display_name': name,
      'measurement_mode': 'FIXED',
      'price_minor': priceMinor,
    },
  );
  final listing = await shop._shop(
    'POST',
    '/api/v1/vendor/shop/branches/{branchId}/listings',
    params: {'branchId': branchId},
    body: {
      'variant_id': variant['id'],
      'operating_model': model,
      'retail_enabled': true,
      'auto_hide_unavailable': false,
      'stock_tracking': counted ? 'TRACKED' : 'UNTRACKED',
      'sell_unit_ids': [unit['id']],
    },
  );
  String? basis;
  if (counted) {
    basis =
        '${(await shop._shop('PUT', '/api/v1/vendor/shop/branches/{branchId}/inventory/stock-bases', params: {'branchId': branchId}, body: {'listing_id': listing['id'], 'measure_id': measure, 'consumption_mode': 'SAME_UNIT', 'allocation_policy': 'FIFO'}))['id']}';
  }
  return ShopSize(
    variant: variant,
    name: name,
    listingId: '${listing['id']}',
    listingVersion: (listing['version'] as num?)?.toInt() ?? 1,
    tracked: counted,
    soldOut: false,
    basisId: basis,
  );
}

/// One sheet for a new product: photo, name, price, category, and whether
/// to count stock, with how many there are now.
Future<bool> showAddProductSheet(
  BuildContext context, {
  required VendorRuntime runtime,
  required String branchId,
}) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _AddProduct(runtime: runtime, branchId: branchId),
    ) ??
    false;

class _AddProduct extends StatefulWidget {
  const _AddProduct({required this.runtime, required this.branchId});
  final VendorRuntime runtime;
  final String branchId;
  @override
  State<_AddProduct> createState() => _AddProductState();
}

/// One size being added: its name, price and, when counted, how many.
class _NewSize {
  final name = TextEditingController();
  final price = TextEditingController();
  final stock = TextEditingController();
}

class _AddProductState extends State<_AddProduct> {
  late final shop = ShopKit(widget.runtime, widget.branchId);
  final _name = TextEditingController();
  final _brand = TextEditingController();
  final List<_NewSize> _sizes = [_NewSize()];
  (Uint8List, String, String)? _photo;
  List<JsonObject> _categories = [];
  String? _category;
  bool _count = true, _loading = true, _saving = false, _more = false;
  String? _error;
  String? _productId;

  /// Sizes already created, so a retry after a failure doesn't repeat them.
  final Set<_NewSize> _made = {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (HomeSample.on) {
      setState(() {
        _categories = [
          {'id': 'c1', 'name': 'Drinks'},
          {'id': 'c2', 'name': 'Groceries'},
        ];
        _category = 'c1';
        _loading = false;
      });
      return;
    }
    try {
      final rows = await shop._rows(
        '/api/v1/vendor/shop/categories',
        query: {'limit': '100'},
      );
      if (!mounted) return;
      setState(() {
        _categories = rows.where((c) => c['status'] != 'ARCHIVED').toList();
        _category = _categories.firstOrNull?['id']?.toString();
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Couldn’t open your shop. Check your connection.';
        });
      }
    }
  }

  Future<void> _newCategory() async {
    final name = await _askText(context, 'New category', 'e.g. Drinks');
    if (name == null || name.trim().length < 2) return;
    if (HomeSample.on) {
      setState(() {
        _categories = [
          ..._categories,
          {'id': 'c${_categories.length + 1}', 'name': name.trim()},
        ];
        _category = 'c${_categories.length}';
      });
      return;
    }
    try {
      final made = await shop._shop(
        'POST',
        '/api/v1/vendor/shop/categories',
        body: {'name': name.trim()},
      );
      if (!mounted) return;
      setState(() {
        _categories = [..._categories, made];
        _category = '${made['id']}';
      });
    } catch (_) {
      if (mounted) showVendorToast(context, 'Couldn’t add that category.');
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final several = _sizes.length > 1;
    String? problem;
    if (name.length < 2) {
      problem = 'Give the product a name.';
    } else if (_category == null) {
      problem = 'Choose a category.';
    } else {
      final names = <String>{};
      for (final s in _sizes) {
        final price = parseNaira(s.price.text);
        final label = s.name.text.trim();
        if (price == null || price <= 0) {
          problem = several ? 'Add a price for every size.' : 'Add a price.';
          break;
        }
        if (several && label.isEmpty) {
          problem = 'Name every size, like 50cl or 1 litre.';
          break;
        }
        if (!names.add(label.toLowerCase())) {
          problem = 'Two sizes have the same name.';
          break;
        }
      }
    }
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    if (HomeSample.on) {
      showVendorToast(context, 'Sample shop. Nothing was saved.');
      Navigator.pop(context, false);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final model = await _sellingModel(shop);
      final measure = await shop.pieceMeasure();
      _productId ??=
          '${(await shop._shop('POST', '/api/v1/vendor/shop/products', body: {
            'name': name,
            'category_id': _category,
            'product_class': 'PACKAGED',
            'operating_models': [model],
            if (_brand.text.trim().isNotEmpty) 'brand': _brand.text.trim(),
          }))['id']}';
      for (final s in _sizes) {
        if (_made.contains(s)) continue;
        final label = s.name.text.trim();
        final size = await addShopSize(
          widget.runtime,
          branchId: widget.branchId,
          productId: _productId!,
          name: label.isEmpty ? 'Regular' : label,
          priceMinor: parseNaira(s.price.text)!,
          counted: _count,
          model: model,
          measure: measure,
        );
        _made.add(s);
        final stock = int.tryParse(s.stock.text.trim()) ?? 0;
        if (_count && stock > 0) await shop.setCount(size, stock);
      }
      if (_photo != null) {
        try {
          final ref = await MenuKit(
            widget.runtime,
          ).uploadPhoto('SHOP_PRODUCT', _productId!, _photo!);
          final now = await shop._shop(
            'GET',
            '/api/v1/vendor/shop/products/{productId}',
            params: {'productId': _productId!},
          );
          await shop._shop(
            'PATCH',
            '/api/v1/vendor/shop/products/{productId}',
            params: {'productId': _productId!},
            body: {
              'media_refs': [ref],
              'expected_version': now['version'],
            },
          );
        } catch (_) {
          // The product is saved; the photo can be added from its page.
        }
      }
      final now = await shop._shop(
        'GET',
        '/api/v1/vendor/shop/products/{productId}',
        params: {'productId': _productId!},
      );
      if (now['status'] != 'ACTIVE') {
        await shop._shop(
          'PATCH',
          '/api/v1/vendor/shop/products/{productId}',
          params: {'productId': _productId!},
          body: {'status': 'ACTIVE', 'expected_version': now['version']},
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = _errorText(e, 'Couldn’t add the product. Try again.');
        });
      }
    }
  }

  Widget _sizeCard(_M m, int i) {
    final s = _sizes[i];
    final several = _sizes.length > 1;
    TextField field(
      TextEditingController c,
      String hint, {
      String? prefix,
      bool number = false,
    }) => TextField(
      controller: c,
      keyboardType: number ? TextInputType.number : TextInputType.text,
      inputFormatters: number && prefix == null
          ? [FilteringTextInputFormatter.digitsOnly]
          : null,
      textCapitalization: TextCapitalization.sentences,
      style: m.t(16, w: FontWeight.w600),
      decoration: _input(m, hint, prefix: prefix).copyWith(fillColor: m.card),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: m.dark ? const Color(0xFF202225) : const Color(0xFFF4F6F7),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                several ? 'Size ${i + 1}' : 'Size and price',
                style: m.t(13.5, w: FontWeight.w700, c: m.muted),
              ),
              const Spacer(),
              if (several)
                InkWell(
                  onTap: () => setState(() => _sizes.removeAt(i)),
                  borderRadius: BorderRadius.circular(99),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(Icons.close_rounded, size: 20, color: m.muted),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 5,
                child: field(s.name, several ? 'e.g. 50cl' : 'Size (optional)'),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 4,
                child: field(s.price, 'Price', prefix: '₦ ', number: true),
              ),
            ],
          ),
          if (_count) ...[
            const SizedBox(height: 10),
            field(s.stock, 'How many do you have?', number: true),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .9,
        child: Column(
          children: [
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                      children: [
                        Text('New product', style: m.t(22, w: FontWeight.w700)),
                        const SizedBox(height: 16),
                        InkWell(
                          onTap: () async {
                            final p = await pickMenuPhoto();
                            if (p != null && mounted) {
                              setState(() => _photo = p);
                            }
                          },
                          borderRadius: BorderRadius.circular(18),
                          child: Container(
                            height: 150,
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
                                        'Products with a photo sell more',
                                        style: m.t(13, c: m.muted),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                        _fieldLabel(m, 'Product name'),
                        TextField(
                          controller: _name,
                          textCapitalization: TextCapitalization.sentences,
                          style: m.t(16, w: FontWeight.w600),
                          decoration: _input(m, 'e.g. Coca-Cola'),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Just the name. Sizes like 50cl go below.',
                            style: m.t(12.5, c: m.muted),
                          ),
                        ),
                        _fieldLabel(m, 'Category'),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final c in _categories)
                              ChoiceChip(
                                label: Text('${c['name']}'),
                                selected: _category == '${c['id']}',
                                showCheckmark: false,
                                selectedColor: m.fill,
                                backgroundColor: m.card,
                                side: BorderSide(
                                  color: _category == '${c['id']}'
                                      ? m.teal
                                      : m.line,
                                ),
                                labelStyle: m.t(
                                  14,
                                  w: FontWeight.w600,
                                  c: _category == '${c['id']}'
                                      ? m.onTeal
                                      : m.ink,
                                ),
                                onSelected: (_) =>
                                    setState(() => _category = '${c['id']}'),
                              ),
                            ActionChip(
                              avatar: Icon(Icons.add_rounded, color: m.teal),
                              label: const Text('New'),
                              onPressed: _newCategory,
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        // Count stock decides whether each size asks how many.
                        Container(
                          padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
                          decoration: BoxDecoration(
                            color: m.tint.withValues(alpha: .5),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Count stock',
                                      style: m.t(15, w: FontWeight.w700),
                                    ),
                                    Text(
                                      _count
                                          ? 'It sells out by itself at zero'
                                          : 'You switch it off when it runs out',
                                      style: m.t(13, c: m.muted),
                                    ),
                                  ],
                                ),
                              ),
                              MenuSwitch(
                                value: _count,
                                onChanged: (v) => setState(() => _count = v),
                              ),
                            ],
                          ),
                        ),
                        _fieldLabel(
                          m,
                          _sizes.length > 1 ? 'Sizes and prices' : 'Price',
                        ),
                        for (var i = 0; i < _sizes.length; i++) _sizeCard(m, i),
                        Material(
                          color: m.tint.withValues(alpha: m.dark ? .4 : .5),
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => setState(() => _sizes.add(_NewSize())),
                            child: SizedBox(
                              height: 50,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.add_rounded, color: m.teal),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Add another size',
                                    style: m.t(
                                      15,
                                      w: FontWeight.w700,
                                      c: m.teal,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (_sizes.length == 1)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              'Sell it in more than one size? Like 35cl, 50cl and 1 litre.',
                              style: m.t(12.5, c: m.muted),
                            ),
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
                          label: const Text('Brand'),
                        ),
                        if (_more)
                          TextField(
                            controller: _brand,
                            textCapitalization: TextCapitalization.words,
                            style: m.t(16, w: FontWeight.w600),
                            decoration: _input(m, 'e.g. Coca-Cola'),
                          ),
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
                child: _sheetButton(
                  m,
                  'Add to shop',
                  _loading ? null : _save,
                  busy: _saving,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ===================== Add: new or from other branches =====================

/// The first step of adding to a shop with other branches: make something
/// new, or bring in what the business already sells elsewhere.
Future<String?> showAddChoice(BuildContext context, {required int elsewhere}) {
  final m = _M(context);
  Widget option(
    BuildContext context,
    String value,
    IconData icon,
    String title,
    String note,
  ) => Material(
    color: m.card,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => Navigator.pop(context, value),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: m.line),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: m.tint,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: m.teal, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: m.t(16, w: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    note,
                    style: m.t(13.5, c: m.muted).copyWith(height: 1.3),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: m.muted),
          ],
        ),
      ),
    ),
  );
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (context) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Add a product', style: m.t(22, w: FontWeight.w700)),
            const SizedBox(height: 16),
            option(
              context,
              'new',
              Icons.add_rounded,
              'New product',
              'Something you haven’t sold before',
            ),
            const SizedBox(height: 10),
            option(
              context,
              'existing',
              Icons.storefront_outlined,
              'From your other branches',
              elsewhere == 1
                  ? '1 product you sell at another branch'
                  : '$elsewhere products you sell at other branches',
            ),
          ],
        ),
      ),
    ),
  );
}

/// Pick products the business sells at other branches and put them on
/// sale here in one go.
Future<int> showBringInSheet(
  BuildContext context, {
  required VendorRuntime runtime,
  required String branchId,
  required List<CatalogueItem> items,
}) async =>
    await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) =>
          _BringIn(runtime: runtime, branchId: branchId, items: items),
    ) ??
    0;

class _BringIn extends StatefulWidget {
  const _BringIn({
    required this.runtime,
    required this.branchId,
    required this.items,
  });
  final VendorRuntime runtime;
  final String branchId;
  final List<CatalogueItem> items;
  @override
  State<_BringIn> createState() => _BringInState();
}

class _BringInState extends State<_BringIn> {
  final _picked = <String>{};
  String _query = '';
  bool _saving = false;
  int _done = 0;

  Future<void> _save() async {
    if (HomeSample.on) {
      showVendorToast(context, 'Sample shop. Nothing was saved.');
      Navigator.pop(context, 0);
      return;
    }
    setState(() {
      _saving = true;
      _done = 0;
    });
    final shop = ShopKit(widget.runtime, widget.branchId);
    var ok = 0;
    for (final id in _picked.toList()) {
      try {
        await shop.sellHere(id);
        ok++;
        _picked.remove(id);
      } catch (_) {}
      if (mounted) setState(() => _done++);
    }
    if (!mounted) return;
    if (_picked.isEmpty) {
      Navigator.pop(context, ok);
    } else {
      setState(() => _saving = false);
      showVendorToast(
        context,
        ok == 0
            ? 'Couldn’t add them. Try again.'
            : '$ok added. ${_picked.length} didn’t go through, try again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final q = _query.trim().toLowerCase();
    final shown = widget.items
        .where((e) => q.isEmpty || e.name.toLowerCase().contains(q))
        .toList();
    final total = _picked.length + (_saving ? _done : 0);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .88,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              'From your other branches',
              style: m.t(22, w: FontWeight.w700),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
            child: Text(
              'Pick what this branch sells too. Name, photos and prices come '
              'with it.',
              style: m.t(14, c: m.muted).copyWith(height: 1.35),
            ),
          ),
          if (widget.items.length > 6)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: _input(m, 'Search products').copyWith(
                  prefixIcon: Icon(Icons.search_rounded, color: m.muted),
                ),
              ),
            ),
          Expanded(
            child: shown.isEmpty
                ? Center(
                    child: Text(
                      'Nothing matches “$_query”',
                      style: m.t(14, c: m.muted),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    itemCount: shown.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, i) {
                      final e = shown[i];
                      final on = _picked.contains(e.id);
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        decoration: BoxDecoration(
                          color: on
                              ? m.tint.withValues(alpha: m.dark ? .7 : .55)
                              : m.card,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: on ? m.teal : m.line,
                            width: on ? 1.5 : 1,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: _saving
                              ? null
                              : () => setState(
                                  () => on
                                      ? _picked.remove(e.id)
                                      : _picked.add(e.id),
                                ),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: SizedBox.square(
                                    dimension: 52,
                                    child: ColoredBox(
                                      color: m.tint,
                                      child: e.mediaRef == null
                                          ? Icon(
                                              Icons.shopping_bag_outlined,
                                              color: m.teal,
                                            )
                                          : IgnorePointer(
                                              child: MediaPreview(
                                                runtime: widget.runtime,
                                                targetType: e.mediaTarget,
                                                targetRef: e.id,
                                                ref: e.mediaRef!,
                                              ),
                                            ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        e.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: m.t(15, w: FontWeight.w600),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        menuMoney(e.priceMinor),
                                        style: m.t(13.5, c: m.muted),
                                      ),
                                    ],
                                  ),
                                ),
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  width: 26,
                                  height: 26,
                                  decoration: BoxDecoration(
                                    color: on ? m.fill : Colors.transparent,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: on ? m.teal : m.line,
                                      width: 2,
                                    ),
                                  ),
                                  child: on
                                      ? Icon(
                                          Icons.check_rounded,
                                          size: 16,
                                          color: m.onTeal,
                                        )
                                      : null,
                                ),
                                const SizedBox(width: 6),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: _sheetButton(
                m,
                _saving
                    ? 'Adding $_done of $total…'
                    : _picked.isEmpty
                    ? 'Pick products'
                    : 'Sell ${_picked.length == 1 ? 'it' : 'these ${_picked.length}'} here',
                _picked.isEmpty ? null : _save,
                busy: false,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
