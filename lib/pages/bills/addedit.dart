import 'dart:convert';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/generated/l10n/app_localizations.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/bills/bill_helpers.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/widgets/input_number.dart';

/// Borrador inicial para crear una factura pre-rellenada (p. ej. desde un
/// movimiento existente).
class BillInitialDraft {
  const BillInitialDraft({
    this.name = '',
    this.amount,
    this.date,
    this.currencyId,
    this.currencyCode,
    this.ruleMatchText,
    this.enableAutoRule = false,
  });

  final String name;
  final double? amount;
  final DateTime? date;
  final String? currencyId;
  final String? currencyCode;
  final String? ruleMatchText;
  final bool enableAutoRule;
}

/// Diálogo Material 3 Tonal para crear o editar una factura (Bill) de Firefly III.
class BillAddEditDialog extends StatefulWidget {
  const BillAddEditDialog({super.key, this.bill, this.initialDraft});

  /// Si es `null`, se crea una nueva factura; si no, se edita la existente.
  final BillRead? bill;

  /// Datos sugeridos al crear una factura nueva (p. ej. a partir de un gasto).
  final BillInitialDraft? initialDraft;

  @override
  State<BillAddEditDialog> createState() => _BillAddEditDialogState();
}

class _BillAddEditDialogState extends State<BillAddEditDialog> {
  final Logger log = Logger('Pages.Bills.AddEdit');
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameController;
  late final TextEditingController _amountMinController;
  late final TextEditingController _amountMaxController;
  late final TextEditingController _groupController;
  late final TextEditingController _notesController;
  late final TextEditingController _ruleMatchController;

  late DateTime _date;
  DateTime? _endDate;
  DateTime? _extensionDate;
  bool _hadInitialEndDate = false;
  bool _hadInitialExtensionDate = false;
  BillRepeatFrequency _repeatFreq = BillRepeatFrequency.monthly;
  int _skip = 0;
  bool _active = true;
  bool _fixedAmount = true;

  // Creación opcional de regla automática al crear la factura
  bool _createAutoRule = false;
  bool _triggerRuleRetroactively = true;
  bool _ruleMatchEditedManually = false;

  List<CurrencyRead> _currencies = <CurrencyRead>[];
  CurrencyRead? _selectedCurrency;
  List<String> _availableGroups = <String>[];
  bool _loadingOptions = true;
  bool _saving = false;

  bool get _isEditing => widget.bill != null;

  static const List<BillRepeatFrequency> _frequencies = <BillRepeatFrequency>[
    BillRepeatFrequency.weekly,
    BillRepeatFrequency.monthly,
    BillRepeatFrequency.quarterly,
    BillRepeatFrequency.halfYear,
    BillRepeatFrequency.yearly,
  ];

  @override
  void initState() {
    super.initState();
    final BillProperties? attr = widget.bill?.attributes;
    final BillInitialDraft? draft = _isEditing ? null : widget.initialDraft;

    final double minVal = double.tryParse(attr?.amountMin ?? '') ?? 0.0;
    final double maxVal = double.tryParse(attr?.amountMax ?? '') ?? 0.0;
    _fixedAmount = !_isEditing || (maxVal - minVal).abs() <= 0.005;

    final String initialName = attr?.name ?? draft?.name ?? '';
    final String initialAmount = attr != null
        ? _cleanNumericText(attr.amountMin)
        : (draft?.amount != null && draft!.amount! > 0
              ? _cleanNumericText(draft.amount!.toStringAsFixed(2))
              : '');

    _nameController = TextEditingController(text: initialName);
    _amountMinController = TextEditingController(text: initialAmount);
    _amountMaxController = TextEditingController(
      text: attr != null ? _cleanNumericText(attr.amountMax) : initialAmount,
    );
    _groupController = TextEditingController(
      text: attr?.objectGroupTitle ?? '',
    );
    _notesController = TextEditingController(text: attr?.notes ?? '');
    _ruleMatchController = TextEditingController(
      text: draft?.ruleMatchText ?? initialName,
    );
    if (draft?.enableAutoRule ?? false) {
      _createAutoRule = true;
    }

    _nameController.addListener(() {
      if (!_isEditing && !_ruleMatchEditedManually) {
        _ruleMatchController.text = _nameController.text;
      }
    });

    _date = attr?.date?.toLocal() ?? draft?.date?.toLocal() ?? DateTime.now();
    _endDate = attr?.endDate?.toLocal();
    _extensionDate = attr?.extensionDate?.toLocal();
    _hadInitialEndDate = _endDate != null;
    _hadInitialExtensionDate = _extensionDate != null;
    _repeatFreq =
        (attr?.repeatFreq != null &&
            attr!.repeatFreq != BillRepeatFrequency.swaggerGeneratedUnknown)
        ? attr.repeatFreq!
        : BillRepeatFrequency.monthly;
    _skip = (attr?.skip ?? 0).clamp(0, 31);
    _active = attr?.active ?? true;

    _fetchOptions();
  }

