import 'dart:async';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/offline_cache.dart';
import 'package:vibenance/pages/bills.dart';
import 'package:vibenance/pages/bills/bill_helpers.dart';
import 'package:vibenance/pages/home.dart';
import 'package:vibenance/pages/home/transactions.dart';
import 'package:vibenance/pages/home/transactions/filter.dart';
import 'package:vibenance/pages/piggybanks.dart';
import 'package:vibenance/pages/recap.dart';
import 'package:vibenance/pages/recurrences.dart';
import 'package:vibenance/services/financial_recap_service.dart';
import 'package:vibenance/settings.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/utils/finance_insights.dart';
import 'package:vibenance/utils/recurrence_forecast.dart';
import 'package:vibenance/widgets/bank_logo_badge.dart';

/// Cuenta simplificada para la pantalla de inicio.
class _Account {
  const _Account({
    required this.id,
    required this.name,
    required this.balance,
    required this.role,
    this.iban,
    this.includeNetWorth = true,
    this.isCreditLiability = false,
    this.isLiability = false,
    this.active = true,
    this.account,
  });
  final String id;
  final String name;
  final double balance;
  final String role;
  final String? iban;
  final bool includeNetWorth;
  final bool isCreditLiability;
  final bool isLiability;
  final bool active;
  final AccountRead? account;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'balance': balance,
    'role': role,
    if (iban != null) 'iban': iban,
    'includeNetWorth': includeNetWorth,
    'isCreditLiability': isCreditLiability,
    'isLiability': isLiability,
    'active': active,
  };

  factory _Account.fromJson(Map<String, dynamic> json) => _Account(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    balance: (json['balance'] as num?)?.toDouble() ?? 0.0,
    role: json['role'] as String? ?? '',
    iban: json['iban'] as String?,
    includeNetWorth: json['includeNetWorth'] as bool? ?? true,
    isCreditLiability: json['isCreditLiability'] as bool? ?? false,
    isLiability: json['isLiability'] as bool? ?? false,
    active: json['active'] as bool? ?? true,
  );

  AccountRead toAccountRead() {
    if (account != null) {
      return account!;
    }
    return AccountRead(
      id: id,
      type: 'accounts',
      attributes: AccountProperties(
        name: name,
        currentBalance: balance.toString(),
        type: ShortAccountTypeProperty.asset,
        includeNetWorth: includeNetWorth,
      ),
    );
  }
}

class _PiggySummaryItem {
  const _PiggySummaryItem({
    required this.id,
    required this.name,
    required this.currentAmount,
    required this.targetAmount,
    required this.percentage,
  });
  final String id;
  final String name;
  final double currentAmount;
  final double targetAmount;
  final double percentage;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'currentAmount': currentAmount,
    'targetAmount': targetAmount,
    'percentage': percentage,
  };

  factory _PiggySummaryItem.fromJson(Map<String, dynamic> json) =>
      _PiggySummaryItem(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        currentAmount: (json['currentAmount'] as num?)?.toDouble() ?? 0.0,
        targetAmount: (json['targetAmount'] as num?)?.toDouble() ?? 0.0,
        percentage: (json['percentage'] as num?)?.toDouble() ?? 0.0,
      );
}

class _BillSummaryItem {
  const _BillSummaryItem({
    required this.id,
    required this.name,
    required this.amount,
    required this.paid,
    this.dateIso,
  });
  final String id;
  final String name;
  final double amount;
  final bool paid;
  final String? dateIso;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'amount': amount,
    'paid': paid,
    if (dateIso != null) 'dateIso': dateIso,
  };

  factory _BillSummaryItem.fromJson(Map<String, dynamic> json) =>
      _BillSummaryItem(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        paid: json['paid'] as bool? ?? false,
        dateIso: json['dateIso'] as String?,
      );
}

class _RecurrenceSummaryItem {
  const _RecurrenceSummaryItem({
    required this.id,
    required this.title,
    required this.type,
    required this.amount,
    required this.matched,
    required this.overdue,
    this.dateIso,
  });
  final String id;
  final String title;
  final String type; // 'withdrawal' | 'deposit' | 'transfer'
  final double amount;
  final bool matched;
  final bool overdue;
  final String? dateIso;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'type': type,
    'amount': amount,
    'matched': matched,
    'overdue': overdue,
    if (dateIso != null) 'dateIso': dateIso,
  };

  factory _RecurrenceSummaryItem.fromJson(Map<String, dynamic> json) =>
      _RecurrenceSummaryItem(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? '',
        type: json['type'] as String? ?? 'withdrawal',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        matched: json['matched'] as bool? ?? false,
        overdue: json['overdue'] as bool? ?? false,
        dateIso: json['dateIso'] as String?,
      );
}

class _SummaryData {
  const _SummaryData({
    required this.accounts,
    required this.income,
    required this.expense,
    this.history = const <double>[],
    this.piggyBanks = const <_PiggySummaryItem>[],
    this.piggySavedTotal = 0.0,
    this.piggyTargetTotal = 0.0,
    this.bills = const <_BillSummaryItem>[],
    this.billsPaidTotal = 0.0,
    this.billsPendingTotal = 0.0,
    this.billsPaidCount = 0,
    this.billsPendingCount = 0,
    this.recurrences = const <_RecurrenceSummaryItem>[],
    this.recurringPendingIncome = 0.0,
    this.recurringPendingExpense = 0.0,
    this.recurringPendingTransfer = 0.0,
    this.recurringMatchedCount = 0,
    this.recurringPendingCount = 0,
    this.budgetLimitTotal = 0.0,
    this.budgetSpentTotal = 0.0,
  });
  final List<_Account> accounts;
  final double income;
  final double expense;
  final List<double> history;
  final List<_PiggySummaryItem> piggyBanks;
  final double piggySavedTotal;
  final double piggyTargetTotal;
  final List<_BillSummaryItem> bills;
  final double billsPaidTotal;
  final double billsPendingTotal;
  final int billsPaidCount;
  final int billsPendingCount;
  final List<_RecurrenceSummaryItem> recurrences;
  final double recurringPendingIncome;
  final double recurringPendingExpense;
  final double recurringPendingTransfer;
  final int recurringMatchedCount;
  final int recurringPendingCount;
  final double budgetLimitTotal;
  final double budgetSpentTotal;

