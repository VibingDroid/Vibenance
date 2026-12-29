import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';

/// Estado de una factura (Bill) en el período consultado.
enum BillPeriodStatus { inactive, paid, dueSoon, expected, notExpected }

/// Métrica principal para las estadísticas por grupo de facturas.
enum BillGroupMetric { monthly, period, annual }

/// Clave interna reservada para facturas sin grupo asignado.
const String kUngroupedBillKey = '__ungrouped__';

/// Devuelve la clave normalizada de grupo de una factura (`objectGroupTitle`
/// recortado o [kUngroupedBillKey] si no pertenece a ninguno).
String billGroupKey(BillRead bill) {
  final String raw = (bill.attributes.objectGroupTitle ?? '').trim();
  return raw.isNotEmpty ? raw : kUngroupedBillKey;
}

/// Nombre visible de un grupo a partir de su clave.
String billGroupDisplayName(String groupKey, String ungroupedLabel) =>
    groupKey == kUngroupedBillKey ? ungroupedLabel : groupKey;

/// Estadísticas agregadas de un conjunto o grupo de facturas.
class BillGroupStats {
  const BillGroupStats({
    required this.key,
    required this.label,
    required this.totalCount,
    required this.activeCount,
    required this.paidCount,
    required this.pendingCount,
    required this.paidTotal,
    required this.pendingTotal,
    required this.monthlyEquivTotal,
  });

  final String key;
  final String label;
  final int totalCount;
  final int activeCount;
  final int paidCount;
  final int pendingCount;
  final double paidTotal;
  final double pendingTotal;
  final double monthlyEquivTotal;

  double get periodTotal => paidTotal + pendingTotal;
  double get annualEquivTotal => monthlyEquivTotal * 12.0;
  double get progress =>
      periodTotal > 0 ? (paidTotal / periodTotal).clamp(0.0, 1.0) : 0.0;

  double valueForMetric(BillGroupMetric metric) => switch (metric) {
    BillGroupMetric.monthly => monthlyEquivTotal,
    BillGroupMetric.period => periodTotal,
    BillGroupMetric.annual => annualEquivTotal,
  };
}

/// Calcula las estadísticas agregadas de una colección de facturas.
BillGroupStats computeBillAggregateStats(
  Iterable<BillRead> bills, {
  String key = '__all__',
  String label = 'Todas',
  DateTime? now,
}) {
  int totalCount = 0;
  int activeCount = 0;
  int paidCount = 0;
  int pendingCount = 0;
  double paidTotal = 0.0;
  double pendingTotal = 0.0;
  double monthlyEquivTotal = 0.0;

  for (final BillRead b in bills) {
    totalCount++;
    final bool active = b.attributes.active ?? true;
    if (!active) continue;
    activeCount++;
    monthlyEquivTotal += billMonthlyEquivalent(b);
    final BillPeriodStatus st = billPeriodStatus(b, now: now);
    if (st == BillPeriodStatus.paid) {
      paidCount++;
      paidTotal += billPaidAmountInPeriod(b);
    } else if (st == BillPeriodStatus.dueSoon ||
        st == BillPeriodStatus.expected) {
      pendingCount++;
      pendingTotal += billAverageAmount(b);
    }
  }

  return BillGroupStats(
    key: key,
    label: label,
    totalCount: totalCount,
    activeCount: activeCount,
    paidCount: paidCount,
    pendingCount: pendingCount,
    paidTotal: paidTotal,
    pendingTotal: pendingTotal,
    monthlyEquivTotal: monthlyEquivTotal,
  );
}

