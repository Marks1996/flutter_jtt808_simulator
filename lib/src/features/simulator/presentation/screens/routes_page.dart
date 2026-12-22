import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../providers/simulator_provider.dart';
import '../widgets/route_preview.dart';
import '../widgets/sim_ui.dart';
import 'route_builder_page.dart';

class RoutesPage extends StatefulWidget {
  const RoutesPage({
    super.key,
    required this.controller,
    this.onStartTrip,
  });
  final SimulatorController controller;
  final ValueChanged<String>? onStartTrip;

  @override
  State<RoutesPage> createState() => _RoutesPageState();
}

class _RoutesPageState extends State<RoutesPage> {
  final _search = TextEditingController();
  bool _building = false;
  DriveRoute? _editingRoute;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _openBuilder([DriveRoute? route]) {
    setState(() {
      _building = true;
      _editingRoute = route;
    });
  }

  void _closeBuilder() {
    setState(() {
      _building = false;
      _editingRoute = null;
    });
  }

  List<DriveRoute> _matchingRoutes() {
    final query = _search.text.trim().toLowerCase();
    return widget.controller.routes
        .where((route) => route.name.toLowerCase().contains(query))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_building) {
      return RouteBuilderPage(
        controller: widget.controller,
        route: _editingRoute,
        onClose: _closeBuilder,
      );
    }
    final routes = _matchingRoutes();
    return SimPage(
      title: tr('sim.routes'),
      subtitle: tr('sim.routes_subtitle'),
      actions: [
        SimButton(
          key: const ValueKey('create-route'),
          label: tr('sim.create_route'),
          primary: true,
          icon: Icons.add,
          onPressed: () => _openBuilder(),
        ),
      ],
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: SimField(
              key: const ValueKey('route-search'),
              label: tr('sim.search_routes'),
              hint: tr('sim.search_routes_hint'),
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
        _routes(context, routes),
      ],
    );
  }

  Widget _routes(BuildContext context, List<DriveRoute> routes) {
    final c = widget.controller;
    final title = tr(
      'sim.routes_count',
      namedArgs: {'count': '${c.routes.length}'},
    );
    if (c.routes.isEmpty || routes.isEmpty) {
      return SimPanel(
        title: title,
        child: c.routes.isEmpty
            ? SimEmpty(
                title: tr('sim.no_routes'),
                message: tr('sim.no_routes_hint'),
                action: Wrap(
                  spacing: SimSpace.sm,
                  runSpacing: SimSpace.sm,
                  alignment: WrapAlignment.center,
                  children: [
                    SimButton(
                      key: const ValueKey('routes-empty-create'),
                      label: tr('sim.create_route'),
                      primary: true,
                      icon: Icons.add_location_alt_outlined,
                      onPressed: () => _openBuilder(),
                    ),
                    SimButton(
                      key: const ValueKey('routes-empty-sample'),
                      label: tr('sim.add_sample_route'),
                      icon: Icons.bolt_outlined,
                      onPressed: () => simRun(
                        context,
                        () => c.saveRoute(
                          RouteCsv.parse(
                            RouteCsv.example,
                            id: c.newId(),
                            name: tr('sim.sample_route_name'),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : SimEmpty(
                title: tr('sim.no_matching_routes'),
                message: tr('sim.search_routes_hint'),
                action: SimButton(
                  label: tr('sim.clear_search'),
                  onPressed: () => setState(_search.clear),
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
            if (_search.text.trim().isNotEmpty)
              Text(
                tr(
                  'sim.filtered_count',
                  namedArgs: {
                    'count': '${routes.length}',
                    'total': '${c.routes.length}',
                  },
                ),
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
                        .clamp(1, routes.length);
                final cardWidth = columns == 1
                    ? constraints.maxWidth
                    : math.min(
                        cardMaxWidth,
                        (constraints.maxWidth - spacing * (columns - 1)) /
                            columns,
                      );
                return Wrap(
                  key: const ValueKey('routes-wrap'),
                  spacing: spacing,
                  runSpacing: SimSpace.md,
                  children: [
                    for (final route in routes)
                      SizedBox(
                        width: cardWidth,
                        child: _routeCard(context, route),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _routeCard(BuildContext context, DriveRoute route) {
    final busy = _routeBusy(route.id);
    final taskCount = widget.controller.tasks
        .where((task) => task.routeId == route.id)
        .length;
    final summary = tr(
      'sim.route_summary',
      namedArgs: {
        'points': '${route.points.length}',
        'distance': route.distanceKm.toStringAsFixed(2),
      },
    );
    return ShadCard(
      key: ValueKey('route-card-${route.id}'),
      backgroundColor: context.colors.surfaceContainerLow,
      border: ShadBorder.all(color: context.colors.outlineVariant),
      radius: AppBorders.card,
      padding: EdgeInsets.zero,
      shadows: const [],
      columnCrossAxisAlignment: CrossAxisAlignment.stretch,
      child: Padding(
        padding: EdgeInsets.all(SimSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, constraints) => Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: constraints.maxWidth < 400 ? 92 : 132,
                    child: ShadButton.ghost(
                      key: ValueKey('route-card-select-${route.id}'),
                      height: 0,
                      expands: true,
                      padding: EdgeInsets.zero,
                      onPressed: () => _showPreview(context, route),
                      child: RoutePreview(
                        key: ValueKey('route-thumbnail-${route.id}'),
                        route: route,
                        thumbnail: true,
                        height: 112,
                      ),
                    ),
                  ),
                  SizedBox(width: SimSpace.md),
                  Expanded(
                    child: Column(
                      key: ValueKey('route-card-info-${route.id}'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          route.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: SimSpace.xs),
                        Text(
                          '$summary · ${tr('sim.route_task_count', namedArgs: {'count': '$taskCount'})}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: simNumberStyle(context)?.copyWith(
                            fontSize: 12,
                            color: context.colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: SimSpace.md),
            Container(
              key: ValueKey('route-card-actions-${route.id}'),
              padding: EdgeInsets.only(top: SimSpace.xs),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: context.colors.outlineVariant),
                ),
              ),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: SimSpace.sm,
                runSpacing: SimSpace.xs,
                children: [
                  if (widget.onStartTrip != null)
                    ShadButton(
                      key: ValueKey('route-start-trip-${route.id}'),
                      size: ShadButtonSize.sm,
                      onPressed: () => widget.onStartTrip!(route.id),
                      child: Text(tr('sim.start_trip')),
                    ),
                  ShadButton.outline(
                    size: ShadButtonSize.sm,
                    onPressed: busy ? null : () => _openBuilder(route),
                    child: Text(tr('sim.edit_route')),
                  ),
                  ShadTooltip(
                    builder: (_) => Text(
                      tr(
                        busy
                            ? 'sim.errors.route_in_use'
                            : 'sim.delete_route',
                      ),
                    ),
                    child: ShadButton.destructive(
                      size: ShadButtonSize.sm,
                      onPressed: busy
                          ? null
                          : () => _deleteRoute(context, route),
                      child: Text(tr('sim.delete_route')),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showPreview(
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
      crossAxisAlignment: CrossAxisAlignment.stretch,
      actions: [
        ShadButton.outline(
          leading: const Icon(Icons.copy_outlined, size: 16),
          onPressed: () => simCopy(dialogContext, RouteCsv.encode(route)),
          child: Text(tr('sim.copy_csv')),
        ),
      ],
      child: RoutePreview(
        route: route,
        height: math.min(360, MediaQuery.sizeOf(dialogContext).height * .48),
      ),
    ),
  );

  bool _routeBusy(String routeId) => widget.controller.tasks.any(
    (task) =>
        task.routeId == routeId &&
        [
          TaskPhase.running,
          TaskPhase.paused,
        ].contains(widget.controller.taskRuntimes[task.id]?.phase),
  );

  Future<void> _deleteRoute(BuildContext context, DriveRoute route) async {
    if (await simConfirm(
          context,
          title: tr('sim.delete_route'),
          body: tr('sim.delete_named', namedArgs: {'name': route.name}),
          destructive: true,
        ) &&
        context.mounted) {
      await simRun(context, () => widget.controller.deleteRoute(route.id));
    }
  }
}