  double get budgetRemaining => budgetLimitTotal > budgetSpentTotal
      ? budgetLimitTotal - budgetSpentTotal
      : 0.0;

  double get total => accounts
      .where((_Account c) => c.active && c.includeNetWorth && !c.isLiability)
      .fold(0.0, (double a, _Account c) => a + c.balance);

  Map<String, dynamic> toJson() => <String, dynamic>{
    'accounts': accounts.map((_Account a) => a.toJson()).toList(),
    'income': income,
    'expense': expense,
    'history': history,
    'piggyBanks': piggyBanks.map((_PiggySummaryItem p) => p.toJson()).toList(),
    'piggySavedTotal': piggySavedTotal,
    'piggyTargetTotal': piggyTargetTotal,
    'bills': bills.map((_BillSummaryItem b) => b.toJson()).toList(),
    'billsPaidTotal': billsPaidTotal,
    'billsPendingTotal': billsPendingTotal,
    'billsPaidCount': billsPaidCount,
    'billsPendingCount': billsPendingCount,
    'recurrences': recurrences
        .map((_RecurrenceSummaryItem r) => r.toJson())
        .toList(),
    'recurringPendingIncome': recurringPendingIncome,
    'recurringPendingExpense': recurringPendingExpense,
    'recurringPendingTransfer': recurringPendingTransfer,
    'recurringMatchedCount': recurringMatchedCount,
    'recurringPendingCount': recurringPendingCount,
    'budgetLimitTotal': budgetLimitTotal,
    'budgetSpentTotal': budgetSpentTotal,
  };

