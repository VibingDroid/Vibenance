import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/bills/billchart.dart';
import 'package:vibenance/settings.dart';

void main() {
  testWidgets(
    'BillChart renders split transactions with sub-ULP IEEE-754 sum diffs without hanging',
    (WidgetTester tester) async {
      await initializeDateFormatting('es_ES');
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final GlobalKey<BillChartState> key = GlobalKey<BillChartState>();
      final SettingsProvider settings = SettingsProvider();
      const CurrencyRead eur = CurrencyRead(
        id: '1',
        type: 'currencies',
        attributes: CurrencyProperties(
          code: 'EUR',
          name: 'Euro',
          symbol: '€',
          decimalPlaces: 2,
        ),
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: MaterialApp(
            home: Scaffold(
              body: Card(
                child: BillChart(key: key, billId: '23', currency: eur),
              ),
            ),
          ),
        ),
      );

      // Pairs that sum to 491.08 mathematically, but 491.08 vs 491.08000000000004 in IEEE-754
      const List<(String, String)> splitPairs = <(String, String)>[
        ('288.47', '202.61'),
        ('287.84', '203.24'),
        ('287.22', '203.86'),
        ('286.60', '204.48'),
        ('285.98', '205.10'),
        ('285.36', '205.72'),
      ];

      final List<TransactionRead> txs = <TransactionRead>[
        for (int i = 0; i < splitPairs.length; i++)
          TransactionRead(
            id: '${1000 + i}',
            type: 'transactions',
            links: const ObjectLink(),
            attributes: Transaction(
              transactions: <TransactionSplit>[
                TransactionSplit(
                  type: TransactionTypeProperty.withdrawal,
                  date: DateTime(2026, 6 + i, 28),
                  amount: splitPairs[i].$1,
                  description: 'Capital cuota ${i + 1}',
                  billId: '23',
                ),
                TransactionSplit(
                  type: TransactionTypeProperty.withdrawal,
                  date: DateTime(2026, 6 + i, 28),
                  amount: splitPairs[i].$2,
                  description: 'Intereses cuota ${i + 1}',
                  billId: '23',
                ),
              ],
            ),
          ),
      ];

      key.currentState!.addTransactions(txs);
      key.currentState!.doneLoading();
      await tester.pumpAndSettle(const Duration(seconds: 3));
      expect(find.byType(BillChart), findsOneWidget);
    },
  );
}
