import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Tipo de vivienda disponible en el Índice de Precios de Vivienda (IPV) del INE.
enum IpvHousingType {
  general('General'),
  nueva('Vivienda nueva'),
  segundaMano('Segunda mano');

  const IpvHousingType(this.label);
  final String label;

  static IpvHousingType fromKey(String? key) {
    for (final IpvHousingType t in IpvHousingType.values) {
      if (t.name == key) return t;
    }
    return IpvHousingType.general;
  }
}

/// Comunidad Autónoma (o total nacional) con sus códigos de serie INE (tabla 80270).
class IpvRegion {
  const IpvRegion({
    required this.code,
    required this.name,
    required this.generalSeries,
    required this.newSeries,
    required this.usedSeries,
  });

  final String code;
  final String name;
  final String generalSeries;
  final String newSeries;
  final String usedSeries;

  String seriesFor(IpvHousingType type) {
    switch (type) {
      case IpvHousingType.general:
        return generalSeries;
      case IpvHousingType.nueva:
        return newSeries;
      case IpvHousingType.segundaMano:
        return usedSeries;
    }
  }
}

/// Punto trimestral del IPV publicado por el INE.
class IpvQuarterPoint {
  const IpvQuarterPoint({
    required this.year,
    required this.quarter,
    required this.value,
    this.timestampMs,
  });

  final int year;
  final int quarter; // 1..4
  final double value;
  final int? timestampMs;

  int get quarterKey => year * 4 + (quarter - 1);

  String get label => 'T$quarter $year';

  /// Convierte FK_Periodo del INE (19=T1, 20=T2, 21=T3, 22=T4) en trimestre 1..4.
  static int? quarterFromInePeriod(int? fkPeriodo) {
    switch (fkPeriodo) {
      case 19:
        return 1;
      case 20:
        return 2;
      case 21:
        return 3;
      case 22:
        return 4;
      default:
        return null;
    }
  }

  static int quarterFromMonth(int month) => ((month - 1) ~/ 3) + 1;
}

/// Resultado de la estimación de valor por IPV.
class IpvValuationEstimate {
  const IpvValuationEstimate({
    required this.region,
    required this.housingType,
    required this.seriesCode,
    required this.baseValue,
    required this.basePoint,
    required this.latestPoint,
    required this.variationPct,
    required this.estimatedValue,
    required this.diffAmount,
    required this.usedNearestBase,
  });

  final IpvRegion region;
  final IpvHousingType housingType;
  final String seriesCode;
  final double baseValue;
  final IpvQuarterPoint basePoint;
  final IpvQuarterPoint latestPoint;
  final double variationPct;
  final double estimatedValue;
  final double diffAmount;
  final bool usedNearestBase;

  /// Texto de nota auditable para guardar en la reconciliación de Firefly III.
  String buildNote(String currencySymbol) {
    final String sign = variationPct >= 0 ? '+' : '';
    return 'Estimación orientativa IPV INE (${region.name} · ${housingType.label}, serie $seriesCode)\n'
        'Valor base: ${baseValue.toStringAsFixed(2)} $currencySymbol (${basePoint.label}, índice ${basePoint.value.toStringAsFixed(3)})\n'
        'Último dato INE: ${latestPoint.label} (índice ${latestPoint.value.toStringAsFixed(3)})\n'
        'Variación acumulada: $sign${variationPct.toStringAsFixed(2)}% → ${estimatedValue.toStringAsFixed(2)} $currencySymbol';
  }
}

/// Cliente ligero para el Índice de Precios de Vivienda (IPV) del INE (API pública JSON).
class IneIpvService {
  static const String _baseUrl =
      'https://servicios.ine.es/wstempus/js/ES/DATOS_SERIE';
  static const String _prefRegionPrefix = 'vibenance_ipv_region_';
  static const String _prefTypePrefix = 'vibenance_ipv_type_';

