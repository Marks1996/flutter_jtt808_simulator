import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/providers/mcp_provider.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/providers/simulator_provider.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/widgets/mcp_settings_form.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/widgets/sim_ui.dart';
import 'package:flutter_jtt808_simulator/src/utils/typedefs.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemRepo implements SimulatorRepository {
  _MemRepo([SimulatorWorkspace? initial])
    : value = initial ?? SimulatorWorkspace();
  SimulatorWorkspace value;
  @override
  Future<SimulatorWorkspace> load() async => value;
  @override
  Future<void> save(SimulatorWorkspace workspace) async => value = workspace;
}

class _FakePlanner implements RoutePlanner {
  final seenWaypoints = <List<RouteWaypoint>>[];
  @override
  FutureEither<PlannedRoute> plan({
    required RoutePlanningSettings settings,
    required List<RouteWaypoint> waypoints,
    required RoutePlanningCancellation cancellation,
  }) async {
    seenWaypoints.add(List.of(waypoints));
    return right(
      PlannedRoute(
        points: waypoints,
        origin: RoutePlanMetadata(
          provider: settings.provider,
          waypoints: waypoints,
        ),
      ),
    );
  }
}

class _AssetLoader extends AssetLoader {
  const _AssetLoader(this.zh, this.en);
  final Map<String, dynamic> zh;
  final Map<String, dynamic> en;
  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      locale.languageCode == 'en' ? en : zh;
}

Map<String, Object?> _decodeToolJson(CallToolResult result) {
  final text = (result.content.first as TextContent).text;
  return Map<String, Object?>.from(jsonDecode(text) as Map);
}

