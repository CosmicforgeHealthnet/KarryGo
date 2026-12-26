part of 'menu_v2.dart';

// Menu tools: categories, photos, barcode lookup and the confirm sheet.

/// The app's own "are you sure" sheet: a title, what happens, and one
/// clear action. Red when it removes something.
Future<bool> showConfirmSheet(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  bool danger = true,
}) async {
  final m = _M(context);
  final ok = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (context) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 52,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: (danger ? m.red : m.teal).withValues(
                  alpha: m.dark ? .2 : .1,
                ),
                shape: BoxShape.circle,
              ),
              child: Icon(
                danger ? Icons.delete_outline_rounded : Icons.help_outline,
                color: danger ? m.red : m.teal,
                size: 26,
              ),
            ),
            const SizedBox(height: 14),
            Text(title, style: m.t(21, w: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(message, style: m.t(14.5, c: m.muted).copyWith(height: 1.45)),
            const SizedBox(height: 22),
            _sheetButton(
              m,
              action,
              () => Navigator.pop(context, true),
              color: danger ? m.red : null,
            ),
            const SizedBox(height: 6),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              style: TextButton.styleFrom(
                foregroundColor: m.ink,
                minimumSize: const Size.fromHeight(48),
              ),
              child: const Text('Keep it'),
            ),
          ],
        ),
      ),
    ),
  );
  return ok == true;
}

// ===================== Categories =====================

