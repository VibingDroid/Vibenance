// ignore_for_file: deprecated_member_use

import 'dart:io';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:logging/logging.dart';
import 'package:material_color_utilities/material_color_utilities.dart'
    show CorePalette;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:quick_actions/quick_actions.dart';
import 'package:vibenance/app.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/extensions.dart';
import 'package:vibenance/generated/l10n/app_localizations.dart';
import 'package:vibenance/notificationlistener.dart';
import 'package:vibenance/pages/settings/ai_categorizer.dart';
import 'package:vibenance/pages/settings/connection.dart';
import 'package:vibenance/pages/settings/debug.dart';
import 'package:vibenance/pages/settings/importer.dart';
import 'package:vibenance/pages/settings/notifications.dart';
import 'package:vibenance/pages/settings/push_notifications.dart';
import 'package:vibenance/pages/settings/widgets.dart';
import 'package:vibenance/services/push_notification_service.dart';
import 'package:vibenance/settings.dart';
import 'package:vibenance/theme.dart';
import 'package:vibenance/updater.dart';
import 'package:vibenance/widgets/logo.dart';

final Logger log = Logger("Pages.Settings");

String _formatLocaleLabel(String tag) {
  const Map<String, String> labels = <String, String>{
    'ca': 'Català',
    'cs': 'Čeština',
    'de': 'Deutsch',
    'el': 'Ελληνικά',
    'en': 'English',
    'es': 'Español',
    'fa': 'فارسی',
    'fr': 'Français',
    'hu': 'Magyar',
    'id': 'Bahasa Indonesia',
    'it': 'Italiano',
    'ja': '日本語',
    'nl': 'Nederlands',
    'pl': 'Polski',
    'pt': 'Português',
    'pt-BR': 'Português (Brasil)',
    'pt_BR': 'Português (Brasil)',
    'ru': 'Русский',
    'sl': 'Slovenščina',
    'tr': 'Türkçe',
    'uk': 'Українська',
    'zh': '中文',
    'zh-CN': '中文 (简体)',
    'zh_CN': '中文 (简体)',
    'zh-TW': '中文 (繁體)',
    'zh_TW': '中文 (繁體)',
  };
  final String? pretty = labels[tag] ?? labels[tag.replaceAll('_', '-')];
  return pretty != null ? '$pretty ($tag)' : tag;
}

String _formatServiceHost(String rawUrl) {
  final Uri? uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || uri.host.isEmpty) {
    return rawUrl;
  }
  return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => SettingsPageState();
}

