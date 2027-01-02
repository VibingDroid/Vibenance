import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Provincia española (o total nacional) disponible en la estadística oficial
/// de valor tasado de la vivienda libre del MIVAU (`VDP006_01.csv`).
class MivauProvince {
  const MivauProvince({required this.code, required this.name});

  final String code;
  final String name;
}

/// Punto trimestral del valor tasado medio (€/m²) publicado por el MIVAU.
class MivauQuarterPoint {
  const MivauQuarterPoint({
    required this.year,
    required this.quarter,
    required this.eurPerM2,
  });

  final int year;
  final int quarter; // 1..4
  final double eurPerM2;

  int get quarterKey => year * 4 + (quarter - 1);

  String get label => 'T$quarter $year';

  static int quarterFromMonth(int month) => ((month - 1) ~/ 3) + 1;
}

/// Resultado de la estimación de valor por provincia (MIVAU).
class MivauValuationEstimate {
  const MivauValuationEstimate({
    required this.province,
    required this.baseValue,
    required this.basePoint,
    required this.latestPoint,
    required this.variationPct,
    required this.estimatedValue,
    required this.diffAmount,
    required this.usedNearestBase,
  });

  final MivauProvince province;
  final double baseValue;
  final MivauQuarterPoint basePoint;
  final MivauQuarterPoint latestPoint;
  final double variationPct;
  final double estimatedValue;
  final double diffAmount;
  final bool usedNearestBase;

  /// Nota auditable para guardar en la transacción de reconciliación de Firefly III.
  String buildNote(String currencySymbol) {
    final String sign = variationPct >= 0 ? '+' : '';
    return 'Estimación orientativa Valor Tasado MIVAU (${province.name})\n'
        'Valor base: ${baseValue.toStringAsFixed(2)} $currencySymbol (${basePoint.label}, ${basePoint.eurPerM2.toStringAsFixed(1)} €/m²)\n'
        'Último dato MIVAU: ${latestPoint.label} (${latestPoint.eurPerM2.toStringAsFixed(1)} €/m²)\n'
        'Variación acumulada: $sign${variationPct.toStringAsFixed(2)}% → ${estimatedValue.toStringAsFixed(2)} $currencySymbol';
  }
}

/// Cliente ligero para la serie abierta de Valor Tasado de la Vivienda del MIVAU
/// (Ministerio de Vivienda y Agenda Urbana, CSV oficial por provincia y trimestre).
class MivauValuationService {
  static const String csvUrl =
      'https://cdn.mivau.gob.es/portal-web-mivau/Datos_MIVAU/CSV/VDP006_01.csv';
  static const String _prefProvincePrefix = 'vibenance_mivau_prov_';

