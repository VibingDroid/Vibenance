import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:vibenance/pages/settings/widgets.dart';
import 'package:vibenance/services/push_notification_service.dart';
import 'package:vibenance/theme.dart';

class PushNotificationsSettingsPage extends StatefulWidget {
  const PushNotificationsSettingsPage({super.key});

  @override
  State<PushNotificationsSettingsPage> createState() =>
      _PushNotificationsSettingsPageState();
}

class _PushNotificationsSettingsPageState
    extends State<PushNotificationsSettingsPage> {
  final PushNotificationService _service = PushNotificationService();
  late Future<bool> _enabledFuture;
  late Future<bool> _reviewEnabledFuture;
  late Future<bool> _permissionFuture;
  late Future<DateTime?> _lastSyncAtFuture;
  late Future<String?> _lastSyncErrorFuture;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    _enabledFuture = _service.isEnabled();
    _reviewEnabledFuture = _service.isReviewEnabled();
    _permissionFuture = _service.isSystemPermissionGranted();
    _lastSyncAtFuture = _service.getLastSyncAt();
    _lastSyncErrorFuture = _service.getLastSyncError();
  }

  Future<void> _requestPermission() async {
    final bool granted = await _service.requestSystemPermission();
    if (mounted) {
      final String message = granted
          ? 'Permiso de notificaciones concedido'
          : 'No se pudo obtener el permiso de notificaciones';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
    }
    setState(_refresh);
  }

  Future<void> _sendTestNotification() async {
    await _service.showTestNotification();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Notificación de prueba enviada'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color primary = FtColors.primaryOf(context);
    final Color aiColor = isDark ? FtColors.aiLayerDark : FtColors.aiLayer;
    final Color syncColor = isDark
        ? FtColors.syncLayerDark
        : FtColors.syncLayer;
    final Color muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return Scaffold(
      appBar: AppBar(title: const Text('Notificaciones push')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        primary: false,
        children: <Widget>[
          SettingsSection(
            title: 'Tipos de aviso',
            icon: Icons.notifications_active_outlined,
            children: <Widget>[
              FutureBuilder<bool>(
                future: _enabledFuture,
                builder: (BuildContext context, AsyncSnapshot<bool> snapshot) {
                  final bool enabled = snapshot.data ?? true;
                  return SwitchListTile.adaptive(
                    title: const Text('Nuevos movimientos'),
                    subtitle: const Text(
                      'Aviso cuando se importe una transacción desde el servidor.',
                    ),
                    value: enabled,
                    secondary: SettingsIconBadge(
                      icon: enabled
                          ? Icons.notifications_active_rounded
                          : Icons.notifications_off_outlined,
                      color: enabled ? primary : muted,
                    ),
                    onChanged: snapshot.connectionState == ConnectionState.done
                        ? (bool value) async {
                            await _service.setEnabled(value);
                            setState(_refresh);
                          }
                        : null,
                  );
                },
              ),
              FutureBuilder<bool>(
                future: _reviewEnabledFuture,
                builder: (BuildContext context, AsyncSnapshot<bool> snapshot) {
                  final bool reviewEnabled = snapshot.data ?? true;
                  return SwitchListTile.adaptive(
                    title: const Text('Revisiones del clasificador IA'),
                    subtitle: const Text(
                      'Aviso cuando haya movimientos con revisión manual pendiente.',
                    ),
                    value: reviewEnabled,
                    secondary: SettingsIconBadge(
                      icon: reviewEnabled
                          ? Icons.auto_awesome_rounded
                          : Icons.notifications_off_outlined,
                      color: reviewEnabled ? aiColor : muted,
                    ),
                    onChanged: snapshot.connectionState == ConnectionState.done
                        ? (bool value) async {
                            await _service.setReviewEnabled(value);
                            setState(_refresh);
                          }
                        : null,
                  );
                },
              ),
            ],
          ),
          SettingsSection(
            title: 'Estado y diagnóstico',
            icon: Icons.health_and_safety_outlined,
            children: <Widget>[
              FutureBuilder<bool>(
                future: _permissionFuture,
                builder: (BuildContext context, AsyncSnapshot<bool> snapshot) {
                  final bool granted = snapshot.data ?? false;
                  final Color statusColor = granted
                      ? FtColors.incomeOf(context)
                      : FtColors.expenseOf(context);
                  return ListTile(
                    title: const Text('Permiso del sistema'),
                    subtitle: Text(
                      granted
                          ? 'Las notificaciones están autorizadas'
                          : 'Necesario para recibir avisos en el dispositivo',
                    ),
                    leading: SettingsIconBadge(
                      icon: granted
                          ? Icons.check_circle_outline_rounded
                          : Icons.block_rounded,
                      color: statusColor,
                    ),
                    trailing: granted
                        ? SettingsStatusChip(
                            label: 'Concedido',
                            color: statusColor,
                          )
                        : TextButton(
                            onPressed:
                                snapshot.connectionState == ConnectionState.done
                                ? _requestPermission
                                : null,
                            child: const Text('Solicitar'),
                          ),
                  );
                },
              ),
              FutureBuilder<List<dynamic>>(
                future: Future.wait(<Future<dynamic>>[
                  _lastSyncAtFuture,
                  _lastSyncErrorFuture,
                ]),
                builder:
                    (
                      BuildContext context,
                      AsyncSnapshot<List<dynamic>> snapshot,
                    ) {
                      final DateTime? lastSync = snapshot.data?[0] as DateTime?;
                      final String? error = snapshot.data?[1] as String?;
                      final bool hasError = error != null && error.isNotEmpty;
                      final String subtitle;
                      final Color color;
                      final IconData icon;
                      if (hasError) {
                        subtitle = 'Error: $error';
                        color = FtColors.expenseOf(context);
                        icon = Icons.error_outline_rounded;
                      } else if (lastSync != null) {
                        subtitle =
                            'Registrado el ${DateFormat("dd/MM/yyyy HH:mm").format(lastSync.toLocal())}';
                        color = syncColor;
                        icon = Icons.cloud_done_outlined;
                      } else {
                        subtitle =
                            'Pendiente de sincronización con el servidor';
                        color = muted;
                        icon = Icons.cloud_off_outlined;
                      }
                      return ListTile(
                        title: const Text('Sincronización con el servidor'),
                        subtitle: Text(subtitle),
                        leading: SettingsIconBadge(icon: icon, color: color),
                      );
                    },
              ),
              ListTile(
                title: const Text('Enviar notificación de prueba'),
                subtitle: const Text(
                  'Emite un aviso local para comprobar el canal y permisos.',
                ),
                leading: SettingsIconBadge(
                  icon: Icons.send_outlined,
                  color: FtColors.warningOf(context),
                ),
                trailing: const SettingsNavTrailing(),
                onTap: _sendTestNotification,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
