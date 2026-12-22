import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/route_planning_provider.dart';
import '../providers/simulator_provider.dart';
import 'route_planning_map.dart';
import 'route_data_links.dart';
import 'sim_ui.dart';

class RoutePlanningPanel extends ConsumerStatefulWidget {
  const RoutePlanningPanel({
    super.key,
    required this.draft,
    required this.speed,
    required this.onSpeedChanged,
    this.enabled = true,
  });
  final RoutePlanningController draft;
  final TextEditingController speed;
  final VoidCallback onSpeedChanged;
  final bool enabled;

  @override
  ConsumerState<RoutePlanningPanel> createState() => _RoutePlanningPanelState();
}

class _RoutePlanningPanelState extends ConsumerState<RoutePlanningPanel> {
  final _coordinate = TextEditingController();
  final _pointsPopover = ShadPopoverController();
  int? _selected;
  String? _coordinateError;

  @override
  void dispose() {
    _pointsPopover.dispose();
    _coordinate.dispose();
    super.dispose();
  }

  void _select(int index) => setState(() {
    _selected = index;
    final point = widget.draft.waypoints[index];
    _coordinate.text =
        '${point.latitude.toStringAsFixed(6)}, ${point.longitude.toStringAsFixed(6)}';
    _coordinateError = null;
  });

  void _pick(RouteWaypoint point) {
    final index = _selected;
    if (index != null && index < widget.draft.waypoints.length) {
      widget.draft.update(index, point);
    } else {
      widget.draft.add(point);
    }
    setState(() {
      _selected = null;
      _coordinate.clear();
      _coordinateError = null;
    });
  }

  void _enter() {
    final values = _coordinate.text
        .split(',')
        .map((s) => double.tryParse(s.trim()))
        .toList();
    if (values.length != 2 ||
        values.any((v) => v == null) ||
        !RouteWaypoint(values[0]!, values[1]!).isValid) {
      setState(() => _coordinateError = 'invalid_coordinates');
      return;
    }
    _pick(RouteWaypoint(values[0]!, values[1]!));
  }

