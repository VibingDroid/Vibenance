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