/// Agrupa facturas por `objectGroupTitle` y calcula estadísticas por grupo,
/// ordenadas por coste mensual equivalente descendente.
List<BillGroupStats> computeBillGroupStats(
  Iterable<BillRead> bills, {
  required String ungroupedLabel,
  DateTime? now,
}) {
  final Map<String, List<BillRead>> buckets = <String, List<BillRead>>{};
  for (final BillRead b in bills) {
    final String key = billGroupKey(b);
    buckets.putIfAbsent(key, () => <BillRead>[]).add(b);
  }

  final List<BillGroupStats> result = buckets.entries
      .map(
        (MapEntry<String, List<BillRead>> e) => computeBillAggregateStats(
          e.value,
          key: e.key,
          label: billGroupDisplayName(e.key, ungroupedLabel),
          now: now,
        ),
      )
      .toList();

  result.sort((BillGroupStats a, BillGroupStats b) {
    final int byMonthly = b.monthlyEquivTotal.compareTo(a.monthlyEquivTotal);
    if (byMonthly != 0) return byMonthly;
    final int byPeriod = b.periodTotal.compareTo(a.periodTotal);
    if (byPeriod != 0) return byPeriod;
    if (a.key == kUngroupedBillKey && b.key != kUngroupedBillKey) return 1;
    if (b.key == kUngroupedBillKey && a.key != kUngroupedBillKey) return -1;
    return a.label.toLowerCase().compareTo(b.label.toLowerCase());
  });
  return result;
}

/// Determina el estado de una factura para el período devuelto por la API.
BillPeriodStatus billPeriodStatus(BillRead bill, {DateTime? now}) {
  final BillProperties attr = bill.attributes;
  if (!(attr.active ?? true)) {
    return BillPeriodStatus.inactive;
  }
  if (attr.paidDates?.isNotEmpty ?? false) {
    return BillPeriodStatus.paid;
  }
  final DateTime? expectedDate = billNextDateInPeriod(bill);
  if (expectedDate != null) {
    final DateTime ref = now ?? DateTime.now();
    final DateTime today = DateTime(ref.year, ref.month, ref.day);
    final DateTime target = DateTime(
      expectedDate.year,
      expectedDate.month,
      expectedDate.day,
    );
    final int diffDays = target.difference(today).inDays;
    if (diffDays <= 5) {
      return BillPeriodStatus.dueSoon;
    }
    return BillPeriodStatus.expected;
  }
  return BillPeriodStatus.notExpected;
}

/// Devuelve la próxima fecha esperada **dentro del período consultado**.
///
/// En Firefly III, `pay_dates` incluye siempre la siguiente fecha futura aunque
/// caiga fuera del mes/período consultado (p. ej. una factura anual del año
/// siguiente), mientras que `next_expected_match` solo viene informado cuando
/// la factura se espera realmente en el período pedido.
DateTime? billNextDateInPeriod(BillRead bill) =>
    bill.attributes.nextExpectedMatch?.toLocal();

/// Devuelve la próxima fecha futura conocida de la factura (en el período o en
/// períodos posteriores), útil para mostrar "Próx. cobro" y para ordenar.
DateTime? billNextUpcomingDate(BillRead bill) {
  if (bill.attributes.nextExpectedMatch != null) {
    return bill.attributes.nextExpectedMatch!.toLocal();
  }
  final List<DateTime>? payDates = bill.attributes.payDates;
  if (payDates != null && payDates.isNotEmpty) {
    return payDates.first.toLocal();
  }
  return null;
}

/// Devuelve la fecha de pago más reciente en el período actual si existe.
DateTime? billLastPaidDate(BillRead bill) {
  final List<BillProperties$PaidDates$Item>? paid = bill.attributes.paidDates;
  if (paid == null || paid.isEmpty) return null;
  DateTime? latest;
  for (final BillProperties$PaidDates$Item item in paid) {
    final DateTime? d = item.date?.toLocal();
    if (d != null && (latest == null || d.isAfter(latest))) {
      latest = d;
    }
  }
  return latest;
}

/// Importe mínimo parseado.
double billMinAmount(BillRead bill) =>
    double.tryParse(bill.attributes.amountMin ?? '') ?? 0.0;

