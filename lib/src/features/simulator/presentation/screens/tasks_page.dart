import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../services/desktop_window_service.dart';
import '../providers/simulator_provider.dart';
import '../widgets/route_preview.dart';
import '../widgets/sim_ui.dart';
import '../widgets/task_controls.dart';
import '../widgets/task_editor.dart';

class TasksPage extends StatefulWidget {
  const TasksPage({
    super.key,
    required this.controller,
    required this.onOpenRoutes,
    required this.onOpenTerminals,
  });
  final SimulatorController controller;
  final VoidCallback onOpenRoutes;
  final VoidCallback onOpenTerminals;

  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> {
  final _search = TextEditingController();
  final _expandedTaskIds = <String>{};
  String _phase = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<DriveTask> _filteredTasks() {
    final c = widget.controller;
    final query = _search.text.trim().toLowerCase();
    return c.tasks.where((task) {
      final phase = c.taskRuntimes[task.id]?.phase ?? TaskPhase.stopped;
      if (_phase.isNotEmpty && phase.name != _phase) return false;
      return query.isEmpty ||
          task.name.toLowerCase().contains(query) ||
          c.terminal(task.terminalId).name.toLowerCase().contains(query) ||
          c.route(task.routeId).name.toLowerCase().contains(query);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final canCreateTask = c.terminals.isNotEmpty && c.routes.isNotEmpty;
    return SimPage(
      title: tr('sim.tasks'),
      subtitle: tr('sim.tasks_subtitle'),
      actions: [
        ShadTooltip(
          builder: (_) => Text(
            tr(
              canCreateTask
                  ? 'sim.create_task'
                  : 'sim.errors.task_dependencies',
            ),
          ),
          child: SimButton(
            label: tr('sim.create_task'),
            primary: true,
            icon: Icons.add,
            onPressed: canCreateTask ? () => showTaskEditor(context, c) : null,
          ),
        ),
      ],
      children: [if (c.tasks.isNotEmpty) _filters(context), _tasks(context)],
    );
  }

  Widget _filters(BuildContext context) {
    final search = SimField(
      key: const ValueKey('task-search'),
      label: tr('sim.search_tasks'),
      hint: tr('sim.search_tasks_hint'),
      compact: true,
      controller: _search,
      onChanged: (_) => setState(() {}),
      suffix: _search.text.isEmpty
          ? Icon(Icons.search, size: 16, color: context.colors.onSurfaceVariant)
          : SimIconButton(
              tooltip: tr('sim.clear_search'),
              onPressed: () => setState(_search.clear),
              icon: const Icon(Icons.close, size: 16),
            ),
    );
    final filter = SimSelect<String>(
      key: const ValueKey('task-phase-filter'),
      label: tr('sim.task_phase_filter'),
      compact: true,
      value: _phase,
      items: [
        SimOption(value: '', child: Text(tr('sim.all_task_phases'))),
        for (final phase in [
          TaskPhase.running,
          TaskPhase.paused,
          TaskPhase.stopped,
          TaskPhase.completed,
        ])
          SimOption(
            value: phase.name,
            child: Text(tr('sim.task_phase.${phase.name}')),
          ),
      ],
      onChanged: (value) => setState(() => _phase = value ?? ''),
    );
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 548),
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth >= 520
              ? Row(
                  children: [
                    Expanded(child: search),
                    SizedBox(width: SimSpace.ms),
                    SizedBox(width: 180, child: filter),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    search,
                    SizedBox(height: SimSpace.ms),
                    filter,
                  ],
                ),
        ),
      ),
    );
  }

  Widget _tasks(BuildContext context) {
    final c = widget.controller;
    final tasks = _filteredTasks();
    final title = tr(
      'sim.tasks_count',
      namedArgs: {'count': '${c.tasks.length}'},
    );
    final filtered = _search.text.trim().isNotEmpty || _phase.isNotEmpty;
    final filteredCount = filtered
        ? tr(
            'sim.filtered_count',
            namedArgs: {
              'count': '${tasks.length}',
              'total': '${c.tasks.length}',
            },
          )
        : null;

    if (c.tasks.isEmpty) {
      return SimPanel(
        title: title,
        child: SimEmpty(
          title: tr('sim.no_tasks'),
          message: tr(
            c.terminals.isEmpty || c.routes.isEmpty
                ? 'sim.no_tasks_dependencies'
                : 'sim.no_tasks_hint',
          ),
          action: c.terminals.isEmpty
              ? SimButton(
                  key: const ValueKey('task-needs-terminal'),
                  label: tr('sim.open_terminals'),
                  onPressed: widget.onOpenTerminals,
                )
              : c.routes.isEmpty
              ? SimButton(
                  key: const ValueKey('task-needs-route'),
                  label: tr('sim.open_routes'),
                  onPressed: widget.onOpenRoutes,
                )
              : null,
        ),
      );
    }
    if (tasks.isEmpty) {
      return SimPanel(
        title: title,
        subtitle: filteredCount,
        child: SimEmpty(
          title: tr('sim.no_matching_tasks'),
          message: tr('sim.no_matching_tasks_hint'),
          icon: Icons.search,
          action: SimButton(
            key: const ValueKey('task-reset-filters'),
            label: tr('sim.reset_filters'),
            onPressed: () => setState(() {
              _search.clear();
              _phase = '';
            }),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: SimSpace.md,
          runSpacing: SimSpace.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(title, style: context.textTheme.titleMedium),
            if (filteredCount != null)
              Text(
                filteredCount,
                style: context.textTheme.bodySmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
          ],
        ),
        SizedBox(height: SimSpace.md),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: double.infinity),
            child: LayoutBuilder(
              builder: (context, constraints) {
                const cardMaxWidth = 480.0;
                const cardMinWidth = 300.0;
                final spacing = SimSpace.md;
                final columns =
                    ((constraints.maxWidth + spacing) /
                            (cardMinWidth + spacing))
                        .floor()
                        .clamp(1, tasks.length);
                final cardWidth = columns == 1
                    ? constraints.maxWidth
                    : math.min(
                        cardMaxWidth,
                        (constraints.maxWidth - spacing * (columns - 1)) /
                            columns,
                      );
                return Wrap(
                  key: const ValueKey('tasks-wrap'),
                  spacing: spacing,
                  runSpacing: SimSpace.md,
                  children: [
                    for (final task in tasks)
                      SizedBox(width: cardWidth, child: _task(context, task)),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _task(BuildContext context, DriveTask task) {
    final c = widget.controller;
    final runtime = c.taskRuntimes[task.id];
    final terminal = c.terminal(task.terminalId);
    final route = c.route(task.routeId);
    final percent = ((runtime?.player.progress ?? 0) * 100).toStringAsFixed(1);
    final expanded = _expandedTaskIds.contains(task.id);
    final association = '${terminal.name} · ${route.name}';
    final controlSize =
        DesktopWindowService.isSupported ||
            MediaQuery.sizeOf(context).width >= 600
        ? 32.0
        : 44.0;
    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          task.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: context.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        SizedBox(height: SimSpace.xs),
        ShadTooltip(
          builder: (_) => Text(association),
          child: Text(
            association,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.textTheme.bodySmall?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ShadButton.ghost(
          key: ValueKey('task-details-${task.id}'),
          size: ShadButtonSize.sm,
          height: controlSize,
          onPressed: () => setState(() {
            if (expanded) {
              _expandedTaskIds.remove(task.id);
            } else {
              _expandedTaskIds.add(task.id);
            }
          }),
          child: Text(
            tr(expanded ? 'sim.task_details_hide' : 'sim.task_details'),
          ),
        ),
        _taskMenu(context, task),
      ],
    );
    return ShadCard(
      key: ValueKey('task-card-${task.id}'),
      backgroundColor: context.colors.surfaceContainerLow,
      border: ShadBorder.all(color: context.colors.outlineVariant),
      radius: AppBorders.card,
      padding: EdgeInsets.zero,
      shadows: const [],
      child: Padding(
        padding: EdgeInsets.all(SimSpace.md),
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: constraints.maxWidth < 400 ? 92 : 132,
                    child: ShadButton.ghost(
                      key: ValueKey('task-route-preview-${task.id}'),
                      height: 0,
                      expands: true,
                      padding: EdgeInsets.zero,
                      onPressed: () => _showRoutePreview(context, route),
                      child: RoutePreview(
                        key: ValueKey('task-route-thumbnail-${task.id}'),
                        route: route,
                        thumbnail: true,
                        height: 112,
                      ),
                    ),
                  ),
                  SizedBox(width: SimSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        identity,
                        SizedBox(height: SimSpace.ms),
                        Wrap(
                          spacing: SimSpace.md,
                          runSpacing: SimSpace.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TaskStatus(controller: c, task: task),
                            Text(
                              '$percent%',
                              style: simNumberStyle(context)?.copyWith(
                                fontSize: 12,
                                color: context.colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        if (expanded) ...[
                          SizedBox(height: SimSpace.md),
                          ShadProgress(
                            value: runtime?.player.progress ?? 0,
                            minHeight: 4,
                            color: context.colors.primary,
                          ),
                          SizedBox(height: SimSpace.ms),
                          Text(
                            tr(
                              'sim.task_progress',
                              namedArgs: {
                                'percent': percent,
                                'distance': (runtime?.player.travelledKm ?? 0)
                                    .toStringAsFixed(2),
                              },
                            ),
                            style: simNumberStyle(
                              context,
                            )?.copyWith(fontSize: 12),
                          ),
                          SizedBox(height: SimSpace.ms),
                          Wrap(
                            spacing: SimSpace.lg,
                            runSpacing: SimSpace.ms,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                tr(
                                  task.loop
                                      ? 'sim.loop_enabled'
                                      : 'sim.single_pass',
                                ),
                                style: context.textTheme.bodySmall?.copyWith(
                                  color: context.colors.onSurfaceVariant,
                                ),
                              ),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 240,
                                ),
                                child: SimPhase(c.runtime(terminal.id).phase),
                              ),
                            ],
                          ),
                          SizedBox(height: SimSpace.ms),
                          Text(
                            tr('sim.playback_help'),
                            style: context.textTheme.bodySmall?.copyWith(
                              color: context.colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: SimSpace.md),
              Container(
                key: ValueKey('task-card-actions-${task.id}'),
                padding: EdgeInsets.only(top: SimSpace.xs),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(color: context.colors.outlineVariant),
                  ),
                ),
                child: Wrap(
                  spacing: SimSpace.md,
                  runSpacing: SimSpace.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    TaskControls(controller: c, task: task),
                    actions,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showRoutePreview(
    BuildContext context,
    DriveRoute route,
  ) => showShadDialog<void>(
    context: context,
    builder: (dialogContext) => ShadDialog(
      title: Text(
        tr('sim.route_preview_named', namedArgs: {'name': route.name}),
      ),
      description: Text(
        '${tr('sim.route_summary', namedArgs: {'points': '${route.points.length}', 'distance': route.distanceKm.toStringAsFixed(2)})} · WGS84',
      ),
      titlePinned: true,
      descriptionPinned: true,
      constraints: BoxConstraints(
        maxWidth: 900,
        maxHeight: MediaQuery.sizeOf(dialogContext).height * .9,
      ),
      child: RoutePreview(
        route: route,
        height: math.min(360, MediaQuery.sizeOf(dialogContext).height * .48),
      ),
    ),
  );

  Widget _taskMenu(BuildContext context, DriveTask task) {
    final c = widget.controller;
    final phase = c.taskRuntimes[task.id]?.phase ?? TaskPhase.stopped;
    final busy = phase == TaskPhase.running || phase == TaskPhase.paused;
    final controlSize =
        DesktopWindowService.isSupported ||
            MediaQuery.sizeOf(context).width >= 600
        ? 32.0
        : 44.0;
    return ShadMenubar(
      padding: EdgeInsets.zero,
      border: ShadBorder.none,
      items: [
        ShadMenubarItem(
          height: controlSize,
          size: ShadButtonSize.sm,
          variant: ShadButtonVariant.outline,
          buttonPadding: EdgeInsets.symmetric(horizontal: SimSpace.md),
          anchor: const ShadAnchorAuto(
            targetAnchor: Alignment.bottomRight,
            followerAnchor: Alignment.topRight,
            offset: Offset(0, 4),
          ),
          items: [
            ShadContextMenuItem(
              enabled: !busy,
              onPressed: () => showTaskEditor(context, c, task),
              child: Text(tr('sim.edit_task')),
            ),
            ShadContextMenuItem(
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
              child: Text(tr('sim.delete_task')),
            ),
          ],
          child: Text(tr('sim.actions')),
        ),
      ],
    );
  }
}
