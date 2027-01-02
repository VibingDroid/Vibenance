import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/bills/bill_helpers.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/utils/recurrence_forecast.dart';

enum _RecurrenceEndMode { never, untilDate, count }

/// Diálogo Material 3 Tonal para crear o editar una previsión recurrente
/// (Recurring Transaction) de Firefly III.
class RecurrenceAddEditDialog extends StatefulWidget {
  const RecurrenceAddEditDialog({
    super.key,
    this.recurrence,
    this.initialDraft,
  });

  /// Si es `null`, se crea una nueva; si no, se edita la existente.
  final RecurrenceRead? recurrence;

  /// Borrador sugerido (p. ej. al crear una previsión a partir de un movimiento).
  final RecurrenceInitialDraft? initialDraft;

  @override
  State<RecurrenceAddEditDialog> createState() =>
      _RecurrenceAddEditDialogState();
}

class _RecurrenceAddEditDialogState extends State<RecurrenceAddEditDialog> {
  final Logger log = Logger('Pages.Recurrences.AddEdit');
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  late final TextEditingController _titleController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _amountController;
  late final TextEditingController _nrOfRepsController;
  late final TextEditingController _notesController;

  late RecurrenceTransactionType _type;
  late RecurrenceRepetitionType _repType;
  late int _monthlyDay;
  late int _weeklyDay;
  late int _ndomWeek;
  late int _ndomWeekday;
  late DateTime _yearlyDate;
  late int _skip;
  late int _weekendRule;
  late DateTime _firstDate;
  late _RecurrenceEndMode _endMode;
  DateTime? _repeatUntil;
  late bool _forecastOnly; // true => active: false en Firefly III

  String? _sourceId;
  String? _sourceName;
  String? _destinationId;
  String? _destinationName;
  String? _categoryId;
  String? _budgetId;
  String? _currencyId;

  List<AccountRead> _assetAccounts = <AccountRead>[];
  List<AccountRead> _liabilityAccounts = <AccountRead>[];
  List<AccountRead> _expenseAccounts = <AccountRead>[];
  List<AccountRead> _revenueAccounts = <AccountRead>[];
  List<CategoryRead> _categories = <CategoryRead>[];
  List<BudgetRead> _budgets = <BudgetRead>[];
  List<CurrencyRead> _currencies = <CurrencyRead>[];

  bool _loadingOptions = true;
  bool _saving = false;
  String? _errorBanner;

  bool get _isEditing => widget.recurrence != null;

  static DateTime _tomorrow() {
    final DateTime now = DateTime.now();
    return DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
  }

