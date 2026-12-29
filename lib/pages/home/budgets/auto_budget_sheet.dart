import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/home/budgets/budget_bills_helper.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/widgets/category_icon.dart';

class _AutoBudgetRowItem {
  final AutoBudgetSuggestion suggestion;
  bool isSelected;
  final TextEditingController controller;

  _AutoBudgetRowItem({required this.suggestion, this.isSelected = true})
    : controller = TextEditingController(
        text: formatBudgetInputAmount(suggestion.suggestedLimit),
      );

  String get name => suggestion.name;
}

class AutoBudgetSheet extends StatefulWidget {
  final DateTime selectedMonth;
  final List<BillRead>? initialBills;
  final Map<String, BillTargetLink>? initialBillLinks;

  const AutoBudgetSheet({
    super.key,
    required this.selectedMonth,
    this.initialBills,
    this.initialBillLinks,
  });

  static Future<bool?> show(
    BuildContext context, {
    required DateTime selectedMonth,
    List<BillRead>? initialBills,
    Map<String, BillTargetLink>? initialBillLinks,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => AutoBudgetSheet(
        selectedMonth: selectedMonth,
        initialBills: initialBills,
        initialBillLinks: initialBillLinks,
      ),
    );
  }

  @override
  State<AutoBudgetSheet> createState() => _AutoBudgetSheetState();
}

class _AutoBudgetSheetState extends State<AutoBudgetSheet> {
  final Logger log = Logger('Pages.Budgets.AutoBudget');

  int _monthsHorizon = 3;
  BillBudgetStrategy _strategy = BillBudgetStrategy.monthlyProrated;
  bool _isLoading = true;
  bool _isApplying = false;
  String _applyingStatus = '';

  bool _onlyRecurring = true;
  bool _createRules = true;
  bool _retroApplyThisMonth = true;
  int _hiddenSporadicCount = 0;

  // Datos cargados para recalcular instantáneamente al cambiar de estrategia o filtro
  Map<String, double> _categorySums = <String, double>{};
  Map<String, List<double>> _categoryMonthlySpends = <String, List<double>>{};
  Map<String, double> _billHistoricalSpent = <String, double>{};
  List<BillRead> _bills = <BillRead>[];
  Map<String, BillTargetLink> _billLinks = <String, BillTargetLink>{};
  Map<String, String> _existingBudgetDisplayByNorm = <String, String>{};

  List<_AutoBudgetRowItem> _items = <_AutoBudgetRowItem>[];

  @override
  void initState() {
    super.initState();
    if (widget.initialBills != null) {
      _bills = widget.initialBills!;
    }
    if (widget.initialBillLinks != null) {
      _billLinks = widget.initialBillLinks!;
    }
    _calculateHistoricalBudgets();
  }

  @override
  void dispose() {
    for (final _AutoBudgetRowItem item in _items) {
      item.controller.dispose();
    }
    super.dispose();
  }

  void _rebuildItemsFromState() {
    for (final _AutoBudgetRowItem item in _items) {
      item.controller.dispose();
    }
    final List<AutoBudgetSuggestion> allSuggestions =
        computeAutoBudgetSuggestions(
          categorySums: _categorySums,
          categoryMonthlySpends: _categoryMonthlySpends,
          monthsHorizon: _monthsHorizon,
          bills: _bills,
          linksByBillId: _billLinks,
          billHistoricalSpent: _billHistoricalSpent,
          strategy: _strategy,
          existingBudgetDisplayByNorm: _existingBudgetDisplayByNorm,
          onlyRecurring: false,
        );

    _hiddenSporadicCount = allSuggestions
        .where((AutoBudgetSuggestion s) => !s.isRecurring)
        .length;

    final List<AutoBudgetSuggestion> visible = _onlyRecurring
        ? allSuggestions
              .where((AutoBudgetSuggestion s) => s.isRecurring)
              .toList()
        : allSuggestions;

    _items = visible
        .map(
          (AutoBudgetSuggestion s) => _AutoBudgetRowItem(
            suggestion: s,
            isSelected:
                s.isRecurring &&
                (_strategy != BillBudgetStrategy.historicalOnly ||
                    !s.name.toLowerCase().contains('hipoteca')),
          ),
        )
        .toList();
  }

