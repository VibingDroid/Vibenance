import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/services/asset_reconciliation_service.dart';
import 'package:vibenance/services/ine_ipv_service.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/widgets/bank_logo_badge.dart';

final Logger log = Logger('Pages.Accounts.Reconcile');

/// Diálogo para ajustar el valor de una cuenta de activo (revalorización o devaluación)
/// mediante una transacción `reconciliation` en Firefly III, con asistente opcional
/// de estimación por IPV del INE (España).
class ReconcileAssetDialog extends StatefulWidget {
  const ReconcileAssetDialog({super.key, required this.account});

  final AccountRead account;

  @override
  State<ReconcileAssetDialog> createState() => _ReconcileAssetDialogState();
}

class _ReconcileAssetDialogState extends State<ReconcileAssetDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _valueController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _notesController;

  late final double _currentBalance;
  late final CurrencyRead _currency;

  DateTime _txDate = DateTime.now();
  bool _descriptionEditedManually = false;
  bool _isLoadingMeta = true;
  bool _isSaving = false;
  AccountRead? _reconciliationAccount;
  String? _metaError;

  // Estado del asistente IPV (INE)
  bool _showIpvPanel = false;
  IpvRegion _selectedRegion = IneIpvService.regions.first;
  IpvHousingType _selectedHousingType = IpvHousingType.general;
  DateTime _ipvBaseDate = DateTime.now();
  bool _isLoadingIpv = false;
  IpvValuationEstimate? _ipvEstimate;
  String? _ipvError;

  @override
  void initState() {
    super.initState();
    _currentBalance =
        double.tryParse(widget.account.attributes.currentBalance ?? '0') ?? 0.0;

    final CurrencyRead defaultCurrency =
        context.read<FireflyService>().defaultCurrency;
    _currency = CurrencyRead(
      id: widget.account.attributes.currencyId ?? defaultCurrency.id,
      type: 'currencies',
      attributes: CurrencyProperties(
        code: widget.account.attributes.currencyCode ??
            defaultCurrency.attributes.code,
        name: widget.account.attributes.currencyName ??
            defaultCurrency.attributes.name,
        symbol: widget.account.attributes.currencySymbol ??
            defaultCurrency.attributes.symbol,
        decimalPlaces: widget.account.attributes.currencyDecimalPlaces ??
            defaultCurrency.attributes.decimalPlaces,
      ),
    );

    _valueController = TextEditingController(
      text: _currentBalance.toStringAsFixed(
        _currency.attributes.decimalPlaces ?? 2,
      ),
    );
    _descriptionController = TextEditingController(
      text: 'Revalorización ${widget.account.attributes.name}',
    );
    _notesController = TextEditingController();

    _valueController.addListener(_onValueChanged);
    _loadInitialMetadata();
  }

  @override
  void dispose() {
    _valueController.removeListener(_onValueChanged);
    _valueController.dispose();
    _descriptionController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  double? _parseInputAmount(String raw) {
    final String cleaned = raw.trim().replaceAll(' ', '');
    if (cleaned.isEmpty) return null;
    // Soporta tanto formato 251870.40 como 251.870,40 o 251870,40
    if (cleaned.contains(',') && cleaned.contains('.')) {
      final int lastComma = cleaned.lastIndexOf(',');
      final int lastDot = cleaned.lastIndexOf('.');
      if (lastComma > lastDot) {
        return double.tryParse(
          cleaned.replaceAll('.', '').replaceAll(',', '.'),
        );
      } else {
        return double.tryParse(cleaned.replaceAll(',', ''));
      }
    }
    return double.tryParse(cleaned.replaceAll(',', '.'));
  }

  double? get _parsedTarget => _parseInputAmount(_valueController.text);

  double get _diff => (_parsedTarget ?? _currentBalance) - _currentBalance;

  void _onValueChanged() {
    if (!_descriptionEditedManually) {
      final double diff = _diff;
      final String autoDesc = diff < -0.005
          ? 'Devaluación ${widget.account.attributes.name}'
          : 'Revalorización ${widget.account.attributes.name}';
      if (_descriptionController.text != autoDesc) {
        _descriptionController.text = autoDesc;
      }
    }
    setState(() {});
  }

  Future<void> _loadInitialMetadata() async {
    setState(() {
      _isLoadingMeta = true;
      _metaError = null;
    });
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      final List<dynamic> results = await Future.wait<dynamic>(<Future<dynamic>>[
        AssetReconciliationService.findReconciliationAccount(
          api: api,
          assetAccount: widget.account,
        ),
        AssetReconciliationService.detectLastValuationDate(
          api: api,
          assetAccount: widget.account,
        ),
        IneIpvService.loadPreferences(widget.account.id),
      ]);

      final AccountRead? reconcilAcc = results[0] as AccountRead?;
      final DateTime lastDate = results[1] as DateTime;
      final ({IpvRegion region, IpvHousingType type}) prefs =
          results[2] as ({IpvRegion region, IpvHousingType type});

      if (!mounted) return;
      setState(() {
        _reconciliationAccount = reconcilAcc;
        _ipvBaseDate = lastDate;
        _selectedRegion = prefs.region;
        _selectedHousingType = prefs.type;
        _isLoadingMeta = false;
      });
    } catch (e, st) {
      log.warning('Error loading reconciliation metadata: $e', e, st);
      if (!mounted) return;
      setState(() {
        _metaError = e.toString();
        _isLoadingMeta = false;
      });
    }
  }

  Future<void> _fetchIpvEstimate() async {
    if (_currentBalance <= 0) {
      setState(() {
        _ipvError =
            'El saldo actual debe ser positivo para aplicar el índice IPV.';
      });
      return;
    }

    setState(() {
      _isLoadingIpv = true;
      _ipvError = null;
    });

    try {
      await IneIpvService.savePreferences(
        widget.account.id,
        _selectedRegion,
        _selectedHousingType,
      );
      final IpvValuationEstimate estimate = await IneIpvService.estimate(
        region: _selectedRegion,
        housingType: _selectedHousingType,
        baseValue: _currentBalance,
        baseDate: _ipvBaseDate,
      );
      if (!mounted) return;
      setState(() {
        _ipvEstimate = estimate;
        _isLoadingIpv = false;
      });
    } catch (e, st) {
      log.warning('Error fetching INE IPV: $e', e, st);
      if (!mounted) return;
      setState(() {
        _ipvError = 'No se pudo consultar el INE: $e';
        _isLoadingIpv = false;
      });
    }
  }

  void _applyIpvEstimate(IpvValuationEstimate est) {
    final int decimals = _currency.attributes.decimalPlaces ?? 2;
    _descriptionEditedManually = true;
    _valueController.text = est.estimatedValue.toStringAsFixed(decimals);
    final String verb = est.diffAmount >= 0 ? 'Revalorización' : 'Devaluación';
    _descriptionController.text =
        '$verb IPV INE (${est.region.name}, ${est.basePoint.label} → ${est.latestPoint.label})';
    _notesController.text = est.buildNote(_currency.attributes.symbol);
    setState(() {});
  }

  Future<void> _pickDate({required bool forIpvBase}) async {
    final DateTime initial = forIpvBase ? _ipvBaseDate : _txDate;
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2007, 1, 1),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (forIpvBase) {
        _ipvBaseDate = picked;
        _ipvEstimate = null;
      } else {
        _txDate = picked;
      }
    });
  }

  Future<void> _openFireflyWebReconcile() async {
    final Uri? host = context.read<FireflyService>().user?.host;
    final Uri? url = AssetReconciliationService.buildWebReconcileUri(
      host,
      widget.account.id,
    );
    if (url != null) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_reconciliationAccount == null) return;

    final double? target = _parsedTarget;
    if (target == null || (target - _currentBalance).abs() < 0.005) return;

    setState(() => _isSaving = true);
    try {
      final FireflyIii api = context.read<FireflyService>().api;
      await AssetReconciliationService.createReconciliation(
        api: api,
        assetAccount: widget.account,
        reconciliationAccount: _reconciliationAccount!,
        currentBalance: _currentBalance,
        targetBalance: target,
        date: _txDate,
        description: _descriptionController.text,
        notes: _notesController.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e, st) {
      log.severe('Failed to save reconciliation: $e', e, st);
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final double diff = _diff;
    final bool hasDiff = diff.abs() >= 0.005;
    final bool isPositive = diff > 0;
    final double? pct = _currentBalance.abs() > 0.005
        ? (diff / _currentBalance.abs()) * 100.0
        : null;
    final DateFormat dateFmt = DateFormat('dd/MM/yyyy');

    final Color diffColor = !hasDiff
        ? cs.onSurfaceVariant
        : (isPositive ? FtColors.incomeOf(context) : FtColors.coralOf(context));

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Cabecera
                Row(
                  children: <Widget>[
                    BankLogoBadge(
                      accountName: widget.account.attributes.name,
                      iban: widget.account.attributes.iban,
                      type: widget.account.attributes.type,
                      size: 40,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Ajustar valor del activo',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            widget.account.attributes.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: _isSaving
                          ? null
                          : () => Navigator.of(context).pop(false),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Saldo actual
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        'Valor actual',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        _currency.fmt(_currentBalance, context: context),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Estado cuenta de reconciliación
                if (_isLoadingMeta)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: LinearProgressIndicator(minHeight: 2.5),
                  )
                else if (_metaError != null)
                  _buildBanner(
                    context,
                    icon: Icons.error_outline,
                    color: cs.error,
                    text: 'Error al comprobar Firefly III: $_metaError',
                    actionLabel: 'Reintentar',
                    onAction: _loadInitialMetadata,
                  )
                else if (_reconciliationAccount == null)
                  _buildBanner(
                    context,
                    icon: Icons.info_outline,
                    color: cs.tertiary,
                    text:
                        'Tu instancia de Firefly III aún no tiene cuenta de reconciliación en ${_currency.attributes.code}. Por limitación de la API de Firefly, la primera debe crearse una vez desde la web.',
                    actionLabel: 'Abrir Firefly Web',
                    onAction: _openFireflyWebReconcile,
                    secondaryLabel: 'Comprobar',
                    onSecondary: _loadInitialMetadata,
                  ),

                // Campo de nuevo valor
                TextFormField(
                  controller: _valueController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Nuevo valor (${_currency.attributes.symbol})',
                    prefixIcon: const Icon(Icons.euro_rounded),
                    filled: true,
                    fillColor: cs.surfaceContainerLow,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  validator: (String? v) {
                    final double? parsed = _parseInputAmount(v ?? '');
                    if (parsed == null) {
                      return 'Introduce un importe válido';
                    }
                    if ((parsed - _currentBalance).abs() < 0.005) {
                      return 'El nuevo valor debe ser distinto al actual';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 10),

                // Preview de diferencia (revalorización / devaluación)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: diffColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: diffColor.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        !hasDiff
                            ? Icons.horizontal_rule_rounded
                            : (isPositive
                                  ? Icons.trending_up_rounded
                                  : Icons.trending_down_rounded),
                        color: diffColor,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          !hasDiff
                              ? 'Sin variación'
                              : (isPositive ? 'Revalorización' : 'Devaluación'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: diffColor,
                          ),
                        ),
                      ),
                      Text(
                        '${diff >= 0 ? '+' : ''}${_currency.fmt(diff, context: context)}'
                        '${pct != null && hasDiff ? ' (${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(2)}%)' : ''}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: diffColor,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Asistente IPV INE (desplegable)
                Card(
                  elevation: 0,
                  margin: EdgeInsets.zero,
                  color: cs.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Column(
                    children: <Widget>[
                      ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        leading: Icon(
                          Icons.home_work_outlined,
                          color: cs.primary,
                        ),
                        title: const Text(
                          'Estimar con IPV (INE España)',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: const Text(
                          'Índice oficial de precios de vivienda por CCAA',
                        ),
                        trailing: Icon(
                          _showIpvPanel
                              ? Icons.expand_less
                              : Icons.expand_more,
                        ),
                        onTap: () {
                          setState(() => _showIpvPanel = !_showIpvPanel);
                        },
                      ),
                      if (_showIpvPanel)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              const Divider(height: 1),
                              const SizedBox(height: 12),
                              DropdownButtonFormField<IpvRegion>(
                                initialValue: _selectedRegion,
                                isExpanded: true,
                                decoration: InputDecoration(
                                  labelText: 'Comunidad Autónoma',
                                  isDense: true,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                items: IneIpvService.regions
                                    .map(
                                      (IpvRegion r) =>
                                          DropdownMenuItem<IpvRegion>(
                                        value: r,
                                        child: Text(r.name),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (IpvRegion? r) {
                                  if (r == null) return;
                                  setState(() {
                                    _selectedRegion = r;
                                    _ipvEstimate = null;
                                  });
                                },
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 6,
                                children: IpvHousingType.values.map(
                                  (IpvHousingType t) => ChoiceChip(
                                    label: Text(t.label),
                                    selected: _selectedHousingType == t,
                                    onSelected: (_) {
                                      setState(() {
                                        _selectedHousingType = t;
                                        _ipvEstimate = null;
                                      });
                                    },
                                  ),
                                ).toList(),
                              ),
                              const SizedBox(height: 10),
                              InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => _pickDate(forIpvBase: true),
                                child: InputDecorator(
                                  decoration: InputDecoration(
                                    labelText: 'Fecha última valoración',
                                    isDense: true,
                                    prefixIcon: const Icon(
                                      Icons.event_outlined,
                                      size: 18,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: Text(
                                    '${dateFmt.format(_ipvBaseDate)} (T${IpvQuarterPoint.quarterFromMonth(_ipvBaseDate.month)} ${_ipvBaseDate.year})',
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              FilledButton.tonalIcon(
                                onPressed: _isLoadingIpv
                                    ? null
                                    : _fetchIpvEstimate,
                                icon: _isLoadingIpv
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.auto_graph_rounded),
                                label: Text(
                                  _isLoadingIpv
                                      ? 'Consultando INE...'
                                      : 'Calcular estimación IPV',
                                ),
                              ),
                              if (_ipvError != null) ...<Widget>[
                                const SizedBox(height: 8),
                                Text(
                                  _ipvError!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.error,
                                  ),
                                ),
                              ],
                              if (_ipvEstimate != null) ...<Widget>[
                                const SizedBox(height: 10),
                                _buildIpvResultCard(context, _ipvEstimate!),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Fecha del ajuste
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _pickDate(forIpvBase: false),
                  child: InputDecorator(
                    decoration: InputDecoration(
                      labelText: 'Fecha del ajuste',
                      prefixIcon: const Icon(Icons.calendar_today_outlined),
                      filled: true,
                      fillColor: cs.surfaceContainerLow,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(dateFmt.format(_txDate)),
                  ),
                ),
                const SizedBox(height: 12),

                // Descripción
                TextFormField(
                  controller: _descriptionController,
                  onChanged: (_) => _descriptionEditedManually = true,
                  decoration: InputDecoration(
                    labelText: 'Descripción',
                    prefixIcon: const Icon(Icons.description_outlined),
                    filled: true,
                    fillColor: cs.surfaceContainerLow,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  validator: (String? v) =>
                      (v == null || v.trim().isEmpty)
                          ? 'Introduce una descripción'
                          : null,
                ),
                const SizedBox(height: 12),

                // Notas
                TextFormField(
                  controller: _notesController,
                  maxLines: 3,
                  minLines: 2,
                  decoration: InputDecoration(
                    labelText: 'Notas / fuente (opcional)',
                    hintText: 'Ej. Tasación, Idealista, IPV INE...',
                    alignLabelWithHint: true,
                    filled: true,
                    fillColor: cs.surfaceContainerLow,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 18),

                // Botones
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    TextButton(
                      onPressed: _isSaving
                          ? null
                          : () => Navigator.of(context).pop(false),
                      child: const Text('Cancelar'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: (_isSaving ||
                              _isLoadingMeta ||
                              _reconciliationAccount == null ||
                              !hasDiff)
                          ? null
                          : _save,
                      icon: _isSaving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_rounded),
                      label: Text(
                        isPositive
                            ? 'Guardar revalorización'
                            : 'Guardar devaluación',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIpvResultCard(
    BuildContext context,
    IpvValuationEstimate est,
  ) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final bool positive = est.variationPct >= 0;
    final Color color =
        positive ? FtColors.incomeOf(context) : FtColors.coralOf(context);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                '${est.basePoint.label} → ${est.latestPoint.label}',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: cs.onSurfaceVariant,
                ),
              ),
              Text(
                '${positive ? '+' : ''}${est.variationPct.toStringAsFixed(2)}%',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Índices INE: ${est.basePoint.value.toStringAsFixed(3)} → ${est.latestPoint.value.toStringAsFixed(3)}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
          if (est.usedNearestBase)
            Text(
              'Trimestre exacto no disponible; usando ${est.basePoint.label} como base.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.tertiary,
              ),
            ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Valor sugerido',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    _currency.fmt(est.estimatedValue, context: context),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: color,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ],
              ),
              FilledButton.tonal(
                onPressed: () => _applyIpvEstimate(est),
                child: const Text('Aplicar'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBanner(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String text,
    required String actionLabel,
    required VoidCallback onAction,
    String? secondaryLabel,
    VoidCallback? onSecondary,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              if (secondaryLabel != null && onSecondary != null)
                TextButton(
                  onPressed: onSecondary,
                  child: Text(secondaryLabel),
                ),
              FilledButton.tonal(
                onPressed: onAction,
                child: Text(actionLabel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
