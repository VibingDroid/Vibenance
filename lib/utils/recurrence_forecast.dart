import 'dart:math' as math;

import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/bills/bill_helpers.dart';

/// Estado de una ocurrencia prevista en el mes consultado.
enum RecurrenceOccurrenceStatus { matched, pending, overdue }

/// Borrador inicial para crear una previsión recurrente pre-rellenada
/// (p. ej. a partir de un movimiento existente).
class RecurrenceInitialDraft {
  const RecurrenceInitialDraft({
    required this.type,
    required this.title,
    required this.description,
    this.amount,
    this.sourceId,
    this.sourceName,
    this.destinationId,
    this.destinationName,
    this.currencyId,
    this.currencyCode,
    this.categoryId,
    this.categoryName,
    this.budgetId,
    this.budgetName,
    this.repetitionType = RecurrenceRepetitionType.monthly,
    this.moment = '1',
    this.firstDate,
    this.notes,
  });

  final RecurrenceTransactionType type;
  final String title;
  final String description;
  final double? amount;
  final String? sourceId;
  final String? sourceName;
  final String? destinationId;
  final String? destinationName;
  final String? currencyId;
  final String? currencyCode;
  final String? categoryId;
  final String? categoryName;
  final String? budgetId;
  final String? budgetName;
  final RecurrenceRepetitionType repetitionType;
  final String moment;
  final DateTime? firstDate;
  final String? notes;

  /// Construye un borrador mensual a partir de un movimiento real.
  /// Calcula automáticamente la próxima fecha válida estrictamente posterior
  /// a hoy (requisito de `POST /v1/recurrences` en Firefly III).
  static RecurrenceInitialDraft? fromTransaction(
    TransactionRead tx, {
    DateTime? now,
  }) {
    if (tx.attributes.transactions.isEmpty) return null;
    return fromSplit(tx.attributes.transactions.first, now: now);
  }

  static RecurrenceInitialDraft? fromSplit(
    TransactionSplit split, {
    DateTime? now,
  }) {
    final RecurrenceTransactionType? recType = switch (split.type) {
      TransactionTypeProperty.withdrawal =>
        RecurrenceTransactionType.withdrawal,
      TransactionTypeProperty.deposit => RecurrenceTransactionType.deposit,
      TransactionTypeProperty.transfer => RecurrenceTransactionType.transfer,
      _ => null,
    };
    if (recType == null) return null;

    final DateTime localDate = split.date.toLocal();
    final int day = localDate.day.clamp(1, 31);
    final DateTime ref = now ?? DateTime.now();
    final DateTime today = DateTime(ref.year, ref.month, ref.day);
    final DateTime firstDate = nextMonthlyDateAfter(today, day);

    final String desc = split.description.trim();
    final String srcName = (split.sourceName ?? '').trim();
    final String dstName = (split.destinationName ?? '').trim();

    final String suggestedTitle = switch (recType) {
      RecurrenceTransactionType.withdrawal =>
        dstName.isNotEmpty ? dstName : desc,
      RecurrenceTransactionType.deposit => srcName.isNotEmpty ? srcName : desc,
      RecurrenceTransactionType.transfer =>
        desc.isNotEmpty
            ? desc
            : (srcName.isNotEmpty && dstName.isNotEmpty
                  ? '$srcName → $dstName'
                  : 'Traspaso recurrente'),
      _ => desc,
    };

    final double? parsedAmt = double.tryParse(split.amount)?.abs();

    return RecurrenceInitialDraft(
      type: recType,
      title: suggestedTitle.isNotEmpty
          ? suggestedTitle
          : 'Previsión recurrente',
      description: desc.isNotEmpty ? desc : suggestedTitle,
      amount: (parsedAmt != null && parsedAmt > 0) ? parsedAmt : null,
      sourceId: split.sourceId,
      sourceName: split.sourceName,
      destinationId: split.destinationId,
      destinationName: split.destinationName,
      currencyId: split.currencyId,
      currencyCode: split.currencyCode,
      categoryId: split.categoryId,
      categoryName: split.categoryName,
      budgetId: split.budgetId,
      budgetName: split.budgetName,
      repetitionType: RecurrenceRepetitionType.monthly,
      moment: day.toString(),
      firstDate: firstDate,
      notes: split.notes,
    );
  }
}