  /// Catálogo completo: Nacional + 52 provincias españolas (código INE de 2 dígitos).
  static const List<MivauProvince> provinces = <MivauProvince>[
    MivauProvince(code: '00', name: 'Nacional (España)'),
    MivauProvince(code: '01', name: 'Araba/Álava'),
    MivauProvince(code: '02', name: 'Albacete'),
    MivauProvince(code: '03', name: 'Alicante/Alacant'),
    MivauProvince(code: '04', name: 'Almería'),
    MivauProvince(code: '33', name: 'Asturias'),
    MivauProvince(code: '05', name: 'Ávila'),
    MivauProvince(code: '06', name: 'Badajoz'),
    MivauProvince(code: '07', name: 'Balears, Illes'),
    MivauProvince(code: '08', name: 'Barcelona'),
    MivauProvince(code: '48', name: 'Bizkaia'),
    MivauProvince(code: '09', name: 'Burgos'),
    MivauProvince(code: '10', name: 'Cáceres'),
    MivauProvince(code: '11', name: 'Cádiz'),
    MivauProvince(code: '39', name: 'Cantabria'),
    MivauProvince(code: '12', name: 'Castellón/Castelló'),
    MivauProvince(code: '51', name: 'Ceuta'),
    MivauProvince(code: '13', name: 'Ciudad Real'),
    MivauProvince(code: '14', name: 'Córdoba'),
    MivauProvince(code: '15', name: 'Coruña, A'),
    MivauProvince(code: '16', name: 'Cuenca'),
    MivauProvince(code: '20', name: 'Gipuzkoa'),
    MivauProvince(code: '17', name: 'Girona'),
    MivauProvince(code: '18', name: 'Granada'),
    MivauProvince(code: '19', name: 'Guadalajara'),
    MivauProvince(code: '21', name: 'Huelva'),
    MivauProvince(code: '22', name: 'Huesca'),
    MivauProvince(code: '23', name: 'Jaén'),
    MivauProvince(code: '24', name: 'León'),
    MivauProvince(code: '25', name: 'Lleida'),
    MivauProvince(code: '27', name: 'Lugo'),
    MivauProvince(code: '28', name: 'Madrid'),
    MivauProvince(code: '29', name: 'Málaga'),
    MivauProvince(code: '52', name: 'Melilla'),
    MivauProvince(code: '30', name: 'Murcia'),
    MivauProvince(code: '31', name: 'Navarra'),
    MivauProvince(code: '32', name: 'Ourense'),
    MivauProvince(code: '34', name: 'Palencia'),
    MivauProvince(code: '35', name: 'Palmas, Las'),
    MivauProvince(code: '36', name: 'Pontevedra'),
    MivauProvince(code: '26', name: 'Rioja, La'),
    MivauProvince(code: '37', name: 'Salamanca'),
    MivauProvince(code: '38', name: 'Santa Cruz de Tenerife'),
    MivauProvince(code: '40', name: 'Segovia'),
    MivauProvince(code: '41', name: 'Sevilla'),
    MivauProvince(code: '42', name: 'Soria'),
    MivauProvince(code: '43', name: 'Tarragona'),
    MivauProvince(code: '44', name: 'Teruel'),
    MivauProvince(code: '45', name: 'Toledo'),
    MivauProvince(code: '46', name: 'Valencia/València'),
    MivauProvince(code: '47', name: 'Valladolid'),
    MivauProvince(code: '49', name: 'Zamora'),
    MivauProvince(code: '50', name: 'Zaragoza'),
  ];

  static Map<String, List<MivauQuarterPoint>>? _cachedByProvince;

  static MivauProvince provinceByCode(String? code) {
    for (final MivauProvince p in provinces) {
      if (p.code == code) return p;
    }
    return provinces.first;
  }

