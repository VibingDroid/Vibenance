import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/l10n/app_localizations.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/bills/addedit.dart';
import 'package:vibenance/pages/bills/bill_helpers.dart';
import 'package:vibenance/pages/bills/billdetails.dart';
import 'package:vibenance/pages/recurrences/addedit.dart';
import 'package:vibenance/pages/transaction.dart';
import 'package:vibenance/utils/recurrence_forecast.dart';
import 'package:vibenance/pages/transaction/bill_select.dart';
import 'package:vibenance/pages/transaction/budget_select.dart';
import 'package:vibenance/pages/transaction/category_select.dart';
import 'package:vibenance/settings.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/timezonehandler.dart';
import 'package:vibenance/widgets/category_icon.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/services/ai_categorizer.dart';

class TransactionConsultPage extends StatefulWidget {
  final TransactionRead transaction;

  const TransactionConsultPage({super.key, required this.transaction});

  @override
  State<TransactionConsultPage> createState() => _TransactionConsultPageState();
}

class _TransactionConsultPageState extends State<TransactionConsultPage> {
  late TransactionRead _transaction;
  bool _isUpdating = false;
  bool _hasBeenUpdated = false;

  @override
  void initState() {
    super.initState();
    _transaction = widget.transaction;
  }

  TransactionSplitUpdate _txFilterSameFields(
    TransactionSplitUpdate txU,
    TransactionSplit tx,
  ) {
    return txU.copyWith(
      amount: tx.amount == txU.amount ? null : txU.amount,
      foreignAmount: tx.foreignAmount == txU.foreignAmount
          ? null
          : txU.foreignAmount,
      foreignCurrencyId: tx.foreignCurrencyId == txU.foreignCurrencyId
          ? null
          : txU.foreignCurrencyId,
      sourceName: tx.sourceName == txU.sourceName ? null : txU.sourceName,
      destinationName: tx.destinationName == txU.destinationName
          ? null
          : txU.destinationName,
    );
  }

