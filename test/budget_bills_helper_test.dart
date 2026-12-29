import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/home/budgets/budget_bills_helper.dart';
import 'package:vibenance/widgets/progress_bar.dart';

BillRead _makeBill({
  required String id,
  required String name,
  String amountMin = '100.00',
  String amountMax = '100.00',
  BillRepeatFrequency repeatFreq = BillRepeatFrequency.monthly,
  int skip = 0,
  bool active = true,
  String? group,
  DateTime? nextExpectedMatch,
  List<BillProperties$PaidDates$Item>? paidDates,
}) {
  return BillRead(
    type: 'bills',
    id: id,
    attributes: BillProperties(
      name: name,
      amountMin: amountMin,
      amountMax: amountMax,
      date: DateTime(2026, 1, 1),
      repeatFreq: repeatFreq,
      skip: skip,
      active: active,
      objectGroupTitle: group,
      nextExpectedMatch: nextExpectedMatch,
      paidDates: paidDates,
    ),
  );
}

BudgetRead _makeBudget({required String id, required String name}) {
  return BudgetRead(
    type: 'budgets',
    id: id,
    attributes: BudgetProperties(name: name),
  );
}

void main() {
  group('BillTargetLink & formatting', () {
    test('serializa y deserializa BillTargetLink ignorando vacíos', () {
      const BillTargetLink link = BillTargetLink(
        budgetName: '  Suministros ',
        categoryName: 'Luz y Agua',
      );
      expect(link.isEmpty, isFalse);
      final Map<String, dynamic> json = link.toJson();
      final BillTargetLink? decoded = BillTargetLink.fromJson(json);
      expect(decoded, isNotNull);
      expect(decoded!.budgetName, 'Suministros');
      expect(decoded.categoryName, 'Luz y Agua');
      expect(BillTargetLink.fromJson(<String, dynamic>{}), isNull);
    });

    test('formatBudgetInputAmount omite decimales en enteros exactos', () {
      expect(formatBudgetInputAmount(120.0), '120');
      expect(formatBudgetInputAmount(120.001), '120');
      expect(formatBudgetInputAmount(491.08), '491.08');
      expect(formatBudgetInputAmount(19.995), '20');
    });
  });

  group('Resolución de presupuesto y resúmenes por presupuesto', () {
    final DateTime now = DateTime(2026, 12, 10);

    test('prioriza presupuesto > categoría > grupo > nombre', () {
      final BillRead bill = _makeBill(
        id: '1',
        name: 'Iberdrola',
        group: 'Casa',
      );
      final Set<String> known = <String>{
        'suministros',
        'energia',
        'casa',
        'iberdrola',
      };

      expect(
        resolveBillBudgetKey(
          bill,
          link: const BillTargetLink(
            budgetName: 'Suministros',
            categoryName: 'Energia',
          ),
          knownBudgetKeys: known,
        ),
        'suministros',
      );
      expect(
        resolveBillBudgetKey(
          bill,
          link: const BillTargetLink(categoryName: 'Energia'),
          knownBudgetKeys: known,
        ),
        'energia',
      );
      expect(resolveBillBudgetKey(bill, knownBudgetKeys: known), 'casa');
    });

    test(
      'computeBudgetBillsMap separa pendientes, pagadas y anuales fuera de mes',
      () {
        final List<BudgetRead> budgets = <BudgetRead>[
          _makeBudget(id: 'b1', name: 'Vivienda'),
          _makeBudget(id: 'b2', name: 'Suscripciones'),
        ];

        final List<BillRead> bills = <BillRead>[
          // Pendiente este mes
          _makeBill(
            id: '1',
            name: 'Hipoteca',
            amountMin: '491.08',
            amountMax: '491.08',
            group: 'Vivienda',
            nextExpectedMatch: DateTime(2026, 12, 20),
          ),
          // Ya pagada este mes
          _makeBill(
            id: '2',
            name: 'Netflix',
            amountMin: '15.00',
            amountMax: '15.00',
            group: 'Suscripciones',
            paidDates: <BillProperties$PaidDates$Item>[
              BillProperties$PaidDates$Item(
                date: DateTime(2026, 12, 2),
                amount: '15.00',
              ),
            ],
          ),
          // Anual que NO vence este mes (nextExpectedMatch null)
          _makeBill(
            id: '3',
            name: 'Google One',
            amountMin: '240.00',
            amountMax: '240.00',
            repeatFreq: BillRepeatFrequency.yearly,
            group: 'Suscripciones',
            nextExpectedMatch: null,
          ),
          // Inactiva (debe ignorarse)
          _makeBill(
            id: '4',
            name: 'Antigua',
            amountMin: '50.00',
            amountMax: '50.00',
            group: 'Suscripciones',
            active: false,
            nextExpectedMatch: DateTime(2026, 12, 15),
          ),
        ];

        final Map<String, BudgetBillsSummary> map = computeBudgetBillsMap(
          budgets: budgets,
          bills: bills,
          linksByBillId: const <String, BillTargetLink>{},
          now: now,
        );

        final BudgetBillsSummary vivienda = map['b1']!;
        expect(vivienda.hasPending, isTrue);
        expect(vivienda.pendingAmount, closeTo(491.08, 0.01));
        expect(vivienda.paidAmount, 0.0);
        expect(vivienda.monthlyEquivTotal, closeTo(491.08, 0.01));

        final BudgetBillsSummary subs = map['b2']!;
        expect(subs.bills.length, 2); // excluye inactiva
        expect(subs.hasPending, isFalse); // Google One no vence este mes
        expect(subs.paidAmount, closeTo(15.0, 0.01));
        // 15/mes + 240/12 (20/mes) = 35/mes
        expect(subs.monthlyEquivTotal, closeTo(35.0, 0.01));
        expect(subs.periodExpectedTotal, closeTo(15.0, 0.01));
      },
    );
  });

  group('computeAutoBudgetSuggestions', () {
    final DateTime now = DateTime(2026, 12, 10);

    test('mensualizado evita doble cómputo y prorratea facturas anuales', () {
      final List<BillRead> bills = <BillRead>[
        _makeBill(
          id: 'bill-annual',
          name: 'Google One',
          amountMin: '240.00',
          amountMax: '240.00',
          repeatFreq: BillRepeatFrequency.yearly,
          group: 'Suscripciones',
          nextExpectedMatch: null,
        ),
        _makeBill(
          id: 'bill-monthly',
          name: 'Fibra',
          amountMin: '40.00',
          amountMax: '40.00',
          group: 'Suministros',
          nextExpectedMatch: DateTime(2026, 12, 18),
        ),
      ];

      // En los últimos 3 meses: Suministros tuvo 300€ totales, de los cuales 120€ fueron Fibra
      // => variable = (300 - 120) / 3 = 60€/mes; + Fibra 40€/mes = 100€/mes.
      // Suscripciones no tuvo gasto en el trimestre, pero Google One aporta 20€/mes prorrateados.
      final List<AutoBudgetSuggestion> suggestions =
          computeAutoBudgetSuggestions(
            categorySums: <String, double>{'Suministros': 300.0},
            monthsHorizon: 3,
            bills: bills,
            linksByBillId: const <String, BillTargetLink>{},
            billHistoricalSpent: <String, double>{'bill-monthly': 120.0},
            strategy: BillBudgetStrategy.monthlyProrated,
            now: now,
          );

      final AutoBudgetSuggestion suministros = suggestions.firstWhere(
        (AutoBudgetSuggestion s) => s.name == 'Suministros',
      );
      expect(suministros.variableMonthlyAvg, closeTo(60.0, 0.01));
      expect(suministros.billsComponent, closeTo(40.0, 0.01));
      expect(suministros.suggestedLimit, 100.0);

      final AutoBudgetSuggestion subs = suggestions.firstWhere(
        (AutoBudgetSuggestion s) => s.name == 'Suscripciones',
      );
      expect(subs.variableMonthlyAvg, 0.0);
      expect(subs.billsComponent, closeTo(20.0, 0.01));
      expect(subs.suggestedLimit, 20.0);
    });

    test(
      'descuenta gasto histórico de la categoría real cuando presupuesto y categoría difieren',
      () {
        final List<BillRead> bills = <BillRead>[
          _makeBill(
            id: 'bill-sw',
            name: 'JetBrains',
            amountMin: '60.00',
            amountMax: '60.00',
            nextExpectedMatch: DateTime(2026, 12, 15),
          ),
        ];

        final List<AutoBudgetSuggestion> suggestions =
            computeAutoBudgetSuggestions(
              categorySums: <String, double>{'Software': 300.0},
              monthsHorizon: 3,
              bills: bills,
              linksByBillId: const <String, BillTargetLink>{
                'bill-sw': BillTargetLink(
                  budgetName: 'Suscripciones',
                  categoryName: 'Software',
                ),
              },
              billHistoricalSpent: <String, double>{'bill-sw': 180.0},
              strategy: BillBudgetStrategy.monthlyProrated,
              now: now,
            );

        final AutoBudgetSuggestion software = suggestions.firstWhere(
          (AutoBudgetSuggestion s) => s.name == 'Software',
        );
        final AutoBudgetSuggestion subs = suggestions.firstWhere(
          (AutoBudgetSuggestion s) => s.name == 'Suscripciones',
        );
        expect(software.variableMonthlyAvg, closeTo(40.0, 0.01));
        expect(software.billsComponent, 0.0);
        expect(subs.variableMonthlyAvg, 0.0);
        expect(subs.billsComponent, closeTo(60.0, 0.01));
      },
    );

    test('exactMonth solo suma facturas esperadas o pagadas en el mes', () {
      final List<BillRead> bills = <BillRead>[
        _makeBill(
          id: 'annual-not-due',
          name: 'Seguro Coche',
          amountMin: '360.00',
          amountMax: '360.00',
          repeatFreq: BillRepeatFrequency.yearly,
          group: 'Coche',
          nextExpectedMatch: null,
        ),
        _makeBill(
          id: 'quarterly-due',
          name: 'Comunidad',
          amountMin: '189.98',
          amountMax: '189.98',
          repeatFreq: BillRepeatFrequency.quarterly,
          group: 'Comunidad',
          nextExpectedMatch: DateTime(2026, 12, 22),
        ),
      ];

      final List<AutoBudgetSuggestion> suggestions =
          computeAutoBudgetSuggestions(
            categorySums: const <String, double>{},
            monthsHorizon: 3,
            bills: bills,
            linksByBillId: const <String, BillTargetLink>{},
            billHistoricalSpent: const <String, double>{},
            strategy: BillBudgetStrategy.exactMonth,
            now: now,
          );

      expect(suggestions.map((AutoBudgetSuggestion s) => s.name), <String>[
        'Comunidad',
      ]);
      expect(suggestions.first.billsComponent, closeTo(189.98, 0.01));
      expect(suggestions.first.suggestedLimit, 190.0);
    });

    test('historicalOnly ignora facturas y usa media histórica clásica', () {
      final List<BillRead> bills = <BillRead>[
        _makeBill(
          id: 'only-bill',
          name: 'Google One',
          amountMin: '240.00',
          amountMax: '240.00',
          repeatFreq: BillRepeatFrequency.yearly,
          group: 'Suscripciones',
        ),
      ];

      final List<AutoBudgetSuggestion> suggestions =
          computeAutoBudgetSuggestions(
            categorySums: <String, double>{'Supermercado': 900.0},
            monthsHorizon: 3,
            bills: bills,
            linksByBillId: const <String, BillTargetLink>{},
            billHistoricalSpent: const <String, double>{},
            strategy: BillBudgetStrategy.historicalOnly,
            now: now,
          );

      expect(suggestions.length, 1);
      expect(suggestions.first.name, 'Supermercado');
      expect(suggestions.first.billsComponent, 0.0);
      expect(suggestions.first.suggestedLimit, 300.0);
    });
  });

  group('ProgressBar con tramo comprometido', () {
    testWidgets(
      'renderiza tramo primario y secundario recortado sin desbordar',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 200,
                child: ProgressBar(
                  progress: 0.6,
                  secondaryProgress: 0.7,
                  color: Colors.green,
                  secondaryColor: Colors.amber,
                  height: 8,
                ),
              ),
            ),
          ),
        );

        final List<Positioned> positioned = tester
            .widgetList<Positioned>(find.byType(Positioned))
            .toList();
        expect(positioned.length, 2);
        // secondary viene primero en el Stack, primary después
        expect(positioned[0].left, closeTo(120.0, 0.1));
        expect(positioned[0].width, closeTo(80.0, 0.1)); // clamped to 1.0 - 0.6
        expect(positioned[1].left, 0.0);
        expect(positioned[1].width, closeTo(120.0, 0.1));
      },
    );
  });
}
