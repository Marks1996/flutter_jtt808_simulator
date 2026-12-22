import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:mcp_dart/mcp_dart.dart';

import '../../presentation/providers/route_planning_provider.dart';
import '../../presentation/providers/simulator_provider.dart';

/// Embedded local Streamable HTTP MCP server bound strictly to loopback
/// (`127.0.0.1`), exposing live control over [SimulatorController].
class SimulatorMcpService extends ChangeNotifier {
  SimulatorMcpService({
    required this.controller,
    required this.routePlanner,
    this.portOverride,
  });

  final SimulatorController controller;
  final RoutePlanner routePlanner;
  final int? portOverride;

  StreamableMcpServer? _server;
  McpSettings? _activeSettings;
  String? _lastError;
  bool _starting = false;
  bool _disposed = false;
  Future<void> _lifecycle = Future.value();

  bool get isRunning => _server != null;
  bool get isStarting => _starting;
  String? get lastError => _lastError;
  int? get boundPort => _server?.boundPort;
  String? get endpointUrl => _server == null
      ? null
      : 'http://${McpSettings.defaultHost}:${_server!.boundPort}${McpSettings.defaultPath}';

  /// Generates a cryptographically secure URL-safe Bearer token.
  static String generateToken() {
    final random = math.Random.secure();
    final bytes = List<int>.generate(24, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  /// Builds a ready-to-paste `mcpServers` JSON snippet for MCP clients.
  static String clientConfigJson(McpSettings settings) {
    final entry = <String, Object?>{
      'url': settings.endpointUrl,
      if (settings.authToken.isNotEmpty)
        'headers': {'Authorization': 'Bearer ${settings.authToken}'},
    };
    return const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {'jtt808-simulator': entry},
    });
  }

  /// Reconciles the running server with [settings], serializing transitions.
  Future<void> sync(McpSettings settings) {
    final next = _lifecycle.then((_) => _syncInternal(settings));
    _lifecycle = next.catchError((Object _) {});
    return next;
  }

  Future<void> stop() {
    final next = _lifecycle.then((_) => _stopInternal(clearError: true));
    _lifecycle = next.catchError((Object _) {});
    return next;
  }

  Future<void> _syncInternal(McpSettings settings) async {
    if (_disposed) return;
    if (!settings.enabled) {
      await _stopInternal(clearError: true);
      return;
    }
    if (settings.validationKey case final key?) {
      await _stopInternal(clearError: false);
      _lastError = key;
      _notify();
      return;
    }
    final active = _activeSettings;
    if (_server != null &&
        active != null &&
        active.port == settings.port &&
        active.authToken == settings.authToken) {
      return;
    }

    await _stopInternal(clearError: true);
    _starting = true;
    _notify();

    final expectedToken = settings.authToken;
    final server = StreamableMcpServer(
      serverFactory: (_) => _buildMcpServer(),
      host: McpSettings.defaultHost,
      port: portOverride ?? settings.port,
      path: McpSettings.defaultPath,
      enableDnsRebindingProtection: true,
      allowedHosts: const {'127.0.0.1', 'localhost', '::1'},
      authenticationHandler: (request) =>
          _authenticate(request, expectedToken),
    );

    try {
      await server.start();
      if (_disposed) {
        await server.stop();
        return;
      }
      _server = server;
      _activeSettings = settings;
      _lastError = null;
    } catch (error) {
      _server = null;
      _activeSettings = null;
      _lastError = error.toString();
      try {
        await server.stop();
      } catch (_) {}
    } finally {
      _starting = false;
      _notify();
    }
  }

  Future<void> _stopInternal({required bool clearError}) async {
    final server = _server;
    _server = null;
    _activeSettings = null;
    if (clearError) _lastError = null;
    if (server != null) {
      try {
        await server.stop();
      } catch (_) {}
    }
    _notify();
  }

  FutureOr<StreamableMcpAuthenticationResult> _authenticate(
    dynamic request,
    String expectedToken,
  ) {
    if (expectedToken.isEmpty) {
      return const StreamableMcpAuthenticationResult.allow();
    }
    final httpRequest = request as HttpRequest;
    final header = httpRequest.headers.value(HttpHeaders.authorizationHeader);
    if (header == null || !header.startsWith('Bearer ')) {
      return const StreamableMcpAuthenticationResult.unauthorized(
        errorDescription: 'Missing Bearer token',
      );
    }
    final presented = header.substring(7);
    if (!_constantTimeEquals(presented, expectedToken)) {
      return const StreamableMcpAuthenticationResult.unauthorized(
        errorDescription: 'Invalid Bearer token',
      );
    }
    return const StreamableMcpAuthenticationResult.allow();
  }

  static bool _constantTimeEquals(String a, String b) {
    final bytesA = utf8.encode(a);
    final bytesB = utf8.encode(b);
    if (bytesA.length != bytesB.length) return false;
    var diff = 0;
    for (var i = 0; i < bytesA.length; i++) {
      diff |= bytesA[i] ^ bytesB[i];
    }
    return diff == 0;
  }

  McpServer _buildMcpServer() {
    final server = McpServer(
      const Implementation(name: 'flutter-jtt808-simulator', version: '1.1.1'),
      options: const McpServerOptions(
        capabilities: ServerCapabilities(tools: ServerCapabilitiesTools()),
      ),
    );
    _registerTools(server);
    return server;
  }

