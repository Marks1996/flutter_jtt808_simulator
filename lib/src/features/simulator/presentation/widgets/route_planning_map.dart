import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:url_launcher/url_launcher.dart';

import '../../data/maps/basemap_source.dart';
import '../../data/maps/map_coordinates.dart';
import '../providers/route_planning_provider.dart';
import '../providers/simulator_provider.dart';
import 'basemap_tile_layer.dart';
import 'sim_ui.dart';

class RoutePlanningMap extends ConsumerStatefulWidget {
  const RoutePlanningMap({
    super.key,
    required this.waypoints,
    required this.onPicked,
    required this.onSelected,
    this.selected,
    this.geometry = const [],
    this.closed = false,
    this.enabled = true,
    this.canPick = true,
    this.height,
    this.toolbar,
    this.fullBleed = false,
  });
  final List<RouteWaypoint> waypoints, geometry;
  final ValueChanged<RouteWaypoint> onPicked;
  final ValueChanged<int> onSelected;
  final int? selected;
  final bool closed, enabled, canPick, fullBleed;
  final double? height;
  final Widget? toolbar;

  @override
  ConsumerState<RoutePlanningMap> createState() => _RoutePlanningMapState();
}

class _RoutePlanningMapState extends ConsumerState<RoutePlanningMap> {
  final _mapController = MapController();
  int _attempt = 0;
  bool _failed = false;
  bool _mapReady = false;
  bool _locating = false;
  LatLng? _userWgs84;

