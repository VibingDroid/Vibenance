import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';

/// Métricas derivadas del pulso mensual mostradas en Inicio.
class MonthPulseMetrics {
  const MonthPulseMetrics({
    required this.netMonth,
    required this.savingsRatePct,
    required this.dayOfMonth,
    required this.daysInMonth,
    required this.dailySpendAvg,
    required this.projectedMonthExpense,
    required this.freeAvailable,
    required this.hasCommittedFunds,
    this.recurringPendingIncome = 0.0,
    this.recurringPendingExpense = 0.0,
    this.budgetLimitTotal = 0.0,
    this.budgetSpentTotal = 0.0,
    this.budgetRemainingExpense = 0.0,
    this.projectedRemainingExpense = 0.0,
    this.projectedMonthIncome = 0.0,
    this.projectedMonthExpenseWithForecast = 0.0,
    this.projectedEndOfMonthNet = 0.0,
    this.projectedEndOfMonthBalance = 0.0,
    this.hasRecurringForecast = false,
    this.hasBudgetForecast = false,
  });

  final double netMonth;
  final double? savingsRatePct;
  final int dayOfMonth;
  final int daysInMonth;
  final double dailySpendAvg;
  final double projectedMonthExpense;
  final double freeAvailable;
  final bool hasCommittedFunds;
  final double recurringPendingIncome;
  final double recurringPendingExpense;
  final double budgetLimitTotal;
  final double budgetSpentTotal;
  final double budgetRemainingExpense;
  final double projectedRemainingExpense;
  final double projectedMonthIncome;
  final double projectedMonthExpenseWithForecast;
  final double projectedEndOfMonthNet;
  final double projectedEndOfMonthBalance;
  final bool hasRecurringForecast;
  final bool hasBudgetForecast;

  bool get hasMonthForecast => hasRecurringForecast || hasBudgetForecast;
}

/// Totales agregados de presupuesto de gastos del mes.
class MonthlyBudgetTotals {
  const MonthlyBudgetTotals({
    required this.limitTotal,
    required this.spentTotal,
  });

  final double limitTotal;
  final double spentTotal;

  double get remaining =>
      limitTotal > spentTotal ? limitTotal - spentTotal : 0.0;
}

MonthlyBudgetTotals computeMonthlyBudgetTotals({
  required List<BudgetRead> budgets,
  required List<BudgetLimitRead> limits,
  String? currencyId,
}) {
  final Map<String, BudgetLimitRead> limitsByBudgetId =
      <String, BudgetLimitRead>{};
  for (final BudgetLimitRead limit in limits) {
    final String? bId = limit.attributes.budgetId;
    if (bId == null || bId.isEmpty) continue;
    if (currencyId != null &&
        limit.attributes.currencyId != null &&
        limit.attributes.currencyId != currencyId) {
      continue;
    }
    limitsByBudgetId[bId] = limit;
  }

  double extractSpent(List<ArrayEntryWithCurrencyAndSum>? spentList) {
    if (spentList == null || spentList.isEmpty) return 0.0;
    double sum = 0.0;
    bool matchedCurrency = false;
    for (final ArrayEntryWithCurrencyAndSum s in spentList) {
      if (currencyId != null &&
          s.currencyId != null &&
          s.currencyId != currencyId) {
        continue;
      }
      matchedCurrency = true;
      sum += (double.tryParse(s.sum ?? '') ?? 0.0).abs();
    }
    if (!matchedCurrency && currencyId != null) {
      return 0.0;
    }
    return sum;
  }

  double totalLimit = 0.0;
  double totalSpent = 0.0;

  for (final BudgetRead b in budgets) {
    final BudgetLimitRead? limit = limitsByBudgetId[b.id];
    final bool isActive = b.attributes.active ?? true;
    if (!isActive && limit == null) continue;

    if (limit != null) {
      totalLimit += (double.tryParse(limit.attributes.amount ?? '') ?? 0.0)
          .abs();
      final double limitSpent = extractSpent(limit.attributes.spent);
      totalSpent += limitSpent > 0
          ? limitSpent
          : extractSpent(b.attributes.spent);
    } else if (b.attributes.autoBudgetAmount != null) {
      final double autoAmt =
          (double.tryParse(b.attributes.autoBudgetAmount!) ?? 0.0).abs();
      if (autoAmt > 0) {
        totalLimit += autoAmt;
      }
      totalSpent += extractSpent(b.attributes.spent);
    } else {
      totalSpent += extractSpent(b.attributes.spent);
    }
  }

  return MonthlyBudgetTotals(limitTotal: totalLimit, spentTotal: totalSpent);
}

