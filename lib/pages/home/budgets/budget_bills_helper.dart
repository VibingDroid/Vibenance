import 'dart:math' as math;

import 'package:chopper/chopper.dart' show Response;
import 'package:intl/intl.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/offline_cache.dart';
import 'package:vibenance/pages/bills/bill_helpers.dart';

const String kBillBudgetLinksCacheKey = 'bill_budget_links_v1';

/// Estrategia para incorporar facturas recurrentes (Bills) al cálculo de presupuestos.
enum BillBudgetStrategy {
  /// Prorratea facturas anuales/trimestrales/semestrales a su cuota mensual equivalente.
  monthlyProrated,

  /// Suma únicamente las facturas esperadas o pagadas en el mes seleccionado.
  exactMonth,

  /// Comportamiento clásico basado solo en la media histórica de categorías.
  historicalOnly,
}

/// Vínculo inferido de una factura con presupuesto y categoría a partir de su
/// movimiento más reciente en Firefly III.
class BillTargetLink {
  const BillTargetLink({this.budgetName, this.categoryName});

  final String? budgetName;
  final String? categoryName;

  bool get isEmpty =>
      (budgetName == null || budgetName!.trim().isEmpty) &&
      (categoryName == null || categoryName!.trim().isEmpty);

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (budgetName != null && budgetName!.trim().isNotEmpty)
      'budgetName': budgetName!.trim(),
    if (categoryName != null && categoryName!.trim().isNotEmpty)
      'categoryName': categoryName!.trim(),
  };

  static BillTargetLink? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final String? b = raw['budgetName']?.toString().trim();
    final String? c = raw['categoryName']?.toString().trim();
    final BillTargetLink link = BillTargetLink(
      budgetName: (b != null && b.isNotEmpty) ? b : null,
      categoryName: (c != null && c.isNotEmpty) ? c : null,
    );
    return link.isEmpty ? null : link;
  }
}

/// Resumen de facturas activas asociadas a un presupuesto concreto en un mes.
class BudgetBillsSummary {
  const BudgetBillsSummary({
    required this.bills,
    required this.pendingBills,
    required this.paidBills,
    required this.pendingAmount,
    required this.paidAmount,
    required this.monthlyEquivTotal,
  });

  static const BudgetBillsSummary empty = BudgetBillsSummary(
    bills: <BillRead>[],
    pendingBills: <BillRead>[],
    paidBills: <BillRead>[],
    pendingAmount: 0.0,
    paidAmount: 0.0,
    monthlyEquivTotal: 0.0,
  );

  final List<BillRead> bills;
  final List<BillRead> pendingBills;
  final List<BillRead> paidBills;
  final double pendingAmount;
  final double paidAmount;
  final double monthlyEquivTotal;

  double get periodExpectedTotal => paidAmount + pendingAmount;
  bool get isEmpty => bills.isEmpty;
  bool get hasPending => pendingBills.isNotEmpty && pendingAmount > 0;
}

/// Gasto mínimo en un mes para contarlo como mes con actividad significativa
/// (evita que micro-cargos de 1-2 € hagan pasar una categoría puntual por recurrente).
const double kMinSignificantMonthSpend = 5.0;

/// Media mensual mínima exigida cuando la categoría no aparece en todos los meses
/// del horizonte (p. ej. 2 de 3 meses con cargos residuales pequeños de un viaje).
const double kMinPartialRecurrenceAvg = 15.0;

/// Número mínimo de meses con gasto significativo para considerar recurrente
/// una categoría en un horizonte de [monthsHorizon] meses (mayoría estricta:
/// 2/3, 4/6, 7/12).
int minRecurringMonthsForHorizon(int monthsHorizon) {
  final int safe = monthsHorizon > 0 ? monthsHorizon : 1;
  if (safe == 1) return 1;
  return (safe ~/ 2) + 1;
}

/// Determina si una categoría con importes mensuales [monthlySpends] se considera
/// recurrente dentro de un horizonte de [monthsHorizon] meses.
bool isHistoricalCategoryRecurring({
  required List<double> monthlySpends,
  required int monthsHorizon,
  required double monthlyAvg,
}) {
  final int safeMonths = monthsHorizon > 0 ? monthsHorizon : 1;
  final int significantMonths = monthlySpends
      .where((double v) => v >= kMinSignificantMonthSpend)
      .length;
  final int minMonths = minRecurringMonthsForHorizon(safeMonths);
  if (significantMonths < minMonths) return false;
  if (significantMonths < safeMonths && monthlyAvg < kMinPartialRecurrenceAvg) {
    return false;
  }
  return true;
}

