import 'package:flutter_test/flutter_test.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/bills/bill_helpers.dart';

BillRead _makeBill({
  String id = '1',
  String name = 'Netflix',
  String amountMin = '12.99',
  String amountMax = '12.99',
  String? amountAvg,
  BillRepeatFrequency repeatFreq = BillRepeatFrequency.monthly,
  int skip = 0,
  bool active = true,
  DateTime? nextExpectedMatch,
  List<DateTime>? payDates,
  List<BillProperties$PaidDates$Item>? paidDates,
}) {
  return BillRead(
    id: id,
    type: 'bills',
    attributes: BillProperties(
      name: name,
      amountMin: amountMin,
      amountMax: amountMax,
      amountAvg: amountAvg,
      repeatFreq: repeatFreq,
      skip: skip,
      active: active,
      nextExpectedMatch: nextExpectedMatch,
      payDates: payDates,
      paidDates: paidDates,
    ),
  );
}

void main() {
  group('billPeriodStatus', () {
    final DateTime now = DateTime(2026, 12, 10);

    test('returns inactive when active is false', () {
      final BillRead b = _makeBill(active: false);
      expect(billPeriodStatus(b, now: now), BillPeriodStatus.inactive);
    });

    test('returns paid when paidDates is non-empty', () {
      final BillRead b = _makeBill(
        paidDates: <BillProperties$PaidDates$Item>[
          BillProperties$PaidDates$Item(
            date: DateTime(2026, 12, 5),
            amount: '12.99',
          ),
        ],
      );
      expect(billPeriodStatus(b, now: now), BillPeriodStatus.paid);
      expect(billPaidAmountInPeriod(b), closeTo(12.99, 0.001));
    });

    test('returns dueSoon when expected within 5 days', () {
      final BillRead b = _makeBill(nextExpectedMatch: DateTime(2026, 12, 14));
      expect(billPeriodStatus(b, now: now), BillPeriodStatus.dueSoon);
    });

    test('returns expected when expected after 5 days', () {
      final BillRead b = _makeBill(nextExpectedMatch: DateTime(2026, 12, 22));
      expect(billPeriodStatus(b, now: now), BillPeriodStatus.expected);
    });

    test(
      'returns notExpected when nextExpectedMatch is null even if payDates has a future date outside period',
      () {
        final BillRead b = _makeBill(
          repeatFreq: BillRepeatFrequency.yearly,
          payDates: <DateTime>[DateTime(2027, 11, 25)],
          nextExpectedMatch: null,
        );
        expect(billPeriodStatus(b, now: now), BillPeriodStatus.notExpected);
        expect(billNextDateInPeriod(b), isNull);
        expect(billNextUpcomingDate(b), DateTime(2027, 11, 25));
      },
    );

    test('returns notExpected when no paid or pay dates in period', () {
      final BillRead b = _makeBill(payDates: <DateTime>[]);
      expect(billPeriodStatus(b, now: now), BillPeriodStatus.notExpected);
    });
  });

  group('monthly & annual equivalents', () {
    test('normalizes monthly, quarterly, half-year, yearly and weekly', () {
      expect(
        billMonthlyEquivalent(
          _makeBill(
            amountMin: '10',
            amountMax: '10',
            repeatFreq: BillRepeatFrequency.monthly,
          ),
        ),
        closeTo(10.0, 0.01),
      );
      expect(
        billMonthlyEquivalent(
          _makeBill(
            amountMin: '90',
            amountMax: '90',
            repeatFreq: BillRepeatFrequency.quarterly,
          ),
        ),
        closeTo(30.0, 0.01),
      );
      expect(
        billMonthlyEquivalent(
          _makeBill(
            amountMin: '120',
            amountMax: '120',
            repeatFreq: BillRepeatFrequency.halfYear,
          ),
        ),
        closeTo(20.0, 0.01),
      );
      expect(
        billMonthlyEquivalent(
          _makeBill(
            amountMin: '120',
            amountMax: '120',
            repeatFreq: BillRepeatFrequency.yearly,
          ),
        ),
        closeTo(10.0, 0.01),
      );
      expect(
        billAnnualEquivalent(
          _makeBill(
            amountMin: '10',
            amountMax: '10',
            repeatFreq: BillRepeatFrequency.weekly,
          ),
        ),
        closeTo(520.0, 0.01),
      );
    });

    test('accounts for skip cycles and inactive bills', () {
      expect(
        billMonthlyEquivalent(
          _makeBill(
            amountMin: '60',
            amountMax: '60',
            repeatFreq: BillRepeatFrequency.monthly,
            skip: 1,
          ),
        ),
        closeTo(30.0, 0.01),
      );
      expect(billMonthlyEquivalent(_makeBill(active: false)), 0.0);
    });
  });

  group('buildBillApiPayload (Firefly III 6.7+ compatibility)', () {
    test(
      'POST includes currency and omits empty notes/group/optional dates',
      () {
        final Map<String, dynamic> payload = buildBillApiPayload(
          isEditing: false,
          name: ' Fibra ',
          amountMin: 30,
          amountMax: 30,
          date: DateTime(2026, 12, 1),
          repeatFreq: BillRepeatFrequency.monthly,
          currencyId: '1',
          currencyCode: 'EUR',
          notes: '   ',
          objectGroupTitle: '',
        );
        expect(payload['name'], 'Fibra');
        expect(payload['amount_min'], '30.00');
        expect(payload['amount_max'], '30.00');
        expect(payload['date'], '2026-12-01');
        expect(payload['repeat_freq'], 'monthly');
        expect(payload['currency_id'], '1');
        expect(payload['currency_code'], 'EUR');
        expect(payload.containsKey('notes'), isFalse);
        expect(payload.containsKey('object_group_title'), isFalse);
        expect(payload.containsKey('end_date'), isFalse);
        expect(payload.containsKey('extension_date'), isFalse);
      },
    );

    test(
      'PUT omits currency_id/code and null dates to satisfy Firefly III 6.7 UpdateRequest',
      () {
        final Map<String, dynamic> payload = buildBillApiPayload(
          isEditing: true,
          name: 'Luz',
          amountMin: 40,
          amountMax: 75.5,
          date: DateTime(2026, 1, 15),
          repeatFreq: BillRepeatFrequency.monthly,
          currencyId: '1',
          currencyCode: 'EUR',
          notes: '',
          objectGroupTitle: '',
        );
        expect(payload.containsKey('currency_id'), isFalse);
        expect(payload.containsKey('currency_code'), isFalse);
        expect(payload.containsKey('end_date'), isFalse);
        expect(payload.containsKey('extension_date'), isFalse);
        expect(payload.containsKey('notes'), isTrue);
        expect(payload['notes'], isNull);
        expect(payload['object_group_title'], '');
      },
    );

    test(
      'PUT includes explicit null when clearing end_date or extension_date',
      () {
        final Map<String, dynamic> payload = buildBillApiPayload(
          isEditing: true,
          name: 'Contabo',
          amountMin: 10,
          amountMax: 10,
          date: DateTime(2026, 1, 1),
          repeatFreq: BillRepeatFrequency.monthly,
          clearEndDate: true,
          clearExtensionDate: true,
        );
        expect(payload.containsKey('end_date'), isTrue);
        expect(payload['end_date'], isNull);
        expect(payload.containsKey('extension_date'), isTrue);
        expect(payload['extension_date'], isNull);
      },
    );
  });

  group('formatFireflyValidationError', () {
    test('extracts Laravel errors map cleanly', () {
      const String raw =
          '{"message":"The given data was invalid.","errors":{"name":["This name is already in use."],"amount_min":["Must be positive."]}}';
      final String formatted = formatFireflyValidationError(raw, 'Fallback');
      expect(formatted, contains('This name is already in use.'));
      expect(formatted, contains('Must be positive.'));
    });

    test(
      'isFireflyBillDateClearError detects upstream 422 on end/extension date',
      () {
        const String raw =
            '{"message":"The extension date field must be a valid date.","errors":{"extension_date":["The extension date field must be a valid date."]}}';
        expect(isFireflyBillDateClearError(raw), isTrue);
        const String other =
            '{"message":"Invalid","errors":{"name":["Already taken"],"extension_date":["Invalid"]}}';
        expect(isFireflyBillDateClearError(other), isFalse);
      },
    );
  });

  group('Rule helpers', () {
    test('normalizeRuleTriggerValue converts decimal commas on amounts', () {
      expect(
        normalizeRuleTriggerValue(RuleTriggerKeyword.amountMore, ' 12,50 '),
        '12.50',
      );
      expect(
        normalizeRuleTriggerValue(
          RuleTriggerKeyword.descriptionContains,
          ' Netflix, Inc. ',
        ),
        'Netflix, Inc.',
      );
    });

    test('ruleTriggersSummary formats active and negated triggers', () {
      const RuleRead rule = RuleRead(
        id: '10',
        type: 'rules',
        links: ObjectLink(),
        attributes: Rule(
          title: 'Factura: Netflix',
          ruleGroupId: '1',
          trigger: RuleTriggerType.storeJournal,
          strict: false,
          active: true,
          triggers: <RuleTrigger>[
            RuleTrigger(
              type: RuleTriggerKeyword.descriptionContains,
              value: 'NETFLIX',
              active: true,
            ),
            RuleTrigger(
              type: RuleTriggerKeyword.toAccountContains,
              value: 'REFUND',
              prohibited: true,
              active: true,
            ),
            RuleTrigger(
              type: RuleTriggerKeyword.notesContains,
              value: 'ignored',
              active: false,
            ),
          ],
          actions: <RuleAction>[],
        ),
      );
      expect(
        ruleTriggersSummary(rule),
        'Descripción contiene "NETFLIX" · NO Comercio contiene "REFUND"',
      );
    });

    test('buildRuleApiPayload produces valid Firefly III payload', () {
      final Map<String, dynamic> payload = buildRuleApiPayload(
        title: ' Factura: Luz ',
        ruleGroupId: '2',
        strict: true,
        active: false,
        description: 'Regla mensual',
        triggers: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'description_contains',
            'value': 'IBERDROLA',
            'active': true,
          },
        ],
        actions: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'link_to_bill',
            'value': 'Luz',
            'active': true,
          },
        ],
      );
      expect(payload['title'], 'Factura: Luz');
      expect(payload['rule_group_id'], '2');
      expect(payload['strict'], isTrue);
      expect(payload['active'], isFalse);
      expect(payload['description'], 'Regla mensual');
      expect(payload['trigger'], 'store-journal');
      expect((payload['triggers'] as List<dynamic>).length, 1);
      expect((payload['actions'] as List<dynamic>).length, 1);
    });
  });

  group('Group stats & filtering', () {
    BillRead groupedBill({
      required String id,
      required String name,
      String? group,
      required String amount,
      BillRepeatFrequency freq = BillRepeatFrequency.monthly,
      bool active = true,
      DateTime? paidDate,
      DateTime? nextExpected,
    }) => BillRead(
      id: id,
      type: 'bills',
      attributes: BillProperties(
        name: name,
        objectGroupTitle: group,
        amountMin: amount,
        amountMax: amount,
        amountAvg: amount,
        repeatFreq: freq,
        active: active,
        paidDates: paidDate != null
            ? <BillProperties$PaidDates$Item>[
                BillProperties$PaidDates$Item(date: paidDate, amount: amount),
              ]
            : <BillProperties$PaidDates$Item>[],
        nextExpectedMatch: nextExpected,
      ),
    );

    test('billGroupKey normalizes empty/null to kUngroupedBillKey', () {
      expect(
        billGroupKey(
          groupedBill(id: '1', name: 'Luz', group: ' Hogar ', amount: '50'),
        ),
        'Hogar',
      );
      expect(
        billGroupKey(
          groupedBill(id: '2', name: 'Otro', group: '   ', amount: '10'),
        ),
        kUngroupedBillKey,
      );
      expect(
        billGroupKey(groupedBill(id: '3', name: 'Sin', amount: '10')),
        kUngroupedBillKey,
      );
      expect(billGroupDisplayName(kUngroupedBillKey, 'Sin grupo'), 'Sin grupo');
      expect(billGroupDisplayName('Hogar', 'Sin grupo'), 'Hogar');
    });

    test(
      'computeBillGroupStats aggregates, sorts and reconciles with global totals',
      () {
        final DateTime now = DateTime(2026, 12, 10);
        final List<BillRead> bills = <BillRead>[
          groupedBill(
            id: '1',
            name: 'Luz',
            group: 'Hogar',
            amount: '80',
            paidDate: DateTime(2026, 12, 5),
          ),
          groupedBill(
            id: '2',
            name: 'Internet',
            group: 'Hogar',
            amount: '40',
            nextExpected: DateTime(2026, 12, 20),
          ),
          groupedBill(
            id: '3',
            name: 'Streaming',
            group: 'Ocio',
            amount: '15',
            paidDate: DateTime(2026, 12, 2),
          ),
          groupedBill(
            id: '4',
            name: 'Pausada',
            group: 'Ocio',
            amount: '100',
            active: false,
          ),
          groupedBill(
            id: '5',
            name: 'Seguro anual',
            amount: '240',
            freq: BillRepeatFrequency.yearly,
          ),
        ];

        final List<BillGroupStats> groups = computeBillGroupStats(
          bills,
          ungroupedLabel: 'Sin grupo',
          now: now,
        );
        final BillGroupStats global = computeBillAggregateStats(
          bills,
          now: now,
        );

        expect(groups.length, 3);
        // Orden por equivalente mensual desc: Hogar (120) > Sin grupo (20) > Ocio (15)
        expect(groups[0].key, 'Hogar');
        expect(groups[0].activeCount, 2);
        expect(groups[0].paidCount, 1);
        expect(groups[0].pendingCount, 1);
        expect(groups[0].paidTotal, closeTo(80, 0.01));
        expect(groups[0].pendingTotal, closeTo(40, 0.01));
        expect(groups[0].monthlyEquivTotal, closeTo(120, 0.01));
        expect(groups[0].annualEquivTotal, closeTo(1440, 0.01));
        expect(groups[0].progress, closeTo(80 / 120, 0.001));

        expect(groups[1].key, kUngroupedBillKey);
        expect(groups[1].label, 'Sin grupo');
        expect(groups[1].monthlyEquivTotal, closeTo(20, 0.01));
        expect(groups[1].periodTotal, 0);

        expect(groups[2].key, 'Ocio');
        expect(groups[2].totalCount, 2);
        expect(groups[2].activeCount, 1);
        expect(groups[2].monthlyEquivTotal, closeTo(15, 0.01));

        // La suma de todos los grupos cuadra exactamente con el global
        final double sumMonthly = groups.fold<double>(
          0,
          (double s, BillGroupStats g) => s + g.monthlyEquivTotal,
        );
        final double sumPeriod = groups.fold<double>(
          0,
          (double s, BillGroupStats g) => s + g.periodTotal,
        );
        expect(sumMonthly, closeTo(global.monthlyEquivTotal, 0.001));
        expect(sumPeriod, closeTo(global.periodTotal, 0.001));
      },
    );
  });
}
