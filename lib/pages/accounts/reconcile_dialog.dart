import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/services/asset_reconciliation_service.dart';
import 'package:vibenance/services/ine_ipv_service.dart';
import 'package:vibenance/services/mivau_valuation_service.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/widgets/bank_logo_badge.dart';

final Logger log = Logger('Pages.Accounts.Reconcile');

enum _EstimatorMode { mivau, ipv, annual }

/// Diálogo para ajustar el valor de una cuenta de activo (revalorización o devaluación)
/// mediante una transacción `reconciliation` en Firefly III, con asistente opcional
/// de estimación: Valor Tasado MIVAU por provincia, IPV del INE por CCAA o tasa anual (%).
class ReconcileAssetDialog extends StatefulWidget {
  const ReconcileAssetDialog({super.key, required this.account});

  final AccountRead account;

  @override
  State<ReconcileAssetDialog> createState() => _ReconcileAssetDialogState();
}

class _ReconcileAssetDialogState extends State<ReconcileAssetDialog> {
  static const String _prefModePrefix = 'vibenance_reconcile_mode_';
  static const String _prefAnnualRatePrefix = 'vibenance_reconcile_rate_';

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _valueController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _notesController;
  late final TextEditingController _annualRateController;

  late final double _currentBalance;
  late final CurrencyRead _currency;

  DateTime _txDate = DateTime.now();
  bool _descriptionEditedManually = false;
  bool _isLoadingMeta = true;
  bool _isSaving = false;
  AccountRead? _reconciliationAccount;
  String? _metaError;

  // Estado del asistente de estimación
  bool _showAssistantPanel = false;
  _EstimatorMode _mode = _EstimatorMode.mivau;
  DateTime _baseDate = DateTime.now();

  // MIVAU (Provincia)
  MivauProvince _selectedProvince = MivauValuationService.provinces.first;
  bool _isLoadingMivau = false;
  MivauValuationEstimate? _mivauEstimate;
  String? _mivauError;

  // INE IPV (CCAA)
  IpvRegion _selectedRegion = IneIpvService.regions.first;
  IpvHousingType _selectedHousingType = IpvHousingType.general;
  bool _isLoadingIpv = false;
  IpvValuationEstimate? _ipvEstimate;
  String? _ipvError;

