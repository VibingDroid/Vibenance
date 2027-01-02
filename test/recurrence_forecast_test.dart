import 'package:flutter_test/flutter_test.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/utils/recurrence_forecast.dart';

RecurrenceRead _makeRec({
  required String id,
  required String title,
  required RecurrenceTransactionType type,
  required String amount,
  required DateTime firstDate,
  required RecurrenceRepetitionType repType,
  required String moment,
  int skip = 0,
  int weekend = 1,
  bool active = false,
  DateTime? repeatUntil,
  int? nrOfRepetitions,
  String sourceId = '1',
  String destinationId = '2',
  String? subscriptionId,
}) {
  return RecurrenceRead(
    id: id,
    type: 'recurrences',
    links: const ObjectLink(),
    attributes: RecurrenceProperties(
      title: title,
      type: type,
      firstDate: firstDate,
      repeatUntil: repeatUntil,
      nrOfRepetitions: nrOfRepetitions,
      active: active,
      repetitions: <RecurrenceRepetition>[
        RecurrenceRepetition(
          type: repType,
          moment: moment,
          skip: skip,
          weekend: weekend,
        ),
      ],
      transactions: <RecurrenceTransaction>[
        RecurrenceTransaction(
          description: title,
          amount: amount,
          sourceId: sourceId,
          destinationId: destinationId,
          subscriptionId: subscriptionId,
        ),
      ],
    ),
  );
}

TransactionRead _makeTx({
  required String id,
  required TransactionTypeProperty type,
  required String amount,
  required DateTime date,
  String description = 'Mov',
  String sourceId = '1',
  String destinationId = '2',
  String? sourceName,
  String? destinationName,
}) {
  return TransactionRead(
    id: id,
    type: 'transactions',
    links: const ObjectLink(),
    attributes: Transaction(
      transactions: <TransactionSplit>[
        TransactionSplit(
          amount: amount,
          date: date,
          description: description,
          type: type,
          sourceId: sourceId,
          destinationId: destinationId,
          sourceName: sourceName,
          destinationName: destinationName,
        ),
      ],
    ),
  );
}