  String _cleanNumericText(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final double? val = double.tryParse(raw);
    if (val == null || val <= 0) return '';
    if (val == val.roundToDouble()) return val.toInt().toString();
    return val.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _amountMinController.dispose();
    _amountMaxController.dispose();
    _groupController.dispose();
    _notesController.dispose();
    _ruleMatchController.dispose();
    super.dispose();
  }

  Future<void> _fetchOptions() async {
    try {
      final FireflyService service = context.read<FireflyService>();
      final FireflyIii api = service.api;
      final CurrencyRead defaultCurrency = service.defaultCurrency;

      final (
        Response<CurrencyArray> currResp,
        Response<ObjectGroupArray> grpResp,
      ) = await (
        api.v1CurrenciesGet(limit: 100),
        api.v1ObjectGroupsGet(),
      ).wait;

      final List<CurrencyRead> enabledCurrencies =
          (currResp.body?.data ?? <CurrencyRead>[])
              .where((CurrencyRead c) => c.attributes.enabled ?? true)
              .toList();

      final BillInitialDraft? draft = _isEditing ? null : widget.initialDraft;
      CurrencyRead? chosen = _isEditing
          ? currencyForBill(widget.bill!, defaultCurrency)
          : defaultCurrency;
      if (enabledCurrencies.isNotEmpty) {
        final String? wantId = _isEditing
            ? chosen.id
            : (draft?.currencyId?.isNotEmpty ?? false)
            ? draft!.currencyId
            : chosen.id;
        final String? wantCode = _isEditing
            ? chosen.attributes.code
            : (draft?.currencyCode?.isNotEmpty ?? false)
            ? draft!.currencyCode
            : chosen.attributes.code;
        chosen = enabledCurrencies.firstWhere(
          (CurrencyRead c) =>
              (wantId != null && c.id == wantId) ||
              (wantCode != null && c.attributes.code == wantCode),
          orElse: () => enabledCurrencies.first,
        );
      }

      final List<String> groups =
          (grpResp.body?.data ?? <ObjectGroupRead>[])
              .map((ObjectGroupRead g) => g.attributes.title.trim())
              .where((String t) => t.isNotEmpty)
              .toSet()
              .toList()
            ..sort();

      if (mounted) {
        setState(() {
          _currencies = enabledCurrencies;
          _selectedCurrency = chosen;
          _availableGroups = groups;
          _loadingOptions = false;
        });
      }
    } catch (e, stackTrace) {
      log.warning('Error loading bill options: $e', e, stackTrace);
      if (mounted) {
        setState(() {
          _selectedCurrency = context.read<FireflyService>().defaultCurrency;
          _loadingOptions = false;
        });
      }
    }
  }