class SettingsPageState extends State<SettingsPage>
    with SingleTickerProviderStateMixin {
  final Logger log = Logger("Pages.Settings.Page");

  late Future<CorePalette?> _corePaletteFuture;
  late Future<PackageInfo> _packageInfoFuture;
  Future<bool>? _selfUpdateAllowedFuture;
  Future<UpdateChannel>? _updateChannelFuture;
  Future<List<bool>>? _pushStatusFuture;
  Future<NotificationListenerStatus>? _nlStatusFuture;

  @override
  void initState() {
    super.initState();
    _corePaletteFuture = DynamicColorPlugin.getCorePalette();
    _packageInfoFuture = PackageInfo.fromPlatform();
    if (!kIsWeb && Platform.isAndroid) {
      _selfUpdateAllowedFuture = AppUpdater.isSelfUpdateAllowed();
      _refreshAndroidStatuses();
    }
  }

  void _refreshAndroidStatuses() {
    if (!kIsWeb && Platform.isAndroid) {
      _updateChannelFuture = AppUpdater.getUpdateChannel();
      _pushStatusFuture = Future.wait<bool>(<Future<bool>>[
        PushNotificationService().isEnabled(),
        PushNotificationService().isReviewEnabled(),
      ]);
      _nlStatusFuture = nlStatus();
    }
  }

  @override
  Widget build(BuildContext context) {
    log.finest(() => "build()");

    final SettingsProvider settings = context.read<SettingsProvider>();
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color primary = FtColors.primaryOf(context);
    final Color income = FtColors.incomeOf(context);
    final Color warning = FtColors.warningOf(context);
    final Color expense = FtColors.expenseOf(context);
    final Color aiColor = isDark ? FtColors.aiLayerDark : FtColors.aiLayer;
    final Color syncColor = isDark
        ? FtColors.syncLayerDark
        : FtColors.syncLayer;
    final Color muted = scheme.onSurfaceVariant;

    final bool aiEnabled = context.select(
      (SettingsProvider s) => s.aiCategorizerEnabled,
    );
    final String aiUrl = context.select(
      (SettingsProvider s) => s.aiCategorizerUrl,
    );
    final bool hideAmounts = context.select(
      (SettingsProvider s) => s.hideAmounts,
    );
    final bool lockEnabled = context.select((SettingsProvider s) => s.lock);
    final bool useServerTime = context.select(
      (SettingsProvider s) => s.useServerTime,
    );
    final bool debugEnabled = context.select((SettingsProvider s) => s.debug);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      primary: false,
      children: <Widget>[
        SettingsSection(
          title: "Apariencia y visualización",
          icon: Icons.tune_rounded,
          children: <Widget>[
            ListTile(
              title: Text(S.of(context).settingsLanguage),
              subtitle: Text(_formatLocaleLabel(S.of(context).localeName)),
              leading: SettingsIconBadge(
                icon: Icons.language_rounded,
                color: primary,
              ),
              trailing: const SettingsNavTrailing(),
              onTap: () {
                showDialog<Locale?>(
                  context: context,
                  builder: (BuildContext context) => const LanguageDialog(),
                ).then((Locale? locale) async {
                  if (locale == null) {
                    return;
                  }
                  await settings.setLocale(locale);
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted) return;
                    const QuickActions().setShortcutItems(<ShortcutItem>[
                      ShortcutItem(
                        type: "action_transaction_add",
                        localizedTitle: S.of(context).transactionTitleAdd,
                        icon: "action_icon_add",
                      ),
                    ]);
                  });
                });
              },
            ),
            FutureBuilder<CorePalette?>(
              future: _corePaletteFuture,
              builder:
                  (BuildContext context, AsyncSnapshot<CorePalette?> snapshot) {
                    String dynamicColor = "";
                    bool dynamicColorAvailable = false;
                    if (snapshot.connectionState == .done &&
                        snapshot.hasData &&
                        snapshot.data != null) {
                      dynamicColorAvailable = true;
                      if (context.select(
                        (SettingsProvider s) => s.dynamicColors,
                      )) {
                        dynamicColor =
                            " · ${S.of(context).settingsThemeDynamicColors}";
                      }
                    }
                    return ListTile(
                      title: Text(S.of(context).settingsTheme),
                      subtitle: Text(
                        "${S.of(context).settingsThemeValue(context.select((SettingsProvider s) => s.theme).toString().split('.').last)}$dynamicColor",
                      ),
                      leading: SettingsIconBadge(
                        icon: Icons.palette_outlined,
                        color: aiColor,
                      ),
                      trailing: const SettingsNavTrailing(),
                      onTap: () {
                        showDialog<ThemeMode?>(
                          context: context,
                          builder: (BuildContext context) => ThemeDialog(
                            dynamicColorAvailable: dynamicColorAvailable,
                          ),
                        ).then((ThemeMode? theme) {
                          if (theme == null) {
                            return;
                          }
                          settings.setTheme(theme);
                        });
                      },
                    );
                  },
            ),
            ListTile(
              title: const Text("Periodo por defecto de gráficos"),
              subtitle: Text(
                "${context.select((SettingsProvider s) => s.homePatrimonyPeriod.label)} · Patrimonio y Evolución",
              ),
              leading: SettingsIconBadge(
                icon: Icons.show_chart_rounded,
                color: syncColor,
              ),
              trailing: const SettingsNavTrailing(),
              onTap: () {
                showDialog<HomePatrimonyPeriod>(
                  context: context,
                  builder: (BuildContext context) =>
                      const HomePatrimonyPeriodDialog(),
                ).then((HomePatrimonyPeriod? period) {
                  if (period != null) {
                    settings.setHomePatrimonyPeriod(period);
                  }
                });
              },
            ),
          ],
        ),
        SettingsSection(
          title: "Privacidad y seguridad",
          icon: Icons.shield_outlined,
          children: <Widget>[
            SwitchListTile.adaptive(
              title: Text(S.of(context).settingsLockscreen),
              subtitle: Text(S.of(context).settingsLockscreenHelp),
              value: lockEnabled,
              secondary: SettingsIconBadge(
                icon: lockEnabled
                    ? Icons.lock_rounded
                    : Icons.lock_outline_rounded,
                color: lockEnabled ? income : muted,
              ),
              onChanged: (bool value) async {
                final S l10n = S.of(context);
                final ScaffoldMessengerState msg = ScaffoldMessenger.of(
                  context,
                );
                final String cancelButtonLabel = MaterialLocalizations.of(
                  context,
                ).cancelButtonLabel;
                if (value == true) {
                  final LocalAuthentication auth = LocalAuthentication();
                  final bool canAuth =
                      await auth.isDeviceSupported() ||
                      await auth.canCheckBiometrics;
                  if (!canAuth) {
                    log.warning("no auth method supported");
                    return;
                  }
                  log.finest("trying authentication");
                  late bool authed;
                  try {
                    authed = await auth.authenticate(
                      localizedReason: l10n.settingsLockscreenInitial,
                      persistAcrossBackgrounding: true,
                      sensitiveTransaction: false,
                      biometricOnly: false,
                      authMessages: <AuthMessages>[
                        AndroidAuthMessages(
                          signInTitle: l10n.settingsLockscreen,
                          signInHint: l10n.settingsLockscreenInitial,
                          cancelButton: cancelButtonLabel,
                        ),
                      ],
                    );
                  } catch (e, stackTrace) {
                    log.severe("auth failed", e, stackTrace);
                    msg.showSnackBar(
                      SnackBar(
                        content: Text(l10n.errorUnknown),
                        behavior: .floating,
                      ),
                    );
                    return;
                  }

                  if (!authed) {
                    log.warning("authentication was cancelled");
                    return;
                  }
                }
                settings.lock = value;
              },
            ),
            SwitchListTile.adaptive(
              title: const Text("Ocultar importes"),
              subtitle: const Text(
                "Sustituir saldos e importes por •••• en toda la app",
              ),
              value: hideAmounts,
              secondary: SettingsIconBadge(
                icon: hideAmounts
                    ? Icons.visibility_off_rounded
                    : Icons.visibility_outlined,
                color: hideAmounts ? primary : muted,
              ),
              onChanged: (bool value) => settings.hideAmounts = value,
            ),
          ],
        ),
        SettingsSection(
          title: "Servidor y servicios",
          icon: Icons.hub_outlined,
          children: <Widget>[
            ListTile(
              title: Text(S.of(context).settingsServerConnection),
              subtitle: Text(
                context.select((FireflyService f) {
                  final Uri? host = f.user?.host;
                  if (host == null) {
                    return "Sin servidor configurado";
                  }
                  final List<String> segments = <String>[...host.pathSegments];
                  if (segments.isNotEmpty && segments.last == "api") {
                    segments.removeLast();
                  }
                  return host.replace(pathSegments: segments).toString();
                }),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              leading: SettingsIconBadge(
                icon: Icons.cloud_outlined,
                color: primary,
              ),
              trailing: const SettingsNavTrailing(),
              onTap: () {
                showDialog<void>(
                  context: context,
                  builder: (BuildContext context) => const ConnectionDialog(),
                );
              },
            ),
            SwitchListTile.adaptive(
              title: Text(S.of(context).settingsUseServerTimezone),
              subtitle: const Text(
                "Usar la hora del servidor en lugar de la del dispositivo",
              ),
              value: useServerTime,
              secondary: SettingsIconBadge(
                icon: useServerTime
                    ? Icons.schedule_rounded
                    : Icons.schedule_outlined,
                color: useServerTime ? syncColor : muted,
              ),
              onChanged: (bool value) async {
                await context.read<FireflyService>().tzHandler.setUseServerTime(
                  value,
                );
                settings.useServerTime = value;
              },
            ),
            ListTile(
              title: const Text("Clasificador IA"),
              subtitle: Text(
                aiEnabled
                    ? _formatServiceHost(aiUrl)
                    : "Categorización automática de movimientos",
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              leading: SettingsIconBadge(
                icon: Icons.auto_awesome_rounded,
                color: aiColor,
              ),
              trailing: SettingsNavTrailing(
                status: SettingsStatusChip(
                  label: aiEnabled ? "Activo" : "Inactivo",
                  color: aiEnabled ? aiColor : muted,
                ),
              ),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (BuildContext context) =>
                        const AICategorizerSettingsPage(),
                  ),
                );
                if (mounted) {
                  setState(_refreshAndroidStatuses);
                }
              },
            ),
            ListTile(
              title: const Text("Importación bancaria"),
              subtitle: const Text(
                "Estado de cuotas, historial y ejecución manual",
              ),
              leading: SettingsIconBadge(
                icon: Icons.cloud_sync_outlined,
                color: syncColor,
              ),
              trailing: const SettingsNavTrailing(),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (BuildContext context) => const SettingsImporter(),
                  ),
                );
              },
            ),
          ],
        ),
        if (!kIsWeb && Platform.isAndroid)
          SettingsSection(
            title: "Notificaciones",
            icon: Icons.notifications_none_rounded,
            children: <Widget>[
              FutureBuilder<List<bool>>(
                future: _pushStatusFuture,
                builder:
                    (BuildContext context, AsyncSnapshot<List<bool>> snapshot) {
                      final bool movEnabled = snapshot.data?[0] ?? true;
                      final bool revEnabled = snapshot.data?[1] ?? true;
                      final bool anyEnabled = movEnabled || revEnabled;
                      final String pushSubtitle;
                      if (movEnabled && revEnabled) {
                        pushSubtitle =
                            "Nuevos movimientos y revisiones del clasificador";
                      } else if (movEnabled) {
                        pushSubtitle = "Solo nuevos movimientos importados";
                      } else if (revEnabled) {
                        pushSubtitle =
                            "Solo revisiones pendientes del clasificador";
                      } else {
                        pushSubtitle = "Sin avisos push automáticos";
                      }
                      return ListTile(
                        title: const Text("Notificaciones push"),
                        subtitle: Text(
                          pushSubtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        leading: SettingsIconBadge(
                          icon: anyEnabled
                              ? Icons.notifications_active_outlined
                              : Icons.notifications_off_outlined,
                          color: anyEnabled ? warning : muted,
                        ),
                        trailing: SettingsNavTrailing(
                          status: SettingsStatusChip(
                            label: anyEnabled ? "Activo" : "Inactivo",
                            color: anyEnabled ? income : muted,
                          ),
                        ),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (BuildContext context) =>
                                  const PushNotificationsSettingsPage(),
                            ),
                          );
                          if (mounted) {
                            setState(_refreshAndroidStatuses);
                          }
                        },
                      );
                    },
              ),
              FutureBuilder<NotificationListenerStatus>(
                future: _nlStatusFuture,
                builder:
                    (
                      BuildContext context,
                      AsyncSnapshot<NotificationListenerStatus> snapshot,
                    ) {
                      final S l10n = S.of(context);
                      late String subtitle;
                      SettingsStatusChip? statusChip;
                      Color iconColor = primary;

                      if (snapshot.connectionState == .done &&
                          snapshot.hasData) {
                        if (!snapshot.data!.servicePermission ||
                            !snapshot.data!.notificationPermission) {
                          subtitle = l10n.settingsNLPermissionNotGranted;
                          iconColor = warning;
                          statusChip = SettingsStatusChip(
                            label: "Sin permiso",
                            color: warning,
                          );
                        } else if (!snapshot.data!.serviceRunning) {
                          subtitle = l10n.settingsNLServiceStopped;
                          iconColor = muted;
                          statusChip = SettingsStatusChip(
                            label: "Detenido",
                            color: muted,
                          );
                        } else {
                          subtitle = l10n.settingsNLServiceRunning;
                          iconColor = income;
                          statusChip = SettingsStatusChip(
                            label: "Activo",
                            color: income,
                          );
                        }
                      } else if (snapshot.hasError) {
                        log.severe(
                          "error getting nlStatus",
                          snapshot.error,
                          snapshot.stackTrace,
                        );
                        subtitle = S
                            .of(context)
                            .settingsNLServiceCheckingError(
                              snapshot.error.toString(),
                            );
                        iconColor = expense;
                      } else {
                        subtitle = S.of(context).settingsNLServiceChecking;
                      }

                      return ListTile(
                        title: Text(S.of(context).settingsNotificationListener),
                        subtitle: Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        leading: SettingsIconBadge(
                          icon: Icons.mark_chat_read_outlined,
                          color: iconColor,
                        ),
                        trailing: SettingsNavTrailing(status: statusChip),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (BuildContext context) =>
                                  const SettingsNotifications(),
                            ),
                          );
                          if (mounted) {
                            setState(_refreshAndroidStatuses);
                          }
                        },
                      );
                    },
              ),
            ],
          ),
        FutureBuilder<bool>(
          future: _selfUpdateAllowedFuture,
          builder: (BuildContext context, AsyncSnapshot<bool> allowSnap) {
            final bool showUpdates =
                !kIsWeb && Platform.isAndroid && (allowSnap.data ?? false);
            return SettingsSection(
              title: "Aplicación",
              icon: Icons.apps_rounded,
              children: <Widget>[
                if (showUpdates)
                  FutureBuilder<UpdateChannel>(
                    future: _updateChannelFuture,
                    builder:
                        (
                          BuildContext context,
                          AsyncSnapshot<UpdateChannel> snapshot,
                        ) {
                          final UpdateChannel currentChannel =
                              snapshot.data ?? UpdateChannel.stable;
                          final Color channelColor =
                              currentChannel == UpdateChannel.beta
                              ? aiColor
                              : primary;
                          return ListTile(
                            title: const Text("Actualizaciones"),
                            subtitle: Text(
                              "Canal ${currentChannel.label} · Comprobar nueva versión",
                            ),
                            leading: SettingsIconBadge(
                              icon: Icons.system_update_rounded,
                              color: channelColor,
                            ),
                            trailing: SettingsNavTrailing(
                              status: SettingsStatusChip(
                                label: currentChannel.label,
                                color: channelColor,
                              ),
                            ),
                            onTap: () async {
                              await showDialog<void>(
                                context: context,
                                builder: (BuildContext dialogContext) =>
                                    UpdateSettingsDialog(
                                      currentChannel: currentChannel,
                                    ),
                              );
                              if (mounted) {
                                setState(_refreshAndroidStatuses);
                              }
                            },
                          );
                        },
                  ),
                ListTile(
                  title: Text(S.of(context).settingsDialogDebugTitle),
                  subtitle: Text(
                    debugEnabled
                        ? "Activados · Guardar y enviar registros"
                        : "Desactivados · Diagnóstico de incidencias",
                  ),
                  leading: SettingsIconBadge(
                    icon: Icons.bug_report_outlined,
                    color: debugEnabled ? warning : muted,
                  ),
                  trailing: SettingsNavTrailing(
                    status: debugEnabled
                        ? SettingsStatusChip(label: "Activo", color: warning)
                        : null,
                  ),
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (BuildContext context) => const DebugDialog(),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 18),
        _VibenanceAboutCard(packageInfoFuture: _packageInfoFuture),
      ],
    );
  }
}