  /// Catálogo completo de series de índice trimestral del IPV (tabla INE 80270).
  static const List<IpvRegion> regions = <IpvRegion>[
    IpvRegion(
      code: 'ES',
      name: 'Nacional (España)',
      generalSeries: 'IPV1209',
      newSeries: 'IPV1613',
      usedSeries: 'IPV1618',
    ),
    IpvRegion(
      code: 'AN',
      name: 'Andalucía',
      generalSeries: 'IPV1623',
      newSeries: 'IPV1628',
      usedSeries: 'IPV1633',
    ),
    IpvRegion(
      code: 'AR',
      name: 'Aragón',
      generalSeries: 'IPV1638',
      newSeries: 'IPV1643',
      usedSeries: 'IPV1648',
    ),
    IpvRegion(
      code: 'AS',
      name: 'Asturias',
      generalSeries: 'IPV1653',
      newSeries: 'IPV1658',
      usedSeries: 'IPV1663',
    ),
    IpvRegion(
      code: 'IB',
      name: 'Illes Balears',
      generalSeries: 'IPV1668',
      newSeries: 'IPV1524',
      usedSeries: 'IPV1529',
    ),
    IpvRegion(
      code: 'CN',
      name: 'Canarias',
      generalSeries: 'IPV1534',
      newSeries: 'IPV1539',
      usedSeries: 'IPV1544',
    ),
    IpvRegion(
      code: 'CB',
      name: 'Cantabria',
      generalSeries: 'IPV1549',
      newSeries: 'IPV1554',
      usedSeries: 'IPV1559',
    ),
    IpvRegion(
      code: 'CL',
      name: 'Castilla y León',
      generalSeries: 'IPV1564',
      newSeries: 'IPV1569',
      usedSeries: 'IPV1574',
    ),
    IpvRegion(
      code: 'CM',
      name: 'Castilla - La Mancha',
      generalSeries: 'IPV1579',
      newSeries: 'IPV1584',
      usedSeries: 'IPV1589',
    ),
    IpvRegion(
      code: 'CT',
      name: 'Cataluña',
      generalSeries: 'IPV1594',
      newSeries: 'IPV1382',
      usedSeries: 'IPV1387',
    ),
    IpvRegion(
      code: 'VC',
      name: 'Comunitat Valenciana',
      generalSeries: 'IPV1392',
      newSeries: 'IPV1397',
      usedSeries: 'IPV1402',
    ),
    IpvRegion(
      code: 'EX',
      name: 'Extremadura',
      generalSeries: 'IPV1407',
      newSeries: 'IPV1412',
      usedSeries: 'IPV1417',
    ),
    IpvRegion(
      code: 'GA',
      name: 'Galicia',
      generalSeries: 'IPV1422',
      newSeries: 'IPV1427',
      usedSeries: 'IPV1432',
    ),
    IpvRegion(
      code: 'MD',
      name: 'Comunidad de Madrid',
      generalSeries: 'IPV1437',
      newSeries: 'IPV1442',
      usedSeries: 'IPV1447',
    ),
    IpvRegion(
      code: 'MC',
      name: 'Región de Murcia',
      generalSeries: 'IPV1452',
      newSeries: 'IPV1457',
      usedSeries: 'IPV1462',
    ),
    IpvRegion(
      code: 'NC',
      name: 'Navarra',
      generalSeries: 'IPV1467',
      newSeries: 'IPV1472',
      usedSeries: 'IPV1477',
    ),
    IpvRegion(
      code: 'PV',
      name: 'País Vasco',
      generalSeries: 'IPV1482',
      newSeries: 'IPV1487',
      usedSeries: 'IPV1492',
    ),
    IpvRegion(
      code: 'RI',
      name: 'La Rioja',
      generalSeries: 'IPV1497',
      newSeries: 'IPV1502',
      usedSeries: 'IPV1507',
    ),
    IpvRegion(
      code: 'CE',
      name: 'Ceuta',
      generalSeries: 'IPV1512',
      newSeries: 'IPV1595',
      usedSeries: 'IPV1600',
    ),
    IpvRegion(
      code: 'ML',
      name: 'Melilla',
      generalSeries: 'IPV1517',
      newSeries: 'IPV1605',
      usedSeries: 'IPV1676',
    ),
  ];

  static final Map<String, List<IpvQuarterPoint>> _cache =
      <String, List<IpvQuarterPoint>>{};

  static IpvRegion regionByCode(String? code) {
    for (final IpvRegion r in regions) {
      if (r.code == code) return r;
    }
    return regions.first;
  }