  void _registerTools(McpServer server) {
    // Workspace status
    server.registerTool(
      'get_status',
      description:
          'Get overall simulator workspace summary without secrets or API keys.',
      inputSchema: JsonSchema.object(properties: const {}),
      annotations: const ToolAnnotations(readOnlyHint: true),
      callback: (_, _) => _run(() async {
        final routing = controller.workspace.routing;
        return {
          'terminalsCount': controller.terminals.length,
          'onlineCount': controller.onlineCount,
          'routesCount': controller.routes.length,
          'tasksCount': controller.tasks.length,
          'runningTasksCount': controller.runningCount,
          'sentCount': controller.sentCount,
          'receivedCount': controller.receivedCount,
          'logCount': controller.logs.length,
          'routing': {
            'provider': routing.provider.name,
            'configured': routing.planningValidationKey == null,
          },
          'mcpEndpoint': endpointUrl,
        };
      }),
    );

    // Terminals
    server.registerTool(
      'list_terminals',
      description:
          'List configured JT/T 808 terminals and their live runtime status (auth codes redacted).',
      inputSchema: JsonSchema.object(properties: const {}),
      annotations: const ToolAnnotations(readOnlyHint: true),
      callback: (_, _) => _run(() async {
        return {
          'terminals': [
            for (final t in controller.terminals) _terminalJson(t),
          ],
        };
      }),
    );

    server.registerTool(
      'create_terminal',
      description: 'Create a new JT/T 808 terminal configuration.',
      inputSchema: JsonSchema.object(
        properties: {
          'name': JsonSchema.string(minLength: 1),
          'host': JsonSchema.string(minLength: 1),
          'port': JsonSchema.integer(minimum: 1, maximum: 65535),
          'phone': JsonSchema.string(
            description: '11- or 12-digit numeric phone number.',
          ),
          'plate': JsonSchema.string(),
          'terminalId': JsonSchema.string(
            description: '1-7 uppercase alphanumeric characters.',
          ),
          'province': JsonSchema.integer(minimum: 0, maximum: 65535),
          'city': JsonSchema.integer(minimum: 0, maximum: 65535),
          'manufacturer': JsonSchema.string(),
          'model': JsonSchema.string(),
          'plateColor': JsonSchema.integer(minimum: 0, maximum: 9),
          'heartbeatSeconds': JsonSchema.integer(minimum: 1, maximum: 3600),
          'locationIntervalSeconds': JsonSchema.integer(
            minimum: 1,
            maximum: 3600,
          ),
          'autoReconnect': JsonSchema.boolean(),
        },
        required: const ['name', 'host', 'port', 'phone'],
      ),
      callback: (args, _) => _run(() async {
        final phone = _normalizePhone(args['phone'] as String);
        final config = TerminalConfig(
          id: controller.newId(),
          name: (args['name'] as String).trim(),
          host: (args['host'] as String).trim(),
          port: _asInt(args['port']),
          phone: phone,
          plate: (args['plate'] as String?)?.trim().isNotEmpty == true
              ? (args['plate'] as String).trim()
              : (args['name'] as String).trim(),
          terminalId: _normalizeTerminalId(
            args['terminalId'] as String? ?? '0000001',
          ),
          province: _asOptInt(args['province']) ?? 1,
          city: _asOptInt(args['city']) ?? 1,
          manufacturer: (args['manufacturer'] as String? ?? 'CHINA')
              .trim()
              .toUpperCase(),
          model: (args['model'] as String? ?? 'FLUTTER-808').trim(),
          plateColor: _asOptInt(args['plateColor']) ?? 1,
          heartbeatSeconds: _asOptInt(args['heartbeatSeconds']) ?? 30,
          locationIntervalSeconds:
              _asOptInt(args['locationIntervalSeconds']) ?? 5,
          autoReconnect: args['autoReconnect'] as bool? ?? false,
        );
        await controller.saveTerminal(config);
        return _terminalJson(config);
      }),
    );

    server.registerTool(
      'update_terminal',
      description:
          'Update a disconnected JT/T 808 terminal configuration by id.',
      inputSchema: JsonSchema.object(
        properties: {
          'id': JsonSchema.string(minLength: 1),
          'name': JsonSchema.string(),
          'host': JsonSchema.string(),
          'port': JsonSchema.integer(minimum: 1, maximum: 65535),
          'phone': JsonSchema.string(),
          'plate': JsonSchema.string(),
          'terminalId': JsonSchema.string(),
          'province': JsonSchema.integer(minimum: 0, maximum: 65535),
          'city': JsonSchema.integer(minimum: 0, maximum: 65535),
          'manufacturer': JsonSchema.string(),
          'model': JsonSchema.string(),
          'plateColor': JsonSchema.integer(minimum: 0, maximum: 9),
          'heartbeatSeconds': JsonSchema.integer(minimum: 1, maximum: 3600),
          'locationIntervalSeconds': JsonSchema.integer(
            minimum: 1,
            maximum: 3600,
          ),
          'autoReconnect': JsonSchema.boolean(),
        },
        required: const ['id'],
      ),
      callback: (args, _) => _run(() async {
        final existing = _findTerminal(args['id'] as String);
        final json = existing.toJson();
        if (args['name'] case final String v) json['name'] = v.trim();
        if (args['host'] case final String v) json['host'] = v.trim();
        if (args['port'] != null) json['port'] = _asInt(args['port']);
        if (args['phone'] case final String v) {
          json['phone'] = _normalizePhone(v);
        }
        if (args['plate'] case final String v) json['plate'] = v.trim();
        if (args['terminalId'] case final String v) {
          json['terminalId'] = _normalizeTerminalId(v);
        }
        if (args['province'] != null) {
          json['province'] = _asInt(args['province']);
        }
        if (args['city'] != null) json['city'] = _asInt(args['city']);
        if (args['manufacturer'] case final String v) {
          json['manufacturer'] = v.trim().toUpperCase();
        }
        if (args['model'] case final String v) json['model'] = v.trim();
        if (args['plateColor'] != null) {
          json['plateColor'] = _asInt(args['plateColor']);
        }
        if (args['heartbeatSeconds'] != null) {
          json['heartbeatSeconds'] = _asInt(args['heartbeatSeconds']);
        }
        if (args['locationIntervalSeconds'] != null) {
          json['locationIntervalSeconds'] = _asInt(
            args['locationIntervalSeconds'],
          );
        }
        if (args['autoReconnect'] case final bool v) {
          json['autoReconnect'] = v;
        }
        final updated = TerminalConfig.fromJson(json);
        await controller.saveTerminal(updated);
        return _terminalJson(updated);
      }),
    );

    server.registerTool(
      'delete_terminal',
      description: 'Disconnect and delete a terminal and its associated tasks.',
      inputSchema: JsonSchema.object(
        properties: {'id': JsonSchema.string(minLength: 1)},
        required: const ['id'],
      ),
      callback: (args, _) => _run(() async {
        final existing = _findTerminal(args['id'] as String);
        await controller.deleteTerminal(existing.id);
        return {'deleted': existing.id};
      }),
    );

    server.registerTool(
      'connect_terminal',
      description: 'Initiate TCP connection, registration, and auth for a terminal.',
      inputSchema: JsonSchema.object(
        properties: {'id': JsonSchema.string(minLength: 1)},
        required: const ['id'],
      ),
      callback: (args, _) => _run(() async {
        final existing = _findTerminal(args['id'] as String);
        await controller.connect(existing.id);
        return _terminalJson(existing);
      }),
    );

    server.registerTool(
      'disconnect_terminal',
      description: 'Disconnect a terminal and pause any active playback tasks.',
      inputSchema: JsonSchema.object(
        properties: {'id': JsonSchema.string(minLength: 1)},
        required: const ['id'],
      ),
      callback: (args, _) => _run(() async {
        final existing = _findTerminal(args['id'] as String);
        await controller.disconnect(existing.id);
        return _terminalJson(existing);
      }),
    );

    server.registerTool(
      'send_heartbeat',
      description: 'Send a JT/T 808 heartbeat (0x0002) for an online terminal.',
      inputSchema: JsonSchema.object(
        properties: {'terminalId': JsonSchema.string(minLength: 1)},
        required: const ['terminalId'],
      ),
      callback: (args, _) => _run(() async {
        final existing = _findTerminal(args['terminalId'] as String);
        await controller.heartbeat(existing.id);
        return {'sent': true, 'terminalId': existing.id};
      }),
    );

    server.registerTool(
      'send_message',
      description:
          'Encode and send a custom JT/T 808-2013 message for an online terminal. Automatically fills terminal phone, increments sequence, computes XOR checksum, escapes bytes, and wraps 0x7E delimiters.',
      inputSchema: JsonSchema.object(
        properties: {
          'terminalId': JsonSchema.string(minLength: 1),
          'messageId': JsonSchema.string(
            minLength: 1,
            description: 'Hex message ID, e.g. "0x0200" or "0200" (0x0000-0xFFFF).',
          ),
          'bodyHex': JsonSchema.string(
            description:
                'Optional hex message body (whitespace allowed, up to 1023 bytes). Leave empty for header-only messages.',
          ),
        },
        required: const ['terminalId', 'messageId'],
      ),
      callback: (args, _) => _run(() async {
        final existing = _findTerminal(args['terminalId'] as String);
        final rawId = (args['messageId'] as String).trim().replaceFirst(
          RegExp(r'^0[xX]'),
          '',
        );
        final msgId = int.tryParse(rawId, radix: 16);
        if (msgId == null || msgId < 0 || msgId > 0xffff) {
          throw FormatException('invalid_message_id:${args['messageId']}');
        }
        final sent = await controller.sendMessage(
          existing.id,
          messageId: msgId,
          bodyHex: args['bodyHex'] as String? ?? '',
        );
        return {
          'sent': true,
          'terminalId': existing.id,
          'messageId':
              '0x${msgId.toRadixString(16).padLeft(4, '0').toUpperCase()}',
          'sequence': sent.sequence,
          'hex': sent.hex,
        };
      }),
    );

    server.registerTool(
      'send_raw_hex',
      description:
          'Send one complete, checksum-validated JT/T 808-2013 raw HEX frame (including both 0x7E delimiters and matching terminal phone) while online.',
      inputSchema: JsonSchema.object(
        properties: {
          'terminalId': JsonSchema.string(minLength: 1),
          'hex': JsonSchema.string(
            minLength: 1,
            description:
                'Complete escaped HEX frame with leading/trailing 0x7E and valid XOR checksum.',
          ),
        },
        required: const ['terminalId', 'hex'],
      ),
      callback: (args, _) => _run(() async {
        final existing = _findTerminal(args['terminalId'] as String);
        await controller.sendRaw(existing.id, args['hex'] as String);
        return {'sent': true, 'terminalId': existing.id};
      }),
    );

    // Routes
    server.registerTool(
      'list_routes',
      description: 'List saved WGS84 routes with summary metrics.',
      inputSchema: JsonSchema.object(properties: const {}),
      annotations: const ToolAnnotations(readOnlyHint: true),
      callback: (_, _) => _run(() async {
        return {
          'routes': [
            for (final r in controller.routes) _routeJson(r, includePoints: false),
          ],
        };
      }),
    );

    server.registerTool(
      'get_route',
      description: 'Get details for a route, optionally including full coordinates.',
      inputSchema: JsonSchema.object(
        properties: {
          'id': JsonSchema.string(minLength: 1),
          'includePoints': JsonSchema.boolean(),
        },
        required: const ['id'],
      ),
      annotations: const ToolAnnotations(readOnlyHint: true),
      callback: (args, _) => _run(() async {
        final route = _findRoute(args['id'] as String);
        return _routeJson(
          route,
          includePoints: args['includePoints'] as bool? ?? false,
        );
      }),
    );

    server.registerTool(
      'create_route',
      description:
          'Create or update a WGS84 polyline route from waypoints. Set closed=true to return to the first point.',
      inputSchema: JsonSchema.object(
        properties: {
          'id': JsonSchema.string(),
          'name': JsonSchema.string(minLength: 1),
          'waypoints': _waypointsSchema(),
          'speed': JsonSchema.number(minimum: 1, maximum: 200),
          'closed': JsonSchema.boolean(),
        },
        required: const ['name', 'waypoints'],
      ),
      callback: (args, _) => _run(() async {
        final defaultSpeed = _asOptDouble(args['speed']) ?? 40.0;
        if (defaultSpeed < 1 || defaultSpeed > 200) {
          throw const FormatException('route_csv_invalid');
        }
        final rawList = args['waypoints'] as List;
        final fixes = <LocationFix>[
          for (final item in rawList) _parseFix(item, defaultSpeed),
        ];
        final closed = args['closed'] as bool? ?? false;
        if (closed &&
            fixes.length >= 2 &&
            (fixes.first.latitude != fixes.last.latitude ||
                fixes.first.longitude != fixes.last.longitude)) {
          fixes.add(fixes.first);
        }
        final route = DriveRoute(
          id: (args['id'] as String?)?.trim().isNotEmpty == true
              ? (args['id'] as String).trim()
              : controller.newId(),
          name: (args['name'] as String).trim(),
          points: fixes,
        );
        if (route.distanceKm < 0.000001) {
          throw const FormatException('route_zero_length');
        }
        await controller.saveRoute(route);
        return _routeJson(route, includePoints: false);
      }),
    );

    server.registerTool(
      'plan_driving_route',
      description:
          'Plan a driving route along real roads using the configured routing service (OSRM or Amap). Supports closed loops and optionally saving the route.',
      inputSchema: JsonSchema.object(
        properties: {
          'waypoints': _waypointsSchema(),
          'closed': JsonSchema.boolean(),
          'speed': JsonSchema.number(minimum: 1, maximum: 200),
          'saveAsName': JsonSchema.string(),
        },
        required: const ['waypoints'],
      ),
      callback: (args, _) => _run(() async {
        final speed = _asOptDouble(args['speed']) ?? 40.0;
        if (speed < 1 || speed > 200) {
          throw const FormatException('route_csv_invalid');
        }
        final rawWaypoints = [
          for (final item in args['waypoints'] as List) _parseWaypoint(item),
        ];
        final unpacked = RoutePlanningController.unpack(rawWaypoints);
        final closed = (args['closed'] as bool?) ?? unpacked.closed;
        final effective = closed && unpacked.waypoints.length >= 2
            ? [...unpacked.waypoints, unpacked.waypoints.first]
            : unpacked.waypoints;
        final result = await routePlanner.plan(
          settings: controller.workspace.routing,
          waypoints: effective,
          cancellation: RoutePlanningCancellation(),
        );
        final planned = result.getOrElse((failure) => throw failure);
        final route = DriveRoute(
          id: controller.newId(),
          name: (args['saveAsName'] as String?)?.trim().isNotEmpty == true
              ? (args['saveAsName'] as String).trim()
              : 'Planned',
          planning: planned.origin,
          points: [
            for (final p in planned.points)
              LocationFix(
                latitude: p.latitude,
                longitude: p.longitude,
                speed: speed,
              ),
          ],
        );
        final saveAsName = (args['saveAsName'] as String?)?.trim();
        if (saveAsName != null && saveAsName.isNotEmpty) {
          await controller.saveRoute(route);
        }
        return {
          'saved': saveAsName != null && saveAsName.isNotEmpty,
          ..._routeJson(
            route,
            includePoints: saveAsName == null || saveAsName.isEmpty,
          ),
        };
      }),
    );

    server.registerTool(
      'delete_route',
      description: 'Delete a route that is not referenced by a running or paused task.',
      inputSchema: JsonSchema.object(
        properties: {'id': JsonSchema.string(minLength: 1)},
        required: const ['id'],
      ),
      callback: (args, _) => _run(() async {
        final route = _findRoute(args['id'] as String);
        await controller.deleteRoute(route.id);
        return {'deleted': route.id};
      }),
    );

    // Tasks & trips
    server.registerTool(
      'list_tasks',
      description: 'List simulation tasks with playback phase and progress.',
      inputSchema: JsonSchema.object(properties: const {}),
      annotations: const ToolAnnotations(readOnlyHint: true),
      callback: (_, _) => _run(() async {
        return {
          'tasks': [for (final t in controller.tasks) _taskJson(t)],
        };
      }),
    );

    server.registerTool(
      'create_task',
      description: 'Create or update a route playback task binding a terminal to a route.',
      inputSchema: JsonSchema.object(
        properties: {
          'id': JsonSchema.string(),
          'name': JsonSchema.string(minLength: 1),
          'terminalId': JsonSchema.string(minLength: 1),
          'routeId': JsonSchema.string(minLength: 1),
          'loop': JsonSchema.boolean(),
        },
        required: const ['name', 'terminalId', 'routeId'],
      ),
      callback: (args, _) => _run(() async {
        final task = DriveTask(
          id: (args['id'] as String?)?.trim().isNotEmpty == true
              ? (args['id'] as String).trim()
              : controller.newId(),
          name: (args['name'] as String).trim(),
          terminalId: args['terminalId'] as String,
          routeId: args['routeId'] as String,
          loop: args['loop'] as bool? ?? true,
        );
        await controller.saveTask(task);
        return _taskJson(task);
      }),
    );

    server.registerTool(
      'start_task',
      description: 'Start or resume a task (connects its terminal and begins playback).',
      inputSchema: JsonSchema.object(
        properties: {'id': JsonSchema.string(minLength: 1)},
        required: const ['id'],
      ),
      callback: (args, _) => _run(() async {
        final task = _findTask(args['id'] as String);
        await controller.startTask(task.id);
        return _taskJson(task);
      }),
    );

    server.registerTool(
      'pause_task',
      description: 'Pause a running playback task.',
      inputSchema: JsonSchema.object(
        properties: {'id': JsonSchema.string(minLength: 1)},
        required: const ['id'],
      ),
      callback: (args, _) => _run(() async {
        final task = _findTask(args['id'] as String);
        controller.pauseTask(task.id);
        return _taskJson(task);
      }),
    );

    server.registerTool(
      'stop_task',
      description: 'Stop a task, optionally disconnecting its terminal.',
      inputSchema: JsonSchema.object(
        properties: {
          'id': JsonSchema.string(minLength: 1),
          'disconnect': JsonSchema.boolean(),
        },
        required: const ['id'],
      ),
      callback: (args, _) => _run(() async {
        final task = _findTask(args['id'] as String);
        if (args['disconnect'] as bool? ?? false) {
          await controller.terminateTrip(task.id);
        } else {
          controller.stopTask(task.id);
        }
        return _taskJson(task);
      }),
    );

    server.registerTool(
      'delete_task',
      description: 'Stop and delete a simulation task.',
      inputSchema: JsonSchema.object(
        properties: {'id': JsonSchema.string(minLength: 1)},
        required: const ['id'],
      ),
      callback: (args, _) => _run(() async {
        final task = _findTask(args['id'] as String);
        await controller.deleteTask(task.id);
        return {'deleted': task.id};
      }),
    );

    server.registerTool(
      'start_trip',
      description:
          'Create/update a terminal, bind a route, and optionally start playback immediately.',
      inputSchema: JsonSchema.object(
        properties: {
          'routeId': JsonSchema.string(minLength: 1),
          'plate': JsonSchema.string(minLength: 1),
          'terminalIdCode': JsonSchema.string(minLength: 1),
          'phone': JsonSchema.string(minLength: 1),
          'host': JsonSchema.string(minLength: 1),
          'port': JsonSchema.integer(minimum: 1, maximum: 65535),
          'initialMileage': JsonSchema.number(minimum: 0),
          'loop': JsonSchema.boolean(),
          'heartbeatSeconds': JsonSchema.integer(minimum: 1, maximum: 3600),
          'locationIntervalSeconds': JsonSchema.integer(
            minimum: 1,
            maximum: 3600,
          ),
          'autoStart': JsonSchema.boolean(),
        },
        required: const [
          'routeId',
          'plate',
          'terminalIdCode',
          'phone',
          'host',
          'port',
        ],
      ),
      callback: (args, _) => _run(() async {
        final task = await controller.startTrip(
          routeId: args['routeId'] as String,
          plate: args['plate'] as String,
          terminalIdCode: args['terminalIdCode'] as String,
          phone: args['phone'] as String,
          host: args['host'] as String,
          port: _asInt(args['port']),
          initialMileage: _asOptDouble(args['initialMileage']) ?? 0,
          loop: args['loop'] as bool? ?? true,
          heartbeatSeconds: _asOptInt(args['heartbeatSeconds']) ?? 30,
          locationIntervalSeconds:
              _asOptInt(args['locationIntervalSeconds']) ?? 5,
          autoStart: args['autoStart'] as bool? ?? true,
        );
        return _taskJson(task);
      }),
    );

    server.registerTool(
      'start_batch_trips',
      description:
          'Create and optionally start batch stress-test vehicles using %d / %0Nd patterns.',
      inputSchema: JsonSchema.object(
        properties: {
          'routeIds': JsonSchema.array(items: JsonSchema.string()),
          'count': JsonSchema.integer(minimum: 1, maximum: 500),
          'platePattern': JsonSchema.string(minLength: 1),
          'terminalIdPattern': JsonSchema.string(minLength: 1),
          'phonePattern': JsonSchema.string(minLength: 1),
          'host': JsonSchema.string(minLength: 1),
          'port': JsonSchema.integer(minimum: 1, maximum: 65535),
          'loop': JsonSchema.boolean(),
          'autoStart': JsonSchema.boolean(),
        },
        required: const [
          'count',
          'platePattern',
          'terminalIdPattern',
          'phonePattern',
          'host',
          'port',
        ],
      ),
      callback: (args, _) => _run(() async {
        final routeIds = [
          for (final item in (args['routeIds'] as List?) ?? const [])
            item as String,
        ];
        final created = await controller.startBatchTrips(
          routeIds: routeIds,
          count: _asInt(args['count']),
          platePattern: args['platePattern'] as String,
          terminalIdPattern: args['terminalIdPattern'] as String,
          phonePattern: args['phonePattern'] as String,
          host: args['host'] as String,
          port: _asInt(args['port']),
          loop: args['loop'] as bool? ?? true,
          autoStart: args['autoStart'] as bool? ?? true,
        );
        return {
          'createdCount': created.length,
          'tasks': [for (final t in created) _taskJson(t)],
        };
      }),
    );

    server.registerTool(
      'stop_all_trips',
      description: 'Stop all playback tasks and disconnect all terminals.',
      inputSchema: JsonSchema.object(properties: const {}),
      callback: (_, _) => _run(() async {
        await controller.stopAllTrips();
        return {'stoppedAll': true};
      }),
    );

    // Location & flags
    server.registerTool(
      'get_location',
      description:
          'Get a terminal current WGS84 location, motion, and 32-bit alarm/status flags.',
      inputSchema: JsonSchema.object(
        properties: {'terminalId': JsonSchema.string(minLength: 1)},
        required: const ['terminalId'],
      ),
      annotations: const ToolAnnotations(readOnlyHint: true),
      callback: (args, _) => _run(() async {
        final t = _findTerminal(args['terminalId'] as String);
        final r = controller.runtime(t.id);
        return {
          'terminalId': t.id,
          'phase': r.phase.name,
          'location': _locationJson(r.location),
        };
      }),
    );

    server.registerTool(
      'set_location',
      description:
          'Update a terminal WGS84 location/motion/flags. Set sendNow=true to report 0x0200 if online.',
      inputSchema: JsonSchema.object(
        properties: {
          'terminalId': JsonSchema.string(minLength: 1),
          'latitude': JsonSchema.number(minimum: -90, maximum: 90),
          'longitude': JsonSchema.number(minimum: -180, maximum: 180),
          'speed': JsonSchema.number(minimum: 0, maximum: 6553.5),
          'altitude': JsonSchema.integer(minimum: 0, maximum: 65535),
          'direction': JsonSchema.integer(minimum: 0, maximum: 359),
          'mileage': JsonSchema.number(minimum: 0, maximum: 429496729.5),
          'alarm': JsonSchema.integer(minimum: 0, maximum: 0xffffffff),
          'status': JsonSchema.integer(minimum: 0, maximum: 0xffffffff),
          'sendNow': JsonSchema.boolean(),
        },
        required: const ['terminalId'],
      ),
      callback: (args, _) => _run(() async {
        final t = _findTerminal(args['terminalId'] as String);
        final r = controller.runtime(t.id);
        final next = r.location.copyWith(
          latitude: _asOptDouble(args['latitude']),
          longitude: _asOptDouble(args['longitude']),
          speed: _asOptDouble(args['speed']),
          altitude: _asOptInt(args['altitude']),
          direction: _asOptInt(args['direction']),
          mileage: _asOptDouble(args['mileage']),
          alarm: _asOptInt(args['alarm']),
          status: _asOptInt(args['status']),
        );
        controller.updateLocation(t.id, next);
        final sendNow = args['sendNow'] as bool? ?? false;
        final reported = sendNow && r.phase == ConnectionPhase.online;
        if (reported) {
          await controller.sendLocation(t.id);
        }
        return {
          'terminalId': t.id,
          'reported': reported,
          'location': _locationJson(r.location),
        };
      }),
    );

    server.registerTool(
      'send_location',
      description: 'Send an immediate JT/T 808 0x0200 location report when online.',
      inputSchema: JsonSchema.object(
        properties: {'terminalId': JsonSchema.string(minLength: 1)},
        required: const ['terminalId'],
      ),
      callback: (args, _) => _run(() async {
        final t = _findTerminal(args['terminalId'] as String);
        await controller.sendLocation(t.id);
        return {
          'sent': true,
          'terminalId': t.id,
          'location': _locationJson(controller.runtime(t.id).location),
        };
      }),
    );

    server.registerTool(
      'set_alarm_bit',
      description:
          'Set, clear, or toggle a JT/T 808 alarm flag bit (0-31). Reports immediately when online.',
      inputSchema: JsonSchema.object(
        properties: {
          'terminalId': JsonSchema.string(minLength: 1),
          'bit': JsonSchema.integer(minimum: 0, maximum: 31),
          'enabled': JsonSchema.boolean(),
        },
        required: const ['terminalId', 'bit'],
      ),
      callback: (args, _) => _run(() async {
        final t = _findTerminal(args['terminalId'] as String);
        final bit = _asInt(args['bit']);
        final enabled = args['enabled'] as bool?;
        final r = controller.runtime(t.id);
        final isSet = (r.location.alarm & (1 << bit)) != 0;
        if (enabled == null || enabled != isSet) {
          await controller.toggleAlarmBit(t.id, bit);
        }
        return {
          'terminalId': t.id,
          'bit': bit,
          'enabled': (r.location.alarm & (1 << bit)) != 0,
          'reported': r.phase == ConnectionPhase.online,
          'location': _locationJson(r.location),
        };
      }),
    );

    server.registerTool(
      'set_status_bit',
      description:
          'Set, clear, or toggle a JT/T 808 status flag bit (0-31). Reports immediately when online.',
      inputSchema: JsonSchema.object(
        properties: {
          'terminalId': JsonSchema.string(minLength: 1),
          'bit': JsonSchema.integer(minimum: 0, maximum: 31),
          'enabled': JsonSchema.boolean(),
        },
        required: const ['terminalId', 'bit'],
      ),
      callback: (args, _) => _run(() async {
        final t = _findTerminal(args['terminalId'] as String);
        final bit = _asInt(args['bit']);
        final enabled = args['enabled'] as bool?;
        final r = controller.runtime(t.id);
        final isSet = (r.location.status & (1 << bit)) != 0;
        if (enabled == null || enabled != isSet) {
          await controller.toggleStatusBit(t.id, bit);
        }
        return {
          'terminalId': t.id,
          'bit': bit,
          'enabled': (r.location.status & (1 << bit)) != 0,
          'reported': r.phase == ConnectionPhase.online,
          'location': _locationJson(r.location),
        };
      }),
    );

    // Protocol logs
    server.registerTool(
      'query_logs',
      description: 'Query recent JT/T 808 protocol logs with optional filters.',
      inputSchema: JsonSchema.object(
        properties: {
          'terminalId': JsonSchema.string(),
          'direction': JsonSchema.string(
            enumValues: const ['sent', 'received', 'event'],
          ),
          'messageId': JsonSchema.string(
            description: 'Hex (e.g. 0x0200) or decimal message ID filter.',
          ),
          'errorsOnly': JsonSchema.boolean(),
          'limit': JsonSchema.integer(minimum: 1, maximum: 500),
        },
      ),
      annotations: const ToolAnnotations(readOnlyHint: true),
      callback: (args, _) => _run(() async {
        final terminalId = args['terminalId'] as String?;
        final direction = args['direction'] as String?;
        final messageIdFilter = _parseMessageId(args['messageId'] as String?);
        final errorsOnly = args['errorsOnly'] as bool? ?? false;
        final limit = _asOptInt(args['limit']) ?? 50;
        final matched = controller.logs.reversed
            .where((l) => terminalId == null || l.terminalId == terminalId)
            .where((l) => direction == null || l.direction.name == direction)
            .where(
              (l) => messageIdFilter == null || l.messageId == messageIdFilter,
            )
            .where((l) => !errorsOnly || l.isError)
            .take(limit)
            .toList();
        return {
          'totalLogs': controller.logs.length,
          'count': matched.length,
          'logs': [
            for (final l in matched)
              {
                'time': l.time.toIso8601String(),
                'terminalId': l.terminalId,
                'direction': l.direction.name,
                'messageId': l.idHex,
                'sequence': l.sequence,
                'message': l.message,
                'hex': l.hex,
                'isError': l.isError,
              },
          ],
        };
      }),
    );

    server.registerTool(
      'clear_logs',
      description: 'Clear the in-memory protocol log buffer.',
      inputSchema: JsonSchema.object(properties: const {}),
      callback: (_, _) => _run(() async {
        controller.clearLogs();
        return {'cleared': true};
      }),
    );
  }

