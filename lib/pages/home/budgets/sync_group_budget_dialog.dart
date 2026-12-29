import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/bills/bill_helpers.dart';
import 'package:vibenance/pages/home/budgets/budget_bills_helper.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/widgets/category_icon.dart';

class SyncGroupBudgetResult {
  const SyncGroupBudgetResult({
    required this.createdNew,
    required this.budgetName,
    required this.amount,
  });

  final bool createdNew;
  final String budgetName;
  final double amount;
}

class SyncGroupBudgetDialog extends StatefulWidget {
  const SyncGroupBudgetDialog({
    super.key,
    required this.stats,
    required this.selectedMonth,
    this.initialMetric = BillGroupMetric.monthly,
  });

  final BillGroupStats stats;
  final DateTime selectedMonth;
  final BillGroupMetric initialMetric;

  static Future<SyncGroupBudgetResult?> show(
    BuildContext context, {
    required BillGroupStats stats,
    required DateTime selectedMonth,
    BillGroupMetric initialMetric = BillGroupMetric.monthly,
  }) {
    return showDialog<SyncGroupBudgetResult>(
      context: context,
      builder: (BuildContext ctx) => SyncGroupBudgetDialog(
        stats: stats,
        selectedMonth: selectedMonth,
        initialMetric: initialMetric,
      ),
    );
  }

  @override
  State<SyncGroupBudgetDialog> createState() => _SyncGroupBudgetDialogState();
}

class _SyncGroupBudgetDialogState extends State<SyncGroupBudgetDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _amountController;
  bool _autoRenew = true;
  bool _isSaving = false;
  late bool _usePeriodAmount;

  @override
  void initState() {
    super.initState();
    final String initialName = widget.stats.key == kUngroupedBillKey
        ? ''
        : widget.stats.label;
    _nameController = TextEditingController(text: initialName);

    final bool preferPeriod =
        widget.initialMetric == BillGroupMetric.period &&
        widget.stats.periodTotal > 0;
    _usePeriodAmount = preferPeriod || widget.stats.monthlyEquivTotal <= 0;
    final double initialAmount = _usePeriodAmount
        ? widget.stats.periodTotal
        : widget.stats.monthlyEquivTotal;
    _amountController = TextEditingController(
      text: initialAmount > 0 ? formatBudgetInputAmount(initialAmount) : '',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  void _selectAmount(double value, {required bool isPeriod}) {
    setState(() {
      _usePeriodAmount = isPeriod;
      _amountController.text = formatBudgetInputAmount(value);
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSaving = true);

    final FireflyService ff = context.read<FireflyService>();
    final String budgetName = _nameController.text.trim();
    final double amount =
        double.tryParse(_amountController.text.replaceAll(',', '.')) ?? 0.0;

    try {
      final bool createdNew = await upsertBudgetWithMonthlyLimit(
        api: ff.api,
        currency: ff.defaultCurrency,
        selectedMonth: widget.selectedMonth,
        budgetName: budgetName,
        amount: amount,
        autoRenew: _autoRenew,
      );
      if (mounted) {
        Navigator.pop(
          context,
          SyncGroupBudgetResult(
            createdNew: createdNew,
            budgetName: budgetName,
            amount: amount,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al sincronizar presupuesto: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final CurrencyRead currency = context
        .read<FireflyService>()
        .defaultCurrency;
    final String monthName = DateFormat(
      'MMMM yyyy',
      'es_ES',
    ).format(widget.selectedMonth);
    final BillGroupStats stats = widget.stats;
    final bool hasDistinctPeriod =
        stats.periodTotal > 0 &&
        (stats.periodTotal - stats.monthlyEquivTotal).abs() > 0.01;

    return AlertDialog(
      title: const Text('Sincronizar presupuesto'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  if (_nameController.text.trim().isNotEmpty) ...<Widget>[
                    CategoryIconWidget(
                      icon: CategoryIcon.forName(_nameController.text),
                      color: FtColors.categoryColor(
                        _nameController.text,
                        context: context,
                      ),
                      size: 20,
                      padding: 8,
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Text(
                      '${stats.label} · ${stats.activeCount} ${stats.activeCount == 1 ? 'factura activa' : 'facturas activas'}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Nombre del presupuesto',
                  hintText: 'ej. Suscripciones, Suministros...',
                  helperText: 'Si ya existe, actualiza su límite mensual',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                ),
                onChanged: (_) => setState(() {}),
                validator: (String? val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Introduce un nombre';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _amountController,
                decoration: InputDecoration(
                  labelText: 'Límite mensual (${currency.attributes.symbol})',
                  helperText: 'Límite para $monthName',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.euro),
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (String? val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Introduce un importe';
                  }
                  final double? parsed = double.tryParse(
                    val.replaceAll(',', '.'),
                  );
                  if (parsed == null || parsed <= 0) {
                    return 'Introduce un importe positivo';
                  }
                  return null;
                },
              ),
              if (stats.monthlyEquivTotal > 0 ||
                  stats.periodTotal > 0) ...<Widget>[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: <Widget>[
                    if (stats.monthlyEquivTotal > 0)
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        selected: !_usePeriodAmount,
                        label: Text(
                          'Mensualizado: ${currency.fmt(stats.monthlyEquivTotal, context: context)}',
                        ),
                        onSelected: _isSaving
                            ? null
                            : (_) => _selectAmount(
                                stats.monthlyEquivTotal,
                                isPeriod: false,
                              ),
                      ),
                    if (hasDistinctPeriod)
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        selected: _usePeriodAmount,
                        label: Text(
                          'Este mes: ${currency.fmt(stats.periodTotal, context: context)}',
                        ),
                        onSelected: _isSaving
                            ? null
                            : (_) => _selectAmount(
                                stats.periodTotal,
                                isPeriod: true,
                              ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                activeThumbColor: FtColors.coralOf(context),
                title: const Text('Renovación mensual'),
                subtitle: const Text(
                  'Reiniciar este límite automáticamente cada mes',
                  style: TextStyle(fontSize: 12),
                ),
                value: _autoRenew,
                onChanged: _isSaving
                    ? null
                    : (bool val) => setState(() => _autoRenew = val),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: FtColors.coralOf(context),
          ),
          onPressed: _isSaving ? null : _submit,
          child: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                )
              : const Text('Sincronizar'),
        ),
      ],
    );
  }
}