/// Importe máximo parseado.
double billMaxAmount(BillRead bill) =>
    double.tryParse(bill.attributes.amountMax ?? '') ?? 0.0;

/// Importe estimado medio de la factura.
double billAverageAmount(BillRead bill) {
  final double avg = double.tryParse(bill.attributes.amountAvg ?? '') ?? 0.0;
  if (avg > 0) return avg;
  final double min = billMinAmount(bill);
  final double max = billMaxAmount(bill);
  if (min > 0 && max > 0) return (min + max) / 2.0;
  return max > 0 ? max : min;
}

/// Importe efectivamente pagado durante el período consultado.
double billPaidAmountInPeriod(BillRead bill) {
  final List<BillProperties$PaidDates$Item>? paid = bill.attributes.paidDates;
  if (paid == null || paid.isEmpty) return 0.0;
  double total = 0.0;
  for (final BillProperties$PaidDates$Item item in paid) {
    final double amt = (double.tryParse(item.amount ?? '') ?? 0.0).abs();
    total += amt;
  }
  return total > 0 ? total : billAverageAmount(bill);
}

/// Equivalente mensual normalizado según frecuencia y ciclos saltados (`skip`).
double billMonthlyEquivalent(BillRead bill) {
  if (!(bill.attributes.active ?? true)) return 0.0;
  final double avg = billAverageAmount(bill);
  if (avg <= 0) return 0.0;
  final int cycleMultiplier = (bill.attributes.skip ?? 0) + 1;
  final double baseMonthly = switch (bill.attributes.repeatFreq) {
    BillRepeatFrequency.weekly => avg * (52.0 / 12.0),
    BillRepeatFrequency.monthly => avg,
    BillRepeatFrequency.quarterly => avg / 3.0,
    BillRepeatFrequency.halfYear => avg / 6.0,
    BillRepeatFrequency.yearly => avg / 12.0,
    _ => avg,
  };
  return baseMonthly / cycleMultiplier;
}

/// Equivalente anual normalizado de una factura activa.
double billAnnualEquivalent(BillRead bill) =>
    billMonthlyEquivalent(bill) * 12.0;

/// Etiqueta legible en español de la frecuencia (incluyendo `skip` si > 0).
String billFrequencyLabel(BillRepeatFrequency? freq, {int skip = 0}) {
  final String base = switch (freq) {
    BillRepeatFrequency.weekly => 'Semanal',
    BillRepeatFrequency.monthly => 'Mensual',
    BillRepeatFrequency.quarterly => 'Trimestral',
    BillRepeatFrequency.halfYear => 'Semestral',
    BillRepeatFrequency.yearly => 'Anual',
    _ => 'Periódica',
  };
  if (skip <= 0) return base;
  final int every = skip + 1;
  final String unit = switch (freq) {
    BillRepeatFrequency.weekly => 'semanas',
    BillRepeatFrequency.monthly => 'meses',
    BillRepeatFrequency.quarterly => 'trimestres',
    BillRepeatFrequency.halfYear => 'semestres',
    BillRepeatFrequency.yearly => 'años',
    _ => 'ciclos',
  };
  return '$base · cada $every $unit';
}

/// Etiqueta corta de frecuencia para chips.
String billFrequencyShortLabel(BillRepeatFrequency freq) => switch (freq) {
  BillRepeatFrequency.weekly => 'Semanal',
  BillRepeatFrequency.monthly => 'Mensual',
  BillRepeatFrequency.quarterly => 'Trimestral',
  BillRepeatFrequency.halfYear => 'Semestral',
  BillRepeatFrequency.yearly => 'Anual',
  BillRepeatFrequency.swaggerGeneratedUnknown => 'Otra',
};