  Future<void> _updateCategory(
    String newCategoryName, {
    int? splitIndex,
  }) async {
    setState(() {
      _isUpdating = true;
    });

    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final String id = _transaction.id;

      final bool hasWithdrawalTarget = _transaction.attributes.transactions
          .asMap()
          .entries
          .any(
            (MapEntry<int, TransactionSplit> e) =>
                (splitIndex == null || splitIndex == e.key) &&
                e.value.type == TransactionTypeProperty.withdrawal,
          );
      final String? matchedBudget = hasWithdrawalTarget
          ? await findMatchingBudgetName(api, newCategoryName)
          : null;

      final List<TransactionSplitUpdate> txS = <TransactionSplitUpdate>[];
      for (int i = 0; i < _transaction.attributes.transactions.length; i++) {
        final TransactionSplit oldSplit =
            _transaction.attributes.transactions[i];

        final bool isTarget = splitIndex == null || splitIndex == i;
        final String cat = isTarget
            ? newCategoryName
            : (oldSplit.categoryName ?? "");
        final String budget =
            (isTarget &&
                oldSplit.type == TransactionTypeProperty.withdrawal &&
                matchedBudget != null)
            ? matchedBudget
            : (oldSplit.budgetName ?? "");

        final TransactionSplitUpdate txSs = TransactionSplitUpdate(
          amount: oldSplit.amount,
          billId: oldSplit.billId ?? "0",
          budgetName: budget,
          categoryName: cat,
          date: oldSplit.date,
          description: oldSplit.description,
          destinationName: oldSplit.destinationName ?? "",
          foreignAmount: oldSplit.foreignCurrencyId != null
              ? oldSplit.foreignAmount ?? "0"
              : "0",
          foreignCurrencyId: oldSplit.foreignCurrencyId,
          notes: oldSplit.notes ?? "",
          order: i,
          sourceName: oldSplit.sourceName ?? "",
          tags: oldSplit.tags ?? <String>[],
          transactionJournalId: oldSplit.transactionJournalId ?? "0",
          type: oldSplit.type,
          reconciled: oldSplit.reconciled ?? false,
        );

        txS.add(_txFilterSameFields(txSs, oldSplit));
      }

      final TransactionUpdate txUpdate = TransactionUpdate(
        groupTitle: _transaction.attributes.groupTitle,
        transactions: txS,
      );

      final Response<TransactionSingle> resp = await api.v1TransactionsIdPut(
        id: id,
        body: txUpdate,
      );
      if (resp.isSuccessful && resp.body != null) {
        await _reloadTransaction();
      } else {
        setState(() {
          _isUpdating = false;
        });
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text("Error al recategorizar")));
      }
    } catch (e) {
      setState(() {
        _isUpdating = false;
      });
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Error al recategorizar")));
    }
  }

  Future<void> _updateBill(BillRead? newBill) async {
    setState(() {
      _isUpdating = true;
    });
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final String id = _transaction.id;
      final List<TransactionSplitUpdate> txS = <TransactionSplitUpdate>[];
      for (int i = 0; i < _transaction.attributes.transactions.length; i++) {
        final TransactionSplit oldSplit =
            _transaction.attributes.transactions[i];
        final TransactionSplitUpdate txSs = TransactionSplitUpdate(
          amount: oldSplit.amount,
          billId: newBill?.id ?? "0",
          billName: newBill == null ? "" : null,
          budgetName: oldSplit.budgetName ?? "",
          categoryName: oldSplit.categoryName ?? "",
          date: oldSplit.date,
          description: oldSplit.description,
          destinationName: oldSplit.destinationName ?? "",
          foreignAmount: oldSplit.foreignCurrencyId != null
              ? oldSplit.foreignAmount ?? "0"
              : "0",
          foreignCurrencyId: oldSplit.foreignCurrencyId,
          notes: oldSplit.notes ?? "",
          order: i,
          sourceName: oldSplit.sourceName ?? "",
          tags: oldSplit.tags ?? <String>[],
          transactionJournalId: oldSplit.transactionJournalId ?? "0",
          type: oldSplit.type,
          reconciled: oldSplit.reconciled ?? false,
        );
        txS.add(_txFilterSameFields(txSs, oldSplit));
      }
      final Response<TransactionSingle> resp = await api.v1TransactionsIdPut(
        id: id,
        body: TransactionUpdate(
          groupTitle: _transaction.attributes.groupTitle,
          transactions: txS,
        ),
      );
      if (resp.isSuccessful && resp.body != null) {
        await _reloadTransaction();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              newBill != null
                  ? 'Factura vinculada: ${newBill.attributes.name ?? ''}'
                  : 'Factura desvinculada',
            ),
          ),
        );
      } else {
        setState(() => _isUpdating = false);
        if (!mounted) return;
        final String detail = formatFireflyValidationError(
          resp.error?.toString() ?? '',
          'Error al actualizar factura (${resp.statusCode})',
        );
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(detail)));
      }
    } catch (e) {
      setState(() => _isUpdating = false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al actualizar factura: $e')),
      );
    }
  }

  Future<void> _selectOrCreateBill(TransactionSplit t) async {
    final String suggestedName = (t.destinationName?.trim().isNotEmpty ?? false)
        ? t.destinationName!.trim()
        : t.description.trim();
    final double? parsedAmt = double.tryParse(t.amount)?.abs();
    final BillInitialDraft? draft = t.type == TransactionTypeProperty.withdrawal
        ? BillInitialDraft(
            name: suggestedName,
            amount: (parsedAmt != null && parsedAmt > 0) ? parsedAmt : null,
            date: t.date.toLocal(),
            currencyId: t.currencyId,
            currencyCode: t.currencyCode,
            ruleMatchText: suggestedName,
            enableAutoRule: true,
          )
        : null;
    final BillSelectResult? result = await BillSelectPage.show(
      context,
      selectedBillId: t.billId,
      selectedBillName: t.billName,
      createDraft: draft,
    );
    if (result == null) return;
    final String currentId = (t.billId?.isNotEmpty ?? false) ? t.billId! : '0';
    final String nextId = result.bill?.id ?? '0';
    if (nextId != currentId) {
      await _updateBill(result.bill);
    }
  }

  Future<void> _createRecurrenceFromSplit(TransactionSplit t) async {
    final RecurrenceInitialDraft? draft = RecurrenceInitialDraft.fromSplit(t);
    if (draft == null) return;
    final RecurrenceRead? created = await showDialog<RecurrenceRead>(
      context: context,
      builder: (BuildContext ctx) =>
          RecurrenceAddEditDialog(initialDraft: draft),
    );
    if (created != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Previsión "${created.attributes.title ?? ''}" creada'),
        ),
      );
    }
  }

  Future<void> _openLinkedBill(String billId) async {
    setState(() => _isUpdating = true);
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final DateTime now = DateTime.now();
      final DateFormat fmt = DateFormat('yyyy-MM-dd', 'en_US');
      final DateTime start = DateTime(now.year, now.month, 1);
      final DateTime end = DateTime(now.year, now.month + 1, 0);
      final Response<BillSingle> resp = await api.v1BillsIdGet(
        id: billId,
        start: fmt.format(start),
        end: fmt.format(end),
      );
      if (!mounted) return;
      setState(() => _isUpdating = false);
      if (!resp.isSuccessful || resp.body == null) {
        final String detail = formatFireflyValidationError(
          resp.error?.toString() ?? '',
          'No se pudo abrir la factura (${resp.statusCode})',
        );
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(detail)));
        return;
      }
      final bool? changed = await Navigator.push<bool>(
        context,
        MaterialPageRoute<bool>(
          builder: (BuildContext ctx) => BillDetails(bill: resp.body!.data),
        ),
      );
      if ((changed ?? false) && mounted) {
        _hasBeenUpdated = true;
        await _reloadTransaction();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isUpdating = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo abrir la factura: $e')),
        );
      }
    }
  }

  Future<void> _reloadTransaction() async {
    setState(() {
      _isUpdating = true;
    });
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final Response<TransactionSingle> reloadResp = await api
          .v1TransactionsIdGet(id: _transaction.id);
      if (reloadResp.isSuccessful && reloadResp.body != null) {
        setState(() {
          _transaction = reloadResp.body!.data;
          _hasBeenUpdated = true;
          _isUpdating = false;
        });
      } else {
        setState(() {
          _isUpdating = false;
        });
      }
    } catch (e) {
      setState(() {
        _isUpdating = false;
      });
    }
  }

  Future<void> _classifyWithAI() async {
    final SettingsProvider settings = context.read<SettingsProvider>();
    setState(() => _isUpdating = true);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      final AICategorizerClient client = AICategorizerClient(
        baseUrl: settings.aiCategorizerUrl,
        apiKey: settings.aiCategorizerKey,
      );
      final AICategorizerBatchResponse resp = await client
          .classifyTransactionById(_transaction.id);
      if (!mounted) return;
      if (resp.enqueued > 0) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Enviada al clasificador de IA')),
        );
      } else {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('No se pudo encolar en el clasificador'),
          ),
        );
      }
      await _reloadTransaction();
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Error al consultar clasificador: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isUpdating = false);
      }
    }
  }

  Widget _buildSplitDetailCard(
    BuildContext context,
    TransactionSplit split,
    int index,
    CurrencyRead currency,
    bool isIncome,
  ) {
    final double splitAmount = double.tryParse(split.amount) ?? 0.0;
    final String catName = split.categoryName ?? "";
    final bool hasCat = catName.isNotEmpty;
    final Color catColor = hasCat
        ? FtColors.categoryColor(catName, context: context)
        : split.type.colorOf(context);
    final IconData catIcon = hasCat
        ? CategoryIcon.forName(catName)
        : split.type.icon;
    final String splitBudget = split.budgetName ?? "";
    final bool splitHasBudget = splitBudget.isNotEmpty;
    final bool splitShowBudget =
        splitHasBudget || split.type == TransactionTypeProperty.withdrawal;

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(
          context,
        ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Theme.of(context).dividerColor.withValues(alpha: 0.15),
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Text(
                  split.description.isNotEmpty
                      ? split.description
                      : "Parte ${index + 1}",
                  style: Theme.of(
                    context,
                  ).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                (isIncome ? "+" : "-") +
                    currency.fmt(splitAmount, context: context),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Category selector/chip
          InkWell(
            onTap: _isUpdating
                ? null
                : () async {
                    final String? newCategory = await Navigator.push<String>(
                      context,
                      MaterialPageRoute<String>(
                        builder: (BuildContext context) =>
                            CategorySelectPage(selectedCategoryName: catName),
                      ),
                    );
                    if (newCategory != null && newCategory != catName) {
                      await _updateCategory(newCategory, splitIndex: index);
                    }
                  },
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: <Widget>[
                  CategoryIconWidget(
                    icon: catIcon,
                    color: catColor,
                    padding: 6,
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      hasCat ? catName : S.of(context).generalUnknown,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ],
              ),
            ),
          ),
          if (splitShowBudget) ...<Widget>[
            const SizedBox(height: 4),
            Row(
              children: <Widget>[
                Icon(
                  Icons.pie_chart_outline,
                  size: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    splitHasBudget
                        ? 'Presupuesto: $splitBudget'
                        : 'Sin presupuesto',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (split.notes != null && split.notes!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              split.notes!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (split.tags != null && split.tags!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: split.tags!
                  .map(
                    (String tag) => Chip(
                      label: Text(tag, style: const TextStyle(fontSize: 11)),
                      padding: EdgeInsets.zero,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 8),
                      backgroundColor: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHigh,
                      side: BorderSide.none,
                    ),
                  )
                  .toList(),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<TransactionSplit> splits = _transaction.attributes.transactions;
    if (splits.isEmpty) {
      return Scaffold(
        appBar: AppBar(elevation: 0),
        body: const Center(child: Text("Error: No transaction data")),
      );
    }
    final bool isSplit = splits.length > 1;
    final TransactionSplit t = splits.first;

    // Determine type & colors
    final bool isIncome = t.type == TransactionTypeProperty.deposit;
    final Color amountColor = isIncome
        ? FtColors.incomeOf(context)
        : Theme.of(context).colorScheme.onSurface;

    // Amount: if split, compute total amount across splits
    final double totalAmount = splits.fold(
      0.0,
      (double prev, TransactionSplit s) =>
          prev + (double.tryParse(s.amount) ?? 0.0),
    );
    final double displayAmount = isSplit
        ? totalAmount
        : (double.tryParse(t.amount) ?? 0.0);

    final CurrencyRead currency = CurrencyRead(
      id: t.currencyId ?? "0",
      type: "currencies",
      attributes: CurrencyProperties(
        code: t.currencyCode ?? "",
        name: t.currencyName ?? "",
        symbol: t.currencySymbol ?? "",
        decimalPlaces: t.currencyDecimalPlaces,
      ),
    );

    // Date
    final TimeZoneHandler tzHandler = context.read<FireflyService>().tzHandler;
    final DateTime date = tzHandler.sTime(t.date).toLocal();
    final String dateString = DateFormat.yMMMMEEEEd().format(date);

    // Title
    final String title = isSplit
        ? ((_transaction.attributes.groupTitle?.isNotEmpty ?? false)
              ? _transaction.attributes.groupTitle!
              : t.description)
        : t.description;

    // Accounts
    final String sourceAccount =
        splits.every((TransactionSplit s) => s.sourceName == t.sourceName)
        ? (t.sourceName ?? "")
        : S.of(context).generalMultiple;
    final String destinationAccount =
        splits.every(
          (TransactionSplit s) => s.destinationName == t.destinationName,
        )
        ? (t.destinationName ?? "")
        : S.of(context).generalMultiple;
    final String accountName = isIncome ? destinationAccount : sourceAccount;

    // Category for single split
    final String category = t.categoryName ?? "";
    final bool hasCategory = category.isNotEmpty;
    final Color catColor = hasCategory
        ? FtColors.categoryColor(category, context: context)
        : t.type.colorOf(context);
    final IconData catIcon = hasCategory
        ? CategoryIcon.forName(category)
        : t.type.icon;

    // Budget for single split
    final String budget = t.budgetName ?? "";
    final bool hasBudget = budget.isNotEmpty;
    final bool showBudget =
        hasBudget || t.type == TransactionTypeProperty.withdrawal;
    final bool hasBill =
        ((t.billId?.isNotEmpty ?? false) && t.billId != '0') ||
        (t.billName?.isNotEmpty ?? false);
    final bool canOpenBill = (t.billId?.isNotEmpty ?? false) && t.billId != '0';
    final double dateFontSize =
        Theme.of(context).textTheme.bodyLarge?.fontSize ?? 16.0;

    Widget bodyContent = Column(
      children: <Widget>[
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: 24.0,
              vertical: 8.0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // Amount
                Text(
                  (isIncome ? "+" : "-") +
                      currency.fmt(displayAmount, context: context),
                  style: Theme.of(context).textTheme.displayMedium?.copyWith(
                    color: amountColor,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Title
                Text(
                  title,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    fontSize: dateFontSize + 1.0,
                    color: Theme.of(context).colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),

                // Split indicator badge
                if (isSplit) ...<Widget>[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.call_split,
                          size: 14,
                          color: Theme.of(
                            context,
                          ).colorScheme.onPrimaryContainer,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          "Movimiento dividido (${splits.length} partes)",
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onPrimaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 8),

                // Date
                Text(
                  dateString,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),

                // Account
                Row(
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Theme.of(
                          context,
                        ).colorScheme.secondary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.account_balance,
                        color: Theme.of(context).colorScheme.secondary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        accountName,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),

                if (!isSplit) ...<Widget>[
                  const SizedBox(height: 24),
                  const Divider(height: 1),

                  // Category
                  InkWell(
                    onTap: _isUpdating
                        ? null
                        : () async {
                            final String? newCategory =
                                await Navigator.push<String>(
                                  context,
                                  MaterialPageRoute<String>(
                                    builder: (BuildContext context) =>
                                        CategorySelectPage(
                                          selectedCategoryName: category,
                                        ),
                                  ),
                                );
                            if (newCategory != null &&
                                newCategory != category) {
                              await _updateCategory(newCategory);
                            }
                          },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16.0),
                      child: Row(
                        children: <Widget>[
                          CategoryIconWidget(
                            icon: catIcon,
                            color: catColor,
                            padding: 8,
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  hasCategory
                                      ? category
                                      : S.of(context).generalUnknown,
                                  style: Theme.of(context).textTheme.bodyLarge
                                      ?.copyWith(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurface,
                                      ),
                                ),
                                if (showBudget) ...<Widget>[
                                  const SizedBox(height: 2),
                                  Row(
                                    children: <Widget>[
                                      Icon(
                                        Icons.pie_chart_outline,
                                        size: 13,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(
                                          hasBudget
                                              ? 'Presupuesto: $budget'
                                              : 'Sin presupuesto',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                color: Theme.of(
                                                  context,
                                                ).colorScheme.onSurfaceVariant,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Divider(height: 1),

                  // Factura / Suscripción (Bill)
                  if (t.type == TransactionTypeProperty.withdrawal ||
                      hasBill) ...<Widget>[
                    InkWell(
                      onTap: _isUpdating
                          ? null
                          : () async {
                              if (canOpenBill) {
                                await _openLinkedBill(t.billId!);
                              } else {
                                await _selectOrCreateBill(t);
                              }
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16.0),
                        child: Row(
                          children: <Widget>[
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Theme.of(
                                  context,
                                ).colorScheme.secondary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                Icons.event_repeat_outlined,
                                color: Theme.of(context).colorScheme.secondary,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    (t.billName?.isNotEmpty ?? false)
                                        ? t.billName!
                                        : (hasBill
                                              ? 'Factura #${t.billId}'
                                              : 'Sin factura vinculada'),
                                    style: Theme.of(context).textTheme.bodyLarge
                                        ?.copyWith(
                                          color: hasBill
                                              ? Theme.of(
                                                  context,
                                                ).colorScheme.onSurface
                                              : Theme.of(
                                                  context,
                                                ).colorScheme.onSurfaceVariant,
                                        ),
                                  ),
                                  Text(
                                    canOpenBill
                                        ? 'Factura · toca para ver detalle'
                                        : 'Toca para vincular o crear factura',
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            if (canOpenBill)
                              IconButton(
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                tooltip: 'Cambiar o desvincular factura',
                                visualDensity: VisualDensity.compact,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                                onPressed: _isUpdating
                                    ? null
                                    : () => _selectOrCreateBill(t),
                              ),
                            Icon(
                              Icons.chevron_right,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                  ],

                  // Crear previsión recurrente (gastos, ingresos y traspasos)
                  if (t.type == TransactionTypeProperty.withdrawal ||
                      t.type == TransactionTypeProperty.deposit ||
                      t.type == TransactionTypeProperty.transfer) ...<Widget>[
                    InkWell(
                      onTap: _isUpdating
                          ? null
                          : () => _createRecurrenceFromSplit(t),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16.0),
                        child: Row(
                          children: <Widget>[
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Theme.of(
                                  context,
                                ).colorScheme.primary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                Icons.calendar_month_outlined,
                                color: Theme.of(context).colorScheme.primary,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    'Crear previsión recurrente',
                                    style: Theme.of(context).textTheme.bodyLarge
                                        ?.copyWith(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurface,
                                        ),
                                  ),
                                  Text(
                                    'Añadir este movimiento a la previsión mensual',
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              Icons.chevron_right,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                  ],

                  // Notes & Tags
                  if ((t.notes != null && t.notes!.isNotEmpty) ||
                      (t.tags != null && t.tags!.isNotEmpty)) ...<Widget>[
                    const SizedBox(height: 24),
                    if (t.notes != null && t.notes!.isNotEmpty) ...<Widget>[
                      Text(
                        t.notes!,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (t.tags != null && t.tags!.isNotEmpty)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: t.tags!
                            .map(
                              (String tag) => Chip(
                                label: Text(tag),
                                backgroundColor: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHigh,
                                side: BorderSide.none,
                              ),
                            )
                            .toList(),
                      ),
                  ],
                ] else ...<Widget>[
                  const SizedBox(height: 24),
                  const Divider(height: 1),
                  const SizedBox(height: 16),
                  Text(
                    "Desglose del movimiento",
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (int i = 0; i < splits.length; i++) ...<Widget>[
                    _buildSplitDetailCard(
                      context,
                      splits[i],
                      i,
                      currency,
                      isIncome,
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
              ],
            ),
          ),
        ),

        // Bottom Action Buttons
        Container(
          padding: const EdgeInsets.all(16.0),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(
              top: BorderSide(
                color: Theme.of(context).dividerColor.withValues(alpha: 0.1),
              ),
            ),
          ),
          child: SafeArea(
            child: Row(
              children: <Widget>[
                if (!isSplit) ...<Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _isUpdating
                          ? null
                          : () async {
                              final String? newCategory =
                                  await Navigator.push<String>(
                                    context,
                                    MaterialPageRoute<String>(
                                      builder: (BuildContext context) =>
                                          CategorySelectPage(
                                            selectedCategoryName: category,
                                          ),
                                    ),
                                  );
                              if (newCategory != null &&
                                  newCategory != category) {
                                await _updateCategory(newCategory);
                              }
                            },
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      child: const Text("Recategorizar"),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.call_split, size: 18),
                    onPressed: _isUpdating
                        ? null
                        : () {
                            Navigator.push<bool>(
                              context,
                              MaterialPageRoute<bool>(
                                builder: (BuildContext context) =>
                                    TransactionPage(
                                      transaction: _transaction,
                                      split: true,
                                    ),
                              ),
                            ).then((bool? modified) {
                              if (modified ?? false) {
                                _reloadTransaction();
                              }
                            });
                          },
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    label: Text(isSplit ? "Editar desglose" : "Dividir"),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _isUpdating
                      ? null
                      : () {
                          Navigator.push<bool>(
                            context,
                            MaterialPageRoute<bool>(
                              builder: (BuildContext context) =>
                                  TransactionPage(transaction: _transaction),
                            ),
                          ).then((bool? modified) {
                            if (modified ?? false) {
                              _reloadTransaction();
                            }
                          });
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.secondary,
                    foregroundColor: Theme.of(context).colorScheme.onSecondary,
                    padding: const EdgeInsets.all(16),
                    shape: const CircleBorder(),
                  ),
                  child: const Icon(Icons.edit),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    if (_isUpdating) {
      bodyContent = Stack(
        children: <Widget>[
          bodyContent,
          const Positioned.fill(
            child: ColoredBox(
              color: Colors.black12,
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
        ],
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (didPop) return;
        if (!_isUpdating) {
          Navigator.pop(context, _hasBeenUpdated);
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        appBar: AppBar(
          elevation: 0,
          backgroundColor: Colors.transparent,
          iconTheme: IconThemeData(
            color: Theme.of(context).colorScheme.onSurface,
          ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () {
              if (!_isUpdating) {
                Navigator.pop(context, _hasBeenUpdated);
              }
            },
          ),
          actions: <Widget>[
            if (context.watch<SettingsProvider>().aiCategorizerEnabled)
              IconButton(
                icon: const Icon(Icons.auto_awesome),
                tooltip: 'Clasificar con IA',
                onPressed: _isUpdating ? null : _classifyWithAI,
              ),
            IconButton(
              icon: Icon(
                context.watch<SettingsProvider>().hideAmounts
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              tooltip: context.watch<SettingsProvider>().hideAmounts
                  ? 'Mostrar importes'
                  : 'Ocultar importes',
              onPressed: () {
                final SettingsProvider settings = context
                    .read<SettingsProvider>();
                settings.hideAmounts = !settings.hideAmounts;
              },
            ),
          ],
        ),
        body: SafeArea(child: bodyContent),
      ),
    );
  }
}