/// Devuelve la próxima fecha mensual con día [dayOfMonth] estrictamente
/// posterior a [afterDate] (normalizado a fecha local sin hora).
DateTime nextMonthlyDateAfter(DateTime afterDate, int dayOfMonth) {
  final DateTime base = DateTime(
    afterDate.year,
    afterDate.month,
    afterDate.day,
  );
  final int safeDay = dayOfMonth.clamp(1, 31);
  DateTime candidate = _clampDayInMonth(base.year, base.month, safeDay);
  if (!candidate.isAfter(base)) {
    final DateTime nextMonth = DateTime(base.year, base.month + 1, 1);
    candidate = _clampDayInMonth(nextMonth.year, nextMonth.month, safeDay);
  }
  return candidate;
}

DateTime _dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

DateTime _clampDayInMonth(int year, int month, int day) {
  final int lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, day.clamp(1, lastDay));
}

/// Aplica la política de fin de semana de Firefly III:
/// 1 = sin cambios, 2 = omitir, 3 = viernes anterior, 4 = lunes siguiente.
DateTime? _applyWeekendRule(DateTime date, int? weekend) {
  final int rule = weekend ?? 1;
  final int wd = date.weekday; // 6 = sábado, 7 = domingo
  if (wd != DateTime.saturday && wd != DateTime.sunday) {
    return date;
  }
  switch (rule) {
    case 2:
      return null;
    case 3:
      return date.subtract(Duration(days: wd == DateTime.saturday ? 1 : 2));
    case 4:
      return date.add(Duration(days: wd == DateTime.saturday ? 2 : 1));
    case 1:
    default:
      return date;
  }
}

/// Calcula el N-ésimo día de la semana en un mes (p. ej. 2º miércoles).
/// [weekIndex] es 1..5 y [weekday] es 1..7 (Lunes..Domingo).
DateTime? _nthWeekdayOfMonth(int year, int month, int weekIndex, int weekday) {
  if (weekIndex < 1 || weekIndex > 5 || weekday < 1 || weekday > 7) {
    return null;
  }
  final DateTime firstOfMonth = DateTime(year, month, 1);
  final int offset = (weekday - firstOfMonth.weekday + 7) % 7;
  final int day = 1 + offset + (weekIndex - 1) * 7;
  final int daysInMonth = DateTime(year, month + 1, 0).day;
  if (day > daysInMonth) return null;
  return DateTime(year, month, day);
}

/// Importe total de una regla recurrente (suma absoluta de sus transacciones).
double recurrenceAmount(RecurrenceRead recurrence) {
  final List<RecurrenceTransaction> txs =
      recurrence.attributes.transactions ?? const <RecurrenceTransaction>[];
  double sum = 0.0;
  for (final RecurrenceTransaction tx in txs) {
    sum += (double.tryParse(tx.amount) ?? 0.0).abs();
  }
  return sum;
}

/// Primera transacción plantilla de una regla recurrente, si existe.
RecurrenceTransaction? recurrencePrimaryTx(RecurrenceRead recurrence) {
  final List<RecurrenceTransaction> txs =
      recurrence.attributes.transactions ?? const <RecurrenceTransaction>[];
  return txs.isNotEmpty ? txs.first : null;
}