/// Construye un `CurrencyRead` seguro a partir de los atributos de la factura.
CurrencyRead currencyForBill(BillRead bill, CurrencyRead fallback) {
  final String code = bill.attributes.currencyCode ?? '';
  final String symbol = bill.attributes.currencySymbol ?? '';
  if (code.isEmpty && symbol.isEmpty) {
    return fallback;
  }
  return CurrencyRead(
    id: bill.attributes.currencyId ?? fallback.id,
    type: 'currencies',
    attributes: CurrencyProperties(
      code: code.isNotEmpty ? code : fallback.attributes.code,
      name: bill.attributes.currencyName ?? fallback.attributes.name,
      symbol: symbol.isNotEmpty ? symbol : fallback.attributes.symbol,
      decimalPlaces:
          bill.attributes.currencyDecimalPlaces ??
          fallback.attributes.decimalPlaces,
    ),
  );
}

/// Formatea el importe esperado de una factura (exacto o aproximado).
String billAmountSummary(
  BillRead bill,
  CurrencyRead currency, {
  BuildContext? context,
  bool? obscure,
}) {
  final double min = billMinAmount(bill);
  final double max = billMaxAmount(bill);
  final double avg = billAverageAmount(bill);
  final String formatted = currency.fmt(
    avg,
    context: context,
    obscure: obscure,
  );
  if ((max - min).abs() > 0.005) {
    return '~ $formatted';
  }
  return formatted;
}

/// Formatea el rango completo (ej. `40,00 € – 65,00 €`) o el importe exacto.
String billAmountRangeDisplay(
  BillRead bill,
  CurrencyRead currency, {
  BuildContext? context,
  bool? obscure,
}) {
  final double min = billMinAmount(bill);
  final double max = billMaxAmount(bill);
  if ((max - min).abs() <= 0.005) {
    return currency.fmt(min, context: context, obscure: obscure);
  }
  return '${currency.fmt(min, context: context, obscure: obscure)} – ${currency.fmt(max, context: context, obscure: obscure)}';
}

/// Construye el payload JSON compatible con Firefly III 6.3+ / 6.7+.
///
/// Reglas clave de Firefly III 6.7.x:
/// - `POST /v1/bills`: exige `name`, `amount_min > 0`, `amount_max >= amount_min`,
///   `date`, `repeat_freq`. `notes` tiene regla `min:1` si no es `null`.
/// - `PUT /v1/bills/{id}`: `end_date` y `extension_date` NO aceptan `null` en
///   `UpdateRequest`, por lo que se omiten si son nulos. Además,
///   `BillUpdateService` tiene un bug upstream que desactiva la divisa si se
///   envía `currency_id`/`currency_code`, así que se omiten en edición.
Map<String, dynamic> buildBillApiPayload({
  required bool isEditing,
  required String name,
  required double amountMin,
  required double amountMax,
  required DateTime date,
  required BillRepeatFrequency repeatFreq,
  int decimals = 2,
  int skip = 0,
  bool active = true,
  DateTime? endDate,
  DateTime? extensionDate,
  bool clearEndDate = false,
  bool clearExtensionDate = false,
  String? currencyId,
  String? currencyCode,
  String notes = '',
  String objectGroupTitle = '',
}) {
  final DateFormat apiDateFmt = DateFormat('yyyy-MM-dd', 'en_US');
  final String trimmedName = name.trim();
  final String trimmedNotes = notes.trim();
  final String trimmedGroup = objectGroupTitle.trim();
  final String freqValue = repeatFreq.value ?? 'monthly';

  final Map<String, dynamic> payload = <String, dynamic>{
    'name': trimmedName,
    'amount_min': amountMin.toStringAsFixed(decimals),
    'amount_max': amountMax.toStringAsFixed(decimals),
    'date': apiDateFmt.format(date),
    'repeat_freq': freqValue,
    'skip': skip.clamp(0, 31),
    'active': active,
  };

  if (endDate != null) {
    payload['end_date'] = apiDateFmt.format(endDate);
  } else if (isEditing && clearEndDate) {
    payload['end_date'] = null;
  }
  if (extensionDate != null) {
    payload['extension_date'] = apiDateFmt.format(extensionDate);
  } else if (isEditing && clearExtensionDate) {
    payload['extension_date'] = null;
  }

  if (isEditing) {
    // En PUT: enviar null limpia las notas y '' limpia el grupo.
    payload['notes'] = trimmedNotes.isNotEmpty ? trimmedNotes : null;
    payload['object_group_title'] = trimmedGroup;
  } else {
    if (currencyId != null && currencyId.isNotEmpty && currencyId != '0') {
      payload['currency_id'] = currencyId;
    }
    if (currencyCode != null && currencyCode.isNotEmpty) {
      payload['currency_code'] = currencyCode;
    }
    if (trimmedNotes.isNotEmpty) {
      payload['notes'] = trimmedNotes;
    }
    if (trimmedGroup.isNotEmpty) {
      payload['object_group_title'] = trimmedGroup;
    }
  }

  return payload;
}

