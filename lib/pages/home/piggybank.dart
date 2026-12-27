import 'dart:async';
import 'dart:convert';

import 'package:chopper/chopper.dart' show Response;
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/animations.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/l10n/app_localizations.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/offline_cache.dart';
import 'package:vibenance/pages/home/piggybank/addedit.dart';
import 'package:vibenance/pages/home/piggybank/chart.dart';
import 'package:vibenance/pages/navigation.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/widgets/input_number.dart';
import 'package:vibenance/widgets/materialiconbutton.dart';

class AccountStatusData {
  const AccountStatusData({
    required this.account,
    required this.currency,
    required this.accountBalance,
    required this.totalInPiggyBanks,
    required this.availableBalance,
    required this.savePerMonth,
  });

  final AccountRead account;
  final CurrencyRead currency;
  final double accountBalance;
  final double totalInPiggyBanks;
  final double availableBalance;
  final double savePerMonth;
}

class HomePiggybank extends StatefulWidget {
  const HomePiggybank({super.key});

  @override
  State<HomePiggybank> createState() => HomePiggybankState();
}

class HomePiggybankState extends State<HomePiggybank>
    with AutomaticKeepAliveClientMixin {
  final Logger log = Logger('Pages.Home.Piggybank');

  final int _numberOfItemsPerRequest = 100;
  List<PiggyBankRead> _piggies = <PiggyBankRead>[];
  List<AccountStatusData> _accountStatusData = <AccountStatusData>[];

  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _showInactive = false;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _restoreCacheSync();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateNavElements();
      _fetchAll();
    });
  }

  void _restoreCacheSync() {
    final dynamic cached = OfflineCache.instance.getJsonSync(
      'piggy_banks_data',
    );
    if (cached is List<dynamic>) {
      try {
        _piggies = cached
            .whereType<Map<String, dynamic>>()
            .map(PiggyBankRead.fromJson)
            .toList();
        if (_piggies.isNotEmpty) {
          _isLoading = false;
        }
      } catch (_) {}
    }
  }

  void _updateNavElements() {
    if (!mounted) return;
    try {
      final NavPageElements nav = context.read<NavPageElements>();
      nav.appBarTitle = Text(S.of(context).homeTabLabelPiggybanks);
      nav.appBarBottom = null;
      nav.appBarActions = <Widget>[
        IconButton(
          icon: Icon(
            _showInactive
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
          ),
          tooltip: _showInactive ? 'Ocultar inactivas' : 'Mostrar inactivas',
          onPressed: () {
            setState(() => _showInactive = !_showInactive);
            _updateNavElements();
          },
        ),
        IconButton(
          icon: const Icon(Icons.account_balance_wallet_outlined),
          tooltip: S.of(context).homePiggyAvailableAmounts,
          onPressed: showAvailableAmountsSheet,
        ),
      ];
      nav.fab = FloatingActionButton(
        heroTag: 'piggy_add_fab',
        tooltip: 'Nueva hucha',
        onPressed: _openCreateDialog,
        child: const Icon(Icons.add),
      );
    } catch (_) {
      // Si se monta fuera de NavPage (ej. ruta independiente), ignorar.
    }
  }

  Future<void> _fetchAll({bool isRefresh = false}) async {
    if (_isRefreshing) return;
    if (mounted) {
      setState(() {
        if (isRefresh || _piggies.isNotEmpty) {
          _isRefreshing = true;
        } else {
          _isLoading = true;
        }
        _error = null;
      });
    }

    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final CurrencyRead defaultCurrency = context
          .read<FireflyService>()
          .defaultCurrency;

      final List<PiggyBankRead> allPiggies = <PiggyBankRead>[];
      int page = 1;
      int totalPages = 1;
      do {
        final Response<PiggyBankArray> resp = await api.v1PiggyBanksGet(
          page: page,
          limit: _numberOfItemsPerRequest,
        );
        apiThrowErrorIfEmpty(resp, mounted ? context : null);
        allPiggies.addAll(resp.body!.data);
        totalPages = resp.body!.meta.pagination?.totalPages ?? 1;
        page++;
      } while (page <= totalPages);

      allPiggies.sortByCompare(
        (PiggyBankRead element) => element.attributes.objectGroupOrder,
        (int? a, int? b) => (a ?? 0).compareTo(b ?? 0),
      );

      unawaited(
        OfflineCache.instance.saveJson(
          'piggy_banks_data',
          allPiggies.map((PiggyBankRead p) => p.toJson()).toList(),
        ),
      );

      if (mounted) {
        setState(() {
          _piggies = allPiggies;
          _isLoading = false;
        });
      }

      // Calcular importes reservados por cuenta de activo con TODAS las huchas activas.
      final Map<String, double> accountIdToPiggyTotal = <String, double>{};
      final Map<String, double> accountIdToSavePerMonth = <String, double>{};
      for (final PiggyBankRead piggy in allPiggies) {
        if (!(piggy.attributes.active ?? false)) continue;
        final List<PiggyBankAccountRead>? accs = piggy.attributes.accounts;
        if (accs == null || accs.isEmpty) continue;
        final double monthly =
            double.tryParse(piggy.attributes.savePerMonth ?? '') ?? 0;
        for (final PiggyBankAccountRead acc in accs) {
          final String accId = acc.accountId ?? '';
          if (accId.isEmpty) continue;
          final double amt = double.tryParse(acc.currentAmount ?? '') ?? 0;
          accountIdToPiggyTotal.update(
            accId,
            (double prev) => prev + amt,
            ifAbsent: () => amt,
          );
        }
        if (monthly > 0) {
          final String primaryAccId = accs.first.accountId ?? '';
          if (primaryAccId.isNotEmpty) {
            accountIdToSavePerMonth.update(
              primaryAccId,
              (double prev) => prev + monthly,
              ifAbsent: () => monthly,
            );
          }
        }
      }

      if (accountIdToPiggyTotal.isEmpty) {
        if (mounted) {
          setState(() {
            _accountStatusData = <AccountStatusData>[];
            _isRefreshing = false;
          });
        }
        return;
      }

      final List<AccountStatusData> statusData = <AccountStatusData>[];
      for (final MapEntry<String, double> entry
          in accountIdToPiggyTotal.entries) {
        final String accountId = entry.key;
        final Response<AccountSingle> respAcc = await api.v1AccountsIdGet(
          id: accountId,
        );
        if (!respAcc.isSuccessful || respAcc.body == null) continue;

        final AccountRead account = respAcc.body!.data;
        final double accountBalance =
            double.tryParse(account.attributes.currentBalance ?? '') ?? 0;
        final double totalInPiggyBanks = entry.value;
        final double availableBalance = accountBalance - totalInPiggyBanks;
        final double savePerMonth = accountIdToSavePerMonth[accountId] ?? 0;

        CurrencyRead currency = CurrencyRead(
          id: account.attributes.currencyId ?? '0',
          type: 'currencies',
          attributes: CurrencyProperties(
            code: account.attributes.currencyCode ?? '',
            name: '',
            symbol: account.attributes.currencySymbol ?? '',
            decimalPlaces: account.attributes.currencyDecimalPlaces,
          ),
        );
        if (currency.id == '0') {
          currency = defaultCurrency;
        }

        statusData.add(
          AccountStatusData(
            account: account,
            currency: currency,
            accountBalance: accountBalance,
            totalInPiggyBanks: totalInPiggyBanks,
            availableBalance: availableBalance,
            savePerMonth: savePerMonth,
          ),
        );
      }

      if (mounted) {
        setState(() {
          _accountStatusData = statusData;
          _isRefreshing = false;
        });
      }
    } catch (e, stackTrace) {
      log.severe('_fetchAll()', e, stackTrace);
      if (mounted) {
        setState(() {
          _error = _piggies.isEmpty ? e.toString() : null;
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    }
  }

  Future<void> _openCreateDialog() async {
    final PiggyBankRead? created = await showDialog<PiggyBankRead>(
      context: context,
      builder: (BuildContext context) => const PiggyAddEditDialog(),
    );
    if (created != null && mounted) {
      await _fetchAll(isRefresh: true);
    }
  }

  Future<void> _openEditDialog(PiggyBankRead piggy) async {
    final PiggyBankRead? updated = await showDialog<PiggyBankRead>(
      context: context,
      builder: (BuildContext context) => PiggyAddEditDialog(piggy: piggy),
    );
    if (updated != null && mounted) {
      await _fetchAll(isRefresh: true);
    }
  }

  Future<void> _confirmAndDelete(PiggyBankRead piggy) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        icon: const Icon(Icons.delete_outline),
        title: const Text('Eliminar hucha'),
        content: Text(
          '¿Seguro que quieres eliminar "${piggy.attributes.name}"? '
          'Esta acción no afecta al saldo de tus cuentas reales.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final Response<dynamic> resp = await api.v1PiggyBanksIdDelete(
        id: piggy.id,
      );
      if (resp.isSuccessful) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Hucha "${piggy.attributes.name}" eliminada'),
            ),
          );
          await _fetchAll(isRefresh: true);
        }
      } else if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(S.of(context).errorUnknown)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al eliminar: $e')));
      }
    }
  }

  Future<void> _openAdjustDialog(PiggyBankRead piggy) async {
    final PiggyBankSingle? updated = await showDialog<PiggyBankSingle>(
      context: context,
      builder: (BuildContext context) => PiggyAdjustBalance(piggy: piggy),
    );
    if (updated != null && mounted) {
      await _fetchAll(isRefresh: true);
    }
  }

  Future<void> _openDetails(PiggyBankRead piggy) async {
    final bool? changed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => PiggyDetails(piggy: piggy),
    );
    if ((changed ?? false) && mounted) {
      await _fetchAll(isRefresh: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_isLoading && _piggies.isEmpty) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }

    if (_error != null && _piggies.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                Icons.error_outline_rounded,
                size: 52,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 16),
              Text(
                'No se pudieron cargar las huchas',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.tonalIcon(
                onPressed: () => _fetchAll(),
                icon: const Icon(Icons.refresh),
                label: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }

    final List<PiggyBankRead> visible = _showInactive
        ? _piggies
        : _piggies
              .where((PiggyBankRead p) => p.attributes.active ?? false)
              .toList();

    final CurrencyRead defaultCurrency = context
        .read<FireflyService>()
        .defaultCurrency;

    // Totales globales sobre huchas activas
    double totalSaved = 0;
    double totalTarget = 0;
    int activeCount = 0;
    for (final PiggyBankRead p in _piggies) {
      if (!(p.attributes.active ?? false)) continue;
      activeCount++;
      totalSaved += double.tryParse(p.attributes.currentAmount ?? '') ?? 0;
      totalTarget += double.tryParse(p.attributes.targetAmount ?? '') ?? 0;
    }

    final Widget content = visible.isEmpty
        ? _buildEmptyState(context)
        : RefreshIndicator.adaptive(
            onRefresh: () => _fetchAll(isRefresh: true),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              children: <Widget>[
                _buildSummaryCard(
                  context,
                  currency: defaultCurrency,
                  totalSaved: totalSaved,
                  totalTarget: totalTarget,
                  activeCount: activeCount,
                ),
                const SizedBox(height: 16),
                ..._buildGroupedList(context, visible),
              ],
            ),
          );

    if (_isRefreshing) {
      return Column(
        children: <Widget>[
          LinearProgressIndicator(
            minHeight: 2.5,
            backgroundColor: Theme.of(
              context,
            ).colorScheme.surfaceContainerHighest,
            color: Theme.of(context).colorScheme.primary,
          ),
          Expanded(child: content),
        ],
      );
    }

    return content;
  }

  Widget _buildSummaryCard(
    BuildContext context, {
    required CurrencyRead currency,
    required double totalSaved,
    required double totalTarget,
    required int activeCount,
  }) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final double ratio = totalTarget > 0
        ? (totalSaved / totalTarget).clamp(0.0, 1.0)
        : 0.0;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: FtColors.primaryOf(context).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.savings_outlined,
                    color: FtColors.primaryOf(context),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Total en huchas',
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                      Text(
                        currency.fmt(totalSaved, context: context),
                        style: Theme.of(context).textTheme.headlineSmall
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
                ),
                FilledButton.tonalIcon(
                  onPressed: showAvailableAmountsSheet,
                  icon: const Icon(
                    Icons.account_balance_wallet_outlined,
                    size: 16,
                  ),
                  label: const Text('Disponible'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                ),
              ],
            ),
            if (totalTarget > 0) ...<Widget>[
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 8,
                  backgroundColor: cs.surfaceContainerHighest,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    '$activeCount ${activeCount == 1 ? 'hucha activa' : 'huchas activas'}',
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  Text(
                    '${(ratio * 100).toStringAsFixed(0)}% de ${currency.fmt(totalTarget, context: context)}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildGroupedList(
    BuildContext context,
    List<PiggyBankRead> items,
  ) {
    final List<Widget> widgets = <Widget>[];
    int lastGroupId = -1;

    for (final PiggyBankRead piggy in items) {
      final int groupId =
          int.tryParse(piggy.attributes.objectGroupId ?? '') ?? 0;
      if (groupId != lastGroupId &&
          groupId != 0 &&
          (piggy.attributes.objectGroupTitle ?? '').isNotEmpty) {
        lastGroupId = groupId;
        widgets.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
            child: Text(
              piggy.attributes.objectGroupTitle!,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        );
      }
      widgets.add(_buildPiggyCard(context, piggy));
    }

    return widgets;
  }

  Widget _buildPiggyCard(BuildContext context, PiggyBankRead piggy) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool isActive = piggy.attributes.active ?? false;
    final double currentAmount =
        double.tryParse(piggy.attributes.currentAmount ?? '') ?? 0;
    final double targetAmount =
        double.tryParse(piggy.attributes.targetAmount ?? '') ?? 0;
    final double savePerMonth =
        double.tryParse(piggy.attributes.savePerMonth ?? '') ?? 0;
    final int? pct = piggy.attributes.percentage;
    final double progress = pct != null
        ? (pct / 100).clamp(0.0, 1.0)
        : (targetAmount > 0
              ? (currentAmount / targetAmount).clamp(0.0, 1.0)
              : 0);

    final CurrencyRead currency = CurrencyRead(
      id: piggy.attributes.currencyId ?? '0',
      type: 'currencies',
      attributes: CurrencyProperties(
        code: piggy.attributes.currencyCode ?? '',
        name: '',
        symbol: piggy.attributes.currencySymbol ?? '',
        decimalPlaces: piggy.attributes.currencyDecimalPlaces,
      ),
    );

    String subtitle = '';
    if (piggy.attributes.accounts?.isNotEmpty ?? false) {
      if (piggy.attributes.accounts!.length == 1 &&
          (piggy.attributes.accounts!.first.name?.isNotEmpty ?? false)) {
        subtitle = piggy.attributes.accounts!.first.name!;
      } else if (piggy.attributes.accounts!.length > 1) {
        subtitle = piggy.attributes.accounts!
            .map((PiggyBankAccountRead e) => e.name ?? '')
            .where((String s) => s.isNotEmpty)
            .join(', ');
      }
    }

    final bool isCompleted = targetAmount > 0 && currentAmount >= targetAmount;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: cs.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _openDetails(piggy),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      height: 44,
                      width: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          stops: <double>[0, progress, progress],
                          colors: <Color>[
                            isCompleted
                                ? FtColors.incomeOf(
                                    context,
                                  ).withValues(alpha: 0.25)
                                : cs.primaryContainer,
                            isCompleted
                                ? FtColors.incomeOf(
                                    context,
                                  ).withValues(alpha: 0.25)
                                : cs.primaryContainer,
                            cs.surfaceContainerHighest,
                          ],
                        ),
                      ),
                      child: Icon(
                        isCompleted
                            ? Icons.check_circle_outline
                            : Icons.savings_outlined,
                        color: isCompleted
                            ? FtColors.incomeOf(context)
                            : cs.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Flexible(
                                child: Text(
                                  piggy.attributes.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodyLarge
                                      ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: !isActive
                                            ? Theme.of(context).disabledColor
                                            : null,
                                      ),
                                ),
                              ),
                              if (!isActive) ...<Widget>[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: FtColors.warningOf(
                                      context,
                                    ).withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'Inactiva',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: FtColors.warningOf(context),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (subtitle.isNotEmpty)
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Text(
                          currency.fmt(currentAmount, context: context),
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                color: currentAmount < 0
                                    ? FtColors.coralOf(context)
                                    : FtColors.incomeOf(context),
                                fontWeight: FontWeight.w800,
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                        if (targetAmount > 0)
                          Text(
                            'de ${currency.fmt(targetAmount, context: context)}',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                      ],
                    ),
                    PopupMenuButton<String>(
                      icon: Icon(Icons.more_vert, size: 20, color: cs.outline),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      onSelected: (String action) {
                        if (action == 'adjust') {
                          _openAdjustDialog(piggy);
                        } else if (action == 'edit') {
                          _openEditDialog(piggy);
                        } else if (action == 'delete') {
                          _confirmAndDelete(piggy);
                        }
                      },
                      itemBuilder: (BuildContext ctx) =>
                          const <PopupMenuEntry<String>>[
                            PopupMenuItem<String>(
                              value: 'adjust',
                              child: Row(
                                children: <Widget>[
                                  Icon(Icons.price_change_outlined, size: 20),
                                  SizedBox(width: 12),
                                  Text('Añadir / retirar'),
                                ],
                              ),
                            ),
                            PopupMenuItem<String>(
                              value: 'edit',
                              child: Row(
                                children: <Widget>[
                                  Icon(Icons.edit_outlined, size: 20),
                                  SizedBox(width: 12),
                                  Text('Editar'),
                                ],
                              ),
                            ),
                            PopupMenuItem<String>(
                              value: 'delete',
                              child: Row(
                                children: <Widget>[
                                  Icon(Icons.delete_outline, size: 20),
                                  SizedBox(width: 12),
                                  Text('Eliminar'),
                                ],
                              ),
                            ),
                          ],
                    ),
                  ],
                ),
                if (targetAmount > 0) ...<Widget>[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 6,
                      backgroundColor: cs.surfaceContainerHighest,
                      color: isCompleted
                          ? FtColors.incomeOf(context)
                          : FtColors.primaryOf(context),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        '${(progress * 100).toStringAsFixed(0)}% completado',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (savePerMonth > 0 && !isCompleted)
                        Text(
                          S
                              .of(context)
                              .homePiggySavePerMonth(
                                currency.fmt(savePerMonth, context: context),
                              ),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(
              Icons.savings_outlined,
              size: 96,
              color: cs.primary.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 16),
            Text(
              _showInactive
                  ? S.of(context).homePiggyNoAccounts
                  : 'No hay huchas activas',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Crea una hucha para reservar parte de tu saldo hacia un objetivo de ahorro.',
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _openCreateDialog,
              icon: const Icon(Icons.add),
              label: const Text('Crear primera hucha'),
            ),
          ],
        ),
      ),
    );
  }

  void showAvailableAmountsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (BuildContext context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.55,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ListTile(
                title: Text(
                  S.of(context).homePiggyAvailableAmounts,
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
                subtitle: const Text(
                  'Saldo real descontando el dinero reservado en huchas activas',
                ),
              ),
              const Divider(indent: 16, endIndent: 16),
              if (_accountStatusData.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    S.of(context).homePiggyNoAccounts,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _accountStatusData.length,
                    itemBuilder: (BuildContext _, int i) =>
                        _accountStatusRow(context, _accountStatusData[i]),
                  ),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _accountStatusRow(BuildContext context, AccountStatusData statusData) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  statusData.account.attributes.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  S
                      .of(context)
                      .homePiggyTotal(
                        statusData.currency.fmt(
                          statusData.accountBalance,
                          context: context,
                        ),
                      ),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text(
                  statusData.currency.fmt(
                    statusData.availableBalance,
                    context: context,
                  ),
                  textAlign: TextAlign.end,
                  style: Theme.of(context).textTheme.titleMedium!.copyWith(
                    color: statusData.availableBalance < 0
                        ? FtColors.coralOf(context)
                        : FtColors.incomeOf(context),
                    fontWeight: FontWeight.bold,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                Text(
                  S
                      .of(context)
                      .homePiggyInPiggyBanks(
                        statusData.currency.fmt(
                          statusData.totalInPiggyBanks,
                          context: context,
                        ),
                      ),
                  textAlign: TextAlign.end,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                if (statusData.savePerMonth != 0)
                  Text(
                    S
                        .of(context)
                        .homePiggySavePerMonth(
                          statusData.currency.fmt(
                            statusData.savePerMonth,
                            context: context,
                          ),
                        ),
                    textAlign: TextAlign.end,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PiggyDetails extends StatefulWidget {
  const PiggyDetails({super.key, required this.piggy});

  final PiggyBankRead piggy;

  @override
  State<PiggyDetails> createState() => _PiggyDetailsState();
}

class _PiggyDetailsState extends State<PiggyDetails> {
  final Logger log = Logger('Pages.Home.Piggybank.Details');

  late PiggyBankRead currentPiggy;
  late Future<List<PiggyBankEventRead>> _eventsFuture;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    currentPiggy = widget.piggy;
    _eventsFuture = _fetchEvents();
  }

  Future<List<PiggyBankEventRead>> _fetchEvents() async {
    final FireflyIii api = context.read<FireflyService>().api;
    final Response<PiggyBankEventArray> response = await api
        .v1PiggyBanksIdEventsGet(id: currentPiggy.id);
    apiThrowErrorIfEmpty(response, mounted ? context : null);

    return response.body!.data.sortedBy<DateTime>(
      (PiggyBankEventRead e) =>
          e.attributes.createdAt ?? e.attributes.updatedAt ?? DateTime.now(),
    );
  }

  Future<void> _edit() async {
    final PiggyBankRead? updated = await showDialog<PiggyBankRead>(
      context: context,
      builder: (BuildContext ctx) => PiggyAddEditDialog(piggy: currentPiggy),
    );
    if (updated != null && mounted) {
      setState(() {
        currentPiggy = updated;
        _changed = true;
        _eventsFuture = _fetchEvents();
      });
    }
  }

  Future<void> _delete() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        icon: const Icon(Icons.delete_outline),
        title: const Text('Eliminar hucha'),
        content: Text(
          '¿Seguro que quieres eliminar "${currentPiggy.attributes.name}"?',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final FireflyIii api = context.read<FireflyService>().api;
    final Response<dynamic> resp = await api.v1PiggyBanksIdDelete(
      id: currentPiggy.id,
    );
    if (resp.isSuccessful && mounted) {
      Navigator.of(context).pop(true);
    } else if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(S.of(context).errorUnknown)));
    }
  }

  Future<void> _adjust() async {
    final PiggyBankSingle? newPiggy = await showDialog<PiggyBankSingle>(
      context: context,
      builder: (BuildContext ctx) => PiggyAdjustBalance(piggy: currentPiggy),
    );
    if (newPiggy == null || !mounted) return;
    setState(() {
      currentPiggy = newPiggy.data;
      _changed = true;
      _eventsFuture = _fetchEvents();
    });
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final double currentAmount =
        double.tryParse(currentPiggy.attributes.currentAmount ?? '') ?? 0;
    final double targetAmount =
        double.tryParse(currentPiggy.attributes.targetAmount ?? '') ?? 0;
    final double leftAmount =
        double.tryParse(currentPiggy.attributes.leftToSave ?? '') ?? 0;
    final DateTime? startDate = currentPiggy.attributes.startDate?.toLocal();
    final DateTime? targetDate = currentPiggy.attributes.targetDate?.toLocal();
    final double savePerMonth =
        double.tryParse(currentPiggy.attributes.savePerMonth ?? '') ?? 0;
    final String notes = (currentPiggy.attributes.notes ?? '').trim();
    final CurrencyRead currency = CurrencyRead(
      id: currentPiggy.attributes.currencyId ?? '0',
      type: 'currencies',
      attributes: CurrencyProperties(
        code: currentPiggy.attributes.currencyCode ?? '',
        name: '',
        symbol: currentPiggy.attributes.currencySymbol ?? '',
        decimalPlaces: currentPiggy.attributes.currencyDecimalPlaces,
      ),
    );
    final bool hasMultipleAccounts =
        (currentPiggy.attributes.accounts?.length ?? 1) > 1;
    final DateFormat dateFmt = DateFormat.yMMMd(
      Localizations.localeOf(context).toString(),
    );

    final StringBuffer infoText = StringBuffer();
    if (targetAmount != 0) {
      infoText.writeln(
        S
            .of(context)
            .homePiggyTarget(currency.fmt(targetAmount, context: context)),
      );
    }
    if (!hasMultipleAccounts) {
      infoText.writeln(
        S
            .of(context)
            .homePiggySaved(currency.fmt(currentAmount, context: context)),
      );
    } else {
      infoText.writeln(S.of(context).homePiggySavedMultiple);
      for (final PiggyBankAccountRead e in currentPiggy.attributes.accounts!) {
        infoText.writeln(
          '• ${e.name}: ${currency.fmt(double.tryParse(e.currentAmount ?? '') ?? 0, context: context)}',
        );
      }
    }
    if (leftAmount > 0) {
      infoText.writeln(
        S
            .of(context)
            .homePiggyRemaining(currency.fmt(leftAmount, context: context)),
      );
    }
    if (startDate != null) {
      infoText.writeln(S.of(context).homePiggyDateStart(startDate));
    }
    if (targetDate != null) {
      infoText.writeln(S.of(context).homePiggyDateTarget(targetDate));
    }
    if (savePerMonth > 0) {
      infoText.writeln(
        S
            .of(context)
            .homePiggySavePerMonth(
              currency.fmt(savePerMonth, context: context),
            ),
      );
    }
    if (notes.isNotEmpty) {
      infoText.writeln();
      infoText.writeln('Notas: $notes');
    }

    return SimpleDialog(
      title: Row(
        children: <Widget>[
          Expanded(child: Text(currentPiggy.attributes.name)),
          IconButton(
            tooltip: 'Editar',
            icon: const Icon(Icons.edit_outlined, size: 20),
            onPressed: _edit,
          ),
          IconButton(
            tooltip: 'Eliminar',
            icon: Icon(Icons.delete_outline, size: 20, color: cs.error),
            onPressed: _delete,
          ),
        ],
      ),
      clipBehavior: Clip.hardEdge,
      children: <Widget>[
        currentPiggy.attributes.percentage != null
            ? LinearProgressIndicator(
                value: (currentPiggy.attributes.percentage! / 100).clamp(
                  0.0,
                  1.0,
                ),
              )
            : const Divider(height: 0),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
          child: Text(infoText.toString().trim()),
        ),
        AnimatedHeight(
          child: FutureBuilder<List<PiggyBankEventRead>>(
            future: _eventsFuture,
            builder:
                (
                  BuildContext context,
                  AsyncSnapshot<List<PiggyBankEventRead>> snapshot,
                ) {
                  if (snapshot.connectionState == ConnectionState.done &&
                      snapshot.hasData) {
                    final List<PiggyBankEventRead> events = snapshot.data!;
                    if (events.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
                        child: Text(
                          'Sin movimientos todavía en esta hucha.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      );
                    }

                    final List<PiggyBankEventRead> reversed = events.reversed
                        .take(15)
                        .toList();

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: SizedBox(
                            height: 220,
                            width: MediaQuery.of(context).size.width,
                            child: PiggyChart(currentPiggy, events),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Text(
                            'Historial reciente',
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: cs.onSurfaceVariant,
                                ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        ...reversed.map((PiggyBankEventRead ev) {
                          final double amt =
                              double.tryParse(ev.attributes.amount ?? '') ?? 0;
                          final DateTime? dt =
                              ev.attributes.createdAt?.toLocal() ??
                              ev.attributes.updatedAt?.toLocal();
                          final bool linkedTx =
                              (ev.attributes.transactionGroupId ?? '')
                                  .isNotEmpty;
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 24,
                            ),
                            leading: Icon(
                              amt >= 0
                                  ? Icons.arrow_upward_rounded
                                  : Icons.arrow_downward_rounded,
                              size: 18,
                              color: amt >= 0
                                  ? FtColors.incomeOf(context)
                                  : FtColors.coralOf(context),
                            ),
                            title: Text(
                              dt != null ? dateFmt.format(dt) : '—',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            subtitle: linkedTx
                                ? Text(
                                    'Vinculado a movimiento',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(color: cs.outline),
                                  )
                                : null,
                            trailing: Text(
                              '${amt >= 0 ? '+' : ''}${currency.fmt(amt, context: context)}',
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: amt >= 0
                                        ? FtColors.incomeOf(context)
                                        : FtColors.coralOf(context),
                                    fontFeatures: const <FontFeature>[
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          );
                        }),
                      ],
                    );
                  } else if (snapshot.hasError) {
                    log.severe(
                      'error fetching piggy events',
                      snapshot.error,
                      snapshot.stackTrace,
                    );
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
                      child: Text(
                        'No se pudo cargar el historial.',
                        style: TextStyle(color: cs.error, fontSize: 12),
                      ),
                    );
                  } else {
                    return const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(
                        child: CircularProgressIndicator.adaptive(),
                      ),
                    );
                  }
                },
          ),
        ),
        const SizedBox(height: 8),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: 12,
          overflowSpacing: 12,
          children: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(_changed),
              child: Text(MaterialLocalizations.of(context).closeButtonLabel),
            ),
            FilledButton.icon(
              onPressed: _adjust,
              icon: const Icon(Icons.price_change_outlined, size: 18),
              label: const Text('Ajustar'),
            ),
            const SizedBox(width: 12),
          ],
        ),
      ],
    );
  }
}

