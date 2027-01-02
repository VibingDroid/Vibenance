import 'package:flutter_test/flutter_test.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/utils/finance_insights.dart';

TransactionRead _tx(
  String id,
  TransactionTypeProperty type,
  String amount, {
  List<TransactionSplit>? extraSplits,
}) {
  final TransactionSplit main = TransactionSplit(
    amount: amount,
    date: DateTime(2026, 12, 15),
    description: 'Mov $id',
    type: type,
    sourceId: '1',
    destinationId: '2',
  );
  return TransactionRead(
    id: id,
    type: 'transactions',
    links: const ObjectLink(),
    attributes: Transaction(
      transactions: <TransactionSplit>[main, ...?extraSplits],
    ),
  );
}

void main() {
  group('computeMonthPulse', () {
    test('calcula ahorro neto, tasa de ahorro, proyección y libre real', () {
      final MonthPulseMetrics pulse = computeMonthPulse(
        total: 5000.0,
        income: 2500.0,
        expense: 1000.0,
        piggySavedTotal: 800.0,
        billsPendingTotal: 200.0,
        now: DateTime(2026, 12, 10),
      );

      expect(pulse.netMonth, closeTo(1500.0, 0.001));
      expect(pulse.savingsRatePct, closeTo(60.0, 0.001));
      expect(pulse.dayOfMonth, 10);
      expect(pulse.daysInMonth, 31);
      expect(pulse.dailySpendAvg, closeTo(100.0, 0.001));
      expect(pulse.projectedMonthExpense, closeTo(3100.0, 0.001));
      expect(pulse.freeAvailable, closeTo(4000.0, 0.001));
      expect(pulse.hasCommittedFunds, isTrue);
    });

    test(
      'sin ingresos devuelve savingsRatePct nulo y sin huchas/facturas no marca comprometido',
      () {
        final MonthPulseMetrics pulse = computeMonthPulse(
          total: 1200.0,
          income: 0.0,
          expense: 300.0,
          now: DateTime(2026, 2, 15),
        );

        expect(pulse.netMonth, closeTo(-300.0, 0.001));
        expect(pulse.savingsRatePct, isNull);
        expect(pulse.daysInMonth, 28);
        expect(pulse.dailySpendAvg, closeTo(20.0, 0.001));
        expect(pulse.projectedMonthExpense, closeTo(560.0, 0.001));
        expect(pulse.freeAvailable, closeTo(1200.0, 0.001));
        expect(pulse.hasCommittedFunds, isFalse);
      },
    );

    test(
      'integra previsiones recurrentes: libre real conservador y proyección de fin de mes',
      () {
        final MonthPulseMetrics pulse = computeMonthPulse(
          total: 3000.0,
          income: 500.0,
          expense: 600.0,
          piggySavedTotal: 400.0,
          billsPendingTotal: 150.0,
          recurringPendingIncome: 2000.0,
          recurringPendingExpense: 250.0,
          now: DateTime(2026, 12, 10),
        );

        // Libre real conservador: 3000 - 400 (huchas) - 150 (facturas) - 250 (gastos rec.) = 2200
        // NO suma los 2000 € de ingresos futuros.
        expect(pulse.freeAvailable, closeTo(2200.0, 0.001));
        expect(pulse.hasCommittedFunds, isTrue);
        expect(pulse.hasRecurringForecast, isTrue);
        expect(pulse.projectedMonthIncome, closeTo(2500.0, 0.001));
        // Neto proyectado: (500 + 2000) - (600 + 150 + 250) = 1500
        expect(pulse.projectedEndOfMonthNet, closeTo(1500.0, 0.001));
        // Saldo fin de mes estimado: 3000 + 2000 - 150 - 250 = 4600
        expect(pulse.projectedEndOfMonthBalance, closeTo(4600.0, 0.001));
      },
    );

    test(
      'combina presupuesto de gastos restante y previsión sin doble cómputo',
      () {
        final MonthPulseMetrics pulse = computeMonthPulse(
          total: 5000.0,
          income: 0.0,
          expense: 200.0,
          piggySavedTotal: 500.0,
          billsPendingTotal: 300.0,
          recurringPendingIncome: 2500.0,
          recurringPendingExpense: 600.0,
          budgetLimitTotal: 1800.0,
          budgetSpentTotal: 200.0,
          now: DateTime(2027, 1, 2),
        );

        // Libre real conservador sigue sin contar presupuesto variable ni ingresos futuros:
        // 5000 - 500 (huchas) - 300 (facturas) - 600 (recurrentes) = 3600
        expect(pulse.freeAvailable, closeTo(3600.0, 0.001));
        expect(pulse.hasBudgetForecast, isTrue);
        expect(pulse.hasMonthForecast, isTrue);
        expect(pulse.budgetRemainingExpense, closeTo(1600.0, 0.001));
        // max(1600 presupuesto restante, 900 comprometido) = 1600
        expect(pulse.projectedRemainingExpense, closeTo(1600.0, 0.001));
        expect(pulse.projectedMonthExpenseWithForecast, closeTo(1800.0, 0.001));
        // Neto proyectado: 2500 - 1800 = +700
        expect(pulse.projectedEndOfMonthNet, closeTo(700.0, 0.001));
        // Saldo fin de mes: 5000 + 2500 - 1600 = 5900
        expect(pulse.projectedEndOfMonthBalance, closeTo(5900.0, 0.001));
      },
    );

    test(
      'usa comprometido pendiente cuando supera el presupuesto restante',
      () {
        final MonthPulseMetrics pulse = computeMonthPulse(
          total: 2000.0,
          income: 1000.0,
          expense: 900.0,
          billsPendingTotal: 400.0,
          recurringPendingIncome: 500.0,
          recurringPendingExpense: 200.0,
          budgetLimitTotal: 1000.0,
          budgetSpentTotal: 900.0,
          now: DateTime(2027, 1, 20),
        );

        expect(pulse.budgetRemainingExpense, closeTo(100.0, 0.001));
        // Comprometido = 600 > 100 presupuesto restante
        expect(pulse.projectedRemainingExpense, closeTo(600.0, 0.001));
        expect(pulse.projectedEndOfMonthNet, closeTo(0.0, 0.001));
        expect(pulse.projectedEndOfMonthBalance, closeTo(1900.0, 0.001));
      },
    );

    test('proyecta el mes con presupuesto aunque no haya recurrentes', () {
      final MonthPulseMetrics pulse = computeMonthPulse(
        total: 3000.0,
        income: 2000.0,
        expense: 400.0,
        budgetLimitTotal: 1500.0,
        budgetSpentTotal: 400.0,
        now: DateTime(2027, 1, 10),
      );

      expect(pulse.hasRecurringForecast, isFalse);
      expect(pulse.hasBudgetForecast, isTrue);
      expect(pulse.hasMonthForecast, isTrue);
      expect(pulse.projectedRemainingExpense, closeTo(1100.0, 0.001));
      expect(pulse.projectedEndOfMonthNet, closeTo(500.0, 0.001));
      expect(pulse.projectedEndOfMonthBalance, closeTo(1900.0, 0.001));
    });
  });

  group('computeMonthlyBudgetTotals', () {
    test(
      'suma límites del mes, autoBudgetAmount e ignora inactivos sin límite',
      () {
        const List<BudgetRead> budgets = <BudgetRead>[
          BudgetRead(
            id: '1',
            type: 'budgets',
            attributes: BudgetProperties(
              name: 'Comida',
              active: true,
              spent: <ArrayEntryWithCurrencyAndSum>[
                ArrayEntryWithCurrencyAndSum(sum: '-120.00', currencyId: '1'),
              ],
            ),
          ),
          BudgetRead(
            id: '2',
            type: 'budgets',
            attributes: BudgetProperties(
              name: 'Ocio',
              active: true,
              autoBudgetAmount: '300.00',
              spent: <ArrayEntryWithCurrencyAndSum>[
                ArrayEntryWithCurrencyAndSum(sum: '-50.00', currencyId: '1'),
              ],
            ),
          ),
          BudgetRead(
            id: '3',
            type: 'budgets',
            attributes: BudgetProperties(
              name: 'Inactivo',
              active: false,
              autoBudgetAmount: '500.00',
            ),
          ),
        ];
        final List<BudgetLimitRead> limits = <BudgetLimitRead>[
          BudgetLimitRead(
            id: '10',
            type: 'budget_limits',
            attributes: BudgetLimitProperties(
              budgetId: '1',
              currencyId: '1',
              start: DateTime(2027, 1, 1),
              end: DateTime(2027, 1, 31),
              amount: '600.00',
              spent: <ArrayEntryWithCurrencyAndSum>[
                const ArrayEntryWithCurrencyAndSum(
                  sum: '-150.00',
                  currencyId: '1',
                ),
              ],
            ),
          ),
        ];

        final MonthlyBudgetTotals totals = computeMonthlyBudgetTotals(
          budgets: budgets,
          limits: limits,
          currencyId: '1',
        );

        expect(totals.limitTotal, closeTo(900.0, 0.001));
        expect(totals.spentTotal, closeTo(200.0, 0.001));
        expect(totals.remaining, closeTo(700.0, 0.001));
      },
    );
  });

  group('computeSearchSummary', () {
    test('separa gastos, ingresos y traspasos incluyendo splits', () {
      final List<TransactionRead> txs = <TransactionRead>[
        _tx('1', TransactionTypeProperty.withdrawal, '45.50'),
        _tx(
          '2',
          TransactionTypeProperty.withdrawal,
          '20.00',
          extraSplits: <TransactionSplit>[
            TransactionSplit(
              amount: '14.50',
              date: DateTime(2026, 12, 15),
              description: 'Split 2',
              type: TransactionTypeProperty.withdrawal,
              sourceId: '1',
              destinationId: '2',
            ),
          ],
        ),
        _tx('3', TransactionTypeProperty.deposit, '1500.00'),
        _tx('4', TransactionTypeProperty.transfer, '300.00'),
      ];

      final SearchResultsSummary summary = computeSearchSummary(txs);
      expect(summary.count, 4);
      expect(summary.totalExpenses, closeTo(80.0, 0.001));
      expect(summary.totalIncomes, closeTo(1500.0, 0.001));
      expect(summary.totalTransfers, closeTo(300.0, 0.001));
      expect(summary.net, closeTo(1420.0, 0.001));
    });

    test('lista vacía devuelve ceros', () {
      final SearchResultsSummary summary = computeSearchSummary(
        const <TransactionRead>[],
      );
      expect(summary.count, 0);
      expect(summary.totalExpenses, 0.0);
      expect(summary.totalIncomes, 0.0);
      expect(summary.totalTransfers, 0.0);
      expect(summary.net, 0.0);
    });
  });
}
