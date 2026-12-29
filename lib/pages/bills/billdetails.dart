import 'dart:convert';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:infinite_scroll_pagination/infinite_scroll_pagination.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/l10n/app_localizations.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/bills/addedit.dart';
import 'package:vibenance/pages/bills/bill_helpers.dart';
import 'package:vibenance/pages/bills/billchart.dart';
import 'package:vibenance/pages/transaction_consult.dart';
import 'package:vibenance/settings.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/timezonehandler.dart';
import 'package:vibenance/widgets/listview_pagedchildbuilder.dart';

class BillDetails extends StatefulWidget {
  const BillDetails({super.key, required this.bill});

  final BillRead bill;

  @override
  State<BillDetails> createState() => _BillDetailsState();
}

class _BillDetailsState extends State<BillDetails> {
  final Logger log = Logger('Pages.Bills.Details');
  final GlobalKey<BillChartState> _billChartKey = GlobalKey<BillChartState>();

  late BillRead _bill;
  late CurrencyRead _currency;
  late TimeZoneHandler _tzHandler;

  PagingState<int, TransactionRead> _pagingState =
      PagingState<int, TransactionRead>();
  int _pagingGeneration = 0;

  List<RuleRead> _rules = <RuleRead>[];
  bool _loadingRules = true;
  bool _busyAction = false;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _bill = widget.bill;
    final FireflyService service = context.read<FireflyService>();
    _tzHandler = service.tzHandler;
    _currency = currencyForBill(_bill, service.defaultCurrency);
    _fetchRules();
  }

  Future<void> _reloadBill() async {
    try {
      final FireflyService service = context.read<FireflyService>();
      final DateTime now = DateTime.now();
      final DateTime start = DateTime(now.year, now.month, 1);
      final DateTime end = DateTime(now.year, now.month + 1, 0);
      final DateFormat fmt = DateFormat('yyyy-MM-dd', 'en_US');
      final Response<BillSingle> resp = await service.api.v1BillsIdGet(
        id: _bill.id,
        start: fmt.format(start),
        end: fmt.format(end),
      );
      if (resp.isSuccessful && resp.body != null && mounted) {
        setState(() {
          _bill = resp.body!.data;
          _currency = currencyForBill(_bill, service.defaultCurrency);
        });
      }
    } catch (e, stackTrace) {
      log.warning('Error reloading bill ${_bill.id}', e, stackTrace);
    }
  }

  Future<void> _fetchRules() async {
    if (mounted) {
      setState(() => _loadingRules = true);
    }
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final Response<RuleArray> resp = await api.v1BillsIdRulesGet(
        id: _bill.id,
      );
      if (resp.isSuccessful && resp.body != null && mounted) {
        setState(() {
          _rules = resp.body!.data;
          _loadingRules = false;
        });
        return;
      }
    } catch (e, stackTrace) {
      log.warning('Error fetching bill rules', e, stackTrace);
    }
    if (mounted) {
      setState(() => _loadingRules = false);
    }
  }

  void _resetTransactions() {
    _pagingGeneration++;
    _billChartKey.currentState?.reset();
    setState(() {
      _pagingState = PagingState<int, TransactionRead>();
    });
  }

  Future<void> _editBill() async {
    final BillRead? updated = await showDialog<BillRead>(
      context: context,
      builder: (BuildContext ctx) => BillAddEditDialog(bill: _bill),
    );
    if (updated != null && mounted) {
      _changed = true;
      setState(() {
        _bill = updated;
        _currency = currencyForBill(
          _bill,
          context.read<FireflyService>().defaultCurrency,
        );
      });
      await _reloadBill();
    }
  }

  Future<void> _toggleActive() async {
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      final FireflyService service = context.read<FireflyService>();
      final AuthUser? user = service.user;
      if (user == null) return;
      final bool newActive = !(_bill.attributes.active ?? true);
      final Uri uri = user.host.replace(
        pathSegments: <String>[
          ...user.host.pathSegments,
          'v1',
          'bills',
          _bill.id,
        ],
      );
      final http.Client client = httpClient;
      final http.Response resp;
      try {
        resp = await client.put(
          uri,
          headers: user.headers(),
          body: json.encode(<String, dynamic>{
            'name': _bill.attributes.name ?? '',
            'active': newActive,
          }),
        );
      } finally {
        client.close();
      }
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        _changed = true;
        await _reloadBill();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(newActive ? 'Factura activada' : 'Factura pausada'),
            ),
          );
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              formatFireflyValidationError(
                resp.body,
                S.of(context).errorUnknown,
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al actualizar: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _busyAction = false);
      }
    }
  }

  Future<void> _deleteBill() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        icon: const Icon(Icons.delete_outline),
        title: const Text('Eliminar factura'),
        content: Text(
          '¿Seguro que quieres eliminar "${_bill.attributes.name ?? ''}"? '
          'Los movimientos ya registrados no se eliminarán.',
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
      final Response<dynamic> resp = await api.v1BillsIdDelete(id: _bill.id);
      if (resp.isSuccessful && mounted) {
        Navigator.of(context).pop(true);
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

  Future<void> _openRuleDialog({RuleRead? rule}) async {
    final BillRuleDialogResult? result = await showDialog<BillRuleDialogResult>(
      context: context,
      builder: (BuildContext ctx) => BillRuleDialog(bill: _bill, rule: rule),
    );
    if (result == null || !mounted) return;
    if (result.deleted) {
      _changed = true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Regla "${rule?.attributes.title ?? ''}" eliminada'),
        ),
      );
      await _fetchRules();
      return;
    }
    final RuleRead? saved = result.rule;
    if (saved != null) {
      _changed = true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            rule == null
                ? 'Regla "${saved.attributes.title}" creada'
                : 'Regla "${saved.attributes.title}" actualizada',
          ),
        ),
      );
      await _fetchRules();
      await _reloadBill();
      _resetTransactions();
    }
  }

  Future<void> _toggleRuleActive(RuleRead rule) async {
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      final FireflyService service = context.read<FireflyService>();
      final AuthUser? user = service.user;
      if (user == null) return;
      final Rule attr = rule.attributes;
      final bool newActive = !(attr.active ?? true);
      final Map<String, dynamic> payload = buildRuleApiPayload(
        title: attr.title,
        ruleGroupId: attr.ruleGroupId,
        strict: attr.strict ?? true,
        active: newActive,
        description: attr.description,
        triggerEvent: attr.trigger.value ?? 'store-journal',
        stopProcessing: attr.stopProcessing ?? false,
        triggers: <Map<String, dynamic>>[
          for (final RuleTrigger t in attr.triggers)
            <String, dynamic>{
              'type': t.type.value ?? 'description_contains',
              'value': t.value,
              'active': t.active ?? true,
              'prohibited': t.prohibited ?? false,
              'stop_processing': t.stopProcessing ?? false,
            },
        ],
        actions: <Map<String, dynamic>>[
          for (final RuleAction a in attr.actions)
            <String, dynamic>{
              'type': a.type.value ?? 'link_to_bill',
              'value': a.value ?? _bill.attributes.name ?? '',
              'active': a.active ?? true,
              'stop_processing': a.stopProcessing ?? false,
            },
        ],
      );
      final Uri uri = user.host.replace(
        pathSegments: <String>[
          ...user.host.pathSegments,
          'v1',
          'rules',
          rule.id,
        ],
      );
      final http.Client client = httpClient;
      final http.Response resp;
      try {
        resp = await client.put(
          uri,
          headers: user.headers(),
          body: json.encode(payload),
        );
      } finally {
        client.close();
      }
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        _changed = true;
        await _fetchRules();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                newActive
                    ? 'Regla "${attr.title}" activada'
                    : 'Regla "${attr.title}" pausada',
              ),
            ),
          );
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              formatFireflyValidationError(
                resp.body,
                S.of(context).errorUnknown,
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al actualizar regla: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busyAction = false);
      }
    }
  }

  Future<void> _deleteRule(RuleRead rule) async {
    if (_busyAction) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        icon: const Icon(Icons.delete_outline),
        title: const Text('Eliminar regla'),
        content: Text(
          '¿Seguro que quieres eliminar "${rule.attributes.title}"? '
          'Los movimientos ya vinculados a esta factura no se modificarán.',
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

    setState(() => _busyAction = true);
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final Response<dynamic> resp = await api.v1RulesIdDelete(id: rule.id);
      if (resp.isSuccessful && mounted) {
        _changed = true;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Regla "${rule.attributes.title}" eliminada')),
        );
        await _fetchRules();
      } else if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(S.of(context).errorUnknown)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al eliminar regla: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _busyAction = false);
      }
    }
  }

  Future<void> _triggerRule(RuleRead rule) async {
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final DateTime now = DateTime.now();
      final DateTime start = DateTime(now.year - 1, now.month, now.day);
      final DateFormat fmt = DateFormat('yyyy-MM-dd', 'en_US');
      final Response<dynamic> resp = await api.v1RulesIdTriggerPost(
        id: rule.id,
        start: fmt.format(start),
        end: fmt.format(now),
      );
      if (resp.isSuccessful && mounted) {
        _changed = true;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Regla "${rule.attributes.title}" ejecutada sobre el último año',
            ),
          ),
        );
        await _reloadBill();
        _resetTransactions();
      } else if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(S.of(context).errorUnknown)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error ejecutando regla: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _busyAction = false);
      }
    }
  }

  Future<void> _openTransaction(TransactionRead tx) async {
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final Response<TransactionSingle> resp = await api.v1TransactionsIdGet(
        id: tx.id,
      );
      if (!mounted) return;
      final TransactionRead fullTx = (resp.isSuccessful && resp.body != null)
          ? resp.body!.data
          : tx;
      final bool? updated = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (BuildContext ctx) =>
              TransactionConsultPage(transaction: fullTx),
        ),
      );
      if ((updated ?? false) && mounted) {
        _changed = true;
        await _reloadBill();
        _resetTransactions();
      }
    } catch (e, stackTrace) {
      log.warning('Error opening transaction ${tx.id}', e, stackTrace);
    }
  }

  Future<void> _fetchPage() async {
    if (_pagingState.isLoading) return;
    final int gen = _pagingGeneration;
    setState(() {
      _pagingState = _pagingState.copyWith(isLoading: true, error: null);
    });

    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final int pageKey = (_pagingState.keys?.last ?? 0) + 1;

      final Response<TransactionArray> response = await api
          .v1BillsIdTransactionsGet(id: _bill.id, page: pageKey);
      apiThrowErrorIfEmpty(response, mounted ? context : null);

      if (gen != _pagingGeneration || !mounted) return;

      final List<TransactionRead> transactions = response.body!.data;
      _billChartKey.currentState?.addTransactions(transactions);
      _billChartKey.currentState?.doneLoading();

      final bool isLastPage =
          (response.body!.meta.pagination?.currentPage ?? 1) >=
          (response.body!.meta.pagination?.totalPages ?? 1);

      setState(() {
        _pagingState = _pagingState.copyWith(
          pages: <List<TransactionRead>>[...?_pagingState.pages, transactions],
          keys: <int>[...?_pagingState.keys, pageKey],
          hasNextPage: !isLastPage,
          isLoading: false,
          error: null,
        );
      });
    } catch (e, stackTrace) {
      log.severe('_fetchPage()', e, stackTrace);
      if (gen == _pagingGeneration && mounted) {
        _billChartKey.currentState?.doneLoading();
        setState(() {
          _pagingState = _pagingState.copyWith(error: e, isLoading: false);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final SettingsProvider settings = context.watch<SettingsProvider>();
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool isActive = _bill.attributes.active ?? true;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (didPop) return;
        Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_bill.attributes.name ?? 'Factura'),
          actions: <Widget>[
            IconButton(
              icon: Icon(
                settings.hideAmounts
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              tooltip: settings.hideAmounts
                  ? 'Mostrar importes'
                  : 'Ocultar importes',
              onPressed: () => settings.hideAmounts = !settings.hideAmounts,
            ),
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Editar',
              onPressed: _editBill,
            ),
            PopupMenuButton<String>(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              onSelected: (String action) {
                if (action == 'toggle') {
                  _toggleActive();
                } else if (action == 'delete') {
                  _deleteBill();
                }
              },
              itemBuilder: (BuildContext ctx) => <PopupMenuEntry<String>>[
                PopupMenuItem<String>(
                  value: 'toggle',
                  child: Row(
                    children: <Widget>[
                      Icon(
                        isActive
                            ? Icons.pause_circle_outline
                            : Icons.play_circle_outline,
                        size: 20,
                      ),
                      const SizedBox(width: 12),
                      Text(isActive ? 'Pausar factura' : 'Activar factura'),
                    ],
                  ),
                ),
                PopupMenuItem<String>(
                  value: 'delete',
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.delete_outline, size: 20, color: cs.error),
                      const SizedBox(width: 12),
                      Text('Eliminar', style: TextStyle(color: cs.error)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
        body: CustomScrollView(
          slivers: <Widget>[
            if (_busyAction)
              const SliverToBoxAdapter(
                child: LinearProgressIndicator(minHeight: 2.5),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _buildHeaderCard(context),
                    const SizedBox(height: 12),
                    _buildChartSection(context),
                    const SizedBox(height: 12),
                    _buildRulesCard(context),
                    const SizedBox(height: 18),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        'Movimientos vinculados',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
              sliver: PagedSliverList<int, TransactionRead>(
                state: _pagingState,
                fetchNextPage: _fetchPage,
                builderDelegate:
                    customPagedChildBuilderDelegate<TransactionRead>(
                      invisibleItemsThreshold: 15,
                      itemBuilder: _transactionRowBuilder,
                      noItemsFoundIndicatorBuilder: _emptyTransactionsBuilder,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderCard(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final BillProperties attr = _bill.attributes;
    final BillPeriodStatus status = billPeriodStatus(_bill);
    final DateFormat dateFmt = DateFormat.yMMMd(
      Localizations.localeOf(context).toString(),
    );

    final (
      String statusLabel,
      Color statusColor,
      IconData statusIcon,
    ) = switch (status) {
      BillPeriodStatus.paid => (
        'Pagada este mes',
        FtColors.incomeOf(context),
        Icons.check_circle_outline,
      ),
      BillPeriodStatus.dueSoon => (
        'Próximo vencimiento',
        FtColors.warningOf(context),
        Icons.schedule,
      ),
      BillPeriodStatus.expected => (
        'Esperada este mes',
        FtColors.primaryOf(context),
        Icons.event_repeat_outlined,
      ),
      BillPeriodStatus.notExpected => (
        'No esperada este mes',
        cs.onSurfaceVariant,
        Icons.event_available_outlined,
      ),
      BillPeriodStatus.inactive => (
        'Inactiva',
        cs.outline,
        Icons.pause_circle_outline,
      ),
    };

    final DateTime? nextMatch = billNextUpcomingDate(_bill);
    final DateTime? lastPaid = billLastPaidDate(_bill);
    final double monthlyEq = billMonthlyEquivalent(_bill);
    final double annualEq = billAnnualEquivalent(_bill);
    final String notes = (attr.notes ?? '').trim();
    final String groupTitle = (attr.objectGroupTitle ?? '').trim();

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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(statusIcon, size: 15, color: statusColor),
                      const SizedBox(width: 6),
                      Text(
                        statusLabel,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: statusColor,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                if (groupTitle.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      groupTitle,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              billAmountRangeDisplay(_bill, _currency, context: context),
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: FtColors.coralOf(context),
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              billFrequencyLabel(attr.repeatFreq, skip: attr.skip ?? 0),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (monthlyEq > 0) ...<Widget>[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Coste mensual',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _currency.fmt(monthlyEq, context: context),
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 28,
                      color: cs.outlineVariant.withValues(alpha: 0.5),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Coste anual',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _currency.fmt(annualEq, context: context),
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            if (lastPaid != null)
              _infoRow(
                context,
                Icons.check_circle_outline,
                'Último pago (período)',
                '${dateFmt.format(lastPaid)} · ${_currency.fmt(billPaidAmountInPeriod(_bill), context: context)}',
                valueColor: FtColors.incomeOf(context),
              ),
            _infoRow(
              context,
              Icons.calendar_month_outlined,
              S.of(context).billsNextExpectedMatch,
              nextMatch != null
                  ? dateFmt.format(nextMatch)
                  : ((attr.nextExpectedMatchDiff?.isNotEmpty ?? false)
                        ? attr.nextExpectedMatchDiff!
                        : 'Sin fecha próxima'),
            ),
            if (attr.date != null)
              _infoRow(
                context,
                Icons.play_arrow_outlined,
                'Fecha de inicio',
                dateFmt.format(attr.date!.toLocal()),
              ),
            if (attr.endDate != null)
              _infoRow(
                context,
                Icons.event_busy_outlined,
                'Fecha de fin',
                dateFmt.format(attr.endDate!.toLocal()),
              ),
            if (attr.extensionDate != null)
              _infoRow(
                context,
                Icons.autorenew_outlined,
                'Aviso renovación / baja',
                dateFmt.format(attr.extensionDate!.toLocal()),
              ),
            if (notes.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  notes,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _infoRow(
    BuildContext context,
    IconData icon,
    String label,
    String value, {
    Color? valueColor,
  }) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 17, color: cs.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: valueColor ?? cs.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChartSection(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: BillChart(
        key: _billChartKey,
        billId: _bill.id,
        currency: _currency,
      ),
    );
  }

  Widget _buildRulesCard(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.auto_fix_high_outlined,
                  size: 18,
                  color: FtColors.primaryOf(context),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Reglas automáticas',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _openRuleDialog(),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Crear'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                ),
              ],
            ),
            if (_loadingRules)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator.adaptive()),
              )
            else if (_rules.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Sin reglas vinculadas. Crea una regla para asociar automáticamente los cargos de esta factura.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              )
            else ...<Widget>[
              const SizedBox(height: 8),
              for (int i = 0; i < _rules.length; i++) ...<Widget>[
                if (i > 0) const Divider(height: 1),
                _buildRuleTile(context, _rules[i]),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRuleTile(BuildContext context, RuleRead rule) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool active = rule.attributes.active ?? true;
    final bool strict = rule.attributes.strict ?? true;
    final String triggersSummary = ruleTriggersSummary(rule);
    final String modeLabel = strict ? 'Todas (Y)' : 'Cualquiera (O)';
    final String subtitleText = <String>[
      if (!active) 'Pausada',
      modeLabel,
      if (triggersSummary.isNotEmpty) triggersSummary,
    ].join(' · ');

    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      onTap: _busyAction ? null : () => _openRuleDialog(rule: rule),
      leading: Icon(
        active ? Icons.bolt_rounded : Icons.pause_circle_outline,
        size: 20,
        color: active ? FtColors.primaryOf(context) : cs.outline,
      ),
      title: Text(
        rule.attributes.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: active ? cs.onSurface : cs.outline,
        ),
      ),
      subtitle: Text(
        subtitleText,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          IconButton(
            tooltip: 'Aplicar sobre el último año',
            visualDensity: VisualDensity.compact,
            onPressed: _busyAction ? null : () => _triggerRule(rule),
            icon: const Icon(Icons.play_arrow_rounded, size: 20),
          ),
          PopupMenuButton<String>(
            tooltip: 'Opciones de regla',
            enabled: !_busyAction,
            icon: const Icon(Icons.more_vert, size: 19),
            onSelected: (String value) {
              switch (value) {
                case 'edit':
                  _openRuleDialog(rule: rule);
                case 'toggle':
                  _toggleRuleActive(rule);
                case 'trigger':
                  _triggerRule(rule);
                case 'delete':
                  _deleteRule(rule);
              }
            },
            itemBuilder: (BuildContext ctx) => <PopupMenuEntry<String>>[
              const PopupMenuItem<String>(
                value: 'edit',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.edit_outlined, size: 18),
                  title: Text('Editar'),
                ),
              ),
              PopupMenuItem<String>(
                value: 'toggle',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    active
                        ? Icons.pause_circle_outline
                        : Icons.play_circle_outline,
                    size: 18,
                  ),
                  title: Text(active ? 'Pausar' : 'Activar'),
                ),
              ),
              const PopupMenuItem<String>(
                value: 'trigger',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.bolt_outlined, size: 18),
                  title: Text('Aplicar último año'),
                ),
              ),
              const PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'delete',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.delete_outline,
                    size: 18,
                    color: Theme.of(ctx).colorScheme.error,
                  ),
                  title: Text(
                    'Eliminar',
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _transactionRowBuilder(
    BuildContext context,
    TransactionRead transaction,
    int index,
  ) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final DateTime date = _tzHandler
        .sTime(transaction.attributes.transactions.first.date)
        .toLocal();
    final DateFormat dateFmt = DateFormat.yMMMd(
      Localizations.localeOf(context).toString(),
    );

    final String title =
        (transaction.attributes.groupTitle?.isNotEmpty ?? false)
        ? transaction.attributes.groupTitle!
        : transaction.attributes.transactions.first.description;

    double amount = 0;
    String source = '';
    for (final TransactionSplit split in transaction.attributes.transactions) {
      if (split.billId == _bill.id) {
        amount += (double.tryParse(split.amount) ?? 0).abs();
        if (source.isEmpty) {
          source = split.sourceName ?? '';
        }
      }
    }
    if (amount == 0 && transaction.attributes.transactions.isNotEmpty) {
      final TransactionSplit first = transaction.attributes.transactions.first;
      amount = (double.tryParse(first.amount) ?? 0).abs();
      source = first.sourceName ?? '';
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: cs.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          leading: CircleAvatar(
            backgroundColor: FtColors.coralOf(context).withValues(alpha: 0.14),
            foregroundColor: FtColors.coralOf(context),
            child: const Icon(Icons.receipt_long_outlined, size: 20),
          ),
          title: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            source.isNotEmpty
                ? '${dateFmt.format(date)} · $source'
                : dateFmt.format(date),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          trailing: Text(
            '-${_currency.fmt(amount, context: context)}',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: FtColors.coralOf(context),
              fontWeight: FontWeight.w700,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          onTap: () => _openTransaction(transaction),
        ),
      ),
    );
  }

  Widget _emptyTransactionsBuilder(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: <Widget>[
            Icon(Icons.receipt_long_outlined, size: 40, color: cs.outline),
            const SizedBox(height: 10),
            Text(
              S.of(context).billsNoTransactions,
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'Crea una regla automática arriba o asigna esta factura al editar un movimiento.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