  static Future<MivauProvince> loadPreferredProvince(String accountId) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return provinceByCode(prefs.getString('$_prefProvincePrefix$accountId'));
  }

  static Future<void> savePreferredProvince(
    String accountId,
    MivauProvince province,
  ) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_prefProvincePrefix$accountId', province.code);
  }

  /// Parsea `VDP006_01.csv` (delimitado por `;`, UTF-8 con posible BOM)
  /// devolviendo los puntos ordenados cronológicamente por código de provincia (`00`..`52`).
  static Map<String, List<MivauQuarterPoint>> parseCsv(String csvBody) {
    final String normalized = csvBody.startsWith('\uFEFF')
        ? csvBody.substring(1)
        : csvBody;
    final List<String> lines = normalized.split(RegExp(r'\r?\n'));
    if (lines.length < 2) return <String, List<MivauQuarterPoint>>{};

    final Map<String, List<MivauQuarterPoint>> result =
        <String, List<MivauQuarterPoint>>{};

    for (int i = 1; i < lines.length; i++) {
      final String line = lines[i].trim();
      if (line.isEmpty) continue;
      final List<String> cols = line.split(';');
      if (cols.length < 8) continue;

      final String nivel = cols[0].trim();
      if (nivel != 'PROVINCIA') continue;

      final String codProv = cols[3].trim().padLeft(2, '0');
      final int? year = int.tryParse(cols[5].trim());
      final int? quarter = int.tryParse(cols[6].trim());
      final double? value = double.tryParse(
        cols[7].trim().replaceAll(',', '.'),
      );

      if (year == null ||
          quarter == null ||
          quarter < 1 ||
          quarter > 4 ||
          value == null ||
          value <= 0) {
        continue;
      }

      result
          .putIfAbsent(codProv, () => <MivauQuarterPoint>[])
          .add(
            MivauQuarterPoint(year: year, quarter: quarter, eurPerM2: value),
          );
    }

    for (final List<MivauQuarterPoint> list in result.values) {
      list.sort(
        (MivauQuarterPoint a, MivauQuarterPoint b) =>
            a.quarterKey.compareTo(b.quarterKey),
      );
    }

    return result;
  }

  /// Descarga y cachea en memoria el CSV oficial de valor tasado por provincia del MIVAU.
  static Future<Map<String, List<MivauQuarterPoint>>> fetchAllProvinces({
    http.Client? client,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _cachedByProvince != null) {
      return _cachedByProvince!;
    }

    final http.Client httpClient = client ?? http.Client();
    final bool ownClient = client == null;
    try {
      final http.Response response = await httpClient
          .get(
            Uri.parse(csvUrl),
            headers: const <String, String>{'Accept': 'text/csv,*/*'},
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        throw Exception('MIVAU devolvió HTTP ${response.statusCode}');
      }

      final Map<String, List<MivauQuarterPoint>> parsed = parseCsv(
        response.body,
      );
      if (parsed.isEmpty) {
        throw Exception('El CSV del MIVAU no devolvió datos válidos');
      }
      _cachedByProvince = parsed;
      return parsed;
    } finally {
      if (ownClient) {
        httpClient.close();
      }
    }
  }

  /// Calcula la estimación provincial desde [baseDate] hasta el último trimestre publicado.
  static MivauValuationEstimate estimateFromPoints({
    required MivauProvince province,
    required double baseValue,
    required DateTime baseDate,
    required List<MivauQuarterPoint> points,
  }) {
    if (points.isEmpty) {
      throw ArgumentError('No hay datos MIVAU para ${province.name}');
    }

    final List<MivauQuarterPoint> sorted = List<MivauQuarterPoint>.from(points)
      ..sort(
        (MivauQuarterPoint a, MivauQuarterPoint b) =>
            a.quarterKey.compareTo(b.quarterKey),
      );

    final int targetYear = baseDate.year;
    final int targetQuarter = MivauQuarterPoint.quarterFromMonth(
      baseDate.month,
    );
    final int targetKey = targetYear * 4 + (targetQuarter - 1);

    MivauQuarterPoint? exactMatch;
    for (final MivauQuarterPoint p in sorted) {
      if (p.quarterKey == targetKey) {
        exactMatch = p;
        break;
      }
    }

    final bool usedNearestBase = exactMatch == null;
    MivauQuarterPoint basePoint = exactMatch ?? sorted.first;
    if (exactMatch == null) {
      int bestDist = (sorted.first.quarterKey - targetKey).abs();
      for (final MivauQuarterPoint p in sorted.skip(1)) {
        final int dist = (p.quarterKey - targetKey).abs();
        if (dist < bestDist) {
          bestDist = dist;
          basePoint = p;
        }
      }
    }

    final MivauQuarterPoint latestPoint = sorted.last;
    final double ratio = basePoint.eurPerM2 > 0
        ? (latestPoint.eurPerM2 / basePoint.eurPerM2)
        : 1.0;
    final double variationPct = (ratio - 1.0) * 100.0;
    final double estimatedValue = double.parse(
      (baseValue * ratio).toStringAsFixed(2),
    );
    final double diffAmount = double.parse(
      (estimatedValue - baseValue).toStringAsFixed(2),
    );

    return MivauValuationEstimate(
      province: province,
      baseValue: baseValue,
      basePoint: basePoint,
      latestPoint: latestPoint,
      variationPct: variationPct,
      estimatedValue: estimatedValue,
      diffAmount: diffAmount,
      usedNearestBase: usedNearestBase,
    );
  }

  /// Consulta el CSV del MIVAU y calcula la estimación para [province].
  static Future<MivauValuationEstimate> estimate({
    required MivauProvince province,
    required double baseValue,
    required DateTime baseDate,
    http.Client? client,
    bool forceRefresh = false,
  }) async {
    final Map<String, List<MivauQuarterPoint>> all = await fetchAllProvinces(
      client: client,
      forceRefresh: forceRefresh,
    );
    final List<MivauQuarterPoint>? points = all[province.code];
    if (points == null || points.isEmpty) {
      throw Exception('Sin datos MIVAU para ${province.name}');
    }
    return estimateFromPoints(
      province: province,
      baseValue: baseValue,
      baseDate: baseDate,
      points: points,
    );
  }

  static void clearCache() => _cachedByProvince = null;
}