class PiggyAdjustBalance extends StatefulWidget {
  const PiggyAdjustBalance({super.key, required this.piggy});

  final PiggyBankRead piggy;

  @override
  State<PiggyAdjustBalance> createState() => _PiggyAdjustBalanceState();
}

class _PiggyAdjustBalanceState extends State<PiggyAdjustBalance> {
  final Logger log = Logger('Pages.Home.Piggybank.AdjustBalance');

  final TextEditingController _amountTextController = TextEditingController();
  TransactionTypeProperty _transactionType = TransactionTypeProperty.deposit;

  late double currentAmount;
  late CurrencyRead currency;
  late bool hasMultipleAccounts;
  late List<DropdownMenuEntry<String>> allAccountNames;
  String? selectedAccount;

  @override
  void initState() {
    super.initState();

    currentAmount =
        double.tryParse(widget.piggy.attributes.currentAmount ?? '') ?? 0;
    hasMultipleAccounts = (widget.piggy.attributes.accounts?.length ?? 1) > 1;
    currency = CurrencyRead(
      id: widget.piggy.attributes.currencyId ?? '0',
      type: 'currencies',
      attributes: CurrencyProperties(
        code: widget.piggy.attributes.currencyCode ?? '',
        name: '',
        symbol: widget.piggy.attributes.currencySymbol ?? '',
        decimalPlaces: widget.piggy.attributes.currencyDecimalPlaces,
      ),
    );
    allAccountNames = widget.piggy.attributes.accounts!
        .map(
          (PiggyBankAccountRead e) =>
              DropdownMenuEntry<String>(value: e.accountId!, label: e.name!),
        )
        .toList(growable: false);
    if (allAccountNames.isNotEmpty) {
      selectedAccount = allAccountNames.first.value;
    }
  }

