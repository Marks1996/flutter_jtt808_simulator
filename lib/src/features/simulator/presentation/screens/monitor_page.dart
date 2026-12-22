import 'dart:io';
import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../../utils/platform_info.dart';
import '../providers/simulator_provider.dart';
import '../widgets/log_detail_dialog.dart';
import '../widgets/route_preview.dart';
import '../widgets/sim_ui.dart';
import '../widgets/task_controls.dart';

/// 实时行程监控页（对标 jtt808-simulator）：
/// - 未选中行程时展示全部行程监控列表；
/// - 选中行程后进入三区全屏监控详情（左上大地图 + 右侧 32 位报警/状态控制 + 底部实时协议日志）。
class MonitorPage extends StatefulWidget {
  const MonitorPage({
    super.key,
    required this.controller,
    required this.selectedTaskId,
    required this.onSelectTask,
    required this.onCreateTrip,
  });

  final SimulatorController controller;
  final String? selectedTaskId;
  final ValueChanged<String?> onSelectTask;
  final VoidCallback onCreateTrip;

  @override
  State<MonitorPage> createState() => _MonitorPageState();
}

class _MonitorPageState extends State<MonitorPage> {
  final _search = TextEditingController();
  final _logSearch = TextEditingController();
  final _videoHost = TextEditingController(text: '127.0.0.1');
  final _videoPort = TextEditingController(text: '10000');
  final _videoChannel = TextEditingController(text: '1');
  final _packetMsgId = TextEditingController(text: '0x0002');
  final _packetBodyHex = TextEditingController();
  final _packetRawHex = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    _logSearch.dispose();
    _videoHost.dispose();
    _videoPort.dispose();
    _videoChannel.dispose();
    _packetMsgId.dispose();
    _packetBodyHex.dispose();
    _packetRawHex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final activeTask = widget.selectedTaskId == null
        ? null
        : c.tasks.where((t) => t.id == widget.selectedTaskId).firstOrNull;
    if (activeTask != null) {
      return _buildDetail(context, activeTask);
    }
    return _buildList(context);
  }

  Widget _buildList(BuildContext context) {
    final c = widget.controller;
    final q = _search.text.trim().toLowerCase();
    final filtered = c.tasks.where((task) {
      if (q.isEmpty) return true;
      final t = c.terminal(task.terminalId);
      final r = c.route(task.routeId);
      return task.name.toLowerCase().contains(q) ||
          t.plate.toLowerCase().contains(q) ||
          t.phone.contains(q) ||
          r.name.toLowerCase().contains(q);
    }).toList();

    return SimPage(
      title: tr('sim.monitor'),
      subtitle: tr('sim.monitor_subtitle'),
      actions: [
        if (c.tasks.isNotEmpty)
          SimButton(
            key: const ValueKey('monitor-stop-all'),
            label: tr('sim.stop_all_trips'),
            icon: Icons.stop_circle_outlined,
            onPressed: c.onlineCount > 0 || c.runningCount > 0
                ? () => simRun(context, c.stopAllTrips)
                : null,
          ),
        SimButton(
          key: const ValueKey('monitor-new-trip'),
          label: tr('sim.trip_create'),
          primary: true,
          icon: Icons.add,
          onPressed: widget.onCreateTrip,
        ),
      ],
      children: [
        _statsBar(context, c),
        if (c.tasks.isEmpty)
          SimPanel(
            child: SimEmpty(
              title: tr('sim.no_trips'),
              message: tr('sim.no_trips_hint'),
              icon: Icons.directions_car_outlined,
              action: SimButton(
                label: tr('sim.trip_create'),
                primary: true,
                icon: Icons.play_arrow,
                onPressed: widget.onCreateTrip,
              ),
            ),
          )
        else ...[
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: SimField(
                key: const ValueKey('monitor-search'),
                label: tr('sim.search_tasks'),
                hint: tr('sim.monitor_search_hint'),
                compact: true,
                controller: _search,
                onChanged: (_) => setState(() {}),
                suffix: _search.text.isEmpty
                    ? Icon(
                        Icons.search,
                        size: 16,
                        color: context.colors.onSurfaceVariant,
                      )
                    : SimIconButton(
                        tooltip: tr('sim.clear_search'),
                        onPressed: () => setState(_search.clear),
                        icon: const Icon(Icons.close, size: 16),
                      ),
              ),
            ),
          ),
          SimPanel(
            padding: false,
            child: Column(
              children: [
                for (var i = 0; i < filtered.length; i++)
                  _tripRow(context, filtered[i], first: i == 0),
                if (filtered.isEmpty)
                  Padding(
                    padding: EdgeInsets.all(SimSpace.lg),
                    child: Text(
                      tr('sim.no_matching_tasks'),
                      style: context.textTheme.bodySmall?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _statsBar(BuildContext context, SimulatorController c) {
    final items = [
      (tr('sim.online_terminals'), '${c.onlineCount} / ${c.terminals.length}'),
      (tr('sim.running_tasks'), '${c.runningCount}'),
      (tr('sim.messages_sent'), '${c.sentCount}'),
      (tr('sim.messages_received'), '${c.receivedCount}'),
    ];
    return SimPanel(
      padding: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cols = constraints.maxWidth < 560 ? 2 : 4;
          return Wrap(
            children: [
              for (var i = 0; i < items.length; i++)
                Container(
                  width: constraints.maxWidth / cols,
                  padding: EdgeInsets.all(SimSpace.md),
                  decoration: BoxDecoration(
                    border: Border(
                      right: i % cols < cols - 1
                          ? BorderSide(color: context.colors.outlineVariant)
                          : BorderSide.none,
                      bottom: i < items.length - cols
                          ? BorderSide(color: context.colors.outlineVariant)
                          : BorderSide.none,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        items[i].$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.textTheme.bodySmall?.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                      SizedBox(height: SimSpace.xs),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          items[i].$2,
                          style: context.textTheme.headlineSmall?.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _tripRow(
    BuildContext context,
    DriveTask task, {
    required bool first,
  }) {
    final c = widget.controller;
    final terminal = c.terminal(task.terminalId);
    final route = c.route(task.routeId);
    final tRuntime = c.runtime(terminal.id);
    final run = c.taskRuntimes[task.id];
    final progress = ((run?.player.progress ?? 0) * 100).toStringAsFixed(1);
    final fix = tRuntime.location;

    return Container(
      key: ValueKey('monitor-row-${task.id}'),
      padding: EdgeInsets.symmetric(
        horizontal: SimSpace.md,
        vertical: SimSpace.ms,
      ),
      decoration: BoxDecoration(
        border: first
            ? null
            : Border(top: BorderSide(color: context.colors.outlineVariant)),
      ),
      child: Wrap(
        spacing: SimSpace.md,
        runSpacing: SimSpace.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${terminal.plate} · ${route.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: SimSpace.xs),
                Text(
                  '${terminal.phone} · ${terminal.host}:${terminal.port}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: simNumberStyle(context)?.copyWith(
                    fontSize: 12,
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Wrap(
            spacing: SimSpace.md,
            runSpacing: SimSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SimPhase(tRuntime.phase),
              TaskStatus(controller: c, task: task),
              Text(
                '$progress% · ${fix.latitude.toStringAsFixed(4)}, ${fix.longitude.toStringAsFixed(4)}',
                style: simNumberStyle(context)?.copyWith(fontSize: 12),
              ),
              Text(
                '↑${tRuntime.sent} / ↓${tRuntime.received}',
                style: simNumberStyle(context)?.copyWith(
                  fontSize: 12,
                  color: context.colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          Wrap(
            spacing: SimSpace.xs,
            runSpacing: SimSpace.xs,
            children: [
              ShadButton(
                key: ValueKey('monitor-open-${task.id}'),
                size: ShadButtonSize.sm,
                onPressed: () => widget.onSelectTask(task.id),
                child: Text(tr('sim.monitor_detail')),
              ),
              ShadButton.outline(
                size: ShadButtonSize.sm,
                onPressed: () => simRun(
                  context,
                  () => c.terminateTrip(task.id),
                ),
                child: Text(tr('sim.stop')),
              ),
              SimIconButton(
                key: ValueKey('monitor-delete-${task.id}'),
                tooltip: tr('sim.delete_task'),
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () async {
                  if (await simConfirm(
                        context,
                        title: tr('sim.delete_task'),
                        body: tr(
                          'sim.delete_named',
                          namedArgs: {'name': task.name},
                        ),
                        destructive: true,
                      ) &&
                      context.mounted) {
                    await simRun(context, () => c.deleteTask(task.id));
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  int _drawerTab = 0; // 0=日志, 1=报警/状态, 2=视频/硬件
  int _flagTab = 0;
  int _packetMode = 0; // 0=自动组帧, 1=原始HEX
  String? _packetError;
  bool _drawerOpen = true;

  Widget _buildDetail(BuildContext context, DriveTask task) {
    final c = widget.controller;
    final terminal = c.terminal(task.terminalId);
    final route = c.route(task.routeId);
    final tRuntime = c.runtime(terminal.id);
    final tRun = c.taskRuntimes[task.id];
    final fix = tRuntime.location;
    final progress = tRun?.player.progress ?? 0;
    final travelled = tRun?.player.travelledKm ?? 0;

    final query = _logSearch.text.trim().toLowerCase();
    final logs = c.logs
        .where(
          (log) =>
              log.terminalId == terminal.id &&
              (query.isEmpty ||
                  log.idHex.toLowerCase().contains(query) ||
                  log.message.toLowerCase().contains(query) ||
                  log.hex.toLowerCase().contains(query)),
        )
        .toList()
        .reversed
        .take(100)
        .toList();

    final topInset = MediaQuery.paddingOf(context).top;
    final overlayBg = context.colors.surfaceContainerLow.withValues(alpha: .94);

    return Padding(
      key: ValueKey('monitor-detail-${task.id}'),
      padding: EdgeInsets.fromLTRB(
        SimSpace.ms,
        topInset + SimSpace.ms,
        SimSpace.ms,
        SimSpace.ms,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: AppBorders.card,
          border: Border.all(color: context.colors.outlineVariant),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final compact = box.maxWidth < 760;
            final drawerWidth = compact ? box.maxWidth - SimSpace.ms * 2 : 380.0;
            final telemetryMaxWidth = _drawerOpen && !compact
                ? math.max(
                    220,
                    math.min(340, box.maxWidth - drawerWidth - SimSpace.ms * 3),
                  ).toDouble()
                : compact
                ? box.maxWidth - SimSpace.ms * 2
                : 340.0;
            final backButton = SimIconButton(
              key: const ValueKey('monitor-detail-back'),
              tooltip: tr('sim.back_to_list'),
              icon: const Icon(Icons.arrow_back, size: 18),
              onPressed: () => widget.onSelectTask(null),
            );
            final heartbeatButton = SimButton(
              label: tr('sim.heartbeat'),
              icon: Icons.favorite_border,
              onPressed: tRuntime.phase == ConnectionPhase.online
                  ? () => simRun(context, () => c.heartbeat(terminal.id))
                  : null,
            );
            final sendLocationButton = SimButton(
              label: tr('sim.send_location'),
              icon: Icons.near_me_outlined,
              onPressed: tRuntime.phase == ConnectionPhase.online
                  ? () => simRun(context, () => c.sendLocation(terminal.id))
                  : null,
            );
            final terminateButton = SimButton(
              key: const ValueKey('monitor-terminate-trip'),
              label: tr('sim.terminate_trip'),
              icon: Icons.power_settings_new,
              onPressed: () => simRun(context, () => c.terminateTrip(task.id)),
            );
            final drawerToggleButton = SimIconButton(
              key: const ValueKey('monitor-drawer-toggle'),
              tooltip: _drawerOpen
                  ? tr('sim.close')
                  : tr('sim.monitor_detail'),
              icon: Icon(
                _drawerOpen
                    ? (compact ? Icons.expand_more : Icons.chevron_right)
                    : Icons.tune_outlined,
                size: 18,
              ),
              onPressed: () => setState(() => _drawerOpen = !_drawerOpen),
            );
            final topToolbar = DecoratedBox(
              key: const ValueKey('monitor-top-toolbar'),
              decoration: BoxDecoration(
                color: overlayBg,
                borderRadius: AppBorders.card,
                border: Border.all(color: context.colors.outlineVariant),
                boxShadow: AppShadows.card,
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? SimSpace.ms : SimSpace.md,
                  vertical: SimSpace.sm,
                ),
                child: compact
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              backButton,
                              SizedBox(width: SimSpace.xs),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      terminal.plate,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: context.textTheme.titleSmall,
                                    ),
                                    Text(
                                      '${terminal.phone} · ${terminal.host}:${terminal.port}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: simCodeStyle(context)?.copyWith(
                                        fontSize: 11,
                                        color: context.colors.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(width: SimSpace.xs),
                              SimPhase(tRuntime.phase),
                              drawerToggleButton,
                            ],
                          ),
                          SizedBox(height: SimSpace.xs),
                          if (_drawerOpen) ...[
                            Text(
                              '${route.name} · ${(progress * 100).toStringAsFixed(1)}% · ${fix.speed.toStringAsFixed(1)} km/h',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: simCodeStyle(context)?.copyWith(
                                fontSize: 11,
                                color: context.colors.onSurfaceVariant,
                              ),
                            ),
                            SizedBox(height: SimSpace.xs),
                          ],
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                TaskStatus(controller: c, task: task),
                                SizedBox(width: SimSpace.sm),
                                TaskControls(controller: c, task: task),
                                SizedBox(width: SimSpace.xs),
                                heartbeatButton,
                                SizedBox(width: SimSpace.xs),
                                sendLocationButton,
                                SizedBox(width: SimSpace.xs),
                                terminateButton,
                              ],
                            ),
                          ),
                        ],
                      )
                    : Wrap(
                        spacing: SimSpace.sm,
                        runSpacing: SimSpace.sm,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Wrap(
                            spacing: SimSpace.sm,
                            runSpacing: SimSpace.xs,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              backButton,
                              Text(
                                terminal.plate,
                                style: context.textTheme.titleSmall,
                              ),
                              Text(
                                '${terminal.phone} · ${terminal.host}:${terminal.port}',
                                style: simCodeStyle(context)?.copyWith(
                                  color: context.colors.onSurfaceVariant,
                                ),
                              ),
                              SimPhase(tRuntime.phase),
                              TaskStatus(controller: c, task: task),
                            ],
                          ),
                          Wrap(
                            spacing: SimSpace.xs,
                            runSpacing: SimSpace.xs,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              TaskControls(controller: c, task: task),
                              heartbeatButton,
                              sendLocationButton,
                              terminateButton,
                              drawerToggleButton,
                            ],
                          ),
                        ],
                      ),
              ),
            );
            final telemetryCard = ConstrainedBox(
              constraints: BoxConstraints(maxWidth: telemetryMaxWidth),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: overlayBg,
                  borderRadius: AppBorders.card,
                  border: Border.all(color: context.colors.outlineVariant),
                  boxShadow: AppShadows.card,
                ),
                child: Padding(
                  padding: EdgeInsets.all(SimSpace.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              route.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.textTheme.labelLarge,
                            ),
                          ),
                          Text(
                            '${(progress * 100).toStringAsFixed(1)}%',
                            style: simCodeStyle(context),
                          ),
                        ],
                      ),
                      SizedBox(height: SimSpace.xs),
                      ShadProgress(minHeight: 3, value: progress),
                      SizedBox(height: SimSpace.sm),
                      Wrap(
                        spacing: SimSpace.md,
                        runSpacing: SimSpace.xs,
                        children: [
                          _metric(
                            context,
                            tr('sim.coordinates'),
                            '${fix.latitude.toStringAsFixed(5)}, ${fix.longitude.toStringAsFixed(5)}',
                          ),
                          _metric(
                            context,
                            tr('sim.field.speed'),
                            '${fix.speed.toStringAsFixed(1)} km/h · ${fix.direction}°',
                          ),
                          _metric(
                            context,
                            tr('sim.field.mileage'),
                            '${travelled.toStringAsFixed(2)} / ${route.distanceKm.toStringAsFixed(2)} km',
                          ),
                          _metric(
                            context,
                            tr('sim.messages_sent_received'),
                            '↑${tRuntime.sent} / ↓${tRuntime.received}',
                          ),
                        ],
                      ),
                      if (tRuntime.details.isNotEmpty) ...[
                        SizedBox(height: SimSpace.xs),
                        Text(
                          tRuntime.details,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.textTheme.bodySmall?.copyWith(
                            color: tRuntime.phase == ConnectionPhase.failed
                                ? context.colors.error
                                : context.colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
            final drawerCard = DecoratedBox(
              key: const ValueKey('monitor-floating-drawer'),
              decoration: BoxDecoration(
                color: overlayBg,
                borderRadius: AppBorders.card,
                border: Border.all(color: context.colors.outlineVariant),
                boxShadow: AppShadows.card,
              ),
              child: Padding(
                padding: EdgeInsets.all(compact ? SimSpace.ms : SimSpace.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final maxTextWidth = math
                            .max(24, (constraints.maxWidth - 16) / 3 - 14)
                            .toDouble();
                        return ShadTabs<int>(
                          value: _drawerTab,
                          onChanged: (v) => setState(() => _drawerTab = v),
                          tabs: [
                            _compactTab(
                              value: 0,
                              label: tr('sim.nav.protocol_logs'),
                              maxWidth: maxTextWidth,
                            ),
                            _compactTab(
                              value: 1,
                              label: tr('sim.alarm_flags'),
                              maxWidth: maxTextWidth,
                            ),
                            _compactTab(
                              value: 2,
                              label: '1078',
                              maxWidth: maxTextWidth,
                            ),
                          ],
                        );
                      },
                    ),
                    SizedBox(height: SimSpace.sm),
                    Expanded(
                      child: switch (_drawerTab) {
                        0 => _drawerLogsBody(context, terminal, tRuntime, logs),
                        1 => SingleChildScrollView(
                          key: const ValueKey('monitor-flags-scroll'),
                          child: _flagsPanelBody(
                            context,
                            terminal,
                            tRuntime,
                            fix,
                          ),
                        ),
                        _ => SingleChildScrollView(
                          key: const ValueKey('monitor-video-scroll'),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (PlatformInfo.isAndroid ||
                                  PlatformInfo.isIOS ||
                                  c.isMobileCameraSupported) ...[
                                _mobileHardwareSection(
                                  context,
                                  terminal,
                                  tRuntime,
                                ),
                                SizedBox(height: SimSpace.md),
                              ],
                              _video1078Section(
                                context,
                                terminal,
                                tRuntime,
                              ),
                            ],
                          ),
                        ),
                      },
                    ),
                  ],
                ),
              ),
            );
            return Stack(
              children: [
                // 底层：100% 铺满工作区的实时地图，滚轮直接缩放无冲突
                Positioned.fill(
                  child: RoutePreview(
                    route: route,
                    location: fix,
                    fullBleed: true,
                    showFooterDetails: false,
                    showGrid: false,
                  ),
                ),
                // 上层悬浮布局：用 Column 真实占位，确保工具条换行时与右侧抽屉永不重叠；
                // Stack 透明区域不拦截手势，拖拽与滚轮直接透传给底图。
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.all(SimSpace.ms),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        topToolbar,
                        SizedBox(height: SimSpace.ms),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, area) => Stack(
                              children: [
                                if (!compact || !_drawerOpen)
                                  Align(
                                    alignment: Alignment.bottomLeft,
                                    child: telemetryCard,
                                  ),
                                if (_drawerOpen)
                                  Align(
                                    alignment: compact
                                        ? Alignment.bottomCenter
                                        : Alignment.topRight,
                                    child: SizedBox(
                                      width: compact
                                          ? double.infinity
                                          : drawerWidth,
                                      height: compact
                                          ? math
                                                .min(
                                                  area.maxHeight,
                                                  math.max(
                                                    220,
                                                    area.maxHeight * 0.65,
                                                  ),
                                                )
                                                .toDouble()
                                          : double.infinity,
                                      child: drawerCard,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _metric(BuildContext context, String label, String value) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: context.textTheme.bodySmall?.copyWith(
          fontSize: 11,
          color: context.colors.onSurfaceVariant,
        ),
      ),
      Text(value, style: simCodeStyle(context)?.copyWith(fontSize: 11)),
    ],
  );

  Widget _flagsPanelBody(
    BuildContext context,
    TerminalConfig terminal,
    TerminalRuntime runtime,
    LocationFix fix,
  ) {
    final c = widget.controller;
    const alarmBits = <(int, String)>[
      (0, 'sim.jt_alarm.00'),
      (1, 'sim.jt_alarm.01'),
      (2, 'sim.jt_alarm.02'),
      (3, 'sim.jt_alarm.03'),
      (4, 'sim.jt_alarm.04'),
      (5, 'sim.jt_alarm.05'),
      (6, 'sim.jt_alarm.06'),
      (7, 'sim.jt_alarm.07'),
      (8, 'sim.jt_alarm.08'),
      (9, 'sim.jt_alarm.09'),
      (10, 'sim.jt_alarm.10'),
      (11, 'sim.jt_alarm.11'),
      (12, 'sim.jt_alarm.12'),
      (13, 'sim.jt_alarm.13'),
      (14, 'sim.jt_alarm.14'),
      (15, 'sim.jt_alarm.15'),
      (16, 'sim.jt_alarm.16'),
      (17, 'sim.jt_alarm.17'),
      (18, 'sim.jt_alarm.18'),
      (19, 'sim.jt_alarm.19'),
      (20, 'sim.jt_alarm.20'),
      (21, 'sim.jt_alarm.21'),
      (22, 'sim.jt_alarm.22'),
      (23, 'sim.jt_alarm.23'),
      (24, 'sim.jt_alarm.24'),
      (25, 'sim.jt_alarm.25'),
      (26, 'sim.jt_alarm.26'),
      (27, 'sim.jt_alarm.27'),
      (28, 'sim.jt_alarm.28'),
      (29, 'sim.jt_alarm.29'),
      (30, 'sim.jt_alarm.30'),
      (31, 'sim.jt_alarm.31'),
    ];
    const statusBits = <(int, String)>[
      (0, 'sim.jt_status.00'),
      (1, 'sim.jt_status.01'),
      (2, 'sim.jt_status.02'),
      (3, 'sim.jt_status.03'),
      (4, 'sim.jt_status.04'),
      (5, 'sim.jt_status.05'),
      (6, 'sim.jt_status.06'),
      (7, 'sim.jt_status.07'),
      (8, 'sim.jt_status.08'),
      (9, 'sim.jt_status.09'),
      (10, 'sim.jt_status.10'),
      (11, 'sim.jt_status.11'),
      (12, 'sim.jt_status.12'),
      (13, 'sim.jt_status.13'),
      (14, 'sim.jt_status.14'),
      (15, 'sim.jt_status.15'),
      (16, 'sim.jt_status.16'),
      (17, 'sim.jt_status.17'),
      (18, 'sim.jt_status.18'),
      (19, 'sim.jt_status.19'),
      (20, 'sim.jt_status.20'),
      (21, 'sim.jt_status.21'),
      (22, 'sim.jt_status.22'),
      (23, 'sim.jt_status.23'),
      (24, 'sim.jt_status.24'),
      (25, 'sim.jt_status.25'),
      (26, 'sim.jt_status.26'),
      (27, 'sim.jt_status.27'),
      (28, 'sim.jt_status.28'),
      (29, 'sim.jt_status.29'),
      (30, 'sim.jt_status.30'),
      (31, 'sim.jt_status.31'),
    ];

    final activeList = _flagTab == 0 ? alarmBits : statusBits;
    final isAlarm = _flagTab == 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                isAlarm ? simHex(fix.alarm) : simHex(fix.status),
                style: simCodeStyle(context),
              ),
            ),
            if (isAlarm && fix.alarm != 0)
              SimTextButton(
                onPressed: () => simRun(context, () async {
                  c.updateLocation(terminal.id, fix.copyWith(alarm: 0));
                  if (runtime.phase == ConnectionPhase.online) {
                    await c.sendLocation(terminal.id);
                  }
                }),
                child: Text(tr('sim.clear')),
              ),
          ],
        ),
        SizedBox(height: SimSpace.xs),
        LayoutBuilder(
          builder: (context, constraints) {
            final maxTextWidth = math
                .max(24, (constraints.maxWidth - 12) / 2 - 14)
                .toDouble();
            return ShadTabs<int>(
              value: _flagTab,
              onChanged: (v) => setState(() => _flagTab = v),
              tabs: [
                _compactTab(
                  value: 0,
                  label: '${tr('sim.alarm_flags')} (32)',
                  maxWidth: maxTextWidth,
                ),
                _compactTab(
                  value: 1,
                  label: '${tr('sim.status_flags')} (32)',
                  maxWidth: maxTextWidth,
                ),
              ],
            );
          },
        ),
        SizedBox(height: SimSpace.sm),
        LayoutBuilder(
          builder: (context, constraints) => Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (bit, labelKey) in activeList)
                _bitChip(
                  context,
                  key: ValueKey('${isAlarm ? 'alarm' : 'status'}-bit-$bit'),
                  bit: bit,
                  label: tr(labelKey),
                  maxWidth: constraints.maxWidth,
                  active: isAlarm
                      ? (fix.alarm & (1 << bit)) != 0
                      : (fix.status & (1 << bit)) != 0,
                  danger: isAlarm,
                  onPressed: !isAlarm && (bit == 2 || bit == 3)
                      ? null
                      : () => simRun(
                          context,
                          () => isAlarm
                              ? c.toggleAlarmBit(terminal.id, bit)
                              : c.toggleStatusBit(terminal.id, bit),
                        ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _drawerLogsBody(
    BuildContext context,
    TerminalConfig terminal,
    TerminalRuntime runtime,
    List<ProtocolLog> logs,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final compactRow = constraints.maxWidth < 340;
      final searchBar = Row(
        children: [
          Expanded(
            child: SimField(
              label: tr('sim.search_logs'),
              hint: tr('sim.search_logs_hint'),
              compact: true,
              controller: _logSearch,
              onChanged: (_) => setState(() {}),
              suffix: _logSearch.text.isEmpty
                  ? Icon(
                      Icons.search,
                      size: 16,
                      color: context.colors.onSurfaceVariant,
                    )
                  : SimIconButton(
                      tooltip: tr('sim.clear_search'),
                      onPressed: () => setState(_logSearch.clear),
                      icon: const Icon(Icons.close, size: 16),
                    ),
            ),
          ),
          SizedBox(width: SimSpace.xs),
          SimTextButton(
            onPressed: widget.controller.logs.isEmpty
                ? null
                : widget.controller.clearLogs,
            child: Text(tr('sim.clear')),
          ),
        ],
      );
      final logList = logs.isEmpty
          ? Center(
              child: Text(
                tr('sim.no_logs_hint'),
                style: context.textTheme.bodySmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
            )
          : ListView.builder(
              itemCount: logs.length,
              itemExtent: 34,
              itemBuilder: (context, index) {
                final log = logs[index];
                return InkWell(
                  borderRadius: AppBorders.input,
                  onTap: () => showLogDetail(context, widget.controller, log),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: SimSpace.xs),
                    child: Row(
                      children: [
                        Text(
                          compactRow
                              ? DateFormat('HH:mm:ss').format(log.time)
                              : simTime(log.time),
                          style: simCodeStyle(context),
                        ),
                        SizedBox(width: SimSpace.xs),
                        Icon(
                          log.isError
                              ? Icons.error_outline
                              : log.direction == LogDirection.received
                              ? Icons.south_west
                              : log.direction == LogDirection.sent
                              ? Icons.north_east
                              : Icons.info_outline,
                          size: 13,
                          color: log.isError
                              ? context.colors.error
                              : context.colors.onSurfaceVariant,
                        ),
                        SizedBox(width: SimSpace.xs),
                        SizedBox(
                          width: 48,
                          child: Text(
                            log.idHex,
                            style: simCodeStyle(context),
                          ),
                        ),
                        SizedBox(width: SimSpace.xs),
                        Expanded(
                          child: Text(
                            log.message,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
      if (constraints.maxHeight < 180) {
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              searchBar,
              SizedBox(height: SimSpace.sm),
              SizedBox(height: 72, child: logList),
              Divider(height: SimSpace.md),
              _customPacketSection(context, terminal, runtime, maxHeight: 280),
            ],
          ),
        );
      }
      final packetMaxHeight = math
          .min(280, math.max(96, constraints.maxHeight * 0.55))
          .toDouble();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          searchBar,
          SizedBox(height: SimSpace.sm),
          Expanded(child: logList),
          Divider(height: SimSpace.md),
          _customPacketSection(
            context,
            terminal,
            runtime,
            maxHeight: packetMaxHeight,
          ),
        ],
      );
    },
  );

  Widget _customPacketSection(
    BuildContext context,
    TerminalConfig terminal,
    TerminalRuntime runtime, {
    double maxHeight = 280,
  }) {
    final online = runtime.phase == ConnectionPhase.online;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(
        child: SimExpansion(
          key: const ValueKey('custom-packet-section'),
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.only(top: SimSpace.sm),
          title: Text(
            tr('sim.custom_packet_title'),
            style: context.textTheme.labelMedium,
          ),
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final maxTextWidth = math
                    .max(24, (constraints.maxWidth - 12) / 2 - 14)
                    .toDouble();
                return ShadTabs<int>(
                  value: _packetMode,
                  onChanged: (v) => setState(() {
                    _packetMode = v;
                    _packetError = null;
                  }),
                  tabs: [
                    _compactTab(
                      key: const ValueKey('packet-mode-auto'),
                      value: 0,
                      label: tr('sim.custom_packet_auto'),
                      maxWidth: maxTextWidth,
                    ),
                    _compactTab(
                      key: const ValueKey('packet-mode-raw'),
                      value: 1,
                      label: tr('sim.custom_packet_raw'),
                      maxWidth: maxTextWidth,
                    ),
                  ],
                );
              },
            ),
            SizedBox(height: SimSpace.sm),
            if (_packetMode == 0) ...[
              SimField(
                key: const ValueKey('custom-packet-msg-id'),
                label: tr('sim.custom_packet_msg_id'),
                hint: '0x0200',
                compact: true,
                controller: _packetMsgId,
                onChanged: (_) => setState(() => _packetError = null),
              ),
              SizedBox(height: SimSpace.sm),
              SimField(
                key: const ValueKey('custom-packet-body-hex'),
                label: tr('sim.custom_packet_body_hex'),
                hint: tr('sim.custom_packet_body_hint'),
                compact: true,
                controller: _packetBodyHex,
                minLines: 2,
                maxLines: 4,
                onChanged: (_) => setState(() => _packetError = null),
              ),
            ] else
              SimField(
                key: const ValueKey('custom-packet-raw-hex'),
                label: tr('sim.custom_packet_raw'),
                hint: tr('sim.custom_packet_raw_hint'),
                compact: true,
                controller: _packetRawHex,
                minLines: 3,
                maxLines: 5,
                onChanged: (_) => setState(() => _packetError = null),
              ),
            if (_packetError case final err?) ...[
              SizedBox(height: SimSpace.xs),
              Text(
                err,
                style: context.textTheme.bodySmall?.copyWith(
                  color: context.colors.error,
                ),
              ),
            ],
            SizedBox(height: SimSpace.sm),
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr(
                      online
                          ? (_packetMode == 0
                                ? 'sim.custom_packet_auto_help'
                                : 'sim.custom_packet_raw_help')
                          : 'sim.errors.connect_first',
                    ),
                    style: context.textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      color: context.colors.onSurfaceVariant,
                    ),
                  ),
                ),
                SizedBox(width: SimSpace.sm),
                SimButton(
                  key: const ValueKey('custom-packet-send'),
                  label: tr('sim.custom_packet_send'),
                  icon: Icons.send_outlined,
                  primary: true,
                  onPressed: online
                      ? () => _sendCustomPacket(context, terminal)
                      : null,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _sendCustomPacket(
    BuildContext context,
    TerminalConfig terminal,
  ) async {
    setState(() => _packetError = null);
    try {
      if (_packetMode == 0) {
        final rawId = _packetMsgId.text.trim().replaceFirst(
          RegExp(r'^0[xX]'),
          '',
        );
        final msgId = int.tryParse(rawId, radix: 16);
        if (msgId == null || msgId < 0 || msgId > 0xffff) {
          throw const FormatException('invalid_message_id');
        }
        final sent = await widget.controller.sendMessage(
          terminal.id,
          messageId: msgId,
          bodyHex: _packetBodyHex.text,
        );
        if (!context.mounted) return;
        final idHex = '0x${msgId.toRadixString(16).padLeft(4, '0').toUpperCase()}';
        ShadToaster.of(context).show(
          ShadToast(
            description: Text(
              tr(
                'sim.custom_packet_sent',
                namedArgs: {'id': idHex, 'seq': '${sent.sequence}'},
              ),
            ),
          ),
        );
      } else {
        await widget.controller.sendRaw(terminal.id, _packetRawHex.text);
        if (!context.mounted) return;
        ShadToaster.of(context).show(
          ShadToast(description: Text(tr('sim.custom_packet_raw_sent'))),
        );
      }
    } catch (error) {
      if (!mounted) return;
      final message = error is FormatException
          ? switch (error.message) {
              'connect_first' ||
              'invalid_message_id' ||
              'invalid_hex' => tr('sim.errors.${error.message}'),
              _ => error.message,
            }
          : simError(error);
      setState(() => _packetError = message);
    }
  }

  Widget _mobileHardwareSection(
    BuildContext context,
    TerminalConfig terminal,
    TerminalRuntime runtime,
  ) {
    final c = widget.controller;
    return SimPanel(
      key: const ValueKey('mobile-hardware-panel'),
      title: tr('sim.mobile_sim_title'),
      subtitle: tr('sim.mobile_sim_hint'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (PlatformInfo.isAndroid || PlatformInfo.isIOS) ...[
            ShadSwitch(
              key: const ValueKey('mobile-gps-switch'),
              value: runtime.mobileGpsActive,
              label: Text(
                tr('sim.mobile_gps_label'),
                style: context.textTheme.bodyMedium,
              ),
              sublabel: Text(
                tr('sim.mobile_gps_hint'),
                style: context.textTheme.bodySmall,
              ),
              onChanged: (enabled) => simRun(
                context,
                () => c.toggleMobileGps(terminal.id, enabled),
              ),
            ),
            SizedBox(height: SimSpace.md),
          ],
          ShadSwitch(
            key: const ValueKey('mobile-camera-switch'),
            value: runtime.mobileCameraActive,
            enabled: c.isMobileCameraSupported,
            label: Text(
              tr('sim.mobile_camera_label'),
              style: context.textTheme.bodyMedium,
            ),
            sublabel: Text(
              runtime.mobileCameraActive
                  ? tr(
                      'sim.mobile_camera_streaming',
                      namedArgs: {'frames': '${runtime.mobileCameraFrames}'},
                    )
                  : tr('sim.mobile_camera_hint'),
              style: context.textTheme.bodySmall,
            ),
            onChanged: (enabled) => simRun(
              context,
              () => c.toggleMobileCamera(terminal.id, enabled),
            ),
          ),
          if (runtime.mobileCameraActive) ...[
            SizedBox(height: SimSpace.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: SimButton(
                key: const ValueKey('mobile-camera-switch-lens'),
                label: tr('sim.mobile_camera_switch_lens'),
                icon: Icons.cameraswitch_outlined,
                onPressed: () => simRun(context, c.switchMobileCamera),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _video1078Section(
    BuildContext context,
    TerminalConfig terminal,
    TerminalRuntime runtime,
  ) {
    final c = widget.controller;
    return SimPanel(
      title: tr('sim.video_1078_title'),
      subtitle: tr('sim.video_1078_hint'),
      trailing: Text(
        tr(
          'sim.video_1078_active_count',
          namedArgs: {'count': '${runtime.videoStreams.length}'},
        ),
        style: simNumberStyle(context)?.copyWith(
          fontSize: 12,
          color: context.colors.onSurfaceVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (runtime.videoStreams.isNotEmpty) ...[
            for (final s in runtime.videoStreams)
              Padding(
                padding: EdgeInsets.only(bottom: SimSpace.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'CH${s.channelId} · ${s.serverIp}:${s.tcpPort} · ${s.phase} (${s.packetsSent} pkt)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: simCodeStyle(context),
                      ),
                    ),
                    SimIconButton(
                      tooltip: tr('sim.stop'),
                      icon: const Icon(Icons.stop, size: 16),
                      onPressed: () => simRun(
                        context,
                        () => c.stopVideoStream(terminal.id, s.channelId),
                      ),
                    ),
                  ],
                ),
              ),
            SizedBox(height: SimSpace.sm),
          ],
          Wrap(
            spacing: SimSpace.sm,
            runSpacing: SimSpace.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SimButton(
                key: const ValueKey('video-pick-h264'),
                label:
                    runtime.customH264Name ?? tr('sim.video_1078_pick_h264'),
                icon: Icons.video_file_outlined,
                onPressed: () => simRun(context, () async {
                  final picked = await FilePicker.platform.pickFiles(
                    type: FileType.custom,
                    allowedExtensions: const ['h264', '264'],
                    withData: true,
                  );
                  if (picked == null || picked.files.isEmpty) return;
                  final file = picked.files.first;
                  final bytes =
                      file.bytes ??
                      (file.path == null
                          ? null
                          : await File(file.path!).readAsBytes());
                  if (bytes == null || bytes.isEmpty) return;
                  c.setVideoSource(terminal.id, name: file.name, bytes: bytes);
                }),
              ),
              if (runtime.customH264Name != null)
                SimTextButton(
                  onPressed: () => c.setVideoSource(terminal.id),
                  child: Text(tr('sim.video_1078_use_builtin')),
                ),
            ],
          ),
          SizedBox(height: SimSpace.sm),
          SimExpansion(
            key: ValueKey('video-manual-${terminal.id}'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.only(top: SimSpace.sm),
            title: Text(
              tr('sim.video_1078_manual_push'),
              style: context.textTheme.bodySmall,
            ),
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final hostField = SimField(
                    key: const ValueKey('video-host'),
                    label: tr('sim.field.host'),
                    compact: true,
                    controller: _videoHost,
                  );
                  final portField = SimField(
                    key: const ValueKey('video-port'),
                    label: tr('sim.field.port'),
                    compact: true,
                    controller: _videoPort,
                    keyboardType: TextInputType.number,
                  );
                  final chField = SimField(
                    key: const ValueKey('video-channel'),
                    label: 'CH',
                    compact: true,
                    controller: _videoChannel,
                    keyboardType: TextInputType.number,
                  );
                  final startBtn = SimButton(
                    key: const ValueKey('video-manual-start'),
                    label: tr('sim.video_1078_start_push'),
                    primary: true,
                    icon: Icons.play_arrow,
                    onPressed: runtime.phase == ConnectionPhase.online
                        ? () => simRun(context, () async {
                            final port = int.tryParse(_videoPort.text.trim());
                            final ch = int.tryParse(_videoChannel.text.trim());
                            if (port == null || port < 1 || port > 65535) {
                              throw const FormatException('invalid_port');
                            }
                            await c.startManualVideoStream(
                              terminalId: terminal.id,
                              serverIp: _videoHost.text,
                              tcpPort: port,
                              channelId: (ch == null || ch < 1) ? 1 : ch,
                            );
                          })
                        : null,
                  );
                  if (constraints.maxWidth < 340) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        hostField,
                        SizedBox(height: SimSpace.sm),
                        Row(
                          children: [
                            Expanded(flex: 2, child: portField),
                            SizedBox(width: SimSpace.sm),
                            Expanded(child: chField),
                          ],
                        ),
                        SizedBox(height: SimSpace.sm),
                        startBtn,
                      ],
                    );
                  }
                  return Wrap(
                    spacing: SimSpace.sm,
                    runSpacing: SimSpace.sm,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    children: [
                      SizedBox(width: 200, child: hostField),
                      SizedBox(width: 110, child: portField),
                      SizedBox(width: 72, child: chField),
                      startBtn,
                    ],
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  ShadTab<int> _compactTab({
    Key? key,
    required int value,
    required String label,
    required double maxWidth,
  }) => ShadTab<int>(
    key: key,
    value: value,
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(label, maxLines: 1),
      ),
    ),
  );

  Widget _bitChip(
    BuildContext context, {
    required Key key,
    required int bit,
    required String label,
    required double maxWidth,
    required bool active,
    required bool danger,
    required VoidCallback? onPressed,
  }) {
    final code = bit.toString().padLeft(2, '0');
    final accent = danger ? context.colors.error : context.colors.primary;
    final bg = active
        ? accent.withValues(alpha: .18)
        : context.colors.surfaceContainer;
    final border = active ? accent : context.colors.outlineVariant;
    final codeColor = active ? accent : context.colors.onSurfaceVariant;
    final textColor = active
        ? context.colors.onSurface
        : context.colors.onSurface.withValues(alpha: onPressed == null ? .55 : .92);
    return Opacity(
      opacity: onPressed == null ? .55 : 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Material(
          color: bg,
          borderRadius: SimStyle.controlRadius,
          child: InkWell(
            key: key,
            borderRadius: SimStyle.controlRadius,
            onTap: onPressed,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: 8,
                vertical: PlatformInfo.isDesktop ? 5 : 8,
              ),
              decoration: BoxDecoration(
                borderRadius: SimStyle.controlRadius,
                border: Border.all(color: border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    code,
                    style: simCodeStyle(context)?.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: codeColor,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        height: 1.2,
                        color: textColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
