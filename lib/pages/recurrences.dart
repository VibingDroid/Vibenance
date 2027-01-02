import 'dart:async';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/offline_cache.dart';
import 'package:vibenance/pages/navigation.dart';
import 'package:vibenance/pages/recurrences/addedit.dart';
import 'package:vibenance/pages/transaction_consult.dart';
import 'package:vibenance/settings.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/utils/recurrence_forecast.dart';

/// Pantalla de Previsiones (Transacciones Recurrentes de Firefly III) en modo
/// solo lectura con conciliación automática contra movimientos reales + CRUD.
/// Nunca expone ni invoca `/trigger`.
class RecurrencesPage extends StatefulWidget {
  const RecurrencesPage({super.key, this.standalone = false});

  /// Si es `true`, renderiza su propio `Scaffold` con `AppBar` y `FAB`
  /// (útil al abrir desde Inicio mediante `Navigator.push`).
  final bool standalone;

  @override
  State<RecurrencesPage> createState() => RecurrencesPageState();
}

class RecurrencesPageState extends State<RecurrencesPage> {
  final Logger log = Logger('Pages.Recurrences');

  late DateTime _selectedMonth;
  List<RecurrenceRead> _recurrences = <RecurrenceRead>[];
  List<TransactionRead> _monthTransactions = <TransactionRead>[];
  List<BillRead> _monthBills = <BillRead>[];

  bool _isLoading = true;
  bool _isRefreshing = false;
  String? _error;

  // 0: Todos, 1: Ingresos, 2: Gastos, 3: Traspasos
  int _typeFilter = 0;
  // 0: Todos, 1: Pendientes/Atrasados, 2: Cumplidos
  int _statusFilter = 0;
  bool _showInactiveMonthRules = false;

  String get _cacheKey => 'recurrences_list_v1';

  bool get _isCurrentMonth {
    final DateTime now = DateTime.now();
    return _selectedMonth.year == now.year && _selectedMonth.month == now.month;
  }