  factory _SummaryData.fromJson(Map<String, dynamic> json) => _SummaryData(
    accounts:
        (json['accounts'] as List<dynamic>?)
            ?.map((dynamic a) => _Account.fromJson(a as Map<String, dynamic>))
            .toList() ??
        <_Account>[],
    income: (json['income'] as num?)?.toDouble() ?? 0.0,
    expense: (json['expense'] as num?)?.toDouble() ?? 0.0,
    history:
        (json['history'] as List<dynamic>?)
            ?.map((dynamic e) => (e as num).toDouble())
            .toList() ??
        const <double>[],
    piggyBanks:
        (json['piggyBanks'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .map(_PiggySummaryItem.fromJson)
            .toList() ??
        const <_PiggySummaryItem>[],
    piggySavedTotal: (json['piggySavedTotal'] as num?)?.toDouble() ?? 0.0,
    piggyTargetTotal: (json['piggyTargetTotal'] as num?)?.toDouble() ?? 0.0,
    bills:
        (json['bills'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .map(_BillSummaryItem.fromJson)
            .toList() ??
        const <_BillSummaryItem>[],
    billsPaidTotal: (json['billsPaidTotal'] as num?)?.toDouble() ?? 0.0,
    billsPendingTotal: (json['billsPendingTotal'] as num?)?.toDouble() ?? 0.0,
    billsPaidCount: (json['billsPaidCount'] as num?)?.toInt() ?? 0,
    billsPendingCount: (json['billsPendingCount'] as num?)?.toInt() ?? 0,
    recurrences:
        (json['recurrences'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .map(_RecurrenceSummaryItem.fromJson)
            .toList() ??
        const <_RecurrenceSummaryItem>[],
    recurringPendingIncome:
        (json['recurringPendingIncome'] as num?)?.toDouble() ?? 0.0,
    recurringPendingExpense:
        (json['recurringPendingExpense'] as num?)?.toDouble() ?? 0.0,
    recurringPendingTransfer:
        (json['recurringPendingTransfer'] as num?)?.toDouble() ?? 0.0,
    recurringMatchedCount:
        (json['recurringMatchedCount'] as num?)?.toInt() ?? 0,
    recurringPendingCount:
        (json['recurringPendingCount'] as num?)?.toInt() ?? 0,
    budgetLimitTotal: (json['budgetLimitTotal'] as num?)?.toDouble() ?? 0.0,
    budgetSpentTotal: (json['budgetSpentTotal'] as num?)?.toDouble() ?? 0.0,
  );
}

/// Pantalla de Inicio : patrimonio, resumen del mes y cuentas.
class HomeSummary extends StatefulWidget {
  const HomeSummary({super.key});

  @override
  State<HomeSummary> createState() => _HomeSummaryState();
}

class _HomeSummaryState extends State<HomeSummary>
    with AutomaticKeepAliveClientMixin {
  late Future<_SummaryData> _future;
  _SummaryData? _initialData;

  HomePatrimonyPeriod? _currentPeriod;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final dynamic cached = OfflineCache.instance.getJsonSync('summary_data');
    if (cached is Map<String, dynamic>) {
      try {
        _initialData = _SummaryData.fromJson(cached);
      } catch (_) {}
    }
    _future = _fetch();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.key == null) return;
      if (!isRecapSeasonActive()) {
        context.read<PageActions>().set(widget.key!, null);
        return;
      }
      final int targetYear = recapTargetYear();
      context.read<PageActions>().set(widget.key!, <Widget>[
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: TextButton.icon(
            onPressed: () => FinancialRecapPage.open(context, year: targetYear),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 34),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: FtColors.primary.withValues(alpha: 0.14),
              foregroundColor: FtColors.primaryOf(context),
              shape: const StadiumBorder(),
            ),
            icon: const Icon(Icons.auto_awesome_rounded, size: 16),
            label: Text(
              'Recap $targetYear',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ]);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final HomePatrimonyPeriod period = context
        .watch<SettingsProvider>()
        .homePatrimonyPeriod;
    if (_currentPeriod != null && _currentPeriod != period) {
      _currentPeriod = period;
      _refresh();
    } else {
      _currentPeriod = period;
    }
  }

  Future<_SummaryData> _fetch() async {
    final FireflyIii api = context.read<FireflyService>().api;
    final SettingsProvider settings = context.read<SettingsProvider>();
    final HomePatrimonyPeriod period = settings.homePatrimonyPeriod;
    final CurrencyRead currency = context
        .read<FireflyService>()
        .defaultCurrency;
    final DateTime now = DateTime.now();
    final String start = DateFormat(
      'yyyy-MM-dd',
      'en_US',
    ).format(DateTime(now.year, now.month, 1));
    final String end = DateFormat('yyyy-MM-dd', 'en_US').format(now);
    final String chartStart = DateFormat(
      'yyyy-MM-dd',
      'en_US',
    ).format(period.getStartDate(now));

    final V1ChartAccountOverviewGetPeriod apiPeriod = switch (period) {
      HomePatrimonyPeriod.oneMonth => V1ChartAccountOverviewGetPeriod.value_1d,
      HomePatrimonyPeriod.threeMonths =>
        V1ChartAccountOverviewGetPeriod.value_1d,
      HomePatrimonyPeriod.sixMonths => V1ChartAccountOverviewGetPeriod.value_1w,
      HomePatrimonyPeriod.oneYear => V1ChartAccountOverviewGetPeriod.value_1w,
      HomePatrimonyPeriod.allTime => V1ChartAccountOverviewGetPeriod.value_1m,
    };

    try {
      final (
        Response<AccountArray> respAssets,
        Response<AccountArray> respLiab,
        Response<InsightTotal> incomeR,
        Response<InsightTotal> expenseR,
        Response<List<ChartDataSet>> chartR,
      ) = await (
        api.v1AccountsGet(type: AccountTypeFilter.assetAccount, limit: 100),
        api.v1AccountsGet(type: AccountTypeFilter.liabilities, limit: 100),
        api.v1InsightIncomeTotalGet(start: start, end: end),
        api.v1InsightExpenseTotalGet(start: start, end: end),
        api.v1ChartAccountOverviewGet(
          start: chartStart,
          end: end,
          period: apiPeriod,
          preselected: V1ChartAccountOverviewGetPreselected.all,
        ),
      ).wait;

      final List<AccountRead> allFetchedAccounts = <AccountRead>[
        ...?respAssets.body?.data,
        ...?respLiab.body?.data,
      ];
      final List<_Account> accounts = <_Account>[];
      final Map<String, bool> includeInNetWorth = <String, bool>{};
      final Map<String, bool> activeByName = <String, bool>{};
      final Map<String, bool> isAssetByName = <String, bool>{};
      final Map<String, bool> isCreditLiabilityByName = <String, bool>{};
      final Set<String> liabilityNames = <String>{};
      for (final AccountRead a in allFetchedAccounts) {
        final String name = a.attributes.name.trim();
        final bool incNetWorth = a.attributes.includeNetWorth ?? true;
        final bool active = a.attributes.active ?? true;
        includeInNetWorth[name] = incNetWorth;
        activeByName[name] = active;
        final bool isLiab =
            a.attributes.type == ShortAccountTypeProperty.liability ||
            a.attributes.type == ShortAccountTypeProperty.liabilities ||
            (a.attributes.type.value?.toLowerCase().contains('liab') ?? false);
        isAssetByName[name] = !isLiab;
        final bool isCreditLiability = isLiab && a.isCreditLiability;
        if (isLiab) {
          liabilityNames.add(name);
          isCreditLiabilityByName[name] = isCreditLiability;
        }
        final double bal =
            double.tryParse(a.attributes.currentBalance ?? '0') ?? 0.0;
        final double effectiveBal = isLiab
            ? (isCreditLiability ? bal.abs() : (bal < 0 ? bal : -bal.abs()))
            : bal;
        if (incNetWorth && effectiveBal.abs() > 0.0001) {
          accounts.add(
            _Account(
              id: a.id,
              name: name,
              balance: effectiveBal,
              role: a.attributes.accountRole?.value ?? '',
              iban: a.attributes.iban,
              includeNetWorth: incNetWorth,
              isCreditLiability: isCreditLiability,
              isLiability: isLiab,
              active: active,
              account: a,
            ),
          );
        }
      }

      // El sparkline del banner refleja el Saldo Total: solo cuentas de
      // activos activas incluidas en el patrimonio con la misma resolución,
      // normalización temporal e inyección en vivo que Evolución de Saldo.
      final Map<DateTime, double> dailyTotals = <DateTime, double>{};
      final List<ChartDataSet>? chartItems = chartR.body;
      if (chartItems != null) {
        for (final ChartDataSet item in chartItems) {
          final String label = item.label ?? '';
          if (includeInNetWorth[label] != true) {
            continue;
          }
          if (isAssetByName[label] != true) {
            continue;
          }
          if (item.entries is Map<String, dynamic>) {
            final Map<String, dynamic> entries =
                item.entries as Map<String, dynamic>;
            for (final MapEntry<String, dynamic> e in entries.entries) {
              final DateTime? date = DateTime.tryParse(e.key);
              if (date == null) continue;
              final DateTime normalizedDate = DateTime(
                date.year,
                date.month,
                date.day,
              );
              final double rawVal = double.tryParse(e.value.toString()) ?? 0.0;
              dailyTotals[normalizedDate] =
                  (dailyTotals[normalizedDate] ?? 0.0) + rawVal;
            }
          }
        }
      }
      final List<DateTime> sortedDates = dailyTotals.keys.toList()..sort();
      final List<double> history = sortedDates
          .map((DateTime k) => dailyTotals[k]!)
          .toList();

      // Inyectar el saldo agregado vivo de hoy al final del sparkline para que
      // coincida exactamente con la cifra principal del banner.
      final DateTime today = DateTime(now.year, now.month, now.day);
      final double liveTotal = accounts
          .where(
            (_Account c) => c.active && c.includeNetWorth && !c.isLiability,
          )
          .fold(0.0, (double a, _Account c) => a + c.balance);
      if (history.isNotEmpty) {
        if (sortedDates.last == today) {
          history[history.length - 1] = liveTotal;
        } else {
          history.add(liveTotal);
        }
      } else {
        history.add(liveTotal);
      }
      if (history.length == 1) {
        history.insert(0, history.first);
      }

      double sum(Iterable<InsightTotalEntry>? e) {
        double s = 0;
        for (final InsightTotalEntry x in e ?? <InsightTotalEntry>[]) {
          if (x.currencyId != null && x.currencyId != currency.id) {
            continue;
          }
          s += (x.differenceFloat ?? 0).abs();
        }
        return s;
      }

      final List<_PiggySummaryItem> piggyItems = <_PiggySummaryItem>[];
      double piggySavedTotal = 0.0;
      double piggyTargetTotal = 0.0;
      try {
        final Response<PiggyBankArray> respPiggies = await api.v1PiggyBanksGet(
          page: 1,
          limit: 100,
        );
        final List<PiggyBankRead> activePiggies =
            (respPiggies.body?.data ?? <PiggyBankRead>[])
                .where((PiggyBankRead p) => p.attributes.active ?? false)
                .toList();
        for (final PiggyBankRead p in activePiggies) {
          final double cur =
              double.tryParse(p.attributes.currentAmount ?? '0') ?? 0.0;
          final double tgt =
              double.tryParse(p.attributes.targetAmount ?? '0') ?? 0.0;
          final double pct =
              p.attributes.percentage?.toDouble() ??
              (tgt > 0 ? (cur / tgt * 100).clamp(0.0, 100.0) : 0.0);
          piggySavedTotal += cur;
          piggyTargetTotal += tgt;
          piggyItems.add(
            _PiggySummaryItem(
              id: p.id,
              name: p.attributes.name,
              currentAmount: cur,
              targetAmount: tgt,
              percentage: pct,
            ),
          );
        }
        piggyItems.sort(
          (_PiggySummaryItem a, _PiggySummaryItem b) =>
              b.currentAmount.compareTo(a.currentAmount),
        );
      } catch (_) {}

      final List<_BillSummaryItem> billItems = <_BillSummaryItem>[];
      List<BillRead> activeBills = <BillRead>[];
      double billsPaidTotal = 0.0;
      double billsPendingTotal = 0.0;
      int billsPaidCount = 0;
      int billsPendingCount = 0;
      try {
        final String monthEndStr = DateFormat(
          'yyyy-MM-dd',
          'en_US',
        ).format(DateTime(now.year, now.month + 1, 0));
        final Response<BillArray> respBills = await api.v1BillsGet(
          page: 1,
          limit: 100,
          start: start,
          end: monthEndStr,
        );
        activeBills = (respBills.body?.data ?? <BillRead>[])
            .where((BillRead b) => b.attributes.active ?? true)
            .toList();
        for (final BillRead b in activeBills) {
          final BillPeriodStatus st = billPeriodStatus(b, now: now);
          if (st == BillPeriodStatus.paid) {
            final double paidAmt = billPaidAmountInPeriod(b);
            billsPaidTotal += paidAmt;
            billsPaidCount++;
            billItems.add(
              _BillSummaryItem(
                id: b.id,
                name: b.attributes.name ?? 'Factura',
                amount: paidAmt,
                paid: true,
                dateIso: billLastPaidDate(b)?.toIso8601String(),
              ),
            );
          } else if (st == BillPeriodStatus.dueSoon ||
              st == BillPeriodStatus.expected) {
            final double avgAmt = billAverageAmount(b);
            billsPendingTotal += avgAmt;
            billsPendingCount++;
            billItems.add(
              _BillSummaryItem(
                id: b.id,
                name: b.attributes.name ?? 'Factura',
                amount: avgAmt,
                paid: false,
                dateIso: billNextDateInPeriod(b)?.toIso8601String(),
              ),
            );
          }
        }
        billItems.sort((_BillSummaryItem a, _BillSummaryItem b) {
          if (a.paid != b.paid) return a.paid ? 1 : -1;
          return (a.dateIso ?? '').compareTo(b.dateIso ?? '');
        });
      } catch (_) {}

      final List<_RecurrenceSummaryItem> recurrenceItems =
          <_RecurrenceSummaryItem>[];
      double recurringPendingIncome = 0.0;
      double recurringPendingExpense = 0.0;
      double recurringPendingTransfer = 0.0;
      int recurringMatchedCount = 0;
      int recurringPendingCount = 0;
      try {
        final DateTime monthStart = DateTime(now.year, now.month, 1);
        final DateTime monthEnd = DateTime(now.year, now.month + 1, 0);
        final DateFormat df = DateFormat('yyyy-MM-dd', 'en_US');
        final String txStart = df.format(
          monthStart.subtract(const Duration(days: 5)),
        );
        final String txEnd = df.format(monthEnd.add(const Duration(days: 5)));
        final (
          Response<RecurrenceArray> respRecs,
          Response<TransactionArray> respMonthTxs,
        ) = await (
          api.v1RecurrencesGet(page: 1, limit: 100),
          api.v1TransactionsGet(
            start: txStart,
            end: txEnd,
            page: 1,
            limit: 100,
          ),
        ).wait;
        final List<RecurrenceRead> recs =
            respRecs.body?.data ?? <RecurrenceRead>[];
        if (recs.isNotEmpty) {
          final List<TransactionRead> monthTxs = <TransactionRead>[
            ...?respMonthTxs.body?.data,
          ];
          final int totalTxPages =
              respMonthTxs.body?.meta.pagination?.totalPages ?? 1;
          for (int p = 2; p <= totalTxPages && p <= 4; p++) {
            final Response<TransactionArray> extra = await api
                .v1TransactionsGet(
                  start: txStart,
                  end: txEnd,
                  page: p,
                  limit: 100,
                );
            if (extra.isSuccessful && extra.body != null) {
              monthTxs.addAll(extra.body!.data);
            }
          }
          final RecurrenceMonthForecast forecast =
              computeRecurrenceMonthForecast(
                recurrences: recs,
                realTransactions: monthTxs,
                year: now.year,
                month: now.month,
                activeBills: activeBills,
                now: now,
              );
          recurringPendingIncome = forecast.pendingIncome;
          recurringPendingExpense = forecast.pendingExpenseExcludingBills;
          recurringPendingTransfer = forecast.pendingTransfer;
          recurringMatchedCount = forecast.matchedCount;
          recurringPendingCount = forecast.pendingCount + forecast.overdueCount;

          final List<RecurrenceOccurrenceMatch> sorted =
              List<RecurrenceOccurrenceMatch>.of(forecast.occurrences)..sort((
                RecurrenceOccurrenceMatch a,
                RecurrenceOccurrenceMatch b,
              ) {
                if (a.isMatched != b.isMatched) return a.isMatched ? 1 : -1;
                return a.expectedDate.compareTo(b.expectedDate);
              });
          for (final RecurrenceOccurrenceMatch o in sorted.take(3)) {
            recurrenceItems.add(
              _RecurrenceSummaryItem(
                id: o.recurrence.id,
                title: o.title,
                type: o.type.value ?? 'withdrawal',
                amount: o.effectiveAmount,
                matched: o.isMatched,
                overdue: o.status == RecurrenceOccurrenceStatus.overdue,
                dateIso: o.expectedDate.toIso8601String(),
              ),
            );
          }
        }
      } catch (_) {}

      double budgetLimitTotal = 0.0;
      double budgetSpentTotal = 0.0;
      try {
        final String monthEndStr = DateFormat(
          'yyyy-MM-dd',
          'en_US',
        ).format(DateTime(now.year, now.month + 1, 0));
        final (
          Response<BudgetArray> respBudgets,
          Response<BudgetLimitArray> respBudgetLimits,
        ) = await (
          api.v1BudgetsGet(start: start, end: monthEndStr, limit: 100),
          api.v1BudgetLimitsGet(start: start, end: monthEndStr),
        ).wait;
        final MonthlyBudgetTotals budgetTotals = computeMonthlyBudgetTotals(
          budgets: respBudgets.body?.data ?? <BudgetRead>[],
          limits: respBudgetLimits.body?.data ?? <BudgetLimitRead>[],
          currencyId: currency.id,
        );
        budgetLimitTotal = budgetTotals.limitTotal;
        budgetSpentTotal = budgetTotals.spentTotal;
      } catch (_) {}

      final _SummaryData result = _SummaryData(
        accounts: accounts,
        income: sum(incomeR.body),
        expense: sum(expenseR.body),
        history: history,
        piggyBanks: piggyItems.take(3).toList(),
        piggySavedTotal: piggySavedTotal,
        piggyTargetTotal: piggyTargetTotal,
        bills: billItems.take(3).toList(),
        billsPaidTotal: billsPaidTotal,
        billsPendingTotal: billsPendingTotal,
        billsPaidCount: billsPaidCount,
        billsPendingCount: billsPendingCount,
        recurrences: recurrenceItems,
        recurringPendingIncome: recurringPendingIncome,
        recurringPendingExpense: recurringPendingExpense,
        recurringPendingTransfer: recurringPendingTransfer,
        recurringMatchedCount: recurringMatchedCount,
        recurringPendingCount: recurringPendingCount,
        budgetLimitTotal: budgetLimitTotal,
        budgetSpentTotal: budgetSpentTotal,
      );

      unawaited(
        OfflineCache.instance.saveJson('summary_data', result.toJson()),
      );
      return result;
    } catch (e) {
      final dynamic cached = await OfflineCache.instance.getJson(
        'summary_data',
      );
      if (cached is Map<String, dynamic>) {
        return _SummaryData.fromJson(cached);
      }
      rethrow;
    }
  }

  Future<void> _refresh() async {
    setState(() => _future = _fetch());
    await _future;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    context.watch<SettingsProvider>();
    final CurrencyRead currency = context
        .read<FireflyService>()
        .defaultCurrency;
    return FutureBuilder<_SummaryData>(
      future: _future,
      initialData: _initialData,
      builder: (BuildContext context, AsyncSnapshot<_SummaryData> snapshot) {
        if (!snapshot.hasData &&
            snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final _SummaryData? data = snapshot.data ?? _initialData;
        if (data == null) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                "No se pudo cargar el inicio.\n${snapshot.error ?? ''}",
              ),
            ),
          );
        }

        return RefreshIndicator.adaptive(
          onRefresh: _refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
            children: <Widget>[
              _PatrimonyCard(
                total: data.total,
                income: data.income,
                expense: data.expense,
                history: data.history,
                piggySavedTotal: data.piggySavedTotal,
                billsPendingTotal: data.billsPendingTotal,
                recurringPendingIncome: data.recurringPendingIncome,
                recurringPendingExpense: data.recurringPendingExpense,
                budgetLimitTotal: data.budgetLimitTotal,
                budgetSpentTotal: data.budgetSpentTotal,
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(
                  "Tus cuentas",
                  style: Theme.of(context).textTheme.titleMedium!.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Card(
                child: Column(
                  children: <Widget>[
                    for (int i = 0; i < data.accounts.length; i++) ...<Widget>[
                      if (i > 0)
                        Divider(
                          height: 1,
                          indent: 60,
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ListTile(
                        leading: BankLogoBadge(
                          accountName: data.accounts[i].name,
                          iban: data.accounts[i].iban,
                          type: data.accounts[i].isLiability
                              ? ShortAccountTypeProperty.liability
                              : (data.accounts[i].role == 'cashWalletAsset'
                                    ? ShortAccountTypeProperty.cash
                                    : ShortAccountTypeProperty.asset),
                          size: 40,
                        ),
                        title: Text(
                          data.accounts[i].name,
                          style: Theme.of(context).textTheme.bodyLarge!
                              .copyWith(fontWeight: FontWeight.w600),
                        ),
                        trailing: Text(
                          currency.fmt(
                            data.accounts[i].balance,
                            context: context,
                          ),
                          style: Theme.of(context).textTheme.titleSmall!
                              .copyWith(
                                fontWeight: FontWeight.w700,
                                color: data.accounts[i].isCreditLiability
                                    ? FtColors.incomeOf(context)
                                    : (data.accounts[i].balance >= 0
                                          ? Theme.of(
                                              context,
                                            ).colorScheme.onSurface
                                          : FtColors.coralOf(context)),
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                        onTap: () {
                          final AccountRead acc = data.accounts[i]
                              .toAccountRead();
                          final HomePageState? homeState = context
                              .findAncestorStateOfType<HomePageState>();
                          if (homeState != null) {
                            homeState.openTransactionsForAccount(acc);
                          } else {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (BuildContext context) => Scaffold(
                                  appBar: AppBar(
                                    title: Text(acc.attributes.name),
                                  ),
                                  body: HomeTransactions(
                                    filters: TransactionFilters(account: acc),
                                  ),
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    ],
                  ],
                ),
              ),
              if (data.piggyBanks.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        'Huchas de ahorro',
                        style: Theme.of(context).textTheme.titleMedium!
                            .copyWith(fontWeight: FontWeight.w700),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (BuildContext context) => Scaffold(
                                appBar: AppBar(title: const Text('Huchas')),
                                body: const PiggyBanksPage(),
                              ),
                            ),
                          );
                        },
                        child: const Text('Ver todas'),
                      ),
                    ],
                  ),
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Text(
                              'Reservado',
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                            Text(
                              currency.fmt(
                                data.piggySavedTotal,
                                context: context,
                              ),
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: FtColors.incomeOf(context),
                                    fontFeatures: const <FontFeature>[
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        for (
                          int i = 0;
                          i < data.piggyBanks.length;
                          i++
                        ) ...<Widget>[
                          if (i > 0) const SizedBox(height: 10),
                          Builder(
                            builder: (BuildContext context) {
                              final _PiggySummaryItem p = data.piggyBanks[i];
                              final double ratio = p.targetAmount > 0
                                  ? (p.percentage / 100).clamp(0.0, 1.0)
                                  : 0.0;
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: <Widget>[
                                      Expanded(
                                        child: Text(
                                          p.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        p.targetAmount > 0
                                            ? '${currency.fmt(p.currentAmount, context: context)} / ${currency.fmt(p.targetAmount, context: context)}'
                                            : currency.fmt(
                                                p.currentAmount,
                                                context: context,
                                              ),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              fontFeatures: const <FontFeature>[
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                      ),
                                    ],
                                  ),
                                  if (p.targetAmount > 0) ...<Widget>[
                                    const SizedBox(height: 4),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: LinearProgressIndicator(
                                        value: ratio,
                                        minHeight: 5,
                                        backgroundColor: Theme.of(
                                          context,
                                        ).colorScheme.surfaceContainerHighest,
                                      ),
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              if (data.recurrences.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        'Previsión del mes',
                        style: Theme.of(context).textTheme.titleMedium!
                            .copyWith(fontWeight: FontWeight.w700),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.of(context)
                              .push<void>(
                                MaterialPageRoute<void>(
                                  builder: (BuildContext context) =>
                                      const RecurrencesPage(standalone: true),
                                ),
                              )
                              .then((_) => _refresh());
                        },
                        child: const Text('Ver todas'),
                      ),
                    ],
                  ),
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: <Widget>[
                            if (data.recurringPendingIncome > 0.005)
                              _ForecastChip(
                                icon: Icons.arrow_upward_rounded,
                                label:
                                    'Ingresos pend. +${currency.fmt(data.recurringPendingIncome, context: context)}',
                                color: FtColors.incomeOf(context),
                              ),
                            if (data.recurringPendingExpense > 0.005)
                              _ForecastChip(
                                icon: Icons.arrow_downward_rounded,
                                label:
                                    'Gastos pend. -${currency.fmt(data.recurringPendingExpense, context: context)}',
                                color: FtColors.coralOf(context),
                              ),
                            if (data.recurringPendingTransfer > 0.005)
                              _ForecastChip(
                                icon: Icons.swap_horiz_rounded,
                                label:
                                    'Traspasos ${currency.fmt(data.recurringPendingTransfer, context: context)}',
                                color: FtColors.transferOf(context),
                              ),
                            if (data.budgetRemaining > 0.005)
                              _ForecastChip(
                                icon: Icons.pie_chart_outline_rounded,
                                label:
                                    'Presupuesto rest. -${currency.fmt(data.budgetRemaining, context: context)}',
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            if (data.recurringPendingCount == 0 &&
                                data.recurringMatchedCount > 0)
                              _ForecastChip(
                                icon: Icons.check_circle_outline,
                                label:
                                    '${data.recurringMatchedCount} cumplidas este mes',
                                color: FtColors.incomeOf(context),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        for (
                          int i = 0;
                          i < data.recurrences.length;
                          i++
                        ) ...<Widget>[
                          if (i > 0) const SizedBox(height: 8),
                          Builder(
                            builder: (BuildContext context) {
                              final _RecurrenceSummaryItem r =
                                  data.recurrences[i];
                              final DateTime? dt = r.dateIso != null
                                  ? DateTime.tryParse(r.dateIso!)?.toLocal()
                                  : null;
                              final String dateStr = dt != null
                                  ? DateFormat.MMMd(
                                      Localizations.localeOf(
                                        context,
                                      ).toString(),
                                    ).format(dt)
                                  : '';
                              final Color typeColor = switch (r.type) {
                                'deposit' => FtColors.incomeOf(context),
                                'transfer' => FtColors.transferOf(context),
                                _ => FtColors.coralOf(context),
                              };
                              final String sign = switch (r.type) {
                                'deposit' => '+',
                                'withdrawal' => '-',
                                _ => '',
                              };
                              return Row(
                                children: <Widget>[
                                  Icon(
                                    r.matched
                                        ? Icons.check_circle_outline
                                        : (r.overdue
                                              ? Icons.warning_amber_rounded
                                              : Icons.schedule),
                                    size: 16,
                                    color: r.matched
                                        ? FtColors.incomeOf(context)
                                        : (r.overdue
                                              ? FtColors.coralOf(context)
                                              : FtColors.warningOf(context)),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      r.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                  if (dateStr.isNotEmpty) ...<Widget>[
                                    const SizedBox(width: 6),
                                    Text(
                                      dateStr,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                  const SizedBox(width: 8),
                                  Text(
                                    '$sign${currency.fmt(r.amount, context: context)}',
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          color: typeColor,
                                          fontFeatures: const <FontFeature>[
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              if (data.bills.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        'Facturas del mes',
                        style: Theme.of(context).textTheme.titleMedium!
                            .copyWith(fontWeight: FontWeight.w700),
                      ),
                      TextButton(
                        onPressed: () {
                          final HomePageState? homeState = context
                              .findAncestorStateOfType<HomePageState>();
                          if (homeState != null) {
                            homeState.openBills();
                          } else {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (BuildContext context) =>
                                    const BillsPage(standalone: true),
                              ),
                            );
                          }
                        },
                        child: const Text('Ver todas'),
                      ),
                    ],
                  ),
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Text(
                              data.billsPendingCount > 0
                                  ? 'Pendiente (${data.billsPendingCount})'
                                  : 'Pagado (${data.billsPaidCount})',
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                            Text(
                              currency.fmt(
                                data.billsPendingCount > 0
                                    ? data.billsPendingTotal
                                    : data.billsPaidTotal,
                                context: context,
                              ),
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: data.billsPendingCount > 0
                                        ? FtColors.warningOf(context)
                                        : FtColors.incomeOf(context),
                                    fontFeatures: const <FontFeature>[
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          ],
                        ),
                        if (data.billsPaidTotal + data.billsPendingTotal >
                            0) ...<Widget>[
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value:
                                  (data.billsPaidTotal /
                                          (data.billsPaidTotal +
                                              data.billsPendingTotal))
                                      .clamp(0.0, 1.0),
                              minHeight: 5,
                              backgroundColor: Theme.of(
                                context,
                              ).colorScheme.surfaceContainerHighest,
                              color: FtColors.incomeOf(context),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        for (int i = 0; i < data.bills.length; i++) ...<Widget>[
                          if (i > 0) const SizedBox(height: 8),
                          Builder(
                            builder: (BuildContext context) {
                              final _BillSummaryItem b = data.bills[i];
                              final DateTime? dt = b.dateIso != null
                                  ? DateTime.tryParse(b.dateIso!)?.toLocal()
                                  : null;
                              final String dateStr = dt != null
                                  ? DateFormat.MMMd(
                                      Localizations.localeOf(
                                        context,
                                      ).toString(),
                                    ).format(dt)
                                  : '';
                              return Row(
                                children: <Widget>[
                                  Icon(
                                    b.paid
                                        ? Icons.check_circle_outline
                                        : Icons.schedule,
                                    size: 16,
                                    color: b.paid
                                        ? FtColors.incomeOf(context)
                                        : FtColors.warningOf(context),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      b.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                  if (dateStr.isNotEmpty) ...<Widget>[
                                    const SizedBox(width: 6),
                                    Text(
                                      dateStr,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                  const SizedBox(width: 8),
                                  Text(
                                    currency.fmt(b.amount, context: context),
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: const <FontFeature>[
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Tarjeta principal con el patrimonio total y el resumen del mes.
class _ForecastChip extends StatelessWidget {
  const _ForecastChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _PatrimonyCard extends StatelessWidget {
  const _PatrimonyCard({
    required this.total,
    required this.income,
    required this.expense,
    this.history = const <double>[],
    this.piggySavedTotal = 0.0,
    this.billsPendingTotal = 0.0,
    this.recurringPendingIncome = 0.0,
    this.recurringPendingExpense = 0.0,
    this.budgetLimitTotal = 0.0,
    this.budgetSpentTotal = 0.0,
  });
  final double total;
  final double income;
  final double expense;
  final List<double> history;
  final double piggySavedTotal;
  final double billsPendingTotal;
  final double recurringPendingIncome;
  final double recurringPendingExpense;
  final double budgetLimitTotal;
  final double budgetSpentTotal;

  @override
  Widget build(BuildContext context) {
    final CurrencyRead currency = context
        .read<FireflyService>()
        .defaultCurrency;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final MonthPulseMetrics pulse = computeMonthPulse(
      total: total,
      income: income,
      expense: expense,
      piggySavedTotal: piggySavedTotal,
      billsPendingTotal: billsPendingTotal,
      recurringPendingIncome: recurringPendingIncome,
      recurringPendingExpense: recurringPendingExpense,
      budgetLimitTotal: budgetLimitTotal,
      budgetSpentTotal: budgetSpentTotal,
    );
    final bool isPositive = history.length >= 2
        ? history.last >= history.first
        : (history.isNotEmpty ? history.last >= 0 : true);
    final Color lineColor = isPositive
        ? FtColors.incomeFor(isDark: isDark)
        : FtColors.coralFor(isDark: isDark);
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FtTheme.radius),
      ),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(FtTheme.radius),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: FtColors.brandGradient,
          ),
        ),
        child: Stack(
          children: <Widget>[
            if (history.length >= 2)
              Positioned.fill(
                child: CustomPaint(
                  painter: _SparklineBackgroundPainter(
                    values: history,
                    lineColor: lineColor,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        "Saldo total",
                        style: Theme.of(
                          context,
                        ).textTheme.bodyMedium!.copyWith(color: Colors.white70),
                      ),
                      Consumer<SettingsProvider>(
                        builder:
                            (
                              BuildContext context,
                              SettingsProvider settings,
                              _,
                            ) {
                              return PopupMenuButton<HomePatrimonyPeriod>(
                                initialValue: settings.homePatrimonyPeriod,
                                tooltip: 'Cambiar periodo del gráfico',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                onSelected: (HomePatrimonyPeriod period) {
                                  settings.setHomePatrimonyPeriod(period);
                                },
                                itemBuilder: (BuildContext context) =>
                                    HomePatrimonyPeriod.values
                                        .map(
                                          (HomePatrimonyPeriod p) =>
                                              PopupMenuItem<
                                                HomePatrimonyPeriod
                                              >(
                                                value: p,
                                                child: Row(
                                                  children: <Widget>[
                                                    if (p ==
                                                        settings
                                                            .homePatrimonyPeriod)
                                                      const Icon(
                                                        Icons.check,
                                                        size: 18,
                                                      )
                                                    else
                                                      const SizedBox(width: 18),
                                                    const SizedBox(width: 8),
                                                    Text(p.label),
                                                  ],
                                                ),
                                              ),
                                        )
                                        .toList(),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Text(
                                        settings.homePatrimonyPeriod.shortLabel,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      const Icon(
                                        Icons.arrow_drop_down,
                                        color: Colors.white70,
                                        size: 16,
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    currency.fmt(total, context: context),
                    style: Theme.of(context).textTheme.headlineLarge!.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                  if (pulse.hasCommittedFunds) ...<Widget>[
                    const SizedBox(height: 4),
                    Row(
                      children: <Widget>[
                        const Icon(
                          Icons.account_balance_wallet_outlined,
                          size: 13,
                          color: Colors.white70,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            'Libre real: ${currency.fmt(pulse.freeAvailable, context: context)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall!
                                .copyWith(
                                  color: Colors.white.withValues(alpha: 0.85),
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: <Widget>[
                      _stat(
                        context,
                        Icons.arrow_upward_rounded,
                        "Ingresos",
                        income,
                        FtColors.income,
                        onTap: () {
                          final DateTime now = DateTime.now();
                          final DateTime start = DateTime(
                            now.year,
                            now.month,
                            1,
                          );
                          final DateTime end = DateTime(
                            now.year,
                            now.month + 1,
                            0,
                            23,
                            59,
                            59,
                          );
                          final HomePageState? home = context
                              .findAncestorStateOfType<HomePageState>();
                          home?.openTransactionsForMonthType(
                            segment: 2, // Depósitos (Ingresos)
                            start: start,
                            end: end,
                          );
                        },
                      ),
                      const SizedBox(width: 12),
                      _stat(
                        context,
                        Icons.arrow_downward_rounded,
                        "Gastos",
                        expense,
                        FtColors.expense,
                        onTap: () {
                          final DateTime now = DateTime.now();
                          final DateTime start = DateTime(
                            now.year,
                            now.month,
                            1,
                          );
                          final DateTime end = DateTime(
                            now.year,
                            now.month + 1,
                            0,
                            23,
                            59,
                            59,
                          );
                          final HomePageState? home = context
                              .findAncestorStateOfType<HomePageState>();
                          home?.openTransactionsForMonthType(
                            segment: 1, // Retiradas (Gastos)
                            start: start,
                            end: end,
                          );
                        },
                      ),
                    ],
                  ),
                  if (income > 0 ||
                      expense > 0 ||
                      pulse.hasMonthForecast) ...<Widget>[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(
                          FtTheme.radiusSmall,
                        ),
                      ),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                pulse.netMonth >= 0
                                    ? Icons.trending_up_rounded
                                    : Icons.trending_down_rounded,
                                size: 15,
                                color: pulse.netMonth >= 0
                                    ? FtColors.incomeLight
                                    : const Color(0xFFFFB4AB),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'Mes: ${pulse.netMonth >= 0 ? '+' : '-'}${currency.fmt(pulse.netMonth.abs(), context: context)}'
                                '${pulse.savingsRatePct != null ? ' (${pulse.savingsRatePct!.round()}%)' : ''}',
                                style: Theme.of(context).textTheme.bodySmall!
                                    .copyWith(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: const <FontFeature>[
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                              ),
                            ],
                          ),
                          if (pulse.hasMonthForecast)
                            Text(
                              'Proy. mes: ${pulse.projectedEndOfMonthNet >= 0 ? '+' : '-'}${currency.fmt(pulse.projectedEndOfMonthNet.abs(), context: context)} · Fin mes ${currency.fmt(pulse.projectedEndOfMonthBalance, context: context)}',
                              style: Theme.of(context).textTheme.bodySmall!
                                  .copyWith(
                                    color: Colors.white.withValues(alpha: 0.88),
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: const <FontFeature>[
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            )
                          else if (expense > 0)
                            Text(
                              'Ritmo ${currency.fmt(pulse.dailySpendAvg, context: context)}/d · Proy. ${currency.fmt(pulse.projectedMonthExpense, context: context)}',
                              style: Theme.of(context).textTheme.bodySmall!
                                  .copyWith(
                                    color: Colors.white.withValues(alpha: 0.85),
                                    fontWeight: FontWeight.w500,
                                    fontFeatures: const <FontFeature>[
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(
    BuildContext context,
    IconData icon,
    String label,
    double amount,
    Color color, {
    VoidCallback? onTap,
  }) {
    final CurrencyRead currency = context
        .read<FireflyService>()
        .defaultCurrency;
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(FtTheme.radiusSmall),
          splashColor: Colors.white.withValues(alpha: 0.15),
          highlightColor: Colors.white.withValues(alpha: 0.08),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(FtTheme.radiusSmall),
            ),
            child: Row(
              children: <Widget>[
                CircleAvatar(
                  radius: 16,
                  backgroundColor: Colors.white,
                  foregroundColor: color,
                  child: Icon(icon, size: 18),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      label,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall!.copyWith(color: Colors.white70),
                    ),
                    Text(
                      currency.fmt(amount, context: context),
                      style: Theme.of(context).textTheme.titleSmall!.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// CustomPainter que dibuja una línea suave y un área sombreada de evolución
/// de fondo en la tarjeta de patrimonio, con la misma estética viva del
/// SplineAreaSeries de Evolución de Saldo.
class _SparklineBackgroundPainter extends CustomPainter {
  const _SparklineBackgroundPainter({required this.values, this.lineColor});

  final List<double> values;
  final Color? lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2 || size.width <= 0 || size.height <= 0) {
      return;
    }

    final Color effectiveLineColor = lineColor ?? FtColors.incomeLight;

    double minY = values.reduce((double a, double b) => a < b ? a : b);
    double maxY = values.reduce((double a, double b) => a > b ? a : b);
    final double diff = maxY - minY;
    final double padding = diff == 0
        ? (minY == 0 ? 10.0 : minY.abs() * 0.1)
        : diff * 0.15;
    minY -= padding;
    maxY += padding;
    final double rangeY = maxY - minY;

    // Queremos que la gráfica ocupe la parte inferior y media de la tarjeta
    // Dejando espacio superior para que no interfiera visualmente con los textos.
    final double topMargin = size.height * 0.22;
    final double bottomMargin = size.height * 0.04;
    final double availableHeight = size.height - topMargin - bottomMargin;

    final List<Offset> points = <Offset>[];
    final double stepX = size.width / (values.length - 1);
    for (int i = 0; i < values.length; i++) {
      final double x = i * stepX;
      final double normalizedY = (values[i] - minY) / rangeY;
      final double y = topMargin + (1.0 - normalizedY) * availableHeight;
      points.add(Offset(x, y));
    }

    final Path linePath = Path();
    linePath.moveTo(points.first.dx, points.first.dy);
    for (int i = 0; i < points.length - 1; i++) {
      final Offset p0 = points[i];
      final Offset p1 = points[i + 1];
      final double midX = (p0.dx + p1.dx) / 2;
      linePath.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
    }

    // Relleno de área debajo de la curva con degradado vertical vivo.
    final Path fillPath = Path.from(linePath);
    fillPath.lineTo(size.width, size.height);
    fillPath.lineTo(0, size.height);
    fillPath.close();

    final Paint fillPaint = Paint()
      ..shader =
          LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              effectiveLineColor.withValues(alpha: 0.25),
              effectiveLineColor.withValues(alpha: 0.0),
            ],
          ).createShader(
            Rect.fromLTWH(0, topMargin, size.width, size.height - topMargin),
          )
      ..style = PaintingStyle.fill;

    canvas.drawPath(fillPath, fillPaint);

    // Trazo de la línea de evolución con el color semántico vibrante.
    final Paint strokePaint = Paint()
      ..color = effectiveLineColor.withValues(alpha: 0.95)
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(linePath, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _SparklineBackgroundPainter oldDelegate) {
    if (lineColor != oldDelegate.lineColor) return true;
    if (identical(values, oldDelegate.values)) {
      return false;
    }
    if (values.length != oldDelegate.values.length) {
      return true;
    }
    for (int i = 0; i < values.length; i++) {
      if (values[i] != oldDelegate.values[i]) {
        return true;
      }
    }
    return false;
  }
}