  static Future<({IpvRegion region, IpvHousingType type})> loadPreferences(
    String accountId,
  ) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? rCode = prefs.getString('$_prefRegionPrefix$accountId');
    final String? tKey = prefs.getString('$_prefTypePrefix$accountId');
    return (region: regionByCode(rCode), type: IpvHousingType.fromKey(tKey));
  }

  static Future<void> savePreferences(
    String accountId,
    IpvRegion region,
    IpvHousingType type,
  ) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_prefRegionPrefix$accountId', region.code);
    await prefs.setString('$_prefTypePrefix$accountId', type.name);
  }

  /// Parsea la respuesta JSON de `DATOS_SERIE/{COD}` del INE.
  static List<IpvQuarterPoint> parseSeriesResponse(String jsonBody) {
    final dynamic decoded = jsonDecode(jsonBody);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Respuesta inesperada del INE');
    }
    final dynamic rawData = decoded['Data'];
    if (rawData is! List<dynamic>) {
      return <IpvQuarterPoint>[];
    }

    final List<IpvQuarterPoint> points = <IpvQuarterPoint>[];
    for (final dynamic item in rawData) {
      if (item is! Map<String, dynamic>) continue;
      if (item['Secreto'] == true) continue;
      final num? rawValor = item['Valor'] as num?;
      final int? anyo = (item['Anyo'] as num?)?.toInt();
      final int? fkPeriodo = (item['FK_Periodo'] as num?)?.toInt();
      final int? quarter = IpvQuarterPoint.quarterFromInePeriod(fkPeriodo);
      if (rawValor == null || anyo == null || quarter == null) continue;

      points.add(
        IpvQuarterPoint(
          year: anyo,
          quarter: quarter,
          value: rawValor.toDouble(),
          timestampMs: (item['Fecha'] as num?)?.toInt(),
        ),
      );
    }

    points.sort(
      (IpvQuarterPoint a, IpvQuarterPoint b) =>
          a.quarterKey.compareTo(b.quarterKey),
    );
    return points;
  }

  /// Descarga los últimos [nult] trimestres de una serie IPV del INE (con caché en memoria).
  static Future<List<IpvQuarterPoint>> fetchSeries(
    String seriesCode, {
    int nult = 80,
    http.Client? client,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _cache.containsKey(seriesCode)) {
      return _cache[seriesCode]!;
    }

    final http.Client httpClient = client ?? http.Client();
    final bool ownClient = client == null;
    try {
      final Uri uri = Uri.parse('$_baseUrl/$seriesCode?nult=$nult');
      final http.Response response = await httpClient
          .get(
            uri,
            headers: const <String, String>{'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        throw Exception('INE devolvió HTTP ${response.statusCode}');
      }

      final List<IpvQuarterPoint> points = parseSeriesResponse(response.body);
      if (points.isEmpty) {
        throw Exception('La serie $seriesCode del INE no devolvió datos');
      }
      _cache[seriesCode] = points;
      return points;
    } finally {
      if (ownClient) {
        httpClient.close();
      }
    }
  }

  /// Calcula la estimación de valoración desde [baseDate] hasta el último trimestre disponible.
  static IpvValuationEstimate estimateFromPoints({
    required IpvRegion region,
    required IpvHousingType housingType,
    required double baseValue,
    required DateTime baseDate,
    required List<IpvQuarterPoint> points,
  }) {
    if (points.isEmpty) {
      throw ArgumentError('No hay puntos IPV disponibles');
    }

    final List<IpvQuarterPoint> sorted = List<IpvQuarterPoint>.from(points)
      ..sort(
        (IpvQuarterPoint a, IpvQuarterPoint b) =>
            a.quarterKey.compareTo(b.quarterKey),
      );

    final int targetYear = baseDate.year;
    final int targetQuarter = IpvQuarterPoint.quarterFromMonth(baseDate.month);
    final int targetKey = targetYear * 4 + (targetQuarter - 1);

    IpvQuarterPoint? exactMatch;
    for (final IpvQuarterPoint p in sorted) {
      if (p.quarterKey == targetKey) {
        exactMatch = p;
        break;
      }
    }

    final bool usedNearestBase = exactMatch == null;
    IpvQuarterPoint basePoint = exactMatch ?? sorted.first;
    if (exactMatch == null) {
      int bestDist = (sorted.first.quarterKey - targetKey).abs();
      for (final IpvQuarterPoint p in sorted.skip(1)) {
        final int dist = (p.quarterKey - targetKey).abs();
        if (dist < bestDist) {
          bestDist = dist;
          basePoint = p;
        }
      }
    }

    final IpvQuarterPoint latestPoint = sorted.last;
    final double ratio = basePoint.value > 0
        ? (latestPoint.value / basePoint.value)
        : 1.0;
    final double variationPct = (ratio - 1.0) * 100.0;
    final double estimatedValue = double.parse(
      (baseValue * ratio).toStringAsFixed(2),
    );
    final double diffAmount = double.parse(
      (estimatedValue - baseValue).toStringAsFixed(2),
    );

    return IpvValuationEstimate(
      region: region,
      housingType: housingType,
      seriesCode: region.seriesFor(housingType),
      baseValue: baseValue,
      basePoint: basePoint,
      latestPoint: latestPoint,
      variationPct: variationPct,
      estimatedValue: estimatedValue,
      diffAmount: diffAmount,
      usedNearestBase: usedNearestBase,
    );
  }

  /// Consulta el INE y devuelve la estimación de valor para un inmueble.
  static Future<IpvValuationEstimate> estimate({
    required IpvRegion region,
    required IpvHousingType housingType,
    required double baseValue,
    required DateTime baseDate,
    http.Client? client,
    bool forceRefresh = false,
  }) async {
    final String code = region.seriesFor(housingType);
    final List<IpvQuarterPoint> points = await fetchSeries(
      code,
      client: client,
      forceRefresh: forceRefresh,
    );
    return estimateFromPoints(
      region: region,
      housingType: housingType,
      baseValue: baseValue,
      baseDate: baseDate,
      points: points,
    );
  }

  static void clearCache() => _cache.clear();
}
