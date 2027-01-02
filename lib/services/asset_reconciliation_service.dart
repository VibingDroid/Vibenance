import 'dart:convert';

import 'package:chopper/chopper.dart' show Response;
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';

/// Payload calculado para una transacción de reconciliación (revalorización o devaluación).
class ReconciliationPayload {
  const ReconciliationPayload({
    required this.diff,
    required this.isRevaluation,
    required this.sourceId,
    required this.destinationId,
    required this.amount,
  });

  final double diff;
  final bool isRevaluation;
  final String sourceId;
  final String destinationId;
  final String amount;
}

/// Servicio para gestionar reconciliaciones de activos (revalorizaciones / devaluaciones)
/// contra la API v1 de Firefly III.
class AssetReconciliationService {
  /// Busca la cuenta `reconciliation` compatible con la divisa del activo.
  /// Prioriza una cuyo nombre coincida con el del activo y, si no, cualquiera de la misma divisa.
  static AccountRead? selectReconciliationAccount({
    required AccountRead assetAccount,
    required List<AccountRead> reconciliationAccounts,
  }) {
    if (reconciliationAccounts.isEmpty) return null;

    final String assetCode = (assetAccount.attributes.currencyCode ?? '')
        .toUpperCase();
    final String assetCurrencyId = assetAccount.attributes.currencyId ?? '';
    final String assetNameLower = assetAccount.attributes.name.toLowerCase();

    final List<AccountRead> sameCurrency = reconciliationAccounts.where((
      AccountRead r,
    ) {
      final String rCode = (r.attributes.currencyCode ?? '').toUpperCase();
      final String rCurrencyId = r.attributes.currencyId ?? '';
      if (assetCode.isNotEmpty && rCode.isNotEmpty) {
        return rCode == assetCode;
      }
      if (assetCurrencyId.isNotEmpty && rCurrencyId.isNotEmpty) {
        return rCurrencyId == assetCurrencyId;
      }
      return true;
    }).toList();

    if (sameCurrency.isEmpty) return null;

    for (final AccountRead r in sameCurrency) {
      if (r.attributes.name.toLowerCase().contains(assetNameLower)) {
        return r;
      }
    }
    return sameCurrency.first;
  }

  /// Calcula dirección (`sourceId` / `destinationId`) e importe absoluto para la reconciliación.
  /// Devuelve `null` si la diferencia es despreciable (< 0.005).
  static ReconciliationPayload? buildPayload({
    required String assetAccountId,
    required String reconciliationAccountId,
    required double currentBalance,
    required double targetBalance,
    int decimalPlaces = 2,
  }) {
    final double diff = targetBalance - currentBalance;
    if (diff.abs() < 0.005) return null;

    final bool isRevaluation = diff > 0;
    final String sourceId = isRevaluation
        ? reconciliationAccountId
        : assetAccountId;
    final String destinationId = isRevaluation
        ? assetAccountId
        : reconciliationAccountId;
    final String amount = diff.abs().toStringAsFixed(decimalPlaces);

    return ReconciliationPayload(
      diff: diff,
      isRevaluation: isRevaluation,
      sourceId: sourceId,
      destinationId: destinationId,
      amount: amount,
    );
  }

  /// Construye la URL web de Firefly III para reconciliar una cuenta manualmente
  /// (útil si aún no existe ninguna cuenta de tipo `reconciliation` para esa divisa).
  static Uri? buildWebReconcileUri(Uri? apiHost, String accountId) {
    if (apiHost == null) return null;
    final List<String> segments = List<String>.from(apiHost.pathSegments);
    if (segments.isNotEmpty && segments.last == 'api') {
      segments.removeLast();
    }
    return apiHost.replace(
      pathSegments: <String>[...segments, 'accounts', 'reconcile', accountId],
    );
  }