  JsonArray _waypointsSchema() => JsonSchema.array(
    minItems: 2,
    maxItems: RoutePlanMetadata.maxWaypoints,
    items: JsonSchema.object(
      properties: {
        'latitude': JsonSchema.number(minimum: -90, maximum: 90),
        'longitude': JsonSchema.number(minimum: -180, maximum: 180),
        'speed': JsonSchema.number(minimum: 1, maximum: 200),
      },
      required: const ['latitude', 'longitude'],
    ),
  );

  Future<CallToolResult> _run(
    Future<Map<String, Object?>> Function() action,
  ) async {
    try {
      final result = await action();
      return CallToolResult(
        content: [TextContent(text: jsonEncode(result))],
      );
    } on FormatException catch (error) {
      return _errorResult(error.message);
    } on StateError catch (error) {
      return _errorResult(error.message);
    } catch (error) {
      return _errorResult(error.toString());
    }
  }

  CallToolResult _errorResult(String message) => CallToolResult(
    isError: true,
    content: [TextContent(text: jsonEncode({'error': message}))],
  );

  TerminalConfig _findTerminal(String id) {
    final match = controller.terminals.where((t) => t.id == id).firstOrNull;
    if (match == null) throw FormatException('terminal_not_found:$id');
    return match;
  }