  @override
  void dispose() {
    _amountTextController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SimpleDialog(
      title: Text(S.of(context).homePiggyAdjustDialogTitle),
      clipBehavior: Clip.hardEdge,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (!hasMultipleAccounts)
                Text(
                  S
                      .of(context)
                      .homePiggySaved(
                        currency.fmt(currentAmount, context: context),
                      ),
                ),
              if (hasMultipleAccounts) ...<Widget>[
                Text(S.of(context).homePiggySavedMultiple),
                ...widget.piggy.attributes.accounts!.map(
                  (PiggyBankAccountRead e) => Text(
                    '• ${e.name}: ${currency.fmt(double.tryParse(e.currentAmount ?? '') ?? 0, context: context)}',
                  ),
                ),
              ],
              const SizedBox(height: 16),
              if (hasMultipleAccounts) ...<Widget>[
                DropdownMenu<String>(
                  initialSelection: selectedAccount,
                  dropdownMenuEntries: allAccountNames,
                  label: Text(S.of(context).generalAccount),
                  leadingIcon: const Icon(Icons.account_balance_outlined),
                  onSelected: (String? e) => selectedAccount = e,
                  width: MediaQuery.of(context).size.width - 128 - 24,
                ),
                const SizedBox(height: 16),
              ],
              Row(
                children: <Widget>[
                  MaterialIconButton(
                    icon: _transactionType.icon,
                    foregroundColor: Colors.white,
                    backgroundColor: _transactionType.color,
                    onPressed: () {
                      setState(() {
                        if (_transactionType ==
                            TransactionTypeProperty.deposit) {
                          _transactionType = TransactionTypeProperty.withdrawal;
                        } else {
                          _transactionType = TransactionTypeProperty.deposit;
                        }
                      });
                    },
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: NumberInput(
                      controller: _amountTextController,
                      hintText: '0.00',
                      decimals: currency.attributes.decimalPlaces ?? 2,
                      prefixText: '${currency.attributes.code} ',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: 12,
          overflowSpacing: 12,
          children: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(MaterialLocalizations.of(context).closeButtonLabel),
            ),
            FilledButton(
              onPressed: () async {
                final FireflyIii api = context.read<FireflyService>().api;
                final NavigatorState nav = Navigator.of(context);

                FocusScope.of(context).unfocus();
                double amount = NumberInput.evaluateAndUpdate(
                  _amountTextController,
                  decimals: currency.attributes.decimalPlaces ?? 2,
                );
                if (amount == 0) {
                  nav.pop();
                  return;
                }
                if (_transactionType == TransactionTypeProperty.withdrawal) {
                  amount *= -1;
                }
                final List<PiggyBankAccountUpdate> accounts =
                    <PiggyBankAccountUpdate>[];
                if (!hasMultipleAccounts) {
                  final double totalAmount = currentAmount + amount;
                  accounts.add(
                    PiggyBankAccountUpdate(
                      accountId:
                          widget.piggy.attributes.accounts!.first.accountId,
                      currentAmount: totalAmount.toString(),
                    ),
                  );
                } else {
                  for (final PiggyBankAccountRead e
                      in widget.piggy.attributes.accounts!) {
                    accounts.add(
                      PiggyBankAccountUpdate(
                        accountId: e.accountId,
                        currentAmount: selectedAccount == e.accountId
                            ? ((double.tryParse(e.currentAmount ?? '') ?? 0) +
                                      amount)
                                  .toString()
                            : e.currentAmount,
                      ),
                    );
                  }
                }

                final Response<PiggyBankSingle> resp = await api
                    .v1PiggyBanksIdPut(
                      id: widget.piggy.id,
                      body: PiggyBankUpdate(accounts: accounts),
                    );
                if (!resp.isSuccessful || resp.body == null) {
                  late String error;
                  try {
                    final ValidationErrorResponse valError =
                        ValidationErrorResponse.fromJson(
                          json.decode(resp.error.toString())
                              as Map<String, dynamic>,
                        );
                    error = context.mounted
                        ? (valError.message ?? S.of(context).errorUnknown)
                        : '[nocontext] Unknown error';
                  } catch (_) {
                    error = context.mounted
                        ? S.of(context).errorUnknown
                        : '[nocontext] Unknown error.';
                  }

                  if (context.mounted) {
                    await showDialog<void>(
                      context: context,
                      builder: (BuildContext context) => AlertDialog(
                        icon: const Icon(Icons.error),
                        title: Text(S.of(context).generalError),
                        clipBehavior: Clip.hardEdge,
                        actions: <Widget>[
                          FilledButton(
                            child: Text(S.of(context).generalDismiss),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                        content: Text(error),
                      ),
                    );
                  }
                  return;
                }
                nav.pop(resp.body);
              },
              child: Text(MaterialLocalizations.of(context).saveButtonLabel),
            ),
            const SizedBox(width: 12),
          ],
        ),
      ],
    );
  }
}