class _VibenanceAboutCard extends StatelessWidget {
  const _VibenanceAboutCard({required this.packageInfoFuture});

  final Future<PackageInfo> packageInfoFuture;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool isDark = theme.brightness == Brightness.dark;

    return FutureBuilder<PackageInfo>(
      future: packageInfoFuture,
      builder: (BuildContext context, AsyncSnapshot<PackageInfo> snapshot) {
        final PackageInfo? info = snapshot.data;
        final String versionText = info != null
            ? "v${info.version} (build ${info.buildNumber})"
            : S.of(context).settingsVersionChecking;

        return Material(
          color: scheme.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(FtTheme.radius),
            side: BorderSide(color: scheme.outline),
          ),
          child: InkWell(
            onTap: info == null
                ? null
                : () async {
                    final String copyText =
                        "Vibenance ${info.version}+${info.buildNumber}";
                    await Clipboard.setData(ClipboardData(text: copyText));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text("Versión copiada: $copyText"),
                        behavior: SnackBarBehavior.floating,
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: <Widget>[
                  const AppLogo(size: 40),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          "Vibenance",
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          versionText,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: FtColors.brandGradient
                            .map(
                              (Color c) =>
                                  c.withValues(alpha: isDark ? 0.22 : 0.14),
                            )
                            .toList(),
                      ),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: FtColors.primary.withValues(
                          alpha: isDark ? 0.45 : 0.28,
                        ),
                      ),
                    ),
                    child: Text(
                      "by VibingDroid",
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: FtColors.primaryOf(context),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class LanguageDialog extends StatelessWidget {
  const LanguageDialog({super.key});

  @override
  Widget build(BuildContext context) {
    debugPrint("current locale: ${S.of(context).localeName}");
    return SimpleDialog(
      title: Text(S.of(context).settingsDialogLanguageTitle),
      children: <Widget>[
        RadioGroup<Locale>(
          groupValue: LocaleExt.fromLanguageTag(S.of(context).localeName),
          onChanged: (Locale? locale) {
            Navigator.pop(context, locale);
          },
          child: Column(
            children: <Widget>[
              ...S.supportedLocales.map(
                (Locale locale) => RadioListTile<Locale>.adaptive(
                  value: locale,
                  title: Text(_formatLocaleLabel(locale.toLanguageTag())),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class ThemeDialog extends StatelessWidget {
  const ThemeDialog({super.key, required this.dynamicColorAvailable});

  final bool dynamicColorAvailable;

  @override
  Widget build(BuildContext context) {
    final SettingsProvider settings = context.read<SettingsProvider>();
    return SimpleDialog(
      title: Text(S.of(context).settingsDialogThemeTitle),
      children: <Widget>[
        dynamicColorAvailable
            ? SwitchListTile.adaptive(
                title: Text(S.of(context).settingsThemeDynamicColors),
                value: context.select((SettingsProvider s) => s.dynamicColors),
                isThreeLine: false,
                onChanged: (bool value) => settings.dynamicColors = value,
              )
            : const SizedBox.shrink(),
        RadioGroup<ThemeMode>(
          groupValue: settings.theme,
          onChanged: (ThemeMode? theme) {
            Navigator.pop(context, theme);
          },
          child: Column(
            children: <Widget>[
              ...ThemeMode.values.map(
                (ThemeMode theme) => RadioListTile<ThemeMode>.adaptive(
                  value: theme,
                  title: Text(
                    S
                        .of(context)
                        .settingsThemeValue(theme.toString().split('.').last),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class HomePatrimonyPeriodDialog extends StatelessWidget {
  const HomePatrimonyPeriodDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final SettingsProvider settings = context.read<SettingsProvider>();
    return SimpleDialog(
      title: const Text("Periodo por defecto de los gráficos"),
      children: <Widget>[
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24, vertical: 4),
          child: Text(
            "Selecciona el periodo inicial que se aplicará a los gráficos de patrimonio y a la pantalla de Evolución.",
            style: TextStyle(fontSize: 13),
          ),
        ),
        RadioGroup<HomePatrimonyPeriod>(
          groupValue: settings.homePatrimonyPeriod,
          onChanged: (HomePatrimonyPeriod? period) {
            Navigator.pop(context, period);
          },
          child: Column(
            children: <Widget>[
              ...HomePatrimonyPeriod.values.map(
                (HomePatrimonyPeriod p) =>
                    RadioListTile<HomePatrimonyPeriod>.adaptive(
                      value: p,
                      title: Text(p.label),
                      subtitle: p == HomePatrimonyPeriod.oneYear
                          ? const Text("Recomendado (1 año)")
                          : null,
                    ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class UpdateSettingsDialog extends StatefulWidget {
  const UpdateSettingsDialog({super.key, required this.currentChannel});

  final UpdateChannel currentChannel;

  @override
  State<UpdateSettingsDialog> createState() => _UpdateSettingsDialogState();
}

class _UpdateSettingsDialogState extends State<UpdateSettingsDialog> {
  late UpdateChannel _selectedChannel;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _selectedChannel = widget.currentChannel;
  }

  Future<void> _checkUpdates() async {
    setState(() => _checking = true);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState navigator = Navigator.of(context);
    try {
      final AppUpdateInfo? update = await AppUpdater.instance.checkForUpdate(
        isManual: true,
      );
      if (!mounted) return;
      setState(() => _checking = false);
      if (update != null) {
        navigator.pop();
        final BuildContext? targetContext = navigatorKey.currentContext;
        if (targetContext != null && targetContext.mounted) {
          await AppUpdater.showUpdateDialog(
            context: targetContext,
            updateInfo: update,
          );
        }
      } else {
        messenger.showSnackBar(
          const SnackBar(
            content: Text("Ya tienes la última versión instalada."),
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _checking = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text("Error al buscar actualizaciones: $e"),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text("Actualizaciones"),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              "Canal de distribución",
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            RadioGroup<UpdateChannel>(
              groupValue: _selectedChannel,
              onChanged: (UpdateChannel? val) async {
                if (val != null && val != _selectedChannel) {
                  setState(() => _selectedChannel = val);
                  await AppUpdater.setUpdateChannel(val);
                }
              },
              child: const Column(
                children: <Widget>[
                  RadioListTile<UpdateChannel>.adaptive(
                    value: UpdateChannel.stable,
                    title: Text("Estable"),
                    subtitle: Text("Versiones oficiales y probadas"),
                    contentPadding: EdgeInsets.zero,
                  ),
                  RadioListTile<UpdateChannel>.adaptive(
                    value: UpdateChannel.beta,
                    title: Text("Beta"),
                    subtitle: Text("Versiones preliminares con novedades"),
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                icon: _checking
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator.adaptive(
                          strokeWidth: 2,
                        ),
                      )
                    : const Icon(Icons.refresh_rounded),
                label: Text(
                  _checking ? "Comprobando..." : "Buscar actualizaciones ahora",
                ),
                onPressed: _checking ? null : _checkUpdates,
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    );
  }
}

class SettingsSectionHeader extends StatelessWidget {
  const SettingsSectionHeader({super.key, required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6, left: 12),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.bold,
          fontSize: 12,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}
