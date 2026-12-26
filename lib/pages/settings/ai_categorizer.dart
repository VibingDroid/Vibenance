import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/pages/settings/widgets.dart';
import 'package:vibenance/services/ai_categorizer.dart';
import 'package:vibenance/services/push_notification_service.dart';
import 'package:vibenance/settings.dart';
import 'package:vibenance/theme.dart';

final Logger log = Logger("Pages.Settings.AICategorizer");

enum _ConnectionTestKind { success, warning, error }

class _ConnectionTestResult {
  const _ConnectionTestResult(this.kind, this.message);

  final _ConnectionTestKind kind;
  final String message;
}

class AICategorizerSettingsPage extends StatefulWidget {
  const AICategorizerSettingsPage({super.key});

  @override
  State<AICategorizerSettingsPage> createState() =>
      _AICategorizerSettingsPageState();
}

class _AICategorizerSettingsPageState extends State<AICategorizerSettingsPage> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _keyController = TextEditingController();
  final FocusNode _urlFocusNode = FocusNode();
  final FocusNode _keyFocusNode = FocusNode();
  bool _testing = false;
  bool _obscureKey = true;
  bool _controllersInitialized = false;
  _ConnectionTestResult? _testResult;
  Future<bool>? _reviewPushFuture;

  @override
  void initState() {
    super.initState();
    _urlFocusNode.addListener(_onUrlFocusChange);
    _keyFocusNode.addListener(_onKeyFocusChange);
    if (!kIsWeb && Platform.isAndroid) {
      _reviewPushFuture = PushNotificationService().isReviewEnabled();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_controllersInitialized) {
      final SettingsProvider settings = context.read<SettingsProvider>();
      _urlController.text = settings.aiCategorizerUrl;
      _keyController.text = settings.aiCategorizerKey ?? "";
      _controllersInitialized = true;
    }
  }

  void _onUrlFocusChange() {
    if (!_urlFocusNode.hasFocus) {
      _saveUrl();
    }
  }

  void _onKeyFocusChange() {
    if (!_keyFocusNode.hasFocus) {
      _saveKey();
    }
  }

  Future<void> _saveUrl() async {
    final SettingsProvider settings = context.read<SettingsProvider>();
    final String url = _urlController.text.trim();
    if (url.isEmpty) {
      return;
    }
    await settings.setAICategorizerUrl(url);
  }

  Future<void> _saveKey() async {
    final SettingsProvider settings = context.read<SettingsProvider>();
    final String key = _keyController.text.trim();
    await settings.setAICategorizerKey(key.isEmpty ? null : key);
  }

  Future<void> _saveAll() async {
    await _saveUrl();
    await _saveKey();
  }

  Future<void> _testConnection() async {
    await _saveAll();
    if (!mounted) return;

    final SettingsProvider settings = context.read<SettingsProvider>();
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);

    if (!settings.aiCategorizerEnabled) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text("Activa el clasificador antes de probar"),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final AICategorizerClient client = AICategorizerClient(
        baseUrl: settings.aiCategorizerUrl,
        apiKey: settings.aiCategorizerKey,
      );
      final AICategorizerConfig config = await client.getConfig();
      if (!mounted) return;
      if (config.configured) {
        final String text =
            "Conectado correctamente · Proveedor: ${config.aiProvider}";
        setState(() {
          _testResult = _ConnectionTestResult(
            _ConnectionTestKind.success,
            text,
          );
        });
        messenger.showSnackBar(
          SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
        );
      } else {
        const String text =
            "Conectado, pero el clasificador no está configurado. Revisa la configuración del servicio.";
        setState(() {
          _testResult = const _ConnectionTestResult(
            _ConnectionTestKind.warning,
            text,
          );
        });
        messenger.showSnackBar(
          const SnackBar(
            content: Text(text),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on AICategorizerException catch (e) {
      if (!mounted) return;
      final String text = "Error de conexión: ${e.message}";
      setState(() {
        _testResult = _ConnectionTestResult(_ConnectionTestKind.error, text);
      });
      messenger.showSnackBar(
        SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
      );
    } catch (e) {
      if (!mounted) return;
      final String text = "Error de conexión: $e";
      setState(() {
        _testResult = _ConnectionTestResult(_ConnectionTestKind.error, text);
      });
      messenger.showSnackBar(
        SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
      );
    } finally {
      if (mounted) {
        setState(() => _testing = false);
      }
    }
  }

  @override
  void dispose() {
    _urlFocusNode.removeListener(_onUrlFocusChange);
    _keyFocusNode.removeListener(_onKeyFocusChange);
    _urlFocusNode.dispose();
    _keyFocusNode.dispose();
    _urlController.dispose();
    _keyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SettingsProvider settings = context.watch<SettingsProvider>();
    final bool enabled = settings.aiCategorizerEnabled;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color aiColor = isDark ? FtColors.aiLayerDark : FtColors.aiLayer;
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return PopScope(
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) {
          _saveAll();
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text("Clasificador IA")),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          primary: false,
          children: <Widget>[
            SettingsSection(
              title: "Estado",
              icon: Icons.auto_awesome_outlined,
              footer:
                  "Conecta una instancia de FireflyIII-AI-Categorizer para categorizar automáticamente tus movimientos y revisar los pendientes desde la app.",
              children: <Widget>[
                SwitchListTile.adaptive(
                  title: const Text("Activar clasificador IA"),
                  subtitle: const Text("Usar FireflyIII-AI-Categorizer"),
                  value: enabled,
                  secondary: SettingsIconBadge(
                    icon: Icons.auto_awesome_rounded,
                    color: aiColor,
                  ),
                  onChanged: (bool value) =>
                      settings.setAICategorizerEnabled(value),
                ),
              ],
            ),
            if (enabled) ...<Widget>[
              SettingsSection(
                title: "Conexión",
                icon: Icons.link_rounded,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        TextField(
                          controller: _urlController,
                          focusNode: _urlFocusNode,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.next,
                          autocorrect: false,
                          onSubmitted: (_) => _saveUrl(),
                          decoration: InputDecoration(
                            labelText: "URL del clasificador",
                            hintText: "http://127.0.0.1:3000",
                            prefixIcon: const Icon(Icons.link_rounded),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                FtTheme.radiusSmall,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _keyController,
                          focusNode: _keyFocusNode,
                          obscureText: _obscureKey,
                          textInputAction: TextInputAction.done,
                          autocorrect: false,
                          onSubmitted: (_) => _saveKey(),
                          decoration: InputDecoration(
                            labelText: "API Key / token (opcional)",
                            helperText:
                                "Bearer token o par TokenID.Token para proxy SSO (ej: id.secreto)",
                            helperMaxLines: 2,
                            prefixIcon: const Icon(Icons.vpn_key_outlined),
                            suffixIcon: IconButton(
                              tooltip: _obscureKey
                                  ? "Mostrar clave"
                                  : "Ocultar clave",
                              icon: Icon(
                                _obscureKey
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                              onPressed: () =>
                                  setState(() => _obscureKey = !_obscureKey),
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                FtTheme.radiusSmall,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.tonalIcon(
                          icon: _testing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator.adaptive(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.network_check_rounded),
                          label: Text(
                            _testing ? "Probando..." : "Probar conexión",
                          ),
                          onPressed: _testing ? null : _testConnection,
                        ),
                        if (_testResult != null) ...<Widget>[
                          const SizedBox(height: 12),
                          _ConnectionTestBanner(
                            result: _testResult!,
                            scheme: scheme,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (!kIsWeb && Platform.isAndroid && _reviewPushFuture != null)
                SettingsSection(
                  title: "Avisos",
                  icon: Icons.notifications_none_rounded,
                  children: <Widget>[
                    FutureBuilder<bool>(
                      future: _reviewPushFuture,
                      builder: (BuildContext context, AsyncSnapshot<bool> snap) {
                        final bool notifyReview = snap.data ?? true;
                        final Color badgeColor = notifyReview
                            ? FtColors.warningOf(context)
                            : scheme.onSurfaceVariant;
                        return SwitchListTile.adaptive(
                          title: const Text("Notificar revisiones pendientes"),
                          subtitle: const Text(
                            "Aviso push cuando haya movimientos con revisión manual pendiente",
                          ),
                          value: notifyReview,
                          secondary: SettingsIconBadge(
                            icon: notifyReview
                                ? Icons.notifications_active_outlined
                                : Icons.notifications_off_outlined,
                            color: badgeColor,
                          ),
                          onChanged:
                              snap.connectionState == ConnectionState.done
                              ? (bool value) async {
                                  await PushNotificationService()
                                      .setReviewEnabled(value);
                                  if (mounted) {
                                    setState(() {
                                      _reviewPushFuture =
                                          PushNotificationService()
                                              .isReviewEnabled();
                                    });
                                  }
                                }
                              : null,
                        );
                      },
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ConnectionTestBanner extends StatelessWidget {
  const _ConnectionTestBanner({required this.result, required this.scheme});

  final _ConnectionTestResult result;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final (Color color, IconData icon) = switch (result.kind) {
      _ConnectionTestKind.success => (
        FtColors.incomeOf(context),
        Icons.check_circle_outline_rounded,
      ),
      _ConnectionTestKind.warning => (
        FtColors.warningOf(context),
        Icons.warning_amber_rounded,
      ),
      _ConnectionTestKind.error => (
        FtColors.expenseOf(context),
        Icons.error_outline_rounded,
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(FtTheme.radiusSmall),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.35 : 0.25),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              result.message,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 13,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
