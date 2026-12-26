// ignore_for_file: depend_on_referenced_packages
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:vibenance/auth.dart';
import 'package:vibenance/generated/l10n/app_localizations.dart';
import 'package:vibenance/pages/settings.dart';
import 'package:vibenance/pages/settings/ai_categorizer.dart';
import 'package:vibenance/settings.dart';
import 'package:vibenance/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  Widget buildSettingsApp(SettingsProvider settings, FireflyService firefly) {
    return MultiProvider(
      providers: <ChangeNotifierProvider<ChangeNotifier>>[
        ChangeNotifierProvider<SettingsProvider>.value(value: settings),
        ChangeNotifierProvider<FireflyService>.value(value: firefly),
      ],
      child: MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        theme: FtTheme.light(),
        home: const Scaffold(body: SettingsPage()),
      ),
    );
  }

  testWidgets(
    'SettingsPage renders organized sections and toggles hideAmounts',
    (WidgetTester tester) async {
      final SettingsProvider settings = SettingsProvider();
      final FireflyService firefly = FireflyService();

      await tester.pumpWidget(buildSettingsApp(settings, firefly));
      await tester.pump();

      expect(find.text('APARIENCIA Y VISUALIZACIÓN'), findsOneWidget);
      expect(find.text('PRIVACIDAD Y SEGURIDAD'), findsOneWidget);
      expect(find.text('SERVIDOR Y SERVICIOS'), findsOneWidget);

      expect(find.text('Ocultar importes'), findsOneWidget);
      expect(settings.hideAmounts, isFalse);

      await tester.tap(find.text('Ocultar importes'));
      await tester.pump();
      expect(settings.hideAmounts, isTrue);

      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pump();

      expect(find.text('APLICACIÓN'), findsOneWidget);
      expect(find.text('Vibenance'), findsOneWidget);
      expect(find.text('by VibingDroid'), findsOneWidget);
    },
  );

  testWidgets(
    'Tapping Clasificador IA opens dedicated page and reveals connection form',
    (WidgetTester tester) async {
      final SettingsProvider settings = SettingsProvider();
      final FireflyService firefly = FireflyService();

      await tester.pumpWidget(buildSettingsApp(settings, firefly));
      await tester.pump();

      await tester.drag(find.byType(ListView), const Offset(0, -350));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clasificador IA'));
      await tester.pumpAndSettle();

      expect(find.byType(AICategorizerSettingsPage), findsOneWidget);
      expect(find.text('Activar clasificador IA'), findsOneWidget);
      expect(find.text('URL del clasificador'), findsNothing);

      await tester.tap(find.text('Activar clasificador IA'));
      await tester.pumpAndSettle();

      expect(settings.aiCategorizerEnabled, isTrue);
      expect(find.text('URL del clasificador'), findsOneWidget);
      expect(find.text('API Key / token (opcional)'), findsOneWidget);
      expect(find.text('Probar conexión'), findsOneWidget);
    },
  );
}
