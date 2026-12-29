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

/// Diálogo para crear una regla de vinculación automática para una factura.
class BillRuleCreateDialog extends StatefulWidget {
  const BillRuleCreateDialog({super.key, required this.bill});

  final BillRead bill;

  @override
  State<BillRuleCreateDialog> createState() => _BillRuleCreateDialogState();
}

class _BillRuleCreateDialogState extends State<BillRuleCreateDialog> {
  final Logger log = Logger('Pages.Bills.RuleCreate');
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  late final TextEditingController _matchController;
  late final TextEditingController _titleController;
  bool _matchDestination = true;
  bool _matchDescription = true;
  bool _includeAmountRange = false;
  bool _triggerRetroactively = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final String name = widget.bill.attributes.name ?? '';
    _matchController = TextEditingController(text: name);
    _titleController = TextEditingController(text: 'Factura: $name');
  }

  @override
  void dispose() {
    _matchController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (!_matchDescription && !_matchDestination) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Activa al menos una condición (descripción o comercio).',
          ),
        ),
      );
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _saving = true);

    try {
      final FireflyIii api = context.read<FireflyService>().api;
      String ruleGroupId = '1';
      final Response<RuleGroupArray> groupsResp = await api.v1RuleGroupsGet();
      if (groupsResp.body != null && groupsResp.body!.data.isNotEmpty) {
        ruleGroupId = groupsResp.body!.data.first.id;
      }

      final String matchText = _matchController.text.trim();
      final String billName = widget.bill.attributes.name ?? matchText;
      final List<RuleTriggerStore> triggers = <RuleTriggerStore>[];
      if (_matchDescription) {
        triggers.add(
          RuleTriggerStore(
            type: RuleTriggerKeyword.descriptionContains,
            value: matchText,
          ),
        );
      }
      if (_matchDestination) {
        triggers.add(
          RuleTriggerStore(
            type: RuleTriggerKeyword.toAccountContains,
            value: matchText,
          ),
        );
      }
      if (_includeAmountRange) {
        final double min = billMinAmount(widget.bill);
        final double max = billMaxAmount(widget.bill);
        if (min > 0) {
          triggers.add(
            RuleTriggerStore(
              type: RuleTriggerKeyword.amountMore,
              value: (min - 0.01).clamp(0, double.infinity).toStringAsFixed(2),
            ),
          );
        }
        if (max > 0) {
          triggers.add(
            RuleTriggerStore(
              type: RuleTriggerKeyword.amountLess,
              value: (max + 0.01).toStringAsFixed(2),
            ),
          );
        }
      }

      // Cuando se restringe por importe, la regla DEBE ser estricta (Y) para no
      // emparejar cualquier gasto del rango sin que coincida el texto.
      final bool strict = _includeAmountRange;
      final Response<RuleSingle> resp = await api.v1RulesPost(
        body: RuleStore(
          title: _titleController.text.trim().isNotEmpty
              ? _titleController.text.trim()
              : 'Factura: $billName',
          ruleGroupId: ruleGroupId,
          trigger: RuleTriggerType.storeJournal,
          strict: strict,
          active: true,
          triggers: triggers,
          actions: <RuleActionStore>[
            RuleActionStore(
              type: RuleActionKeyword.linkToBill,
              value: billName,
            ),
          ],
        ),
      );

      if (!resp.isSuccessful || resp.body == null) {
        throw Exception(
          resp.error ?? 'Error creando regla (${resp.statusCode})',
        );
      }

      final RuleRead created = resp.body!.data;
      if (_triggerRetroactively) {
        final DateTime now = DateTime.now();
        final DateTime start = DateTime(now.year - 1, now.month, now.day);
        final DateFormat fmt = DateFormat('yyyy-MM-dd', 'en_US');
        await api.v1RulesIdTriggerPost(
          id: created.id,
          start: fmt.format(start),
          end: fmt.format(now),
        );
      }

      if (mounted) {
        Navigator.of(context).pop(created);
      }
    } catch (e, stackTrace) {
      log.severe('Error creating bill rule', e, stackTrace);
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al crear regla: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(
            Icons.auto_fix_high_outlined,
            color: FtColors.primaryOf(context),
          ),
          const SizedBox(width: 10),
          const Expanded(child: Text('Nueva regla automática')),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                TextFormField(
                  controller: _titleController,
                  decoration: const InputDecoration(
                    labelText: 'Título de la regla',
                    prefixIcon: Icon(Icons.title_outlined),
                  ),
                  validator: (String? v) => (v == null || v.trim().isEmpty)
                      ? 'Introduce un título'
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _matchController,
                  decoration: const InputDecoration(
                    labelText: 'Texto a buscar',
                    hintText: 'Ej. NETFLIX, IBERDROLA, DIGI...',
                    prefixIcon: Icon(Icons.search),
                  ),
                  validator: (String? v) => (v == null || v.trim().isEmpty)
                      ? 'Introduce un texto'
                      : null,
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Descripción contiene el texto'),
                  value: _matchDescription,
                  onChanged: (bool? v) =>
                      setState(() => _matchDescription = v ?? true),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Cuenta de gasto / comercio contiene'),
                  value: _matchDestination,
                  onChanged: (bool? v) =>
                      setState(() => _matchDestination = v ?? true),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Restringir al rango de importe'),
                  subtitle: const Text(
                    'Exige todas las condiciones marcadas (modo estricto)',
                    style: TextStyle(fontSize: 11),
                  ),
                  value: _includeAmountRange,
                  onChanged: (bool? v) =>
                      setState(() => _includeAmountRange = v ?? false),
                ),
                if (_includeAmountRange &&
                    _matchDescription &&
                    _matchDestination)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      'Aviso: en modo estricto el texto debe aparecer tanto en la descripción como en el comercio. Desmarca uno si solo coincide en un campo.',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: FtColors.warningOf(context),
                      ),
                    ),
                  ),
                const Divider(height: 16),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'Ejecutar sobre movimientos del último año',
                  ),
                  value: _triggerRetroactively,
                  onChanged: (bool? v) =>
                      setState(() => _triggerRetroactively = v ?? true),
                ),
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
              : const Text('Crear regla'),
        ),
      ],
    );
  }
}