Future<McpClient> _connectClient(String url, {String? token}) async {
  final client = McpClient(
    const Implementation(name: 'mcp-test-client', version: '1.0.0'),
  );
  await client.connect(
    StreamableHttpClientTransport(
      Uri.parse(url),
      opts: StreamableHttpClientTransportOptions(
        requestInit: token == null
            ? null
            : <String, dynamic>{
                'headers': <String, dynamic>{
                  'Authorization': 'Bearer $token',
                },
              },
      ),
    ),
  );
  return client;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('McpSettings validates, round-trips, and defaults disabled for legacy JSON', () {
    const defaults = McpSettings();
    expect(defaults.enabled, isFalse);
    expect(defaults.port, 18080);
    expect(defaults.validationKey, isNull);
    expect(defaults.endpointUrl, 'http://127.0.0.1:18080/mcp');

    expect(const McpSettings(port: 0).validationKey, 'invalid_mcp_port');
    expect(const McpSettings(port: 70000).validationKey, 'invalid_mcp_port');
    expect(
      const McpSettings(authToken: 'bad token').validationKey,
      'invalid_mcp_token',
    );

    final legacyJson = SimulatorWorkspace().toJson()..remove('mcp');
    expect(SimulatorWorkspace.fromJson(legacyJson).mcp, defaults);

    const custom = McpSettings(
      enabled: true,
      port: 19090,
      authToken: 'secret-token-123',
    );
    final saved = SimulatorWorkspace(mcp: custom);
    final restored = SimulatorWorkspace.fromJson(
      jsonDecode(jsonEncode(saved.toJson())) as Map<String, dynamic>,
    );
    expect(restored.mcp, custom);

    final generated = SimulatorMcpService.generateToken();
    expect(generated.length, greaterThanOrEqualTo(32));
    expect(RegExp(r'\s').hasMatch(generated), isFalse);

    final config = jsonDecode(SimulatorMcpService.clientConfigJson(custom))
        as Map<String, dynamic>;
    final entry = ((config['mcpServers'] as Map)['jtt808-simulator']) as Map;
    expect(entry['url'], 'http://127.0.0.1:19090/mcp');
    expect(
      (entry['headers'] as Map)['Authorization'],
      'Bearer secret-token-123',
    );
  });

  test(
    'embedded Streamable HTTP MCP server exposes full simulator control without leaking secrets',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      final controller = SimulatorController(
        _MemRepo(
          SimulatorWorkspace(
            routing: const RoutePlanningSettings(
              provider: RoutingProvider.amap,
              amapKey: 'super-secret-amap-key',
            ),
            terminals: const [
              TerminalConfig(
                id: 'seeded-1',
                name: 'Seeded',
                phone: '013800138099',
                authCode: 'super-secret-auth-code',
              ),
            ],
          ),
        ),
      );
      await controller.load();
      final planner = _FakePlanner();
      final service = SimulatorMcpService(
        controller: controller,
        routePlanner: planner,
        portOverride: 0,
      );
      addTearDown(service.dispose);
      addTearDown(controller.dispose);

      await service.sync(const McpSettings(enabled: true));
      expect(service.isRunning, isTrue);
      expect(service.endpointUrl, isNotNull);

      final client = await _connectClient(service.endpointUrl!);
      addTearDown(client.close);

      final tools = await client.listTools();
      final toolNames = tools.tools.map((t) => t.name).toSet();
      expect(
        toolNames,
        containsAll([
          'get_status',
          'list_terminals',
          'create_terminal',
          'update_terminal',
          'delete_terminal',
          'connect_terminal',
          'disconnect_terminal',
          'send_heartbeat',
          'send_message',
          'send_raw_hex',
          'list_routes',
          'get_route',
          'create_route',
          'plan_driving_route',
          'delete_route',
          'list_tasks',
          'create_task',
          'start_task',
          'pause_task',
          'stop_task',
          'delete_task',
          'start_trip',
          'start_batch_trips',
          'stop_all_trips',
          'get_location',
          'set_location',
          'send_location',
          'set_alarm_bit',
          'set_status_bit',
          'query_logs',
          'clear_logs',
        ]),
      );

      final statusRes = await client.callTool(
        const CallToolRequest(name: 'get_status', arguments: {}),
      );
      expect(statusRes.isError, isNot(isTrue));
      final statusRaw = (statusRes.content.first as TextContent).text;
      expect(statusRaw, isNot(contains('super-secret')));
      expect(_decodeToolJson(statusRes)['terminalsCount'], 1);

      final listTermRes = await client.callTool(
        const CallToolRequest(name: 'list_terminals', arguments: {}),
      );
      final listTermRaw = (listTermRes.content.first as TextContent).text;
      expect(listTermRaw, isNot(contains('super-secret-auth-code')));
      expect(
        ((_decodeToolJson(listTermRes)['terminals'] as List).first
            as Map)['hasAuthCode'],
        isTrue,
      );

      // Create terminal (11-digit phone normalized to 12 digits)
      final createdTerm = _decodeToolJson(
        await client.callTool(
          const CallToolRequest(
            name: 'create_terminal',
            arguments: {
              'name': 'MCP-Car',
              'host': '127.0.0.1',
              'port': 7100,
              'phone': '13800138001',
              'plate': '京A88888',
            },
          ),
        ),
      );
      final termId = createdTerm['id'] as String;
      expect(createdTerm['phone'], '013800138001');

      // Update terminal
      final updatedTerm = _decodeToolJson(
        await client.callTool(
          CallToolRequest(
            name: 'update_terminal',
            arguments: {'id': termId, 'plate': '京A99999'},
          ),
        ),
      );
      expect(updatedTerm['plate'], '京A99999');

      // Create closed-loop route directly
      final closedRoute = _decodeToolJson(
        await client.callTool(
          const CallToolRequest(
            name: 'create_route',
            arguments: {
              'name': '闭环测试线',
              'closed': true,
              'speed': 50,
              'waypoints': [
                {'latitude': 39.90, 'longitude': 116.40},
                {'latitude': 39.91, 'longitude': 116.41},
                {'latitude': 39.90, 'longitude': 116.42},
              ],
            },
          ),
        ),
      );
      final routeId = closedRoute['id'] as String;
      expect(closedRoute['isClosed'], isTrue);
      expect(closedRoute['pointCount'], 4);

      final gotRoute = _decodeToolJson(
        await client.callTool(
          CallToolRequest(
            name: 'get_route',
            arguments: {'id': routeId, 'includePoints': true},
          ),
        ),
      );
      expect((gotRoute['points'] as List), hasLength(4));

      // Plan closed-loop driving route and save
      final plannedRoute = _decodeToolJson(
        await client.callTool(
          const CallToolRequest(
            name: 'plan_driving_route',
            arguments: {
              'closed': true,
              'saveAsName': '规划闭环线',
              'waypoints': [
                {'latitude': 39.90, 'longitude': 116.40},
                {'latitude': 39.91, 'longitude': 116.41},
                {'latitude': 39.92, 'longitude': 116.40},
              ],
            },
          ),
        ),
      );
      expect(plannedRoute['saved'], isTrue);
      expect(plannedRoute['isClosed'], isTrue);
      expect(planner.seenWaypoints.single, hasLength(4));
      expect(
        planner.seenWaypoints.single.first,
        planner.seenWaypoints.single.last,
      );

      // Location & bit control (idempotent set/clear)
      final loc = _decodeToolJson(
        await client.callTool(
          CallToolRequest(
            name: 'set_location',
            arguments: {
              'terminalId': termId,
              'latitude': 39.915,
              'longitude': 116.404,
              'speed': 42.5,
            },
          ),
        ),
      );
      expect((loc['location'] as Map)['latitude'], closeTo(39.915, 1e-6));

      final alarmOn = _decodeToolJson(
        await client.callTool(
          CallToolRequest(
            name: 'set_alarm_bit',
            arguments: {'terminalId': termId, 'bit': 0, 'enabled': true},
          ),
        ),
      );
      expect(alarmOn['enabled'], isTrue);
      final alarmStillOn = _decodeToolJson(
        await client.callTool(
          CallToolRequest(
            name: 'set_alarm_bit',
            arguments: {'terminalId': termId, 'bit': 0, 'enabled': true},
          ),
        ),
      );
      expect(alarmStillOn['enabled'], isTrue);
      final alarmOff = _decodeToolJson(
        await client.callTool(
          CallToolRequest(
            name: 'set_alarm_bit',
            arguments: {'terminalId': termId, 'bit': 0, 'enabled': false},
          ),
        ),
      );
      expect(alarmOff['enabled'], isFalse);

      final statusBit = _decodeToolJson(
        await client.callTool(
          CallToolRequest(
            name: 'set_status_bit',
            arguments: {'terminalId': termId, 'bit': 19, 'enabled': true},
          ),
        ),
      );
      expect(statusBit['enabled'], isTrue);

      // Tasks & batch trips (autoStart: false keeps tests offline)
      final task = _decodeToolJson(
        await client.callTool(
          CallToolRequest(
            name: 'create_task',
            arguments: {
              'name': '回放任务',
              'terminalId': termId,
              'routeId': routeId,
              'loop': true,
            },
          ),
        ),
      );
      expect(task['loop'], isTrue);

      final batch = _decodeToolJson(
        await client.callTool(
          CallToolRequest(
            name: 'start_batch_trips',
            arguments: {
              'routeIds': [routeId],
              'count': 2,
              'platePattern': '测B%03d',
              'terminalIdPattern': 'B%06d',
              'phonePattern': '0139000%05d',
              'host': '127.0.0.1',
              'port': 7100,
              'autoStart': false,
            },
          ),
        ),
      );
      expect(batch['createdCount'], 2);
      expect(controller.tasks, hasLength(3));

      // Logs query & clear
      final logs = _decodeToolJson(
        await client.callTool(
          const CallToolRequest(name: 'query_logs', arguments: {'limit': 10}),
        ),
      );
      expect(logs['count'], 0);
      await client.callTool(
        const CallToolRequest(name: 'clear_logs', arguments: {}),
      );

      // Error handling
      final badMsgId = await client.callTool(
        CallToolRequest(
          name: 'send_message',
          arguments: {'terminalId': termId, 'messageId': 'zzzz'},
        ),
      );
      expect(badMsgId.isError, isTrue);

      final offlineSend = await client.callTool(
        CallToolRequest(
          name: 'send_message',
          arguments: {'terminalId': termId, 'messageId': '0x0002'},
        ),
      );
      expect(offlineSend.isError, isTrue);

      final missing = await client.callTool(
        const CallToolRequest(
          name: 'get_route',
          arguments: {'id': 'does-not-exist'},
        ),
      );
      expect(missing.isError, isTrue);

      await client.callTool(
        const CallToolRequest(name: 'stop_all_trips', arguments: {}),
      );
    },
  );

  test(
    'embedded MCP server enforces Bearer token when configured',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      final controller = SimulatorController(_MemRepo());
      await controller.load();
      final service = SimulatorMcpService(
        controller: controller,
        routePlanner: _FakePlanner(),
        portOverride: 0,
      );
      addTearDown(service.dispose);
      addTearDown(controller.dispose);

      const token = 'test-secret-bearer-token';
      await service.sync(const McpSettings(enabled: true, authToken: token));
      final url = service.endpointUrl!;

      // Unauthenticated request gets rejected.
      final httpClient = HttpClient();
      addTearDown(httpClient.close);
      final req = await httpClient.postUrl(Uri.parse(url));
      req.headers.contentType = ContentType.json;
      req.write(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'initialize',
          'params': {
            'protocolVersion': '2025-03-26',
            'capabilities': <String, Object?>{},
            'clientInfo': {'name': 'probe', 'version': '1.0'},
          },
        }),
      );
      final resp = await req.close();
      expect(resp.statusCode, HttpStatus.forbidden);
      await resp.drain<void>();

      // Wrong token gets rejected.
      final badReq = await httpClient.postUrl(Uri.parse(url));
      badReq.headers.contentType = ContentType.json;
      badReq.headers.set(HttpHeaders.authorizationHeader, 'Bearer wrong-token');
      badReq.write('{}');
      final badResp = await badReq.close();
      expect(badResp.statusCode, HttpStatus.forbidden);
      await badResp.drain<void>();

      // Valid token succeeds end-to-end.
      final client = await _connectClient(url, token: token);
      addTearDown(client.close);
      final status = _decodeToolJson(
        await client.callTool(
          const CallToolRequest(name: 'get_status', arguments: {}),
        ),
      );
      expect(status['terminalsCount'], 0);
    },
  );

  testWidgets('McpSettingsForm saves configuration and toggles token', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final zh = jsonDecode(File('assets/translations/zh.json').readAsStringSync())
        as Map<String, dynamic>;
    final en = jsonDecode(File('assets/translations/en.json').readAsStringSync())
        as Map<String, dynamic>;
    await EasyLocalization.ensureInitialized();

    final controller = SimulatorController(_MemRepo());
    await controller.load();
    final service = SimulatorMcpService(
      controller: controller,
      routePlanner: _FakePlanner(),
      portOverride: 0,
    );

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('zh'), Locale('en')],
        path: 'assets/translations',
        fallbackLocale: const Locale('zh'),
        startLocale: const Locale('zh'),
        assetLoader: _AssetLoader(zh, en),
        child: ProviderScope(
          overrides: [
            simulatorProvider.overrideWith((ref) => controller),
            simulatorMcpProvider.overrideWith((ref) => service),
          ],
          child: Builder(
            builder: (context) => ScreenUtilInit(
              designSize: const Size(1280, 900),
              builder: (_, _) => ShadApp(
                localizationsDelegates: context.localizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: McpSettingsForm(controller: controller),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(service.isRunning, isFalse);
    await tester.tap(find.text('启用本地 MCP 服务'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('generate-mcp-token')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save-mcp')));
    await tester.pumpAndSettle();

    expect(controller.workspace.mcp.enabled, isTrue);
    expect(controller.workspace.mcp.authToken, isNotEmpty);

    // Sync manually since test overrides simulatorMcpProvider directly.
    await tester.runAsync(() => service.sync(controller.workspace.mcp));
    await tester.pumpAndSettle();
    expect(service.isRunning, isTrue);
    expect(find.text('运行中'), findsOneWidget);
  });
}
