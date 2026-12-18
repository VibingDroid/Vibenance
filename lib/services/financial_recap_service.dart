import 'dart:async';

import 'package:chopper/chopper.dart' show Response;
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';

import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/offline_cache.dart';

final Logger _log = Logger('Services.FinancialRecap');

/// Nombres de meses en español (1-indexed: índice 0 = enero).
const List<String> kRecapMonthsEs = <String>[
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre',
];

/// Nombres de días de la semana en español (DateTime.weekday: 1=lunes..7=domingo).
const List<String> kRecapWeekdaysEs = <String>[
  'lunes',
  'martes',
  'miércoles',
  'jueves',
  'viernes',
  'sábado',
  'domingo',
];

const List<String> kRecapWeekdaysShortEs = <String>[
  'L',
  'M',
  'X',
  'J',
  'V',
  'S',
  'D',
];

/// Devuelve true únicamente entre el 15 de diciembre y el 15 de enero (ambos inclusive).
bool isRecapSeasonActive([DateTime? now]) {
  final DateTime d = now ?? DateTime.now();
  return (d.month == 12 && d.day >= 15) || (d.month == 1 && d.day <= 15);
}

/// Año objetivo del Recap: en enero (1..15) corresponde al año recién cerrado.
int recapTargetYear([DateTime? now]) {
  final DateTime d = now ?? DateTime.now();
  return d.month == 1 ? d.year - 1 : d.year;
}

class RecapMonthSummary {
  const RecapMonthSummary({
    required this.month,
    required this.income,
    required this.expense,
  });

  /// Mes 1..12.
  final int month;
  final double income;
  final double expense;

  double get netSavings => income - expense;
  String get monthName =>
      (month >= 1 && month <= 12) ? kRecapMonthsEs[month - 1] : '';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'month': month,
    'income': income,
    'expense': expense,
  };

  factory RecapMonthSummary.fromJson(Map<String, dynamic> json) =>
      RecapMonthSummary(
        month: (json['month'] as num?)?.toInt() ?? 1,
        income: (json['income'] as num?)?.toDouble() ?? 0.0,
        expense: (json['expense'] as num?)?.toDouble() ?? 0.0,
      );
}

class RecapCategoryRank {
  const RecapCategoryRank({
    required this.name,
    required this.amount,
    required this.sharePct,
  });

  final String name;
  final double amount;
  final double sharePct;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'amount': amount,
    'sharePct': sharePct,
  };

  factory RecapCategoryRank.fromJson(Map<String, dynamic> json) =>
      RecapCategoryRank(
        name: json['name'] as String? ?? 'Sin categoría',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        sharePct: (json['sharePct'] as num?)?.toDouble() ?? 0.0,
      );
}

class RecapWeekdayStat {
  const RecapWeekdayStat({
    required this.weekday,
    required this.amount,
    required this.count,
  });

  /// 1 = lunes .. 7 = domingo (DateTime.weekday).
  final int weekday;
  final double amount;
  final int count;

  String get name =>
      (weekday >= 1 && weekday <= 7) ? kRecapWeekdaysEs[weekday - 1] : '';
  String get shortLabel =>
      (weekday >= 1 && weekday <= 7) ? kRecapWeekdaysShortEs[weekday - 1] : '';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'weekday': weekday,
    'amount': amount,
    'count': count,
  };

  factory RecapWeekdayStat.fromJson(Map<String, dynamic> json) =>
      RecapWeekdayStat(
        weekday: (json['weekday'] as num?)?.toInt() ?? 1,
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        count: (json['count'] as num?)?.toInt() ?? 0,
      );
}

class RecapMerchantStat {
  const RecapMerchantStat({
    required this.name,
    required this.amount,
    required this.count,
  });

  final String name;
  final double amount;
  final int count;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'amount': amount,
    'count': count,
  };

  factory RecapMerchantStat.fromJson(Map<String, dynamic> json) =>
      RecapMerchantStat(
        name: json['name'] as String? ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        count: (json['count'] as num?)?.toInt() ?? 0,
      );
}

class RecapHighlightTx {
  const RecapHighlightTx({
    required this.description,
    required this.destination,
    required this.amount,
    required this.date,
    this.category,
  });