/// Genera las fechas de ocurrencia de una [RecurrenceRead] dentro del rango
/// inclusivo `[rangeStart, rangeEnd]`. Funciona tanto para reglas `active: true`
/// como `active: false` (modo solo previsión).
List<DateTime> generateRecurrenceDatesInRange(
  RecurrenceRead recurrence,
  DateTime rangeStart,
  DateTime rangeEnd, {
  int maxSafetyIterations = 5000,
}) {
  final DateTime start = _dateOnly(rangeStart);
  final DateTime end = _dateOnly(rangeEnd);
  if (end.isBefore(start)) return const <DateTime>[];

  final RecurrenceProperties attr = recurrence.attributes;
  final List<RecurrenceRepetition> reps =
      attr.repetitions ?? const <RecurrenceRepetition>[];
  if (reps.isEmpty) return const <DateTime>[];

  final DateTime firstDate = attr.firstDate != null
      ? _dateOnly(attr.firstDate!.toLocal())
      : start;
  final DateTime? repeatUntil = attr.repeatUntil != null
      ? _dateOnly(attr.repeatUntil!.toLocal())
      : null;
  final int? maxReps =
      (attr.nrOfRepetitions != null && attr.nrOfRepetitions! > 0)
      ? attr.nrOfRepetitions
      : null;

  if (firstDate.isAfter(end)) return const <DateTime>[];
  if (repeatUntil != null && repeatUntil.isBefore(start)) {
    return const <DateTime>[];
  }

  final DateTime effectiveEnd =
      (repeatUntil != null && repeatUntil.isBefore(end)) ? repeatUntil : end;

  final Set<DateTime> results = <DateTime>{};

  for (final RecurrenceRepetition rep in reps) {
    final int step = (rep.skip ?? 0).clamp(0, 365) + 1;
    final List<DateTime> rawCandidates = <DateTime>[];

    switch (rep.type) {
      case RecurrenceRepetitionType.daily:
        DateTime cursor = firstDate;
        if (maxReps == null && cursor.isBefore(start)) {
          final int diffDays = start.difference(cursor).inDays;
          final int jumps = diffDays ~/ step;
          cursor = cursor.add(Duration(days: jumps * step));
        }
        int count = 0;
        int iter = 0;
        while (!cursor.isAfter(effectiveEnd) && iter < maxSafetyIterations) {
          iter++;
          final DateTime? adjusted = _applyWeekendRule(cursor, rep.weekend);
          if (adjusted != null) {
            count++;
            if (maxReps != null && count > maxReps) break;
            rawCandidates.add(adjusted);
          }
          cursor = cursor.add(Duration(days: step));
        }
        break;

      case RecurrenceRepetitionType.weekly:
        final int targetWd =
            (int.tryParse(rep.moment.trim()) ?? firstDate.weekday).clamp(1, 7);
        final int delta = (targetWd - firstDate.weekday + 7) % 7;
        DateTime cursor = firstDate.add(Duration(days: delta));
        final int stepDays = 7 * step;
        if (maxReps == null && cursor.isBefore(start)) {
          final int diffDays = start.difference(cursor).inDays;
          final int jumps = diffDays ~/ stepDays;
          cursor = cursor.add(Duration(days: jumps * stepDays));
        }
        int count = 0;
        int iter = 0;
        while (!cursor.isAfter(effectiveEnd) && iter < maxSafetyIterations) {
          iter++;
          final DateTime? adjusted = _applyWeekendRule(cursor, rep.weekend);
          if (adjusted != null) {
            count++;
            if (maxReps != null && count > maxReps) break;
            rawCandidates.add(adjusted);
          }
          cursor = cursor.add(Duration(days: stepDays));
        }
        break;

      case RecurrenceRepetitionType.monthly:
        final int targetDay = (int.tryParse(rep.moment.trim()) ?? firstDate.day)
            .clamp(1, 31);
        int monthCursor = firstDate.year * 12 + (firstDate.month - 1);
        final int endMonth = effectiveEnd.year * 12 + (effectiveEnd.month - 1);
        // Si el día en el primer mes cae antes de firstDate, avanzamos 1 mes.
        if (_clampDayInMonth(
          firstDate.year,
          firstDate.month,
          targetDay,
        ).isBefore(firstDate)) {
          monthCursor += 1;
        }
        if (maxReps == null) {
          final int startMonth = start.year * 12 + (start.month - 1);
          if (monthCursor < startMonth - 1) {
            final int jumps = ((startMonth - 1) - monthCursor) ~/ step;
            monthCursor += jumps * step;
          }
        }
        int count = 0;
        int iter = 0;
        while (monthCursor <= endMonth + 1 && iter < maxSafetyIterations) {
          iter++;
          final int y = monthCursor ~/ 12;
          final int m = (monthCursor % 12) + 1;
          final DateTime candidate = _clampDayInMonth(y, m, targetDay);
          if (!candidate.isBefore(firstDate)) {
            final DateTime? adjusted = _applyWeekendRule(
              candidate,
              rep.weekend,
            );
            if (adjusted != null) {
              if (adjusted.isAfter(effectiveEnd) &&
                  candidate.isAfter(effectiveEnd)) {
                break;
              }
              count++;
              if (maxReps != null && count > maxReps) break;
              rawCandidates.add(adjusted);
            }
          }
          monthCursor += step;
        }
        break;

      case RecurrenceRepetitionType.ndom:
        final List<String> parts = rep.moment.split(',');
        final int weekIdx =
            (parts.isNotEmpty ? int.tryParse(parts[0].trim()) : null) ?? 1;
        final int wd =
            (parts.length > 1 ? int.tryParse(parts[1].trim()) : null) ??
            firstDate.weekday;
        int monthCursor = firstDate.year * 12 + (firstDate.month - 1);
        final int endMonth = effectiveEnd.year * 12 + (effectiveEnd.month - 1);
        final DateTime? firstMonthDate = _nthWeekdayOfMonth(
          firstDate.year,
          firstDate.month,
          weekIdx,
          wd,
        );
        if (firstMonthDate == null || firstMonthDate.isBefore(firstDate)) {
          monthCursor += 1;
        }
        if (maxReps == null) {
          final int startMonth = start.year * 12 + (start.month - 1);
          if (monthCursor < startMonth - 1) {
            final int jumps = ((startMonth - 1) - monthCursor) ~/ step;
            monthCursor += jumps * step;
          }
        }
        int count = 0;
        int iter = 0;
        while (monthCursor <= endMonth + 1 && iter < maxSafetyIterations) {
          iter++;
          final int y = monthCursor ~/ 12;
          final int m = (monthCursor % 12) + 1;
          final DateTime? candidate = _nthWeekdayOfMonth(y, m, weekIdx, wd);
          if (candidate != null && !candidate.isBefore(firstDate)) {
            final DateTime? adjusted = _applyWeekendRule(
              candidate,
              rep.weekend,
            );
            if (adjusted != null) {
              if (adjusted.isAfter(effectiveEnd) &&
                  candidate.isAfter(effectiveEnd)) {
                break;
              }
              count++;
              if (maxReps != null && count > maxReps) break;
              rawCandidates.add(adjusted);
            }
          }
          monthCursor += step;
        }
        break;

      case RecurrenceRepetitionType.yearly:
        int targetMonth = firstDate.month;
        int targetDay = firstDate.day;
        final DateTime? parsedMoment = DateTime.tryParse(rep.moment.trim());
        if (parsedMoment != null) {
          targetMonth = parsedMoment.month;
          targetDay = parsedMoment.day;
        } else {
          final List<String> parts = rep.moment.trim().split('-');
          if (parts.length == 2) {
            targetMonth = int.tryParse(parts[0]) ?? targetMonth;
            targetDay = int.tryParse(parts[1]) ?? targetDay;
          }
        }
        int yearCursor = firstDate.year;
        if (_clampDayInMonth(
          yearCursor,
          targetMonth,
          targetDay,
        ).isBefore(firstDate)) {
          yearCursor += 1;
        }
        if (maxReps == null && yearCursor < start.year - 1) {
          final int jumps = ((start.year - 1) - yearCursor) ~/ step;
          yearCursor += jumps * step;
        }
        int count = 0;
        int iter = 0;
        while (yearCursor <= effectiveEnd.year + 1 &&
            iter < maxSafetyIterations) {
          iter++;
          final DateTime candidate = _clampDayInMonth(
            yearCursor,
            targetMonth,
            targetDay,
          );
          if (!candidate.isBefore(firstDate)) {
            final DateTime? adjusted = _applyWeekendRule(
              candidate,
              rep.weekend,
            );
            if (adjusted != null) {
              if (adjusted.isAfter(effectiveEnd) &&
                  candidate.isAfter(effectiveEnd)) {
                break;
              }
              count++;
              if (maxReps != null && count > maxReps) break;
              rawCandidates.add(adjusted);
            }
          }
          yearCursor += step;
        }
        break;

      case RecurrenceRepetitionType.swaggerGeneratedUnknown:
        break;
    }

    for (final DateTime d in rawCandidates) {
      if (!d.isBefore(start) && !d.isAfter(effectiveEnd)) {
        results.add(d);
      }
    }
  }

  final List<DateTime> sorted = results.toList()..sort();
  return sorted;
}

