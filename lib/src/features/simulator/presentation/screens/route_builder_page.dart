import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../utils/platform_info.dart';
import '../providers/route_planning_provider.dart';
import '../providers/simulator_provider.dart';
import '../widgets/route_planning_map.dart';
import '../widgets/sim_ui.dart';

/// 全屏地图建线页：取代拥挤的弹窗，打开即按当前位置初始化高德底图，
/// 支持地图直画折线保存、一键按道路贴合（默认免 Key OSRM）以及 CSV 导入。
class RouteBuilderPage extends ConsumerStatefulWidget {
  const RouteBuilderPage({
    super.key,
    required this.controller,
    required this.onClose,
    this.route,
  });

  final SimulatorController controller;
  final VoidCallback onClose;
  final DriveRoute? route;

  @override
  ConsumerState<RouteBuilderPage> createState() => _RouteBuilderPageState();
}

class _RouteBuilderPageState extends ConsumerState<RouteBuilderPage> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _speed;
  late final TextEditingController _csv;
  late final String _id;
  late final RoutePlanningController _draft;
  int? _selected;
  bool _showCsv = false;
  bool _changingCsv = false;
  RoutePlanMetadata? _planning;
  RequestState<void> _save = const RequestInitial();

  @override
  void initState() {
    super.initState();
    final route = widget.route;
    _id = route?.id ?? widget.controller.newId();
    _name = TextEditingController(
      text:
          route?.name ??
          '${tr('sim.route')}-${widget.controller.routes.length + 1}',
    );
    _speed = TextEditingController(text: '${route?.points.first.speed ?? 60}');
    _csv = TextEditingController(
      text: route == null
          ? '# WGS84\nlatitude,longitude,speed\n'
          : RouteCsv.encode(route),
    );
    _planning = route?.planning;
    final rawWaypoints =
        route?.planning?.waypoints ??
        [
          if (route != null)
            for (final p in route.points.take(RoutePlanMetadata.maxWaypoints))
              RouteWaypoint(p.latitude, p.longitude),
        ];
    final shouldUnpack =
        route?.planning != null ||
        (route != null && route.points.length <= RoutePlanMetadata.maxWaypoints);
    final unpacked = shouldUnpack
        ? RoutePlanningController.unpack(rawWaypoints)
        : (waypoints: rawWaypoints, closed: false);
    _draft = RoutePlanningController(
      ref.read(routePlannerProvider),
      waypoints: unpacked.waypoints,
      closed: unpacked.closed,
    );
    if (route?.planning case final origin?) {
      _draft.state = RequestSuccess(
        PlannedRoute(
          origin: origin,
          points: [
            for (final p in route!.points)
              RouteWaypoint(p.latitude, p.longitude),
          ],
        ),
      );
    }
    _draft.addListener(_onDraftChanged);
  }

  @override
  void dispose() {
    _draft.removeListener(_onDraftChanged);
    _draft.dispose();
    _name.dispose();
    _speed.dispose();
    _csv.dispose();
    super.dispose();
  }

  void _onDraftChanged() {
    if (_changingCsv || !mounted) return;
    setState(() {
      if (_draft.state case RequestSuccess(:final data)) {
        _syncCsvFromPoints(data.points, planning: data.origin);
      } else if (_draft.waypoints.length >= 2) {
        _syncCsvFromPoints(_draft.effectiveWaypoints, planning: null);
      }
      _save = const RequestInitial();
    });
  }

  double get _validSpeed {
    final v = double.tryParse(_speed.text.trim());
    if (v == null || !v.isFinite || v < 1 || v > 200) return 60;
    return v;
  }

  void _syncCsvFromPoints(
    List<RouteWaypoint> points, {
    required RoutePlanMetadata? planning,
  }) {
    final speed = _validSpeed;
    final route = DriveRoute(
      id: _id,
      name: _name.text.trim().isEmpty ? 'Route' : _name.text.trim(),
      planning: planning,
      points: [
        for (final p in points)
          LocationFix(
            latitude: p.latitude,
            longitude: p.longitude,
            speed: speed,
          ),
      ],
    );
    _changingCsv = true;
    _csv.text = RouteCsv.encode(route);
    _changingCsv = false;
    _planning = planning;
  }

  void _onPick(RouteWaypoint point) {
    final idx = _selected;
    if (idx != null && idx < _draft.waypoints.length) {
      _draft.update(idx, point);
    } else {
      _draft.add(point);
    }
    setState(() => _selected = null);
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    if (!_showCsv && _draft.waypoints.length < 2) {
      setState(
        () => _save = RequestFailure(
          UnknownFailure(tr('sim.errors.routing_points')),
        ),
      );
      return;
    }
    setState(() => _save = const RequestLoading());
    try {
      if (!_showCsv) {
        final planned = switch (_draft.state) {
          RequestSuccess(:final data) => data,
          _ => null,
        };
        _syncCsvFromPoints(
          planned?.points ?? _draft.effectiveWaypoints,
          planning: planned?.origin,
        );
      }
      final parsed = RouteCsv.parse(
        _csv.text,
        id: _id,
        name: _name.text.trim(),
      );
      await widget.controller.saveRoute(
        DriveRoute(
          id: parsed.id,
          name: parsed.name,
          points: parsed.points,
          planning: _showCsv ? null : _planning,
        ),
      );
      if (mounted) {
        ShadToaster.of(context).show(
          ShadToast(description: Text(tr('sim.route_saved'))),
        );
        widget.onClose();
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _save = RequestFailure(
            UnknownFailure(simError(error), error: error),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final routingSettings = ref.watch(
      simulatorProvider.select((c) => c.workspace.routing),
    );
    final planned = switch (_draft.state) {
      RequestSuccess(:final data) => data,
      _ => null,
    };
    final points = _draft.waypoints;
    final canPlan =
        !_draft.state.isLoading &&
        points.length >= 2 &&
        routingSettings.planningValidationKey == null;

    if (_showCsv) {
      return Form(
        key: _form,
        child: SimPage(
          key: const ValueKey('route-builder-page'),
          title: tr(
            widget.route == null ? 'sim.create_route' : 'sim.edit_route',
          ),
          subtitle: tr('sim.route_format_help'),
          actions: [
            SimButton(
              key: const ValueKey('route-builder-back'),
              label: tr('sim.cancel'),
              icon: Icons.arrow_back,
              onPressed: widget.onClose,
            ),
            SimButton(
              label: tr('sim.routing.visual_tab'),
              icon: Icons.map_outlined,
              onPressed: () => setState(() => _showCsv = false),
            ),
            SimButton(
              key: const ValueKey('save-route'),
              label: tr(_save.isLoading ? 'sim.saving' : 'sim.save_route'),
              primary: true,
              icon: Icons.check,
              loading: _save.isLoading,
              onPressed: _save.isLoading ? null : _submit,
            ),
          ],
          children: [
            if (_save case RequestFailure(:final failure))
              SimNotice(text: failure.message, error: true),
            SimPanel(
              child: SimField(
                key: const ValueKey('route-name'),
                label: tr('sim.route_name'),
                controller: _name,
                validator: simRequired,
              ),
            ),
            SimPanel(
              title: tr('sim.route_csv'),
              child: _buildCsvEditor(context),
            ),
          ],
        ),
      );
    }

    final topInset = MediaQuery.paddingOf(context).top;
    return Form(
      key: _form,
      child: Padding(
        key: const ValueKey('route-builder-page'),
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
              final compact = box.maxWidth < 640;
              final backButton = SimIconButton(
                key: const ValueKey('route-builder-back'),
                tooltip: tr('sim.cancel'),
                icon: const Icon(Icons.arrow_back, size: 18),
                onPressed: widget.onClose,
              );
              final nameField = SimField(
                key: const ValueKey('route-name'),
                label: tr('sim.route_name'),
                compact: true,
                controller: _name,
                validator: simRequired,
              );
              final speedField = SimField(
                key: const ValueKey('route-planned-speed'),
                label: tr('sim.field.speed'),
                compact: true,
                controller: _speed,
                keyboardType: TextInputType.number,
                suffix: Text(
                  'km/h',
                  style: context.textTheme.labelSmall,
                ),
                validator: (text) {
                  final v = double.tryParse(text ?? '');
                  return v == null || !v.isFinite || v < 1 || v > 200
                      ? tr('sim.errors.route_csv_invalid')
                      : null;
                },
              );
              final planButton = SimButton(
                key: const ValueKey('plan-route'),
                label: tr(
                  _draft.state.isLoading
                      ? 'sim.routing.loading'
                      : 'sim.routing.plan',
                ),
                icon: Icons.alt_route,
                onPressed: canPlan ? () => _draft.plan(routingSettings) : null,
              );
              final closedLoopButton = ShadTooltip(
                builder: (_) => Text(
                  tr(
                    !_draft.closed && !_draft.canCloseLoop
                        ? 'sim.routing.closed_loop_limit'
                        : 'sim.routing.closed_loop_hint',
                  ),
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: PlatformInfo.isDesktop
                        ? SimStyle.controlHeight
                        : SimStyle.touchHeight,
                  ),
                  child: ShadButton.raw(
                    key: const ValueKey('toggle-closed-loop'),
                    variant: ShadButtonVariant.outline,
                    height: 0,
                    padding: EdgeInsets.symmetric(
                      horizontal: SimSpace.ms,
                      vertical: 6,
                    ),
                    textStyle: context.textTheme.labelLarge,
                    backgroundColor: _draft.closed
                        ? context.colors.primary.withValues(alpha: .16)
                        : null,
                    foregroundColor: _draft.closed
                        ? context.colors.primary
                        : null,
                    decoration: _draft.closed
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
                    enabled: _draft.closed || _draft.canCloseLoop,
                    onPressed: () => _draft.setClosed(!_draft.closed),
                    leading: const Icon(Icons.loop, size: 14),
                    child: Text(
                      tr(
                        _draft.closed
                            ? 'sim.routing.closed_loop_on'
                            : 'sim.routing.closed_loop',
                      ),
                    ),
                  ),
                ),
              );
              final clearButton = points.isEmpty
                  ? null
                  : SimButton(
                      label: tr('sim.routing.clear_points'),
                      icon: Icons.delete_sweep_outlined,
                      onPressed: () {
                        _draft.replace([]);
                        setState(() => _selected = null);
                      },
                    );
              final csvButton = SimButton(
                label: tr('sim.routing.csv_tab'),
                icon: Icons.code,
                onPressed: () => setState(() => _showCsv = true),
              );
              final saveButton = SimButton(
                key: const ValueKey('save-route'),
                label: tr(_save.isLoading ? 'sim.saving' : 'sim.save_route'),
                primary: true,
                icon: Icons.check,
                loading: _save.isLoading,
                onPressed: _save.isLoading ? null : _submit,
              );

              return Stack(
                children: [
                  // 底层：100% 铺满视口的高德交互地图，滚轮直接缩放无冲突
                  Positioned.fill(
                    child: RoutePlanningMap(
                      key: const ValueKey('route-planning-map-pane'),
                      waypoints: points,
                      selected: _selected,
                      geometry: planned?.points ?? const [],
                      closed: _draft.closed,
                      fullBleed: true,
                      canPick:
                          _selected != null ||
                          points.length < _draft.maxWaypoints,
                      onSelected: (i) =>
                          setState(() => _selected = _selected == i ? null : i),
                      onPicked: _onPick,
                    ),
                  ),
                  // 顶部悬浮圆角工具条卡片
                  Positioned(
                    top: SimSpace.ms,
                    left: SimSpace.ms,
                    right: SimSpace.ms,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: context.colors.surfaceContainerLow
                                .withValues(alpha: .94),
                            borderRadius: AppBorders.card,
                            border: Border.all(
                              color: context.colors.outlineVariant,
                            ),
                            boxShadow: AppShadows.card,
                          ),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: compact ? SimSpace.ms : SimSpace.md,
                              vertical: SimSpace.ms,
                            ),
                            child: compact
                                ? Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Row(
                                        children: [
                                          backButton,
                                          SizedBox(width: SimSpace.xs),
                                          Expanded(child: nameField),
                                          SizedBox(width: SimSpace.xs),
                                          SizedBox(
                                            width: 104,
                                            child: speedField,
                                          ),
                                        ],
                                      ),
                                      SizedBox(height: SimSpace.sm),
                                      SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        child: Row(
                                          children: [
                                            planButton,
                                            SizedBox(width: SimSpace.sm),
                                            closedLoopButton,
                                            if (clearButton != null) ...[
                                              SizedBox(width: SimSpace.sm),
                                              clearButton,
                                            ],
                                            SizedBox(width: SimSpace.sm),
                                            csvButton,
                                            SizedBox(width: SimSpace.sm),
                                            saveButton,
                                          ],
                                        ),
                                      ),
                                    ],
                                  )
                                : Wrap(
                                    spacing: SimSpace.sm,
                                    runSpacing: SimSpace.sm,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      backButton,
                                      SizedBox(width: 180, child: nameField),
                                      SizedBox(width: 108, child: speedField),
                                      planButton,
                                      closedLoopButton,
                                      ?clearButton,
                                      csvButton,
                                      saveButton,
                                    ],
                                  ),
                          ),
                        ),
                        if (_save case RequestFailure(:final failure)) ...[
                          SizedBox(height: SimSpace.xs),
                          SimNotice(text: failure.message, error: true),
                        ],
                        if (_draft.state case RequestFailure(
                          :final failure,
                        )) ...[
                          SizedBox(height: SimSpace.xs),
                          SimNotice(
                            text: tr('sim.errors.${failure.message}'),
                            error: true,
                          ),
                        ],
                      ],
                    ),
                  ),
                  // 左下悬浮提示芯片（键盘弹出或超矮横屏时隐藏，避免遮挡工具条）
                  if (box.maxHeight >= 220)
                    Positioned(
                      left: SimSpace.ms,
                      right: 64,
                      bottom: SimSpace.ms,
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: context.colors.surfaceContainerLow
                                .withValues(alpha: .92),
                            borderRadius: AppBorders.input,
                            border: Border.all(
                              color: context.colors.outlineVariant,
                            ),
                          ),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: SimSpace.ms,
                              vertical: SimSpace.xs,
                            ),
                            child: Text(
                              '${tr('sim.routing.points_count', namedArgs: {'count': '${points.length}'})}${_draft.closed ? ' · ${tr('sim.routing.closed_loop_on')}' : ''} · ${tr('sim.route_builder_hint')}',
                              maxLines: compact ? 2 : 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.textTheme.bodySmall?.copyWith(
                                color: context.colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildCsvEditor(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SimNotice(text: tr('sim.route_format_help')),
      SizedBox(height: SimSpace.md),
      Wrap(
        spacing: SimSpace.sm,
        runSpacing: SimSpace.sm,
        children: [
          SimButton(
            label: tr('sim.paste_csv'),
            icon: Icons.content_paste_outlined,
            onPressed: () => simRun(context, () async {
              final data = await Clipboard.getData(Clipboard.kTextPlain);
              if (mounted && data?.text != null) {
                setState(() => _csv.text = data!.text!);
              }
            }),
          ),
          SimButton(
            label: tr('sim.import_file'),
            icon: Icons.upload_file_outlined,
            onPressed: () => simRun(context, () async {
              final text = await simPickText(extensions: ['csv', 'txt']);
              if (mounted && text != null) setState(() => _csv.text = text);
            }),
          ),
          SimButton(
            label: tr('sim.example_polyline'),
            onPressed: () => setState(() => _csv.text = RouteCsv.example),
          ),
        ],
      ),
      SizedBox(height: SimSpace.md),
      SimField(
        key: const ValueKey('route-csv'),
        label: tr('sim.route_csv'),
        controller: _csv,
        maxLines: 14,
        minLines: 8,
        validator: simRequired,
      ),
    ],
  );
}
