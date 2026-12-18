import 'package:flutter_test/flutter_test.dart';
import 'package:vibenance/services/financial_recap_service.dart';

void main() {
  group('isRecapSeasonActive & recapTargetYear', () {
    test('is active strictly from Dec 15 to Jan 15 inclusive', () {
      expect(isRecapSeasonActive(DateTime(2026, 12, 14)), isFalse);
      expect(isRecapSeasonActive(DateTime(2026, 12, 15)), isTrue);
      expect(isRecapSeasonActive(DateTime(2026, 12, 31)), isTrue);
      expect(isRecapSeasonActive(DateTime(2027, 1, 1)), isTrue);
      expect(isRecapSeasonActive(DateTime(2027, 1, 15)), isTrue);
      expect(isRecapSeasonActive(DateTime(2027, 1, 16)), isFalse);
      expect(isRecapSeasonActive(DateTime(2026, 7, 10)), isFalse);
    });

    test('targets previous year in January and current year otherwise', () {
      expect(recapTargetYear(DateTime(2026, 12, 18)), 2026);
      expect(recapTargetYear(DateTime(2027, 1, 10)), 2026);
      expect(recapTargetYear(DateTime(2027, 1, 15)), 2026);
    });
  });

  group('deriveFriendlyName', () {
    test('extracts capitalized first segment from email', () {
      expect(deriveFriendlyName('maria.garcia@example.com'), 'Maria');
      expect(deriveFriendlyName('carlos99@domain.org'), 'Carlos');
      expect(deriveFriendlyName('ana_lopez@mail.test'), 'Ana');
    });

    test('returns empty string for generic or invalid emails', () {
      expect(deriveFriendlyName('admin@example.com'), '');
      expect(deriveFriendlyName('user@example.com'), '');
      expect(deriveFriendlyName('a@example.com'), '');
      expect(deriveFriendlyName(''), '');
      expect(deriveFriendlyName(null), '');
    });
  });

  group('computeFinancialRecap', () {
    test(
      'computes months, podium, weekday peak, merchant, streak & persona',
      () {
        final List<RecapMonthSummary> months = <RecapMonthSummary>[
          const RecapMonthSummary(
            month: 1,
            income: 3000,
            expense: 1800,
          ), // +1200
          const RecapMonthSummary(
            month: 2,
            income: 3000,
            expense: 2000,
          ), // +1000
          const RecapMonthSummary(
            month: 3,
            income: 3000,
            expense: 1100,
          ), // +1900 (lowest spend)
          const RecapMonthSummary(
            month: 7,
            income: 4200,
            expense: 1871.88,
          ), // +2328.12 (best savings)
          const RecapMonthSummary(
            month: 8,
            income: 3000,
            expense: 2900,
          ), // +100 (highest spend)
        ];

        final List<MapEntry<String, double>> categories =
            <MapEntry<String, double>>[
              const MapEntry<String, double>('Bares y restaurantes', 1800),
              const MapEntry<String, double>('Alimentación', 2400),
              const MapEntry<String, double>('Vivienda', 1500),
              const MapEntry<String, double>('Transporte', 600),
            ];

        // Viernes: 2026-07-03 (weekday 5), 2026-07-10 (weekday 5)
        // Lunes: 2026-07-06 (weekday 1)
        final List<RecapTxSample> withdrawals = <RecapTxSample>[
          RecapTxSample(
            date: DateTime(2026, 7, 3),
            amount: 120.0,
            description: 'Compra semanal',
            destination: 'Supermercado Norte',
            category: 'Alimentación',
          ),
          RecapTxSample(
            date: DateTime(2026, 7, 10),
            amount: 250.0,
            description: 'Cena aniversario',
            destination: 'Restaurante Sur',
            category: 'Bares y restaurantes',
          ),
          RecapTxSample(
            date: DateTime(2026, 7, 6),
            amount: 45.0,
            description: 'Compra rápida',
            destination: 'Supermercado Norte',
            category: 'Alimentación',
          ),
        ];

        final FinancialRecapData recap = computeFinancialRecap(
          year: 2026,
          userName: 'Maria',
          months: months,
          categoryExpenses: categories,
          withdrawals: withdrawals,
          referenceNow: DateTime(2026, 8, 31),
        );

        expect(recap.year, 2026);
        expect(recap.userName, 'Maria');
        expect(recap.totalIncome, closeTo(16200, 0.01));
        expect(recap.totalExpense, closeTo(9671.88, 0.01));
        expect(recap.netSavings, closeTo(6528.12, 0.01));
        expect(recap.savingsRatePct, greaterThan(30.0));
        expect(recap.bestSavingsMonth?.month, 7);
        expect(recap.bestSavingsMonth?.monthName, 'julio');
        expect(recap.lowestSpendMonth?.month, 3);
        expect(recap.lowestSpendMonth?.monthName, 'marzo');
        expect(recap.highestSpendMonth?.month, 8);
        expect(recap.highestSpendMonth?.monthName, 'agosto');
        expect(recap.positiveSavingsStreak, 5);

        expect(recap.topCategories.length, 4);
        expect(recap.topCategories[0].name, 'Alimentación');
        expect(recap.topCategories[1].name, 'Bares y restaurantes');
        expect(recap.topCategories[2].name, 'Vivienda');

        expect(recap.peakWeekday?.weekday, DateTime.friday);
        expect(recap.peakWeekday?.name, 'viernes');
        expect(recap.peakWeekday?.amount, closeTo(370.0, 0.01));
        expect(recap.peakWeekday?.count, 2);

        expect(recap.topMerchantByVisits?.name, 'Supermercado Norte');
        expect(recap.topMerchantByVisits?.count, 2);
        expect(recap.biggestExpense?.description, 'Cena aniversario');
        expect(recap.biggestExpense?.amount, closeTo(250.0, 0.01));

        expect(recap.activeSpendDays, 3);
        expect(recap.noSpendDays, recap.elapsedDays - 3);
        expect(recap.persona.title, 'Ahorrador Ninja');

        // JSON round-trip
        final FinancialRecapData decoded = FinancialRecapData.fromJson(
          recap.toJson(),
        );
        expect(decoded.year, recap.year);
        expect(decoded.bestSavingsMonth?.month, 7);
        expect(decoded.topCategories.first.name, 'Alimentación');
        expect(decoded.peakWeekday?.name, 'viernes');
        expect(decoded.persona.title, 'Ahorrador Ninja');
      },
    );

    test('handles empty year gracefully', () {
      final FinancialRecapData recap = computeFinancialRecap(
        year: 2026,
        userName: '',
        months: const <RecapMonthSummary>[],
        categoryExpenses: const <MapEntry<String, double>>[],
        withdrawals: const <RecapTxSample>[],
        referenceNow: DateTime(2026, 1, 15),
      );

      expect(recap.hasAnyData, isFalse);
      expect(recap.bestSavingsMonth, isNull);
      expect(recap.lowestSpendMonth, isNull);
      expect(recap.peakWeekday, isNull);
      expect(recap.noSpendDays, 15);
    });
  });
}