/// Ocurrencia prevista de una regla recurrente en un mes, con resultado de
/// conciliación en lectura contra movimientos reales.
class RecurrenceOccurrenceMatch {
  const RecurrenceOccurrenceMatch({
    required this.recurrence,
    required this.expectedDate,
    required this.type,
    required this.amount,
    required this.status,
    this.matchedTransaction,
    this.matchedSplit,
    this.matchedAmount,
    this.matchedDate,
    this.coveredByBill = false,
  });

  final RecurrenceRead recurrence;
  final DateTime expectedDate;
  final RecurrenceTransactionType type;
  final double amount;
  final RecurrenceOccurrenceStatus status;
  final TransactionRead? matchedTransaction;
  final TransactionSplit? matchedSplit;
  final double? matchedAmount;
  final DateTime? matchedDate;

  /// `true` si es un gasto recurrente que ya está representado por una factura
  /// (Bill) activa del mes, para evitar descontarlo dos veces en Inicio.
  final bool coveredByBill;

  bool get isMatched => status == RecurrenceOccurrenceStatus.matched;
  bool get isPendingOrOverdue =>
      status == RecurrenceOccurrenceStatus.pending ||
      status == RecurrenceOccurrenceStatus.overdue;

  String get title {
    final String t = (recurrence.attributes.title ?? '').trim();
    if (t.isNotEmpty) return t;
    return recurrencePrimaryTx(recurrence)?.description.trim() ?? 'Previsión';
  }

