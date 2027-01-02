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
    this.projectedMonthIncome = 0.0,
    this.projectedMonthExpenseWithForecast = 0.0,
    this.projectedEndOfMonthNet = 0.0,
    this.projectedEndOfMonthBalance = 0.0,
    this.hasRecurringForecast = false,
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
  final double projectedMonthIncome;
  final double projectedMonthExpenseWithForecast;
  final double projectedEndOfMonthNet;
  final double projectedEndOfMonthBalance;
  final bool hasRecurringForecast;
}

MonthPulseMetrics computeMonthPulse({
  required double total,
  required double income,
  required double expense,
  double piggySavedTotal = 0.0,
  double billsPendingTotal = 0.0,
  double recurringPendingIncome = 0.0,
  double recurringPendingExpense = 0.0,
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

  // Proyección de cierre del mes integrando ingresos y gastos previstos.
  final bool hasRecurringForecast =
      safeRecIncome > 0.005 || safeRecExpense > 0.005;
  final double projectedMonthIncome = safeIncome + safeRecIncome;
  final double committedFloorExpense = safeExpense + committedExpenses;
  final double projectedMonthExpenseWithForecast =
      committedFloorExpense > projectedMonthExpense
      ? committedFloorExpense
      : projectedMonthExpense;
  final double projectedEndOfMonthNet =
      projectedMonthIncome - committedFloorExpense;
  final double projectedEndOfMonthBalance =
      total + safeRecIncome - committedExpenses;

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
    projectedMonthIncome: projectedMonthIncome,
    projectedMonthExpenseWithForecast: projectedMonthExpenseWithForecast,
    projectedEndOfMonthNet: projectedEndOfMonthNet,
    projectedEndOfMonthBalance: projectedEndOfMonthBalance,
    hasRecurringForecast: hasRecurringForecast,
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
