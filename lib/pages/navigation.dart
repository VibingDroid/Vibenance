import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:vibenance/animations.dart';
import 'package:vibenance/app.dart' show navigatorKey;
import 'package:vibenance/auth.dart';
import 'package:vibenance/generated/l10n/app_localizations.dart';
import 'package:vibenance/layout.dart';
import 'package:vibenance/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:vibenance/pages/accounts.dart';
import 'package:vibenance/pages/ai_categorizer.dart';
import 'package:vibenance/pages/categories.dart';
import 'package:vibenance/pages/home.dart';
import 'package:vibenance/pages/home/budgets.dart';
import 'package:vibenance/pages/piggybanks.dart';
import 'package:vibenance/pages/recap.dart';
import 'package:vibenance/pages/recurrences.dart';
import 'package:vibenance/pages/settings.dart';
import 'package:vibenance/pages/settings/importer.dart';
import 'package:vibenance/services/push_notification_service.dart';
import 'package:vibenance/settings.dart';
import 'package:vibenance/widgets/logo.dart';

final Logger log = Logger("Pages.Navigation");

class NavDestination {
  const NavDestination(
    this.label,
    this.pageHandler,
    this.icon,
    this.selectedIcon,
  );

  final String label;
  final Widget pageHandler;
  final Widget icon;
  final Widget selectedIcon;
}

class NavPageElements with ChangeNotifier {
  NavPageElements(this.defaultTitle);
  final Widget defaultTitle;

  List<Widget>? _appBarActions;
  List<Widget>? get appBarActions => _appBarActions;
  set appBarActions(List<Widget>? value) {
    if (value == appBarActions) {
      log.finer(() => "NavPageElements->setAppBarActions equal, skipping");
      return;
    }
    _appBarActions = value;
    log.finest(() => "notify NavPageElements->setAppBarActions()");
    notifyListeners();
  }

  Widget? _appBarBottom;
  Widget? get appBarBottom => _appBarBottom;
  set appBarBottom(Widget? value) {
    if (value == appBarBottom) {
      log.finer(() => "NavPageElements->setAppBarBottom equal, skipping");
      return;
    }
    _appBarBottom = value;
    log.finest(() => "notify NavPageElements->setAppBarBottom()");
    notifyListeners();
  }

  Widget? _fab;
  Widget? get fab => _fab;
  set fab(Widget? value) {
    if (value == fab) {
      log.finer(() => "NavPageElements->setFab equal, skipping");
      return;
    }
    _fab = value;
    log.finest(() => "notify NavPageElements->setFab()");
    notifyListeners();
  }

  Widget? _appBarTitle;
  Widget get appBarTitle => _appBarTitle ?? defaultTitle;
  set appBarTitle(Widget value) {
    if (value == appBarTitle) {
      log.finer(() => "NavPageElements->setAppBarTitle equal, skipping");
      return;
    }
    _appBarTitle = value;
    log.finest(() => "notify NavPageElements->setAppBarTitle()");
    notifyListeners();
  }
}

class NavPage extends StatefulWidget {
  const NavPage({super.key});

  @override
  State<NavPage> createState() => NavPageState();
}

class NavPageState extends State<NavPage> with TickerProviderStateMixin {
  final Logger log = Logger("Pages.Navigation.Page");

  int screenIndex = 0;
  int _categorizerReloadSeed = 0;
  NavPageElements? _navElements;
  late List<NavDestination> navDestinations;
  final GlobalKey<HomePageState> _homeKey = GlobalKey<HomePageState>();
  BudgetRead? _pendingBudgetFilter;

  void _openTransactionsForBudget(BudgetRead budget) {
    if (screenIndex == 0 && _homeKey.currentState != null) {
      _homeKey.currentState!.openTransactionsForBudget(budget);
      return;
    }
    _pendingBudgetFilter = budget;
    _navElements?.appBarActions = null;
    _navElements?.appBarBottom = null;
    _navElements?.fab = null;
    _navElements?.appBarTitle = const Text("Movimientos");
    setState(() {
      screenIndex = 0;
    });
  }