  Future<void> _pickDate({required String field}) async {
    final DateTime firstDate = field == 'start'
        ? DateTime(1970, 1, 3)
        : _date.add(const Duration(days: 1));
    final DateTime initial = switch (field) {
      'start' => _date,
      'end' => _endDate ?? _date.add(const Duration(days: 365)),
      _ => _extensionDate ?? _date.add(const Duration(days: 365)),
    };
    final DateTime safeInitial = initial.isBefore(firstDate)
        ? firstDate
        : initial;

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: safeInitial,
      firstDate: firstDate,
      lastDate: DateTime(2038, 1, 16),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (field == 'start') {
        _date = picked;
        if (_endDate != null && !_endDate!.isAfter(_date)) {
          _endDate = null;
        }
        if (_extensionDate != null && !_extensionDate!.isAfter(_date)) {
          _extensionDate = null;
        }
      } else if (field == 'end') {
        _endDate = picked;
      } else {
        _extensionDate = picked;
      }
    });
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final FireflyService service = context.read<FireflyService>();
    final CurrencyRead activeCurrency =
        _selectedCurrency ?? service.defaultCurrency;
    final int decimals = activeCurrency.attributes.decimalPlaces ?? 2;

    final double minVal = NumberInput.evaluateAndUpdate(
      _amountMinController,
      decimals: decimals,
    );
    final double maxVal = _fixedAmount
        ? minVal
        : NumberInput.evaluateAndUpdate(
            _amountMaxController,
            decimals: decimals,
          );

    if (minVal <= 0 || maxVal <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('El importe debe ser mayor que 0.')),
      );
      return;
    }
    if (minVal > maxVal) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('El importe mínimo no puede ser superior al máximo.'),
        ),
      );
      return;
    }
    if (_endDate != null && !_endDate!.isAfter(_date)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'La fecha de fin debe ser posterior a la fecha de inicio.',
          ),
        ),
      );
      return;
    }
    if (_extensionDate != null && !_extensionDate!.isAfter(_date)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'La fecha de renovación debe ser posterior a la fecha de inicio.',
          ),
        ),
      );
      return;
    }
    if (!_isEditing &&
        _createAutoRule &&
        _ruleMatchController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Introduce un texto de coincidencia para la regla automática.',
          ),
        ),
      );
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _saving = true);

    try {
      final AuthUser? user = service.user;
      if (user == null) {
        throw Exception('No hay sesión activa.');
      }

      final bool wantClearEnd =
          _isEditing && _hadInitialEndDate && _endDate == null;
      final bool wantClearExt =
          _isEditing && _hadInitialExtensionDate && _extensionDate == null;

      Map<String, dynamic> buildPayload({required bool includeClearDates}) =>
          buildBillApiPayload(
            isEditing: _isEditing,
            name: _nameController.text,
            amountMin: minVal,
            amountMax: maxVal,
            date: _date,
            repeatFreq: _repeatFreq,
            decimals: decimals,
            skip: _skip,
            active: _active,
            endDate: _endDate,
            extensionDate: _extensionDate,
            clearEndDate: includeClearDates && wantClearEnd,
            clearExtensionDate: includeClearDates && wantClearExt,
            currencyId: activeCurrency.id,
            currencyCode: activeCurrency.attributes.code,
            notes: _notesController.text,
            objectGroupTitle: _groupController.text,
          );

      final Uri uri = _isEditing
          ? user.host.replace(
              pathSegments: <String>[
                ...user.host.pathSegments,
                'v1',
                'bills',
                widget.bill!.id,
              ],
            )
          : user.host.replace(
              pathSegments: <String>[...user.host.pathSegments, 'v1', 'bills'],
            );

      final http.Client client = httpClient;
      http.Response resp;
      bool dateClearBlockedByApi = false;
      try {
        resp = _isEditing
            ? await client.put(
                uri,
                headers: user.headers(),
                body: json.encode(buildPayload(includeClearDates: true)),
              )
            : await client.post(
                uri,
                headers: user.headers(),
                body: json.encode(buildPayload(includeClearDates: false)),
              );

        if (_isEditing &&
            (wantClearEnd || wantClearExt) &&
            resp.statusCode == 422 &&
            isFireflyBillDateClearError(resp.body)) {
          dateClearBlockedByApi = true;
          resp = await client.put(
            uri,
            headers: user.headers(),
            body: json.encode(buildPayload(includeClearDates: false)),
          );
        }
      } finally {
        client.close();
      }

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        final String errorMsg = formatFireflyValidationError(
          resp.body,
          mounted ? S.of(context).errorUnknown : 'Error',
        );
        if (mounted) {
          setState(() => _saving = false);
          await showDialog<void>(
            context: context,
            builder: (BuildContext ctx) => AlertDialog(
              icon: const Icon(Icons.error_outline),
              title: Text(S.of(ctx).generalError),
              content: Text(errorMsg),
              actions: <Widget>[
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(S.of(ctx).generalDismiss),
                ),
              ],
            ),
          );
        }
        return;
      }

      final BillSingle parsed = BillSingle.fromJson(
        json.decode(resp.body) as Map<String, dynamic>,
      );
      final BillRead savedBill = parsed.data;

      if (dateClearBlockedByApi && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 6),
            content: Text(
              'Guardado. La API de Firefly III no permite vaciar fecha de fin/renovación una vez fijada; puedes borrarla desde la web de Firefly III.',
            ),
          ),
        );
      }

      if (!_isEditing && _createAutoRule) {
        await _createMatchingRule(
          api: service.api,
          bill: savedBill,
          matchText: _ruleMatchController.text.trim(),
          triggerRetroactively: _triggerRuleRetroactively,
        );
      }

      if (mounted) {
        Navigator.of(context).pop(savedBill);
      }
    } catch (e, stackTrace) {
      log.severe('Error saving bill', e, stackTrace);
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al guardar: $e')));
      }
    }
  }

  Future<void> _createMatchingRule({
    required FireflyIii api,
    required BillRead bill,
    required String matchText,
    required bool triggerRetroactively,
  }) async {
    try {
      String ruleGroupId = '1';
      final Response<RuleGroupArray> groupsResp = await api.v1RuleGroupsGet();
      if (groupsResp.body != null && groupsResp.body!.data.isNotEmpty) {
        ruleGroupId = groupsResp.body!.data.first.id;
      }
      final String billName = bill.attributes.name ?? matchText;
      final Response<RuleSingle> ruleResp = await api.v1RulesPost(
        body: RuleStore(
          title: 'Factura: $billName',
          ruleGroupId: ruleGroupId,
          trigger: RuleTriggerType.storeJournal,
          strict: false,
          active: true,
          triggers: <RuleTriggerStore>[
            RuleTriggerStore(
              type: RuleTriggerKeyword.descriptionContains,
              value: matchText,
            ),
            RuleTriggerStore(
              type: RuleTriggerKeyword.toAccountContains,
              value: matchText,
            ),
          ],
          actions: <RuleActionStore>[
            RuleActionStore(
              type: RuleActionKeyword.linkToBill,
              value: billName,
            ),
          ],
        ),
      );
      final String? ruleId = ruleResp.body?.data.id;
      if (triggerRetroactively && ruleId != null) {
        final DateTime now = DateTime.now();
        final DateTime start = DateTime(now.year - 1, now.month, now.day);
        final DateFormat fmt = DateFormat('yyyy-MM-dd', 'en_US');
        await api.v1RulesIdTriggerPost(
          id: ruleId,
          start: fmt.format(start),
          end: fmt.format(now),
        );
      }
    } catch (e, stackTrace) {
      log.warning('No se pudo crear la regla automática: $e', e, stackTrace);
    }
  }

  @override
  Widget build(BuildContext context) {
    final CurrencyRead currency =
        _selectedCurrency ?? context.read<FireflyService>().defaultCurrency;
    final int decimals = currency.attributes.decimalPlaces ?? 2;
    final DateFormat dateFmt = DateFormat.yMMMd(
      Localizations.localeOf(context).toString(),
    );
    final ColorScheme cs = Theme.of(context).colorScheme;

    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(Icons.event_repeat_outlined, color: FtColors.primaryOf(context)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(_isEditing ? 'Editar factura' : 'Nueva factura'),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                TextFormField(
                  controller: _nameController,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Nombre',
                    hintText: 'Ej. Netflix, Fibra, Alquiler, Luz...',
                    prefixIcon: Icon(Icons.label_outline),
                  ),
                  validator: (String? v) => (v == null || v.trim().isEmpty)
                      ? 'Introduce un nombre'
                      : null,
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Importe fijo'),
                  subtitle: Text(
                    _fixedAmount
                        ? 'Mismo importe cada período'
                        : 'Rango entre mínimo y máximo (luz, agua...)',
                    style: const TextStyle(fontSize: 12),
                  ),
                  value: _fixedAmount,
                  onChanged: (bool v) {
                    setState(() {
                      _fixedAmount = v;
                      if (!v && _amountMaxController.text.isEmpty) {
                        _amountMaxController.text = _amountMinController.text;
                      }
                    });
                  },
                ),
                const SizedBox(height: 6),
                if (_fixedAmount)
                  NumberInput(
                    controller: _amountMinController,
                    label: 'Importe',
                    hintText: '0.00',
                    decimals: decimals,
                    prefixText: '${currency.attributes.symbol} ',
                  )
                else
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: NumberInput(
                          controller: _amountMinController,
                          label: 'Mínimo',
                          hintText: '0.00',
                          decimals: decimals,
                          prefixText: '${currency.attributes.symbol} ',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: NumberInput(
                          controller: _amountMaxController,
                          label: 'Máximo',
                          hintText: '0.00',
                          decimals: decimals,
                          prefixText: '${currency.attributes.symbol} ',
                        ),
                      ),
                    ],
                  ),
                if (!_isEditing && _currencies.length > 1) ...<Widget>[
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    initialValue: currency.id,
                    decoration: const InputDecoration(
                      labelText: 'Divisa',
                      prefixIcon: Icon(Icons.currency_exchange_outlined),
                    ),
                    items: _currencies
                        .map(
                          (CurrencyRead c) => DropdownMenuItem<String>(
                            value: c.id,
                            child: Text(
                              '${c.attributes.code} (${c.attributes.symbol})',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (String? id) {
                      if (id == null) return;
                      final CurrencyRead found = _currencies.firstWhere(
                        (CurrencyRead c) => c.id == id,
                        orElse: () => currency,
                      );
                      setState(() => _selectedCurrency = found);
                    },
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  'Frecuencia',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _frequencies.map((BillRepeatFrequency f) {
                    final bool selected = _repeatFreq == f;
                    return ChoiceChip(
                      selected: selected,
                      label: Text(billFrequencyShortLabel(f)),
                      onSelected: (_) => setState(() => _repeatFreq = f),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Saltar ciclos',
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            billFrequencyLabel(_repeatFreq, skip: _skip),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    IconButton.outlined(
                      visualDensity: VisualDensity.compact,
                      onPressed: _skip > 0
                          ? () => setState(() => _skip--)
                          : null,
                      icon: const Icon(Icons.remove, size: 18),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        '$_skip',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                    ),
                    IconButton.outlined(
                      visualDensity: VisualDensity.compact,
                      onPressed: _skip < 31
                          ? () => setState(() => _skip++)
                          : null,
                      icon: const Icon(Icons.add, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Fecha de inicio',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _pickDate(field: 'start'),
                        icon: const Icon(
                          Icons.calendar_today_outlined,
                          size: 16,
                        ),
                        label: Text(
                          'Inicio: ${dateFmt.format(_date)}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Theme(
                  data: Theme.of(
                    context,
                  ).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 4),
                    initiallyExpanded:
                        _endDate != null || _extensionDate != null,
                    title: Text(
                      'Fechas de contrato (opcionales)',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      'El próximo cobro se calcula solo por frecuencia',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _pickDate(field: 'end'),
                              icon: const Icon(
                                Icons.event_busy_outlined,
                                size: 16,
                              ),
                              label: Text(
                                _endDate != null
                                    ? 'Fin contrato: ${dateFmt.format(_endDate!)}'
                                    : 'Sin fecha de fin',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          if (_endDate != null)
                            IconButton(
                              tooltip: 'Quitar fecha de fin',
                              onPressed: () => setState(() => _endDate = null),
                              icon: const Icon(Icons.clear, size: 18),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _pickDate(field: 'extension'),
                              icon: const Icon(
                                Icons.autorenew_outlined,
                                size: 16,
                              ),
                              label: Text(
                                _extensionDate != null
                                    ? 'Aviso renovación/baja: ${dateFmt.format(_extensionDate!)}'
                                    : 'Sin aviso de permanencia',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          if (_extensionDate != null)
                            IconButton(
                              tooltip: 'Quitar aviso de permanencia',
                              onPressed: () =>
                                  setState(() => _extensionDate = null),
                              icon: const Icon(Icons.clear, size: 18),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Solo para avisos antes de renovar o cancelar un contrato (p. ej. seguros). No afecta al calendario de cobros.',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _groupController,
                  decoration: const InputDecoration(
                    labelText: 'Grupo (opcional)',
                    hintText: 'Ej. Hogar, Suscripciones, Seguros...',
                    prefixIcon: Icon(Icons.folder_outlined),
                  ),
                ),
                if (_loadingOptions)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: LinearProgressIndicator(minHeight: 2),
                  )
                else if (_availableGroups.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: _availableGroups.map((String g) {
                      return ActionChip(
                        label: Text(g, style: const TextStyle(fontSize: 12)),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() {
                          _groupController.text = g;
                        }),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 14),
                TextFormField(
                  controller: _notesController,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Notas (opcional)',
                    prefixIcon: Icon(Icons.notes_outlined),
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Factura activa'),
                  subtitle: const Text(
                    'Las facturas inactivas no cuentan en el resumen mensual',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: _active,
                  onChanged: (bool v) => setState(() => _active = v),
                ),
                if (!_isEditing) ...<Widget>[
                  const Divider(height: 20),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Crear regla automática'),
                    subtitle: const Text(
                      'Vincula automáticamente movimientos futuros y pasados',
                      style: TextStyle(fontSize: 12),
                    ),
                    value: _createAutoRule,
                    onChanged: (bool v) => setState(() => _createAutoRule = v),
                  ),
                  if (_createAutoRule) ...<Widget>[
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _ruleMatchController,
                      onChanged: (_) => _ruleMatchEditedManually = true,
                      decoration: const InputDecoration(
                        labelText: 'Texto en descripción o comercio',
                        hintText: 'Ej. NETFLIX, ENDESA, DIGI...',
                        prefixIcon: Icon(Icons.auto_fix_high_outlined),
                      ),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text(
                        'Aplicar a movimientos del último año',
                        style: TextStyle(fontSize: 13),
                      ),
                      value: _triggerRuleRetroactively,
                      onChanged: (bool? v) =>
                          setState(() => _triggerRuleRetroactively = v ?? true),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(MaterialLocalizations.of(context).saveButtonLabel),
        ),
      ],
    );
  }
}

/// Resultado devuelto por [BillRuleDialog] al guardar o eliminar una regla.
class BillRuleDialogResult {
  const BillRuleDialogResult({this.rule, this.deleted = false});

  const BillRuleDialogResult.deleted() : rule = null, deleted = true;

  final RuleRead? rule;
  final bool deleted;
}

class _RuleTriggerDraft {
  _RuleTriggerDraft({
    required this.type,
    String initialValue = '',
    this.prohibited = false,
    this.active = true,
    this.stopProcessing = false,
  }) : controller = TextEditingController(text: initialValue);

  RuleTriggerKeyword type;
  final TextEditingController controller;
  bool prohibited;
  bool active;
  bool stopProcessing;

  void dispose() => controller.dispose();
}

/// Diálogo para crear, editar o eliminar una regla automática vinculada a una factura.
class BillRuleDialog extends StatefulWidget {
  const BillRuleDialog({super.key, required this.bill, this.rule});

  final BillRead bill;

  /// Si es `null`, crea una regla nueva; si no, edita la existente.
  final RuleRead? rule;

  @override
  State<BillRuleDialog> createState() => _BillRuleDialogState();
}

class _BillRuleDialogState extends State<BillRuleDialog> {
  static const List<RuleTriggerKeyword> _commonTriggerTypes =
      <RuleTriggerKeyword>[
        RuleTriggerKeyword.descriptionContains,
        RuleTriggerKeyword.descriptionIs,
        RuleTriggerKeyword.descriptionStarts,
        RuleTriggerKeyword.descriptionEnds,
        RuleTriggerKeyword.toAccountContains,
        RuleTriggerKeyword.toAccountIs,
        RuleTriggerKeyword.fromAccountContains,
        RuleTriggerKeyword.fromAccountIs,
        RuleTriggerKeyword.amountMore,
        RuleTriggerKeyword.amountLess,
        RuleTriggerKeyword.amountExactly,
        RuleTriggerKeyword.notesContains,
      ];

  final Logger log = Logger('Pages.Bills.RuleDialog');
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  late final TextEditingController _titleController;
  final List<_RuleTriggerDraft> _triggers = <_RuleTriggerDraft>[];
  bool _strict = false;
  bool _active = true;
  bool _triggerRetroactively = true;
  bool _saving = false;

  bool get _isEditing => widget.rule != null;

  @override
  void initState() {
    super.initState();
    final RuleRead? existing = widget.rule;
    if (existing != null) {
      final Rule attr = existing.attributes;
      _titleController = TextEditingController(text: attr.title);
      _strict = attr.strict ?? true;
      _active = attr.active ?? true;
      _triggerRetroactively = false;
      for (final RuleTrigger t in attr.triggers) {
        _triggers.add(
          _RuleTriggerDraft(
            type: t.type,
            initialValue: t.value,
            prohibited: t.prohibited ?? false,
            active: t.active ?? true,
            stopProcessing: t.stopProcessing ?? false,
          ),
        );
      }
    } else {
      final String name = widget.bill.attributes.name ?? '';
      _titleController = TextEditingController(text: 'Factura: $name');
      _strict = false;
      _active = true;
      _triggerRetroactively = true;
      _triggers.addAll(<_RuleTriggerDraft>[
        _RuleTriggerDraft(
          type: RuleTriggerKeyword.descriptionContains,
          initialValue: name,
        ),
        _RuleTriggerDraft(
          type: RuleTriggerKeyword.toAccountContains,
          initialValue: name,
        ),
      ]);
    }
    if (_triggers.isEmpty) {
      _triggers.add(
        _RuleTriggerDraft(
          type: RuleTriggerKeyword.descriptionContains,
          initialValue: widget.bill.attributes.name ?? '',
        ),
      );
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    for (final _RuleTriggerDraft t in _triggers) {
      t.dispose();
    }
    super.dispose();
  }

  bool get _hasAmountTrigger =>
      _triggers.any((_RuleTriggerDraft t) => isAmountRuleTrigger(t.type));

  bool get _hasSameTextInDescAndMerchant {
    String? desc;
    String? dest;
    for (final _RuleTriggerDraft t in _triggers) {
      final String v = t.controller.text.trim().toLowerCase();
      if (v.isEmpty) continue;
      if (t.type == RuleTriggerKeyword.descriptionContains) desc = v;
      if (t.type == RuleTriggerKeyword.toAccountContains) dest = v;
    }
    return desc != null && dest != null && desc == dest;
  }

  void _addTrigger() {
    final bool hasDesc = _triggers.any(
      (_RuleTriggerDraft t) =>
          t.type == RuleTriggerKeyword.descriptionContains ||
          t.type == RuleTriggerKeyword.descriptionIs,
    );
    setState(() {
      _triggers.add(
        _RuleTriggerDraft(
          type: hasDesc
              ? RuleTriggerKeyword.toAccountContains
              : RuleTriggerKeyword.descriptionContains,
        ),
      );
    });
  }

  void _addBillAmountRange() {
    final double min = billMinAmount(widget.bill);
    final double max = billMaxAmount(widget.bill);
    if (min <= 0 && max <= 0) return;
    setState(() {
      if (min > 0) {
        _triggers.add(
          _RuleTriggerDraft(
            type: RuleTriggerKeyword.amountMore,
            initialValue: (min - 0.01)
                .clamp(0, double.infinity)
                .toStringAsFixed(2),
          ),
        );
      }
      if (max > 0) {
        _triggers.add(
          _RuleTriggerDraft(
            type: RuleTriggerKeyword.amountLess,
            initialValue: (max + 0.01).toStringAsFixed(2),
          ),
        );
      }
      // Al restringir por importe, el modo estricto (Y) evita emparejar gastos
      // ajenos solo por importe.
      _strict = true;
    });
  }

  void _removeTrigger(int index) {
    if (_triggers.length <= 1) return;
    setState(() {
      final _RuleTriggerDraft removed = _triggers.removeAt(index);
      removed.dispose();
    });
  }

  Future<void> _deleteRule() async {
    final RuleRead? existing = widget.rule;
    if (existing == null || _saving) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        icon: const Icon(Icons.delete_outline),
        title: const Text('Eliminar regla'),
        content: Text(
          '¿Seguro que quieres eliminar "${existing.attributes.title}"? '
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

    setState(() => _saving = true);
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final Response<dynamic> resp = await api.v1RulesIdDelete(id: existing.id);
      if (resp.isSuccessful && mounted) {
        Navigator.of(context).pop(const BillRuleDialogResult.deleted());
      } else if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('No se pudo eliminar la regla (${resp.statusCode})'),
          ),
        );
      }
    } catch (e, stackTrace) {
      log.severe('Error deleting bill rule', e, stackTrace);
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al eliminar regla: $e')));
      }
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_triggers.isEmpty) return;

    FocusScope.of(context).unfocus();
    setState(() => _saving = true);

    try {
      final FireflyService service = context.read<FireflyService>();
      final AuthUser? user = service.user;
      if (user == null) {
        throw Exception('No hay sesión activa.');
      }

      String ruleGroupId = widget.rule?.attributes.ruleGroupId ?? '1';
      if (!_isEditing) {
        final Response<RuleGroupArray> groupsResp = await service.api
            .v1RuleGroupsGet();
        if (groupsResp.body != null && groupsResp.body!.data.isNotEmpty) {
          ruleGroupId = groupsResp.body!.data.first.id;
        }
      }

      final String billName = widget.bill.attributes.name ?? '';
      final List<Map<String, dynamic>> triggerPayloads = <Map<String, dynamic>>[
        for (final _RuleTriggerDraft t in _triggers)
          <String, dynamic>{
            'type': t.type.value ?? 'description_contains',
            'value': normalizeRuleTriggerValue(t.type, t.controller.text),
            'active': t.active,
            'prohibited': t.prohibited,
            'stop_processing': t.stopProcessing,
          },
      ];

      if (triggerPayloads.every(
        (Map<String, dynamic> t) => t['active'] != true,
      )) {
        triggerPayloads.first['active'] = true;
      }

      final List<Map<String, dynamic>> actionPayloads =
          <Map<String, dynamic>>[];
      if (_isEditing && widget.rule!.attributes.actions.isNotEmpty) {
        for (final RuleAction a in widget.rule!.attributes.actions) {
          actionPayloads.add(<String, dynamic>{
            'type': a.type.value ?? 'link_to_bill',
            'value': a.value ?? billName,
            'active': a.active ?? true,
            'stop_processing': a.stopProcessing ?? false,
          });
        }
      }
      if (actionPayloads.isEmpty) {
        actionPayloads.add(<String, dynamic>{
          'type': 'link_to_bill',
          'value': billName,
          'active': true,
          'stop_processing': false,
        });
      }

      final Map<String, dynamic> payload = buildRuleApiPayload(
        title: _titleController.text.trim().isNotEmpty
            ? _titleController.text.trim()
            : 'Factura: $billName',
        ruleGroupId: ruleGroupId,
        strict: _strict,
        active: _active,
        triggers: triggerPayloads,
        actions: actionPayloads,
        description: widget.rule?.attributes.description,
        triggerEvent: widget.rule?.attributes.trigger.value ?? 'store-journal',
        stopProcessing: widget.rule?.attributes.stopProcessing ?? false,
      );

      final Uri uri = _isEditing
          ? user.host.replace(
              pathSegments: <String>[
                ...user.host.pathSegments,
                'v1',
                'rules',
                widget.rule!.id,
              ],
            )
          : user.host.replace(
              pathSegments: <String>[...user.host.pathSegments, 'v1', 'rules'],
            );

      final http.Client client = httpClient;
      final http.Response resp;
      try {
        resp = _isEditing
            ? await client.put(
                uri,
                headers: user.headers(),
                body: json.encode(payload),
              )
            : await client.post(
                uri,
                headers: user.headers(),
                body: json.encode(payload),
              );
      } finally {
        client.close();
      }

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        final String errorMsg = formatFireflyValidationError(
          resp.body,
          mounted ? S.of(context).errorUnknown : 'Error',
        );
        if (mounted) {
          setState(() => _saving = false);
          await showDialog<void>(
            context: context,
            builder: (BuildContext ctx) => AlertDialog(
              icon: const Icon(Icons.error_outline),
              title: Text(S.of(ctx).generalError),
              content: Text(errorMsg),
              actions: <Widget>[
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(S.of(ctx).generalDismiss),
                ),
              ],
            ),
          );
        }
        return;
      }

      final RuleSingle parsed = RuleSingle.fromJson(
        json.decode(resp.body) as Map<String, dynamic>,
      );
      final RuleRead saved = parsed.data;

      if (_triggerRetroactively) {
        final DateTime now = DateTime.now();
        final DateTime start = DateTime(now.year - 1, now.month, now.day);
        final DateFormat fmt = DateFormat('yyyy-MM-dd', 'en_US');
        await service.api.v1RulesIdTriggerPost(
          id: saved.id,
          start: fmt.format(start),
          end: fmt.format(now),
        );
      }

      if (mounted) {
        Navigator.of(context).pop(BillRuleDialogResult(rule: saved));
      }
    } catch (e, stackTrace) {
      log.severe('Error saving bill rule', e, stackTrace);
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al guardar regla: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool canAddBillRange =
        !_hasAmountTrigger &&
        (billMinAmount(widget.bill) > 0 || billMaxAmount(widget.bill) > 0);

    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(
            Icons.auto_fix_high_outlined,
            color: FtColors.primaryOf(context),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _isEditing ? 'Editar regla automática' : 'Nueva regla automática',
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                TextFormField(
                  controller: _titleController,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Título de la regla',
                    prefixIcon: Icon(Icons.title_outlined),
                    counterText: '',
                  ),
                  validator: (String? v) => (v == null || v.trim().isEmpty)
                      ? 'Introduce un título'
                      : null,
                ),
                if (_isEditing) ...<Widget>[
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('Regla activa'),
                    value: _active,
                    onChanged: _saving
                        ? null
                        : (bool v) => setState(() => _active = v),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  'Coincidencia',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const <ButtonSegment<bool>>[
                      ButtonSegment<bool>(
                        value: false,
                        label: Text('Cualquiera (O)'),
                      ),
                      ButtonSegment<bool>(
                        value: true,
                        label: Text('Todas (Y)'),
                      ),
                    ],
                    selected: <bool>{_strict},
                    onSelectionChanged: _saving
                        ? null
                        : (Set<bool> selection) =>
                              setState(() => _strict = selection.first),
                  ),
                ),
                if (!_strict && _hasAmountTrigger)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Aviso: en modo Cualquiera (O), una condición de importe coincidirá con cualquier gasto en ese rango aunque no coincida el texto. Usa "Todas (Y)".',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: FtColors.warningOf(context),
                      ),
                    ),
                  ),
                if (_strict && _hasSameTextInDescAndMerchant)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Aviso: en modo Todas (Y) el texto debe aparecer tanto en la descripción como en el comercio. Elimina una si solo coincide en un campo.',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: FtColors.warningOf(context),
                      ),
                    ),
                  ),
                const SizedBox(height: 14),
                Text(
                  'Condiciones',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                for (int i = 0; i < _triggers.length; i++)
                  _buildTriggerCard(context, i),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: <Widget>[
                    ActionChip(
                      avatar: const Icon(Icons.add, size: 16),
                      label: const Text('Añadir condición'),
                      onPressed: _saving ? null : _addTrigger,
                    ),
                    if (canAddBillRange)
                      ActionChip(
                        avatar: const Icon(Icons.euro_outlined, size: 16),
                        label: const Text('Rango importe'),
                        onPressed: _saving ? null : _addBillAmountRange,
                      ),
                  ],
                ),
                const Divider(height: 20),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'Ejecutar sobre movimientos del último año',
                  ),
                  value: _triggerRetroactively,
                  onChanged: _saving
                      ? null
                      : (bool? v) =>
                            setState(() => _triggerRetroactively = v ?? false),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: <Widget>[
        if (_isEditing)
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: cs.error),
            onPressed: _saving ? null : _deleteRule,
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('Eliminar'),
          ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(_isEditing ? 'Guardar' : 'Crear regla'),
        ),
      ],
    );
  }

  Widget _buildTriggerCard(BuildContext context, int index) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final _RuleTriggerDraft draft = _triggers[index];
    final List<RuleTriggerKeyword> options = <RuleTriggerKeyword>[
      ..._commonTriggerTypes,
      if (!_commonTriggerTypes.contains(draft.type)) draft.type,
    ];
    final bool needsValue = ruleTriggerNeedsValue(draft.type);
    final bool isAmount = isAmountRuleTrigger(draft.type);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: DropdownButtonFormField<RuleTriggerKeyword>(
                  initialValue: draft.type,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    border: OutlineInputBorder(),
                  ),
                  items: options
                      .map(
                        (RuleTriggerKeyword k) =>
                            DropdownMenuItem<RuleTriggerKeyword>(
                              value: k,
                              child: Text(
                                ruleTriggerLabel(k),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                      )
                      .toList(),
                  onChanged: _saving
                      ? null
                      : (RuleTriggerKeyword? value) {
                          if (value == null) return;
                          setState(() => draft.type = value);
                        },
                ),
              ),
              if (_triggers.length > 1) ...<Widget>[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Quitar condición',
                  visualDensity: VisualDensity.compact,
                  onPressed: _saving ? null : () => _removeTrigger(index),
                  icon: Icon(Icons.close, size: 18, color: cs.onSurfaceVariant),
                ),
              ],
            ],
          ),
          if (needsValue) ...<Widget>[
            const SizedBox(height: 8),
            TextFormField(
              controller: draft.controller,
              keyboardType: isAmount
                  ? const TextInputType.numberWithOptions(decimal: true)
                  : TextInputType.text,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: true,
                labelText: isAmount ? 'Importe' : 'Texto a buscar',
                hintText: isAmount ? 'Ej. 12.99' : 'Ej. NETFLIX, DIGI...',
                border: const OutlineInputBorder(),
              ),
              validator: (String? v) {
                if (!ruleTriggerNeedsValue(draft.type)) return null;
                final String trimmed = (v ?? '').trim();
                if (trimmed.isEmpty) {
                  return isAmount
                      ? 'Introduce un importe'
                      : 'Introduce un texto';
                }
                if (isAmount) {
                  final double? parsed = double.tryParse(
                    trimmed.replaceAll(',', '.'),
                  );
                  if (parsed == null || parsed < 0) {
                    return 'Importe no válido';
                  }
                }
                return null;
              },
            ),
          ],
          if (draft.prohibited) ...<Widget>[
            const SizedBox(height: 6),
            FilterChip(
              label: const Text('Condición negada (NO)'),
              selected: draft.prohibited,
              visualDensity: VisualDensity.compact,
              onSelected: _saving
                  ? null
                  : (bool selected) =>
                        setState(() => draft.prohibited = selected),
            ),
          ],
        ],
      ),
    );
  }
}
