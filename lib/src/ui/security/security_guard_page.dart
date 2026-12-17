// Design guidance: Unslop by Damir Sokolovsky (@heydamir), CC BY 4.0.
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/repositories/security_repository.dart';
import '../../shared/widgets/customer_surface.dart';
import '../../shared/motion/app_motion.dart';
import '../../theme/theme_constants.dart';
import 'security_alerts_page.dart';
import 'security_cubits.dart';
import 'security_events_page.dart';
import 'security_overview_page.dart';
import 'security_reports_page.dart';
import 'security_rules_page.dart';
import 'security_widgets.dart';

class SecurityGuardPage extends StatefulWidget {
  const SecurityGuardPage({super.key});

  @override
  State<SecurityGuardPage> createState() => _SecurityGuardPageState();
}

class _SecurityGuardPageState extends State<SecurityGuardPage> {
  late final SecurityRepository _repository;
  late final SecurityOverviewCubit _overview;
  late final SecurityEventsCubit _events;
  late final SecurityAlertsCubit _alerts;
  late final SecurityRulesCubit _rules;
  late final SecurityReportsCubit _reports;
  int _index = 0;
  bool _eventsLoaded = false;
  bool _rulesLoaded = false;
  bool _reportsLoaded = false;

  @override
  void initState() {
    super.initState();
    _repository = context.read<SecurityRepository>();
    _overview = SecurityOverviewCubit(_repository)..load();
    _events = SecurityEventsCubit(_repository);
    _alerts = SecurityAlertsCubit(_repository)..load();
    _rules = SecurityRulesCubit(_repository);
    _reports = SecurityReportsCubit(_repository);
  }

  @override
  void dispose() {
    _overview.close();
    _events.close();
    _alerts.close();
    _rules.close();
    _reports.close();
    super.dispose();
  }

  void _select(int index) {
    setState(() => _index = index);
    if (index == 1 && !_eventsLoaded) {
      _eventsLoaded = true;
      _events.load();
    }
    if (index == 3 && !_rulesLoaded) {
      _rulesLoaded = true;
      _rules.load();
    }
    if (index == 4 && !_reportsLoaded) {
      _reportsLoaded = true;
      _reports.load();
    }
  }

  Future<void> _refresh() async {
    switch (_index) {
      case 0:
        await _overview.load();
      case 1:
        await _events.load();
      case 2:
        await _alerts.load();
      case 3:
        await _rules.load();
      case 4:
        await _reports.load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final base = CustomerSurface.themeOf(context);
    final colors = base.colorScheme;
    final theme = base.copyWith(
      appBarTheme: base.appBarTheme.copyWith(
        toolbarHeight: 60,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(fontSize: 18),
        shape: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      navigationBarTheme: base.navigationBarTheme.copyWith(
        height: 72,
        indicatorColor: colors.onSurface.withValues(alpha: 0.09),
        indicatorShape: AppBorders.shapeSm,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 18,
            color: states.contains(WidgetState.selected)
                ? colors.onSurface
                : colors.onSurfaceVariant,
          ),
        ),
        labelTextStyle: WidgetStatePropertyAll(base.textTheme.labelSmall),
      ),
    );
    return MultiBlocProvider(
      providers: [
        BlocProvider.value(value: _overview),
        BlocProvider.value(value: _events),
        BlocProvider.value(value: _alerts),
        BlocProvider.value(value: _rules),
        BlocProvider.value(value: _reports),
      ],
      child: Theme(
        data: theme,
        child: Scaffold(
          appBar: AppBar(
            title: Text('secureguard.title'.tr()),
            actions: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: SecurityTestDataBadge(live: !_repository.isDemo),
              ),
              IconButton(
                iconSize: 18,
                tooltip: 'secureguard.common.refresh'.tr(),
                onPressed: _refresh,
                icon: const Icon(Icons.refresh_rounded),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1440),
                child: IndexedStack(
                  index: _index,
                  children: [
                    SecurityOverviewPage(
                      onOpenEvents: () => _select(1),
                      onOpenAlerts: () => _select(2),
                    ),
                    const SecurityEventsPage(),
                    const SecurityAlertsPage(),
                    const SecurityRulesPage(),
                    SecurityReportsPage(isDemo: _repository.isDemo),
                  ],
                ),
              ),
            ),
          ),
          bottomNavigationBar: NavigationBar(
            animationDuration: AppMotion.durationOf(context, AppDurations.fast),
            selectedIndex: _index,
            onDestinationSelected: _select,
            destinations: [
              NavigationDestination(
                icon: const Icon(Icons.dashboard_outlined),
                selectedIcon: const Icon(Icons.dashboard_rounded),
                label: 'secureguard.tabs.overview'.tr(),
              ),
              NavigationDestination(
                icon: const Icon(Icons.receipt_long_outlined),
                selectedIcon: const Icon(Icons.receipt_long_rounded),
                label: 'secureguard.tabs.events'.tr(),
              ),
              NavigationDestination(
                icon: const Icon(Icons.notifications_active_outlined),
                selectedIcon: const Icon(Icons.notifications_active_rounded),
                label: 'secureguard.tabs.alerts'.tr(),
              ),
              NavigationDestination(
                icon: const Icon(Icons.rule_outlined),
                selectedIcon: const Icon(Icons.rule_rounded),
                label: 'secureguard.tabs.rules'.tr(),
              ),
              NavigationDestination(
                icon: const Icon(Icons.assessment_outlined),
                selectedIcon: const Icon(Icons.assessment_rounded),
                label: 'secureguard.tabs.reports'.tr(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
