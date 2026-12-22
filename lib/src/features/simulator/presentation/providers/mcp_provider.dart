import 'dart:async';

import 'package:flutter_riverpod/legacy.dart';

import '../../data/mcp/simulator_mcp_service.dart';
import 'route_planning_provider.dart';
import 'simulator_provider.dart';

export '../../data/mcp/simulator_mcp_service.dart';

/// Holds the single embedded Streamable HTTP MCP server tied to the active
/// [SimulatorController] and [RoutePlanner]. Uses `ref.read` so frequent
/// telemetry/log notifications never recreate or restart the HTTP server.
final simulatorMcpProvider = ChangeNotifierProvider<SimulatorMcpService>((ref) {
  final controller = ref.read(simulatorProvider);
  final planner = ref.read(routePlannerProvider);
  final service = SimulatorMcpService(
    controller: controller,
    routePlanner: planner,
  );
  void sync() {
    if (controller.loadState.isSuccess) {
      unawaited(service.sync(controller.workspace.mcp));
    }
  }

  controller.addListener(sync);
  sync();
  // ChangeNotifierProvider automatically disposes `service`.
  ref.onDispose(() => controller.removeListener(sync));
  return service;
});
