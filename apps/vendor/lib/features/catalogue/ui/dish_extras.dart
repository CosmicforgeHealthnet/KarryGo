part of 'menu_v2.dart';

// Dish extras and price preview.
//
// Extras: each group a card with its rule and options; edits in sheets.
// Price preview: tap a size and extras, see what the customer pays.

/// "Optional · up to 2", "Pick 1", "Pick 1 to 3".
String _ruleText(JsonObject g) {
  final min = (g['min_select'] as num?)?.toInt() ?? 0;
  final max = (g['max_select'] as num?)?.toInt() ?? 1;
  if (min == 0) return max == 1 ? 'Optional · pick 1' : 'Optional · up to $max';
  if (min == max) return 'Required · pick $min';
  return 'Required · pick $min to $max';
}

/// Every extras group, each with its live options.
Future<List<JsonObject>> loadAllExtras(VendorRuntime runtime) async {
  final groups = await MenuKit(runtime).extrasGroups();
  final api = runtime.backend.foodCatalogueApi;
  return Future.wait([
    for (final g in groups)
      api
          .request(
            'GET',
            '/api/v1/vendor/food/modifier-groups/{groupId}/modifiers',
            pathParameters: {'groupId': '${g['id']}'},
          )
          .then(
            (r) => <String, dynamic>{
              ...g,
              'modifiers': MenuKit._list(
                r.data,
                'modifiers',
              ).where((x) => x['status'] != 'ARCHIVED').toList(),
            },
          ),
  ]);
}

/// The extras on a dish, each group with its live options.
Future<List<JsonObject>> loadDishExtras(
  VendorRuntime runtime,
  String itemId,
) async {
  final api = runtime.backend.foodCatalogueApi;
  final attached = (await api.request(
    'GET',
    '/api/v1/vendor/food/items/{itemId}/modifier-groups',
    pathParameters: {'itemId': itemId},
  )).object;
  final links = MenuKit._list(attached, 'modifier_groups');
  final groups = await Future.wait([
    for (final link in links)
      () async {
        final group = jsonObject(link['group'] ?? link);
        if (group['status'] == 'ARCHIVED' || group['id'] == null) {
          return <String, dynamic>{};
        }
        final mods = MenuKit._list(
          (await api.request(
            'GET',
            '/api/v1/vendor/food/modifier-groups/{groupId}/modifiers',
            pathParameters: {'groupId': '${group['id']}'},
          )).data,
          'modifiers',
        ).where((x) => x['status'] != 'ARCHIVED').toList();
        return <String, dynamic>{...group, 'modifiers': mods};
      }(),
  ]);
  return groups.where((g) => g.isNotEmpty).toList();
}

class DishExtrasScreen extends StatefulWidget {
  const DishExtrasScreen({
    super.key,
    required this.runtime,
    this.itemId,
    required this.name,
  });
  final VendorRuntime runtime;

  /// The dish these extras are on; null shows every extras group.
  final String? itemId;
  final String name;
  @override
  State<DishExtrasScreen> createState() => _DishExtrasScreenState();
}