  @override
  void initState() {
    super.initState();
    ref.listenManual(simulatorProvider.select((c) => c.workspace.basemap), (
      _,
      _,
    ) {
      setState(() {
        _attempt++;
        _failed = false;
        _mapReady = false;
      });
    });
    // 新建路线（尚无途径点）时自动获取用户当前位置初始化地图中心。
    if (widget.waypoints.isEmpty) {
      _locateUser(initial: true);
    }
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  Future<void> _locateUser({bool initial = false}) async {
    if (_locating) return;
    setState(() => _locating = true);
    final pos = await ref.read(currentLocationProvider)();
    if (!mounted) return;
    setState(() {
      _locating = false;
      if (pos != null) _userWgs84 = pos;
    });
    if (pos == null) {
      if (!initial) {
        ShadToaster.of(context).show(
          ShadToast(description: Text(tr('sim.routing.locate_failed'))),
        );
      }
      return;
    }
    // 初始自动定位时，若用户在定位返回前已手动点了途径点则不抢夺视角。
    if (initial && widget.waypoints.isNotEmpty) return;
    _moveToUserLocation();
  }

  void _moveToUserLocation() {
    final pos = _userWgs84;
    if (pos == null || !_mapReady) return;
    final saved = ref.read(simulatorProvider).workspace.basemap;
    final online = saved.enabled && saved.configurationKey == null && !_failed;
    final settings = online ? saved : const BasemapSettings(enabled: false);
    final projected = basemapCoordinates(pos, settings);
    _mapController.move(projected, 14);
  }

  void _fallback(int attempt) {
    if (!mounted || _failed || attempt != _attempt) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_failed && attempt == _attempt) {
        setState(() => _failed = true);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(
      simulatorProvider.select((c) => c.workspace.basemap),
    );
    final online = saved.enabled && saved.configurationKey == null && !_failed;
    final source = BasemapSource(
      online ? saved : const BasemapSettings(enabled: false),
    );
    LatLng project(RouteWaypoint point) => basemapCoordinates(
      LatLng(point.latitude, point.longitude),
      source.settings,
    );
    final points = widget.waypoints.map(project).toList();
    final userMarker = _userWgs84 == null
        ? null
        : basemapCoordinates(_userWgs84!, source.settings);
    final polylinePoints = widget.geometry.isNotEmpty
        ? widget.geometry.map(project).toList()
        : points.length >= 2
        ? (widget.closed ? [...points, points.first] : points)
        : const <LatLng>[];
    final attempt = _attempt;
    final fitPadding = widget.toolbar == null
        ? EdgeInsets.all(SimSpace.xl * 3)
        : EdgeInsets.fromLTRB(
            SimSpace.xl * 2,
            MediaQuery.sizeOf(context).width < 600
                ? SimSpace.xl * 8
                : SimSpace.xl * 5,
            SimSpace.xl * 2,
            SimSpace.xl * 2,
          );
    final mapWidget = FlutterMap(
      key: ValueKey(('route-planning-map', source.settings, attempt)),
      mapController: _mapController,
      options: MapOptions(
        crs: source.crs,
        backgroundColor: context.colors.surfaceContainerLow,
        minZoom: 3,
        maxZoom: source.maxZoom,
        initialCenter:
            points.firstOrNull ??
            userMarker ??
            const LatLng(39.9042, 116.4074),
        initialZoom: userMarker != null && points.isEmpty ? 14 : 12,
        initialCameraFit: points.toSet().length < 2
            ? null
            : CameraFit.bounds(
                bounds: LatLngBounds.fromPoints(points),
                padding: fitPadding,
                maxZoom: 15,
              ),
        onMapReady: () {
          _mapReady = true;
          if (widget.waypoints.isEmpty && _userWgs84 != null) {
            _moveToUserLocation();
          }
        },
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
        onTap: widget.enabled && widget.canPick
            ? (_, point) {
                final wgs = basemapToWgs84(point, source.settings);
                widget.onPicked(RouteWaypoint(wgs.latitude, wgs.longitude));
              }
            : null,
      ),
      children: [
        if (online)
          BasemapTileLayer(source: source, onError: () => _fallback(attempt)),
        if (polylinePoints.isNotEmpty)
          PolylineLayer(
            polylines: [
              Polyline(
                points: polylinePoints,
                color: context.colors.primary,
                strokeWidth: 3,
              ),
            ],
          ),
        if (userMarker != null)
          MarkerLayer(
            markers: [
              Marker(
                point: userMarker,
                width: 18,
                height: 18,
                child: Container(
                  key: const ValueKey('user-location-marker'),
                  decoration: BoxDecoration(
                    color: context.colors.primary,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: context.colors.surface,
                      width: 2.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
        MarkerLayer(
          markers: [
            for (var i = 0; i < points.length; i++)
              if (i != widget.selected) _waypointMarker(context, i, points[i]),
            if (widget.selected case final i? when i >= 0 && i < points.length)
              _waypointMarker(context, i, points[i]),
          ],
        ),
        if (widget.toolbar case final toolbar?)
          Align(
            alignment: Alignment.topLeft,
            child: Padding(padding: EdgeInsets.all(SimSpace.ms), child: toolbar),
          ),
        Align(
          alignment: widget.fullBleed || widget.toolbar != null
              ? Alignment.bottomRight
              : Alignment.topRight,
          child: Padding(
            padding: EdgeInsets.all(SimSpace.ms),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ShadIconButton.outline(
                  key: const ValueKey('route-locate-me'),
                  backgroundColor: context.colors.surfaceContainerLow,
                  icon: Icon(
                    Icons.my_location,
                    size: 18,
                    semanticLabel: tr('sim.routing.locate_me'),
                  ),
                  onPressed: _locating
                      ? null
                      : () => _locateUser(initial: false),
                ),
                SizedBox(height: SimSpace.xs),
                ShadIconButton.outline(
                  backgroundColor: context.colors.surfaceContainerLow,
                  icon: Icon(
                    Icons.fit_screen,
                    size: 18,
                    semanticLabel: tr('sim.routing.fit_points'),
                  ),
                  onPressed: points.isEmpty
                      ? null
                      : () {
                          if (points.toSet().length < 2) {
                            _mapController.move(points.first, 14);
                          } else {
                            _mapController.fitCamera(
                              CameraFit.bounds(
                                bounds: LatLngBounds.fromPoints(points),
                                padding: fitPadding,
                                maxZoom: 16,
                              ),
                            );
                          }
                        },
                ),
              ],
            ),
          ),
        ),
      ],
    );

    if (widget.fullBleed) {
      return ClipRRect(
        borderRadius: AppBorders.card,
        child: SizedBox.expand(child: mapWidget),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (saved.enabled && saved.configurationKey != null) ...[
          SimNotice(
            key: const ValueKey('planning-basemap-setup-required'),
            text: tr('sim.errors.${saved.configurationKey}'),
          ),
          SizedBox(height: SimSpace.ms),
        ],
        ClipRRect(
          borderRadius: AppBorders.input,
          child: SizedBox(
            height:
                widget.height ??
                (MediaQuery.sizeOf(context).width < 600 ? 280 : 340),
            child: mapWidget,
          ),
        ),
        SizedBox(height: SimSpace.sm),
        if (online)
          if (source.attributionUrl case final url?)
            Align(
              alignment: Alignment.centerLeft,
              child: ShadButton.link(
                expands: true,
                mainAxisAlignment: MainAxisAlignment.start,
                height: 0,
                padding: EdgeInsets.zero,
                onPressed: () => simRun(context, () async {
                  if (!await launchUrl(
                    url,
                    mode: LaunchMode.externalApplication,
                  )) {
                    throw StateError('Unable to open attribution');
                  }
                }),
                child: Text(
                  tr(source.attributionKey!),
                  style: context.textTheme.bodySmall,
                ),
              ),
            )
          else
            Text(saved.customAttribution, style: context.textTheme.bodySmall)
        else
          Text(tr('sim.routing.no_tiles'), style: context.textTheme.bodySmall),
        if (_failed)
          Align(
            alignment: Alignment.centerLeft,
            child: ShadButton.outline(
              size: ShadButtonSize.sm,
              onPressed: () => setState(() {
                _attempt++;
                _failed = false;
              }),
              child: Text(tr('sim.retry_basemap')),
            ),
          ),
      ],
    );
  }

  Marker _waypointMarker(BuildContext context, int i, LatLng point) {
    final selected = widget.selected == i;
    return Marker(
      point: point,
      width: _WaypointPin.width,
      height: _WaypointPin.height,
      alignment: Alignment.topCenter,
      child: ShadButton.ghost(
        key: ValueKey('waypoint-marker-$i'),
        width: _WaypointPin.width,
        height: _WaypointPin.height,
        padding: EdgeInsets.zero,
        backgroundColor: Colors.transparent,
        hoverBackgroundColor: Colors.transparent,
        pressedBackgroundColor: Colors.transparent,
        shadows: const [],
        decoration: ShadDecoration(
          disableSecondaryBorder: true,
          border: ShadBorder.all(
            width: 0,
            color: Colors.transparent,
            padding: EdgeInsets.zero,
          ),
          focusedBorder: ShadBorder.all(
            color: context.colors.primary,
            width: 1.5,
            radius: const BorderRadius.all(Radius.circular(17)),
            padding: EdgeInsets.zero,
          ),
        ),
        enabled: widget.enabled,
        onPressed: () => widget.onSelected(i),
        child: _WaypointPin(
          number: i + 1,
          selected: selected,
          // Keep unselected pins crisp white even in dark mode so they stay
          // legible against bright map tiles and match the polyline accent.
          fillColor: selected ? context.colors.primary : Colors.white,
          strokeColor: selected ? Colors.white : context.colors.primary,
          foregroundColor: selected
              ? context.colors.onPrimary
              : context.colors.primary,
          semanticsLabel: tr(
            widget.closed && widget.waypoints.length >= 2 && i == 0
                ? 'sim.routing.loop_origin'
                : 'sim.routing.point_number',
            namedArgs: {'number': '${i + 1}'},
          ),
        ),
      ),
    );
  }
}

class _WaypointPin extends StatelessWidget {
  const _WaypointPin({
    required this.number,
    required this.selected,
    required this.fillColor,
    required this.strokeColor,
    required this.foregroundColor,
    required this.semanticsLabel,
  });

  static const double width = 34;
  static const double height = 40;
  static const double _headRadius = 13;
  static const double _headCenterY = 15;

  final int number;
  final bool selected;
  final Color fillColor;
  final Color strokeColor;
  final Color foregroundColor;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final pin = SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _WaypointPinPainter(
          fillColor: fillColor,
          strokeColor: strokeColor,
          shadowAlpha: selected ? .36 : .28,
          shadowBlur: selected ? 3.5 : 2.5,
          headRadius: _headRadius,
          headCenterY: _headCenterY,
        ),
        child: Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: _headCenterY - _headRadius,
              height: _headRadius * 2,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '$number',
                      semanticsLabel: semanticsLabel,
                      style: TextStyle(
                        color: foregroundColor,
                        fontSize: number >= 10 ? 11 : 13,
                        fontWeight: FontWeight.w600,
                        height: 1,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return selected
        ? Transform.scale(
            scale: 1.08,
            alignment: Alignment.bottomCenter,
            child: pin,
          )
        : pin;
  }
}

class _WaypointPinPainter extends CustomPainter {
  const _WaypointPinPainter({
    required this.fillColor,
    required this.strokeColor,
    required this.shadowAlpha,
    required this.shadowBlur,
    required this.headRadius,
    required this.headCenterY,
  });

  final Color fillColor;
  final Color strokeColor;
  final double shadowAlpha;
  final double shadowBlur;
  final double headRadius;
  final double headCenterY;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 2.0;
    final cx = size.width / 2;
    final cy = headCenterY;
    final r = headRadius;
    final tipY = size.height - strokeWidth / 2;

    const sinA = 0.35;
    final alpha = math.asin(sinA);
    final cosA = math.cos(alpha);
    final leftX = cx - r * cosA;
    final anchorY = cy + r * sinA;
    final flankT = r * 0.56;
    final flankCpX = r * (cosA - flankT / r * sinA);
    final flankCpY = anchorY + flankT * cosA;
    final tipCpX = r * 0.14;
    final tipCpY = tipY - r * 0.45;

    final path = Path()
      ..arcTo(
        Rect.fromCircle(center: Offset(cx, cy), radius: r),
        math.pi - alpha,
        math.pi + 2 * alpha,
        false,
      )
      ..cubicTo(cx + flankCpX, flankCpY, cx + tipCpX, tipCpY, cx, tipY)
      ..cubicTo(cx - tipCpX, tipCpY, cx - flankCpX, flankCpY, leftX, anchorY)
      ..close();

    canvas.drawPath(
      path.shift(const Offset(0, 1.5)),
      Paint()
        ..color = Colors.black.withValues(alpha: shadowAlpha)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, shadowBlur),
    );
    canvas.drawPath(path, Paint()..color = fillColor);
    canvas.drawPath(
      path,
      Paint()
        ..color = strokeColor
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_WaypointPinPainter oldDelegate) =>
      oldDelegate.fillColor != fillColor ||
      oldDelegate.strokeColor != strokeColor ||
      oldDelegate.shadowAlpha != shadowAlpha ||
      oldDelegate.shadowBlur != shadowBlur ||
      oldDelegate.headRadius != headRadius ||
      oldDelegate.headCenterY != headCenterY;
}