/// Parsea respuestas de error 422/4xx de Firefly III (Laravel) mostrando cada
/// campo inválido de forma legible.
String formatFireflyValidationError(String rawBody, String fallback) {
  try {
    final dynamic decoded = json.decode(rawBody);
    if (decoded is Map<String, dynamic>) {
      final String? message = decoded['message'] as String?;
      final dynamic errors = decoded['errors'];
      if (errors is Map<String, dynamic> && errors.isNotEmpty) {
        final List<String> lines = <String>[];
        for (final MapEntry<String, dynamic> entry in errors.entries) {
          final dynamic val = entry.value;
          if (val is List) {
            for (final dynamic item in val) {
              lines.add('• $item');
            }
          } else if (val != null) {
            lines.add('• $val');
          }
        }
        if (lines.isNotEmpty) {
          return lines.join('\n');
        }
      }
      if (message != null && message.isNotEmpty) {
        return message;
      }
    }
  } catch (_) {}
  return fallback;
}

/// Detecta si un error 422 de Firefly III corresponde al bug conocido de
/// `Api\V1\Requests\Models\Bill\UpdateRequest`, que omite `nullable` en
/// `end_date` y `extension_date` y rechaza vaciarlos por API.
bool isFireflyBillDateClearError(String rawBody) {
  try {
    final dynamic decoded = json.decode(rawBody);
    if (decoded is Map<String, dynamic>) {
      final dynamic errors = decoded['errors'];
      if (errors is Map<String, dynamic> && errors.isNotEmpty) {
        return errors.keys.every(
          (String k) => k == 'end_date' || k == 'extension_date',
        );
      }
    }
  } catch (_) {}
  return false;
}

/// Etiqueta legible en español para un tipo de disparador (`RuleTriggerKeyword`).
String ruleTriggerLabel(RuleTriggerKeyword? type) => switch (type) {
  RuleTriggerKeyword.descriptionContains => 'Descripción contiene',
  RuleTriggerKeyword.descriptionIs => 'Descripción es',
  RuleTriggerKeyword.descriptionStarts => 'Descripción empieza por',
  RuleTriggerKeyword.descriptionEnds => 'Descripción termina en',
  RuleTriggerKeyword.toAccountContains => 'Comercio contiene',
  RuleTriggerKeyword.toAccountIs ||
  RuleTriggerKeyword.destinationAccountIs => 'Comercio es',
  RuleTriggerKeyword.toAccountStarts => 'Comercio empieza por',
  RuleTriggerKeyword.toAccountEnds => 'Comercio termina en',
  RuleTriggerKeyword.fromAccountContains => 'Cuenta origen contiene',
  RuleTriggerKeyword.fromAccountIs ||
  RuleTriggerKeyword.sourceAccountIs => 'Cuenta origen es',
  RuleTriggerKeyword.fromAccountStarts ||
  RuleTriggerKeyword.sourceAccountStarts => 'Cuenta origen empieza por',
  RuleTriggerKeyword.fromAccountEnds => 'Cuenta origen termina en',
  RuleTriggerKeyword.amountMore => 'Importe mayor que',
  RuleTriggerKeyword.amountLess => 'Importe menor que',
  RuleTriggerKeyword.amountExactly => 'Importe exacto',
  RuleTriggerKeyword.notesContains => 'Notas contienen',
  RuleTriggerKeyword.notesAre => 'Notas son',
  RuleTriggerKeyword.categoryIs => 'Categoría es',
  RuleTriggerKeyword.budgetIs => 'Presupuesto es',
  RuleTriggerKeyword.tagIs => 'Etiqueta es',
  RuleTriggerKeyword.currencyIs => 'Divisa es',
  RuleTriggerKeyword.transactionType => 'Tipo de movimiento',
  _ => type?.value ?? 'Condición',
};