  double get effectiveAmount => matchedAmount ?? amount;
}

/// Resumen mensual de previsiones recurrentes y conciliación.
class RecurrenceMonthForecast {
  const RecurrenceMonthForecast({
    required this.occurrences,
    required this.expectedIncome,
    required this.matchedIncome,
    required this.pendingIncome,
    required this.expectedExpense,
    required this.matchedExpense,
    required this.pendingExpense,
    required this.pendingExpenseExcludingBills,
    required this.expectedTransfer,
    required this.matchedTransfer,
    required this.pendingTransfer,
    required this.matchedCount,
    required this.pendingCount,
    required this.overdueCount,
  });

  final List<RecurrenceOccurrenceMatch> occurrences;
  final double expectedIncome;
  final double matchedIncome;
  final double pendingIncome;
  final double expectedExpense;
  final double matchedExpense;
  final double pendingExpense;
  final double pendingExpenseExcludingBills;
  final double expectedTransfer;
  final double matchedTransfer;
  final double pendingTransfer;
  final int matchedCount;
  final int pendingCount;
  final int overdueCount;

  double get expectedNet => expectedIncome - expectedExpense;
  double get pendingNet => pendingIncome - pendingExpense;
  int get totalCount => occurrences.length;
}

class _CandidatePair {
  const _CandidatePair({
    required this.occIndex,
    required this.txIndex,
    required this.split,
    required this.realDate,
    required this.realAmount,
    required this.score,
  });

  final int occIndex;
  final int txIndex;
  final TransactionSplit split;
  final DateTime realDate;
  final double realAmount;
  final double score;
}

bool _typesMatch(
  RecurrenceTransactionType recType,
  TransactionTypeProperty txType,
) {
  return switch (recType) {
    RecurrenceTransactionType.withdrawal =>
      txType == TransactionTypeProperty.withdrawal,
    RecurrenceTransactionType.deposit =>
      txType == TransactionTypeProperty.deposit,
    RecurrenceTransactionType.transfer =>
      txType == TransactionTypeProperty.transfer,
    _ => false,
  };
}

