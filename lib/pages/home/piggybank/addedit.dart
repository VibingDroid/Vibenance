import 'dart:convert';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/l10n/app_localizations.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/widgets/input_number.dart';

/// Diálogo Material 3 Tonal para crear o editar una hucha (Piggy Bank).
class PiggyAddEditDialog extends StatefulWidget {
  const PiggyAddEditDialog({super.key, this.piggy});

  /// Si es `null`, se crea una nueva hucha; si no, se edita la existente.
  final PiggyBankRead? piggy;

  @override
  State<PiggyAddEditDialog> createState() => _PiggyAddEditDialogState();
}

class _PiggyAddEditDialogState extends State<PiggyAddEditDialog> {
  final Logger log = Logger('Pages.Home.Piggybank.AddEdit');
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameController;
  late final TextEditingController _targetAmountController;
  late final TextEditingController _initialAmountController;
  late final TextEditingController _groupController;
  late final TextEditingController _notesController;

  DateTime _startDate = DateTime.now();
  DateTime? _targetDate;
  bool _active = true;

  List<AccountRead> _assetAccounts = <AccountRead>[];
  List<String> _availableGroups = <String>[];
  final Set<String> _selectedAccountIds = <String>{};
  final Map<String, String> _existingAmountsByAccount = <String, String>{};

  bool _loadingOptions = true;
  bool _saving = false;
  String? _loadError;

  bool get _isEditing => widget.piggy != null;

  @override
  void initState() {
    super.initState();
    final PiggyBankProperties? attr = widget.piggy?.attributes;

    _nameController = TextEditingController(text: attr?.name ?? '');
    _targetAmountController = TextEditingController(
      text: _cleanNumericText(attr?.targetAmount),
    );
    _initialAmountController = TextEditingController();
    _groupController = TextEditingController(
      text: attr?.objectGroupTitle ?? '',
    );
    _notesController = TextEditingController(text: attr?.notes ?? '');

    _startDate = attr?.startDate?.toLocal() ?? DateTime.now();
    _targetDate = attr?.targetDate?.toLocal();
    _active = attr?.active ?? true;

    if (attr?.accounts != null) {
      for (final PiggyBankAccountRead acc in attr!.accounts!) {
        final String id = acc.accountId ?? '';
        if (id.isNotEmpty) {
          _selectedAccountIds.add(id);
          _existingAmountsByAccount[id] = acc.currentAmount ?? '0';
        }
      }
    }

    _fetchOptions();
  }

  String _cleanNumericText(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final double? val = double.tryParse(raw);
    if (val == null || val == 0) return '';
    if (val == val.roundToDouble()) return val.toInt().toString();
    return val.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _targetAmountController.dispose();
    _initialAmountController.dispose();
    _groupController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _fetchOptions() async {
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final (
        Response<AccountArray> accResp,
        Response<ObjectGroupArray> grpResp,
      ) = await (
        api.v1AccountsGet(type: AccountTypeFilter.assetAccount, limit: 100),
        api.v1ObjectGroupsGet(),
      ).wait;

      final List<AccountRead> assets = (accResp.body?.data ?? <AccountRead>[])
          .where((AccountRead a) {
            final bool isActive = a.attributes.active ?? true;
            return isActive || _selectedAccountIds.contains(a.id);
          })
          .toList();

      final List<String> groups =
          (grpResp.body?.data ?? <ObjectGroupRead>[])
              .map((ObjectGroupRead g) => g.attributes.title.trim())
              .where((String t) => t.isNotEmpty)
              .toSet()
              .toList()
            ..sort();

      if (mounted) {
        setState(() {
          _assetAccounts = assets;
          _availableGroups = groups;
          if (!_isEditing && _selectedAccountIds.isEmpty && assets.isNotEmpty) {
            _selectedAccountIds.add(assets.first.id);
          }
          _loadingOptions = false;
        });
      }
    } catch (e, stackTrace) {
      log.warning('Error loading piggy bank options: $e', e, stackTrace);
      if (mounted) {
        setState(() {
          _loadError = e.toString();
          _loadingOptions = false;
        });
      }
    }
  }

