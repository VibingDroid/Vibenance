import 'dart:async';
import 'dart:convert';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:syncfusion_flutter_charts/charts.dart' show SortingOrder;
import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/l10n/app_localizations.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/offline_cache.dart';
import 'package:vibenance/pages/bills/addedit.dart';
import 'package:vibenance/pages/bills/bill_helpers.dart';
import 'package:vibenance/pages/bills/billdetails.dart';
import 'package:vibenance/pages/home.dart';
import 'package:vibenance/pages/home/budgets/sync_group_budget_dialog.dart';
import 'package:vibenance/pages/navigation.dart';
import 'package:vibenance/settings.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/timezonehandler.dart';

enum BillsLayout { grouped, list }

enum BillsSort { name, frequency, amount, nextDate }

class BillsPage extends StatefulWidget {
  const BillsPage({super.key, this.standalone = false});

  /// Si es `true`, renderiza su propio `Scaffold` con `AppBar` y `FAB`
  /// (útil al abrir la pantalla mediante `Navigator.push` desde Inicio).
  final bool standalone;

  @override
  State<BillsPage> createState() => BillsPageState();
}

class BillsPageState extends State<BillsPage>
    with AutomaticKeepAliveClientMixin {
  final Logger log = Logger('Pages.Bills');

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  late SettingsProvider _settings;
  late TimeZoneHandler _tzHandler;

  List<BillRead> _bills = <BillRead>[];
  bool _isLoading = true;
  bool _isRefreshing = false;
  String? _error;

  bool _isSearchOpen = false;
  String _searchQuery = '';
  int _statusFilter = 0; // 0: Todas, 1: Pendientes, 2: Pagadas, 3: Otras
  String? _selectedGroupKey;
  bool _showGroupStats = true;
  BillGroupMetric _groupStatsMetric = BillGroupMetric.monthly;
  late DateTime _selectedMonth;

  @override
  bool get wantKeepAlive => true;

  BillsLayout get _billsLayout => _settings.billsLayout;
  set _billsLayout(BillsLayout value) => _settings.setBillsLayout(value);

  BillsSort get _billsSort => _settings.billsSort;
  set _billsSort(BillsSort value) => _settings.setBillsSort(value);

  SortingOrder get _billsSortOrder => _settings.billsSortOrder;
  set _billsSortOrder(SortingOrder value) => _settings.setBillsSortOrder(value);

  bool get _showOnlyActiveBills => _settings.billsShowOnlyActive;
  set _showOnlyActiveBills(bool value) => _settings.billsShowOnlyActive = value;

  bool get _showOnlyExpectedBills => _settings.billsShowOnlyExpected;
  set _showOnlyExpectedBills(bool value) =>
      _settings.billsShowOnlyExpected = value;

  String get _cacheKey =>
      'bills_data_${_selectedMonth.year}_${_selectedMonth.month}';

  bool get _isCurrentMonth {
    final DateTime now = DateTime.now();
    return _selectedMonth.year == now.year && _selectedMonth.month == now.month;
  }

  @override
  void initState() {
    super.initState();
    final DateTime now = DateTime.now();
    _selectedMonth = DateTime(now.year, now.month, 1);
    _settings = context.read<SettingsProvider>();
    _tzHandler = context.read<FireflyService>().tzHandler;

    _searchController.addListener(() {
      final String q = _searchController.text.trim().toLowerCase();
      if (_searchQuery != q) {
        setState(() => _searchQuery = q);
      }
    });

    _restoreCacheSync();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!widget.standalone) {
        _updateNavElements();
      }
      _fetchBills();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _restoreCacheSync() {
    final dynamic cached = OfflineCache.instance.getJsonSync(_cacheKey);
    if (cached is List<dynamic>) {
      try {
        final List<BillRead> restored = cached
            .whereType<Map<String, dynamic>>()
            .map(BillRead.fromJson)
            .toList();
        if (restored.isNotEmpty) {
          _bills = restored;
          _isLoading = false;
        }
      } catch (_) {}
    }
  }

  List<Widget> _buildAppBarActions() => <Widget>[
    IconButton(
      icon: Icon(
        _isSearchOpen ? Icons.search_off_outlined : Icons.search_outlined,
      ),
      tooltip: _isSearchOpen ? 'Cerrar búsqueda' : 'Buscar factura',
      onPressed: () {
        setState(() {
          _isSearchOpen = !_isSearchOpen;
          if (!_isSearchOpen) {
            _searchController.clear();
            _searchQuery = '';
          } else {
            _searchFocusNode.requestFocus();
          }
        });
        if (!widget.standalone) {
          _updateNavElements();
        }
      },
    ),
    IconButton(
      icon: const Icon(Icons.tune_outlined),
      tooltip: 'Vista y filtros',
      onPressed: _showOptionsSheet,
    ),
  ];

  void _updateNavElements() {
    if (!mounted || widget.standalone) return;
    final List<Widget> actions = _buildAppBarActions();
    try {
      final PageActions pageActions = context.read<PageActions>();
      if (widget.key != null) {
        pageActions.set(widget.key!, actions);
        return;
      }
    } catch (_) {}
    try {
      final NavPageElements nav = context.read<NavPageElements>();
      nav.appBarTitle = Text(S.of(context).navigationBills);
      nav.appBarBottom = null;
      nav.appBarActions = actions;
      nav.fab = FloatingActionButton(
        heroTag: 'bills_add_fab',
        tooltip: 'Nueva factura',
        onPressed: _openCreateDialog,
        child: const Icon(Icons.add),
      );
    } catch (_) {}
  }

  Future<void> _fetchBills({bool isRefresh = false}) async {
    if (_isRefreshing) return;
    if (mounted) {
      setState(() {
        if (isRefresh || _bills.isNotEmpty) {
          _isRefreshing = true;
        } else {
          _isLoading = true;
        }
        _error = null;
      });
    }

    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final DateTime start = DateTime(
        _selectedMonth.year,
        _selectedMonth.month,
        1,
      );
      final DateTime end = DateTime(
        _selectedMonth.year,
        _selectedMonth.month + 1,
        0,
      );
      final DateFormat fmt = DateFormat('yyyy-MM-dd', 'en_US');

      final List<BillRead> fetched = <BillRead>[];
      int page = 1;
      int totalPages = 1;
      do {
        final Response<BillArray> resp = await api.v1BillsGet(
          page: page,
          limit: 100,
          start: fmt.format(start),
          end: fmt.format(end),
        );
        apiThrowErrorIfEmpty(resp, mounted ? context : null);
        fetched.addAll(resp.body!.data);
        totalPages = resp.body!.meta.pagination?.totalPages ?? 1;
        page++;
      } while (page <= totalPages);

      unawaited(
        OfflineCache.instance.saveJson(
          _cacheKey,
          fetched.map((BillRead b) => b.toJson()).toList(),
        ),
      );

      if (mounted) {
        setState(() {
          _bills = fetched;
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    } catch (e, stackTrace) {
      log.severe('_fetchBills()', e, stackTrace);
      if (mounted) {
        setState(() {
          _error = _bills.isEmpty ? e.toString() : null;
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    }
  }

  void _changeMonth(int delta) {
    setState(() {
      _selectedMonth = DateTime(
        _selectedMonth.year,
        _selectedMonth.month + delta,
        1,
      );
    });
    _restoreCacheSync();
    _fetchBills(isRefresh: true);
  }

  void _resetToCurrentMonth() {
    final DateTime now = DateTime.now();
    setState(() {
      _selectedMonth = DateTime(now.year, now.month, 1);
    });
    _restoreCacheSync();
    _fetchBills(isRefresh: true);
  }

  Future<void> openCreateDialog() => _openCreateDialog();

  Future<void> _openCreateDialog() async {
    final BillRead? created = await showDialog<BillRead>(
      context: context,
      builder: (BuildContext ctx) => const BillAddEditDialog(),
    );
    if (created != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Factura "${created.attributes.name ?? ''}" creada'),
        ),
      );
      await _fetchBills(isRefresh: true);
    }
  }

  Future<void> _openEditDialog(BillRead bill) async {
    final BillRead? updated = await showDialog<BillRead>(
      context: context,
      builder: (BuildContext ctx) => BillAddEditDialog(bill: bill),
    );
    if (updated != null && mounted) {
      await _fetchBills(isRefresh: true);
    }
  }

  Future<void> _openDetails(BillRead bill) async {
    final bool? changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (BuildContext ctx) => BillDetails(bill: bill),
      ),
    );
    if ((changed ?? false) && mounted) {
      await _fetchBills(isRefresh: true);
    }
  }

  Future<void> _toggleActive(BillRead bill) async {
    try {
      final FireflyService service = context.read<FireflyService>();
      final AuthUser? user = service.user;
      if (user == null) return;
      final bool newActive = !(bill.attributes.active ?? true);
      final Uri uri = user.host.replace(
        pathSegments: <String>[
          ...user.host.pathSegments,
          'v1',
          'bills',
          bill.id,
        ],
      );
      final http.Client client = httpClient;
      final http.Response resp;
      try {
        resp = await client.put(
          uri,
          headers: user.headers(),
          body: json.encode(<String, dynamic>{
            'name': bill.attributes.name ?? '',
            'active': newActive,
          }),
        );
      } finally {
        client.close();
      }
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                newActive
                    ? '"${bill.attributes.name ?? ''}" activada'
                    : '"${bill.attributes.name ?? ''}" pausada',
              ),
            ),
          );
          await _fetchBills(isRefresh: true);
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              formatFireflyValidationError(
                resp.body,
                S.of(context).errorUnknown,
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al actualizar: $e')));
      }
    }
  }

  Future<void> _confirmAndDelete(BillRead bill) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        icon: const Icon(Icons.delete_outline),
        title: const Text('Eliminar factura'),
        content: Text(
          '¿Seguro que quieres eliminar "${bill.attributes.name ?? ''}"? '
          'Los movimientos ya registrados no se eliminarán.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final Response<dynamic> resp = await api.v1BillsIdDelete(id: bill.id);
      if (resp.isSuccessful && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Factura "${bill.attributes.name ?? ''}" eliminada'),
          ),
        );
        await _fetchBills(isRefresh: true);
      } else if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(S.of(context).errorUnknown)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al eliminar: $e')));
      }
    }
  }

  List<BillRead> _applyFiltersAndSort(List<BillRead> source) {
    final List<BillRead> list = source.where((BillRead b) {
      final bool active = b.attributes.active ?? true;
      if (_showOnlyActiveBills && !active) return false;
      final BillPeriodStatus st = billPeriodStatus(b);
      if (_showOnlyExpectedBills &&
          st != BillPeriodStatus.paid &&
          st != BillPeriodStatus.dueSoon &&
          st != BillPeriodStatus.expected) {
        return false;
      }
      if (_searchQuery.isNotEmpty) {
        final String name = (b.attributes.name ?? '').toLowerCase();
        final String group = (b.attributes.objectGroupTitle ?? '')
            .toLowerCase();
        final String notes = (b.attributes.notes ?? '').toLowerCase();
        if (!name.contains(_searchQuery) &&
            !group.contains(_searchQuery) &&
            !notes.contains(_searchQuery)) {
          return false;
        }
      }
      return true;
    }).toList();

    int compare(BillRead a, BillRead b) {
      final int raw = switch (_billsSort) {
        BillsSort.name => (a.attributes.name ?? '').toLowerCase().compareTo(
          (b.attributes.name ?? '').toLowerCase(),
        ),
        BillsSort.frequency => (a.attributes.repeatFreq?.index ?? 99).compareTo(
          b.attributes.repeatFreq?.index ?? 99,
        ),
        BillsSort.amount => billAverageAmount(
          a,
        ).compareTo(billAverageAmount(b)),
        BillsSort.nextDate => () {
          final DateTime? da = billNextUpcomingDate(a);
          final DateTime? db = billNextUpcomingDate(b);
          if (da == null && db == null) return 0;
          if (da == null) return 1;
          if (db == null) return -1;
          return da.compareTo(db);
        }(),
      };
      return _billsSortOrder == SortingOrder.ascending ? raw : -raw;
    }

    list.sort(compare);
    return list;
  }

  void _showOptionsSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (BuildContext sheetContext) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setSheetState) {
          final ColorScheme cs = Theme.of(ctx).colorScheme;
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    'Vista y filtros',
                    style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Diseño',
                    style: Theme.of(ctx).textTheme.labelLarge?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<BillsLayout>(
                      segments: const <ButtonSegment<BillsLayout>>[
                        ButtonSegment<BillsLayout>(
                          value: BillsLayout.grouped,
                          icon: Icon(Icons.view_agenda_outlined, size: 18),
                          label: Text('Agrupadas'),
                        ),
                        ButtonSegment<BillsLayout>(
                          value: BillsLayout.list,
                          icon: Icon(Icons.table_rows_outlined, size: 18),
                          label: Text('Lista'),
                        ),
                      ],
                      selected: <BillsLayout>{_billsLayout},
                      onSelectionChanged: (Set<BillsLayout> s) {
                        setState(() => _billsLayout = s.first);
                        setSheetState(() {});
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Ordenar por',
                    style: Theme.of(ctx).textTheme.labelLarge?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children:
                        <({BillsSort sort, String label})>[
                          (sort: BillsSort.nextDate, label: 'Próximo pago'),
                          (sort: BillsSort.name, label: 'Nombre'),
                          (sort: BillsSort.amount, label: 'Importe'),
                          (sort: BillsSort.frequency, label: 'Frecuencia'),
                        ].map((({BillsSort sort, String label}) item) {
                          final bool selected = _billsSort == item.sort;
                          return ChoiceChip(
                            selected: selected,
                            label: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(item.label),
                                if (selected) ...<Widget>[
                                  const SizedBox(width: 4),
                                  Icon(
                                    _billsSortOrder == SortingOrder.ascending
                                        ? Icons.arrow_upward
                                        : Icons.arrow_downward,
                                    size: 14,
                                  ),
                                ],
                              ],
                            ),
                            onSelected: (_) {
                              setState(() {
                                if (_billsSort == item.sort) {
                                  _billsSortOrder =
                                      _billsSortOrder == SortingOrder.ascending
                                      ? SortingOrder.descending
                                      : SortingOrder.ascending;
                                } else {
                                  _billsSort = item.sort;
                                  _billsSortOrder =
                                      item.sort == BillsSort.amount
                                      ? SortingOrder.descending
                                      : SortingOrder.ascending;
                                }
                              });
                              setSheetState(() {});
                            },
                          );
                        }).toList(),
                  ),
                  const SizedBox(height: 12),
                  const Divider(),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(S.of(ctx).billsSettingsShowOnlyActive),
                    subtitle: Text(S.of(ctx).billsSettingsShowOnlyActiveDesc),
                    value: _showOnlyActiveBills,
                    onChanged: (bool v) {
                      setState(() => _showOnlyActiveBills = v);
                      setSheetState(() {});
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(S.of(ctx).billsSettingsShowOnlyExpected),
                    subtitle: Text(S.of(ctx).billsSettingsShowOnlyExpectedDesc),
                    value: _showOnlyExpectedBills,
                    onChanged: (bool v) {
                      setState(() => _showOnlyExpectedBills = v);
                      setSheetState(() {});
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    context.watch<SettingsProvider>();

    final Widget body = _buildBody(context);
    if (!widget.standalone) {
      return body;
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(S.of(context).navigationBills),
        actions: _buildAppBarActions(),
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'bills_standalone_add_fab',
        tooltip: 'Nueva factura',
        onPressed: _openCreateDialog,
        child: const Icon(Icons.add),
      ),
      body: body,
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_isLoading && _bills.isEmpty) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }

    if (_error != null && _bills.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                Icons.error_outline_rounded,
                size: 52,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 16),
              Text(
                S.of(context).billsErrorLoading,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.tonalIcon(
                onPressed: () => _fetchBills(),
                icon: const Icon(Icons.refresh),
                label: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }

    if (_bills.isEmpty) {
      return _buildEmptyState(context);
    }

    final CurrencyRead defaultCurrency = context
        .read<FireflyService>()
        .defaultCurrency;
    final String ungroupedLabel = S.of(context).billsUngrouped;

    final List<BillGroupStats> allGroupStats = computeBillGroupStats(
      _bills,
      ungroupedLabel: ungroupedLabel,
    );
    final bool hasGroups =
        allGroupStats.length > 1 ||
        (allGroupStats.length == 1 &&
            allGroupStats.first.key != kUngroupedBillKey);

    final String? effectiveGroupKey =
        _selectedGroupKey != null &&
            allGroupStats.any((BillGroupStats g) => g.key == _selectedGroupKey)
        ? _selectedGroupKey
        : null;
    final String? selectedGroupLabel = effectiveGroupKey != null
        ? billGroupDisplayName(effectiveGroupKey, ungroupedLabel)
        : null;

    final BillGroupStats globalStats = computeBillAggregateStats(_bills);
    final List<BillRead> scopedBills = effectiveGroupKey == null
        ? _bills
        : _bills
              .where((BillRead b) => billGroupKey(b) == effectiveGroupKey)
              .toList();
    final BillGroupStats summaryStats = effectiveGroupKey == null
        ? globalStats
        : computeBillAggregateStats(
            scopedBills,
            key: effectiveGroupKey,
            label: selectedGroupLabel ?? '',
          );

    final List<BillRead> baseFiltered = _applyFiltersAndSort(scopedBills);
    final List<BillRead> pendingList = baseFiltered.where((BillRead b) {
      final BillPeriodStatus s = billPeriodStatus(b);
      return s == BillPeriodStatus.dueSoon || s == BillPeriodStatus.expected;
    }).toList();
    final List<BillRead> paidList = baseFiltered
        .where((BillRead b) => billPeriodStatus(b) == BillPeriodStatus.paid)
        .toList();
    final List<BillRead> otherList = baseFiltered.where((BillRead b) {
      final BillPeriodStatus s = billPeriodStatus(b);
      return s == BillPeriodStatus.notExpected ||
          s == BillPeriodStatus.inactive;
    }).toList();

    final List<BillRead> displayed = switch (_statusFilter) {
      1 => pendingList,
      2 => paidList,
      3 => otherList,
      _ => baseFiltered,
    };

    final Widget listContent = RefreshIndicator.adaptive(
      onRefresh: () => _fetchBills(isRefresh: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 96),
        children: <Widget>[
          _buildMonthBar(context),
          if (hasGroups) ...<Widget>[
            const SizedBox(height: 8),
            _buildGroupFilterBar(
              context,
              groupStats: allGroupStats,
              selectedGroupKey: effectiveGroupKey,
              totalBillsCount: _bills.length,
            ),
          ],
          const SizedBox(height: 10),
          _buildSummaryCard(
            context,
            currency: defaultCurrency,
            stats: summaryStats,
            selectedGroupLabel: selectedGroupLabel,
            globalMonthlyTotal: globalStats.monthlyEquivTotal,
            onClearGroup: effectiveGroupKey != null
                ? () => setState(() => _selectedGroupKey = null)
                : null,
            onSyncBudget:
                effectiveGroupKey != null &&
                    effectiveGroupKey != kUngroupedBillKey &&
                    (summaryStats.monthlyEquivTotal > 0 ||
                        summaryStats.periodTotal > 0)
                ? () => _syncGroupBudget(
                    summaryStats,
                    defaultCurrency,
                    initialMetric: BillGroupMetric.monthly,
                  )
                : null,
          ),
          if (hasGroups && effectiveGroupKey == null) ...<Widget>[
            const SizedBox(height: 12),
            _buildGroupStatsCard(
              context,
              currency: defaultCurrency,
              groupStats: allGroupStats,
            ),
          ],
          const SizedBox(height: 14),
          if (_isSearchOpen) ...<Widget>[
            TextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              decoration: InputDecoration(
                hintText: 'Buscar por nombre, grupo o notas...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: Theme.of(context).colorScheme.surfaceContainerLow,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: <ButtonSegment<int>>[
              ButtonSegment<int>(
                value: 0,
                label: Text(
                  'Todas (${baseFiltered.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ButtonSegment<int>(
                value: 1,
                label: Text(
                  'Pend. (${pendingList.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ButtonSegment<int>(
                value: 2,
                label: Text(
                  'Pagadas (${paidList.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ButtonSegment<int>(
                value: 3,
                label: Text(
                  'Otras (${otherList.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            selected: <int>{_statusFilter},
            onSelectionChanged: (Set<int> s) {
              setState(() => _statusFilter = s.first);
            },
          ),
          const SizedBox(height: 14),
          if (displayed.isEmpty)
            _buildNoMatchCard(
              context,
              hasGroupFilter: effectiveGroupKey != null,
            )
          else if (_billsLayout == BillsLayout.grouped)
            ..._buildGroupedCards(
              context,
              displayed,
              defaultCurrency,
              selectedGroupKey: effectiveGroupKey,
            )
          else
            ...displayed.map(
              (BillRead b) => _buildBillCard(
                context,
                b,
                defaultCurrency,
                showGroupSubtitle: effectiveGroupKey == null,
              ),
            ),
        ],
      ),
    );

    if (_isRefreshing) {
      return Column(
        children: <Widget>[
          LinearProgressIndicator(
            minHeight: 2.5,
            backgroundColor: Theme.of(
              context,
            ).colorScheme.surfaceContainerHighest,
            color: Theme.of(context).colorScheme.primary,
          ),
          Expanded(child: listContent),
        ],
      );
    }
    return listContent;
  }

  Widget _buildMonthBar(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final String rawMonth = DateFormat.yMMMM(
      Localizations.localeOf(context).toString(),
    ).format(_selectedMonth);
    final String monthLabel = rawMonth.isNotEmpty
        ? '${rawMonth[0].toUpperCase()}${rawMonth.substring(1)}'
        : rawMonth;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        IconButton.filledTonal(
          visualDensity: VisualDensity.compact,
          tooltip: 'Mes anterior',
          onPressed: () => _changeMonth(-1),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: _isCurrentMonth ? null : _resetToCurrentMonth,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  monthLabel,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (!_isCurrentMonth) ...<Widget>[
                  const SizedBox(width: 6),
                  Icon(Icons.today_rounded, size: 16, color: cs.primary),
                ],
              ],
            ),
          ),
        ),
        IconButton.filledTonal(
          visualDensity: VisualDensity.compact,
          tooltip: 'Mes siguiente',
          onPressed: () => _changeMonth(1),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
  }

  Color _groupColor(BuildContext context, int index, String key) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    if (key == kUngroupedBillKey) {
      return cs.outline;
    }
    final List<Color> palette = <Color>[
      FtColors.primaryOf(context),
      FtColors.primaryViolet,
      FtColors.primaryCyan,
      FtColors.incomeOf(context),
      FtColors.warningOf(context),
      FtColors.coralOf(context),
      FtColors.transferOf(context),
      cs.tertiary,
    ];
    return palette[index % palette.length];
  }

  Widget _buildGroupFilterBar(
    BuildContext context, {
    required List<BillGroupStats> groupStats,
    required String? selectedGroupKey,
    required int totalBillsCount,
  }) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: <Widget>[
          ChoiceChip(
            selected: selectedGroupKey == null,
            showCheckmark: false,
            avatar: Icon(
              Icons.layers_outlined,
              size: 16,
              color: selectedGroupKey == null
                  ? cs.onSecondaryContainer
                  : cs.onSurfaceVariant,
            ),
            label: Text('Todos ($totalBillsCount)'),
            onSelected: (_) {
              if (_selectedGroupKey != null) {
                setState(() => _selectedGroupKey = null);
              }
            },
          ),
          for (int i = 0; i < groupStats.length; i++) ...<Widget>[
            const SizedBox(width: 8),
            ChoiceChip(
              selected: selectedGroupKey == groupStats[i].key,
              showCheckmark: false,
              avatar: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: _groupColor(context, i, groupStats[i].key),
                  shape: BoxShape.circle,
                ),
              ),
              label: Text(
                '${groupStats[i].label} (${groupStats[i].totalCount})',
              ),
              onSelected: (bool selected) {
                setState(() {
                  _selectedGroupKey = selected ? groupStats[i].key : null;
                });
              },
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _syncGroupBudget(
    BillGroupStats stats,
    CurrencyRead currency, {
    BillGroupMetric? initialMetric,
  }) async {
    final SyncGroupBudgetResult? result = await SyncGroupBudgetDialog.show(
      context,
      stats: stats,
      selectedMonth: _selectedMonth,
      initialMetric: initialMetric ?? _groupStatsMetric,
    );
    if (result != null && mounted) {
      final String verb = result.createdNew ? 'creado' : 'actualizado';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Presupuesto "${result.budgetName}" $verb (${currency.fmt(result.amount, context: context)})',
          ),
        ),
      );
    }
  }

  Widget _buildGroupStatsCard(
    BuildContext context, {
    required CurrencyRead currency,
    required List<BillGroupStats> groupStats,
  }) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Map<String, Color> colorByKey = <String, Color>{
      for (int i = 0; i < groupStats.length; i++)
        groupStats[i].key: _groupColor(context, i, groupStats[i].key),
    };

    final List<BillGroupStats> sorted = List<BillGroupStats>.of(groupStats)
      ..sort((BillGroupStats a, BillGroupStats b) {
        final int byMetric = b
            .valueForMetric(_groupStatsMetric)
            .compareTo(a.valueForMetric(_groupStatsMetric));
        if (byMetric != 0) return byMetric;
        return b.monthlyEquivTotal.compareTo(a.monthlyEquivTotal);
      });

    final double metricTotal = sorted.fold<double>(
      0.0,
      (double sum, BillGroupStats g) =>
          sum + g.valueForMetric(_groupStatsMetric),
    );

    final String unitSuffix = switch (_groupStatsMetric) {
      BillGroupMetric.monthly => '/mes',
      BillGroupMetric.period => '',
      BillGroupMetric.annual => '/año',
    };

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() => _showGroupStats = !_showGroupStats),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.pie_chart_outline_rounded,
                      size: 18,
                      color: FtColors.primaryOf(context),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Estadísticas por grupo',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      '${groupStats.length} grupos',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _showGroupStats
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 20,
                      color: cs.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
            if (_showGroupStats) ...<Widget>[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<BillGroupMetric>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  segments: const <ButtonSegment<BillGroupMetric>>[
                    ButtonSegment<BillGroupMetric>(
                      value: BillGroupMetric.monthly,
                      label: Text('Mensual'),
                    ),
                    ButtonSegment<BillGroupMetric>(
                      value: BillGroupMetric.period,
                      label: Text('Este mes'),
                    ),
                    ButtonSegment<BillGroupMetric>(
                      value: BillGroupMetric.annual,
                      label: Text('Anual'),
                    ),
                  ],
                  selected: <BillGroupMetric>{_groupStatsMetric},
                  onSelectionChanged: (Set<BillGroupMetric> s) {
                    setState(() => _groupStatsMetric = s.first);
                  },
                ),
              ),
              if (metricTotal > 0) ...<Widget>[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    height: 9,
                    child: Row(
                      children: <Widget>[
                        for (final BillGroupStats g in sorted)
                          if (g.valueForMetric(_groupStatsMetric) > 0)
                            Expanded(
                              flex: (g.valueForMetric(_groupStatsMetric) * 100)
                                  .round()
                                  .clamp(1, 100000000),
                              child: Container(
                                color: colorByKey[g.key] ?? cs.primary,
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              for (int i = 0; i < sorted.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: 8),
                _buildGroupStatRow(
                  context,
                  stats: sorted[i],
                  color: colorByKey[sorted[i].key] ?? cs.primary,
                  currency: currency,
                  metricTotal: metricTotal,
                  unitSuffix: unitSuffix,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildGroupStatRow(
    BuildContext context, {
    required BillGroupStats stats,
    required Color color,
    required CurrencyRead currency,
    required double metricTotal,
    required String unitSuffix,
  }) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final double value = stats.valueForMetric(_groupStatsMetric);
    final double share = metricTotal > 0
        ? (value / metricTotal).clamp(0.0, 1.0)
        : 0.0;
    final int pct = (share * 100).round();

    final String secondary = switch (_groupStatsMetric) {
      BillGroupMetric.monthly => <String>[
        '${stats.activeCount} ${stats.activeCount == 1 ? 'activa' : 'activas'}',
        if (stats.annualEquivTotal > 0)
          '${currency.fmt(stats.annualEquivTotal, context: context)}/año',
        if (stats.periodTotal > 0)
          'Mes: ${currency.fmt(stats.periodTotal, context: context)}',
      ].join(' · '),
      BillGroupMetric.period => <String>[
        'Pagado ${currency.fmt(stats.paidTotal, context: context)} (${stats.paidCount})',
        'Pend. ${currency.fmt(stats.pendingTotal, context: context)} (${stats.pendingCount})',
      ].join(' · '),
      BillGroupMetric.annual => <String>[
        '${stats.activeCount} ${stats.activeCount == 1 ? 'activa' : 'activas'}',
        if (stats.monthlyEquivTotal > 0)
          'Media ${currency.fmt(stats.monthlyEquivTotal, context: context)}/mes',
      ].join(' · '),
    };

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => setState(() => _selectedGroupKey = stats.key),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    stats.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (metricTotal > 0) ...<Widget>[
                  Text(
                    '$pct%',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Text(
                  '${currency.fmt(value, context: context)}$unitSuffix',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                if (stats.key != kUngroupedBillKey &&
                    (stats.monthlyEquivTotal > 0 ||
                        stats.periodTotal > 0)) ...<Widget>[
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Sincronizar presupuesto',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                    iconSize: 17,
                    color: FtColors.primaryOf(context),
                    icon: const Icon(Icons.account_balance_wallet_outlined),
                    onPressed: () => _syncGroupBudget(stats, currency),
                  ),
                ] else
                  const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: cs.onSurfaceVariant,
                ),
              ],
            ),
            const SizedBox(height: 3),
            Padding(
              padding: const EdgeInsets.only(left: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    secondary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: share,
                      minHeight: 4,
                      backgroundColor: cs.surfaceContainerHighest,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryCard(
    BuildContext context, {
    required CurrencyRead currency,
    required BillGroupStats stats,
    String? selectedGroupLabel,
    double globalMonthlyTotal = 0.0,
    VoidCallback? onClearGroup,
    VoidCallback? onSyncBudget,
  }) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final double periodTotal = stats.periodTotal;
    final double progress = stats.progress;
    final double paidTotal = stats.paidTotal;
    final double pendingTotal = stats.pendingTotal;
    final double monthlyEquivTotal = stats.monthlyEquivTotal;
    final int paidCount = stats.paidCount;
    final int pendingCount = stats.pendingCount;
    final int activeCount = stats.activeCount;
    final int? sharePct = selectedGroupLabel != null && globalMonthlyTotal > 0
        ? ((monthlyEquivTotal / globalMonthlyTotal) * 100).round().clamp(0, 100)
        : null;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (selectedGroupLabel != null) ...<Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    Icons.folder_outlined,
                    size: 16,
                    color: FtColors.primaryOf(context),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      sharePct != null
                          ? 'Grupo: $selectedGroupLabel · $sharePct% del total'
                          : 'Grupo: $selectedGroupLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: FtColors.primaryOf(context),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (onClearGroup != null)
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: onClearGroup,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Text(
                          'Ver todos',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: cs.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: FtColors.primaryOf(context).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.event_repeat_outlined,
                    color: FtColors.primaryOf(context),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        selectedGroupLabel != null
                            ? 'Esperado en el mes ($selectedGroupLabel)'
                            : 'Total esperado en el mes',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                      Text(
                        currency.fmt(periodTotal, context: context),
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: FtColors.coralOf(context),
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '$activeCount ${activeCount == 1 ? 'activa' : 'activas'}',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            if (periodTotal > 0) ...<Widget>[
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 7,
                  backgroundColor: cs.surfaceContainerHighest,
                  color: FtColors.incomeOf(context),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Pagado ($paidCount)',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            currency.fmt(paidTotal, context: context),
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: FtColors.incomeOf(context),
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Pendiente ($pendingCount)',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            currency.fmt(pendingTotal, context: context),
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: pendingTotal > 0
                                      ? FtColors.warningOf(context)
                                      : cs.onSurfaceVariant,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (monthlyEquivTotal > 0) ...<Widget>[
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'Media mensual: ${currency.fmt(monthlyEquivTotal, context: context)}/mes',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '${currency.fmt(monthlyEquivTotal * 12, context: context)}/año',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ],
              ),
            ],
            if (onSyncBudget != null) ...<Widget>[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: onSyncBudget,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(
                    Icons.account_balance_wallet_outlined,
                    size: 17,
                  ),
                  label: const Text('Sincronizar presupuesto del grupo'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildGroupedCards(
    BuildContext context,
    List<BillRead> bills,
    CurrencyRead defaultCurrency, {
    String? selectedGroupKey,
  }) {
    final Map<String, List<BillRead>> grouped = <String, List<BillRead>>{};
    final List<BillRead> sortedByGroup = List<BillRead>.of(bills)
      ..sort(
        (BillRead a, BillRead b) => (a.attributes.objectGroupOrder ?? 9999)
            .compareTo(b.attributes.objectGroupOrder ?? 9999),
      );

    final String ungroupedLabel = S.of(context).billsUngrouped;
    for (final BillRead bill in sortedByGroup) {
      final String key = billGroupKey(bill);
      grouped.putIfAbsent(key, () => <BillRead>[]).add(bill);
    }

    final bool showGroupHeaders =
        selectedGroupKey == null &&
        (grouped.length > 1 || !grouped.containsKey(kUngroupedBillKey));
    final List<Widget> widgets = <Widget>[];
    for (final MapEntry<String, List<BillRead>> entry in grouped.entries) {
      if (showGroupHeaders) {
        final String label = billGroupDisplayName(entry.key, ungroupedLabel);
        final BillGroupStats groupTotals = computeBillAggregateStats(
          entry.value,
          key: entry.key,
          label: label,
        );
        final String rightSummary = groupTotals.monthlyEquivTotal > 0
            ? '${defaultCurrency.fmt(groupTotals.monthlyEquivTotal, context: context)}/mes'
            : '${entry.value.length}';
        widgets.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => setState(() => _selectedGroupKey = entry.key),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '$label (${entry.value.length})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                    Text(
                      rightSummary,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.filter_alt_outlined,
                      size: 15,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }
      for (final BillRead bill in entry.value) {
        widgets.add(_buildBillCard(context, bill, defaultCurrency));
      }
    }
    return widgets;
  }

  Widget _buildBillCard(
    BuildContext context,
    BillRead bill,
    CurrencyRead defaultCurrency, {
    bool showGroupSubtitle = false,
  }) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final BillProperties attr = bill.attributes;
    final bool isActive = attr.active ?? true;
    final BillPeriodStatus status = billPeriodStatus(bill);
    final CurrencyRead currency = currencyForBill(bill, defaultCurrency);
    final DateFormat shortDate = DateFormat.MMMd(
      Localizations.localeOf(context).toString(),
    );

    final (Color badgeBg, Color badgeFg, IconData badgeIcon) = switch (status) {
      BillPeriodStatus.paid => (
        FtColors.incomeOf(context).withValues(alpha: 0.16),
        FtColors.incomeOf(context),
        Icons.check_circle_outline,
      ),
      BillPeriodStatus.dueSoon => (
        FtColors.warningOf(context).withValues(alpha: 0.16),
        FtColors.warningOf(context),
        Icons.schedule,
      ),
      BillPeriodStatus.expected => (
        cs.primaryContainer,
        cs.onPrimaryContainer,
        Icons.event_repeat_outlined,
      ),
      BillPeriodStatus.notExpected => (
        cs.surfaceContainerHighest,
        cs.onSurfaceVariant,
        Icons.event_available_outlined,
      ),
      BillPeriodStatus.inactive => (
        cs.surfaceContainerHighest,
        cs.outline,
        Icons.pause_circle_outline,
      ),
    };

    String statusText;
    Color statusColor;
    switch (status) {
      case BillPeriodStatus.paid:
        final DateTime? paidDate = billLastPaidDate(bill);
        statusText = paidDate != null
            ? 'Pagada ${shortDate.format(_tzHandler.sTime(paidDate).toLocal())}'
            : 'Pagada';
        statusColor = FtColors.incomeOf(context);
      case BillPeriodStatus.dueSoon:
      case BillPeriodStatus.expected:
        final DateTime? expected = billNextDateInPeriod(bill);
        if (expected != null) {
          final DateTime local = _tzHandler.sTime(expected).toLocal();
          final DateTime today = DateTime(
            DateTime.now().year,
            DateTime.now().month,
            DateTime.now().day,
          );
          final DateTime target = DateTime(local.year, local.month, local.day);
          final int days = target.difference(today).inDays;
          if (days == 0) {
            statusText = 'Vence hoy';
          } else if (days == 1) {
            statusText = 'Vence mañana';
          } else if (days > 1 && days <= 5) {
            statusText = 'En $days días · ${shortDate.format(local)}';
          } else if (days < 0) {
            statusText = 'Esperada ${shortDate.format(local)}';
          } else {
            statusText = 'Esperada ${shortDate.format(local)}';
          }
        } else {
          statusText = 'Pendiente';
        }
        statusColor = status == BillPeriodStatus.dueSoon
            ? FtColors.warningOf(context)
            : FtColors.primaryOf(context);
      case BillPeriodStatus.notExpected:
        final DateTime? upcoming = billNextUpcomingDate(bill);
        if (upcoming != null) {
          final DateTime local = _tzHandler.sTime(upcoming).toLocal();
          final String formatted = local.year == DateTime.now().year
              ? shortDate.format(local)
              : DateFormat.yMMMd(
                  Localizations.localeOf(context).toString(),
                ).format(local);
          statusText = 'No este mes · próx. $formatted';
        } else {
          statusText = 'No este mes';
        }
        statusColor = cs.onSurfaceVariant;
      case BillPeriodStatus.inactive:
        statusText = 'Inactiva';
        statusColor = cs.outline;
    }

    final String freqText = billFrequencyLabel(
      attr.repeatFreq,
      skip: attr.skip ?? 0,
    );
    final String groupTitle = (attr.objectGroupTitle ?? '').trim();
    final String amountText = status == BillPeriodStatus.paid
        ? currency.fmt(billPaidAmountInPeriod(bill), context: context)
        : billAmountSummary(bill, currency, context: context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: cs.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _openDetails(bill),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
            child: Row(
              children: <Widget>[
                Container(
                  height: 44,
                  width: 44,
                  decoration: BoxDecoration(
                    color: badgeBg,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(badgeIcon, color: badgeFg, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              attr.name ?? 'Factura',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyLarge
                                  ?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: isActive ? cs.onSurface : cs.outline,
                                  ),
                            ),
                          ),
                          if (!isActive) ...<Widget>[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'Pausada',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: cs.outline,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        showGroupSubtitle && groupTitle.isNotEmpty
                            ? '$freqText · $groupTitle'
                            : freqText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        statusText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: statusColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Text(
                      amountText,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: status == BillPeriodStatus.paid
                            ? FtColors.incomeOf(context)
                            : (isActive
                                  ? FtColors.coralOf(context)
                                  : cs.outline),
                        fontWeight: FontWeight.w800,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    if (status == BillPeriodStatus.paid)
                      Text(
                        'Pagado',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: FtColors.incomeOf(context),
                        ),
                      ),
                  ],
                ),
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert, size: 20, color: cs.outline),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  onSelected: (String action) {
                    if (action == 'details') {
                      _openDetails(bill);
                    } else if (action == 'edit') {
                      _openEditDialog(bill);
                    } else if (action == 'toggle') {
                      _toggleActive(bill);
                    } else if (action == 'delete') {
                      _confirmAndDelete(bill);
                    }
                  },
                  itemBuilder: (BuildContext ctx) => <PopupMenuEntry<String>>[
                    const PopupMenuItem<String>(
                      value: 'details',
                      child: Row(
                        children: <Widget>[
                          Icon(Icons.info_outline, size: 20),
                          SizedBox(width: 12),
                          Text('Ver detalle'),
                        ],
                      ),
                    ),
                    const PopupMenuItem<String>(
                      value: 'edit',
                      child: Row(
                        children: <Widget>[
                          Icon(Icons.edit_outlined, size: 20),
                          SizedBox(width: 12),
                          Text('Editar'),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'toggle',
                      child: Row(
                        children: <Widget>[
                          Icon(
                            isActive
                                ? Icons.pause_circle_outline
                                : Icons.play_circle_outline,
                            size: 20,
                          ),
                          const SizedBox(width: 12),
                          Text(isActive ? 'Pausar' : 'Activar'),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'delete',
                      child: Row(
                        children: <Widget>[
                          Icon(Icons.delete_outline, size: 20, color: cs.error),
                          const SizedBox(width: 12),
                          Text('Eliminar', style: TextStyle(color: cs.error)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNoMatchCard(
    BuildContext context, {
    bool hasGroupFilter = false,
  }) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: <Widget>[
            Icon(Icons.filter_list_off_rounded, size: 40, color: cs.outline),
            const SizedBox(height: 10),
            Text(
              'No hay facturas con este filtro',
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'Prueba cambiando de pestaña, de grupo, de mes o limpiando la búsqueda.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            if (hasGroupFilter) ...<Widget>[
              const SizedBox(height: 14),
              FilledButton.tonalIcon(
                onPressed: () => setState(() => _selectedGroupKey = null),
                icon: const Icon(Icons.layers_clear_outlined, size: 18),
                label: const Text('Mostrar todos los grupos'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(
              Icons.event_repeat_outlined,
              size: 92,
              color: cs.primary.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 16),
            Text(
              'Sin facturas ni suscripciones',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Controla tus recibos periódicos y suscripciones de Firefly III con seguimiento de pagos y reglas automáticas.',
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _openCreateDialog,
              icon: const Icon(Icons.add),
              label: const Text('Crear primera factura'),
            ),
          ],
        ),
      ),
    );
  }
}