/// Propuesta de presupuesto calculada combinando gasto variable histórico + facturas.
class AutoBudgetSuggestion {
  const AutoBudgetSuggestion({
    required this.name,
    required this.historicalCategoryAvg,
    required this.variableMonthlyAvg,
    required this.billsComponent,
    required this.linkedBills,
    required this.suggestedLimit,
    this.activeMonths = 0,
    this.significantMonths = 0,
    this.monthsHorizon = 0,
    this.isRecurring = true,
  });

  final String name;
  final double historicalCategoryAvg;
  final double variableMonthlyAvg;
  final double billsComponent;
  final List<BillRead> linkedBills;
  final double suggestedLimit;
  final int activeMonths;
  final int significantMonths;
  final int monthsHorizon;
  final bool isRecurring;

  bool get hasBills => linkedBills.isNotEmpty;
}

String normalizeBudgetKey(String value) => value.trim().toLowerCase();

/// Formatea un importe para campo de texto (sin decimales si es entero exacto).
String formatBudgetInputAmount(double amount) {
  final double rounded = (amount * 100).roundToDouble() / 100;
  if ((rounded - rounded.roundToDouble()).abs() < 0.005) {
    return rounded.round().toString();
  }
  return rounded.toStringAsFixed(2);
}

/// Importe esperado o ya pagado de una factura en el período cargado.
double billExpectedAmountInPeriod(BillRead bill, {DateTime? now}) {
  if (!(bill.attributes.active ?? true)) return 0.0;
  final BillPeriodStatus status = billPeriodStatus(bill, now: now);
  return switch (status) {
    BillPeriodStatus.paid => billPaidAmountInPeriod(bill),
    BillPeriodStatus.dueSoon ||
    BillPeriodStatus.expected => billAverageAmount(bill),
    BillPeriodStatus.notExpected || BillPeriodStatus.inactive => 0.0,
  };
}

/// Resuelve a qué presupuesto existente (clave normalizada) corresponde [bill].
/// Prioridad: presupuesto del último movimiento > categoría del último movimiento
/// > grupo de la factura > nombre de la factura.
String? resolveBillBudgetKey(
  BillRead bill, {
  BillTargetLink? link,
  required Set<String> knownBudgetKeys,
}) {
  final List<String?> candidates = <String?>[
    link?.budgetName,
    link?.categoryName,
    bill.attributes.objectGroupTitle,
    bill.attributes.name,
  ];
  for (final String? raw in candidates) {
    if (raw == null) continue;
    final String norm = normalizeBudgetKey(raw);
    if (norm.isNotEmpty && knownBudgetKeys.contains(norm)) {
      return norm;
    }
  }
  return null;
}

/// Resuelve el nombre de bucket (presupuesto/categoría) más apropiado para una
/// factura en el asistente de auto-presupuestos.
String resolveBillBucketDisplayName(
  BillRead bill, {
  BillTargetLink? link,
  Map<String, String> canonicalDisplayByNorm = const <String, String>{},
}) {
  final List<String?> candidates = <String?>[
    link?.budgetName,
    link?.categoryName,
    bill.attributes.objectGroupTitle,
    bill.attributes.name,
  ];
  for (final String? raw in candidates) {
    if (raw == null) continue;
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    final String norm = normalizeBudgetKey(trimmed);
    return canonicalDisplayByNorm[norm] ?? trimmed;
  }
  return 'Facturas';
}

/// Construye el resumen de facturas para cada presupuesto en [budgets].
Map<String, BudgetBillsSummary> computeBudgetBillsMap({
  required List<BudgetRead> budgets,
  required List<BillRead> bills,
  required Map<String, BillTargetLink> linksByBillId,
  DateTime? now,
}) {
  final Map<String, String> budgetIdByNorm = <String, String>{};
  for (final BudgetRead b in budgets) {
    final String norm = normalizeBudgetKey(b.attributes.name);
    if (norm.isNotEmpty) {
      budgetIdByNorm[norm] = b.id;
    }
  }
  if (budgetIdByNorm.isEmpty) return <String, BudgetBillsSummary>{};

  final Set<String> knownKeys = budgetIdByNorm.keys.toSet();
  final Map<String, List<BillRead>> billsByBudgetId =
      <String, List<BillRead>>{};

  for (final BillRead bill in bills) {
    if (!(bill.attributes.active ?? true)) continue;
    final String? normKey = resolveBillBudgetKey(
      bill,
      link: linksByBillId[bill.id],
      knownBudgetKeys: knownKeys,
    );
    if (normKey == null) continue;
    final String? budgetId = budgetIdByNorm[normKey];
    if (budgetId == null) continue;
    billsByBudgetId.putIfAbsent(budgetId, () => <BillRead>[]).add(bill);
  }

  return billsByBudgetId.map(
    (String budgetId, List<BillRead> list) =>
        MapEntry<String, BudgetBillsSummary>(
          budgetId,
          _summarizeBills(list, now: now),
        ),
  );
}

