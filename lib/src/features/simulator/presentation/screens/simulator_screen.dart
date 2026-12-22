import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/desktop_window_service.dart';
import '../../../../shared/app_assets.dart';
import '../../../../shared/widgets/desktop_window_frame.dart';
import '../providers/simulator_provider.dart';
import '../widgets/sim_ui.dart';
import 'batch_trips_page.dart';
import 'monitor_page.dart';
import 'routes_page.dart';
import 'settings_page.dart';
import 'terminals_page.dart';
import 'trip_create_page.dart';

/// One navigation frame and one work surface. Content is sized by its records,
/// not stretched into a dashboard of empty panels.
class SimulatorScreen extends ConsumerStatefulWidget {
  const SimulatorScreen({super.key});
  @override
  ConsumerState<SimulatorScreen> createState() => _SimulatorScreenState();
}

class _SimulatorScreenState extends ConsumerState<SimulatorScreen> {
  int _page = 0;
  String? _selectedRouteForTrip;
  String? _selectedTerminalForTrip;
  String? _monitoredTaskId;
  static const _nav = [
    ('routes', 'assets/icons/navigation/location_ripple_24_color.svg'),
    ('terminals', 'assets/icons/navigation/phone_laptop_24_color.svg'),
    ('trip_create', 'assets/icons/navigation/code_block_24_color.svg'),
    ('batch_trips', 'assets/icons/navigation/clipboard_task_24_color.svg'),
    ('monitor', 'assets/icons/navigation/board_24_color.svg'),
    (
      'settings',
      'assets/icons/navigation/arrow_clockwise_dashes_settings_24_color.svg',
    ),
  ];