String _normText(String? s) =>
    (s ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

bool _hasTextOverlap(String a, String b) {
  if (a.isEmpty || b.isEmpty) return false;
  if (a == b || a.contains(b) || b.contains(a)) return true;
  final Set<String> tokensA = a
      .split(RegExp(r'[^a-z0-9áéíóúñ]+'))
      .where((String t) => t.length >= 3)
      .toSet();
  final Set<String> tokensB = b
      .split(RegExp(r'[^a-z0-9áéíóúñ]+'))
      .where((String t) => t.length >= 3)
      .toSet();
  return tokensA.intersection(tokensB).isNotEmpty;
}

bool _isCoveredByActiveBills(
  RecurrenceRead rec,
  double amount,
  List<BillRead> bills,
  DateTime now,
) {
  if (rec.attributes.type != RecurrenceTransactionType.withdrawal) return false;
  if (bills.isEmpty) return false;
  final RecurrenceTransaction? primary = recurrencePrimaryTx(rec);
  final String? subId = primary?.subscriptionId;
  final String recTitle = _normText(rec.attributes.title);
  final String recDesc = _normText(primary?.description);
  final String recDst = _normText(primary?.destinationName);

  for (final BillRead bill in bills) {
    if (!(bill.attributes.active ?? true)) continue;
    final BillPeriodStatus st = billPeriodStatus(bill, now: now);
    final bool billPending =
        st == BillPeriodStatus.dueSoon || st == BillPeriodStatus.expected;
    if (!billPending) continue;

    if (subId != null && subId.isNotEmpty && subId == bill.id) {
      return true;
    }
    final double billAmt = billAverageAmount(bill);
    final double tol = math.max(2.0, amount * 0.05);
    if ((billAmt - amount).abs() <= tol) {
      final String billName = _normText(bill.attributes.name);
      if (_hasTextOverlap(billName, recTitle) ||
          _hasTextOverlap(billName, recDesc) ||
          _hasTextOverlap(billName, recDst)) {
        return true;
      }
    }
  }
  return false;
}

/// Proyecta todas las reglas recurrentes en el mes `(year, month)` y realiza
/// conciliación en lectura 1-a-1 contra [realTransactions].
RecurrenceMonthForecast computeRecurrenceMonthForecast({
  required List<RecurrenceRead> recurrences,
  required List<TransactionRead> realTransactions,
  required int year,
  required int month,
  List<BillRead> activeBills = const <BillRead>[],
  DateTime? now,
  int dateToleranceDays = 5,
  double amountTolerancePct = 0.05,
  double amountToleranceMin = 2.0,
}) {
  final DateTime ref = now ?? DateTime.now();
  final DateTime today = _dateOnly(ref);
  final DateTime monthStart = DateTime(year, month, 1);
  final DateTime monthEnd = DateTime(year, month + 1, 0);

  final List<
    ({
      RecurrenceRead rec,
      DateTime date,
      RecurrenceTransactionType type,
      double amount,
    })
  >
  rawOccurrences =
      <
        ({
          RecurrenceRead rec,
          DateTime date,
          RecurrenceTransactionType type,
          double amount,
        })
      >[];

  for (final RecurrenceRead rec in recurrences) {
    final RecurrenceTransactionType? type = rec.attributes.type;
    if (type == null ||
        type == RecurrenceTransactionType.swaggerGeneratedUnknown) {
      continue;
    }
    final double amt = recurrenceAmount(rec);
    if (amt <= 0) continue;
    final List<DateTime> dates = generateRecurrenceDatesInRange(
      rec,
      monthStart,
      monthEnd,
    );
    for (final DateTime d in dates) {
      rawOccurrences.add((rec: rec, date: d, type: type, amount: amt));
    }
  }

  // Evaluar todos los pares candidatos (ocurrencia, transacción real)
  final List<_CandidatePair> candidates = <_CandidatePair>[];
  for (int i = 0; i < rawOccurrences.length; i++) {
    final ({
      RecurrenceRead rec,
      DateTime date,
      RecurrenceTransactionType type,
      double amount,
    })
    occ = rawOccurrences[i];
    final RecurrenceTransaction? primary = recurrencePrimaryTx(occ.rec);
    final String? recSrcId = primary?.sourceId;
    final String? recDstId = primary?.destinationId;
    final String? recCatId = primary?.categoryId;
    final String recTitle = _normText(occ.rec.attributes.title);
    final String recDesc = _normText(primary?.description);
    final double amtTol = math.max(
      amountToleranceMin,
      occ.amount * amountTolerancePct,
    );

    for (int j = 0; j < realTransactions.length; j++) {
      final TransactionRead tx = realTransactions[j];
      for (final TransactionSplit split in tx.attributes.transactions) {
        if (!_typesMatch(occ.type, split.type)) continue;

        final DateTime realDate = _dateOnly(split.date.toLocal());
        final int diffDays = realDate.difference(occ.date).inDays.abs();
        if (diffDays > dateToleranceDays) continue;

        final double realAmt = (double.tryParse(split.amount) ?? 0.0).abs();
        final double amtDiff = (realAmt - occ.amount).abs();
        if (amtDiff > amtTol) continue;

        final bool srcMatch =
            recSrcId != null &&
            recSrcId.isNotEmpty &&
            split.sourceId == recSrcId;
        final bool dstMatch =
            recDstId != null &&
            recDstId.isNotEmpty &&
            split.destinationId == recDstId;

        // Comprobación de cuentas según tipo
        bool accountOk;
        switch (occ.type) {
          case RecurrenceTransactionType.withdrawal:
            final bool hasSrc = recSrcId != null && recSrcId.isNotEmpty;
            final bool hasDst = recDstId != null && recDstId.isNotEmpty;
            accountOk = (!hasSrc && !hasDst) || srcMatch || dstMatch;
            break;
          case RecurrenceTransactionType.deposit:
            final bool hasSrc = recSrcId != null && recSrcId.isNotEmpty;
            final bool hasDst = recDstId != null && recDstId.isNotEmpty;
            accountOk = (!hasSrc && !hasDst) || dstMatch || srcMatch;
            break;
          case RecurrenceTransactionType.transfer:
            final bool hasSrc = recSrcId != null && recSrcId.isNotEmpty;
            final bool hasDst = recDstId != null && recDstId.isNotEmpty;
            if (hasSrc && hasDst) {
              accountOk = srcMatch && dstMatch;
            } else {
              accountOk = (!hasSrc || srcMatch) && (!hasDst || dstMatch);
            }
            break;
          default:
            accountOk = false;
        }
        if (!accountOk) continue;

        double score = 100.0;
        score -= diffDays * 8.0;
        score -= (amtDiff / math.max(1.0, occ.amount)) * 40.0;
        if (srcMatch && dstMatch) {
          score += 30.0;
        } else if (srcMatch || dstMatch) {
          score += 12.0;
        }
        if (recCatId != null &&
            recCatId.isNotEmpty &&
            split.categoryId == recCatId) {
          score += 15.0;
        }
        final String txDesc = _normText(split.description);
        final String txDst = _normText(split.destinationName);
        final String txSrc = _normText(split.sourceName);
        if (_hasTextOverlap(recTitle, txDesc) ||
            _hasTextOverlap(recTitle, txDst) ||
            _hasTextOverlap(recTitle, txSrc) ||
            _hasTextOverlap(recDesc, txDesc)) {
          score += 25.0;
        }

        candidates.add(
          _CandidatePair(
            occIndex: i,
            txIndex: j,
            split: split,
            realDate: realDate,
            realAmount: realAmt,
            score: score,
          ),
        );
        break; // Un split por transacción
      }
    }
  }

  candidates.sort((_CandidatePair a, _CandidatePair b) {
    final int cmp = b.score.compareTo(a.score);
    if (cmp != 0) return cmp;
    return a.occIndex.compareTo(b.occIndex);
  });

  final Map<int, _CandidatePair> matchedByOcc = <int, _CandidatePair>{};
  final Set<int> usedTxIndices = <int>{};
  for (final _CandidatePair c in candidates) {
    if (matchedByOcc.containsKey(c.occIndex)) continue;
    if (usedTxIndices.contains(c.txIndex)) continue;
    matchedByOcc[c.occIndex] = c;
    usedTxIndices.add(c.txIndex);
  }

  double expectedIncome = 0.0;
  double matchedIncome = 0.0;
  double pendingIncome = 0.0;
  double expectedExpense = 0.0;
  double matchedExpense = 0.0;
  double pendingExpense = 0.0;
  double pendingExpenseExcludingBills = 0.0;
  double expectedTransfer = 0.0;
  double matchedTransfer = 0.0;
  double pendingTransfer = 0.0;
  int matchedCount = 0;
  int pendingCount = 0;
  int overdueCount = 0;

  final List<RecurrenceOccurrenceMatch> items = <RecurrenceOccurrenceMatch>[];
  for (int i = 0; i < rawOccurrences.length; i++) {
    final ({
      RecurrenceRead rec,
      DateTime date,
      RecurrenceTransactionType type,
      double amount,
    })
    occ = rawOccurrences[i];
    final _CandidatePair? m = matchedByOcc[i];
    final RecurrenceOccurrenceStatus status = m != null
        ? RecurrenceOccurrenceStatus.matched
        : (occ.date.isBefore(today)
              ? RecurrenceOccurrenceStatus.overdue
              : RecurrenceOccurrenceStatus.pending);

    final bool coveredByBill =
        !(m != null) &&
        _isCoveredByActiveBills(occ.rec, occ.amount, activeBills, ref);

    switch (status) {
      case RecurrenceOccurrenceStatus.matched:
        matchedCount++;
      case RecurrenceOccurrenceStatus.pending:
        pendingCount++;
      case RecurrenceOccurrenceStatus.overdue:
        overdueCount++;
    }

    final double effAmt = m?.realAmount ?? occ.amount;
    switch (occ.type) {
      case RecurrenceTransactionType.deposit:
        expectedIncome += occ.amount;
        if (m != null) {
          matchedIncome += effAmt;
        } else {
          pendingIncome += occ.amount;
        }
      case RecurrenceTransactionType.withdrawal:
        expectedExpense += occ.amount;
        if (m != null) {
          matchedExpense += effAmt;
        } else {
          pendingExpense += occ.amount;
          if (!coveredByBill) {
            pendingExpenseExcludingBills += occ.amount;
          }
        }
      case RecurrenceTransactionType.transfer:
        expectedTransfer += occ.amount;
        if (m != null) {
          matchedTransfer += effAmt;
        } else {
          pendingTransfer += occ.amount;
        }
      default:
        break;
    }

    items.add(
      RecurrenceOccurrenceMatch(
        recurrence: occ.rec,
        expectedDate: occ.date,
        type: occ.type,
        amount: occ.amount,
        status: status,
        matchedTransaction: m != null ? realTransactions[m.txIndex] : null,
        matchedSplit: m?.split,
        matchedAmount: m?.realAmount,
        matchedDate: m?.realDate,
        coveredByBill: coveredByBill,
      ),
    );
  }

  items.sort((RecurrenceOccurrenceMatch a, RecurrenceOccurrenceMatch b) {
    final int dateCmp = a.expectedDate.compareTo(b.expectedDate);
    if (dateCmp != 0) return dateCmp;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  });

  return RecurrenceMonthForecast(
    occurrences: items,
    expectedIncome: expectedIncome,
    matchedIncome: matchedIncome,
    pendingIncome: pendingIncome,
    expectedExpense: expectedExpense,
    matchedExpense: matchedExpense,
    pendingExpense: pendingExpense,
    pendingExpenseExcludingBills: pendingExpenseExcludingBills,
    expectedTransfer: expectedTransfer,
    matchedTransfer: matchedTransfer,
    pendingTransfer: pendingTransfer,
    matchedCount: matchedCount,
    pendingCount: pendingCount,
    overdueCount: overdueCount,
  );
}

/// Etiqueta legible en español de la frecuencia de una repetición.
String recurrenceRepetitionLabel(RecurrenceRepetition rep) {
  final int skip = rep.skip ?? 0;
  final String every = skip > 0 ? 'Cada ${skip + 1} ' : '';
  switch (rep.type) {
    case RecurrenceRepetitionType.daily:
      return skip > 0 ? 'Cada ${skip + 1} días' : 'Diaria';
    case RecurrenceRepetitionType.weekly:
      final String wd = _weekdayShort(int.tryParse(rep.moment) ?? 1);
      return skip > 0 ? 'Cada ${skip + 1} sem. ($wd)' : 'Semanal ($wd)';
    case RecurrenceRepetitionType.monthly:
      return skip > 0
          ? 'Cada ${skip + 1} meses (día ${rep.moment})'
          : 'Mensual (día ${rep.moment})';
    case RecurrenceRepetitionType.ndom:
      final List<String> p = rep.moment.split(',');
      final String w = p.isNotEmpty ? p[0].trim() : '1';
      final String d = _weekdayShort(
        p.length > 1 ? int.tryParse(p[1]) ?? 1 : 1,
      );
      return '${every.isEmpty ? 'Mensual' : '${every}meses'} ($wº $d)';
    case RecurrenceRepetitionType.yearly:
      return skip > 0 ? 'Cada ${skip + 1} años' : 'Anual';
    default:
      return rep.description ?? 'Recurrente';
  }
}

String _weekdayShort(int wd) => switch (wd) {
  1 => 'Lun',
  2 => 'Mar',
  3 => 'Mié',
  4 => 'Jue',
  5 => 'Vie',
  6 => 'Sáb',
  7 => 'Dom',
  _ => 'Lun',
};

String recurrenceTypeLabel(RecurrenceTransactionType? type) => switch (type) {
  RecurrenceTransactionType.withdrawal => 'Gasto',
  RecurrenceTransactionType.deposit => 'Ingreso',
  RecurrenceTransactionType.transfer => 'Traspaso',
  _ => 'Movimiento',
};