/// Resume las facturas activas que coinciden con un nombre de presupuesto dado
/// (útil al crear/editar un presupuesto antes de guardarlo).
BudgetBillsSummary computeSingleBudgetBillsSummary({
  required String budgetName,
  required List<BillRead> bills,
  required Map<String, BillTargetLink> linksByBillId,
  DateTime? now,
}) {
  final String targetNorm = normalizeBudgetKey(budgetName);
  if (targetNorm.isEmpty) return BudgetBillsSummary.empty;
  final Set<String> known = <String>{targetNorm};
  final List<BillRead> matched = <BillRead>[];
  for (final BillRead bill in bills) {
    if (!(bill.attributes.active ?? true)) continue;
    final String? resolved = resolveBillBudgetKey(
      bill,
      link: linksByBillId[bill.id],
      knownBudgetKeys: known,
    );
    if (resolved == targetNorm) {
      matched.add(bill);
    }
  }
  return _summarizeBills(matched, now: now);
}

BudgetBillsSummary _summarizeBills(List<BillRead> bills, {DateTime? now}) {
  if (bills.isEmpty) return BudgetBillsSummary.empty;
  final List<BillRead> pending = <BillRead>[];
  final List<BillRead> paid = <BillRead>[];
  double pendingAmount = 0.0;
  double paidAmount = 0.0;
  double monthlyEquivTotal = 0.0;

  for (final BillRead b in bills) {
    monthlyEquivTotal += billMonthlyEquivalent(b);
    final BillPeriodStatus status = billPeriodStatus(b, now: now);
    if (status == BillPeriodStatus.paid) {
      paid.add(b);
      paidAmount += billPaidAmountInPeriod(b);
    } else if (status == BillPeriodStatus.dueSoon ||
        status == BillPeriodStatus.expected) {
      pending.add(b);
      pendingAmount += billAverageAmount(b);
    }
  }

  return BudgetBillsSummary(
    bills: bills,
    pendingBills: pending,
    paidBills: paid,
    pendingAmount: pendingAmount,
    paidAmount: paidAmount,
    monthlyEquivTotal: monthlyEquivTotal,
  );
}