  @override
  void initState() {
    super.initState();
    final RecurrenceProperties? attr = widget.recurrence?.attributes;
    final RecurrenceTransaction? primaryTx = widget.recurrence != null
        ? recurrencePrimaryTx(widget.recurrence!)
        : null;
    final RecurrenceRepetition? primaryRep =
        (attr?.repetitions != null && attr!.repetitions!.isNotEmpty)
        ? attr.repetitions!.first
        : null;
    final RecurrenceInitialDraft? draft = _isEditing
        ? null
        : widget.initialDraft;

    _type = attr?.type ?? draft?.type ?? RecurrenceTransactionType.withdrawal;
    if (_type == RecurrenceTransactionType.swaggerGeneratedUnknown) {
      _type = RecurrenceTransactionType.withdrawal;
    }

    final String initialTitle = attr?.title ?? draft?.title ?? '';
    final String initialDesc =
        primaryTx?.description ?? draft?.description ?? initialTitle;
    final double? initialAmt = primaryTx != null
        ? double.tryParse(primaryTx.amount)?.abs()
        : draft?.amount;

    _titleController = TextEditingController(text: initialTitle);
    _descriptionController = TextEditingController(text: initialDesc);
    _amountController = TextEditingController(
      text: (initialAmt != null && initialAmt > 0)
          ? _cleanNumeric(initialAmt)
          : '',
    );
    _notesController = TextEditingController(
      text: attr?.notes ?? draft?.notes ?? '',
    );

    final DateTime tomorrow = _tomorrow();
    _firstDate = attr?.firstDate?.toLocal() ?? draft?.firstDate ?? tomorrow;
    if (!_isEditing && !_firstDate.isAfter(DateTime.now())) {
      _firstDate = tomorrow;
    }

    _repType =
        primaryRep?.type ??
        draft?.repetitionType ??
        RecurrenceRepetitionType.monthly;
    if (_repType == RecurrenceRepetitionType.swaggerGeneratedUnknown) {
      _repType = RecurrenceRepetitionType.monthly;
    }
    _skip = (primaryRep?.skip ?? 0).clamp(0, 12);
    _weekendRule = (primaryRep?.weekend ?? 1).clamp(1, 4);

    _monthlyDay = _firstDate.day.clamp(1, 31);
    _weeklyDay = _firstDate.weekday.clamp(1, 7);
    _ndomWeek = 1;
    _ndomWeekday = _firstDate.weekday.clamp(1, 7);
    _yearlyDate = DateTime(_firstDate.year, _firstDate.month, _firstDate.day);

    final String rawMoment = (primaryRep?.moment ?? draft?.moment ?? '').trim();
    if (rawMoment.isNotEmpty) {
      switch (_repType) {
        case RecurrenceRepetitionType.monthly:
          _monthlyDay = (int.tryParse(rawMoment) ?? _monthlyDay).clamp(1, 31);
        case RecurrenceRepetitionType.weekly:
          _weeklyDay = (int.tryParse(rawMoment) ?? _weeklyDay).clamp(1, 7);
        case RecurrenceRepetitionType.ndom:
          final List<String> p = rawMoment.split(',');
          if (p.isNotEmpty) {
            _ndomWeek = (int.tryParse(p[0].trim()) ?? 1).clamp(1, 5);
          }
          if (p.length > 1) {
            _ndomWeekday = (int.tryParse(p[1].trim()) ?? 1).clamp(1, 7);
          }
        case RecurrenceRepetitionType.yearly:
          final DateTime? parsed = DateTime.tryParse(rawMoment);
          if (parsed != null) {
            _yearlyDate = DateTime(_firstDate.year, parsed.month, parsed.day);
          }
        default:
          break;
      }
    }

    if (attr?.repeatUntil != null) {
      _endMode = _RecurrenceEndMode.untilDate;
      _repeatUntil = attr!.repeatUntil!.toLocal();
    } else if (attr?.nrOfRepetitions != null && attr!.nrOfRepetitions! > 0) {
      _endMode = _RecurrenceEndMode.count;
    } else {
      _endMode = _RecurrenceEndMode.never;
    }
    _nrOfRepsController = TextEditingController(
      text: attr?.nrOfRepetitions != null && attr!.nrOfRepetitions! > 0
          ? attr.nrOfRepetitions.toString()
          : '12',
    );

    // Por defecto al crear: solo previsión (active: false en Firefly III)
    _forecastOnly = _isEditing ? !(attr?.active ?? false) : true;

    _sourceId = primaryTx?.sourceId ?? draft?.sourceId;
    _sourceName = primaryTx?.sourceName ?? draft?.sourceName;
    _destinationId = primaryTx?.destinationId ?? draft?.destinationId;
    _destinationName = primaryTx?.destinationName ?? draft?.destinationName;
    _categoryId = primaryTx?.categoryId ?? draft?.categoryId;
    _budgetId = primaryTx?.budgetId ?? draft?.budgetId;
    _currencyId = primaryTx?.currencyId ?? draft?.currencyId;

    _loadOptions();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _amountController.dispose();
    _nrOfRepsController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  String _cleanNumeric(double v) {
    if ((v - v.roundToDouble()).abs() < 0.001) {
      return v.toStringAsFixed(0);
    }
    return v.toStringAsFixed(2);
  }

  Future<void> _loadOptions() async {
    try {
      final FireflyService ff = context.read<FireflyService>();
      final FireflyIii api = ff.api;
      final (
        Response<AccountArray> rAssets,
        Response<AccountArray> rLiabs,
        Response<AccountArray> rExpenses,
        Response<AccountArray> rRevenues,
        Response<CategoryArray> rCats,
        Response<BudgetArray> rBudgets,
        Response<CurrencyArray> rCurrs,
      ) = await (
        api.v1AccountsGet(type: AccountTypeFilter.assetAccount, limit: 200),
        api.v1AccountsGet(type: AccountTypeFilter.liabilities, limit: 100),
        api.v1AccountsGet(type: AccountTypeFilter.expenseAccount, limit: 300),
        api.v1AccountsGet(type: AccountTypeFilter.revenueAccount, limit: 300),
        api.v1CategoriesGet(limit: 200),
        api.v1BudgetsGet(limit: 200),
        api.v1CurrenciesGet(limit: 100),
      ).wait;

      if (!mounted) return;
      setState(() {
        _assetAccounts =
            (rAssets.body?.data ?? <AccountRead>[])
                .where((AccountRead a) => a.attributes.active ?? true)
                .toList()
              ..sort(
                (AccountRead a, AccountRead b) => a.attributes.name
                    .toLowerCase()
                    .compareTo(b.attributes.name.toLowerCase()),
              );
        _liabilityAccounts = (rLiabs.body?.data ?? <AccountRead>[])
            .where((AccountRead a) => a.attributes.active ?? true)
            .toList();
        _expenseAccounts = (rExpenses.body?.data ?? <AccountRead>[]).toList()
          ..sort(
            (AccountRead a, AccountRead b) => a.attributes.name
                .toLowerCase()
                .compareTo(b.attributes.name.toLowerCase()),
          );
        _revenueAccounts = (rRevenues.body?.data ?? <AccountRead>[]).toList()
          ..sort(
            (AccountRead a, AccountRead b) => a.attributes.name
                .toLowerCase()
                .compareTo(b.attributes.name.toLowerCase()),
          );
        _categories = (rCats.body?.data ?? <CategoryRead>[]).toList()
          ..sort(
            (CategoryRead a, CategoryRead b) => a.attributes.name
                .toLowerCase()
                .compareTo(b.attributes.name.toLowerCase()),
          );
        _budgets =
            (rBudgets.body?.data ?? <BudgetRead>[])
                .where((BudgetRead b) => b.attributes.active ?? true)
                .toList()
              ..sort(
                (BudgetRead a, BudgetRead b) => a.attributes.name
                    .toLowerCase()
                    .compareTo(b.attributes.name.toLowerCase()),
              );
        _currencies = (rCurrs.body?.data ?? <CurrencyRead>[])
            .where((CurrencyRead c) => c.attributes.enabled ?? true)
            .toList();
        _currencyId ??= ff.defaultCurrency.id;
        _loadingOptions = false;
      });
    } catch (e) {
      log.warning('Error loading recurrence options: $e');
      if (mounted) {
        setState(() => _loadingOptions = false);
      }
    }
  }

  List<AccountRead> get _sourceCandidates => switch (_type) {
    RecurrenceTransactionType.withdrawal => <AccountRead>[
      ..._assetAccounts,
      ..._liabilityAccounts,
    ],
    RecurrenceTransactionType.deposit => _revenueAccounts,
    RecurrenceTransactionType.transfer => <AccountRead>[
      ..._assetAccounts,
      ..._liabilityAccounts,
    ],
    _ => _assetAccounts,
  };

  List<AccountRead> get _destinationCandidates => switch (_type) {
    RecurrenceTransactionType.withdrawal => _expenseAccounts,
    RecurrenceTransactionType.deposit => <AccountRead>[
      ..._assetAccounts,
      ..._liabilityAccounts,
    ],
    RecurrenceTransactionType.transfer => <AccountRead>[
      ..._assetAccounts,
      ..._liabilityAccounts,
    ],
    _ => _expenseAccounts,
  };

  String get _sourceLabel => switch (_type) {
    RecurrenceTransactionType.withdrawal => 'Cuenta origen',
    RecurrenceTransactionType.deposit => 'Pagador / Origen ingreso',
    RecurrenceTransactionType.transfer => 'Cuenta origen',
    _ => 'Cuenta origen',
  };

  String get _destinationLabel => switch (_type) {
    RecurrenceTransactionType.withdrawal => 'Comercio / Cuenta destino',
    RecurrenceTransactionType.deposit => 'Cuenta destino',
    RecurrenceTransactionType.transfer => 'Cuenta destino',
    _ => 'Cuenta destino',
  };

  String _buildMoment() => switch (_repType) {
    RecurrenceRepetitionType.daily => '',
    RecurrenceRepetitionType.weekly => _weeklyDay.toString(),
    RecurrenceRepetitionType.monthly => _monthlyDay.toString(),
    RecurrenceRepetitionType.ndom => '$_ndomWeek,$_ndomWeekday',
    RecurrenceRepetitionType.yearly => DateFormat(
      'yyyy-MM-dd',
      'en_US',
    ).format(_yearlyDate),
    _ => '1',
  };

  Future<void> _pickAccount({required bool isSource}) async {
    final List<AccountRead> candidates = isSource
        ? _sourceCandidates
        : _destinationCandidates;
    final bool allowCreateExternal =
        (isSource && _type == RecurrenceTransactionType.deposit) ||
        (!isSource && _type == RecurrenceTransactionType.withdrawal);
    final ShortAccountTypeProperty? createType = allowCreateExternal
        ? (isSource
              ? ShortAccountTypeProperty.revenue
              : ShortAccountTypeProperty.expense)
        : null;

    final AccountRead? picked = await showModalBottomSheet<AccountRead>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (BuildContext sheetCtx) => _AccountSearchSheet(
        title: isSource ? _sourceLabel : _destinationLabel,
        accounts: candidates,
        selectedId: isSource ? _sourceId : _destinationId,
        createAccountType: createType,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isSource) {
        _sourceId = picked.id;
        _sourceName = picked.attributes.name;
        if (_type == RecurrenceTransactionType.deposit &&
            !_revenueAccounts.any((AccountRead a) => a.id == picked.id)) {
          _revenueAccounts.insert(0, picked);
        }
      } else {
        _destinationId = picked.id;
        _destinationName = picked.attributes.name;
        if (_type == RecurrenceTransactionType.withdrawal &&
            !_expenseAccounts.any((AccountRead a) => a.id == picked.id)) {
          _expenseAccounts.insert(0, picked);
        }
      }
    });
  }

  Future<void> _pickFirstDate() async {
    final DateTime now = DateTime.now();
    final DateTime minDate = _isEditing
        ? DateTime(2015, 1, 1)
        : DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
    final DateTime initial = _firstDate.isBefore(minDate)
        ? minDate
        : _firstDate;
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: minDate,
      lastDate: DateTime(now.year + 15, 12, 31),
    );
    if (picked != null && mounted) {
      setState(() {
        _firstDate = picked;
      });
    }
  }

  Future<void> _pickRepeatUntil() async {
    final DateTime minDate = _firstDate.add(const Duration(days: 1));
    final DateTime initial =
        (_repeatUntil != null && !_repeatUntil!.isBefore(minDate))
        ? _repeatUntil!
        : _firstDate.add(const Duration(days: 365));
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: minDate,
      lastDate: DateTime(DateTime.now().year + 20, 12, 31),
    );
    if (picked != null && mounted) {
      setState(() => _repeatUntil = picked);
    }
  }

  Future<void> _pickYearlyDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _yearlyDate,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(2035, 12, 31),
    );
    if (picked != null && mounted) {
      setState(() => _yearlyDate = picked);
    }
  }

  Future<void> _save() async {
    setState(() => _errorBanner = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;

    if (_sourceId == null || _sourceId!.isEmpty) {
      setState(() => _errorBanner = 'Selecciona $_sourceLabel.');
      return;
    }
    if (_destinationId == null || _destinationId!.isEmpty) {
      setState(() => _errorBanner = 'Selecciona $_destinationLabel.');
      return;
    }
    if (_type == RecurrenceTransactionType.transfer &&
        _sourceId == _destinationId) {
      setState(
        () => _errorBanner = 'Origen y destino deben ser cuentas distintas.',
      );
      return;
    }

    final double? parsedAmount = double.tryParse(
      _amountController.text.trim().replaceAll(',', '.'),
    );
    if (parsedAmount == null || parsedAmount <= 0) {
      setState(() => _errorBanner = 'Introduce un importe mayor que 0.');
      return;
    }

    final DateTime today = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    if (!_isEditing && !_firstDate.isAfter(today)) {
      setState(
        () => _errorBanner =
            'Firefly III exige que la primera fecha sea posterior a hoy.',
      );
      return;
    }

    int? nrReps;
    DateTime? repeatUntil;
    if (_endMode == _RecurrenceEndMode.untilDate) {
      if (_repeatUntil == null) {
        setState(() => _errorBanner = 'Selecciona una fecha límite.');
        return;
      }
      repeatUntil = _repeatUntil;
    } else if (_endMode == _RecurrenceEndMode.count) {
      nrReps = int.tryParse(_nrOfRepsController.text.trim());
      if (nrReps == null || nrReps <= 0) {
        setState(
          () => _errorBanner = 'Indica un número de repeticiones válido.',
        );
        return;
      }
    }

    setState(() => _saving = true);
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final String title = _titleController.text.trim();
      final String desc = _descriptionController.text.trim().isNotEmpty
          ? _descriptionController.text.trim()
          : title;
      final String amountStr = parsedAmount.toStringAsFixed(2);
      final String moment = _buildMoment();
      final String notes = _notesController.text.trim();
      final bool activeInFirefly = !_forecastOnly;

      Response<RecurrenceSingle> resp;
      if (_isEditing) {
        final String? existingTxId = recurrencePrimaryTx(
          widget.recurrence!,
        )?.id;
        final RecurrenceUpdate body = RecurrenceUpdate(
          title: title,
          description: notes.isNotEmpty ? notes : null,
          firstDate: _firstDate,
          repeatUntil: repeatUntil,
          nrOfRepetitions: nrReps,
          applyRules: activeInFirefly,
          active: activeInFirefly,
          notes: notes,
          repetitions: <RecurrenceRepetitionUpdate>[
            RecurrenceRepetitionUpdate(
              type: _repType,
              moment: moment,
              skip: _skip,
              weekend: _weekendRule,
            ),
          ],
          transactions: <RecurrenceTransactionUpdate>[
            RecurrenceTransactionUpdate(
              id: existingTxId ?? '0',
              description: desc,
              amount: amountStr,
              currencyId: _currencyId,
              sourceId: _sourceId,
              destinationId: _destinationId,
              categoryId: _categoryId,
              budgetId: _type == RecurrenceTransactionType.withdrawal
                  ? _budgetId
                  : null,
            ),
          ],
        );
        resp = await api.v1RecurrencesIdPut(
          id: widget.recurrence!.id,
          body: body,
        );
      } else {
        final RecurrenceStore body = RecurrenceStore(
          type: _type,
          title: title,
          description: notes.isNotEmpty ? notes : null,
          firstDate: _firstDate,
          repeatUntil: repeatUntil,
          nrOfRepetitions: nrReps,
          applyRules: activeInFirefly,
          active: activeInFirefly,
          notes: notes.isNotEmpty ? notes : null,
          repetitions: <RecurrenceRepetitionStore>[
            RecurrenceRepetitionStore(
              type: _repType,
              moment: moment,
              skip: _skip,
              weekend: _weekendRule,
            ),
          ],
          transactions: <RecurrenceTransactionStore>[
            RecurrenceTransactionStore(
              description: desc,
              amount: amountStr,
              currencyId: _currencyId,
              sourceId: _sourceId!,
              destinationId: _destinationId!,
              categoryId: _categoryId,
              budgetId: _type == RecurrenceTransactionType.withdrawal
                  ? _budgetId
                  : null,
            ),
          ],
        );
        resp = await api.v1RecurrencesPost(body: body);
      }

      if (!mounted) return;
      if (resp.isSuccessful && resp.body != null) {
        Navigator.of(context).pop<RecurrenceRead>(resp.body!.data);
        return;
      }

      final String detail = formatFireflyValidationError(
        resp.error?.toString() ?? '',
        'No se pudo guardar (${resp.statusCode})',
      );
      setState(() {
        _saving = false;
        _errorBanner = detail;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorBanner = 'Error al guardar: $e';
      });
    }
  }

  String _resolveAccountDisplay(
    String? id,
    String? fallbackName,
    List<AccountRead> pool,
  ) {
    if (id != null && id.isNotEmpty) {
      for (final AccountRead a in pool) {
        if (a.id == id) return a.attributes.name;
      }
    }
    if (fallbackName != null && fallbackName.trim().isNotEmpty) {
      return fallbackName.trim();
    }
    return 'Seleccionar';
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final DateFormat df = DateFormat('dd/MM/yyyy', 'es_ES');

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 740),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 12, 8),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.calendar_month_rounded,
                    color: FtColors.primaryOf(context),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _isEditing
                          ? 'Editar previsión recurrente'
                          : 'Nueva previsión recurrente',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loadingOptions
                  ? const Center(child: CircularProgressIndicator())
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            if (_errorBanner != null) ...<Widget>[
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: cs.errorContainer,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  _errorBanner!,
                                  style: TextStyle(
                                    color: cs.onErrorContainer,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                            ],

                            // Tipo de movimiento
                            SegmentedButton<RecurrenceTransactionType>(
                              segments:
                                  const <
                                    ButtonSegment<RecurrenceTransactionType>
                                  >[
                                    ButtonSegment<RecurrenceTransactionType>(
                                      value:
                                          RecurrenceTransactionType.withdrawal,
                                      label: Text('Gasto'),
                                      icon: Icon(
                                        Icons.arrow_downward_rounded,
                                        size: 16,
                                      ),
                                    ),
                                    ButtonSegment<RecurrenceTransactionType>(
                                      value: RecurrenceTransactionType.deposit,
                                      label: Text('Ingreso'),
                                      icon: Icon(
                                        Icons.arrow_upward_rounded,
                                        size: 16,
                                      ),
                                    ),
                                    ButtonSegment<RecurrenceTransactionType>(
                                      value: RecurrenceTransactionType.transfer,
                                      label: Text('Traspaso'),
                                      icon: Icon(
                                        Icons.swap_horiz_rounded,
                                        size: 16,
                                      ),
                                    ),
                                  ],
                              selected: <RecurrenceTransactionType>{_type},
                              onSelectionChanged: _isEditing
                                  ? null
                                  : (Set<RecurrenceTransactionType> s) {
                                      if (s.isEmpty) return;
                                      setState(() {
                                        _type = s.first;
                                        _sourceId = null;
                                        _sourceName = null;
                                        _destinationId = null;
                                        _destinationName = null;
                                      });
                                    },
                            ),
                            const SizedBox(height: 14),

                            // Título
                            TextFormField(
                              controller: _titleController,
                              textCapitalization: TextCapitalization.sentences,
                              decoration: const InputDecoration(
                                labelText: 'Título de la previsión',
                                hintText:
                                    'Ej. Nómina, Alquiler, Ahorro mensual',
                                prefixIcon: Icon(Icons.title_rounded),
                              ),
                              validator: (String? v) =>
                                  (v == null || v.trim().isEmpty)
                                  ? 'Introduce un título'
                                  : null,
                            ),
                            const SizedBox(height: 12),

                            // Importe y divisa
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    controller: _amountController,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Importe previsto',
                                      prefixIcon: Icon(Icons.euro_rounded),
                                    ),
                                    validator: (String? v) {
                                      final double? n = double.tryParse(
                                        (v ?? '').trim().replaceAll(',', '.'),
                                      );
                                      if (n == null || n <= 0) {
                                        return 'Importe > 0';
                                      }
                                      return null;
                                    },
                                  ),
                                ),
                                if (_currencies.length > 1) ...<Widget>[
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: DropdownButtonFormField<String>(
                                      initialValue:
                                          _currencies.any(
                                            (CurrencyRead c) =>
                                                c.id == _currencyId,
                                          )
                                          ? _currencyId
                                          : _currencies.first.id,
                                      decoration: const InputDecoration(
                                        labelText: 'Divisa',
                                      ),
                                      items: _currencies
                                          .map(
                                            (CurrencyRead c) =>
                                                DropdownMenuItem<String>(
                                                  value: c.id,
                                                  child: Text(
                                                    c.attributes.code,
                                                  ),
                                                ),
                                          )
                                          .toList(),
                                      onChanged: (String? v) =>
                                          setState(() => _currencyId = v),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 12),

                            // Cuenta origen
                            _PickerTile(
                              label: _sourceLabel,
                              value: _resolveAccountDisplay(
                                _sourceId,
                                _sourceName,
                                _sourceCandidates,
                              ),
                              hasValue:
                                  _sourceId != null && _sourceId!.isNotEmpty,
                              icon: Icons.account_balance_outlined,
                              onTap: () => _pickAccount(isSource: true),
                            ),
                            const SizedBox(height: 10),

                            // Cuenta destino
                            _PickerTile(
                              label: _destinationLabel,
                              value: _resolveAccountDisplay(
                                _destinationId,
                                _destinationName,
                                _destinationCandidates,
                              ),
                              hasValue:
                                  _destinationId != null &&
                                  _destinationId!.isNotEmpty,
                              icon: Icons.storefront_outlined,
                              onTap: () => _pickAccount(isSource: false),
                            ),
                            const SizedBox(height: 12),

                            // Descripción del movimiento
                            TextFormField(
                              controller: _descriptionController,
                              textCapitalization: TextCapitalization.sentences,
                              decoration: const InputDecoration(
                                labelText: 'Descripción (para matching)',
                                hintText:
                                    'Texto habitual del movimiento bancario',
                                prefixIcon: Icon(Icons.notes_rounded),
                              ),
                            ),
                            const SizedBox(height: 12),

                            // Categoría y Presupuesto opcionales
                            if (_categories.isNotEmpty)
                              DropdownButtonFormField<String?>(
                                initialValue:
                                    _categories.any(
                                      (CategoryRead c) => c.id == _categoryId,
                                    )
                                    ? _categoryId
                                    : null,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Categoría (opcional)',
                                  prefixIcon: Icon(Icons.category_outlined),
                                ),
                                items: <DropdownMenuItem<String?>>[
                                  const DropdownMenuItem<String?>(
                                    value: null,
                                    child: Text('Sin categoría'),
                                  ),
                                  ..._categories.map(
                                    (CategoryRead c) =>
                                        DropdownMenuItem<String?>(
                                          value: c.id,
                                          child: Text(
                                            c.attributes.name,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                  ),
                                ],
                                onChanged: (String? v) =>
                                    setState(() => _categoryId = v),
                              ),
                            if (_type == RecurrenceTransactionType.withdrawal &&
                                _budgets.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 12),
                              DropdownButtonFormField<String?>(
                                initialValue:
                                    _budgets.any(
                                      (BudgetRead b) => b.id == _budgetId,
                                    )
                                    ? _budgetId
                                    : null,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Presupuesto (opcional)',
                                  prefixIcon: Icon(Icons.pie_chart_outline),
                                ),
                                items: <DropdownMenuItem<String?>>[
                                  const DropdownMenuItem<String?>(
                                    value: null,
                                    child: Text('Sin presupuesto'),
                                  ),
                                  ..._budgets.map(
                                    (BudgetRead b) => DropdownMenuItem<String?>(
                                      value: b.id,
                                      child: Text(
                                        b.attributes.name,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ],
                                onChanged: (String? v) =>
                                    setState(() => _budgetId = v),
                              ),
                            ],
                            const SizedBox(height: 16),

                            // Sección Periodicidad
                            Text(
                              'Periodicidad',
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<RecurrenceRepetitionType>(
                              initialValue: _repType,
                              decoration: const InputDecoration(
                                labelText: 'Frecuencia',
                                prefixIcon: Icon(Icons.repeat_rounded),
                              ),
                              items:
                                  const <
                                    DropdownMenuItem<RecurrenceRepetitionType>
                                  >[
                                    DropdownMenuItem<RecurrenceRepetitionType>(
                                      value: RecurrenceRepetitionType.monthly,
                                      child: Text('Mensual (día fijo)'),
                                    ),
                                    DropdownMenuItem<RecurrenceRepetitionType>(
                                      value: RecurrenceRepetitionType.weekly,
                                      child: Text('Semanal'),
                                    ),
                                    DropdownMenuItem<RecurrenceRepetitionType>(
                                      value: RecurrenceRepetitionType.yearly,
                                      child: Text('Anual'),
                                    ),
                                    DropdownMenuItem<RecurrenceRepetitionType>(
                                      value: RecurrenceRepetitionType.ndom,
                                      child: Text('N-ésimo día de la semana'),
                                    ),
                                    DropdownMenuItem<RecurrenceRepetitionType>(
                                      value: RecurrenceRepetitionType.daily,
                                      child: Text('Diaria'),
                                    ),
                                  ],
                              onChanged: (RecurrenceRepetitionType? v) {
                                if (v != null) setState(() => _repType = v);
                              },
                            ),
                            const SizedBox(height: 10),

                            // Selector específico según frecuencia
                            if (_repType == RecurrenceRepetitionType.monthly)
                              DropdownButtonFormField<int>(
                                initialValue: _monthlyDay,
                                decoration: const InputDecoration(
                                  labelText: 'Día del mes',
                                ),
                                items: List<DropdownMenuItem<int>>.generate(
                                  31,
                                  (int i) => DropdownMenuItem<int>(
                                    value: i + 1,
                                    child: Text('Día ${i + 1}'),
                                  ),
                                ),
                                onChanged: (int? v) {
                                  if (v != null)
                                    setState(() => _monthlyDay = v);
                                },
                              )
                            else if (_repType ==
                                RecurrenceRepetitionType.weekly)
                              DropdownButtonFormField<int>(
                                initialValue: _weeklyDay,
                                decoration: const InputDecoration(
                                  labelText: 'Día de la semana',
                                ),
                                items: _weekdayItems,
                                onChanged: (int? v) {
                                  if (v != null) setState(() => _weeklyDay = v);
                                },
                              )
                            else if (_repType == RecurrenceRepetitionType.ndom)
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: DropdownButtonFormField<int>(
                                      initialValue: _ndomWeek,
                                      decoration: const InputDecoration(
                                        labelText: 'Semana',
                                      ),
                                      items: const <DropdownMenuItem<int>>[
                                        DropdownMenuItem<int>(
                                          value: 1,
                                          child: Text('1ª'),
                                        ),
                                        DropdownMenuItem<int>(
                                          value: 2,
                                          child: Text('2ª'),
                                        ),
                                        DropdownMenuItem<int>(
                                          value: 3,
                                          child: Text('3ª'),
                                        ),
                                        DropdownMenuItem<int>(
                                          value: 4,
                                          child: Text('4ª'),
                                        ),
                                        DropdownMenuItem<int>(
                                          value: 5,
                                          child: Text('5ª'),
                                        ),
                                      ],
                                      onChanged: (int? v) {
                                        if (v != null)
                                          setState(() => _ndomWeek = v);
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    flex: 2,
                                    child: DropdownButtonFormField<int>(
                                      initialValue: _ndomWeekday,
                                      decoration: const InputDecoration(
                                        labelText: 'Día',
                                      ),
                                      items: _weekdayItems,
                                      onChanged: (int? v) {
                                        if (v != null) {
                                          setState(() => _ndomWeekday = v);
                                        }
                                      },
                                    ),
                                  ),
                                ],
                              )
                            else if (_repType ==
                                RecurrenceRepetitionType.yearly)
                              _PickerTile(
                                label: 'Fecha anual (día/mes)',
                                value: DateFormat(
                                  'dd MMMM',
                                  'es_ES',
                                ).format(_yearlyDate),
                                hasValue: true,
                                icon: Icons.event_outlined,
                                onTap: _pickYearlyDate,
                              ),
                            const SizedBox(height: 10),

                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: DropdownButtonFormField<int>(
                                    initialValue: _skip,
                                    decoration: const InputDecoration(
                                      labelText: 'Saltar ciclos',
                                    ),
                                    items: const <DropdownMenuItem<int>>[
                                      DropdownMenuItem<int>(
                                        value: 0,
                                        child: Text('Ninguno (cada 1)'),
                                      ),
                                      DropdownMenuItem<int>(
                                        value: 1,
                                        child: Text('Cada 2'),
                                      ),
                                      DropdownMenuItem<int>(
                                        value: 2,
                                        child: Text('Cada 3'),
                                      ),
                                      DropdownMenuItem<int>(
                                        value: 5,
                                        child: Text('Cada 6'),
                                      ),
                                    ],
                                    onChanged: (int? v) {
                                      if (v != null) setState(() => _skip = v);
                                    },
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: DropdownButtonFormField<int>(
                                    initialValue: _weekendRule,
                                    decoration: const InputDecoration(
                                      labelText: 'Si cae finde',
                                    ),
                                    items: const <DropdownMenuItem<int>>[
                                      DropdownMenuItem<int>(
                                        value: 1,
                                        child: Text('Mantener'),
                                      ),
                                      DropdownMenuItem<int>(
                                        value: 3,
                                        child: Text('Viernes ant.'),
                                      ),
                                      DropdownMenuItem<int>(
                                        value: 4,
                                        child: Text('Lunes sig.'),
                                      ),
                                      DropdownMenuItem<int>(
                                        value: 2,
                                        child: Text('Omitir'),
                                      ),
                                    ],
                                    onChanged: (int? v) {
                                      if (v != null) {
                                        setState(() => _weekendRule = v);
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),

                            // Primera fecha
                            _PickerTile(
                              label: 'Primera fecha',
                              value: df.format(_firstDate),
                              hasValue: true,
                              icon: Icons.today_rounded,
                              onTap: _pickFirstDate,
                            ),
                            const SizedBox(height: 10),

                            // Fin opcional
                            DropdownButtonFormField<_RecurrenceEndMode>(
                              initialValue: _endMode,
                              decoration: const InputDecoration(
                                labelText: 'Finalización',
                              ),
                              items:
                                  const <DropdownMenuItem<_RecurrenceEndMode>>[
                                    DropdownMenuItem<_RecurrenceEndMode>(
                                      value: _RecurrenceEndMode.never,
                                      child: Text('Sin fecha fin'),
                                    ),
                                    DropdownMenuItem<_RecurrenceEndMode>(
                                      value: _RecurrenceEndMode.untilDate,
                                      child: Text('Hasta fecha concreta'),
                                    ),
                                    DropdownMenuItem<_RecurrenceEndMode>(
                                      value: _RecurrenceEndMode.count,
                                      child: Text('Tras N repeticiones'),
                                    ),
                                  ],
                              onChanged: (_RecurrenceEndMode? v) {
                                if (v != null) setState(() => _endMode = v);
                              },
                            ),
                            if (_endMode ==
                                _RecurrenceEndMode.untilDate) ...<Widget>[
                              const SizedBox(height: 10),
                              _PickerTile(
                                label: 'Repetir hasta',
                                value: _repeatUntil != null
                                    ? df.format(_repeatUntil!)
                                    : 'Seleccionar fecha',
                                hasValue: _repeatUntil != null,
                                icon: Icons.event_busy_outlined,
                                onTap: _pickRepeatUntil,
                              ),
                            ] else if (_endMode ==
                                _RecurrenceEndMode.count) ...<Widget>[
                              const SizedBox(height: 10),
                              TextFormField(
                                controller: _nrOfRepsController,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Número de repeticiones',
                                ),
                              ),
                            ],
                            const SizedBox(height: 14),

                            // Switch Solo previsión (active: false en Firefly III)
                            Container(
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest.withValues(
                                  alpha: 0.5,
                                ),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: SwitchListTile(
                                value: _forecastOnly,
                                onChanged: (bool v) =>
                                    setState(() => _forecastOnly = v),
                                title: const Text(
                                  'Solo previsión (recomendado)',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                                subtitle: Text(
                                  _forecastOnly
                                      ? 'Inactiva en Firefly III: no crea asientos automáticos ni duplica importaciones.'
                                      : 'Activa en Firefly III: el cron creará transacciones reales automáticamente.',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),

                            // Notas
                            TextFormField(
                              controller: _notesController,
                              maxLines: 2,
                              decoration: const InputDecoration(
                                labelText: 'Notas (opcional)',
                                prefixIcon: Icon(Icons.sticky_note_2_outlined),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: (_saving || _loadingOptions) ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_rounded, size: 18),
                    label: Text(_isEditing ? 'Guardar' : 'Crear previsión'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const List<DropdownMenuItem<int>> _weekdayItems = <DropdownMenuItem<int>>[
  DropdownMenuItem<int>(value: 1, child: Text('Lunes')),
  DropdownMenuItem<int>(value: 2, child: Text('Martes')),
  DropdownMenuItem<int>(value: 3, child: Text('Miércoles')),
  DropdownMenuItem<int>(value: 4, child: Text('Jueves')),
  DropdownMenuItem<int>(value: 5, child: Text('Viernes')),
  DropdownMenuItem<int>(value: 6, child: Text('Sábado')),
  DropdownMenuItem<int>(value: 7, child: Text('Domingo')),
];

class _PickerTile extends StatelessWidget {
  const _PickerTile({
    required this.label,
    required this.value,
    required this.hasValue,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final String value;
  final bool hasValue;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: Icon(icon),
          suffixIcon: const Icon(Icons.chevron_right_rounded),
        ),
        child: Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
            color: hasValue ? cs.onSurface : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _AccountSearchSheet extends StatefulWidget {
  const _AccountSearchSheet({
    required this.title,
    required this.accounts,
    this.selectedId,
    this.createAccountType,
  });

  final String title;
  final List<AccountRead> accounts;
  final String? selectedId;
  final ShortAccountTypeProperty? createAccountType;

  @override
  State<_AccountSearchSheet> createState() => _AccountSearchSheetState();
}

class _AccountSearchSheetState extends State<_AccountSearchSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  bool _creating = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _createNewAccount(String name) async {
    if (widget.createAccountType == null || name.trim().isEmpty) return;
    setState(() => _creating = true);
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final Response<AccountSingle> resp = await api.v1AccountsPost(
        body: AccountStore(name: name.trim(), type: widget.createAccountType!),
      );
      if (!mounted) return;
      if (resp.isSuccessful && resp.body != null) {
        Navigator.of(context).pop<AccountRead>(resp.body!.data);
        return;
      }
      setState(() => _creating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No se pudo crear la cuenta (${resp.statusCode})'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _creating = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error al crear la cuenta: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final String q = _query.trim().toLowerCase();
    final List<AccountRead> filtered = q.isEmpty
        ? widget.accounts
        : widget.accounts
              .where(
                (AccountRead a) => a.attributes.name.toLowerCase().contains(q),
              )
              .toList();
    final bool exactExists = widget.accounts.any(
      (AccountRead a) => a.attributes.name.trim().toLowerCase() == q,
    );

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (BuildContext context, ScrollController scrollCtrl) => Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text(
              widget.title,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: TextField(
              controller: _searchCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Buscar cuenta...',
                prefixIcon: Icon(Icons.search),
                isDense: true,
              ),
              onChanged: (String v) => setState(() => _query = v),
            ),
          ),
          if (widget.createAccountType != null && q.isNotEmpty && !exactExists)
            ListTile(
              leading: _creating
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_circle_outline),
              title: Text('Crear "${_query.trim()}"'),
              onTap: _creating ? null : () => _createNewAccount(_query.trim()),
            ),
          Expanded(
            child: ListView.builder(
              controller: scrollCtrl,
              itemCount: filtered.length,
              itemBuilder: (BuildContext context, int i) {
                final AccountRead acc = filtered[i];
                final bool selected = acc.id == widget.selectedId;
                return ListTile(
                  title: Text(acc.attributes.name),
                  trailing: selected
                      ? Icon(Icons.check, color: FtColors.primaryOf(context))
                      : null,
                  onTap: () => Navigator.of(context).pop<AccountRead>(acc),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