/// Indica si un tipo de disparador compara importes numéricos.
bool isAmountRuleTrigger(RuleTriggerKeyword? type) =>
    type == RuleTriggerKeyword.amountMore ||
    type == RuleTriggerKeyword.amountLess ||
    type == RuleTriggerKeyword.amountExactly;

/// Indica si un tipo de disparador requiere un valor textual/numérico.
bool ruleTriggerNeedsValue(RuleTriggerKeyword? type) => switch (type) {
  RuleTriggerKeyword.hasAttachments ||
  RuleTriggerKeyword.hasNoCategory ||
  RuleTriggerKeyword.hasAnyCategory ||
  RuleTriggerKeyword.hasNoBudget ||
  RuleTriggerKeyword.hasAnyBudget ||
  RuleTriggerKeyword.hasNoTag ||
  RuleTriggerKeyword.hasAnyTag ||
  RuleTriggerKeyword.noNotes ||
  RuleTriggerKeyword.anyNotes => false,
  _ => true,
};

/// Normaliza el valor de un disparador antes de enviarlo a Firefly III.
String normalizeRuleTriggerValue(RuleTriggerKeyword? type, String raw) {
  final String trimmed = raw.trim();
  if (isAmountRuleTrigger(type)) {
    return trimmed.replaceAll(',', '.');
  }
  return trimmed;
}

/// Resumen legible de las condiciones de una regla para mostrar en la tarjeta.
String ruleTriggersSummary(RuleRead rule) {
  final List<String> parts = <String>[];
  for (final RuleTrigger t in rule.attributes.triggers) {
    if (!(t.active ?? true)) continue;
    final String prefix = (t.prohibited ?? false) ? 'NO ' : '';
    final String label = ruleTriggerLabel(t.type);
    final String value = t.value.trim();
    if (value.isNotEmpty) {
      parts.add('$prefix$label "$value"');
    } else {
      parts.add('$prefix$label');
    }
  }
  return parts.join(' · ');
}

/// Construye el payload JSON para crear (`POST /v1/rules`) o actualizar
/// (`PUT /v1/rules/{id}`) una regla en Firefly III 6.3+ / 6.7+.
Map<String, dynamic> buildRuleApiPayload({
  required String title,
  required String ruleGroupId,
  required bool strict,
  required bool active,
  required List<Map<String, dynamic>> triggers,
  required List<Map<String, dynamic>> actions,
  String? description,
  String triggerEvent = 'store-journal',
  bool stopProcessing = false,
}) {
  final Map<String, dynamic> payload = <String, dynamic>{
    'title': title.trim(),
    'rule_group_id': ruleGroupId,
    'trigger': triggerEvent,
    'strict': strict,
    'active': active,
    'stop_processing': stopProcessing,
    'triggers': triggers,
    'actions': actions,
  };
  if (description != null && description.trim().isNotEmpty) {
    payload['description'] = description.trim();
  }
  return payload;
}