  final String description;
  final String destination;
  final double amount;
  final DateTime date;
  final String? category;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'description': description,
    'destination': destination,
    'amount': amount,
    'date': date.toIso8601String(),
    'category': category,
  };

  factory RecapHighlightTx.fromJson(Map<String, dynamic> json) =>
      RecapHighlightTx(
        description: json['description'] as String? ?? '',
        destination: json['destination'] as String? ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        date:
            DateTime.tryParse(json['date'] as String? ?? '') ?? DateTime.now(),
        category: json['category'] as String?,
      );
}

class RecapPersona {
  const RecapPersona({
    required this.title,
    required this.subtitle,
    required this.badges,
  });

  final String title;
  final String subtitle;
  final List<String> badges;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'title': title,
    'subtitle': subtitle,
    'badges': badges,
  };

  factory RecapPersona.fromJson(Map<String, dynamic> json) => RecapPersona(
    title: json['title'] as String? ?? 'Perfil Financiero',
    subtitle: json['subtitle'] as String? ?? '',
    badges:
        (json['badges'] as List<dynamic>?)?.map((dynamic e) => '$e').toList() ??
        const <String>[],
  );
}

class FinancialRecapData {
  const FinancialRecapData({
    required this.year,
    required this.userName,
    required this.totalIncome,
    required this.totalExpense,
    required this.months,
    required this.topCategories,
    required this.weekdayStats,
    required this.withdrawalCount,
    required this.activeSpendDays,
    required this.elapsedDays,
    required this.positiveSavingsStreak,
    required this.persona,
    this.bestSavingsMonth,
    this.lowestSpendMonth,
    this.highestSpendMonth,
    this.peakWeekday,
    this.topMerchantByVisits,
    this.biggestExpense,
    required this.generatedAt,
  });

  final int year;
  final String userName;
  final double totalIncome;
  final double totalExpense;
  final List<RecapMonthSummary> months;
  final List<RecapCategoryRank> topCategories;
  final List<RecapWeekdayStat> weekdayStats;
  final int withdrawalCount;
  final int activeSpendDays;
  final int elapsedDays;
  final int positiveSavingsStreak;
  final RecapPersona persona;
  final RecapMonthSummary? bestSavingsMonth;
  final RecapMonthSummary? lowestSpendMonth;
  final RecapMonthSummary? highestSpendMonth;
  final RecapWeekdayStat? peakWeekday;
  final RecapMerchantStat? topMerchantByVisits;
  final RecapHighlightTx? biggestExpense;
  final DateTime generatedAt;

