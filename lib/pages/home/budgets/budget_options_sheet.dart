import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/bills/bill_helpers.dart';
import 'package:vibenance/pages/bills/billdetails.dart';
import 'package:vibenance/pages/home/budgets/add_edit_budget_dialog.dart';
import 'package:vibenance/pages/home/budgets/budget_bills_helper.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/widgets/category_icon.dart';
import 'package:vibenance/widgets/progress_bar.dart';

class BudgetOptionsSheet extends StatelessWidget {
  final BudgetRead budget;
  final BudgetLimitRead? limit;
  final DateTime selectedMonth;
  final void Function(BudgetRead budget) onOpenTransactions;
  final BudgetBillsSummary billsSummary;
  final List<BillRead>? allBills;
  final Map<String, BillTargetLink>? billLinks;

  const BudgetOptionsSheet({
    super.key,
    required this.budget,
    required this.limit,
    required this.selectedMonth,
    required this.onOpenTransactions,
    this.billsSummary = BudgetBillsSummary.empty,
    this.allBills,
    this.billLinks,
  });

  static Future<bool?> show(
    BuildContext context, {
    required BudgetRead budget,
    required BudgetLimitRead? limit,
    required DateTime selectedMonth,
    required void Function(BudgetRead budget) onOpenTransactions,
    BudgetBillsSummary billsSummary = BudgetBillsSummary.empty,
    List<BillRead>? allBills,
    Map<String, BillTargetLink>? billLinks,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => BudgetOptionsSheet(
        budget: budget,
        limit: limit,
        selectedMonth: selectedMonth,
        onOpenTransactions: onOpenTransactions,
        billsSummary: billsSummary,
        allBills: allBills,
        billLinks: billLinks,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final CurrencyRead currency = context
        .read<FireflyService>()
        .defaultCurrency;
    final String name = budget.attributes.name;
    final IconData icon = CategoryIcon.forName(name);
    final Color catColor = FtColors.categoryColor(name, context: context);

    final double limitAmount = limit != null
        ? (double.tryParse(limit?.attributes.amount ?? '') ?? 0.0)
        : (double.tryParse(budget.attributes.autoBudgetAmount ?? '') ?? 0.0);

    double spentAmount = 0.0;
    if (limit?.attributes.spent?.isNotEmpty ?? false) {
      spentAmount =
          (double.tryParse(limit!.attributes.spent!.first.sum ?? '') ?? 0.0)
              .abs();
    } else if (budget.attributes.spent?.isNotEmpty ?? false) {
      spentAmount =
          (double.tryParse(budget.attributes.spent!.first.sum ?? '') ?? 0.0)
              .abs();
    }

    final double pendingBillsAmount = billsSummary.pendingAmount;
    final double projectedSpent = spentAmount + pendingBillsAmount;
    final double progress = limitAmount > 0 ? (spentAmount / limitAmount) : 0.0;
    final double committedProgress = limitAmount > 0
        ? (pendingBillsAmount / limitAmount)
        : 0.0;
    final bool isOver = spentAmount > limitAmount;
    final bool isProjectedOver = projectedSpent > limitAmount;
    final double realRemaining = limitAmount - projectedSpent;

    Color barColor;
    if (progress <= 0.75) {
      barColor = Colors.green;
    } else if (progress <= 1.0) {
      barColor = Colors.orange;
    } else {
      barColor = FtColors.coralOf(context);
    }

    final String monthName = DateFormat(
      'MMMM yyyy',
      'es_ES',
    ).format(selectedMonth);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // Drag handle
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 20),
              decoration: BoxDecoration(
                color: cs.onSurfaceVariant.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            // Header info
            Row(
              children: <Widget>[
                CategoryIconWidget(
                  icon: icon,
                  color: catColor,
                  size: 28,
                  padding: 12,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        name,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        monthName,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Text(
                      isOver
                          ? '+${currency.fmt(spentAmount - limitAmount, context: context)}'
                          : currency.fmt(
                              limitAmount - spentAmount,
                              context: context,
                            ),
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        color: isOver ? FtColors.coralOf(context) : null,
                      ),
                    ),
                    Text(
                      isOver ? 'Excedido' : 'Restante',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            // Progress bar (gastado + comprometido en facturas)
            ProgressBar(
              progress: progress,
              secondaryProgress: committedProgress,
              color: barColor,
              secondaryColor: FtColors.warningOf(
                context,
              ).withValues(alpha: 0.55),
              height: 7,
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  'Gastado: ${currency.fmt(spentAmount, context: context)}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                Text(
                  'Límite: ${currency.fmt(limitAmount, context: context)} (${(progress * 100).toStringAsFixed(0)}%)',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
            if (billsSummary.hasPending) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.event_repeat_rounded,
                      size: 16,
                      color: FtColors.warningOf(context),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Comprometido en facturas: ${currency.fmt(pendingBillsAmount, context: context)}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      isProjectedOver
                          ? 'Prev. +${currency.fmt(realRemaining.abs(), context: context)}'
                          : 'Libre real: ${currency.fmt(realRemaining, context: context)}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isProjectedOver
                            ? FtColors.coralOf(context)
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (!billsSummary.isEmpty) ...<Widget>[
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'FACTURAS ASOCIADAS (${billsSummary.bills.length}) · ~${currency.fmt(billsSummary.monthlyEquivTotal, context: context)}/mes',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    letterSpacing: 0.7,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  children: <Widget>[
                    for (
                      int i = 0;
                      i < billsSummary.bills.length;
                      i++
                    ) ...<Widget>[
                      if (i > 0)
                        const Divider(height: 1, indent: 12, endIndent: 12),
                      _buildLinkedBillTile(
                        context,
                        bill: billsSummary.bills[i],
                        currency: currency,
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const Divider(height: 28),
            // Action list
            ListTile(
              leading: const Icon(Icons.receipt_long_outlined),
              title: const Text('Ver movimientos'),
              subtitle: const Text(
                'Consultar gastos asignados a este presupuesto',
              ),
              onTap: () {
                Navigator.pop(context);
                onOpenTransactions(budget);
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Editar presupuesto y límite'),
              subtitle: const Text('Cambiar el importe mensual o nombre'),
              onTap: () async {
                final bool? updated = await AddEditBudgetDialog.show(
                  context,
                  budget: budget,
                  limit: limit,
                  selectedMonth: selectedMonth,
                  bills: allBills,
                  billLinks: billLinks,
                );
                if ((updated ?? false) && context.mounted) {
                  Navigator.pop(context, true);
                }
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: cs.error),
              title: Text(
                'Eliminar presupuesto',
                style: TextStyle(color: cs.error),
              ),
              subtitle: const Text('Borra el presupuesto de Firefly III'),
              onTap: () async {
                final bool? confirmed = await showDialog<bool>(
                  context: context,
                  builder: (BuildContext ctx) => AlertDialog(
                    title: const Text('¿Eliminar presupuesto?'),
                    content: Text(
                      'Se eliminará el presupuesto "$name" y sus límites asociados.',
                    ),
                    actions: <Widget>[
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancelar'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: cs.error,
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Eliminar'),
                      ),
                    ],
                  ),
                );

                if ((confirmed ?? false) && context.mounted) {
                  try {
                    await context.read<FireflyService>().api.v1BudgetsIdDelete(
                      id: budget.id,
                    );
                    if (context.mounted) {
                      Navigator.pop(context, true);
                    }
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Error al eliminar: $e')),
                      );
                    }
                  }
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLinkedBillTile(
    BuildContext context, {
    required BillRead bill,
    required CurrencyRead currency,
  }) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final BillPeriodStatus status = billPeriodStatus(bill);
    final (String badge, Color badgeColor) = switch (status) {
      BillPeriodStatus.paid => ('Pagada', FtColors.incomeOf(context)),
      BillPeriodStatus.dueSoon ||
      BillPeriodStatus.expected => ('Pendiente', FtColors.warningOf(context)),
      BillPeriodStatus.notExpected => ('Otro mes', cs.onSurfaceVariant),
      BillPeriodStatus.inactive => ('Pausada', cs.onSurfaceVariant),
    };
    final double displayAmount = status == BillPeriodStatus.paid
        ? billPaidAmountInPeriod(bill)
        : billAverageAmount(bill);

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () async {
        final bool? changed = await Navigator.push<bool>(
          context,
          MaterialPageRoute<bool>(
            builder: (BuildContext ctx) => BillDetails(bill: bill),
          ),
        );
        if ((changed ?? false) && context.mounted) {
          Navigator.pop(context, true);
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: <Widget>[
            Icon(Icons.event_repeat_rounded, size: 16, color: badgeColor),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    bill.attributes.name ?? 'Factura',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '$badge · ${billFrequencyLabel(bill.attributes.repeatFreq, skip: bill.attributes.skip ?? 0)}',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              currency.fmt(displayAmount, context: context),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: cs.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