  DriveRoute _findRoute(String id) {
    final match = controller.routes.where((r) => r.id == id).firstOrNull;
    if (match == null) throw FormatException('route_not_found:$id');
    return match;
  }

  DriveTask _findTask(String id) {
    final match = controller.tasks.where((t) => t.id == id).firstOrNull;
    if (match == null) throw FormatException('task_not_found:$id');
    return match;
  }

  Map<String, Object?> _terminalJson(TerminalConfig t) {
    final r = controller.runtime(t.id);
    return {
      'id': t.id,
      'name': t.name,
      'host': t.host,
      'port': t.port,
      'phone': t.phone,
      'plate': t.plate,
      'plateColor': t.plateColor,
      'terminalId': t.terminalId,
      'province': t.province,
      'city': t.city,
      'manufacturer': t.manufacturer,
      'model': t.model,
      'heartbeatSeconds': t.heartbeatSeconds,
      'locationIntervalSeconds': t.locationIntervalSeconds,
      'autoReconnect': t.autoReconnect,
      'hasAuthCode': t.authCode.isNotEmpty,
      'phase': r.phase.name,
      'details': r.details,
      'sent': r.sent,
      'received': r.received,
      'lastSent': r.lastSent?.toIso8601String(),
      'location': _locationJson(r.location),
    };
  }