  void _navigate(int index) => setState(() {
    _page = index;
    if (index != 4) _monitoredTaskId = null;
  });

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(simulatorProvider);
    return LayoutBuilder(
      builder: (context, constraints) {
        // Debug desktop windows preview the same width-based layouts as mobile.
        // Keep native window support separate from the navigation layout.
        final desktop = DesktopWindowService.isSupported && !kDebugMode;
        final navigation = desktop || constraints.maxWidth >= 640;
        final rail = !desktop && constraints.maxWidth < 960;
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (c.saveState.isFailure)
              Padding(
                padding: EdgeInsets.all(SimSpace.md),
                child: SimNotice(
                  key: const ValueKey('save-failure-banner'),
                  text: tr('sim.save_failure'),
                  error: true,
                  action: SimTextButton(
                    onPressed: c.retrySave,
                    child: Text(tr('sim.retry_save')),
                  ),
                ),
              ),
            Expanded(child: _content(context, c)),
          ],
        );
        // The desktop caption inset belongs inside the scrollable, not around
        // its viewport: scrolled content must pass behind the title area.
        final scrollsUnderTitleBar =
            DesktopWindowService.isSupported &&
            c.loadState.isSuccess &&
            MediaQuery.paddingOf(context).top > 0;
        final work = SafeArea(
          top: !scrollsUnderTitleBar || c.saveState.isFailure,
          bottom: false,
          child: ColoredBox(
            key: const ValueKey('sim-workspace-surface'),
            color: context.colors.surface,
            child: content,
          ),
        );
        return Scaffold(
          backgroundColor: context.colors.surface,
          appBar: navigation
              ? null
              : AppBar(
                  centerTitle: false,
                  toolbarHeight: 44,
                  title: Row(
                    children: [
                      ClipRRect(
                        borderRadius: AppBorders.sm,
                        child: Image.asset(
                          AppAssets.logo,
                          width: 28,
                          height: 28,
                          excludeFromSemantics: true,
                        ),
                      ),
                      SizedBox(width: SimSpace.sm),
                      Flexible(
                        child: Text(
                          tr('sim.app_name'),
                          style: context.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    Padding(
                      padding: EdgeInsets.only(right: SimSpace.ms),
                      child: Semantics(
                        label: tr('sim.settings'),
                        selected: _page == 5,
                        child: ShadButton.ghost(
                          key: const ValueKey('nav-settings'),
                          width: SimStyle.touchHeight,
                          height: SimStyle.touchHeight,
                          padding: EdgeInsets.zero,
                          backgroundColor: _page == 5
                              ? context.colors.surfaceContainerHigh
                              : null,
                          onPressed: () => _navigate(5),
                          child: SvgPicture.asset(
                            _nav[5].$2,
                            width: 22,
                            height: 22,
                            excludeFromSemantics: true,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
          body: navigation
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _sidebar(context, c, collapsed: rail),
                    Expanded(child: work),
                  ],
                )
              : work,
          bottomNavigationBar: navigation ? null : _bottomNavigation(context),
        );
      },
    );
  }

  Widget _bottomNavigation(BuildContext context) => DecoratedBox(
    key: const ValueKey('sim-bottom-navigation'),
    decoration: BoxDecoration(
      color: context.colors.surface,
      border: Border(top: BorderSide(color: context.colors.outlineVariant)),
    ),
    child: SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 58),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: SimSpace.xs),
          child: Row(
            children: [
              for (var i = 0; i < _nav.length - 1; i++)
                Expanded(
                  child: Semantics(
                    selected: _page == i,
                    child: ShadButton.ghost(
                      key: ValueKey('nav-${_nav[i].$1}'),
                      height: 0,
                      expands: true,
                      padding: EdgeInsets.symmetric(
                        horizontal: SimSpace.xs,
                        vertical: SimSpace.xs,
                      ),
                      foregroundColor: _page == i
                          ? context.colors.onSurface
                          : context.colors.onSurfaceVariant,
                      onPressed: () => _navigate(i),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SvgPicture.asset(
                              _nav[i].$2,
                              width: 22,
                              height: 22,
                              excludeFromSemantics: true,
                            ),
                            SizedBox(height: SimSpace.xs),
                            Text(
                              tr('sim.nav.${_nav[i].$1}'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.textTheme.labelSmall?.copyWith(
                                fontWeight: _page == i
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _sidebar(
    BuildContext context,
    SimulatorController c, {
    required bool collapsed,
  }) {
    Widget item(int i) {
      final selected = _page == i;
      final button = Semantics(
        selected: selected,
        label: collapsed ? tr('sim.${_nav[i].$1}') : null,
        child: ShadButton.ghost(
          key: ValueKey('nav-${_nav[i].$1}'),
          height: 40,
          expands: !collapsed,
          mainAxisAlignment: collapsed
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          padding: EdgeInsets.symmetric(horizontal: SimSpace.ms),
          backgroundColor: selected
              ? context.colors.surfaceContainerHigh
              : null,
          foregroundColor: selected
              ? context.colors.onSurface
              : context.colors.onSurfaceVariant,
          leading: SvgPicture.asset(
            _nav[i].$2,
            width: 20,
            height: 20,
            excludeFromSemantics: true,
          ),
          onPressed: () => _navigate(i),
          child: collapsed
              ? null
              : Text(
                  tr('sim.${_nav[i].$1}'),
                  textAlign: TextAlign.left,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.bodyMedium?.copyWith(
                    fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
        ),
      );
      return Padding(
        padding: EdgeInsets.symmetric(
          horizontal: collapsed ? 6 : 8,
          vertical: 2,
        ),
        child: collapsed
            ? ShadTooltip(
                builder: (_) => Text(tr('sim.${_nav[i].$1}')),
                child: button,
              )
            : button,
      );
    }

    Widget group(String key) => Padding(
      padding: EdgeInsets.fromLTRB(
        SimSpace.lg,
        SimSpace.lg,
        SimSpace.lg,
        SimSpace.ms,
      ),
      child: Text(
        tr('sim.nav_groups.$key'),
        style: context.textTheme.labelMedium?.copyWith(
          color: context.colors.onSurfaceVariant,
        ),
      ),
    );

    return SizedBox(
      key: ValueKey(
        collapsed ? 'sim-navigation-rail' : 'sim-labeled-navigation',
      ),
      width: collapsed ? 72 : 248,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.all(SimSpace.ms),
          child: DecoratedBox(
            key: const ValueKey('sim-sidebar-panel'),
            decoration: BoxDecoration(
              color: context.colors.surfaceContainerLow,
              borderRadius: AppBorders.card,
              border: Border.all(color: context.colors.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: SimSpace.ms),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 线路管理 -> 终端管理 -> 创建行程 -> 压力测试 -> 实时监控 -> 设置
                        item(0),
                        item(1),
                        item(2),
                        item(3),
                        item(4),
                        if (!collapsed)
                          group('settings')
                        else
                          SizedBox(height: SimSpace.lg),
                        item(5),
                      ],
                    ),
                  ),
                ),
                ValueListenableBuilder(
                  valueListenable: debugWindowStyle,
                  builder: (context, value, child) =>
                      DesktopWindowService.isSupported &&
                          windowStyle == TargetPlatform.windows
                      ? const SizedBox.shrink()
                      : child!,
                  child: Padding(
                    padding: EdgeInsets.all(
                      collapsed ? SimSpace.ms : SimSpace.lg,
                    ),
                    child: collapsed
                        ? ClipRRect(
                            borderRadius: AppBorders.sm,
                            child: Image.asset(
                              AppAssets.logo,
                              width: 32,
                              height: 32,
                              excludeFromSemantics: true,
                            ),
                          )
                        : Row(
                            children: [
                              ClipRRect(
                                borderRadius: AppBorders.sm,
                                child: Image.asset(
                                  AppAssets.logo,
                                  width: 32,
                                  height: 32,
                                  excludeFromSemantics: true,
                                ),
                              ),
                              SizedBox(width: SimSpace.ms),
                              Expanded(
                                child: Text(
                                  tr('sim.app_name'),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.textTheme.titleSmall,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
                if (!collapsed)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      SimSpace.lg,
                      0,
                      SimSpace.lg,
                      SimSpace.lg,
                    ),
                    child: Text(
                      tr(
                        c.saveState.isLoading
                            ? 'sim.saving'
                            : c.saveState.isFailure
                            ? 'sim.unsaved_workspace'
                            : 'sim.saved_locally',
                      ),
                      style: context.textTheme.labelSmall?.copyWith(
                        color: c.saveState.isFailure
                            ? context.colors.error
                            : context.colors.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, SimulatorController c) {
    if (c.loadState.isLoading || c.loadState.isInitial) {
      return Center(
        child: SizedBox(
          width: 220,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ShadProgress(minHeight: 3),
              SizedBox(height: SimSpace.md),
              Text(tr('sim.loading_workspace')),
            ],
          ),
        ),
      );
    }
    if (c.loadState.isFailure) {
      return SingleChildScrollView(
        child: SimEmpty(
          key: const ValueKey('load-failure'),
          title: tr('sim.load_failure'),
          message: tr('sim.load_failure_recovery'),
          icon: Icons.folder_off_outlined,
          action: SimButton(
            label: tr('sim.retry_load'),
            primary: true,
            icon: Icons.refresh,
            onPressed: c.load,
          ),
        ),
      );
    }
    return switch (_page) {
      0 => RoutesPage(
        controller: c,
        onStartTrip: (routeId) => setState(() {
          _selectedRouteForTrip = routeId;
          _page = 2;
        }),
      ),
      1 => TerminalsPage(
        controller: c,
        onOpenTerminal: (terminalId) => setState(() {
          final active = c.tasks
              .where((t) => t.terminalId == terminalId)
              .firstOrNull;
          final phase = active == null ? null : c.taskRuntimes[active.id]?.phase;
          if (active != null &&
              (phase == TaskPhase.running || phase == TaskPhase.paused)) {
            _monitoredTaskId = active.id;
            _page = 4;
          } else {
            _selectedTerminalForTrip = terminalId;
            _page = 2;
          }
        }),
      ),
      2 => TripCreatePage(
        controller: c,
        initialRouteId: _selectedRouteForTrip,
        initialTerminalId: _selectedTerminalForTrip,
        onOpenRoutes: () => _navigate(0),
        onOpenTerminals: () => _navigate(1),
        onTripStarted: (taskId) => setState(() {
          _monitoredTaskId = taskId;
          _page = 4;
        }),
      ),
      3 => BatchTripsPage(
        controller: c,
        onOpenRoutes: () => _navigate(0),
        onBatchStarted: () => setState(() {
          _monitoredTaskId = null;
          _page = 4;
        }),
      ),
      4 => MonitorPage(
        controller: c,
        selectedTaskId: _monitoredTaskId,
        onSelectTask: (taskId) => setState(() => _monitoredTaskId = taskId),
        onCreateTrip: () => _navigate(2),
      ),
      _ => SettingsPage(controller: c),
    };
  }
}