  @override
  void initState() {
    super.initState();
    PushNotificationService().openClassifierReviewRequests.addListener(
      _onOpenClassifierReviewRequested,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (PushNotificationService().consumePendingClassifierReview()) {
        _openClassifierReviewDestination();
      }
    });
  }

  @override
  void dispose() {
    PushNotificationService().openClassifierReviewRequests.removeListener(
      _onOpenClassifierReviewRequested,
    );
    super.dispose();
  }

  void _onOpenClassifierReviewRequested() {
    if (PushNotificationService().consumePendingClassifierReview()) {
      _openClassifierReviewDestination();
    }
  }

  Future<void> _openClassifierReviewDestination() async {
    if (!mounted) {
      return;
    }
    navigatorKey.currentState?.popUntil(
      (Route<dynamic> route) => route.isFirst,
    );
    final SettingsProvider settings = context.read<SettingsProvider>();
    if (!settings.aiCategorizerEnabled &&
        settings.aiCategorizerUrl.isNotEmpty &&
        settings.aiCategorizerUrl != "http://127.0.0.1:3000") {
      await settings.setAICategorizerEnabled(true);
      if (!mounted) {
        return;
      }
    }
    final List<NavDestination> destinations = _buildNavDestinations(
      context,
      watchSettings: false,
    );
    final int aiIndex = destinations.indexWhere(
      (NavDestination d) => d.pageHandler is AICategorizerPage,
    );
    if (aiIndex != -1) {
      _navElements?.appBarActions = null;
      _navElements?.appBarBottom = null;
      _navElements?.fab = null;
      _navElements?.appBarTitle = Text(destinations[aiIndex].label);
      setState(() {
        _categorizerReloadSeed++;
        screenIndex = aiIndex;
      });
    } else if (navigatorKey.currentState != null) {
      navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => Scaffold(
            appBar: AppBar(title: Text(S.of(context).generalSettings)),
            body: const SettingsPage(),
          ),
        ),
      );
    }
  }

  List<NavDestination> _buildNavDestinations(
    BuildContext context, {
    bool watchSettings = true,
  }) {
    final bool aiEnabled = watchSettings
        ? context.watch<SettingsProvider>().aiCategorizerEnabled
        : context.read<SettingsProvider>().aiCategorizerEnabled;
    final List<NavDestination> destinations = <NavDestination>[
      NavDestination(
        S.of(context).navigationMain,
        HomePage(
          key: _homeKey,
          initialBudgetFilter: _pendingBudgetFilter,
          onConsumedBudgetFilter: () => _pendingBudgetFilter = null,
        ),
        const Icon(Icons.dashboard_outlined),
        const Icon(Icons.dashboard),
      ),
      NavDestination(
        S.of(context).navigationAccounts,
        const AccountsPage(),
        const Icon(Icons.account_balance_outlined),
        const Icon(Icons.account_balance),
      ),
      NavDestination(
        "Presupuestos",
        HomeBudgets(
          key: const Key("HomeBudgets"),
          onOpenBudgetTransactions: _openTransactionsForBudget,
        ),
        const Icon(Icons.donut_small_outlined),
        const Icon(Icons.donut_small),
      ),
      const NavDestination(
        "Previsiones",
        RecurrencesPage(),
        Icon(Icons.calendar_month_outlined),
        Icon(Icons.calendar_month),
      ),
      NavDestination(
        S.of(context).navigationCategories,
        const CategoriesPage(),
        const Icon(Icons.assignment_outlined),
        const Icon(Icons.assignment),
      ),
      NavDestination(
        S.of(context).homeTabLabelPiggybanks,
        const PiggyBanksPage(),
        const Icon(Icons.savings_outlined),
        const Icon(Icons.savings),
      ),
      if (aiEnabled)
        NavDestination(
          "Clasificador IA",
          AICategorizerPage(key: ValueKey<int>(_categorizerReloadSeed)),
          const Icon(Icons.auto_awesome_outlined),
          const Icon(Icons.auto_awesome),
        ),
      const NavDestination(
        "Recap financiero",
        FinancialRecapPage(),
        Icon(Icons.auto_stories_outlined),
        Icon(Icons.auto_stories),
      ),
      const NavDestination(
        "Importación bancaria",
        SettingsImporter(),
        Icon(Icons.cloud_sync_outlined),
        Icon(Icons.cloud_sync),
      ),
      NavDestination(
        S.of(context).generalSettings,
        const SettingsPage(),
        const Icon(Icons.settings_outlined),
        const Icon(Icons.settings),
      ),
    ];
    return destinations;
  }

  void navOnDestinationSelected(BuildContext context, int index) {
    if (navDestinations[index].pageHandler is SettingsPage) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => Scaffold(
            appBar: AppBar(title: Text(navDestinations[index].label)),
            body: const SettingsPage(),
          ),
        ),
      );
    } else if (navDestinations[index].pageHandler is FinancialRecapPage) {
      FinancialRecapPage.open(context);
    } else if (navDestinations[index].pageHandler is SettingsImporter) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => const SettingsImporter(),
        ),
      );
    } else {
      if (screenIndex == index) {
        return;
      }
      context.read<NavPageElements>().appBarActions = null;
      context.read<NavPageElements>().appBarBottom = null;
      context.read<NavPageElements>().fab = null;
      context.read<NavPageElements>().appBarTitle = Text(
        navDestinations[index].label,
      );
      setState(() {
        screenIndex = index;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    navDestinations = _buildNavDestinations(context);
    if (screenIndex >= navDestinations.length) {
      screenIndex = 0;
    }
    final NavDestination currentPage = navDestinations[screenIndex];
    log.finest(() => "nav build(page: $screenIndex)");

    return ChangeNotifierProvider<NavPageElements>(
      create: (_) =>
          _navElements = NavPageElements(Text(navDestinations[0].label)),
      builder: (BuildContext context, _) {
        final SettingsProvider settings = context.watch<SettingsProvider>();
        final List<Widget>? customActions = context.select(
          (NavPageElements n) => n.appBarActions,
        );
        final Widget hideAmountsButton = IconButton(
          icon: Icon(
            settings.hideAmounts
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
          ),
          tooltip: settings.hideAmounts
              ? 'Mostrar importes'
              : 'Ocultar importes',
          onPressed: () => settings.hideAmounts = !settings.hideAmounts,
        );

        return Scaffold(
          appBar: AppBar(
            title: context.select((NavPageElements n) => n.appBarTitle),
            actions: customActions,
          ),
          drawer: context.watch<LayoutProvider>().currentSize >= .medium
              ? null
              : NavigationDrawer(
                  selectedIndex: screenIndex,
                  onDestinationSelected: (int index) {
                    Navigator.pop(context); // closes the drawer
                    navOnDestinationSelected(context, index);
                  },
                  children: <Widget>[
                    Padding(
                      padding: const .fromLTRB(28, 16, 16, 16),
                      child: Row(
                        children: <Widget>[
                          const AppLogo(size: 24),
                          const SizedBox(width: 10),
                          Text(
                            'Vibenance',
                            style: Theme.of(context).textTheme.titleMedium!
                                .copyWith(fontWeight: FontWeight.w700),
                          ),
                          const Spacer(),
                          hideAmountsButton,
                        ],
                      ),
                    ),
                    ...navDestinations.map((NavDestination destination) {
                      return NavigationDrawerDestination(
                        label: Text(destination.label),
                        icon: destination.icon,
                        selectedIcon: destination.selectedIcon,
                      );
                    }),
                    const Divider(indent: 28, endIndent: 28),
                    Padding(
                      padding: const .symmetric(horizontal: 28, vertical: 16),
                      child: GestureDetector(
                        onTap: () async {
                          final FireflyService ff = context
                              .read<FireflyService>();
                          final bool? ok = await showDialog<bool>(
                            context: context,
                            builder: (BuildContext context) =>
                                const LogoutConfirmDialog(),
                          );
                          if (!(ok ?? false)) {
                            return;
                          }

                          await ff.signOut();
                        },
                        child: Text(
                          S.of(context).formButtonLogout,
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                    ),
                  ],
                ),
          body: Row(
            children: <Widget>[
              if (context.watch<LayoutProvider>().currentSize >= .medium)
                NavigationRail(
                  selectedIndex: screenIndex,
                  labelType: NavigationRailLabelType.all,
                  minWidth: 80,
                  onDestinationSelected: (int index) =>
                      navOnDestinationSelected(context, index),
                  leading:
                      (context.watch<LayoutProvider>().currentSize >= .expanded)
                      ? SizedBox(
                          height: 56,
                          child: AnimatedSwitcher(
                            duration: animDurationEmphasizedDecelerate,
                            switchInCurve: animCurveEmphasizedDecelerate,
                            reverseDuration: animDurationEmphasizedAccelerate,
                            switchOutCurve: animCurveEmphasizedAccelerate,
                            child: context.select((NavPageElements n) => n.fab),
                          ),
                        )
                      : null,
                  groupAlignment:
                      (context.watch<LayoutProvider>().currentSize >= .expanded)
                      ? 0
                      : -1,
                  destinations: navDestinations.map((
                    NavDestination destination,
                  ) {
                    return NavigationRailDestination(
                      label: Text(destination.label),
                      icon: destination.icon,
                      selectedIcon: destination.selectedIcon,
                    );
                  }).toList(),
                  trailingAtBottom: true,
                  trailing: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      hideAmountsButton,
                      const SizedBox(height: 8),
                      GestureDetector(
                        onTap: () async {
                          final FireflyService ff = context
                              .read<FireflyService>();
                          final bool? ok = await showDialog<bool>(
                            context: context,
                            builder: (BuildContext context) =>
                                const LogoutConfirmDialog(),
                          );
                          if (!(ok ?? false)) {
                            return;
                          }

                          await ff.signOut();
                        },
                        child: Text(
                          S.of(context).formButtonLogout,
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              Expanded(
                child: PageTransitionSwitcher(
                  duration: animDurationStandard,
                  transitionBuilder:
                      (
                        Widget child,
                        Animation<double> primary,
                        Animation<double> secondary,
                      ) => FadeThroughTransition(
                        animation: primary,
                        secondaryAnimation: secondary,
                        child: child,
                      ),
                  child: Column(
                    key: ValueKey<String>(currentPage.label),
                    children: <Widget>[
                      context.select((NavPageElements n) => n.appBarBottom) ??
                          const SizedBox.shrink(),
                      Expanded(child: currentPage.pageHandler),
                    ],
                  ),
                ),
              ),
            ],
          ),
          floatingActionButton:
              context.watch<LayoutProvider>().currentSize >= .expanded
              ? null
              : context.select((NavPageElements n) => n.fab),
        );
      },
    );
  }
}

class LogoutConfirmDialog extends StatelessWidget {
  const LogoutConfirmDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: const Icon(Icons.logout),
      title: Text(S.of(context).formButtonLogout),
      clipBehavior: .hardEdge,
      actions: <Widget>[
        TextButton(
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          onPressed: () {
            Navigator.of(context).pop();
          },
        ),
        FilledButton(
          child: Text(S.of(context).formButtonLogout),
          onPressed: () {
            Navigator.of(context).pop(true);
          },
        ),
      ],
      content: Text(S.of(context).logoutConfirmation),
    );
  }
}