/// Categories in the order customers see them: drag to reorder, tap to
/// rename or remove, add a new one. Shop also lists removed categories
/// so they can be brought back.
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({
    super.key,
    required this.runtime,
    required this.food,
    this.menuId,
    this.counts = const {},
  });
  final VendorRuntime runtime;
  final bool food;
  final String? menuId;

  /// How many dishes or products each category holds, by name.
  final Map<String, int> counts;
  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  late final kit = MenuKit(widget.runtime);
  late final shop = ShopKit(widget.runtime, '');
  List<JsonObject>? _rows;
  List<JsonObject> _removed = [];
  bool _changed = false, _saving = false;
  String? _error;
  bool get _sample => HomeSample.on;

  @override
  void initState() {
    super.initState();
    if (_sample) {
      _rows = [
        for (final (i, n)
            in (widget.food
                    ? ['Main meals', 'Sides', 'Drinks']
                    : ['Drinks', 'Groceries'])
                .indexed)
          {'id': 's$i', 'name': n},
      ];
    } else {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    try {
      if (widget.food) {
        final rows = await kit.sections(widget.menuId!);
        // Removed dishes from every section, newest first, to bring back.
        final removed = <JsonObject>[];
        for (final section in rows) {
          final items = MenuKit._list(
            await kit._food(
              'GET',
              '/api/v1/vendor/food/menus/{menuId}/sections/{sectionId}/items',
              params: {
                'menuId': widget.menuId!,
                'sectionId': '${section['id']}',
              },
              query: {'include_archived': 'true', 'limit': '100'},
            ),
            'items',
          );
          removed.addAll(items.where((i) => i['status'] == 'ARCHIVED'));
        }
        removed.sort(
          (a, b) => '${b['archived_at'] ?? ''}'.compareTo(
            '${a['archived_at'] ?? ''}',
          ),
        );
        if (mounted) {
          setState(() {
            _rows = rows;
            _removed = removed;
          });
        }
      } else {
        final all = await shop._rows(
          '/api/v1/vendor/shop/categories',
          query: {'limit': '100', 'include_archived': 'true'},
        );
        int pos(JsonObject c) => (c['position'] as num?)?.toInt() ?? 0;
        if (mounted) {
          setState(() {
            _rows = all.where((c) => c['status'] != 'ARCHIVED').toList()
              ..sort((a, b) => pos(a).compareTo(pos(b)));
            _removed = all.where((c) => c['status'] == 'ARCHIVED').toList();
          });
        }
      }
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) {
        setState(() {
          _rows ??= [];
          _error = _errorText(e, 'Couldn’t load your categories.');
        });
      }
    }
  }

  void _sampleNote() =>
      showVendorToast(context, 'Sample menu. Nothing was saved.');

  Future<void> _reorder(int from, int to) async {
    final rows = _rows!;
    if (to > from) to--;
    setState(() => rows.insert(to, rows.removeAt(from)));
    if (_sample) return;
    setState(() => _saving = true);
    try {
      if (widget.food) {
        await kit.reorderSections(widget.menuId!, [
          for (final r in rows) '${r['id']}',
        ]);
      } else {
        for (var i = 0; i < rows.length; i++) {
          if (((rows[i]['position'] as num?)?.toInt() ?? -1) == i) continue;
          final saved = await shop._shop(
            'PATCH',
            '/api/v1/vendor/shop/categories/{categoryId}',
            params: {'categoryId': '${rows[i]['id']}'},
            body: {'position': i, 'expected_version': rows[i]['version']},
          );
          rows[i] = saved;
        }
      }
      _changed = true;
    } catch (e) {
      if (mounted) {
        showVendorToast(context, _errorText(e, 'Couldn’t save the order.'));
      }
      await _load();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// One sheet to add, rename or remove a category.
  Future<void> _edit([JsonObject? row]) async {
    if (_sample) return _sampleNote();
    final m = _M(context);
    final name = TextEditingController(text: '${row?['name'] ?? ''}');
    final count = row == null ? 0 : (widget.counts['${row['name']}'] ?? 0);
    var saving = false;
    String? error;
    await _sheet<void>(
      context,
      (context, setSheet) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sheetTitle(
                m,
                Icons.folder_outlined,
                row == null ? 'New category' : 'Category',
                row == null
                    ? 'A group on your ${widget.food ? 'menu' : 'shop'}, like “${widget.food ? 'Rice dishes' : 'Drinks'}”.'
                    : null,
              ),
              _fieldLabel(m, 'Name'),
              TextField(
                controller: name,
                autofocus: row == null,
                textCapitalization: TextCapitalization.sentences,
                style: m.t(16, w: FontWeight.w600),
                decoration: _input(
                  m,
                  widget.food ? 'e.g. Rice dishes' : 'e.g. Drinks',
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: m.t(14, c: m.red)),
              ],
              const SizedBox(height: 18),
              _sheetButton(m, row == null ? 'Add category' : 'Save', () async {
                final label = name.text.trim();
                if (label.length < 2) {
                  setSheet(() => error = 'Give it a name.');
                  return;
                }
                setSheet(() {
                  saving = true;
                  error = null;
                });
                try {
                  if (widget.food) {
                    if (row == null) {
                      await kit.addSection(widget.menuId!, label);
                    } else {
                      await kit.renameSection(widget.menuId!, row, label);
                    }
                  } else if (row == null) {
                    await shop._shop(
                      'POST',
                      '/api/v1/vendor/shop/categories',
                      body: {'name': label},
                    );
                  } else {
                    await shop._shop(
                      'PATCH',
                      '/api/v1/vendor/shop/categories/{categoryId}',
                      params: {'categoryId': '${row['id']}'},
                      body: {'name': label, 'expected_version': row['version']},
                    );
                  }
                  _changed = true;
                  await _load();
                  if (context.mounted) Navigator.pop(context);
                } catch (e) {
                  setSheet(() {
                    saving = false;
                    error = _errorText(e, 'Couldn’t save. Try again.');
                  });
                }
              }, busy: saving),
              if (row != null)
                _removeButton(
                  m,
                  count > 0
                      ? 'Remove (move its ${widget.food ? 'dishes' : 'products'} first)'
                      : 'Remove category',
                  count > 0
                      ? null
                      : () async {
                          try {
                            await (widget.food
                                ? kit._food(
                                    'POST',
                                    '/api/v1/vendor/food/menus/{menuId}/sections/{sectionId}/archive',
                                    params: {
                                      'menuId': widget.menuId!,
                                      'sectionId': '${row['id']}',
                                    },
                                    body: {'expected_version': row['version']},
                                  )
                                : shop._shop(
                                    'POST',
                                    '/api/v1/vendor/shop/categories/{categoryId}/archive',
                                    params: {'categoryId': '${row['id']}'},
                                    body: {'expected_version': row['version']},
                                  ));
                            _changed = true;
                            await _load();
                            if (context.mounted) Navigator.pop(context);
                          } catch (e) {
                            setSheet(
                              () =>
                                  error = _errorText(e, 'Couldn’t remove it.'),
                            );
                          }
                        },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _restore(JsonObject row) async {
    try {
      if (widget.food) {
        // A restored dish comes back hidden; the vendor turns it on.
        await kit._food(
          'POST',
          '/api/v1/vendor/food/items/{itemId}/restore',
          params: {'itemId': '${row['id']}'},
          body: {'expected_version': row['version']},
        );
      } else {
        await shop._shop(
          'POST',
          '/api/v1/vendor/shop/categories/{categoryId}/restore',
          params: {'categoryId': '${row['id']}'},
          body: {'expected_version': row['version']},
        );
      }
      _changed = true;
      await _load();
      if (mounted) {
        showVendorToast(
          context,
          widget.food
              ? '${row['name']} is back, hidden until you turn it on'
              : '${row['name']} is back',
        );
      }
    } catch (e) {
      if (mounted) {
        showVendorToast(context, _errorText(e, 'Couldn’t bring it back.'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final rows = _rows;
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
          title: Text('Categories', style: m.t(18, w: FontWeight.w700)),
          bottom: _saving
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(2),
                  child: LinearProgressIndicator(minHeight: 2),
                )
              : null,
        ),
        bottomNavigationBar: rows == null
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: _sheetButton(m, 'Add a category', () => _edit()),
                ),
              ),
        body: rows == null
            ? const Center(child: CircularProgressIndicator())
            : CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Drag to set the order customers see. Tap one to rename it.',
                            style: m.t(14, c: m.muted).copyWith(height: 1.4),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 10),
                            Text(_error!, style: m.t(14, c: m.red)),
                          ],
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: SliverReorderableList(
                      itemCount: rows.length,
                      onReorder: _reorder,
                      proxyDecorator: (child, _, _) => Material(
                        color: Colors.transparent,
                        elevation: 6,
                        shadowColor: Colors.black26,
                        borderRadius: BorderRadius.circular(18),
                        child: child,
                      ),
                      itemBuilder: (context, i) {
                        final r = rows[i];
                        final count = widget.counts['${r['name']}'];
                        return Padding(
                          key: ValueKey('${r['id']}'),
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Material(
                            color: m.card,
                            borderRadius: BorderRadius.circular(18),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(18),
                              onTap: () => _edit(r),
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  12,
                                  6,
                                  12,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(color: m.line),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 36,
                                      height: 36,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: m.tint,
                                        borderRadius: BorderRadius.circular(11),
                                      ),
                                      child: Text(
                                        '${i + 1}',
                                        style: m.t(
                                          14,
                                          w: FontWeight.w800,
                                          c: m.teal,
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
                                            '${r['name']}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: m.t(
                                              15.5,
                                              w: FontWeight.w700,
                                            ),
                                          ),
                                          if (count != null)
                                            Text(
                                              '$count ${widget.food ? (count == 1 ? 'dish' : 'dishes') : (count == 1 ? 'product' : 'products')}',
                                              style: m.t(13, c: m.muted),
                                            ),
                                        ],
                                      ),
                                    ),
                                    ReorderableDragStartListener(
                                      index: i,
                                      child: Padding(
                                        padding: const EdgeInsets.all(10),
                                        child: Icon(
                                          Icons.drag_indicator_rounded,
                                          color: m.muted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  if (_removed.isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              widget.food ? 'Removed dishes' : 'Removed',
                              style: m.t(15, w: FontWeight.w700, c: m.muted),
                            ),
                            const SizedBox(height: 8),
                            for (final r in _removed)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    6,
                                    6,
                                    6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: m.dark
                                        ? const Color(0xFF202225)
                                        : const Color(0xFFF4F6F7),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${r['name']}',
                                          style: m.t(15, c: m.muted),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () => _restore(r),
                                        child: const Text('Bring back'),
                                      ),
                                    ],
                                  ),
                                ),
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

// ===================== Photos =====================

/// A product's or dish's photos: the first is the main one. Add, make
/// main, or remove; each change saves at once.
class PhotosScreen extends StatefulWidget {
  const PhotosScreen({
    super.key,
    required this.runtime,
    required this.targetType,
    required this.targetRef,
    required this.refs,
    required this.save,
  });
  final VendorRuntime runtime;
  final String targetType, targetRef;
  final List<String> refs;

  /// Saves the photos in this order; the first is the main photo.
  final Future<void> Function(List<String> refs) save;
  @override
  State<PhotosScreen> createState() => _PhotosScreenState();
}

class _PhotosScreenState extends State<PhotosScreen> {
  late List<String> _refs = [...widget.refs];
  bool _busy = false, _changed = false;

  Future<void> _apply(List<String> next, String done) async {
    final before = _refs;
    setState(() {
      _refs = next;
      _busy = true;
    });
    try {
      await widget.save(next);
      _changed = true;
      if (mounted) showVendorToast(context, done);
    } catch (e) {
      if (mounted) {
        setState(() => _refs = before);
        showVendorToast(context, _errorText(e, 'Couldn’t save. Try again.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final picked = await pickMenuPhoto();
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final ref = await MenuKit(
        widget.runtime,
      ).uploadPhoto(widget.targetType, widget.targetRef, picked);
      if (!mounted) return;
      await _apply([..._refs, ref], 'Photo added');
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showVendorToast(context, _errorText(e, 'Couldn’t upload it.'));
      }
    }
  }

  Future<void> _options(int i) async {
    final m = _M(context);
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (i > 0)
                ListTile(
                  leading: Icon(Icons.star_outline_rounded, color: m.teal),
                  title: Text(
                    'Make main photo',
                    style: m.t(16, w: FontWeight.w600),
                  ),
                  subtitle: const Text('Customers see it first'),
                  onTap: () => Navigator.pop(context, 'main'),
                ),
              ListTile(
                leading: Icon(Icons.delete_outline_rounded, color: m.red),
                title: Text(
                  'Remove photo',
                  style: m.t(16, w: FontWeight.w600, c: m.red),
                ),
                onTap: () => Navigator.pop(context, 'remove'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == 'main') {
      await _apply([
        _refs[i],
        ..._refs.where((r) => r != _refs[i]),
      ], 'Main photo set');
    } else if (choice == 'remove') {
      await _apply([..._refs]..removeAt(i), 'Photo removed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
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
          title: Text('Photos', style: m.t(18, w: FontWeight.w700)),
          bottom: _busy
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(2),
                  child: LinearProgressIndicator(minHeight: 2),
                )
              : null,
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          children: [
            Text(
              _refs.isEmpty
                  ? 'Add a clear photo on a plain background.'
                  : 'The first photo is the one customers see first. Tap a photo to change it.',
              style: m.t(14, c: m.muted).copyWith(height: 1.4),
            ),
            const SizedBox(height: 16),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              children: [
                for (var i = 0; i < _refs.length; i++)
                  GestureDetector(
                    onTap: _busy ? null : () => _options(i),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(
                            color: m.tint,
                            child: IgnorePointer(
                              child: FittedBox(
                                fit: BoxFit.cover,
                                clipBehavior: Clip.hardEdge,
                                child: MediaPreview(
                                  key: ValueKey(_refs[i]),
                                  runtime: widget.runtime,
                                  targetType: widget.targetType,
                                  targetRef: widget.targetRef,
                                  ref: _refs[i],
                                ),
                              ),
                            ),
                          ),
                          if (i == 0)
                            Positioned(
                              left: 10,
                              top: 10,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: m.fill,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  'Main',
                                  style: m.t(
                                    12,
                                    w: FontWeight.w800,
                                    c: m.onTeal,
                                  ),
                                ),
                              ),
                            ),
                          Positioned(
                            right: 8,
                            top: 8,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: .45),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.more_horiz_rounded,
                                size: 18,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                InkWell(
                  onTap: _busy ? null : _add,
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    decoration: BoxDecoration(
                      color: m.tint.withValues(alpha: m.dark ? .4 : .55),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: m.teal.withValues(alpha: .35),
                        width: 1.5,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.add_a_photo_outlined,
                          color: m.teal,
                          size: 30,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Add photo',
                          style: m.t(15, w: FontWeight.w700, c: m.teal),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ===================== Find by barcode =====================

/// Type or paste a barcode and jump to the product it belongs to.
/// Returns the product id when one is opened.
class BarcodeLookupScreen extends StatefulWidget {
  const BarcodeLookupScreen({super.key, required this.runtime});
  final VendorRuntime runtime;
  @override
  State<BarcodeLookupScreen> createState() => _BarcodeLookupScreenState();
}

class _BarcodeLookupScreenState extends State<BarcodeLookupScreen> {
  final _code = TextEditingController();
  JsonObject? _found;
  String? _message;
  bool _busy = false;

  Future<void> _find() async {
    final value = _code.text.trim();
    if (value.length < 3) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _found = null;
      _message = null;
    });
    try {
      final r = (await widget.runtime.backend.shopCatalogueApi.request(
        'GET',
        '/api/v1/vendor/shop/identifier-lookup',
        query: {'value': value},
      )).object;
      if (mounted) setState(() => _found = r);
    } catch (e) {
      if (mounted) {
        setState(
          () => _message = e is ApiException && e.statusCode == 404
              ? 'No product has this code yet. Add it from a product’s Selling options.'
              : _errorText(e, 'Couldn’t search. Try again.'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final product = jsonObject(_found?['product'] ?? const {});
    final variant = jsonObject(_found?['variant'] ?? const {});
    return Scaffold(
      backgroundColor: m.canvas,
      appBar: AppBar(
        backgroundColor: m.canvas,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: Text('Find by barcode', style: m.t(18, w: FontWeight.w700)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  m.tint,
                  m.tint.withValues(alpha: m.dark ? .35 : .45),
                ],
              ),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.qr_code_scanner_rounded, color: m.teal, size: 30),
                const SizedBox(height: 10),
                Text(
                  'Type the number under the barcode',
                  style: m.t(16.5, w: FontWeight.w800),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _code,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _find(),
                  style: m
                      .t(18, w: FontWeight.w700)
                      .copyWith(letterSpacing: 1.2),
                  decoration: _input(m, '5449000000996').copyWith(
                    fillColor: m.card,
                    suffixIcon: IconButton(
                      onPressed: _busy ? null : _find,
                      icon: _busy
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(Icons.search_rounded, color: m.teal),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline_rounded, color: m.muted, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _message!,
                      style: m.t(14.5, c: m.muted).copyWith(height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          if (_found != null)
            Container(
              margin: const EdgeInsets.only(top: 20),
              decoration: m.box(),
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => Navigator.pop(context, '${product['id']}'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: m.tint,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(Icons.shopping_bag_outlined, color: m.teal),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${product['name'] ?? ''}',
                              style: m.t(16, w: FontWeight.w800),
                            ),
                            Text(
                              [
                                if ('${variant['name'] ?? ''}'.isNotEmpty)
                                  '${variant['name']}',
                                if (variant['retail_price_minor'] != null)
                                  menuMoney(
                                    (variant['retail_price_minor'] as num)
                                        .toInt(),
                                  ),
                              ].join(' · '),
                              style: m.t(13.5, c: m.muted),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        'Open',
                        style: m.t(14.5, w: FontWeight.w700, c: m.teal),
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
}
