import 'package:flutter_test/flutter_test.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/services/asset_reconciliation_service.dart';
import 'package:vibenance/services/ine_ipv_service.dart';
import 'package:vibenance/services/mivau_valuation_service.dart';

AccountRead _makeAccount({
  required String id,
  required String name,
  required ShortAccountTypeProperty type,
  String? currencyCode = 'EUR',
  String? currencyId = '1',
}) {
  return AccountRead(
    id: id,
    type: 'accounts',
    attributes: AccountProperties(
      name: name,
      type: type,
      currencyCode: currencyCode,
      currencyId: currencyId,
      currencyDecimalPlaces: 2,
    ),
  );
}

void main() {
  group('IneIpvService', () {
    test('catalog contains Nacional + 19 CCAA/cities with valid series', () {
      expect(IneIpvService.regions.length, 20);
      final Set<String> codes = IneIpvService.regions
          .map((IpvRegion r) => r.code)
          .toSet();
      expect(codes.length, 20);
      for (final IpvRegion r in IneIpvService.regions) {
        expect(r.generalSeries, startsWith('IPV'));
        expect(r.newSeries, startsWith('IPV'));
        expect(r.usedSeries, startsWith('IPV'));
      }
    });

    test('parseSeriesResponse parses, filters secret/invalid, and sorts', () {
      const String rawJson = '''
      {
        "COD": "IPV1209",
        "Nombre": "Nacional. General. Índice. ",
        "Data": [
          {"Fecha": 1782856800000, "FK_Periodo": 21, "Anyo": 2026, "Valor": 114.039, "Secreto": false},
          {"Fecha": 1743458400000, "FK_Periodo": 20, "Anyo": 2025, "Valor": 99.043, "Secreto": false},
          {"Fecha": 1751320800000, "FK_Periodo": 21, "Anyo": 2025, "Valor": 101.937, "Secreto": true},
          {"Fecha": 1759269600000, "FK_Periodo": 99, "Anyo": 2025, "Valor": 103.805, "Secreto": false}
        ]
      }
      ''';

      final List<IpvQuarterPoint> points = IneIpvService.parseSeriesResponse(
        rawJson,
      );
      expect(points.length, 2);
      expect(points.first.label, 'T2 2025');
      expect(points.first.value, 99.043);
      expect(points.last.label, 'T3 2026');
      expect(points.last.value, 114.039);
    });

    test('estimateFromPoints calculates exact revaluation and note', () {
      final List<IpvQuarterPoint> points = <IpvQuarterPoint>[
        const IpvQuarterPoint(year: 2025, quarter: 2, value: 99.043),
        const IpvQuarterPoint(year: 2026, quarter: 3, value: 114.039),
      ];
      final IpvValuationEstimate est = IneIpvService.estimateFromPoints(
        region: IneIpvService.regionByCode('ES'),
        housingType: IpvHousingType.general,
        baseValue: 251870.40,
        baseDate: DateTime(2025, 4, 25),
        points: points,
      );

      expect(est.usedNearestBase, isFalse);
      expect(est.basePoint.label, 'T2 2025');
      expect(est.latestPoint.label, 'T3 2026');
      expect(est.variationPct, closeTo(15.1409, 0.001));
      expect(est.estimatedValue, closeTo(290005.82, 0.05));
      expect(est.diffAmount, greaterThan(38000));
      expect(est.buildNote('€'), contains('IPV1209'));
      expect(est.buildNote('€'), contains('T2 2025'));
      expect(est.buildNote('€'), contains('T3 2026'));
    });

    test(
      'estimateFromPoints falls back to nearest quarter when out of range',
      () {
        final List<IpvQuarterPoint> points = <IpvQuarterPoint>[
          const IpvQuarterPoint(year: 2024, quarter: 1, value: 100.0),
          const IpvQuarterPoint(year: 2025, quarter: 1, value: 95.0),
        ];
        final IpvValuationEstimate est = IneIpvService.estimateFromPoints(
          region: IneIpvService.regionByCode('MD'),
          housingType: IpvHousingType.segundaMano,
          baseValue: 200000.0,
          baseDate: DateTime(2020, 9, 11),
          points: points,
        );

        expect(est.usedNearestBase, isTrue);
        expect(est.basePoint.label, 'T1 2024');
        expect(est.variationPct, closeTo(-5.0, 0.0001));
        expect(est.estimatedValue, 190000.0);
        expect(est.diffAmount, -10000.0);
      },
    );
  });

  group('AssetReconciliationService', () {
    test(
      'selectReconciliationAccount prefers name match, then currency match',
      () {
        final AccountRead asset = _makeAccount(
          id: '1846',
          name: 'Vivienda habitual',
          type: ShortAccountTypeProperty.asset,
          currencyCode: 'EUR',
        );
        final AccountRead otherEur = _makeAccount(
          id: '1900',
          name: 'Cuenta corriente reconciliación (EUR)',
          type: ShortAccountTypeProperty.reconciliation,
          currencyCode: 'EUR',
        );
        final AccountRead matchingEur = _makeAccount(
          id: '1907',
          name: 'Vivienda habitual reconciliación (EUR)',
          type: ShortAccountTypeProperty.reconciliation,
          currencyCode: 'EUR',
        );
        final AccountRead usdRec = _makeAccount(
          id: '1908',
          name: 'Vivienda habitual reconciliación (USD)',
          type: ShortAccountTypeProperty.reconciliation,
          currencyCode: 'USD',
          currencyId: '2',
        );

        final AccountRead? selected =
            AssetReconciliationService.selectReconciliationAccount(
              assetAccount: asset,
              reconciliationAccounts: <AccountRead>[
                usdRec,
                otherEur,
                matchingEur,
              ],
            );
        expect(selected?.id, '1907');

        final AccountRead? fallback =
            AssetReconciliationService.selectReconciliationAccount(
              assetAccount: asset,
              reconciliationAccounts: <AccountRead>[usdRec, otherEur],
            );
        expect(fallback?.id, '1900');

        final AccountRead? none =
            AssetReconciliationService.selectReconciliationAccount(
              assetAccount: asset,
              reconciliationAccounts: <AccountRead>[usdRec],
            );
        expect(none, isNull);
      },
    );

    test(
      'buildPayload sets correct direction for revaluation and devaluation',
      () {
        final ReconciliationPayload? reval =
            AssetReconciliationService.buildPayload(
              assetAccountId: '1846',
              reconciliationAccountId: '1907',
              currentBalance: 176348.27,
              targetBalance: 251870.40,
            );
        expect(reval, isNotNull);
        expect(reval!.isRevaluation, isTrue);
        expect(reval.sourceId, '1907');
        expect(reval.destinationId, '1846');
        expect(reval.amount, '75522.13');

        final ReconciliationPayload? deval =
            AssetReconciliationService.buildPayload(
              assetAccountId: '1846',
              reconciliationAccountId: '1907',
              currentBalance: 250000.00,
              targetBalance: 235000.50,
            );
        expect(deval, isNotNull);
        expect(deval!.isRevaluation, isFalse);
        expect(deval.sourceId, '1846');
        expect(deval.destinationId, '1907');
        expect(deval.amount, '14999.50');

        final ReconciliationPayload? noChange =
            AssetReconciliationService.buildPayload(
              assetAccountId: '1846',
              reconciliationAccountId: '1907',
              currentBalance: 250000.00,
              targetBalance: 250000.001,
            );
        expect(noChange, isNull);
      },
    );

    test('buildWebReconcileUri strips /api and builds reconcile route', () {
      final Uri? uri = AssetReconciliationService.buildWebReconcileUri(
        Uri.parse('https://firefly.example.com/api'),
        '1846',
      );
      expect(
        uri.toString(),
        'https://firefly.example.com/accounts/reconcile/1846',
      );
      expect(
        AssetReconciliationService.buildWebReconcileUri(null, '1846'),
        isNull,
      );
    });

    test(
      'estimateAnnualRate computes compound depreciation and appreciation',
      () {
        final AnnualRateEstimate dep =
            AssetReconciliationService.estimateAnnualRate(
              baseValue: 20000.0,
              annualRatePct: -10.0,
              baseDate: DateTime(2025, 1, 1),
              targetDate: DateTime(2026, 1, 1),
            );
        expect(dep.elapsedDays, 365);
        expect(dep.estimatedValue, closeTo(18001.29, 0.5));
        expect(dep.diffAmount, lessThan(0));
        expect(dep.buildNote('€'), contains('-10.0%/año'));

        final AnnualRateEstimate app =
            AssetReconciliationService.estimateAnnualRate(
              baseValue: 10000.0,
              annualRatePct: 5.0,
              baseDate: DateTime(2024, 1, 1),
              targetDate: DateTime(2026, 1, 1),
            );
        expect(app.estimatedValue, closeTo(11025.0, 2.0));
        expect(app.diffAmount, greaterThan(1000));

        final AnnualRateEstimate sameDay =
            AssetReconciliationService.estimateAnnualRate(
              baseValue: 10000.0,
              annualRatePct: -15.0,
              baseDate: DateTime(2026, 5, 10),
              targetDate: DateTime(2026, 5, 10),
            );
        expect(sameDay.elapsedDays, 0);
        expect(sameDay.estimatedValue, 10000.0);
        expect(sameDay.diffAmount, 0.0);
      },
    );
  });

  group('MivauValuationService', () {
    test('catalog contains Nacional + 52 provinces with unique codes', () {
      expect(MivauValuationService.provinces.length, 53);
      final Set<String> codes = MivauValuationService.provinces
          .map((MivauProvince p) => p.code)
          .toSet();
      expect(codes.length, 53);
    });

    test('parseCsv strips BOM, filters non-province/zero rows, and sorts', () {
      const String csv =
          '\uFEFFNIVEL_TERRITORIAL;COD_CCAA;NOM_CCAA;COD_PROV;NOM_PROV;ANIO;TRIMESTRE;VALOR_TASADO_EUR_M2\r\n'
          'PROVINCIA;13;Madrid;28;Madrid;2026;2;3650.5\r\n'
          'PROVINCIA;13;Madrid;28;Madrid;2025;2;3200.0\r\n'
          'PROVINCIA;13;Madrid;28;Madrid;1995;1;0\r\n'
          'CCAA;00;Nacional;;;2026;1;2315.7\r\n';
      final Map<String, List<MivauQuarterPoint>> parsed =
          MivauValuationService.parseCsv(csv);
      expect(parsed.keys, <String>['28']);
      expect(parsed['28']!.length, 2);
      expect(parsed['28']!.first.label, 'T2 2025');
      expect(parsed['28']!.first.eurPerM2, 3200.0);
      expect(parsed['28']!.last.label, 'T2 2026');
      expect(parsed['28']!.last.eurPerM2, 3650.5);
    });

    test('estimateFromPoints computes provincial variation and note', () {
      final List<MivauQuarterPoint> pts = <MivauQuarterPoint>[
        const MivauQuarterPoint(year: 2025, quarter: 2, eurPerM2: 3200.0),
        const MivauQuarterPoint(year: 2026, quarter: 2, eurPerM2: 3520.0),
      ];
      final MivauValuationEstimate est =
          MivauValuationService.estimateFromPoints(
            province: MivauValuationService.provinceByCode('28'),
            baseValue: 250000.0,
            baseDate: DateTime(2025, 4, 25),
            points: pts,
          );
      expect(est.usedNearestBase, isFalse);
      expect(est.variationPct, closeTo(10.0, 0.0001));
      expect(est.estimatedValue, 275000.0);
      expect(est.diffAmount, 25000.0);
      expect(est.buildNote('€'), contains('Madrid'));
      expect(est.buildNote('€'), contains('3200.0 €/m²'));
      expect(est.buildNote('€'), contains('3520.0 €/m²'));
    });
  });
}