  Future<void> _calculateHistoricalBudgets() async {
    setState(() {
      _isLoading = true;
    });

    final FireflyService ff = context.read<FireflyService>();
    final FireflyIii api = ff.api;
    final CurrencyRead currency = ff.defaultCurrency;

    final DateTime now = ff.tzHandler.sNow().clearTime();
    final Map<String, double> categorySums = <String, double>{};
    final Map<String, Map<int, double>> categoryByMonthIndex =
        <String, Map<int, double>>{};
    final Map<String, double> billHistSpent = <String, double>{};
    final DateFormat apiDate = DateFormat('yyyy-MM-dd', 'en_US');

    final DateTime horizonStart = DateTime(
      now.year,
      now.month - _monthsHorizon,
      1,
    );
    final DateTime horizonEnd = DateTime(now.year, now.month, 0);

    try {
      // 1. Cargar en paralelo: histórico de categorías, gasto histórico en facturas, facturas del mes y presupuestos existentes
      final Future<void> loadCategoriesFuture = () async {
        for (int i = 1; i <= _monthsHorizon; i++) {
          final DateTime monthDate = DateTime(now.year, now.month - i, 1);
          final DateTime monthEnd = DateTime(now.year, now.month - i + 1, 0);
          final Response<InsightGroup> resp = await api
              .v1InsightExpenseCategoryGet(
                start: apiDate.format(monthDate),
                end: apiDate.format(monthEnd),
              );
          if (resp.body != null) {
            for (final InsightGroupEntry entry in resp.body!) {
              if (entry.currencyId != null && entry.currencyId != currency.id) {
                continue;
              }
              final String name = (entry.name ?? '').trim();
              if (name.isEmpty) continue;
              final double amount = (entry.differenceFloat ?? 0.0).abs();
              if (amount > 0) {
                categorySums[name] = (categorySums[name] ?? 0.0) + amount;
                final Map<int, double> perMonth = categoryByMonthIndex
                    .putIfAbsent(name, () => <int, double>{});
                perMonth[i] = (perMonth[i] ?? 0.0) + amount;
              }
            }
          }
        }
      }();

      final Future<void> loadBillHistFuture = () async {
        try {
          final Response<InsightGroup> resp = await api.v1InsightExpenseBillGet(
            start: apiDate.format(horizonStart),
            end: apiDate.format(horizonEnd),
          );
          for (final InsightGroupEntry entry
              in resp.body ?? <InsightGroupEntry>[]) {
            if (entry.currencyId != null && entry.currencyId != currency.id) {
              continue;
            }
            final String id = (entry.id ?? '').trim();
            if (id.isEmpty) continue;
            final double amt = (entry.differenceFloat ?? 0.0).abs();
            if (amt > 0) {
              billHistSpent[id] = (billHistSpent[id] ?? 0.0) + amt;
            }
          }
        } catch (_) {}
      }();

      final Future<List<BillRead>> loadBillsFuture = _bills.isNotEmpty
          ? Future<List<BillRead>>.value(_bills)
          : fetchBillsForMonth(
              api,
              month: widget.selectedMonth,
              currencyId: currency.id,
            ).catchError((_) => <BillRead>[]);

      final Future<Map<String, String>> loadExistingBudgetsFuture = () async {
        final Map<String, String> map = <String, String>{};
        try {
          int page = 1;
          while (true) {
            final Response<BudgetArray> resp = await api.v1BudgetsGet(
              limit: 100,
              page: page,
            );
            final List<BudgetRead> list = resp.body?.data ?? <BudgetRead>[];
            for (final BudgetRead b in list) {
              final String norm = normalizeBudgetKey(b.attributes.name);
              if (norm.isNotEmpty) {
                map[norm] = b.attributes.name.trim();
              }
            }
            final int totalPages = resp.body?.meta.pagination?.totalPages ?? 1;
            if (page >= totalPages || list.isEmpty) break;
            page++;
          }
        } catch (_) {}
        return map;
      }();

      final List<dynamic> results =
          await Future.wait<dynamic>(<Future<dynamic>>[
            loadCategoriesFuture,
            loadBillHistFuture,
            loadBillsFuture,
            loadExistingBudgetsFuture,
          ]);

      final List<BillRead> fetchedBills = results[2] as List<BillRead>;
      final Map<String, String> existingBudgetMap =
          results[3] as Map<String, String>;

      Map<String, BillTargetLink> links = _billLinks;
      if (links.isEmpty && fetchedBills.isNotEmpty) {
        links = await fetchBillTargetLinks(api, fetchedBills);
      }

      if (!mounted) return;
      _categorySums = categorySums;
      _categoryMonthlySpends = categoryByMonthIndex.map(
        (String k, Map<int, double> v) =>
            MapEntry<String, List<double>>(k, v.values.toList()),
      );
      _billHistoricalSpent = billHistSpent;
      _bills = fetchedBills;
      _billLinks = links;
      _existingBudgetDisplayByNorm = existingBudgetMap;

      setState(() {
        _rebuildItemsFromState();
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al calcular histórico: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }

  Future<void> _applyBudgets() async {
    final List<_AutoBudgetRowItem> selected = _items
        .where((_AutoBudgetRowItem i) => i.isSelected)
        .toList();
    if (selected.isEmpty) {
      return;
    }

    setState(() {
      _isApplying = true;
      _applyingStatus = 'Preparando presupuestos...';
    });

    final FireflyService ff = context.read<FireflyService>();
    final FireflyIii api = ff.api;
    final CurrencyRead currency = ff.defaultCurrency;

    final DateTime startOfMonth = DateTime(
      widget.selectedMonth.year,
      widget.selectedMonth.month,
      1,
    );
    final DateTime endOfMonth = DateTime(
      widget.selectedMonth.year,
      widget.selectedMonth.month + 1,
      0,
    );
    final String startStr = DateFormat(
      'yyyy-MM-dd',
      'en_US',
    ).format(startOfMonth);
    final String endStr = DateFormat('yyyy-MM-dd', 'en_US').format(endOfMonth);

    try {
      // 1. Obtener presupuestos existentes (con paginacion)
      setState(
        () => _applyingStatus = 'Consultando presupuestos existentes...',
      );
      final Map<String, BudgetRead> existingBudgets = <String, BudgetRead>{};
      int bPage = 1;
      while (true) {
        final Response<BudgetArray> budgetsResp = await api.v1BudgetsGet(
          limit: 100,
          page: bPage,
        );
        for (final BudgetRead b in budgetsResp.body?.data ?? <BudgetRead>[]) {
          existingBudgets[b.attributes.name.trim().toLowerCase()] = b;
        }
        final int totalPages =
            budgetsResp.body?.meta.pagination?.totalPages ?? 1;
        if (bPage >= totalPages || (budgetsResp.body?.data.isEmpty ?? true)) {
          break;
        }
        bPage++;
      }

      // 2. Obtener grupo de reglas si se activaron reglas o asignacion retroactiva
      String ruleGroupId = '1';
      final Map<String, RuleRead> existingCategoryRules = <String, RuleRead>{};
      if (_createRules || _retroApplyThisMonth) {
        setState(() => _applyingStatus = 'Consultando reglas en Firefly...');
        try {
          final Response<RuleGroupArray> groupsResp = await api
              .v1RuleGroupsGet();
          if (groupsResp.body != null && groupsResp.body!.data.isNotEmpty) {
            ruleGroupId = groupsResp.body!.data.first.id;
          }
          int rPage = 1;
          while (true) {
            final Response<RuleArray> rulesResp = await api.v1RulesGet(
              page: rPage,
            );
            for (final RuleRead r in rulesResp.body?.data ?? <RuleRead>[]) {
              for (final RuleTrigger t in r.attributes.triggers) {
                if (t.type == RuleTriggerKeyword.categoryIs &&
                    t.value.isNotEmpty) {
                  existingCategoryRules[t.value.trim().toLowerCase()] = r;
                }
              }
            }
            final int totalPages =
                rulesResp.body?.meta.pagination?.totalPages ?? 1;
            if (rPage >= totalPages || (rulesResp.body?.data.isEmpty ?? true)) {
              break;
            }
            rPage++;
          }
        } catch (_) {}
      }

      // 3. Crear o actualizar presupuestos y límites
      int appliedCount = 0;
      for (final _AutoBudgetRowItem item in selected) {
        setState(
          () => _applyingStatus =
              'Configurando presupuesto (${appliedCount + 1}/${selected.length}): ${item.name}',
        );

        final double amount =
            double.tryParse(item.controller.text.replaceAll(',', '.')) ??
            item.suggestion.suggestedLimit;
        final String normName = item.name.trim().toLowerCase();

        String budgetId;
        if (existingBudgets.containsKey(normName)) {
          final BudgetRead existing = existingBudgets[normName]!;
          budgetId = existing.id;
          await api.v1BudgetsIdPut(
            id: budgetId,
            body: BudgetUpdate(
              name: existing.attributes.name,
              autoBudgetType: AutoBudgetType.reset,
              autoBudgetPeriod: AutoBudgetPeriod.monthly,
              autoBudgetAmount: amount.toStringAsFixed(2),
              autoBudgetCurrencyId: currency.id,
            ),
          );
        } else {
          final Response<BudgetSingle> createResp = await api.v1BudgetsPost(
            body: BudgetStore(
              name: item.name,
              autoBudgetType: AutoBudgetType.reset,
              autoBudgetPeriod: AutoBudgetPeriod.monthly,
              autoBudgetAmount: amount.toStringAsFixed(2),
              autoBudgetCurrencyId: currency.id,
            ),
          );
          budgetId = createResp.body!.data.id;
        }

        // Crear o actualizar límite del mes seleccionado
        final Response<BudgetLimitArray> limitsResp = await api
            .v1BudgetsIdLimitsGet(id: budgetId, start: startStr, end: endStr);

        if (limitsResp.body?.data.isNotEmpty ?? false) {
          final BudgetLimitRead currentLimit = limitsResp.body!.data.first;
          await api.v1BudgetsIdLimitsLimitIdPut(
            id: budgetId,
            limitId: currentLimit.id,
            body: BudgetLimitUpdate(
              start: startOfMonth,
              end: endOfMonth,
              amount: amount.toStringAsFixed(2),
              currencyId: currency.id,
            ),
          );
        } else {
          await api.v1BudgetsIdLimitsPost(
            id: budgetId,
            body: BudgetLimitStore(
              start: startOfMonth,
              end: endOfMonth,
              amount: amount.toStringAsFixed(2),
              currencyId: currency.id,
            ),
          );
        }

        // Crear regla en Firefly III si no existe y esta habilitado
        String? ruleId;
        if (existingCategoryRules.containsKey(normName)) {
          ruleId = existingCategoryRules[normName]!.id;
        } else if (_createRules || _retroApplyThisMonth) {
          try {
            final Response<RuleSingle> newRuleResp = await api.v1RulesPost(
              body: RuleStore(
                title: 'Presupuesto: ${item.name}',
                ruleGroupId: ruleGroupId,
                trigger: RuleTriggerType.storeJournal,
                strict: false,
                active: true,
                triggers: <RuleTriggerStore>[
                  RuleTriggerStore(
                    type: RuleTriggerKeyword.categoryIs,
                    value: item.name,
                  ),
                ],
                actions: <RuleActionStore>[
                  RuleActionStore(
                    type: RuleActionKeyword.setBudget,
                    value: item.name,
                  ),
                ],
              ),
            );
            ruleId = newRuleResp.body?.data.id;
            if (ruleId != null && newRuleResp.body?.data != null) {
              existingCategoryRules[normName] = newRuleResp.body!.data;
            }
          } catch (e) {
            log.warning('Error creando regla para ${item.name}: $e');
          }
        }

        // Disparar regla sobre los movimientos del mes actual si está marcado
        if (_retroApplyThisMonth && ruleId != null) {
          try {
            final Response<dynamic> triggerResp = await api
                .v1RulesIdTriggerPost(id: ruleId, start: startStr, end: endStr);
            if (!triggerResp.isSuccessful) {
              log.warning(
                'Trigger regla $ruleId fallo: ${triggerResp.statusCode} ${triggerResp.error}',
              );
            }
          } catch (e) {
            log.warning('Error disparando regla $ruleId: $e');
          }
        }

        appliedCount++;
      }

      if (mounted) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$appliedCount presupuestos generados y actualizados con éxito.',
            ),
            backgroundColor: Theme.of(context).colorScheme.primary,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isApplying = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al aplicar presupuestos: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }

  String _buildRowSubtitle(
    BuildContext context,
    AutoBudgetSuggestion s,
    CurrencyRead currency,
  ) {
    final String freqSuffix = s.monthsHorizon > 0 && s.activeMonths > 0
        ? ' · ${s.activeMonths}/${s.monthsHorizon} m'
        : '';
    if (_strategy == BillBudgetStrategy.historicalOnly) {
      return 'Media: ${currency.fmt(s.historicalCategoryAvg, decimalDigits: 0, context: context)}/mes$freqSuffix';
    }
    final String billsLabel = _strategy == BillBudgetStrategy.monthlyProrated
        ? 'Facturas'
        : 'Facturas mes';
    if (s.billsComponent > 0 && s.variableMonthlyAvg >= 1.0) {
      return 'Var. ${currency.fmt(s.variableMonthlyAvg, decimalDigits: 0, context: context)} + $billsLabel ${currency.fmt(s.billsComponent, decimalDigits: 0, context: context)}';
    }
    if (s.billsComponent > 0) {
      return '$billsLabel: ${currency.fmt(s.billsComponent, context: context)}/mes';
    }
    return 'Variable: ${currency.fmt(s.variableMonthlyAvg, decimalDigits: 0, context: context)}/mes$freqSuffix';
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final CurrencyRead currency = context
        .read<FireflyService>()
        .defaultCurrency;
    final List<_AutoBudgetRowItem> selectedItems = _items
        .where((_AutoBudgetRowItem i) => i.isSelected)
        .toList();
    final int selectedCount = selectedItems.length;
    final double selectedTotal = selectedItems.fold<double>(
      0.0,
      (double sum, _AutoBudgetRowItem item) =>
          sum +
          (double.tryParse(item.controller.text.replaceAll(',', '.')) ??
              item.suggestion.suggestedLimit),
    );
    final int activeBillsCount = _bills
        .where((BillRead b) => b.attributes.active ?? true)
        .length;

    final String strategyHint = switch (_strategy) {
      BillBudgetStrategy.monthlyProrated =>
        'Gasto variable + facturas prorrateadas ($activeBillsCount activas, incluye anuales)',
      BillBudgetStrategy.exactMonth =>
        'Gasto variable + facturas esperadas en ${DateFormat('MMMM', 'es_ES').format(widget.selectedMonth)}',
      BillBudgetStrategy.historicalOnly =>
        'Solo media histórica por categoría (sin ajustar facturas)',
    };

    return Container(
      height: MediaQuery.of(context).size.height * 0.90,
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: <Widget>[
          // Drag handle
          Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.only(top: 12, bottom: 8),
            decoration: BoxDecoration(
              color: cs.onSurfaceVariant.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.auto_awesome,
                  color: FtColors.coralOf(context),
                  size: 26,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Generar presupuestos',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        strategyHint,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: _isApplying ? null : () => Navigator.pop(context),
                ),
              ],
            ),
          ),

          // Estrategia de facturas (Bills)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<BillBudgetStrategy>(
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                segments: const <ButtonSegment<BillBudgetStrategy>>[
                  ButtonSegment<BillBudgetStrategy>(
                    value: BillBudgetStrategy.monthlyProrated,
                    label: Text('Mensualizado'),
                  ),
                  ButtonSegment<BillBudgetStrategy>(
                    value: BillBudgetStrategy.exactMonth,
                    label: Text('Este mes'),
                  ),
                  ButtonSegment<BillBudgetStrategy>(
                    value: BillBudgetStrategy.historicalOnly,
                    label: Text('Histórico'),
                  ),
                ],
                selected: <BillBudgetStrategy>{_strategy},
                onSelectionChanged: _isApplying
                    ? null
                    : (Set<BillBudgetStrategy> sel) {
                        if (sel.first != _strategy) {
                          setState(() {
                            _strategy = sel.first;
                            if (!_isLoading) {
                              _rebuildItemsFromState();
                            }
                          });
                        }
                      },
              ),
            ),
          ),