/// Calcula sugerencias de presupuesto combinando histórico por categoría y facturas
/// activas sin duplicar el importe histórico ya cubierto por esas facturas.
List<AutoBudgetSuggestion> computeAutoBudgetSuggestions({
  required Map<String, double> categorySums,
  required int monthsHorizon,
  required List<BillRead> bills,
  required Map<String, BillTargetLink> linksByBillId,
  required Map<String, double> billHistoricalSpent,
  required BillBudgetStrategy strategy,
  Map<String, String> existingBudgetDisplayByNorm = const <String, String>{},
  Map<String, List<double>> categoryMonthlySpends =
      const <String, List<double>>{},
  bool onlyRecurring = false,
  DateTime? now,
}) {
  final int safeMonths = monthsHorizon > 0 ? monthsHorizon : 1;

  // Mapa canónico de nombres visibles (presupuestos existentes > categorías históricas)
  final Map<String, String> displayByNorm = <String, String>{};
  for (final String catName in categorySums.keys) {
    final String norm = normalizeBudgetKey(catName);
    if (norm.isNotEmpty) {
      displayByNorm[norm] = catName.trim();
    }
  }
  for (final MapEntry<String, String> e
      in existingBudgetDisplayByNorm.entries) {
    displayByNorm[e.key] = e.value;
  }

  // Normalizar sumas históricas y desglose mensual por bucket
  final Map<String, double> histSumByNorm = <String, double>{};
  for (final MapEntry<String, double> e in categorySums.entries) {
    final String norm = normalizeBudgetKey(e.key);
    if (norm.isEmpty) continue;
    histSumByNorm[norm] = (histSumByNorm[norm] ?? 0.0) + e.value;
  }
  final Map<String, List<double>> monthlySpendsByNorm =
      <String, List<double>>{};
  for (final MapEntry<String, List<double>> e
      in categoryMonthlySpends.entries) {
    final String norm = normalizeBudgetKey(e.key);
    if (norm.isEmpty) continue;
    monthlySpendsByNorm
        .putIfAbsent(norm, () => <double>[])
        .addAll(e.value.where((double v) => v > 0));
  }
  final bool hasMonthlyData = monthlySpendsByNorm.isNotEmpty;

  // Agrupar facturas activas por bucket y descontar su gasto histórico
  // de la categoría real en la que Firefly lo contabilizó (evita doble cómputo
  // si una factura apunta a un presupuesto distinto al nombre de su categoría).
  final Map<String, List<BillRead>> billsByNorm = <String, List<BillRead>>{};
  final Map<String, double> billHistByNorm = <String, double>{};

  for (final BillRead bill in bills) {
    if (!(bill.attributes.active ?? true)) continue;
    final BillTargetLink? link = linksByBillId[bill.id];
    final String display = resolveBillBucketDisplayName(
      bill,
      link: link,
      canonicalDisplayByNorm: displayByNorm,
    );
    final String norm = normalizeBudgetKey(display);
    if (norm.isEmpty) continue;
    displayByNorm.putIfAbsent(norm, () => display);
    billsByNorm.putIfAbsent(norm, () => <BillRead>[]).add(bill);
    final double histSpent = billHistoricalSpent[bill.id] ?? 0.0;
    if (histSpent > 0) {
      final String catNorm = normalizeBudgetKey(link?.categoryName ?? '');
      final String deductNorm = catNorm.isNotEmpty ? catNorm : norm;
      billHistByNorm[deductNorm] =
          (billHistByNorm[deductNorm] ?? 0.0) + histSpent;
    }
  }

  final Set<String> allNorms = <String>{
    ...histSumByNorm.keys,
    if (strategy != BillBudgetStrategy.historicalOnly) ...billsByNorm.keys,
  };

  final List<AutoBudgetSuggestion> suggestions = <AutoBudgetSuggestion>[];

  for (final String norm in allNorms) {
    final String displayName = displayByNorm[norm] ?? norm;
    final double rawHistTotal = histSumByNorm[norm] ?? 0.0;
    final double rawHistAvg = rawHistTotal / safeMonths;
    final List<BillRead> bucketBills = billsByNorm[norm] ?? const <BillRead>[];
    final List<double> monthlySpends =
        monthlySpendsByNorm[norm] ?? const <double>[];
    final int activeMonths = monthlySpends.length;
    final int significantMonths = monthlySpends
        .where((double v) => v >= kMinSignificantMonthSpend)
        .length;

    if (strategy == BillBudgetStrategy.historicalOnly) {
      if (rawHistAvg < 5.0) continue;
      final bool recurring =
          !hasMonthlyData ||
          isHistoricalCategoryRecurring(
            monthlySpends: monthlySpends,
            monthsHorizon: safeMonths,
            monthlyAvg: rawHistAvg,
          );
      if (onlyRecurring && !recurring) continue;
      final double suggested = _roundVariableLimit(rawHistAvg);
      suggestions.add(
        AutoBudgetSuggestion(
          name: displayName,
          historicalCategoryAvg: rawHistAvg,
          variableMonthlyAvg: rawHistAvg,
          billsComponent: 0.0,
          linkedBills: bucketBills,
          suggestedLimit: suggested,
          activeMonths: activeMonths,
          significantMonths: significantMonths,
          monthsHorizon: safeMonths,
          isRecurring: recurring,
        ),
      );
      continue;
    }

    final double billHistTotal = billHistByNorm[norm] ?? 0.0;
    final double variableMonthlyAvg =
        math.max(0.0, rawHistTotal - billHistTotal) / safeMonths;

    double billsComponent = 0.0;
    for (final BillRead b in bucketBills) {
      if (strategy == BillBudgetStrategy.monthlyProrated) {
        billsComponent += billMonthlyEquivalent(b);
      } else {
        billsComponent += billExpectedAmountInPeriod(b, now: now);
      }
    }

    final double combined = variableMonthlyAvg + billsComponent;
    if (combined < 5.0 && bucketBills.isEmpty) continue;
    if (combined <= 0.0) continue;

    final bool recurring =
        bucketBills.isNotEmpty ||
        !hasMonthlyData ||
        isHistoricalCategoryRecurring(
          monthlySpends: monthlySpends,
          monthsHorizon: safeMonths,
          monthlyAvg: variableMonthlyAvg,
        );
    if (onlyRecurring && !recurring) continue;

    double suggested;
    if (variableMonthlyAvg < 1.0 && billsComponent > 0.0) {
      // Presupuesto dominado por facturas: cubrir siempre el importe sin quedarse corto
      suggested = math.max(1.0, billsComponent.ceilToDouble());
    } else {
      suggested = math.max(
        _roundVariableLimit(combined),
        billsComponent.ceilToDouble(),
      );
    }

    suggestions.add(
      AutoBudgetSuggestion(
        name: displayName,
        historicalCategoryAvg: rawHistAvg,
        variableMonthlyAvg: variableMonthlyAvg,
        billsComponent: billsComponent,
        linkedBills: bucketBills,
        suggestedLimit: suggested,
        activeMonths: activeMonths,
        significantMonths: significantMonths,
        monthsHorizon: safeMonths,
        isRecurring: recurring,
      ),
    );
  }

  suggestions.sort((AutoBudgetSuggestion a, AutoBudgetSuggestion b) {
    if (a.isRecurring != b.isRecurring) {
      return a.isRecurring ? -1 : 1;
    }
    final int bySuggested = b.suggestedLimit.compareTo(a.suggestedLimit);
    if (bySuggested != 0) return bySuggested;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });

  return suggestions;
}