  @override
  void initState() {
    super.initState();
    _currentBalance =
        double.tryParse(widget.account.attributes.currentBalance ?? '0') ?? 0.0;

    final CurrencyRead defaultCurrency = context
        .read<FireflyService>()
        .defaultCurrency;
    _currency = CurrencyRead(
      id: widget.account.attributes.currencyId ?? defaultCurrency.id,
      type: 'currencies',
      attributes: CurrencyProperties(
        code:
            widget.account.attributes.currencyCode ??
            defaultCurrency.attributes.code,
        name:
            widget.account.attributes.currencyName ??
            defaultCurrency.attributes.name,
        symbol:
            widget.account.attributes.currencySymbol ??
            defaultCurrency.attributes.symbol,
        decimalPlaces:
            widget.account.attributes.currencyDecimalPlaces ??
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
    _annualRateController = TextEditingController(text: '-10');

    _valueController.addListener(_onValueChanged);
    _annualRateController.addListener(() => setState(() {}));
    _loadInitialMetadata();
  }

  @override
  void dispose() {
    _valueController.removeListener(_onValueChanged);
    _valueController.dispose();
    _descriptionController.dispose();
    _notesController.dispose();
    _annualRateController.dispose();
    super.dispose();
  }

  double? _parseInputAmount(String raw) {
    final String cleaned = raw.trim().replaceAll(' ', '');
    if (cleaned.isEmpty) return null;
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

  double? get _parsedAnnualRate =>
      _parseInputAmount(_annualRateController.text);

  AnnualRateEstimate? get _liveAnnualEstimate {
    final double? rate = _parsedAnnualRate;
    if (rate == null || _currentBalance <= 0) return null;
    return AssetReconciliationService.estimateAnnualRate(
      baseValue: _currentBalance,
      annualRatePct: rate,
      baseDate: _baseDate,
      targetDate: _txDate,
    );
  }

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
      final List<dynamic> results =
          await Future.wait<dynamic>(<Future<dynamic>>[
            AssetReconciliationService.findReconciliationAccount(
              api: api,
              assetAccount: widget.account,
            ),
            AssetReconciliationService.detectLastValuationDate(
              api: api,
              assetAccount: widget.account,
            ),
            IneIpvService.loadPreferences(widget.account.id),
            MivauValuationService.loadPreferredProvince(widget.account.id),
            SharedPreferences.getInstance(),
          ]);

      final AccountRead? reconcilAcc = results[0] as AccountRead?;
      final DateTime lastDate = results[1] as DateTime;
      final ({IpvRegion region, IpvHousingType type}) ipvPrefs =
          results[2] as ({IpvRegion region, IpvHousingType type});
      final MivauProvince province = results[3] as MivauProvince;
      final SharedPreferences prefs = results[4] as SharedPreferences;

      final String? savedMode = prefs.getString(
        '$_prefModePrefix${widget.account.id}',
      );
      final String? savedRate = prefs.getString(
        '$_prefAnnualRatePrefix${widget.account.id}',
      );

      _EstimatorMode mode = _EstimatorMode.mivau;
      for (final _EstimatorMode m in _EstimatorMode.values) {
        if (m.name == savedMode) {
          mode = m;
          break;
        }
      }

      if (!mounted) return;
      setState(() {
        _reconciliationAccount = reconcilAcc;
        _baseDate = lastDate;
        _selectedRegion = ipvPrefs.region;
        _selectedHousingType = ipvPrefs.type;
        _selectedProvince = province;
        _mode = mode;
        if (savedRate != null && savedRate.isNotEmpty) {
          _annualRateController.text = savedRate;
        }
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

  Future<void> _saveModePreference(_EstimatorMode mode) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_prefModePrefix${widget.account.id}', mode.name);
  }

  Future<void> _fetchMivauEstimate() async {
    if (_currentBalance <= 0) {
      setState(() {
        _mivauError =
            'El saldo actual debe ser positivo para aplicar el valor tasado MIVAU.';
      });
      return;
    }

    setState(() {
      _isLoadingMivau = true;
      _mivauError = null;
    });

    try {
      await Future.wait<void>(<Future<void>>[
        MivauValuationService.savePreferredProvince(
          widget.account.id,
          _selectedProvince,
        ),
        _saveModePreference(_EstimatorMode.mivau),
      ]);
      final MivauValuationEstimate estimate =
          await MivauValuationService.estimate(
            province: _selectedProvince,
            baseValue: _currentBalance,
            baseDate: _baseDate,
          );
      if (!mounted) return;
      setState(() {
        _mivauEstimate = estimate;
        _isLoadingMivau = false;
      });
    } catch (e, st) {
      log.warning('Error fetching MIVAU valuation: $e', e, st);
      if (!mounted) return;
      setState(() {
        _mivauError = 'No se pudo consultar el MIVAU: $e';
        _isLoadingMivau = false;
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
      await Future.wait<void>(<Future<void>>[
        IneIpvService.savePreferences(
          widget.account.id,
          _selectedRegion,
          _selectedHousingType,
        ),
        _saveModePreference(_EstimatorMode.ipv),
      ]);
      final IpvValuationEstimate estimate = await IneIpvService.estimate(
        region: _selectedRegion,
        housingType: _selectedHousingType,
        baseValue: _currentBalance,
        baseDate: _baseDate,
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

  void _applyMivauEstimate(MivauValuationEstimate est) {
    final int decimals = _currency.attributes.decimalPlaces ?? 2;
    _descriptionEditedManually = true;
    _valueController.text = est.estimatedValue.toStringAsFixed(decimals);
    final String verb = est.diffAmount >= 0 ? 'Revalorización' : 'Devaluación';
    _descriptionController.text =
        '$verb MIVAU (${est.province.name}, ${est.basePoint.label} → ${est.latestPoint.label})';
    _notesController.text = est.buildNote(_currency.attributes.symbol);
    setState(() {});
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

  Future<void> _applyAnnualEstimate(AnnualRateEstimate est) async {
    final int decimals = _currency.attributes.decimalPlaces ?? 2;
    _descriptionEditedManually = true;
    _valueController.text = est.estimatedValue.toStringAsFixed(decimals);
    final String verb = est.diffAmount >= 0 ? 'Revalorización' : 'Devaluación';
    final String sign = est.annualRatePct >= 0 ? '+' : '';
    _descriptionController.text =
        '$verb ${widget.account.attributes.name} ($sign${est.annualRatePct.toStringAsFixed(1)}%/año)';
    _notesController.text = est.buildNote(_currency.attributes.symbol);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_prefAnnualRatePrefix${widget.account.id}',
      _annualRateController.text.trim(),
    );
    await _saveModePreference(_EstimatorMode.annual);
    if (mounted) setState(() {});
  }

  Future<void> _pickDate({required bool forBase}) async {
    final DateTime initial = forBase ? _baseDate : _txDate;
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1995, 1, 1),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (forBase) {
        _baseDate = picked;
        _ipvEstimate = null;
        _mivauEstimate = null;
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

                // Preview de diferencia
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: diffColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: diffColor.withValues(alpha: 0.3)),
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

                // Asistente de estimación (MIVAU Provincia / IPV INE / Tasa anual)
                _buildAssistantCard(context, dateFmt),
                const SizedBox(height: 14),

                // Fecha del ajuste
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _pickDate(forBase: false),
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
                  validator: (String? v) => (v == null || v.trim().isEmpty)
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
                    hintText: 'Ej. Tasación, MIVAU, IPV INE, depreciación...',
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
                      onPressed:
                          (_isSaving ||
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

  Widget _buildAssistantCard(BuildContext context, DateFormat dateFmt) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Column(
        children: <Widget>[
          ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            leading: Icon(Icons.auto_graph_rounded, color: cs.primary),
            title: const Text(
              'Asistente de estimación',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: const Text('Provincia (MIVAU) · CCAA (INE) · Tasa anual'),
            trailing: Icon(
              _showAssistantPanel ? Icons.expand_less : Icons.expand_more,
            ),
            onTap: () {
              setState(() => _showAssistantPanel = !_showAssistantPanel);
            },
          ),
          if (_showAssistantPanel)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const Divider(height: 1),
                  const SizedBox(height: 12),
                  SegmentedButton<_EstimatorMode>(
                    showSelectedIcon: false,
                    segments: const <ButtonSegment<_EstimatorMode>>[
                      ButtonSegment<_EstimatorMode>(
                        value: _EstimatorMode.mivau,
                        label: Text('Provincia'),
                      ),
                      ButtonSegment<_EstimatorMode>(
                        value: _EstimatorMode.ipv,
                        label: Text('IPV CCAA'),
                      ),
                      ButtonSegment<_EstimatorMode>(
                        value: _EstimatorMode.annual,
                        label: Text('% Anual'),
                      ),
                    ],
                    selected: <_EstimatorMode>{_mode},
                    onSelectionChanged: (Set<_EstimatorMode> sel) {
                      setState(() => _mode = sel.first);
                    },
                  ),
                  const SizedBox(height: 12),
                  if (_mode == _EstimatorMode.mivau)
                    _buildMivauControls(context, dateFmt)
                  else if (_mode == _EstimatorMode.ipv)
                    _buildIpvControls(context, dateFmt)
                  else
                    _buildAnnualControls(context, dateFmt),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBaseDateField(DateFormat dateFmt, {required bool showQuarter}) {
    final String label = showQuarter
        ? '${dateFmt.format(_baseDate)} (T${IpvQuarterPoint.quarterFromMonth(_baseDate.month)} ${_baseDate.year})'
        : dateFmt.format(_baseDate);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _pickDate(forBase: true),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: 'Fecha última valoración',
          isDense: true,
          prefixIcon: const Icon(Icons.event_outlined, size: 18),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Text(label),
      ),
    );
  }

  Widget _buildMivauControls(BuildContext context, DateFormat dateFmt) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'Valor tasado oficial (€/m²) por provincia del Ministerio de Vivienda.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<MivauProvince>(
          initialValue: _selectedProvince,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Provincia',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          items: MivauValuationService.provinces
              .map(
                (MivauProvince p) => DropdownMenuItem<MivauProvince>(
                  value: p,
                  child: Text(p.name),
                ),
              )
              .toList(),
          onChanged: (MivauProvince? p) {
            if (p == null) return;
            setState(() {
              _selectedProvince = p;
              _mivauEstimate = null;
            });
          },
        ),
        const SizedBox(height: 10),
        _buildBaseDateField(dateFmt, showQuarter: true),
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          onPressed: _isLoadingMivau ? null : _fetchMivauEstimate,
          icon: _isLoadingMivau
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.location_city_outlined),
          label: Text(
            _isLoadingMivau
                ? 'Consultando MIVAU...'
                : 'Calcular por provincia (MIVAU)',
          ),
        ),
        if (_mivauError != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            _mivauError!,
            style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
          ),
        ],
        if (_mivauEstimate != null) ...<Widget>[
          const SizedBox(height: 10),
          _buildEstimateResultCard(
            context,
            periodLabel:
                '${_mivauEstimate!.basePoint.label} → ${_mivauEstimate!.latestPoint.label}',
            detailLine:
                'Valor tasado: ${_mivauEstimate!.basePoint.eurPerM2.toStringAsFixed(1)} → ${_mivauEstimate!.latestPoint.eurPerM2.toStringAsFixed(1)} €/m²',
            variationPct: _mivauEstimate!.variationPct,
            estimatedValue: _mivauEstimate!.estimatedValue,
            warningLine: _mivauEstimate!.usedNearestBase
                ? 'Trimestre exacto no disponible; usando ${_mivauEstimate!.basePoint.label} como base.'
                : null,
            onApply: () => _applyMivauEstimate(_mivauEstimate!),
          ),
        ],
      ],
    );
  }

  Widget _buildIpvControls(BuildContext context, DateFormat dateFmt) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'Índice de Precios de Vivienda (INE) por Comunidad Autónoma.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<IpvRegion>(
          initialValue: _selectedRegion,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Comunidad Autónoma',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          items: IneIpvService.regions
              .map(
                (IpvRegion r) =>
                    DropdownMenuItem<IpvRegion>(value: r, child: Text(r.name)),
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
          children: IpvHousingType.values
              .map(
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
              )
              .toList(),
        ),
        const SizedBox(height: 10),
        _buildBaseDateField(dateFmt, showQuarter: true),
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          onPressed: _isLoadingIpv ? null : _fetchIpvEstimate,
          icon: _isLoadingIpv
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.home_work_outlined),
          label: Text(
            _isLoadingIpv ? 'Consultando INE...' : 'Calcular estimación IPV',
          ),
        ),
        if (_ipvError != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            _ipvError!,
            style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
          ),
        ],
        if (_ipvEstimate != null) ...<Widget>[
          const SizedBox(height: 10),
          _buildEstimateResultCard(
            context,
            periodLabel:
                '${_ipvEstimate!.basePoint.label} → ${_ipvEstimate!.latestPoint.label}',
            detailLine:
                'Índices INE: ${_ipvEstimate!.basePoint.value.toStringAsFixed(3)} → ${_ipvEstimate!.latestPoint.value.toStringAsFixed(3)}',
            variationPct: _ipvEstimate!.variationPct,
            estimatedValue: _ipvEstimate!.estimatedValue,
            warningLine: _ipvEstimate!.usedNearestBase
                ? 'Trimestre exacto no disponible; usando ${_ipvEstimate!.basePoint.label} como base.'
                : null,
            onApply: () => _applyIpvEstimate(_ipvEstimate!),
          ),
        ],
      ],
    );
  }

  Widget _buildAnnualControls(BuildContext context, DateFormat dateFmt) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final AnnualRateEstimate? est = _liveAnnualEstimate;
    const List<double> presets = <double>[-15, -10, -5, 3, 5];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'Ideal para vehículos (depreciación) u otros activos con variación anual estimada.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _annualRateController,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          decoration: InputDecoration(
            labelText: 'Tasa anual (% / año)',
            hintText: 'Ej. -12 para depreciación o +4 para revalorización',
            isDense: true,
            suffixText: '%/año',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: presets.map((double rate) {
            final String label = '${rate > 0 ? '+' : ''}${rate.toInt()}%';
            final bool selected = _parsedAnnualRate == rate;
            return ChoiceChip(
              label: Text(label),
              selected: selected,
              onSelected: (_) {
                _annualRateController.text = rate.toInt().toString();
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 10),
        _buildBaseDateField(dateFmt, showQuarter: false),
        if (est != null) ...<Widget>[
          const SizedBox(height: 10),
          _buildEstimateResultCard(
            context,
            periodLabel:
                '${dateFmt.format(est.baseDate)} → ${dateFmt.format(est.targetDate)}',
            detailLine:
                '${est.elapsedDays} días (${est.elapsedYears.toStringAsFixed(2)} años) al ${est.annualRatePct >= 0 ? '+' : ''}${est.annualRatePct.toStringAsFixed(1)}%/año',
            variationPct: est.variationPct,
            estimatedValue: est.estimatedValue,
            onApply: () => _applyAnnualEstimate(est),
          ),
        ],
      ],
    );
  }

  Widget _buildEstimateResultCard(
    BuildContext context, {
    required String periodLabel,
    required String detailLine,
    required double variationPct,
    required double estimatedValue,
    String? warningLine,
    required VoidCallback onApply,
  }) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final bool positive = variationPct >= 0;
    final Color color = positive
        ? FtColors.incomeOf(context)
        : FtColors.coralOf(context);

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
              Flexible(
                child: Text(
                  periodLabel,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              Text(
                '${positive ? '+' : ''}${variationPct.toStringAsFixed(2)}%',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            detailLine,
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
          if (warningLine != null)
            Text(
              warningLine,
              style: theme.textTheme.bodySmall?.copyWith(color: cs.tertiary),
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
                    _currency.fmt(estimatedValue, context: context),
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
                onPressed: onApply,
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
                child: Text(text, style: Theme.of(context).textTheme.bodySmall),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              if (secondaryLabel != null && onSecondary != null)
                TextButton(onPressed: onSecondary, child: Text(secondaryLabel)),
              FilledButton.tonal(onPressed: onAction, child: Text(actionLabel)),
            ],
          ),
        ],
      ),
    );
  }
}