  Map<String, Object?> _routeJson(
    DriveRoute route, {
    required bool includePoints,
  }) {
    final isClosed =
        route.points.length >= 3 &&
        route.points.first.latitude == route.points.last.latitude &&
        route.points.first.longitude == route.points.last.longitude;
    return {
      'id': route.id,
      'name': route.name,
      'coordinateSystem': route.coordinateSystem,
      'pointCount': route.points.length,
      'distanceKm': route.distanceKm,
      'isClosed': isClosed,
      'hasPlanning': route.planning != null,
      if (route.planning case final origin?) ...{
        'planningProvider': origin.provider.name,
        'waypoints': [for (final p in origin.waypoints) p.toJson()],
      },
      if (includePoints)
        'points': [
          for (final p in route.points)
            {
              'latitude': p.latitude,
              'longitude': p.longitude,
              'speed': p.speed,
            },
        ],
    };
  }

  Map<String, Object?> _taskJson(DriveTask task) {
    final run = controller.taskRuntimes[task.id];
    return {
      'id': task.id,
      'name': task.name,
      'terminalId': task.terminalId,
      'routeId': task.routeId,
      'loop': task.loop,
      'phase': (run?.phase ?? TaskPhase.stopped).name,
      'progress': run?.player.progress ?? 0.0,
      'travelledKm': run?.player.travelledKm ?? 0.0,
    };
  }