double _roundVariableLimit(double value) {
  double suggested;
  if (value < 50) {
    suggested = ((value / 5).ceil() * 5).toDouble();
  } else {
    suggested = ((value / 10).ceil() * 10).toDouble();
  }
  if (suggested < 10) suggested = 10;
  return suggested;
}

/// Recupera de forma síncrona el mapa cacheado de `billId -> BillTargetLink`.
Map<String, BillTargetLink> readCachedBillTargetLinks() {
  final dynamic cached = OfflineCache.instance.getJsonSync(
    kBillBudgetLinksCacheKey,
  );
  if (cached is! Map) return <String, BillTargetLink>{};
  final Map<String, BillTargetLink> result = <String, BillTargetLink>{};
  for (final MapEntry<dynamic, dynamic> e in cached.entries) {
    final BillTargetLink? link = BillTargetLink.fromJson(e.value);
    if (link != null) {
      result[e.key.toString()] = link;
    }
  }
  return result;
}

/// Obtiene todas las facturas paginadas para el mes indicado.
Future<List<BillRead>> fetchBillsForMonth(
  FireflyIii api, {
  required DateTime month,
  String? currencyId,
}) async {
  final DateTime startOfMonth = DateTime(month.year, month.month, 1);
  final DateTime endOfMonth = DateTime(month.year, month.month + 1, 0);
  final String startStr = DateFormat(
    'yyyy-MM-dd',
    'en_US',
  ).format(startOfMonth);
  final String endStr = DateFormat('yyyy-MM-dd', 'en_US').format(endOfMonth);

  final List<BillRead> all = <BillRead>[];
  int page = 1;
  while (true) {
    final Response<BillArray> resp = await api.v1BillsGet(
      start: startStr,
      end: endStr,
      limit: 100,
      page: page,
    );
    final List<BillRead> data = resp.body?.data ?? <BillRead>[];
    for (final BillRead b in data) {
      if (currencyId != null &&
          b.attributes.currencyId != null &&
          b.attributes.currencyId != currencyId) {
        continue;
      }
      all.add(b);
    }
    final int totalPages = resp.body?.meta.pagination?.totalPages ?? 1;
    if (page >= totalPages || data.isEmpty) break;
    page++;
  }
  return all;
}

