import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/home/budgets/budget_bills_helper.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/widgets/category_icon.dart';

class AddEditBudgetDialog extends StatefulWidget {
  final BudgetRead? budget;
  final BudgetLimitRead? limit;
  final DateTime selectedMonth;
  final List<BillRead>? bills;
  final Map<String, BillTargetLink>? billLinks;

  const AddEditBudgetDialog({
    super.key,
    this.budget,
    this.limit,
    required this.selectedMonth,
    this.bills,
    this.billLinks,
  });

  static Future<bool?> show(
    BuildContext context, {
    BudgetRead? budget,
    BudgetLimitRead? limit,
    required DateTime selectedMonth,
    List<BillRead>? bills,
    Map<String, BillTargetLink>? billLinks,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AddEditBudgetDialog(
        budget: budget,
        limit: limit,
        selectedMonth: selectedMonth,
        bills: bills,
        billLinks: billLinks,
      ),
    );
  }

  @override
  State<AddEditBudgetDialog> createState() => _AddEditBudgetDialogState();
}

class _AddEditBudgetDialogState extends State<AddEditBudgetDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _amountController;
  bool _autoRenew = true;
  bool _isSaving = false;

  List<BillRead> _bills = <BillRead>[];
  Map<String, BillTargetLink> _billLinks = <String, BillTargetLink>{};

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.budget?.attributes.name ?? '',
    );

    double initialAmount = 0.0;
    if (widget.limit != null) {
      initialAmount =
          double.tryParse(widget.limit?.attributes.amount ?? '') ?? 0.0;
    } else if (widget.budget?.attributes.autoBudgetAmount != null) {
      initialAmount =
          double.tryParse(widget.budget!.attributes.autoBudgetAmount!) ?? 0.0;
    }

    _amountController = TextEditingController(
      text: initialAmount > 0 ? formatBudgetInputAmount(initialAmount) : '',
    );

    _autoRenew =
        widget.budget == null ||
        widget.budget?.attributes.autoBudgetType != AutoBudgetType.none;

    if (widget.bills != null) {
      _bills = widget.bills!;
      _billLinks = widget.billLinks ?? readCachedBillTargetLinks();
    } else {
      _billLinks = readCachedBillTargetLinks();
      _loadBillsLazily();
    }
  }

  Future<void> _loadBillsLazily() async {
    try {
      final FireflyService ff = context.read<FireflyService>();
      final List<BillRead> bills = await fetchBillsForMonth(
        ff.api,
        month: widget.selectedMonth,
        currencyId: ff.defaultCurrency.id,
      );
      if (!mounted) return;
      setState(() => _bills = bills);
      final Map<String, BillTargetLink> links = await fetchBillTargetLinks(
        ff.api,
        bills,
      );
      if (mounted) {
        setState(() => _billLinks = links);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isSaving = true;
    });

    final FireflyService ff = context.read<FireflyService>();
    final FireflyIii api = ff.api;
    final CurrencyRead currency = ff.defaultCurrency;

    final String name = _nameController.text.trim();
    final double amount =
        double.tryParse(_amountController.text.replaceAll(',', '.')) ?? 0.0;

    final DateTime startOfMonth = DateTime(
      widget.selectedMonth.year,
      widget.selectedMonth.month,
      1,
    );
    final DateTime endOfMonth = DateTime(
      widget.selectedMonth.year,
      widget.selectedMonth.month + 1,
      0,
    );

    try {
      String budgetId;
      if (widget.budget != null) {
        budgetId = widget.budget!.id;
        await api.v1BudgetsIdPut(
          id: budgetId,
          body: BudgetUpdate(
            name: name,
            autoBudgetType: _autoRenew
                ? AutoBudgetType.reset
                : AutoBudgetType.none,
            autoBudgetPeriod: _autoRenew ? AutoBudgetPeriod.monthly : null,
            autoBudgetAmount: _autoRenew ? amount.toStringAsFixed(2) : null,
            autoBudgetCurrencyId: currency.id,
          ),
        );
      } else {
        final Response<BudgetSingle> resp = await api.v1BudgetsPost(
          body: BudgetStore(
            name: name,
            autoBudgetType: _autoRenew
                ? AutoBudgetType.reset
                : AutoBudgetType.none,
            autoBudgetPeriod: _autoRenew ? AutoBudgetPeriod.monthly : null,
            autoBudgetAmount: _autoRenew ? amount.toStringAsFixed(2) : null,
            autoBudgetCurrencyId: currency.id,
          ),
        );
        budgetId = resp.body!.data.id;
      }

      if (widget.limit != null) {
        await api.v1BudgetsIdLimitsLimitIdPut(
          id: budgetId,
          limitId: widget.limit!.id,
          body: BudgetLimitUpdate(
            start: startOfMonth,
            end: endOfMonth,
            amount: amount.toStringAsFixed(2),
            currencyId: currency.id,
          ),
        );
      } else {
        await api.v1BudgetsIdLimitsPost(
          id: budgetId,
          body: BudgetLimitStore(
            start: startOfMonth,
            end: endOfMonth,
            amount: amount.toStringAsFixed(2),
            currencyId: currency.id,
          ),
        );
      }

      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al guardar presupuesto: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  void _applySuggestedAmount(double value) {
    _amountController.text = formatBudgetInputAmount(value);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final bool isEditing = widget.budget != null;
    final ColorScheme cs = Theme.of(context).colorScheme;
    final CurrencyRead currency = context
        .read<FireflyService>()
        .defaultCurrency;
    final String monthName = DateFormat(
      'MMMM yyyy',
      'es_ES',
    ).format(widget.selectedMonth);

    final BudgetBillsSummary billsSummary = computeSingleBudgetBillsSummary(
      budgetName: _nameController.text,
      bills: _bills,
      linksByBillId: _billLinks,
    );

    return AlertDialog(
      title: Text(isEditing ? 'Editar presupuesto' : 'Nuevo presupuesto'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (_nameController.text.isNotEmpty) ...<Widget>[
                Center(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: CategoryIconWidget(
                      icon: CategoryIcon.forName(_nameController.text),
                      color: FtColors.categoryColor(
                        _nameController.text,
                        context: context,
                      ),
                      size: 32,
                      padding: 14,
                    ),
                  ),
                ),
              ],
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Nombre / Categoría',
                  hintText: 'ej. Supermercado, Ocio...',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.label_outline),
                ),
                validator: (String? val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Introduce un nombre';
                  }
                  return null;
                },
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _amountController,
                decoration: InputDecoration(
                  labelText: 'Límite mensual (${currency.attributes.symbol})',
                  hintText: 'ej. 200',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.euro),
                  helperText: 'Límite para $monthName',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (String? val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Introduce un importe';
                  }
                  final double? numVal = double.tryParse(
                    val.replaceAll(',', '.'),
                  );
                  if (numVal == null || numVal <= 0) {
                    return 'Introduce un importe positivo';
                  }
                  return null;
                },
              ),
              if (!billsSummary.isEmpty) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: cs.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Icon(
                            Icons.event_repeat_rounded,
                            size: 16,
                            color: FtColors.primaryOf(context),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Facturas asociadas (${billsSummary.bills.length})',
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: FtColors.primaryOf(context),
                                  ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        billsSummary.bills
                            .map((BillRead b) => b.attributes.name ?? 'Factura')
                            .take(4)
                            .join(', '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: <Widget>[
                          if (billsSummary.monthlyEquivTotal > 0)
                            ActionChip(
                              visualDensity: VisualDensity.compact,
                              avatar: const Icon(
                                Icons.calendar_month_outlined,
                                size: 16,
                              ),
                              label: Text(
                                'Mensual: ${currency.fmt(billsSummary.monthlyEquivTotal, context: context)}',
                              ),
                              onPressed: _isSaving
                                  ? null
                                  : () => _applySuggestedAmount(
                                      billsSummary.monthlyEquivTotal,
                                    ),
                            ),
                          if (billsSummary.periodExpectedTotal > 0 &&
                              (billsSummary.periodExpectedTotal -
                                          billsSummary.monthlyEquivTotal)
                                      .abs() >
                                  0.01)
                            ActionChip(
                              visualDensity: VisualDensity.compact,
                              avatar: const Icon(
                                Icons.today_outlined,
                                size: 16,
                              ),
                              label: Text(
                                'Este mes: ${currency.fmt(billsSummary.periodExpectedTotal, context: context)}',
                              ),
                              onPressed: _isSaving
                                  ? null
                                  : () => _applySuggestedAmount(
                                      billsSummary.periodExpectedTotal,
                                    ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                activeThumbColor: FtColors.coralOf(context),
                title: const Text('Renovación mensual'),
                subtitle: const Text(
                  'Reiniciar este límite automáticamente cada mes',
                  style: TextStyle(fontSize: 12),
                ),
                value: _autoRenew,
                onChanged: (bool val) {
                  setState(() {
                    _autoRenew = val;
                  });
                },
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
          onPressed: _isSaving ? null : _save,
          child: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                )
              : Text(isEditing ? 'Guardar' : 'Crear'),
        ),
      ],
    );
  }
}