  Future<void> _pickDate({required bool isStart}) async {
    final DateTime initial = isStart
        ? _startDate
        : (_targetDate ?? _startDate.add(const Duration(days: 1)));
    final DateTime firstDate = isStart
        ? DateTime(1970, 1, 2)
        : _startDate.add(const Duration(days: 1));
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(firstDate) ? firstDate : initial,
      firstDate: firstDate,
      lastDate: DateTime(2038, 1, 16),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isStart) {
        _startDate = picked;
        if (_targetDate != null && !_targetDate!.isAfter(_startDate)) {
          _targetDate = null;
        }
      } else {
        _targetDate = picked;
      }
    });
  }

  String _formatValidationError(String rawBody, String fallback) {
    try {
      final dynamic decoded = json.decode(rawBody);
      if (decoded is Map<String, dynamic>) {
        final String? message = decoded['message'] as String?;
        final dynamic errors = decoded['errors'];
        if (errors is Map<String, dynamic> && errors.isNotEmpty) {
          final List<String> lines = <String>[];
          for (final MapEntry<String, dynamic> entry in errors.entries) {
            final dynamic val = entry.value;
            if (val is List) {
              for (final dynamic item in val) {
                lines.add('• $item');
              }
            } else if (val != null) {
              lines.add('• $val');
            }
          }
          if (lines.isNotEmpty) {
            return lines.join('\n');
          }
        }
        if (message != null && message.isNotEmpty) {
          return message;
        }
      }
    } catch (_) {}
    return fallback;
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_selectedAccountIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selecciona al menos una cuenta de activo.'),
        ),
      );
      return;
    }
    if (_targetDate != null && !_targetDate!.isAfter(_startDate)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'La fecha objetivo debe ser posterior a la fecha de inicio.',
          ),
        ),
      );
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _saving = true);

    try {
      final FireflyService service = context.read<FireflyService>();
      final AuthUser? user = service.user;
      if (user == null) {
        throw Exception('No hay sesión activa.');
      }
      final CurrencyRead defaultCurrency = service.defaultCurrency;
      final int decimals = defaultCurrency.attributes.decimalPlaces ?? 2;
      final DateFormat apiDateFmt = DateFormat('yyyy-MM-dd');

      final String name = _nameController.text.trim();
      final double targetVal = NumberInput.evaluateAndUpdate(
        _targetAmountController,
        decimals: decimals,
      );
      // Firefly III API StoreRequest exige target_amount ('0.00' si no hay meta).
      final String targetAmount = targetVal > 0
          ? targetVal.toStringAsFixed(decimals)
          : 0.toStringAsFixed(decimals);
      final String groupTitle = _groupController.text.trim();
      final String notes = _notesController.text.trim();

      // Resolver divisa desde la primera cuenta seleccionada (o divisa por defecto).
      final List<String> selectedIds = _selectedAccountIds.toList();
      AccountRead? firstAccount;
      for (final AccountRead acc in _assetAccounts) {
        if (acc.id == selectedIds.first) {
          firstAccount = acc;
          break;
        }
      }
      final String currencyId =
          firstAccount?.attributes.currencyId ?? defaultCurrency.id;
      final String currencyCode =
          firstAccount?.attributes.currencyCode ??
          defaultCurrency.attributes.code;

      // Construimos el JSON directamente porque el modelo Swagger generado no
      // incluye transaction_currency_id/code ni accounts.*.account_id en POST.
      final Map<String, dynamic> payload;
      final Uri uri;
      if (_isEditing) {
        uri = user.host.replace(
          pathSegments: <String>[
            ...user.host.pathSegments,
            'v1',
            'piggy-banks',
            widget.piggy!.id,
          ],
        );
        payload = <String, dynamic>{
          'name': name,
          'accounts': selectedIds
              .map(
                (String id) => <String, dynamic>{
                  'account_id': id,
                  'current_amount': _existingAmountsByAccount[id] ?? '0',
                },
              )
              .toList(),
          'target_amount': targetAmount,
          'start_date': apiDateFmt.format(_startDate),
          'target_date': _targetDate != null
              ? apiDateFmt.format(_targetDate!)
              : null,
          'transaction_currency_id': currencyId,
          'transaction_currency_code': currencyCode,
          'active': _active,
          'notes': notes,
          'object_group_title': groupTitle,
        };
      } else {
        final double initVal = NumberInput.evaluateAndUpdate(
          _initialAmountController,
          decimals: decimals,
        );
        final List<Map<String, dynamic>> accounts = <Map<String, dynamic>>[];
        for (int i = 0; i < selectedIds.length; i++) {
          accounts.add(<String, dynamic>{
            'account_id': selectedIds[i],
            'current_amount': (i == 0 && initVal > 0)
                ? initVal.toStringAsFixed(decimals)
                : '0',
          });
        }

        uri = user.host.replace(
          pathSegments: <String>[
            ...user.host.pathSegments,
            'v1',
            'piggy-banks',
          ],
        );
        payload = <String, dynamic>{
          'name': name,
          'accounts': accounts,
          'target_amount': targetAmount,
          'start_date': apiDateFmt.format(_startDate),
          if (_targetDate != null)
            'target_date': apiDateFmt.format(_targetDate!),
          'transaction_currency_id': currencyId,
          'transaction_currency_code': currencyCode,
          'active': _active,
          if (notes.isNotEmpty) 'notes': notes,
          if (groupTitle.isNotEmpty) 'object_group_title': groupTitle,
        };
      }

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
        final String errorMsg = _formatValidationError(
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

      final PiggyBankSingle parsed = PiggyBankSingle.fromJson(
        json.decode(resp.body) as Map<String, dynamic>,
      );
      if (mounted) {
        Navigator.of(context).pop(parsed.data);
      }
    } catch (e, stackTrace) {
      log.severe('Error saving piggy bank', e, stackTrace);
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al guardar: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final CurrencyRead currency = context
        .read<FireflyService>()
        .defaultCurrency;
    final int decimals = currency.attributes.decimalPlaces ?? 2;
    final DateFormat dateFmt = DateFormat.yMMMd(
      Localizations.localeOf(context).toString(),
    );
    final ColorScheme cs = Theme.of(context).colorScheme;

    return AlertDialog(
      title: Row(
        children: <Widget>[
          Icon(Icons.savings_outlined, color: FtColors.primaryOf(context)),
          const SizedBox(width: 10),
          Expanded(child: Text(_isEditing ? 'Editar hucha' : 'Nueva hucha')),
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
                  controller: _nameController,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Nombre',
                    hintText: 'Ej. Vacaciones, Fondo emergencia...',
                    prefixIcon: Icon(Icons.label_outline),
                  ),
                  validator: (String? v) => (v == null || v.trim().isEmpty)
                      ? 'Introduce un nombre'
                      : null,
                ),
                const SizedBox(height: 14),
                NumberInput(
                  controller: _targetAmountController,
                  label: 'Importe objetivo (opcional)',
                  hintText: '0.00',
                  decimals: decimals,
                  prefixText: '${currency.attributes.symbol} ',
                ),
                if (!_isEditing) ...<Widget>[
                  const SizedBox(height: 14),
                  NumberInput(
                    controller: _initialAmountController,
                    label: 'Saldo inicial reservado (opcional)',
                    hintText: '0.00',
                    decimals: decimals,
                    prefixText: '${currency.attributes.symbol} ',
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  'Cuentas vinculadas',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                if (_loadingOptions)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Center(child: CircularProgressIndicator.adaptive()),
                  )
                else if (_loadError != null && _assetAccounts.isEmpty)
                  Text(
                    'No se pudieron cargar las cuentas: $_loadError',
                    style: TextStyle(color: cs.error, fontSize: 12),
                  )
                else if (_assetAccounts.isEmpty)
                  Text(
                    'No hay cuentas de activo disponibles.',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _assetAccounts.map((AccountRead acc) {
                      final bool selected = _selectedAccountIds.contains(
                        acc.id,
                      );
                      final double bal =
                          double.tryParse(
                            acc.attributes.currentBalance ?? '0',
                          ) ??
                          0;
                      return FilterChip(
                        selected: selected,
                        label: Text(
                          '${acc.attributes.name} (${currency.fmt(bal, context: context)})',
                          overflow: TextOverflow.ellipsis,
                        ),
                        onSelected: (bool value) {
                          setState(() {
                            if (value) {
                              _selectedAccountIds.add(acc.id);
                            } else {
                              _selectedAccountIds.remove(acc.id);
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _pickDate(isStart: true),
                        icon: const Icon(
                          Icons.calendar_today_outlined,
                          size: 16,
                        ),
                        label: Text(
                          dateFmt.format(_startDate),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _pickDate(isStart: false),
                        icon: const Icon(Icons.flag_outlined, size: 16),
                        label: Text(
                          _targetDate != null
                              ? dateFmt.format(_targetDate!)
                              : 'Sin fecha meta',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    if (_targetDate != null)
                      IconButton(
                        tooltip: 'Quitar fecha objetivo',
                        onPressed: () => setState(() => _targetDate = null),
                        icon: const Icon(Icons.clear, size: 18),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _groupController,
                  decoration: const InputDecoration(
                    labelText: 'Grupo (opcional)',
                    hintText: 'Ej. Ahorro, Viajes...',
                    prefixIcon: Icon(Icons.folder_outlined),
                  ),
                ),
                if (_availableGroups.isNotEmpty) ...<Widget>[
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
                if (_isEditing) ...<Widget>[
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Hucha activa'),
                    subtitle: const Text(
                      'Las huchas inactivas no descuentan del saldo disponible',
                      style: TextStyle(fontSize: 12),
                    ),
                    value: _active,
                    onChanged: (bool v) => setState(() => _active = v),
                  ),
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
