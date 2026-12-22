import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../../../services/location_service.dart';
import '../../../../utils/async_state.dart';
import '../../../../utils/failure.dart';
import '../../data/maps/http_route_planner.dart';
import '../../domain/route_planning.dart';

final routePlannerProvider = Provider<RoutePlanner>(
  (ref) => HttpRoutePlanner.instance,
);

/// 读取设备当前位置（WGS84），用于新建路线时初始化地图中心；测试中可覆写。
typedef CurrentLocationReader = Future<LatLng?> Function();

final currentLocationProvider = Provider<CurrentLocationReader>(
  (ref) => () async {
    try {
      final result = await LocationService.instance.getCurrentPosition(
        accuracy: LocationAccuracy.medium,
      );
      return result.fold<LatLng?>(
        (_) => null,
        (pos) => LatLng(pos.latitude, pos.longitude),
      );
    } catch (_) {
      return null;
    }
  },
);

/// Owns only the unsaved selection and request, never the saved route/workspace.
class RoutePlanningController extends ChangeNotifier {
  RoutePlanningController(
    this.planner, {
    List<RouteWaypoint> waypoints = const [],
    bool closed = false,
  }) : _waypoints = List.of(waypoints),
       _initial = List.of(waypoints),
       _closed = closed && waypoints.length < RoutePlanMetadata.maxWaypoints,
       _initialClosed =
           closed && waypoints.length < RoutePlanMetadata.maxWaypoints;

  /// Detects a closed loop (3+ points with matching start and end) so editing
  /// does not stack a duplicate pin on top of point 1.
  static ({List<RouteWaypoint> waypoints, bool closed}) unpack(
    List<RouteWaypoint> waypoints,
  ) {
    if (waypoints.length >= 3 && waypoints.first == waypoints.last) {
      return (
        waypoints: waypoints.sublist(0, waypoints.length - 1),
        closed: true,
      );
    }
    return (waypoints: List.of(waypoints), closed: false);
  }

  final RoutePlanner planner;
  final List<RouteWaypoint> _initial;
  final bool _initialClosed;
  List<RouteWaypoint> _waypoints;
  bool _closed;
  List<RouteWaypoint> get waypoints => List.unmodifiable(_waypoints);
  bool get closed => _closed;
  int get maxWaypoints =>
      _closed ? RoutePlanMetadata.maxWaypoints - 1 : RoutePlanMetadata.maxWaypoints;
  bool get canCloseLoop => _waypoints.length < RoutePlanMetadata.maxWaypoints;
  List<RouteWaypoint> get effectiveWaypoints =>
      _closed && _waypoints.length >= 2
      ? List.unmodifiable([..._waypoints, _waypoints.first])
      : waypoints;
  RequestState<PlannedRoute> state = const RequestInitial();
  RoutePlanningCancellation? _cancellation;
  int _generation = 0;
  bool _disposed = false;
  bool get hasChanges =>
      _closed != _initialClosed || !listEquals(_initial, _waypoints);

  void setClosed(bool value) {
    if (_closed == value) return;
    if (value && !canCloseLoop) return;
    _closed = value;
    invalidate();
  }

  void replace(List<RouteWaypoint> points) {
    if (listEquals(points, _waypoints)) return;
    _waypoints = List.of(points);
    invalidate();
  }

  void invalidate() {
    _generation++;
    _cancellation?.cancel();
    state = const RequestInitial();
    notifyListeners();
  }

  void add(RouteWaypoint point) {
    if (point.isValid && _waypoints.length < maxWaypoints) {
      replace([..._waypoints, point]);
    }
  }

  void update(int index, RouteWaypoint point) {
    if (!point.isValid) return;
    final points = [..._waypoints];
    points[index] = point;
    replace(points);
  }

  void remove(int index) => replace([..._waypoints]..removeAt(index));

  void move(int index, int offset) {
    final target = index + offset;
    if (target < 0 || target >= _waypoints.length) return;
    final points = [..._waypoints];
    final point = points.removeAt(index);
    points.insert(target, point);
    replace(points);
  }

  Future<void> plan(RoutePlanningSettings settings) async {
    if (state.isLoading) return;
    if (_waypoints.length < 2 || settings.planningValidationKey != null) {
      state = RequestFailure(
        UnknownFailure(settings.planningValidationKey ?? 'routing_points'),
      );
      notifyListeners();
      return;
    }
    final generation = ++_generation;
    final cancellation = _cancellation = RoutePlanningCancellation();
    state = const RequestLoading();
    notifyListeners();
    final result = await planner.plan(
      settings: settings,
      waypoints: effectiveWaypoints,
      cancellation: cancellation,
    );
    if (_disposed || generation != _generation || cancellation.isCancelled) {
      return;
    }
    state = result.fold(RequestFailure.new, RequestSuccess.new);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _cancellation?.cancel();
    super.dispose();
  }
}