  Widget _waypointControls(BuildContext context) {
    final draft = widget.draft;
    final points = draft.waypoints;
    return Column(
      key: const ValueKey('route-planning-controls'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SimField(
          key: const ValueKey('route-waypoint-coordinate'),
          label: tr('sim.routing.coordinate'),
          controller: _coordinate,
          enabled: widget.enabled,
          onChanged: (_) => setState(() => _coordinateError = null),
        ),
        if (_coordinateError != null)
          Text(
            tr('sim.errors.$_coordinateError'),
            style: context.textTheme.bodySmall?.copyWith(
              color: context.colors.error,
            ),
          ),
        SizedBox(height: SimSpace.ms),
        Wrap(
          spacing: SimSpace.ms,
          runSpacing: SimSpace.ms,
          children: [
            ShadButton.outline(
              key: const ValueKey('route-add-waypoint'),
              size: ShadButtonSize.sm,
              enabled:
                  widget.enabled &&
                  (_selected != null || points.length < draft.maxWaypoints),
              onPressed: _enter,
              child: Text(
                tr(
                  _selected == null
                      ? 'sim.routing.add_coordinate'
                      : 'sim.routing.replace_coordinate',
                ),
              ),
            ),
            if (_selected != null)
              ShadButton.ghost(
                size: ShadButtonSize.sm,
                onPressed: () => setState(() {
                  _selected = null;
                  _coordinate.clear();
                }),
                child: Text(tr('sim.routing.continue_adding')),
              ),
            if (points.isNotEmpty)
              ShadButton.ghost(
                size: ShadButtonSize.sm,
                enabled: widget.enabled,
                onPressed: () {
                  draft.replace([]);
                  setState(() {
                    _selected = null;
                    _coordinate.clear();
                  });
                },
                child: Text(tr('sim.routing.clear_points')),
              ),
          ],
        ),
        if (points.isNotEmpty) ...[
          SizedBox(height: SimSpace.md),
          for (var i = 0; i < points.length; i++)
            Row(
              children: [
                Expanded(
                  child: ShadButton.ghost(
                    key: ValueKey('route-waypoint-$i'),
                    height: 0,
                    expands: true,
                    mainAxisAlignment: MainAxisAlignment.start,
                    backgroundColor: _selected == i
                        ? context.colors.surfaceContainerHigh
                        : null,
                    enabled: widget.enabled,
                    onPressed: () => _select(i),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tr(
                            i == 0
                                ? (draft.closed && points.length >= 2
                                      ? 'sim.routing.loop_origin'
                                      : 'sim.routing.origin')
                                : i == points.length - 1 && !draft.closed
                                ? 'sim.routing.destination'
                                : 'sim.routing.stop',
                            namedArgs: {'number': '${i + 1}'},
                          ),
                        ),
                        Text(
                          '${points[i].latitude.toStringAsFixed(6)}, ${points[i].longitude.toStringAsFixed(6)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                SimIconButton(
                  tooltip: tr('sim.routing.move_up'),
                  icon: const Icon(Icons.arrow_upward, size: 16),
                  onPressed: !widget.enabled || i == 0
                      ? null
                      : () {
                          draft.move(i, -1);
                          setState(() => _selected = null);
                        },
                ),
                SimIconButton(
                  tooltip: tr('sim.routing.move_down'),
                  icon: const Icon(Icons.arrow_downward, size: 16),
                  onPressed: !widget.enabled || i == points.length - 1
                      ? null
                      : () {
                          draft.move(i, 1);
                          setState(() => _selected = null);
                        },
                ),
                SimIconButton(
                  tooltip: tr('sim.routing.remove_point'),
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: !widget.enabled
                      ? null
                      : () {
                          draft.remove(i);
                          setState(() => _selected = null);
                        },
                ),
              ],
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(
      simulatorProvider.select((c) => c.workspace.routing),
    );
    final draft = widget.draft;
    final points = draft.waypoints;
    final result = switch (draft.state) {
      RequestSuccess(:final data) => data,
      _ => null,
    };
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = MediaQuery.sizeOf(context);
        final mobile = viewport.width < 600;
        final targetHeight = mobile ? 360.0 : 440.0;
        final buttonMinHeight = mobile
            ? SimStyle.touchHeight
            : SimStyle.controlHeight;
        final speedWidth = mobile
            ? 88 * MediaQuery.textScalerOf(context).scale(1)
            : 88.0;
        final double mapHeight = math.min(
          targetHeight,
          math.max(320, viewport.height * .6),
        );
        final double toolbarWidth = math.min(
          560,
          math.max(1, constraints.maxWidth - SimSpace.ms * 2),
        );
        final double toolbarContentWidth = math.max(
          1,
          toolbarWidth - SimSpace.ms * 2,
        );
        final double popoverWidth = math.min(360, constraints.maxWidth);
        final double popoverHeight = mapHeight * .65;
        final double buttonTextWidth = math.max(
          1,
          toolbarContentWidth - SimSpace.ms * 2,
        );
        final toolbar = SizedBox(
          key: const ValueKey('route-planning-toolbar'),
          width: toolbarWidth,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: context.colors.surfaceContainerLow,
              borderRadius: AppBorders.input,
              border: Border.all(color: context.colors.outlineVariant),
            ),
            child: Padding(
              padding: EdgeInsets.all(SimSpace.ms),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    spacing: SimSpace.ms,
                    runSpacing: SimSpace.ms,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children:
                        [
                              SizedBox(
                                width: speedWidth,
                                child: SimField(
                                  key: const ValueKey('route-planned-speed'),
                                  label: tr('sim.routing.speed'),
                                  controller: widget.speed,
                                  enabled: widget.enabled,
                                  compact: true,
                                  suffix: Text(
                                    'km/h',
                                    style: context.textTheme.labelSmall,
                                  ),
                                  keyboardType: TextInputType.number,
                                  validator: (text) {
                                    final value = double.tryParse(text ?? '');
                                    return value == null ||
                                            !value.isFinite ||
                                            value < 1 ||
                                            value > 200
                                        ? tr('sim.errors.route_csv_invalid')
                                        : null;
                                  },
                                  onChanged: (_) => widget.onSpeedChanged(),
                                ),
                              ),
                              ShadPopover(
                                controller: _pointsPopover,
                                padding: EdgeInsets.all(SimSpace.md),
                                anchor: ShadAnchorAuto(
                                  offset: Offset(0, SimSpace.sm),
                                  fallback: ShadAnchorAuto(
                                    targetAnchor: Alignment.topCenter,
                                    followerAnchor: Alignment.topCenter,
                                    offset: Offset(0, -SimSpace.sm),
                                  ),
                                ),
                                popover: (popoverContext) => SizedBox(
                                  width: math.max(
                                    1,
                                    popoverWidth - SimSpace.md * 2,
                                  ),
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxHeight: math.max(
                                        1,
                                        popoverHeight - SimSpace.md * 2,
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                tr(
                                                  'sim.routing.points_count',
                                                  namedArgs: {
                                                    'count': '${points.length}',
                                                  },
                                                ),
                                                textAlign: TextAlign.start,
                                                style: popoverContext
                                                    .textTheme
                                                    .titleSmall,
                                              ),
                                            ),
                                            SizedBox(width: SimSpace.ms),
                                            ShadIconButton.ghost(
                                              key: const ValueKey(
                                                'route-points-close',
                                              ),
                                              width: buttonMinHeight,
                                              height: buttonMinHeight,
                                              padding: EdgeInsets.zero,
                                              icon: Icon(
                                                Icons.close,
                                                size: 18,
                                                semanticLabel: tr('sim.close'),
                                              ),
                                              onPressed: _pointsPopover.hide,
                                            ),
                                          ],
                                        ),
                                        SizedBox(height: SimSpace.ms),
                                        Flexible(
                                          child: SingleChildScrollView(
                                            key: const ValueKey(
                                              'route-waypoints-scroll',
                                            ),
                                            child: _waypointControls(
                                              popoverContext,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                child: ShadButton.outline(
                                  key: const ValueKey('route-points-toggle'),
                                  height: 0,
                                  padding: EdgeInsets.symmetric(
                                    horizontal: SimSpace.ms,
                                    vertical: SimSpace.sm,
                                  ),
                                  enabled: widget.enabled,
                                  onPressed: _pointsPopover.toggle,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: buttonTextWidth,
                                    ),
                                    child: Text(
                                      tr(
                                        'sim.routing.points_count',
                                        namedArgs: {
                                          'count': '${points.length}',
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              ShadTooltip(
                                builder: (_) => Text(
                                  tr(
                                    !draft.closed && !draft.canCloseLoop
                                        ? 'sim.routing.closed_loop_limit'
                                        : 'sim.routing.closed_loop_hint',
                                  ),
                                ),
                                child: ShadButton.outline(
                                  key: const ValueKey('toggle-closed-loop'),
                                  height: 0,
                                  padding: EdgeInsets.symmetric(
                                    horizontal: SimSpace.ms,
                                    vertical: SimSpace.sm,
                                  ),
                                  backgroundColor: draft.closed
                                      ? context.colors.primary.withValues(
                                          alpha: .16,
                                        )
                                      : null,
                                  foregroundColor: draft.closed
                                      ? context.colors.primary
                                      : null,
                                  decoration: draft.closed
                                      ? ShadDecoration(
                                          disableSecondaryBorder: true,
                                          border: ShadBorder.all(
                                            color: context.colors.primary,
                                            width: 1,
                                            radius: SimStyle.controlRadius,
                                            padding: EdgeInsets.zero,
                                          ),
                                        )
                                      : null,
                                  enabled:
                                      widget.enabled &&
                                      (draft.closed || draft.canCloseLoop),
                                  onPressed: () =>
                                      draft.setClosed(!draft.closed),
                                  leading: const Icon(Icons.loop, size: 14),
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: buttonTextWidth,
                                    ),
                                    child: Text(
                                      tr(
                                        draft.closed
                                            ? 'sim.routing.closed_loop_on'
                                            : 'sim.routing.closed_loop',
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              ShadButton(
                                key: const ValueKey('plan-route'),
                                height: 0,
                                padding: EdgeInsets.symmetric(
                                  horizontal: SimSpace.ms,
                                  vertical: SimSpace.sm,
                                ),
                                enabled:
                                    widget.enabled &&
                                    !draft.state.isLoading &&
                                    points.length >= 2 &&
                                    settings.planningValidationKey == null,
                                onPressed: () => draft.plan(settings),
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: buttonTextWidth,
                                  ),
                                  child: Text(
                                    tr(
                                      draft.state.isLoading
                                          ? 'sim.routing.loading'
                                          : 'sim.routing.plan',
                                    ),
                                  ),
                                ),
                              ),
                              if (draft.state.isLoading)
                                ShadButton.outline(
                                  height: 0,
                                  padding: EdgeInsets.symmetric(
                                    horizontal: SimSpace.ms,
                                    vertical: SimSpace.sm,
                                  ),
                                  onPressed: draft.invalidate,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: buttonTextWidth,
                                    ),
                                    child: Text(tr('sim.routing.cancel')),
                                  ),
                                ),
                              if (_selected != null)
                                ShadIconButton.ghost(
                                  icon: Icon(
                                    Icons.add_location_alt_outlined,
                                    size: 18,
                                    semanticLabel: tr(
                                      'sim.routing.continue_adding',
                                    ),
                                  ),
                                  onPressed: widget.enabled
                                      ? () => setState(() {
                                          _selected = null;
                                          _coordinate.clear();
                                        })
                                      : null,
                                ),
                            ]
                            .map(
                              (child) => ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight: buttonMinHeight,
                                ),
                                child: child,
                              ),
                            )
                            .toList(),
                  ),
                ],
              ),
            ),
          ),
        );
        return Column(
          key: const ValueKey('route-planning-stacked'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            RoutePlanningMap(
              key: const ValueKey('route-planning-map-pane'),
              waypoints: points,
              selected: _selected,
              geometry: result?.points ?? const [],
              closed: draft.closed,
              enabled: widget.enabled,
              toolbar: toolbar,
              height: mapHeight,
              // At capacity, only adding is blocked; selected markers remain
              // replaceable without opening the point-management popover.
              canPick:
                  _selected != null || points.length < draft.maxWaypoints,
              onSelected: _select,
              onPicked: _pick,
            ),
            SizedBox(height: SimSpace.ms),
            Text(
              tr(
                'sim.routing.selected_provider',
                namedArgs: {
                  'provider': tr(
                    'sim.routing.provider.${settings.provider.name}',
                  ),
                },
              ),
              style: context.textTheme.labelMedium,
            ),
            SizedBox(height: SimSpace.sm),
            Text(
              tr('sim.routing.request_hint'),
              style: context.textTheme.bodySmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
            if (settings.usesPublicOsrm) ...[
              SizedBox(height: SimSpace.ms),
              Text(
                tr('sim.routing.demo_warning'),
                style: context.textTheme.bodySmall,
              ),
            ],
            if (settings.planningValidationKey case final key?) ...[
              SizedBox(height: SimSpace.ms),
              SimNotice(text: tr('sim.errors.$key'), error: true),
            ],
            if (draft.state case RequestFailure(:final failure)) ...[
              SizedBox(height: SimSpace.ms),
              SimNotice(text: tr('sim.errors.${failure.message}'), error: true),
            ],
            if (result != null) ...[
              SizedBox(height: SimSpace.ms),
              Text(
                tr(
                  'sim.routing.ready',
                  namedArgs: {'points': '${result.points.length}'},
                ),
                style: context.textTheme.bodySmall,
              ),
              Text(
                tr('sim.routing.attribution.${result.origin.provider.name}'),
                style: context.textTheme.bodySmall,
              ),
              if (result.origin.provider == RoutingProvider.osrm)
                const RouteDataLinks(),
            ],
          ],
        );
      },
    );
  }
}