  Map<String, Object?> _locationJson(LocationFix loc) => {
    'latitude': loc.latitude,
    'longitude': loc.longitude,
    'speed': loc.speed,
    'altitude': loc.altitude,
    'direction': loc.direction,
    'mileage': loc.mileage,
    'alarm': loc.alarm,
    'alarmHex': '0x${loc.alarm.toRadixString(16).padLeft(8, '0').toUpperCase()}',
    'alarmBits': _activeBits(loc.alarm),
    'status': loc.status,
    'statusHex':
        '0x${loc.status.toRadixString(16).padLeft(8, '0').toUpperCase()}',
    'statusBits': _activeBits(loc.status),
  };

  static List<int> _activeBits(int mask) => [
    for (var i = 0; i < 32; i++)
      if ((mask & (1 << i)) != 0) i,
  ];

  static int _asInt(Object? value) => (value as num).toInt();
  static int? _asOptInt(Object? value) => value == null ? null : _asInt(value);
  static double? _asOptDouble(Object? value) =>
      value == null ? null : (value as num).toDouble();

  static String _normalizePhone(String raw) {
    final trimmed = raw.trim();
    return trimmed.length == 11 ? '0$trimmed' : trimmed;
  }

  static String _normalizeTerminalId(String raw) => raw.trim().toUpperCase();

  static RouteWaypoint _parseWaypoint(Object? item) {
    final map = Map<String, Object?>.from(item as Map);
    final point = RouteWaypoint(
      (map['latitude'] as num).toDouble(),
      (map['longitude'] as num).toDouble(),
    );
    if (!point.isValid) throw const FormatException('invalid_coordinates');
    return point;
  }

  static LocationFix _parseFix(Object? item, double defaultSpeed) {
    final map = Map<String, Object?>.from(item as Map);
    final fix = LocationFix(
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      speed: (map['speed'] as num?)?.toDouble() ?? defaultSpeed,
    );
    if (fix.validationKey != null || fix.speed <= 0 || fix.speed > 200) {
      throw const FormatException('route_csv_invalid');
    }
    return fix;
  }

  static int? _parseMessageId(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim().toLowerCase();
    final value = trimmed.startsWith('0x')
        ? int.tryParse(trimmed.substring(2), radix: 16)
        : int.tryParse(trimmed);
    if (value == null) throw FormatException('invalid_message_id:$raw');
    return value;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
