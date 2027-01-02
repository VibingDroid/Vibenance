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
  });

  final double netMonth;
  final double? savingsRatePct;
  final int dayOfMonth;
  final int daysInMonth;
  final double dailySpendAvg;
  final double projectedMonthExpense;
  final double freeAvailable;
  final bool hasCommittedFunds;
}

MonthPulseMetrics computeMonthPulse({
  required double total,
  required double income,
  required double expense,
  double piggySavedTotal = 0.0,
  double billsPendingTotal = 0.0,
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

  final double netMonth = safeIncome - safeExpense;
  final double? savingsRatePct = safeIncome > 0.005
      ? (netMonth / safeIncome) * 100.0
      : null;
  final double dailySpendAvg = safeExpense > 0 ? safeExpense / dayOfMonth : 0.0;
  final double projectedMonthExpense = dailySpendAvg * daysInMonth;
  final double freeAvailable = total - safePiggy - safeBills;
  final bool hasCommittedFunds = safePiggy > 0.005 || safeBills > 0.005;

  return MonthPulseMetrics(
    netMonth: netMonth,
    savingsRatePct: savingsRatePct,
    dayOfMonth: dayOfMonth,
    daysInMonth: daysInMonth,
    dailySpendAvg: dailySpendAvg,
    projectedMonthExpense: projectedMonthExpense,
    freeAvailable: freeAvailable,
    hasCommittedFunds: hasCommittedFunds,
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