class _DishExtrasScreenState extends State<DishExtrasScreen> {
  late final kit = MenuKit(widget.runtime);
  List<JsonObject>? _groups;
  bool _changed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final groups = widget.itemId == null
          ? await loadAllExtras(widget.runtime)
          : await loadDishExtras(widget.runtime, widget.itemId!);
      if (mounted) {
        setState(() {
          _groups = groups;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _groups ??= [];
          _error = _errorText(e, 'Couldn’t load the extras.');
        });
      }
    }
  }

  Future<JsonObject> _fresh(String path, Map<String, String> params) =>
      kit._food('GET', path, params: params);

  /// Name, rule and options of one group, in one sheet.
  Future<void> _editGroup(JsonObject group) async {
    final m = _M(context);
    final gid = '${group['id']}';
    final name = TextEditingController(text: '${group['name'] ?? ''}');
    var required = ((group['min_select'] as num?)?.toInt() ?? 0) > 0;
    var max = (group['max_select'] as num?)?.toInt() ?? 1;
    final options = [
      for (final x in (group['modifiers'] as List? ?? const []))
        (
          jsonObject(x),
          TextEditingController(text: '${jsonObject(x)['name']}'),
          TextEditingController(
            text: _minorText(
              (jsonObject(x)['price_delta_minor'] as num?)?.toInt(),
            ),
          ),
        ),
    ];
    final added = <(TextEditingController, TextEditingController)>[];
    final removed = <JsonObject>{};
    var saving = false;
    String? error;
    await _sheet<void>(context, (context, setSheet) {
      final live =
          options.where((o) => !removed.contains(o.$1)).length + added.length;
      Widget optionRow(
        TextEditingController n,
        TextEditingController p,
        VoidCallback onRemove,
      ) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                controller: n,
                textCapitalization: TextCapitalization.sentences,
                style: m.t(15.5, w: FontWeight.w600),
                decoration: _input(m, 'e.g. Plantain'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: TextField(
                controller: p,
                keyboardType: TextInputType.number,
                style: m.t(15.5, w: FontWeight.w600),
                decoration: _input(m, 'Free', prefix: '+₦ '),
              ),
            ),
            IconButton(
              onPressed: onRemove,
              icon: Icon(Icons.close_rounded, color: m.muted),
            ),
          ],
        ),
      );
      return SizedBox(
        height: MediaQuery.sizeOf(context).height * .88,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                children: [
                  _sheetTitle(
                    m,
                    Icons.add_circle_outline_rounded,
                    'Edit extras',
                  ),
                  _fieldLabel(m, 'Name customers see'),
                  TextField(
                    controller: name,
                    textCapitalization: TextCapitalization.sentences,
                    style: m.t(16, w: FontWeight.w600),
                    decoration: _input(m, 'e.g. Choose a side'),
                  ),
                  const SizedBox(height: 16),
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
                                    required
                                        ? 'They can’t order without it'
                                        : 'They can skip it',
                                    style: m.t(13, c: m.muted),
                                  ),
                                ],
                              ),
                            ),
                            MenuSwitch(
                              value: required,
                              onChanged: (v) => setSheet(() => required = v),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Most they can pick',
                                style: m.t(15, w: FontWeight.w700),
                              ),
                            ),
                            IconButton.filledTonal(
                              onPressed: max <= 1
                                  ? null
                                  : () => setSheet(() => max--),
                              icon: const Icon(Icons.remove_rounded),
                            ),
                            SizedBox(
                              width: 36,
                              child: Text(
                                '$max',
                                textAlign: TextAlign.center,
                                style: m.t(18, w: FontWeight.w800),
                              ),
                            ),
                            IconButton.filledTonal(
                              onPressed: max >= live.clamp(1, 20)
                                  ? null
                                  : () => setSheet(() => max++),
                              icon: const Icon(Icons.add_rounded),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  _fieldLabel(m, 'Options'),
                  for (final o in options)
                    if (!removed.contains(o.$1))
                      optionRow(
                        o.$2,
                        o.$3,
                        () => setSheet(() => removed.add(o.$1)),
                      ),
                  for (final o in added)
                    optionRow(
                      o.$1,
                      o.$2,
                      () => setSheet(() => added.remove(o)),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => setSheet(
                        () => added.add((
                          TextEditingController(),
                          TextEditingController(),
                        )),
                      ),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add option'),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Text(error!, style: m.t(14, c: m.red)),
                  ],
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _sheetButton(m, 'Save', () async {
                      if (name.text.trim().length < 2) {
                        setSheet(() => error = 'Give the extras a name.');
                        return;
                      }
                      if (live < 1) {
                        setSheet(() => error = 'Keep at least one option.');
                        return;
                      }
                      setSheet(() {
                        saving = true;
                        error = null;
                      });
                      try {
                        final cap = max > live ? live : max;
                        final g = await _fresh(
                          '/api/v1/vendor/food/modifier-groups/{groupId}',
                          {'groupId': gid},
                        );
                        await kit._food(
                          'PATCH',
                          '/api/v1/vendor/food/modifier-groups/{groupId}',
                          params: {'groupId': gid},
                          body: {
                            'name': name.text.trim(),
                            'min_select': required ? 1 : 0,
                            'max_select': cap,
                            'expected_version': g['version'],
                          },
                        );
                        for (final (row, n, p) in options) {
                          final path =
                              '/api/v1/vendor/food/modifier-groups/{groupId}/modifiers/{modifierId}';
                          final params = {
                            'groupId': gid,
                            'modifierId': '${row['id']}',
                          };
                          if (removed.contains(row)) {
                            await kit._food(
                              'POST',
                              '$path/archive',
                              params: params,
                              body: {'expected_version': row['version']},
                            );
                            continue;
                          }
                          final price = parseNaira(p.text) ?? 0;
                          if (n.text.trim() != row['name'] ||
                              price !=
                                  ((row['price_delta_minor'] as num?)
                                          ?.toInt() ??
                                      0)) {
                            await kit._food(
                              'PATCH',
                              path,
                              params: params,
                              body: {
                                'name': n.text.trim(),
                                'price_delta_minor': price,
                                'expected_version': row['version'],
                              },
                            );
                          }
                        }
                        for (final (n, p) in added) {
                          if (n.text.trim().isEmpty) continue;
                          await kit._food(
                            'POST',
                            '/api/v1/vendor/food/modifier-groups/{groupId}/modifiers',
                            params: {'groupId': gid},
                            body: {
                              'name': n.text.trim(),
                              'price_delta_minor': parseNaira(p.text) ?? 0,
                            },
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
                    _removeButton(
                      m,
                      widget.itemId == null
                          ? 'Delete these extras'
                          : 'Remove from this dish',
                      () async {
                        try {
                          if (widget.itemId == null) {
                            final g = await _fresh(
                              '/api/v1/vendor/food/modifier-groups/{groupId}',
                              {'groupId': gid},
                            );
                            await kit._food(
                              'POST',
                              '/api/v1/vendor/food/modifier-groups/{groupId}/archive',
                              params: {'groupId': gid},
                              body: {'expected_version': g['version']},
                            );
                          } else {
                            await widget.runtime.backend.foodCatalogueApi
                                .request(
                                  'DELETE',
                                  '/api/v1/vendor/food/items/{itemId}/modifier-groups/{groupId}',
                                  pathParameters: {
                                    'itemId': widget.itemId!,
                                    'groupId': gid,
                                  },
                                  command: VendorCommand.create(),
                                );
                          }
                          _changed = true;
                          await _load();
                          if (context.mounted) Navigator.pop(context);
                        } catch (e) {
                          setSheet(
                            () => error = _errorText(
                              e,
                              'Couldn\u2019t remove it.',
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    });
  }

  /// Add extras. With nothing to reuse, go straight to making new ones;
  /// otherwise offer the groups from other dishes first.
  Future<void> _add() async {
    final m = _M(context);
    List<JsonObject> all;
    try {
      all = await kit.extrasGroups();
    } catch (e) {
      if (mounted) {
        showVendorToast(context, _errorText(e, 'Couldn’t load your extras.'));
      }
      return;
    }
    if (!mounted) return;
    final have = {
      for (final g in _groups ?? const <JsonObject>[]) '${g['id']}',
    };
    final others = all.where((g) => !have.contains('${g['id']}')).toList();
    var choice = 'new';
    if (others.isNotEmpty && widget.itemId != null) {
      final picked = await _sheet<String>(
        context,
        (context, setSheet) => SizedBox(
          height: MediaQuery.sizeOf(context).height * .75,
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  children: [
                    _sheetTitle(
                      m,
                      Icons.add_circle_outline_rounded,
                      'Add extras',
                      'Use extras you already made for another dish, or make new ones.',
                    ),
                    const SizedBox(height: 14),
                    for (final g in others)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Material(
                          color: m.card,
                          borderRadius: BorderRadius.circular(18),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () => Navigator.pop(context, '${g['id']}'),
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: m.line),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${g['name']}',
                                          style: m.t(15.5, w: FontWeight.w700),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          _ruleText(g),
                                          style: m.t(13, c: m.muted),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: m.tint,
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      'Use',
                                      style: m.t(
                                        13.5,
                                        w: FontWeight.w700,
                                        c: m.teal,
                                      ),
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
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.pop(context, 'new'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: m.teal,
                      minimumSize: const Size.fromHeight(54),
                      side: BorderSide(color: m.teal, width: 1.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Make new extras'),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      if (picked == null || !mounted) return;
      choice = picked;
    }
    String groupId = choice;
    if (choice == 'new') {
      final made =
          await showModalBottomSheet<(String, int, List<(String, int)>, bool)>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            useSafeArea: true,
            builder: (_) => const _ExtrasForm(),
          );
      if (made == null) return;
      try {
        groupId = await kit.addExtras(
          made.$1,
          made.$2,
          made.$3,
          required: made.$4,
        );
      } catch (e) {
        if (mounted) {
          showVendorToast(
            context,
            _errorText(e, 'Couldn’t save those extras.'),
          );
        }
        return;
      }
    }
    if (widget.itemId == null) {
      _changed = true;
      await _load();
      if (mounted) showVendorToast(context, 'Extras saved');
      return;
    }
    try {
      await widget.runtime.backend.foodCatalogueApi.request(
        'PUT',
        '/api/v1/vendor/food/items/{itemId}/modifier-groups/{groupId}',
        pathParameters: {'itemId': widget.itemId!, 'groupId': groupId},
        command: VendorCommand.create(),
      );
      _changed = true;
      await _load();
      if (mounted) showVendorToast(context, 'Extras added');
    } catch (e) {
      if (mounted)
        showVendorToast(context, _errorText(e, 'Couldn’t add them.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _M(context);
    final groups = _groups;
    final accent = m.teal;
    final options = [
      for (final g in groups ?? const <JsonObject>[])
        ...(g['modifiers'] as List? ?? const []),
    ].length;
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
          title: Text('Extras', style: m.t(18, w: FontWeight.w700)),
        ),
        bottomNavigationBar: groups == null || groups.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: _sheetButton(m, 'Add more extras', _add),
                ),
              ),
        body: groups == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                children: [
                  // What this page is for, in one glance.
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          accent.withValues(alpha: m.dark ? .22 : .12),
                          accent.withValues(alpha: m.dark ? .08 : .04),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: m.card,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(
                            Icons.add_circle_outline_rounded,
                            color: accent,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: m.t(16.5, w: FontWeight.w800),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                groups.isEmpty
                                    ? 'Sides, drinks and toppings customers add'
                                    : widget.itemId == null
                                    ? '${groups.length} extras \u00b7 add them to any dish'
                                    : '${groups.length} ${groups.length == 1 ? 'question' : 'questions'} · $options options',
                                style: m.t(13.5, c: m.muted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(_error!, style: m.t(14, c: m.red)),
                    ),
                  if (groups.isEmpty) ...[
                    const SizedBox(height: 36),
                    Center(
                      child: Container(
                        width: 104,
                        height: 104,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: m.dark ? .2 : .1),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.restaurant_menu_rounded,
                          size: 48,
                          color: accent,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'No extras yet',
                      textAlign: TextAlign.center,
                      style: m.t(19, w: FontWeight.w800),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Let customers add a side, a drink or toppings.\nOrders with extras are bigger.',
                      textAlign: TextAlign.center,
                      style: m.t(14.5, c: m.muted).copyWith(height: 1.45),
                    ),
                    const SizedBox(height: 22),
                    _sheetButton(m, 'Add extras', _add),
                  ],
                  for (final g in groups) _groupCard(m, g, accent),
                ],
              ),
      ),
    );
  }

  Widget _groupCard(_M m, JsonObject g, Color accent) {
    final required = ((g['min_select'] as num?) ?? 0) > 0;
    final tone = required ? m.teal : m.muted;
    final mods = [
      for (final x in (g['modifiers'] as List? ?? const [])) jsonObject(x),
    ];
    return Container(
      margin: const EdgeInsets.only(top: 16),
      decoration: m.box(),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _editGroup(g),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 12, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${g['name']}',
                            style: m.t(17, w: FontWeight.w800),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: tone.withValues(alpha: m.dark ? .2 : .1),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              _ruleText(g),
                              style: m.t(12, w: FontWeight.w700, c: tone),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: m.dark
                            ? const Color(0xFF2A2C30)
                            : const Color(0xFFF0F3F4),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.edit_outlined, size: 18, color: m.ink),
                    ),
                  ],
                ),
              ),
              for (var i = 0; i < mods.length; i++) ...[
                Divider(height: 1, indent: 16, endIndent: 16, color: m.line),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${mods[i]['name']}',
                          style: m.t(15, w: FontWeight.w500),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: m.dark
                              ? const Color(0xFF2A2C30)
                              : const Color(0xFFF4F6F7),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          ((mods[i]['price_delta_minor'] as num?) ?? 0) == 0
                              ? 'Free'
                              : '+${menuMoney((mods[i]['price_delta_minor'] as num).toInt())}',
                          style: m.t(13.5, w: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }
}

// ===================== Price preview =====================

/// Tap a size and extras and see what a customer pays, as a receipt:
/// worked out on the phone straight away, then confirmed by the server.
Future<void> showDishPricePreview(
  BuildContext context, {
  required VendorRuntime runtime,
  required String itemId,
  required String name,
  required int basePrice,
  required List<JsonObject> sizes,
  required List<JsonObject> groups,
}) async {
  final m = _M(context);
  String? size = sizes.firstOrNull?['id']?.toString();
  final picked = <String>{};
  int? server;
  var checking = false;
  Timer? wait;
  JsonObject? sizeRow() => sizes.where((x) => '${x['id']}' == size).firstOrNull;
  int sizePrice() =>
      (sizeRow()?['price_override_minor'] as num?)?.toInt() ?? basePrice;
  List<(String, int)> lines() => [
    for (final g in groups)
      for (final x in (g['modifiers'] as List? ?? const []))
        if (picked.contains('${jsonObject(x)['id']}'))
          (
            '${jsonObject(x)['name']}',
            (jsonObject(x)['price_delta_minor'] as num?)?.toInt() ?? 0,
          ),
  ];
  int local() => sizePrice() + lines().fold(0, (t, l) => t + l.$2);
  String? missing() {
    for (final g in groups) {
      final min = (g['min_select'] as num?)?.toInt() ?? 0;
      final count = [
        for (final x in (g['modifiers'] as List? ?? const []))
          if (picked.contains('${jsonObject(x)['id']}')) x,
      ].length;
      if (count < min) return 'Pick from “${g['name']}”';
    }
    return null;
  }

  await _sheet<void>(context, (context, setSheet) {
    void check() {
      wait?.cancel();
      server = null;
      if (missing() != null) return;
      wait = Timer(const Duration(milliseconds: 350), () async {
        if (!context.mounted) return;
        setSheet(() => checking = true);
        try {
          final r = await runtime.backend.foodCatalogueApi.request(
            'POST',
            '/api/v1/vendor/food/items/{itemId}/pricing/resolve',
            pathParameters: {'itemId': itemId},
            body: VendorPayload({
              'variant_ref': ?size,
              'modifier_refs': picked.toList(),
            }),
          );
          if (context.mounted) {
            setSheet(() {
              server = (r.object['effective_unit_price_minor'] as num?)
                  ?.toInt();
              checking = false;
            });
          }
        } catch (_) {
          if (context.mounted) setSheet(() => checking = false);
        }
      });
    }

    if (server == null && !checking && wait == null) check();
    final need = missing();
    final total = server ?? local();
    Widget receiptLine(String label, String value, {bool strong = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: m.t(
                    strong ? 15 : 14.5,
                    w: strong ? FontWeight.w700 : FontWeight.w500,
                    c: strong ? m.ink : m.muted,
                  ),
                ),
              ),
              Text(
                value,
                style: m.t(
                  strong ? 15 : 14.5,
                  w: FontWeight.w600,
                  c: strong ? m.ink : m.muted,
                ),
              ),
            ],
          ),
        );
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .9,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              children: [
                Text('Price preview', style: m.t(22, w: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(
                  'Choose like a customer would.',
                  style: m.t(14, c: m.muted),
                ),
                if (sizes.isNotEmpty) ...[
                  _fieldLabel(m, 'Size'),
                  GridView.count(
                    crossAxisCount: sizes.length == 1 ? 1 : 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: sizes.length == 1 ? 5 : 2.4,
                    children: [
                      for (final s in sizes)
                        () {
                          final on = size == '${s['id']}';
                          return InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => setSheet(() {
                              size = '${s['id']}';
                              check();
                            }),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              decoration: BoxDecoration(
                                color: on
                                    ? m.tint.withValues(
                                        alpha: m.dark ? .6 : .75,
                                      )
                                    : m.card,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: on ? m.teal : m.line,
                                  width: on ? 1.6 : 1,
                                ),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${s['name']}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: m.t(15, w: FontWeight.w700),
                                  ),
                                  Text(
                                    menuMoney(
                                      (s['price_override_minor'] as num?)
                                              ?.toInt() ??
                                          basePrice,
                                    ),
                                    style: m.t(
                                      13.5,
                                      w: FontWeight.w600,
                                      c: on ? m.teal : m.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }(),
                    ],
                  ),
                ],
                for (final g in groups)
                  Container(
                    margin: const EdgeInsets.only(top: 16),
                    decoration: m.box(),
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${g['name']}',
                                style: m.t(15.5, w: FontWeight.w700),
                              ),
                            ),
                            Text(
                              _ruleText(g),
                              style: m.t(12.5, w: FontWeight.w600, c: m.muted),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        for (final x in (g['modifiers'] as List? ?? const []))
                          () {
                            final id = '${jsonObject(x)['id']}';
                            final on = picked.contains(id);
                            final single =
                                ((g['max_select'] as num?)?.toInt() ?? 1) == 1;
                            final delta =
                                (jsonObject(x)['price_delta_minor'] as num?)
                                    ?.toInt() ??
                                0;
                            return InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => setSheet(() {
                                final max =
                                    (g['max_select'] as num?)?.toInt() ?? 1;
                                final inGroup = [
                                  for (final y
                                      in (g['modifiers'] as List? ?? const []))
                                    '${jsonObject(y)['id']}',
                                ];
                                if (on) {
                                  picked.remove(id);
                                } else {
                                  if (max == 1) picked.removeAll(inGroup);
                                  if (picked.where(inGroup.contains).length <
                                      max) {
                                    picked.add(id);
                                  }
                                }
                                check();
                              }),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 11,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      single
                                          ? (on
                                                ? Icons.radio_button_checked
                                                : Icons.radio_button_off)
                                          : (on
                                                ? Icons.check_box_rounded
                                                : Icons
                                                      .check_box_outline_blank_rounded),
                                      color: on ? m.teal : m.muted,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        '${jsonObject(x)['name']}',
                                        style: m.t(
                                          15,
                                          w: on
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      delta == 0
                                          ? 'Free'
                                          : '+${menuMoney(delta)}',
                                      style: m.t(
                                        14.5,
                                        w: FontWeight.w600,
                                        c: on ? m.teal : m.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }(),
                      ],
                    ),
                  ),
                if (groups.isEmpty && sizes.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 18),
                    child: Text(
                      'This dish has no sizes or extras, so customers pay the menu price.',
                      style: m.t(14, c: m.muted).copyWith(height: 1.4),
                    ),
                  ),
              ],
            ),
          ),
          // The receipt.
          SafeArea(
            top: false,
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
              decoration: BoxDecoration(
                color: m.card,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: m.line),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: m.dark ? .3 : .06),
                    blurRadius: 18,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  receiptLine(
                    sizeRow() == null ? name : '$name (${sizeRow()!['name']})',
                    menuMoney(sizePrice()),
                    strong: true,
                  ),
                  for (final (label, delta) in lines())
                    receiptLine(
                      label,
                      delta == 0 ? 'Free' : '+${menuMoney(delta)}',
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Divider(height: 1, color: m.line),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              need ?? 'Customer pays',
                              style: m.t(
                                15,
                                w: FontWeight.w700,
                                c: need != null ? m.amber : m.ink,
                              ),
                            ),
                            if (need == null)
                              Row(
                                children: [
                                  Icon(
                                    server != null
                                        ? Icons.verified_rounded
                                        : Icons.schedule_rounded,
                                    size: 14,
                                    color: server != null ? m.teal : m.muted,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    checking
                                        ? 'Checking…'
                                        : server != null
                                        ? 'Confirmed'
                                        : 'Estimate',
                                    style: m.t(
                                      12.5,
                                      w: FontWeight.w600,
                                      c: server != null ? m.teal : m.muted,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                      Text(
                        menuMoney(total),
                        style: m
                            .t(
                              28,
                              w: FontWeight.w800,
                              c: need != null ? m.muted : m.teal,
                            )
                            .copyWith(letterSpacing: -.5),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  });
  wait?.cancel();
}