          // Period toggle chips
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
            child: Row(
              children: <Widget>[
                const Text(
                  'Histórico:',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(width: 10),
                for (final int months in const <int>[3, 6, 12]) ...<Widget>[
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text('$months meses'),
                    selected: _monthsHorizon == months,
                    selectedColor: cs.primaryContainer,
                    onSelected: _isApplying
                        ? null
                        : (bool sel) {
                            if (sel && _monthsHorizon != months) {
                              setState(() => _monthsHorizon = months);
                              _calculateHistoricalBudgets();
                            }
                          },
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),

          // Option switches
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              children: <Widget>[
                SwitchListTile.adaptive(
                  dense: true,
                  visualDensity: const VisualDensity(vertical: -3),
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: FtColors.coralOf(context),
                  title: const Text(
                    'Solo gastos recurrentes',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    _hiddenSporadicCount > 0
                        ? '≥${minRecurringMonthsForHorizon(_monthsHorizon)}/$_monthsHorizon meses o con factura ($_hiddenSporadicCount ${_hiddenSporadicCount == 1 ? 'puntual' : 'puntuales'} ${_onlyRecurring ? 'ocultas' : 'visibles'})'
                        : 'Requiere actividad en ≥${minRecurringMonthsForHorizon(_monthsHorizon)} de $_monthsHorizon meses o factura activa',
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: _onlyRecurring,
                  onChanged: _isApplying
                      ? null
                      : (bool val) => setState(() {
                          _onlyRecurring = val;
                          if (!_isLoading) {
                            _rebuildItemsFromState();
                          }
                        }),
                ),
                SwitchListTile.adaptive(
                  dense: true,
                  visualDensity: const VisualDensity(vertical: -3),
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: FtColors.coralOf(context),
                  title: const Text(
                    'Crear reglas automáticas',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    'Asigna futuros gastos de cada categoría a su presupuesto',
                    style: TextStyle(fontSize: 11),
                  ),
                  value: _createRules,
                  onChanged: _isApplying
                      ? null
                      : (bool val) => setState(() => _createRules = val),
                ),
                SwitchListTile.adaptive(
                  dense: true,
                  visualDensity: const VisualDensity(vertical: -3),
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: FtColors.coralOf(context),
                  title: const Text(
                    'Aplicar al mes seleccionado',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    'Reasigna los movimientos ya existentes en este mes',
                    style: TextStyle(fontSize: 11),
                  ),
                  value: _retroApplyThisMonth,
                  onChanged: _isApplying
                      ? null
                      : (bool val) =>
                            setState(() => _retroApplyThisMonth = val),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // Lista de presupuestos sugeridos
          Expanded(
            child: _isLoading
                ? const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        CircularProgressIndicator.adaptive(),
                        SizedBox(height: 16),
                        Text('Analizando histórico y facturas...'),
                      ],
                    ),
                  )
                : _items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'No se encontraron gastos ni facturas en los últimos $_monthsHorizon meses para generar presupuestos.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    itemCount: _items.length,
                    separatorBuilder: (_, _) => const Divider(height: 8),
                    itemBuilder: (BuildContext ctx, int index) {
                      final _AutoBudgetRowItem item = _items[index];
                      final AutoBudgetSuggestion s = item.suggestion;
                      final IconData icon = CategoryIcon.forName(item.name);
                      final Color catColor = FtColors.categoryColor(
                        item.name,
                        context: context,
                      );

                      return Row(
                        children: <Widget>[
                          Checkbox.adaptive(
                            value: item.isSelected,
                            activeColor: FtColors.coralOf(context),
                            onChanged: _isApplying
                                ? null
                                : (bool? val) {
                                    setState(() {
                                      item.isSelected = val ?? false;
                                    });
                                  },
                          ),
                          CategoryIconWidget(
                            icon: icon,
                            color: catColor,
                            size: 20,
                            padding: 8,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    Flexible(
                                      child: Text(
                                        item.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                    if (s.hasBills &&
                                        _strategy !=
                                            BillBudgetStrategy
                                                .historicalOnly) ...<Widget>[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: FtColors.primaryOf(
                                            context,
                                          ).withValues(alpha: 0.14),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Icon(
                                              Icons.event_repeat_rounded,
                                              size: 11,
                                              color: FtColors.primaryOf(
                                                context,
                                              ),
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              '${s.linkedBills.length}',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: FtColors.primaryOf(
                                                  context,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ] else if (!s.isRecurring) ...<Widget>[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: cs.surfaceContainerHighest,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: Text(
                                          'Puntual',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                Text(
                                  _buildRowSubtitle(context, s, currency),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: cs.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 92,
                            child: TextFormField(
                              controller: item.controller,
                              enabled: item.isSelected && !_isApplying,
                              textAlign: TextAlign.right,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                isDense: true,
                                suffixText: ' ${currency.attributes.symbol}',
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 8,
                                ),
                                border: const OutlineInputBorder(),
                              ),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),

          // Bottom action footer
          Container(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            decoration: BoxDecoration(
              color: cs.surface,
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 10,
                  offset: const Offset(0, -5),
                ),
              ],
            ),
            child: Row(
              children: <Widget>[
                if (_isApplying)
                  Expanded(
                    child: Row(
                      children: <Widget>[
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator.adaptive(
                            strokeWidth: 2,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _applyingStatus,
                            style: const TextStyle(fontSize: 12),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  )
                else ...<Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '$selectedCount seleccionados',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          'Total: ${currency.fmt(selectedTotal, decimalDigits: 0, context: context)}/mes',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: FtColors.coralOf(context),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    onPressed: selectedCount > 0 ? _applyBudgets : null,
                    child: const Text(
                      'Aplicar',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