  @override
  void initState() {
    super.initState();
    final DateTime now = DateTime.now();
    _selectedMonth = DateTime(now.year, now.month, 1);
    _restoreCacheSync();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!widget.standalone) {
        _updateNavElements();
      }
      _fetchData();
    });
  }

  void _restoreCacheSync() {
    final dynamic cached = OfflineCache.instance.getJsonSync(_cacheKey);
    if (cached is List<dynamic>) {
      try {
        final List<RecurrenceRead> restored = cached
            .whereType<Map<String, dynamic>>()
            .map(RecurrenceRead.fromJson)
            .toList();
        if (restored.isNotEmpty) {
          _recurrences = restored;
          _isLoading = false;
        }
      } catch (_) {}
    }
  }

  void _updateNavElements() {
    if (!mounted || widget.standalone) return;
    try {
      final NavPageElements nav = context.read<NavPageElements>();
      nav.appBarTitle = const Text('Previsiones');
      nav.appBarBottom = null;
      nav.appBarActions = <Widget>[
        IconButton(
          icon: const Icon(Icons.refresh_rounded),
          tooltip: 'Actualizar',
          onPressed: () => _fetchData(isRefresh: true),
        ),
      ];
      nav.fab = FloatingActionButton(
        heroTag: 'recurrences_add_fab',
        tooltip: 'Nueva previsión',
        onPressed: openCreateDialog,
        child: const Icon(Icons.add),
      );
    } catch (_) {}
  }

  Future<void> _fetchData({bool isRefresh = false}) async {
    if (_isRefreshing) return;
    if (mounted) {
      setState(() {
        if (isRefresh || _recurrences.isNotEmpty) {
          _isRefreshing = true;
        } else {
          _isLoading = true;
        }
        _error = null;
      });
    }

    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final DateFormat df = DateFormat('yyyy-MM-dd', 'en_US');
      final DateTime monthStart = DateTime(
        _selectedMonth.year,
        _selectedMonth.month,
        1,
      );
      final DateTime monthEnd = DateTime(
        _selectedMonth.year,
        _selectedMonth.month + 1,
        0,
      );
      final DateTime txStart = monthStart.subtract(const Duration(days: 5));
      final DateTime txEnd = monthEnd.add(const Duration(days: 5));

      final (
        List<RecurrenceRead> recurrences,
        List<TransactionRead> txs,
        List<BillRead> bills,
      ) = await (
        _fetchAllRecurrences(api),
        _fetchTransactionsRange(api, df.format(txStart), df.format(txEnd)),
        _fetchBillsRange(api, df.format(monthStart), df.format(monthEnd)),
      ).wait;

      unawaited(
        OfflineCache.instance.saveJson(
          _cacheKey,
          recurrences.map((RecurrenceRead r) => r.toJson()).toList(),
        ),
      );

      if (!mounted) return;
      setState(() {
        _recurrences = recurrences;
        _monthTransactions = txs;
        _monthBills = bills;
        _isLoading = false;
        _isRefreshing = false;
      });
    } catch (e) {
      log.warning('Error fetching recurrences: $e');
      if (!mounted) return;
      setState(() {
        _error = 'No se pudieron cargar las previsiones: $e';
        _isLoading = false;
        _isRefreshing = false;
      });
    }
  }

  Future<List<RecurrenceRead>> _fetchAllRecurrences(FireflyIii api) async {
    final List<RecurrenceRead> all = <RecurrenceRead>[];
    int page = 1;
    int totalPages = 1;
    do {
      final Response<RecurrenceArray> resp = await api.v1RecurrencesGet(
        page: page,
        limit: 100,
      );
      if (!resp.isSuccessful || resp.body == null) {
        throw Exception('HTTP ${resp.statusCode}');
      }
      all.addAll(resp.body!.data);
      totalPages = resp.body!.meta.pagination?.totalPages ?? 1;
      page++;
    } while (page <= totalPages && page <= 10);
    return all;
  }

  Future<List<TransactionRead>> _fetchTransactionsRange(
    FireflyIii api,
    String start,
    String end,
  ) async {
    final List<TransactionRead> all = <TransactionRead>[];
    int page = 1;
    int totalPages = 1;
    try {
      do {
        final Response<TransactionArray> resp = await api.v1TransactionsGet(
          start: start,
          end: end,
          page: page,
          limit: 100,
        );
        if (!resp.isSuccessful || resp.body == null) break;
        all.addAll(resp.body!.data);
        totalPages = resp.body!.meta.pagination?.totalPages ?? 1;
        page++;
      } while (page <= totalPages && page <= 8);
    } catch (_) {}
    return all;
  }

  Future<List<BillRead>> _fetchBillsRange(
    FireflyIii api,
    String start,
    String end,
  ) async {
    try {
      final Response<BillArray> resp = await api.v1BillsGet(
        page: 1,
        limit: 100,
        start: start,
        end: end,
      );
      return resp.body?.data ?? <BillRead>[];
    } catch (_) {
      return <BillRead>[];
    }
  }

  void _shiftMonth(int delta) {
    setState(() {
      _selectedMonth = DateTime(
        _selectedMonth.year,
        _selectedMonth.month + delta,
        1,
      );
    });
    _fetchData(isRefresh: true);
  }

  void _resetToCurrentMonth() {
    final DateTime now = DateTime.now();
    setState(() {
      _selectedMonth = DateTime(now.year, now.month, 1);
    });
    _fetchData(isRefresh: true);
  }

  Future<void> openCreateDialog({RecurrenceInitialDraft? draft}) async {
    final RecurrenceRead? created = await showDialog<RecurrenceRead>(
      context: context,
      builder: (BuildContext ctx) =>
          RecurrenceAddEditDialog(initialDraft: draft),
    );
    if (created != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Previsión "${created.attributes.title ?? ''}" creada'),
        ),
      );
      await _fetchData(isRefresh: true);
    }
  }

  Future<void> _openEditDialog(RecurrenceRead rec) async {
    final RecurrenceRead? updated = await showDialog<RecurrenceRead>(
      context: context,
      builder: (BuildContext ctx) => RecurrenceAddEditDialog(recurrence: rec),
    );
    if (updated != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Previsión "${updated.attributes.title ?? ''}" actualizada',
          ),
        ),
      );
      await _fetchData(isRefresh: true);
    }
  }

  Future<void> _deleteRecurrence(RecurrenceRead rec) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        icon: const Icon(Icons.delete_outline),
        title: const Text('Eliminar previsión'),
        content: Text(
          '¿Eliminar "${rec.attributes.title ?? 'esta previsión'}"? '
          'Los movimientos reales ya registrados no se verán afectados.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (!(confirmed ?? false) || !mounted) return;

    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final Response<dynamic> resp = await api.v1RecurrencesIdDelete(
        id: rec.id,
      );
      if (!mounted) return;
      if (resp.isSuccessful) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Previsión eliminada')));
        await _fetchData(isRefresh: true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo eliminar (${resp.statusCode})')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error al eliminar: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    context.watch<SettingsProvider>();
    final CurrencyRead currency = context
        .read<FireflyService>()
        .defaultCurrency;
    final ColorScheme cs = Theme.of(context).colorScheme;

    final RecurrenceMonthForecast forecast = computeRecurrenceMonthForecast(
      recurrences: _recurrences,
      realTransactions: _monthTransactions,
      year: _selectedMonth.year,
      month: _selectedMonth.month,
      activeBills: _monthBills,
    );

    final Set<String> activeRecIdsThisMonth = forecast.occurrences
        .map((RecurrenceOccurrenceMatch o) => o.recurrence.id)
        .toSet();
    final List<RecurrenceRead> rulesOutsideMonth = _recurrences
        .where((RecurrenceRead r) => !activeRecIdsThisMonth.contains(r.id))
        .toList();

    final List<RecurrenceOccurrenceMatch> visibleOccurrences = forecast
        .occurrences
        .where((RecurrenceOccurrenceMatch o) {
          if (_typeFilter == 1 && o.type != RecurrenceTransactionType.deposit) {
            return false;
          }
          if (_typeFilter == 2 &&
              o.type != RecurrenceTransactionType.withdrawal) {
            return false;
          }
          if (_typeFilter == 3 &&
              o.type != RecurrenceTransactionType.transfer) {
            return false;
          }
          if (_statusFilter == 1 && !o.isPendingOrOverdue) return false;
          if (_statusFilter == 2 && !o.isMatched) return false;
          return true;
        })
        .toList();

    final String monthLabel = toBeginningOfSentenceCase(
      DateFormat('MMMM yyyy', 'es_ES').format(_selectedMonth),
    );

    final Widget body = _isLoading
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator.adaptive(
            onRefresh: () => _fetchData(isRefresh: true),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              children: <Widget>[
                // Selector de mes
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Row(
                      children: <Widget>[
                        IconButton(
                          icon: const Icon(Icons.chevron_left_rounded),
                          onPressed: () => _shiftMonth(-1),
                        ),
                        Expanded(
                          child: InkWell(
                            onTap: _isCurrentMonth
                                ? null
                                : _resetToCurrentMonth,
                            borderRadius: BorderRadius.circular(12),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(
                                children: <Widget>[
                                  Text(
                                    monthLabel,
                                    textAlign: TextAlign.center,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  if (!_isCurrentMonth)
                                    Text(
                                      'Toca para volver al mes actual',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(color: cs.primary),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.chevron_right_rounded),
                          onPressed: () => _shiftMonth(1),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 8),
                  Card(
                    color: cs.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _error!,
                        style: TextStyle(color: cs.onErrorContainer),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 10),

                // Tarjeta resumen del mes
                _ForecastSummaryCard(forecast: forecast, currency: currency),
                const SizedBox(height: 12),

                // Filtros por tipo
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      _filterChip(
                        'Todos',
                        _typeFilter == 0,
                        () => setState(() => _typeFilter = 0),
                      ),
                      const SizedBox(width: 6),
                      _filterChip(
                        'Ingresos',
                        _typeFilter == 1,
                        () => setState(() => _typeFilter = 1),
                      ),
                      const SizedBox(width: 6),
                      _filterChip(
                        'Gastos',
                        _typeFilter == 2,
                        () => setState(() => _typeFilter = 2),
                      ),
                      const SizedBox(width: 6),
                      _filterChip(
                        'Traspasos',
                        _typeFilter == 3,
                        () => setState(() => _typeFilter = 3),
                      ),
                      const SizedBox(width: 12),
                      _filterChip(
                        'Pendientes (${forecast.pendingCount + forecast.overdueCount})',
                        _statusFilter == 1,
                        () => setState(
                          () => _statusFilter = _statusFilter == 1 ? 0 : 1,
                        ),
                      ),
                      const SizedBox(width: 6),
                      _filterChip(
                        'Cumplidos (${forecast.matchedCount})',
                        _statusFilter == 2,
                        () => setState(
                          () => _statusFilter = _statusFilter == 2 ? 0 : 2,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                if (visibleOccurrences.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: <Widget>[
                          Icon(
                            Icons.event_available_outlined,
                            size: 40,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            _recurrences.isEmpty
                                ? 'Sin previsiones recurrentes'
                                : 'No hay previsiones con este filtro en $monthLabel',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Crea una con el botón + o desde cualquier movimiento real.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  for (final RecurrenceOccurrenceMatch occ
                      in visibleOccurrences)
                    _OccurrenceCard(
                      occurrence: occ,
                      currency: currency,
                      onEdit: () => _openEditDialog(occ.recurrence),
                      onDelete: () => _deleteRecurrence(occ.recurrence),
                      onOpenMatchedTx: occ.matchedTransaction != null
                          ? () async {
                              final bool? changed = await Navigator.push<bool>(
                                context,
                                MaterialPageRoute<bool>(
                                  builder: (BuildContext ctx) =>
                                      TransactionConsultPage(
                                        transaction: occ.matchedTransaction!,
                                      ),
                                ),
                              );
                              if ((changed ?? false) && mounted) {
                                await _fetchData(isRefresh: true);
                              }
                            }
                          : null,
                    ),

                // Reglas sin ocurrencias en el mes seleccionado (anuales, futuras, finalizadas)
                if (rulesOutsideMonth.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 14),
                  Card(
                    child: ExpansionTile(
                      initiallyExpanded: _showInactiveMonthRules,
                      onExpansionChanged: (bool v) =>
                          setState(() => _showInactiveMonthRules = v),
                      leading: const Icon(Icons.schedule_outlined),
                      title: Text(
                        'Otras reglas (${rulesOutsideMonth.length})',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        'Sin ocurrencias previstas en este mes',
                        style: TextStyle(fontSize: 12),
                      ),
                      children: <Widget>[
                        for (final RecurrenceRead r in rulesOutsideMonth)
                          ListTile(
                            title: Text(
                              r.attributes.title ?? 'Previsión',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              '${recurrenceTypeLabel(r.attributes.type)} · '
                              '${(r.attributes.repetitions?.isNotEmpty ?? false) ? recurrenceRepetitionLabel(r.attributes.repetitions!.first) : ''}',
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  currency.fmt(
                                    recurrenceAmount(r),
                                    context: context,
                                  ),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: <FontFeature>[
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  onSelected: (String action) {
                                    if (action == 'edit') {
                                      _openEditDialog(r);
                                    } else if (action == 'delete') {
                                      _deleteRecurrence(r);
                                    }
                                  },
                                  itemBuilder: (BuildContext ctx) =>
                                      const <PopupMenuEntry<String>>[
                                        PopupMenuItem<String>(
                                          value: 'edit',
                                          child: Text('Editar'),
                                        ),
                                        PopupMenuItem<String>(
                                          value: 'delete',
                                          child: Text('Eliminar'),
                                        ),
                                      ],
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );

    if (!widget.standalone) {
      return body;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Previsiones'),
        actions: <Widget>[
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Actualizar',
            onPressed: () => _fetchData(isRefresh: true),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'recurrences_standalone_add_fab',
        tooltip: 'Nueva previsión',
        onPressed: openCreateDialog,
        child: const Icon(Icons.add),
      ),
      body: body,
    );
  }

  Widget _filterChip(String label, bool selected, VoidCallback onTap) {
    return FilterChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _ForecastSummaryCard extends StatelessWidget {
  const _ForecastSummaryCard({required this.forecast, required this.currency});

  final RecurrenceMonthForecast forecast;
  final CurrencyRead currency;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final double progress = forecast.totalCount > 0
        ? (forecast.matchedCount / forecast.totalCount).clamp(0.0, 1.0)
        : 0.0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  'Previsión del mes',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '${forecast.matchedCount}/${forecast.totalCount} cumplidas',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: _SummaryMetric(
                    label: 'Ingresos',
                    total: currency.fmt(
                      forecast.expectedIncome,
                      context: context,
                    ),
                    pending: forecast.pendingIncome > 0.005
                        ? 'Pend. ${currency.fmt(forecast.pendingIncome, context: context)}'
                        : 'Completado',
                    color: FtColors.incomeOf(context),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _SummaryMetric(
                    label: 'Gastos',
                    total: currency.fmt(
                      forecast.expectedExpense,
                      context: context,
                    ),
                    pending: forecast.pendingExpense > 0.005
                        ? 'Pend. ${currency.fmt(forecast.pendingExpense, context: context)}'
                        : 'Completado',
                    color: FtColors.coralOf(context),
                  ),
                ),
                if (forecast.expectedTransfer > 0.005) ...<Widget>[
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SummaryMetric(
                      label: 'Traspasos',
                      total: currency.fmt(
                        forecast.expectedTransfer,
                        context: context,
                      ),
                      pending: forecast.pendingTransfer > 0.005
                          ? 'Pend. ${currency.fmt(forecast.pendingTransfer, context: context)}'
                          : 'Completado',
                      color: FtColors.transferOf(context),
                    ),
                  ),
                ],
              ],
            ),
            if (forecast.totalCount > 0) ...<Widget>[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 6,
                  backgroundColor: cs.surfaceContainerHighest,
                  color: FtColors.incomeOf(context),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'Neto previsto: ${forecast.expectedNet >= 0 ? '+' : '-'}${currency.fmt(forecast.expectedNet.abs(), context: context)}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: forecast.expectedNet >= 0
                          ? FtColors.incomeOf(context)
                          : FtColors.coralOf(context),
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                  if (forecast.overdueCount > 0)
                    Text(
                      '${forecast.overdueCount} atrasada(s)',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: FtColors.coralOf(context),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.label,
    required this.total,
    required this.pending,
    required this.color,
  });

  final String label;
  final String total;
  final String pending;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 2),
          Text(
            total,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: color,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            pending,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

class _OccurrenceCard extends StatelessWidget {
  const _OccurrenceCard({
    required this.occurrence,
    required this.currency,
    required this.onEdit,
    required this.onDelete,
    this.onOpenMatchedTx,
  });

  final RecurrenceOccurrenceMatch occurrence;
  final CurrencyRead currency;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onOpenMatchedTx;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final RecurrenceTransaction? primary = recurrencePrimaryTx(
      occurrence.recurrence,
    );
    final RecurrenceRepetition? rep =
        (occurrence.recurrence.attributes.repetitions?.isNotEmpty ?? false)
        ? occurrence.recurrence.attributes.repetitions!.first
        : null;
    final bool isActiveAuto = occurrence.recurrence.attributes.active ?? false;

    final Color typeColor = switch (occurrence.type) {
      RecurrenceTransactionType.deposit => FtColors.incomeOf(context),
      RecurrenceTransactionType.withdrawal => FtColors.coralOf(context),
      RecurrenceTransactionType.transfer => FtColors.transferOf(context),
      _ => cs.primary,
    };
    final IconData typeIcon = switch (occurrence.type) {
      RecurrenceTransactionType.deposit => Icons.arrow_upward_rounded,
      RecurrenceTransactionType.withdrawal => Icons.arrow_downward_rounded,
      RecurrenceTransactionType.transfer => Icons.swap_horiz_rounded,
      _ => Icons.event_repeat,
    };
    final String sign = switch (occurrence.type) {
      RecurrenceTransactionType.deposit => '+',
      RecurrenceTransactionType.withdrawal => '-',
      _ => '',
    };

    final (
      String statusLabel,
      Color statusColor,
      IconData statusIcon,
    ) = switch (occurrence.status) {
      RecurrenceOccurrenceStatus.matched => (
        'Cumplida',
        FtColors.incomeOf(context),
        Icons.check_circle_outline,
      ),
      RecurrenceOccurrenceStatus.overdue => (
        'Atrasada',
        FtColors.coralOf(context),
        Icons.warning_amber_rounded,
      ),
      RecurrenceOccurrenceStatus.pending => (
        'Pendiente',
        FtColors.warningOf(context),
        Icons.schedule_rounded,
      ),
    };

    final String dateStr = DateFormat(
      'd MMM',
      'es_ES',
    ).format(occurrence.expectedDate);
    final String accountsStr = <String>[
      if (primary?.sourceName?.isNotEmpty ?? false) primary!.sourceName!,
      if (primary?.destinationName?.isNotEmpty ?? false)
        primary!.destinationName!,
    ].join(' → ');

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(FtTheme.radius),
        onTap: onOpenMatchedTx ?? onEdit,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              CircleAvatar(
                radius: 19,
                backgroundColor: typeColor.withValues(alpha: 0.14),
                foregroundColor: typeColor,
                child: Icon(typeIcon, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            occurrence.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '$sign${currency.fmt(occurrence.effectiveAmount, context: context)}',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: typeColor,
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                      ],
                    ),
                    if (accountsStr.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        accountsStr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        _Pill(
                          icon: statusIcon,
                          label: statusLabel,
                          color: statusColor,
                        ),
                        _Pill(
                          icon: Icons.event_outlined,
                          label: dateStr,
                          color: cs.onSurfaceVariant,
                        ),
                        if (rep != null)
                          _Pill(
                            label: recurrenceRepetitionLabel(rep),
                            color: cs.onSurfaceVariant,
                          ),
                        if (isActiveAuto)
                          _Pill(label: 'Auto Firefly', color: cs.primary),
                        if (occurrence.coveredByBill)
                          _Pill(label: 'En Facturas', color: cs.secondary),
                      ],
                    ),
                    if (occurrence.isMatched &&
                        occurrence.matchedDate != null) ...<Widget>[
                      const SizedBox(height: 5),
                      Text(
                        'Conciliado el ${DateFormat('d MMM', 'es_ES').format(occurrence.matchedDate!)}'
                        '${(occurrence.matchedAmount != null && (occurrence.matchedAmount! - occurrence.amount).abs() > 0.005) ? ' (previsto ${currency.fmt(occurrence.amount, context: context)})' : ''}'
                        ' · toca para ver movimiento',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: FtColors.incomeOf(context),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              PopupMenuButton<String>(
                onSelected: (String action) {
                  if (action == 'edit') {
                    onEdit();
                  } else if (action == 'delete') {
                    onDelete();
                  }
                },
                itemBuilder: (BuildContext ctx) =>
                    const <PopupMenuEntry<String>>[
                      PopupMenuItem<String>(
                        value: 'edit',
                        child: Row(
                          children: <Widget>[
                            Icon(Icons.edit_outlined, size: 18),
                            SizedBox(width: 10),
                            Text('Editar'),
                          ],
                        ),
                      ),
                      PopupMenuItem<String>(
                        value: 'delete',
                        child: Row(
                          children: <Widget>[
                            Icon(Icons.delete_outline, size: 18),
                            SizedBox(width: 10),
                            Text('Eliminar'),
                          ],
                        ),
                      ),
                    ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.color, this.icon});

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