  /// Obtiene de Firefly III la cuenta de reconciliación compatible para [assetAccount].
  static Future<AccountRead?> findReconciliationAccount({
    required FireflyIii api,
    required AccountRead assetAccount,
  }) async {
    final Response<AccountArray> resp = await api.v1AccountsGet(
      type: AccountTypeFilter.reconciliationAccount,
      limit: 100,
    );
    if (!resp.isSuccessful || resp.body == null) {
      return null;
    }
    return selectReconciliationAccount(
      assetAccount: assetAccount,
      reconciliationAccounts: resp.body!.data,
    );
  }

  /// Detecta la fecha de la última valoración conocida de la cuenta
  /// (última reconciliación, balance inicial o última actividad).
  static Future<DateTime> detectLastValuationDate({
    required FireflyIii api,
    required AccountRead assetAccount,
  }) async {
    DateTime? latest;
    try {
      final Response<TransactionArray> resp = await api
          .v1AccountsIdTransactionsGet(
            id: assetAccount.id,
            limit: 50,
            type: TransactionTypeFilter.all,
          );
      if (resp.isSuccessful && resp.body != null) {
        for (final TransactionRead tx in resp.body!.data) {
          for (final TransactionSplit split in tx.attributes.transactions) {
            if (split.type == TransactionTypeProperty.reconciliation ||
                split.type == TransactionTypeProperty.openingBalance) {
              final DateTime d = split.date.toLocal();
              if (latest == null || d.isAfter(latest)) {
                latest = d;
              }
            }
          }
        }
      }
    } catch (_) {}

    if (latest != null) return latest;
    if (assetAccount.attributes.openingBalanceDate != null) {
      return assetAccount.attributes.openingBalanceDate!.toLocal();
    }
    if (assetAccount.attributes.lastActivity != null) {
      return assetAccount.attributes.lastActivity!.toLocal();
    }
    return DateTime.now();
  }

  /// Crea la transacción de reconciliación en Firefly III.
  static Future<TransactionSingle> createReconciliation({
    required FireflyIii api,
    required AccountRead assetAccount,
    required AccountRead reconciliationAccount,
    required double currentBalance,
    required double targetBalance,
    required DateTime date,
    required String description,
    String? notes,
  }) async {
    final int decimals = assetAccount.attributes.currencyDecimalPlaces ?? 2;
    final ReconciliationPayload? payload = buildPayload(
      assetAccountId: assetAccount.id,
      reconciliationAccountId: reconciliationAccount.id,
      currentBalance: currentBalance,
      targetBalance: targetBalance,
      decimalPlaces: decimals,
    );
    if (payload == null) {
      throw Exception('El nuevo valor coincide con el saldo actual');
    }

    final DateTime cleanDate = DateTime(date.year, date.month, date.day, 12, 0);

    final TransactionStore body = TransactionStore(
      errorIfDuplicateHash: false,
      applyRules: false,
      fireWebhooks: true,
      transactions: <TransactionSplitStore>[
        TransactionSplitStore(
          type: TransactionTypeProperty.reconciliation,
          date: cleanDate,
          amount: payload.amount,
          description: description.trim(),
          sourceId: payload.sourceId,
          destinationId: payload.destinationId,
          currencyId: assetAccount.attributes.currencyId,
          notes: (notes != null && notes.trim().isNotEmpty)
              ? notes.trim()
              : null,
          order: 0,
          reconciled: false,
        ),
      ],
    );

    final Response<TransactionSingle> resp = await api.v1TransactionsPost(
      body: body,
    );

    if (!resp.isSuccessful || resp.body == null) {
      String errorMessage = 'HTTP ${resp.statusCode}';
      try {
        final dynamic decoded = jsonDecode(resp.error.toString());
        if (decoded is Map<String, dynamic> && decoded['message'] is String) {
          errorMessage = decoded['message'] as String;
        }
      } catch (_) {}
      throw Exception('Error al crear reconciliación: $errorMessage');
    }

    return resp.body!;
  }
}