/// Resuelve presupuesto y categoría reales de cada factura activa consultando
/// su movimiento más reciente en lotes concurrentes y guarda en [OfflineCache].
Future<Map<String, BillTargetLink>> fetchBillTargetLinks(
  FireflyIii api,
  List<BillRead> bills, {
  int batchSize = 6,
}) async {
  final Map<String, BillTargetLink> result = readCachedBillTargetLinks();
  final List<BillRead> activeBills = bills
      .where((BillRead b) => b.attributes.active ?? true)
      .toList();

  for (int i = 0; i < activeBills.length; i += batchSize) {
    final int end = math.min(i + batchSize, activeBills.length);
    final List<BillRead> chunk = activeBills.sublist(i, end);
    await Future.wait(
      chunk.map((BillRead bill) async {
        try {
          final Response<TransactionArray> resp = await api
              .v1BillsIdTransactionsGet(id: bill.id, limit: 1, page: 1);
          final List<TransactionRead> txs =
              resp.body?.data ?? <TransactionRead>[];
          if (txs.isEmpty) return;
          final List<TransactionSplit> splits =
              txs.first.attributes.transactions;
          if (splits.isEmpty) return;
          final TransactionSplit target = splits.firstWhere(
            (TransactionSplit s) => s.billId == bill.id,
            orElse: () => splits.first,
          );
          final String? budgetName = target.budgetName?.trim();
          final String? categoryName = target.categoryName?.trim();
          final BillTargetLink link = BillTargetLink(
            budgetName: (budgetName != null && budgetName.isNotEmpty)
                ? budgetName
                : null,
            categoryName: (categoryName != null && categoryName.isNotEmpty)
                ? categoryName
                : null,
          );
          if (!link.isEmpty) {
            result[bill.id] = link;
          }
        } catch (_) {}
      }),
    );
  }

  try {
    final Map<String, dynamic> toStore = <String, dynamic>{};
    result.forEach((String k, BillTargetLink v) {
      toStore[k] = v.toJson();
    });
    await OfflineCache.instance.saveJson(kBillBudgetLinksCacheKey, toStore);
  } catch (_) {}

  return result;
}

/// Crea o actualiza un presupuesto y su límite mensual en Firefly III.
/// Devuelve `true` si creó un presupuesto nuevo, `false` si actualizó uno existente.
Future<bool> upsertBudgetWithMonthlyLimit({
  required FireflyIii api,
  required CurrencyRead currency,
  required DateTime selectedMonth,
  required String budgetName,
  required double amount,
  BudgetRead? existingBudget,
  bool autoRenew = true,
}) async {
  final String trimmedName = budgetName.trim();
  final DateTime startOfMonth = DateTime(
    selectedMonth.year,
    selectedMonth.month,
    1,
  );
  final DateTime endOfMonth = DateTime(
    selectedMonth.year,
    selectedMonth.month + 1,
    0,
  );
  final String startStr = DateFormat(
    'yyyy-MM-dd',
    'en_US',
  ).format(startOfMonth);
  final String endStr = DateFormat('yyyy-MM-dd', 'en_US').format(endOfMonth);

  BudgetRead? target = existingBudget;
  if (target == null) {
    final String targetNorm = normalizeBudgetKey(trimmedName);
    int page = 1;
    while (target == null) {
      final Response<BudgetArray> resp = await api.v1BudgetsGet(
        limit: 100,
        page: page,
      );
      final List<BudgetRead> list = resp.body?.data ?? <BudgetRead>[];
      for (final BudgetRead b in list) {
        if (normalizeBudgetKey(b.attributes.name) == targetNorm) {
          target = b;
          break;
        }
      }
      final int totalPages = resp.body?.meta.pagination?.totalPages ?? 1;
      if (page >= totalPages || list.isEmpty) break;
      page++;
    }
  }

  final bool createdNew = target == null;
  String budgetId;
  if (target != null) {
    budgetId = target.id;
    await api.v1BudgetsIdPut(
      id: budgetId,
      body: BudgetUpdate(
        name: target.attributes.name,
        autoBudgetType: autoRenew ? AutoBudgetType.reset : AutoBudgetType.none,
        autoBudgetPeriod: autoRenew ? AutoBudgetPeriod.monthly : null,
        autoBudgetAmount: autoRenew ? amount.toStringAsFixed(2) : null,
        autoBudgetCurrencyId: currency.id,
      ),
    );
  } else {
    final Response<BudgetSingle> created = await api.v1BudgetsPost(
      body: BudgetStore(
        name: trimmedName,
        autoBudgetType: autoRenew ? AutoBudgetType.reset : AutoBudgetType.none,
        autoBudgetPeriod: autoRenew ? AutoBudgetPeriod.monthly : null,
        autoBudgetAmount: autoRenew ? amount.toStringAsFixed(2) : null,
        autoBudgetCurrencyId: currency.id,
      ),
    );
    budgetId = created.body!.data.id;
  }

  final Response<BudgetLimitArray> limitsResp = await api.v1BudgetsIdLimitsGet(
    id: budgetId,
    start: startStr,
    end: endStr,
  );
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

  return createdNew;
}