  double get netSavings => totalIncome - totalExpense;
  double get savingsRatePct =>
      totalIncome > 0 ? ((netSavings / totalIncome) * 100.0) : 0.0;
  int get noSpendDays => (elapsedDays - activeSpendDays).clamp(0, elapsedDays);
  double get avgDailySpend =>
      elapsedDays > 0 ? (totalExpense / elapsedDays) : 0.0;
  double get avgTicket =>
      withdrawalCount > 0 ? (totalExpense / withdrawalCount) : 0.0;
  bool get hasAnyData =>
      totalIncome > 0 || totalExpense > 0 || withdrawalCount > 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'year': year,
    'userName': userName,
    'totalIncome': totalIncome,
    'totalExpense': totalExpense,
    'months': months.map((RecapMonthSummary m) => m.toJson()).toList(),
    'topCategories': topCategories
        .map((RecapCategoryRank c) => c.toJson())
        .toList(),
    'weekdayStats': weekdayStats
        .map((RecapWeekdayStat w) => w.toJson())
        .toList(),
    'withdrawalCount': withdrawalCount,
    'activeSpendDays': activeSpendDays,
    'elapsedDays': elapsedDays,
    'positiveSavingsStreak': positiveSavingsStreak,
    'persona': persona.toJson(),
    'bestSavingsMonth': bestSavingsMonth?.toJson(),
    'lowestSpendMonth': lowestSpendMonth?.toJson(),
    'highestSpendMonth': highestSpendMonth?.toJson(),
    'peakWeekday': peakWeekday?.toJson(),
    'topMerchantByVisits': topMerchantByVisits?.toJson(),
    'biggestExpense': biggestExpense?.toJson(),
    'generatedAt': generatedAt.toIso8601String(),
  };

  factory FinancialRecapData.fromJson(Map<String, dynamic> json) =>
      FinancialRecapData(
        year: (json['year'] as num?)?.toInt() ?? DateTime.now().year,
        userName: json['userName'] as String? ?? '',
        totalIncome: (json['totalIncome'] as num?)?.toDouble() ?? 0.0,
        totalExpense: (json['totalExpense'] as num?)?.toDouble() ?? 0.0,
        months:
            (json['months'] as List<dynamic>?)
                ?.map(
                  (dynamic e) =>
                      RecapMonthSummary.fromJson(e as Map<String, dynamic>),
                )
                .toList() ??
            const <RecapMonthSummary>[],
        topCategories:
            (json['topCategories'] as List<dynamic>?)
                ?.map(
                  (dynamic e) =>
                      RecapCategoryRank.fromJson(e as Map<String, dynamic>),
                )
                .toList() ??
            const <RecapCategoryRank>[],
        weekdayStats:
            (json['weekdayStats'] as List<dynamic>?)
                ?.map(
                  (dynamic e) =>
                      RecapWeekdayStat.fromJson(e as Map<String, dynamic>),
                )
                .toList() ??
            const <RecapWeekdayStat>[],
        withdrawalCount: (json['withdrawalCount'] as num?)?.toInt() ?? 0,
        activeSpendDays: (json['activeSpendDays'] as num?)?.toInt() ?? 0,
        elapsedDays: (json['elapsedDays'] as num?)?.toInt() ?? 1,
        positiveSavingsStreak:
            (json['positiveSavingsStreak'] as num?)?.toInt() ?? 0,
        persona: json['persona'] is Map<String, dynamic>
            ? RecapPersona.fromJson(json['persona'] as Map<String, dynamic>)
            : const RecapPersona(
                title: 'Finanzas al día',
                subtitle: '',
                badges: <String>[],
              ),
        bestSavingsMonth: json['bestSavingsMonth'] is Map<String, dynamic>
            ? RecapMonthSummary.fromJson(
                json['bestSavingsMonth'] as Map<String, dynamic>,
              )
            : null,
        lowestSpendMonth: json['lowestSpendMonth'] is Map<String, dynamic>
            ? RecapMonthSummary.fromJson(
                json['lowestSpendMonth'] as Map<String, dynamic>,
              )
            : null,
        highestSpendMonth: json['highestSpendMonth'] is Map<String, dynamic>
            ? RecapMonthSummary.fromJson(
                json['highestSpendMonth'] as Map<String, dynamic>,
              )
            : null,
        peakWeekday: json['peakWeekday'] is Map<String, dynamic>
            ? RecapWeekdayStat.fromJson(
                json['peakWeekday'] as Map<String, dynamic>,
              )
            : null,
        topMerchantByVisits: json['topMerchantByVisits'] is Map<String, dynamic>
            ? RecapMerchantStat.fromJson(
                json['topMerchantByVisits'] as Map<String, dynamic>,
              )
            : null,
        biggestExpense: json['biggestExpense'] is Map<String, dynamic>
            ? RecapHighlightTx.fromJson(
                json['biggestExpense'] as Map<String, dynamic>,
              )
            : null,
        generatedAt:
            DateTime.tryParse(json['generatedAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

/// Entrada ligera de gasto individual para cálculo puro y testeable.
class RecapTxSample {
  const RecapTxSample({
    required this.date,
    required this.amount,
    required this.description,
    required this.destination,
    this.category,
  });

  final DateTime date;
  final double amount;
  final String description;
  final String destination;
  final String? category;
}

/// Extrae un nombre corto amigable a partir de un correo electrónico.
String deriveFriendlyName(String? email) {
  if (email == null || email.trim().isEmpty) return '';
  final String local = email.trim().split('@').first;
  if (local.isEmpty) return '';
  final List<String> parts = local
      .split(RegExp(r'[._\-+]+'))
      .where((String p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '';
  final String first = parts.first.replaceAll(RegExp(r'\d+$'), '');
  if (first.length < 2) return '';
  // Evita nombres genéricos de sistema
  const Set<String> generic = <String>{
    'admin',
    'root',
    'user',
    'info',
    'mail',
    'firefly',
    'finance',
    'test',
    'demo',
  };
  if (generic.contains(first.toLowerCase())) return '';
  return first[0].toUpperCase() + first.substring(1).toLowerCase();
}

/// Calcula el modelo completo del Recap a partir de entradas ya agregadas.
FinancialRecapData computeFinancialRecap({
  required int year,
  required String userName,
  required List<RecapMonthSummary> months,
  required List<MapEntry<String, double>> categoryExpenses,
  required List<RecapTxSample> withdrawals,
  DateTime? referenceNow,
}) {
  final DateTime now = referenceNow ?? DateTime.now();
  final DateTime yearStart = DateTime(year, 1, 1);
  final DateTime yearEnd = year == now.year
      ? DateTime(now.year, now.month, now.day)
      : DateTime(year, 12, 31);
  final int elapsedDays = (yearEnd.difference(yearStart).inDays + 1).clamp(
    1,
    366,
  );

  double totalIncome = 0.0;
  double totalExpense = 0.0;
  for (final RecapMonthSummary m in months) {
    totalIncome += m.income;
    totalExpense += m.expense;
  }

  // Mejor mes de ahorro (solo entre meses con actividad)
  final List<RecapMonthSummary> activeMonths = months
      .where((RecapMonthSummary m) => m.income > 0 || m.expense > 0)
      .toList();
  RecapMonthSummary? bestSavingsMonth;
  if (activeMonths.isNotEmpty) {
    bestSavingsMonth = activeMonths.reduce(
      (RecapMonthSummary a, RecapMonthSummary b) =>
          a.netSavings >= b.netSavings ? a : b,
    );
  }

  // Mes de menor y mayor gasto (entre meses que tengan gasto > 0)
  final List<RecapMonthSummary> spendMonths = months
      .where((RecapMonthSummary m) => m.expense > 0)
      .toList();
  RecapMonthSummary? lowestSpendMonth;
  RecapMonthSummary? highestSpendMonth;
  if (spendMonths.isNotEmpty) {
    lowestSpendMonth = spendMonths.reduce(
      (RecapMonthSummary a, RecapMonthSummary b) =>
          a.expense <= b.expense ? a : b,
    );
    highestSpendMonth = spendMonths.reduce(
      (RecapMonthSummary a, RecapMonthSummary b) =>
          a.expense >= b.expense ? a : b,
    );
  }

  // Racha más larga de meses con ahorro neto positivo
  int bestStreak = 0;
  int curStreak = 0;
  final List<RecapMonthSummary> sortedMonths =
      List<RecapMonthSummary>.from(months)..sort(
        (RecapMonthSummary a, RecapMonthSummary b) =>
            a.month.compareTo(b.month),
      );
  for (final RecapMonthSummary m in sortedMonths) {
    if (m.income > 0 && m.netSavings > 0) {
      curStreak++;
      if (curStreak > bestStreak) bestStreak = curStreak;
    } else if (m.income > 0 || m.expense > 0) {
      curStreak = 0;
    }
  }

  // Categorías ordenadas
  final List<MapEntry<String, double>> sortedCats =
      categoryExpenses
          .where((MapEntry<String, double> e) => e.value > 0)
          .toList()
        ..sort(
          (MapEntry<String, double> a, MapEntry<String, double> b) =>
              b.value.compareTo(a.value),
        );
  final double catSum = sortedCats.fold<double>(
    0.0,
    (double acc, MapEntry<String, double> e) => acc + e.value,
  );
  final double denom = totalExpense > 0
      ? totalExpense
      : (catSum > 0 ? catSum : 1.0);
  final List<RecapCategoryRank> topCategories = sortedCats
      .take(5)
      .map(
        (MapEntry<String, double> e) => RecapCategoryRank(
          name: e.key,
          amount: e.value,
          sharePct: (e.value / denom * 100.0).clamp(0.0, 100.0),
        ),
      )
      .toList();

  // Estadísticas por día de la semana, días activos, comercio frecuente y mayor gasto
  final Map<int, double> wdAmount = <int, double>{
    for (int d = 1; d <= 7; d++) d: 0.0,
  };
  final Map<int, int> wdCount = <int, int>{for (int d = 1; d <= 7; d++) d: 0};
  final Set<String> spendDayKeys = <String>{};
  final Map<String, ({double amount, int count})> merchants =
      <String, ({double amount, int count})>{};
  RecapHighlightTx? biggestExpense;

  for (final RecapTxSample tx in withdrawals) {
    if (tx.amount <= 0) continue;
    final int wd = tx.date.weekday;
    wdAmount[wd] = (wdAmount[wd] ?? 0.0) + tx.amount;
    wdCount[wd] = (wdCount[wd] ?? 0) + 1;
    spendDayKeys.add('${tx.date.year}-${tx.date.month}-${tx.date.day}');

    final String dest = tx.destination.trim();
    if (dest.isNotEmpty && dest.toLowerCase() != '(no name)') {
      final ({double amount, int count}) prev =
          merchants[dest] ?? (amount: 0.0, count: 0);
      merchants[dest] = (
        amount: prev.amount + tx.amount,
        count: prev.count + 1,
      );
    }

    if (biggestExpense == null || tx.amount > biggestExpense.amount) {
      biggestExpense = RecapHighlightTx(
        description: tx.description.trim().isNotEmpty
            ? tx.description.trim()
            : dest,
        destination: dest,
        amount: tx.amount,
        date: tx.date,
        category: tx.category,
      );
    }
  }

  final List<RecapWeekdayStat> weekdayStats = <RecapWeekdayStat>[
    for (int d = 1; d <= 7; d++)
      RecapWeekdayStat(
        weekday: d,
        amount: wdAmount[d] ?? 0.0,
        count: wdCount[d] ?? 0,
      ),
  ];
  RecapWeekdayStat? peakWeekday;
  final List<RecapWeekdayStat> nonZeroWd = weekdayStats
      .where((RecapWeekdayStat w) => w.amount > 0)
      .toList();
  if (nonZeroWd.isNotEmpty) {
    peakWeekday = nonZeroWd.reduce(
      (RecapWeekdayStat a, RecapWeekdayStat b) => a.amount >= b.amount ? a : b,
    );
  }

  RecapMerchantStat? topMerchantByVisits;
  if (merchants.isNotEmpty) {
    final MapEntry<String, ({double amount, int count})> best = merchants
        .entries
        .reduce((
          MapEntry<String, ({double amount, int count})> a,
          MapEntry<String, ({double amount, int count})> b,
        ) {
          if (a.value.count != b.value.count) {
            return a.value.count >= b.value.count ? a : b;
          }
          return a.value.amount >= b.value.amount ? a : b;
        });
    topMerchantByVisits = RecapMerchantStat(
      name: best.key,
      amount: best.value.amount,
      count: best.value.count,
    );
  }

  // Personalidad financiera según tasa de ahorro, racha y disciplina
  final double net = totalIncome - totalExpense;
  final double savingsRate = totalIncome > 0
      ? (net / totalIncome) * 100.0
      : 0.0;
  final int noSpend = (elapsedDays - spendDayKeys.length).clamp(0, elapsedDays);
  final RecapPersona persona = _buildPersona(
    savingsRate: savingsRate,
    netSavings: net,
    streak: bestStreak,
    noSpendDays: noSpend,
    elapsedDays: elapsedDays,
    topCategory: topCategories.isNotEmpty ? topCategories.first.name : null,
    peakWeekday: peakWeekday?.name,
  );

  return FinancialRecapData(
    year: year,
    userName: userName,
    totalIncome: totalIncome,
    totalExpense: totalExpense,
    months: sortedMonths,
    topCategories: topCategories,
    weekdayStats: weekdayStats,
    withdrawalCount: withdrawals.length,
    activeSpendDays: spendDayKeys.length,
    elapsedDays: elapsedDays,
    positiveSavingsStreak: bestStreak,
    persona: persona,
    bestSavingsMonth: bestSavingsMonth,
    lowestSpendMonth: lowestSpendMonth,
    highestSpendMonth: highestSpendMonth,
    peakWeekday: peakWeekday,
    topMerchantByVisits: topMerchantByVisits,
    biggestExpense: biggestExpense,
    generatedAt: now,
  );
}

RecapPersona _buildPersona({
  required double savingsRate,
  required double netSavings,
  required int streak,
  required int noSpendDays,
  required int elapsedDays,
  String? topCategory,
  String? peakWeekday,
}) {
  final List<String> badges = <String>[];
  if (streak >= 3) {
    badges.add('Racha $streak meses en verde');
  }
  if (elapsedDays > 0 && (noSpendDays / elapsedDays) >= 0.35) {
    badges.add('$noSpendDays días a 0 €');
  }
  if (topCategory != null && topCategory.isNotEmpty) {
    badges.add('Top: $topCategory');
  }
  if (peakWeekday != null && peakWeekday.isNotEmpty) {
    badges.add('Rey del $peakWeekday');
  }

  if (savingsRate >= 30) {
    return RecapPersona(
      title: 'Ahorrador Ninja',
      subtitle:
          'Has guardado más del 30 % de tus ingresos con disciplina de hierro. Tu yo del futuro ya te está aplaudiendo.',
      badges: badges.take(3).toList(),
    );
  }
  if (savingsRate >= 15) {
    return RecapPersona(
      title: 'Equilibrista Maestro',
      subtitle:
          'Disfrutas del presente sin perder de vista el colchón. Un ritmo de ahorro sano, constante y envidiable.',
      badges: badges.take(3).toList(),
    );
  }
  if (netSavings >= 0) {
    return RecapPersona(
      title: 'Disfrutón con Cabeza',
      subtitle:
          'Has exprimido el año manteniendo el balance en positivo. Cero números rojos y muchas experiencias sumadas.',
      badges: badges.take(3).toList(),
    );
  }
  return RecapPersona(
    title: 'Año de Grandes Movimientos',
    subtitle:
        'Un año con gastos fuertes o proyectos importantes. Tener cada euro bajo control es el primer paso para remontar.',
    badges: badges.take(3).toList(),
  );
}

class FinancialRecapService {
  static String _cacheKey(int year) => 'financial_recap_v1_$year';

  static FinancialRecapData? getCachedSync(int year) {
    final dynamic cached = OfflineCache.instance.getJsonSync(_cacheKey(year));
    if (cached is Map<String, dynamic>) {
      try {
        return FinancialRecapData.fromJson(cached);
      } catch (_) {}
    }
    return null;
  }

  static String _fmtDate(DateTime d) =>
      DateFormat('yyyy-MM-dd', 'en_US').format(d);

  static Future<FinancialRecapData> fetch({
    required FireflyIii api,
    required CurrencyRead currency,
    required int year,
  }) async {
    final DateTime now = DateTime.now();
    final int maxMonth = (year == now.year) ? now.month : 12;
    final DateTime rangeStart = DateTime(year, 1, 1);
    final DateTime rangeEnd = (year == now.year)
        ? DateTime(now.year, now.month, now.day)
        : DateTime(year, 12, 31);

    double sumTotal(Response<InsightTotal> resp) {
      double s = 0;
      for (final InsightTotalEntry e in resp.body ?? <InsightTotalEntry>[]) {
        if (e.currencyId != null && e.currencyId != currency.id) {
          continue;
        }
        s += (e.differenceFloat ?? 0).abs();
      }
      return s;
    }

    try {
      // 1. Usuario + Categorías anuales + Totales mensuales en paralelo
      final Future<String> userNameFuture = () async {
        try {
          final Response<UserSingle> uResp = await api.v1AboutUserGet();
          return deriveFriendlyName(uResp.body?.data.attributes.email);
        } catch (_) {
          return '';
        }
      }();

      final Future<Response<InsightGroup>> catRespFuture = api
          .v1InsightExpenseCategoryGet(
            start: _fmtDate(rangeStart),
            end: _fmtDate(rangeEnd),
          );

      final Future<List<RecapMonthSummary>> monthsFuture = Future.wait(
        List<int>.generate(maxMonth, (int i) => i + 1).map((int m) async {
          final DateTime mStart = DateTime(year, m, 1);
          final DateTime mEnd = (year == now.year && m == now.month)
              ? rangeEnd
              : DateTime(year, m + 1, 0);
          final (
            Response<InsightTotal> incResp,
            Response<InsightTotal> expResp,
          ) = await (
            api.v1InsightIncomeTotalGet(
              start: _fmtDate(mStart),
              end: _fmtDate(mEnd),
            ),
            api.v1InsightExpenseTotalGet(
              start: _fmtDate(mStart),
              end: _fmtDate(mEnd),
            ),
          ).wait;
          return RecapMonthSummary(
            month: m,
            income: sumTotal(incResp),
            expense: sumTotal(expResp),
          );
        }),
      );

      // 2. Transacciones de gasto del año (paginadas en lotes concurrentes)
      final Future<List<RecapTxSample>> withdrawalsFuture = _fetchWithdrawals(
        api: api,
        currency: currency,
        start: _fmtDate(rangeStart),
        end: _fmtDate(rangeEnd),
      );

      final (
        String userName,
        Response<InsightGroup> catResp,
        List<RecapMonthSummary> months,
        List<RecapTxSample> withdrawals,
      ) = await (
        userNameFuture,
        catRespFuture,
        monthsFuture,
        withdrawalsFuture,
      ).wait;

      final List<MapEntry<String, double>> categories =
          <MapEntry<String, double>>[];
      for (final InsightGroupEntry e in catResp.body ?? <InsightGroupEntry>[]) {
        if (e.currencyId != null && e.currencyId != currency.id) {
          continue;
        }
        final double amt = (e.differenceFloat ?? 0).abs();
        if (amt <= 0) continue;
        categories.add(
          MapEntry<String, double>(e.name ?? 'Sin categoría', amt),
        );
      }

      final FinancialRecapData result = computeFinancialRecap(
        year: year,
        userName: userName,
        months: months,
        categoryExpenses: categories,
        withdrawals: withdrawals,
        referenceNow: now,
      );

      unawaited(
        OfflineCache.instance.saveJson(_cacheKey(year), result.toJson()),
      );
      return result;
    } catch (e, st) {
      _log.warning('Error fetching financial recap for $year', e, st);
      final dynamic cached = await OfflineCache.instance.getJson(
        _cacheKey(year),
      );
      if (cached is Map<String, dynamic>) {
        return FinancialRecapData.fromJson(cached);
      }
      rethrow;
    }
  }

  static Future<List<RecapTxSample>> _fetchWithdrawals({
    required FireflyIii api,
    required CurrencyRead currency,
    required String start,
    required String end,
  }) async {
    final List<RecapTxSample> out = <RecapTxSample>[];
    const int pageSize = 100;
    const int maxPages = 20;

    void collect(TransactionArray? body) {
      if (body == null) return;
      for (final TransactionRead tx in body.data) {
        for (final TransactionSplit split in tx.attributes.transactions) {
          if (split.currencyId != null && split.currencyId != currency.id) {
            continue;
          }
          final double amt = (double.tryParse(split.amount) ?? 0.0).abs();
          if (amt <= 0) continue;
          out.add(
            RecapTxSample(
              date: split.date.toLocal(),
              amount: amt,
              description: split.description,
              destination: split.destinationName ?? '',
              category: split.categoryName,
            ),
          );
        }
      }
    }

    final Response<TransactionArray> first = await api.v1TransactionsGet(
      start: start,
      end: end,
      type: TransactionTypeFilter.withdrawal,
      limit: pageSize,
      page: 1,
    );
    collect(first.body);

    final int totalPages = (first.body?.meta.pagination?.totalPages ?? 1).clamp(
      1,
      maxPages,
    );
    if (totalPages <= 1) return out;

    // Lotes de 4 páginas en paralelo para velocidad sin saturar el servidor
    for (int p = 2; p <= totalPages; p += 4) {
      final int batchEnd = (p + 3 <= totalPages) ? p + 3 : totalPages;
      final List<Response<TransactionArray>> batch =
          await Future.wait(<Future<Response<TransactionArray>>>[
            for (int page = p; page <= batchEnd; page++)
              api.v1TransactionsGet(
                start: start,
                end: end,
                type: TransactionTypeFilter.withdrawal,
                limit: pageSize,
                page: page,
              ),
          ]);
      for (final Response<TransactionArray> r in batch) {
        collect(r.body);
      }
    }
    return out;
  }
}