void main() {
  group('generateRecurrenceDatesInRange', () {
    test(
      'genera fechas mensuales incluso con active=false y ajusta fin de febrero',
      () {
        final RecurrenceRead rec = _makeRec(
          id: '1',
          title: 'Alquiler',
          type: RecurrenceTransactionType.withdrawal,
          amount: '850.00',
          firstDate: DateTime(2026, 1, 31),
          repType: RecurrenceRepetitionType.monthly,
          moment: '31',
          active: false,
        );

        final List<DateTime> feb = generateRecurrenceDatesInRange(
          rec,
          DateTime(2026, 2, 1),
          DateTime(2026, 2, 28),
        );
        expect(feb, <DateTime>[DateTime(2026, 2, 28)]);
      },
    );

    test(
      'aplica política de fin de semana (viernes anterior y lunes siguiente)',
      () {
        // 2026-08-01 es sábado
        final RecurrenceRead prevFriday = _makeRec(
          id: '2',
          title: 'Nómina',
          type: RecurrenceTransactionType.deposit,
          amount: '2000.00',
          firstDate: DateTime(2026, 7, 1),
          repType: RecurrenceRepetitionType.monthly,
          moment: '1',
          weekend: 3,
        );
        final List<DateTime> julDates = generateRecurrenceDatesInRange(
          prevFriday,
          DateTime(2026, 7, 1),
          DateTime(2026, 7, 31),
        );
        // 1 jul y 1 ago movido a viernes 31 jul
        expect(julDates, <DateTime>[
          DateTime(2026, 7, 1),
          DateTime(2026, 7, 31),
        ]);

        final RecurrenceRead nextMonday = _makeRec(
          id: '3',
          title: 'Recibo',
          type: RecurrenceTransactionType.withdrawal,
          amount: '50.00',
          firstDate: DateTime(2026, 8, 1),
          repType: RecurrenceRepetitionType.monthly,
          moment: '1',
          weekend: 4,
        );
        final List<DateTime> augDates = generateRecurrenceDatesInRange(
          nextMonday,
          DateTime(2026, 8, 1),
          DateTime(2026, 8, 31),
        );
        expect(augDates, <DateTime>[DateTime(2026, 8, 3)]);
      },
    );

    test('soporta semanal, ndom, anual y límite nrOfRepetitions', () {
      final RecurrenceRead weekly = _makeRec(
        id: '4',
        title: 'Compra semanal',
        type: RecurrenceTransactionType.withdrawal,
        amount: '60.00',
        firstDate: DateTime(2026, 3, 2), // lunes
        repType: RecurrenceRepetitionType.weekly,
        moment: '1',
        nrOfRepetitions: 2,
      );
      final List<DateTime> wDates = generateRecurrenceDatesInRange(
        weekly,
        DateTime(2026, 3, 1),
        DateTime(2026, 3, 31),
      );
      expect(wDates, <DateTime>[DateTime(2026, 3, 2), DateTime(2026, 3, 9)]);

      // 2º miércoles de marzo 2026 = 11 marzo
      final RecurrenceRead ndom = _makeRec(
        id: '5',
        title: 'Clase',
        type: RecurrenceTransactionType.withdrawal,
        amount: '30.00',
        firstDate: DateTime(2026, 1, 1),
        repType: RecurrenceRepetitionType.ndom,
        moment: '2,3',
      );
      expect(
        generateRecurrenceDatesInRange(
          ndom,
          DateTime(2026, 3, 1),
          DateTime(2026, 3, 31),
        ),
        <DateTime>[DateTime(2026, 3, 11)],
      );

      final RecurrenceRead yearly = _makeRec(
        id: '6',
        title: 'Seguro coche',
        type: RecurrenceTransactionType.withdrawal,
        amount: '420.00',
        firstDate: DateTime(2025, 5, 15),
        repType: RecurrenceRepetitionType.yearly,
        moment: '2025-05-15',
      );
      expect(
        generateRecurrenceDatesInRange(
          yearly,
          DateTime(2026, 5, 1),
          DateTime(2026, 5, 31),
        ),
        <DateTime>[DateTime(2026, 5, 15)],
      );
    });
  });

  group('computeRecurrenceMonthForecast', () {
    test(
      'concilia movimientos reales en ventana de fecha/importe y separa pendientes',
      () {
        final List<RecurrenceRead> recs = <RecurrenceRead>[
          _makeRec(
            id: 'r1',
            title: 'Nómina',
            type: RecurrenceTransactionType.deposit,
            amount: '2400.00',
            firstDate: DateTime(2026, 1, 25),
            repType: RecurrenceRepetitionType.monthly,
            moment: '25',
            sourceId: '10',
            destinationId: '1',
          ),
          _makeRec(
            id: 'r2',
            title: 'Alquiler',
            type: RecurrenceTransactionType.withdrawal,
            amount: '900.00',
            firstDate: DateTime(2026, 1, 5),
            repType: RecurrenceRepetitionType.monthly,
            moment: '5',
            sourceId: '1',
            destinationId: '20',
          ),
          _makeRec(
            id: 'r3',
            title: 'Ahorro mensual',
            type: RecurrenceTransactionType.transfer,
            amount: '300.00',
            firstDate: DateTime(2026, 1, 15),
            repType: RecurrenceRepetitionType.monthly,
            moment: '15',
            sourceId: '1',
            destinationId: '2',
          ),
        ];

        final List<TransactionRead> txs = <TransactionRead>[
          _makeTx(
            id: 't1',
            type: TransactionTypeProperty.withdrawal,
            amount: '900.00',
            date: DateTime(2026, 6, 4),
            description: 'Pago Alquiler Junio',
            sourceId: '1',
            destinationId: '20',
          ),
        ];

        final RecurrenceMonthForecast forecast = computeRecurrenceMonthForecast(
          recurrences: recs,
          realTransactions: txs,
          year: 2026,
          month: 6,
          now: DateTime(2026, 6, 10),
        );

        expect(forecast.matchedCount, 1);
        expect(forecast.pendingCount, 2);
        expect(forecast.overdueCount, 0);
        expect(forecast.matchedExpense, closeTo(900.0, 0.001));
        expect(forecast.pendingExpense, closeTo(0.0, 0.001));
        expect(forecast.pendingIncome, closeTo(2400.0, 0.001));
        expect(forecast.pendingTransfer, closeTo(300.0, 0.001));
        expect(
          forecast.occurrences.first.status,
          RecurrenceOccurrenceStatus.matched,
        );
        expect(forecast.occurrences.first.matchedTransaction?.id, 't1');
      },
    );

    test(
      'deduplica gastos recurrentes ya cubiertos por una factura pendiente',
      () {
        final RecurrenceRead rec = _makeRec(
          id: 'r1',
          title: 'Netflix',
          type: RecurrenceTransactionType.withdrawal,
          amount: '15.99',
          firstDate: DateTime(2026, 1, 20),
          repType: RecurrenceRepetitionType.monthly,
          moment: '20',
          subscriptionId: 'bill-42',
        );
        final BillRead bill = BillRead(
          id: 'bill-42',
          type: 'bills',
          attributes: BillProperties(
            name: 'Netflix',
            amountMin: '15.99',
            amountMax: '15.99',
            date: DateTime(2026, 1, 20),
            repeatFreq: BillRepeatFrequency.monthly,
            active: true,
            payDates: <DateTime>[DateTime(2026, 6, 20)],
            nextExpectedMatch: DateTime(2026, 6, 20),
          ),
        );

        final RecurrenceMonthForecast forecast = computeRecurrenceMonthForecast(
          recurrences: <RecurrenceRead>[rec],
          realTransactions: const <TransactionRead>[],
          year: 2026,
          month: 6,
          activeBills: <BillRead>[bill],
          now: DateTime(2026, 6, 10),
        );

        expect(forecast.pendingExpense, closeTo(15.99, 0.001));
        expect(forecast.pendingExpenseExcludingBills, closeTo(0.0, 0.001));
        expect(forecast.occurrences.first.coveredByBill, isTrue);
      },
    );
  });

  group('RecurrenceInitialDraft.fromTransaction', () {
    test(
      'calcula próxima fecha estrictamente posterior a hoy y conserva cuentas',
      () {
        final TransactionRead tx = _makeTx(
          id: 'tx1',
          type: TransactionTypeProperty.deposit,
          amount: '2150.50',
          date: DateTime(2026, 5, 10),
          description: 'Nómina Mayo',
          sourceId: 'rev-1',
          sourceName: 'Empresa SA',
          destinationId: 'asset-1',
          destinationName: 'Cuenta Principal',
        );

        final RecurrenceInitialDraft? draft =
            RecurrenceInitialDraft.fromTransaction(
              tx,
              now: DateTime(2026, 6, 10),
            );

        expect(draft, isNotNull);
        expect(draft!.type, RecurrenceTransactionType.deposit);
        expect(draft.title, 'Empresa SA');
        expect(draft.amount, closeTo(2150.50, 0.001));
        expect(draft.moment, '10');
        // Como hoy es 10 de junio, la siguiente fecha estrictamente posterior es 10 de julio
        expect(draft.firstDate, DateTime(2026, 7, 10));
        expect(draft.sourceId, 'rev-1');
        expect(draft.destinationId, 'asset-1');
      },
    );
  });
}