MonthPulseMetrics computeMonthPulse({
  required double total,
  required double income,
  required double expense,
  double piggySavedTotal = 0.0,
  double billsPendingTotal = 0.0,
  double recurringPendingIncome = 0.0,
  double recurringPendingExpense = 0.0,
  double budgetLimitTotal = 0.0,
  double budgetSpentTotal = 0.0,
  DateTime? now,
}) {
  final DateTime ref = now ?? DateTime.now();
  final int daysInMonth = DateTime(ref.year, ref.month + 1, 0).day;
  final int dayOfMonth = ref.day.clamp(1, daysInMonth);
  final double safeIncome = income.isFinite && income > 0 ? income : 0.0;
  final double safeExpense = expense.isFinite && expense > 0 ? expense : 0.0;
  final double safePiggy = piggySavedTotal.isFinite && piggySavedTotal > 0
      ? piggySavedTotal
      : 0.0;
  final double safeBills = billsPendingTotal.isFinite && billsPendingTotal > 0
      ? billsPendingTotal
      : 0.0;
  final double safeRecIncome =
      recurringPendingIncome.isFinite && recurringPendingIncome > 0
      ? recurringPendingIncome
      : 0.0;
  final double safeRecExpense =
      recurringPendingExpense.isFinite && recurringPendingExpense > 0
      ? recurringPendingExpense
      : 0.0;
  final double safeBudgetLimit =
      budgetLimitTotal.isFinite && budgetLimitTotal > 0
      ? budgetLimitTotal
      : 0.0;
  final double safeBudgetSpent =
      budgetSpentTotal.isFinite && budgetSpentTotal > 0
      ? budgetSpentTotal
      : 0.0;

  final double netMonth = safeIncome - safeExpense;
  final double? savingsRatePct = safeIncome > 0.005
      ? (netMonth / safeIncome) * 100.0
      : null;
  final double dailySpendAvg = safeExpense > 0 ? safeExpense / dayOfMonth : 0.0;
  final double projectedMonthExpense = dailySpendAvg * daysInMonth;

  // Libre real conservador: descuenta huchas, facturas pendientes y gastos
  // recurrentes pendientes (deduplicados de facturas), sin sumar ingresos
  // futuros todavía no cobrados.
  final double committedExpenses = safeBills + safeRecExpense;
  final double freeAvailable = total - safePiggy - committedExpenses;
  final bool hasCommittedFunds = safePiggy > 0.005 || committedExpenses > 0.005;

  // Proyección de cierre del mes integrando presupuesto de gastos restante
  // y previsiones (ingresos/gastos recurrentes + facturas pendientes).
  // Se toma max(presupuesto restante, comprometido pendiente) para evitar
  // doble cómputo de facturas/recurrentes que ya entran en el presupuesto.
  final double budgetRemainingExpense = safeBudgetLimit > safeBudgetSpent
      ? safeBudgetLimit - safeBudgetSpent
      : 0.0;
  final bool hasRecurringForecast =
      safeRecIncome > 0.005 || safeRecExpense > 0.005;
  final bool hasBudgetForecast = safeBudgetLimit > 0.005;
  final double projectedRemainingExpense =
      budgetRemainingExpense > committedExpenses
      ? budgetRemainingExpense
      : committedExpenses;
  final double projectedMonthIncome = safeIncome + safeRecIncome;
  final double projectedMonthExpenseWithForecast =
      safeExpense + projectedRemainingExpense;
  final double projectedEndOfMonthNet =
      projectedMonthIncome - projectedMonthExpenseWithForecast;
  final double projectedEndOfMonthBalance =
      total + safeRecIncome - projectedRemainingExpense;

  return MonthPulseMetrics(
    netMonth: netMonth,
    savingsRatePct: savingsRatePct,
    dayOfMonth: dayOfMonth,
    daysInMonth: daysInMonth,
    dailySpendAvg: dailySpendAvg,
    projectedMonthExpense: projectedMonthExpense,
    freeAvailable: freeAvailable,
    hasCommittedFunds: hasCommittedFunds,
    recurringPendingIncome: safeRecIncome,
    recurringPendingExpense: safeRecExpense,
    budgetLimitTotal: safeBudgetLimit,
    budgetSpentTotal: safeBudgetSpent,
    budgetRemainingExpense: budgetRemainingExpense,
    projectedRemainingExpense: projectedRemainingExpense,
    projectedMonthIncome: projectedMonthIncome,
    projectedMonthExpenseWithForecast: projectedMonthExpenseWithForecast,
    projectedEndOfMonthNet: projectedEndOfMonthNet,
    projectedEndOfMonthBalance: projectedEndOfMonthBalance,
    hasRecurringForecast: hasRecurringForecast,
    hasBudgetForecast: hasBudgetForecast,
  );
}

/// Resumen agregado de los movimientos visibles en una búsqueda.
class SearchResultsSummary {
  const SearchResultsSummary({
    required this.count,
    required this.totalExpenses,
    required this.totalIncomes,
    required this.totalTransfers,
  });

  final int count;
  final double totalExpenses;
  final double totalIncomes;
  final double totalTransfers;

  double get net => totalIncomes - totalExpenses;
}

SearchResultsSummary computeSearchSummary(List<TransactionRead> transactions) {
  double expenses = 0.0;
  double incomes = 0.0;
  double transfers = 0.0;

  for (final TransactionRead tx in transactions) {
    for (final TransactionSplit split in tx.attributes.transactions) {
      final double amt = (double.tryParse(split.amount) ?? 0.0).abs();
      if (amt <= 0) continue;
      switch (split.type) {
        case TransactionTypeProperty.withdrawal:
          expenses += amt;
        case TransactionTypeProperty.deposit:
          incomes += amt;
        case TransactionTypeProperty.transfer:
          transfers += amt;
        default:
          break;
      }
    }
  }

  return SearchResultsSummary(
    count: transactions.length,
    totalExpenses: expenses,
    totalIncomes: incomes,
    totalTransfers: transfers,
  );
}
