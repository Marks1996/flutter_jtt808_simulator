import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_jtt808_simulator/src/features/simulator/data/maps/map_coordinates.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/providers/route_planning_provider.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/providers/simulator_provider.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/screens/simulator_screen.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/widgets/route_planning_map.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/widgets/sim_ui.dart';

late Map<String, dynamic> _zh;
late Map<String, dynamic> _en;

class _AssetLoader extends AssetLoader {
  const _AssetLoader();
  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      locale.languageCode == 'en' ? _en : _zh;
}

class _MemRepo implements SimulatorRepository {
  _MemRepo([SimulatorWorkspace? initial])
    : value = initial ?? SimulatorWorkspace();
  SimulatorWorkspace value;
  @override
  Future<SimulatorWorkspace> load() async => value;
  @override
  Future<void> save(SimulatorWorkspace workspace) async => value = workspace;
}

Future<SimulatorController> _pumpApp(
  WidgetTester tester, {
  SimulatorWorkspace? workspace,
  LatLng? currentLocation,
  Size size = const Size(1280, 900),
  double textScale = 1.0,
  EdgeInsets viewInsets = EdgeInsets.zero,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.view.viewInsets = FakeViewPadding(
    left: viewInsets.left,
    top: viewInsets.top,
    right: viewInsets.right,
    bottom: viewInsets.bottom,
  );
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);

  final controller = SimulatorController(_MemRepo(workspace));
  await controller.load();

  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('zh'), Locale('en')],
      path: 'assets/translations',
      fallbackLocale: const Locale('zh'),
      startLocale: const Locale('zh'),
      assetLoader: const _AssetLoader(),
      child: ProviderScope(
        overrides: [
          simulatorProvider.overrideWith((ref) => controller),
          currentLocationProvider.overrideWithValue(
            () async => currentLocation,
          ),
        ],
        child: Builder(
          builder: (context) => ScreenUtilInit(
            designSize: const Size(1280, 900),
            builder: (_, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
              ),
              child: ShadApp(
                localizationsDelegates: context.localizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                theme: ShadThemeData(
                  brightness: Brightness.light,
                  colorScheme: const ShadSlateColorScheme.light(),
                ),
                home: const SimulatorScreen(),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    _zh =
        jsonDecode(File('assets/translations/zh.json').readAsStringSync())
            as Map<String, dynamic>;
    _en =
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>;
    await EasyLocalization.ensureInitialized();
  });

  testWidgets(
    'refactored navigation matches jtt808-simulator workflow: routes -> start trip -> batch -> live monitor',
    (tester) async {
      final controller = await _pumpApp(
        tester,
        workspace: SimulatorWorkspace(
          basemap: const BasemapSettings(enabled: false),
        ),
      );

      // 侧边栏 6 项：线路管理、终端管理、创建行程、压力测试、实时监控、设置
      expect(find.byKey(const ValueKey('nav-routes')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-terminals')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-trip_create')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-batch_trips')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-monitor')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-settings')), findsOneWidget);

      // 空线路页点击“一键导入示例线路”
      await tester.tap(find.byKey(const ValueKey('routes-empty-sample')));
      await tester.pumpAndSettle();
      expect(controller.routes, hasLength(1));

      // 从线路卡片点击“启动行程”，直接预选线路并进入创建行程页
      await tester.tap(
        find.byKey(ValueKey('route-start-trip-${controller.routes.first.id}')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('trip-start-btn')), findsOneWidget);

      // 切到压力测试页批量创建 3 台车
      await tester.tap(find.byKey(const ValueKey('nav-batch_trips')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('batch-count')), '3');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch-start-btn')));
      await tester.pumpAndSettle();

      // 批量创建后自动进入实时行程监控列表
      expect(controller.tasks, hasLength(3));
      expect(
        find.byKey(ValueKey('monitor-row-${controller.tasks.first.id}')),
        findsOneWidget,
      );

      // 点进单车实时监控详情页，验证 3 区面板及 32 位报警/状态位实时切换
      final firstTask = controller.tasks.first;
      await tester.tap(find.byKey(ValueKey('monitor-open-${firstTask.id}')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('monitor-detail-${firstTask.id}')),
        findsOneWidget,
      );
      final toolbarRect = tester.getRect(
        find.byKey(const ValueKey('monitor-top-toolbar')),
      );
      final drawerRect = tester.getRect(
        find.byKey(const ValueKey('monitor-floating-drawer')),
      );
      expect(toolbarRect.bottom, lessThanOrEqualTo(drawerRect.top));
      // 等待批量创建成功 Toast 消散，避免遮挡抽屉按钮
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // 在「报文」Tab 展开自定义报文面板，校验自动组帧与原始 HEX 模式切换
      await tester.tap(find.byKey(const ValueKey('custom-packet-section')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('custom-packet-msg-id')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('custom-packet-body-hex')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ShadButton>(find.descendant(
              of: find.byKey(const ValueKey('custom-packet-send')),
              matching: find.byType(ShadButton),
            ))
            .enabled,
        isFalse,
      );
      await tester.tap(find.byKey(const ValueKey('packet-mode-raw')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('custom-packet-raw-hex')), findsOneWidget);

      // 切换到右侧悬浮抽屉的「报警标志位」Tab（独立滚动，不与地图冲突）
      await tester.tap(find.text('报警标志位'));
      await tester.pumpAndSettle();

      final drawerScroll = find.descendant(
        of: find.byKey(const ValueKey('monitor-flags-scroll')),
        matching: find.byType(Scrollable),
      );

      // 置位第 0 位报警
      final alarm0 = find.byKey(const ValueKey('alarm-bit-0'));
      await tester.tap(alarm0);
      await tester.pumpAndSettle();
      expect(controller.runtime(firstTask.terminalId).location.alarm & 1, 1);

      // 在抽屉内滚动到第 31 位报警（非法开门报警）并置位
      final alarm31 = find.byKey(const ValueKey('alarm-bit-31'));
      await tester.scrollUntilVisible(
        alarm31,
        240,
        scrollable: drawerScroll,
      );
      await tester.ensureVisible(alarm31);
      await tester.pumpAndSettle();
      await tester.tap(alarm31);
      await tester.pumpAndSettle();
      expect(
        controller.runtime(firstTask.terminalId).location.alarm & (1 << 31),
        1 << 31,
      );

      // 滚回抽屉顶部并切换到状态位 Tab，置位 bit 19（北斗定位）
      final statusTab = find.text('车辆状态位 (32)');
      await tester.scrollUntilVisible(
        statusTab,
        -240,
        scrollable: drawerScroll,
      );
      await tester.ensureVisible(statusTab);
      await tester.pumpAndSettle();
      await tester.tap(statusTab);
      await tester.pumpAndSettle();
      final status19 = find.byKey(const ValueKey('status-bit-19'));
      await tester.scrollUntilVisible(
        status19,
        240,
        scrollable: drawerScroll,
      );
      await tester.ensureVisible(status19);
      await tester.pumpAndSettle();
      await tester.tap(status19);
      await tester.pumpAndSettle();
      expect(
        controller.runtime(firstTask.terminalId).location.status & (1 << 19),
        1 << 19,
      );

      await controller.stopAllTrips();
    },
  );

  testWidgets(
    'full-screen route builder centers on geolocator user location and saves direct polyline',
    (tester) async {
      const shanghaiWgs84 = LatLng(31.2304, 121.4737);
      final controller = await _pumpApp(
        tester,
        workspace: SimulatorWorkspace(
          basemap: const BasemapSettings(enabled: false),
        ),
        currentLocation: shanghaiWgs84,
      );

      await tester.tap(find.byKey(const ValueKey('create-route')));
      await tester.pumpAndSettle();

      // 已进入全屏地图建线页（非弹窗）
      expect(find.byKey(const ValueKey('route-builder-page')), findsOneWidget);
      expect(find.byKey(const ValueKey('user-location-marker')), findsOneWidget);

      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      final expected = basemapCoordinates(
        shanghaiWgs84,
        const BasemapSettings(enabled: false),
      );
      expect(
        map.mapController!.camera.center.latitude,
        closeTo(expected.latitude, 1e-4),
      );
      expect(
        map.mapController!.camera.center.longitude,
        closeTo(expected.longitude, 1e-4),
      );

      // 在全屏地图上点选 2 个点并直接保存
      await tester.enterText(find.byKey(const ValueKey('route-name')), '上海测试线');
      final mapFinder = find.byType(FlutterMap);
      final topLeft = tester.getTopLeft(mapFinder);
      await tester.tapAt(topLeft + const Offset(180, 180));
      await tester.pumpAndSettle();
      await tester.tapAt(topLeft + const Offset(320, 260));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('save-route')));
      await tester.pumpAndSettle();

      expect(controller.routes, hasLength(1));
      expect(controller.routes.first.name, '上海测试线');
      expect(controller.routes.first.points, hasLength(2));
    },
  );

  testWidgets(
    'full-screen route builder creates, reopens, and opens a closed-loop route',
    (tester) async {
      final controller = await _pumpApp(
        tester,
        workspace: SimulatorWorkspace(
          basemap: const BasemapSettings(enabled: false),
        ),
        currentLocation: const LatLng(39.9042, 116.4074),
      );

      await tester.tap(find.byKey(const ValueKey('create-route')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('route-name')), '北京闭环线');
      final mapFinder = find.byType(FlutterMap);
      final topLeft = tester.getTopLeft(mapFinder);
      await tester.tapAt(topLeft + const Offset(180, 180));
      await tester.pumpAndSettle();
      await tester.tapAt(topLeft + const Offset(340, 180));
      await tester.pumpAndSettle();
      await tester.tapAt(topLeft + const Offset(260, 320));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('toggle-closed-loop')));
      await tester.pumpAndSettle();

      var planningMap = tester.widget<RoutePlanningMap>(
        find.byType(RoutePlanningMap),
      );
      expect(planningMap.closed, isTrue);
      expect(planningMap.waypoints, hasLength(3));
      final polyline = tester
          .widget<PolylineLayer>(find.byType(PolylineLayer))
          .polylines
          .single;
      expect(polyline.points, hasLength(4));
      expect(polyline.points.first, polyline.points.last);

      await tester.tap(find.byKey(const ValueKey('save-route')));
      await tester.pumpAndSettle();

      final saved = controller.routes.single;
      expect(saved.name, '北京闭环线');
      expect(saved.points, hasLength(4));
      expect(saved.points.first.latitude, closeTo(saved.points.last.latitude, 1e-6));
      expect(saved.points.first.longitude, closeTo(saved.points.last.longitude, 1e-6));
      expect(saved.distanceKm, greaterThan(0));

      // Reopen the closed loop: 3 unique pins with closed-loop enabled.
      final editLabel = (_zh['sim'] as Map<String, dynamic>)['edit_route'] as String;
      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey('route-card-${saved.id}')),
          matching: find.text(editLabel),
        ),
      );
      await tester.pumpAndSettle();

      planningMap = tester.widget<RoutePlanningMap>(
        find.byType(RoutePlanningMap),
      );
      expect(planningMap.closed, isTrue);
      expect(planningMap.waypoints, hasLength(3));

      // Toggle off and save as an open polyline.
      await tester.tap(find.byKey(const ValueKey('toggle-closed-loop')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('save-route')));
      await tester.pumpAndSettle();

      expect(controller.routes.single.points, hasLength(3));
    },
  );

  testWidgets(
    'terminals page and trip create page reuse saved devices and support quick creation',
    (tester) async {
      final seededRoute = RouteCsv.parse(
        RouteCsv.example,
        id: 'r-1',
        name: '测试线路',
      );
      const savedTerminal = TerminalConfig(
        id: 't-1',
        name: '主力测试车',
        host: '10.0.0.8',
        port: 7200,
        phone: '013800138888',
        province: 11,
        city: 100,
        manufacturer: 'ACME1',
        model: 'M808',
        terminalId: 'DEV0001',
        plate: '京B12345',
        plateColor: 2,
        authCode: 'AUTH-KEEP',
      );
      final controller = await _pumpApp(
        tester,
        workspace: SimulatorWorkspace(
          routes: [seededRoute],
          terminals: const [savedTerminal],
          basemap: const BasemapSettings(enabled: false),
        ),
      );

      // Navigate to terminals list and confirm saved device is listed.
      await tester.tap(find.byKey(const ValueKey('nav-terminals')));
      await tester.pumpAndSettle();
      expect(find.text('主力测试车'), findsOneWidget);

      // Go to trip create and select the saved device.
      await tester.tap(find.byKey(const ValueKey('nav-trip_create')));
      await tester.pumpAndSettle();

      String fieldText(String key) => tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text;

      await tester.tap(find.byKey(const ValueKey('trip-terminal-select')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('京B12345 · 013800138888 · 10.0.0.8:7200').last,
      );
      await tester.pumpAndSettle();
      expect(fieldText('trip-plate'), savedTerminal.plate);
      expect(fieldText('trip-phone'), savedTerminal.phone);
      expect(fieldText('trip-host'), savedTerminal.host);
      expect(fieldText('trip-port'), '${savedTerminal.port}');

      // Quick-create a new device directly from trip create.
      await tester.tap(find.byKey(const ValueKey('trip-quick-create-terminal')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('terminal-name')),
        '沪C快捷车',
      );
      await tester.tap(find.byKey(const ValueKey('save-terminal')));
      await tester.pumpAndSettle();

      expect(controller.terminals, hasLength(2));
      final quickCreated = controller.terminals.last;
      expect(quickCreated.name, '沪C快捷车');
      expect(fieldText('trip-phone'), quickCreated.phone);

      // Reusing savedTerminal preserves authCode, manufacturer, province, city, plateColor.
      await controller.startTrip(
        routeId: seededRoute.id,
        existingTerminalId: savedTerminal.id,
        plate: savedTerminal.plate,
        terminalIdCode: savedTerminal.terminalId,
        phone: savedTerminal.phone,
        host: savedTerminal.host,
        port: savedTerminal.port,
        autoStart: false,
      );
      final updated = controller.terminal(savedTerminal.id);
      expect(updated.name, '主力测试车');
      expect(updated.authCode, 'AUTH-KEEP');
      expect(updated.manufacturer, 'ACME1');
      expect(updated.province, 11);
      expect(updated.city, 100);
      expect(updated.plateColor, 2);
      expect(controller.terminals, hasLength(2));
    },
  );

  testWidgets('deleting a trip in monitor keeps the terminal device', (
    tester,
  ) async {
    final seededRoute = RouteCsv.parse(
      RouteCsv.example,
      id: 'r-del',
      name: '保留设备线路',
    );
    const seededTerminal = TerminalConfig(
      id: 't-del',
      name: '需保留的设备',
      host: '127.0.0.1',
      port: 7100,
      phone: '013800138099',
      terminalId: 'KEEP001',
      plate: '京A99999',
    );
    const seededTask = DriveTask(
      id: 'task-del',
      name: '待删除行程',
      terminalId: 't-del',
      routeId: 'r-del',
    );

    final controller = await _pumpApp(
      tester,
      workspace: SimulatorWorkspace(
        routes: [seededRoute],
        terminals: const [seededTerminal],
        tasks: const [seededTask],
        basemap: const BasemapSettings(enabled: false),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('nav-monitor')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('monitor-delete-task-del')));
    await tester.pumpAndSettle();
    // Confirm deletion dialog.
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(controller.tasks, isEmpty);
    expect(controller.terminals, hasLength(1));
    expect(controller.terminals.single.id, 't-del');
  });

  testWidgets('mobile viewport renders all primary pages without overflow', (
    tester,
  ) async {
    final seededRoute = RouteCsv.parse(
      RouteCsv.example,
      id: 'r-m1',
      name: '移动端测试线路',
    );
    const seededTerminal = TerminalConfig(
      id: 't-m1',
      name: '移动测试车-001',
      host: '127.0.0.1',
      port: 7100,
      phone: '013800138001',
      terminalId: 'MOB0001',
      plate: '京A88888',
    );
    const seededTask = DriveTask(
      id: 'task-m1',
      name: '移动行程',
      terminalId: 't-m1',
      routeId: 'r-m1',
    );

    await _pumpApp(
      tester,
      size: const Size(320, 720),
      workspace: SimulatorWorkspace(
        routes: [seededRoute],
        terminals: const [seededTerminal],
        tasks: const [seededTask],
        basemap: const BasemapSettings(enabled: false),
      ),
    );

    // Bottom navigation is shown on narrow screens.
    expect(find.byKey(const ValueKey('sim-bottom-navigation')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 1. Route builder on mobile.
    await tester.tap(find.byKey(const ValueKey('create-route')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('route-builder-page')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('route-builder-back')));
    await tester.pumpAndSettle();

    // 2. Terminals page uses compact rows (no table overflow).
    await tester.tap(find.byKey(const ValueKey('nav-terminals')));
    await tester.pumpAndSettle();
    expect(find.text('移动测试车-001'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 3. Trip create page on mobile.
    await tester.tap(find.byKey(const ValueKey('nav-trip_create')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('trip-terminal-select')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 4. Batch trips page on mobile.
    await tester.tap(find.byKey(const ValueKey('nav-batch_trips')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('batch-start-btn')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 5. Monitor list and detail (with bottom-docked drawer) on mobile.
    await tester.tap(find.byKey(const ValueKey('nav-monitor')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('monitor-row-task-m1')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('monitor-open-task-m1')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('monitor-detail-task-m1')),
      findsOneWidget,
    );
    final toolbarRect = tester.getRect(
      find.byKey(const ValueKey('monitor-top-toolbar')),
    );
    final drawerRect = tester.getRect(
      find.byKey(const ValueKey('monitor-floating-drawer')),
    );
    expect(drawerRect.top, greaterThanOrEqualTo(toolbarRect.bottom));
    expect(tester.takeException(), isNull);

    // 6. Settings page on mobile.
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'mobile adaptation handles 320x568, text scaling, keyboard insets, and landscape',
    (tester) async {
      final seededRoute = RouteCsv.parse(
        RouteCsv.example,
        id: 'r-m2',
        name: '窄屏路线',
      );
      const seededTerminal = TerminalConfig(
        id: 't-m2',
        name: '小屏测试车',
        host: '127.0.0.1',
        port: 7100,
        phone: '013800138002',
        terminalId: 'MOB0002',
        plate: '沪A66666',
      );
      const seededTask = DriveTask(
        id: 'task-m2',
        name: '小屏行程',
        terminalId: 't-m2',
        routeId: 'r-m2',
      );
      final workspace = SimulatorWorkspace(
        routes: [seededRoute],
        terminals: const [seededTerminal],
        tasks: const [seededTask],
        basemap: const BasemapSettings(enabled: false),
      );

      // A. Small phone 320x568: route preview dialog, terminal row tap, monitor tabs & expansions.
      await _pumpApp(tester, size: const Size(320, 568), workspace: workspace);
      await tester.tap(find.byKey(const ValueKey('route-card-select-r-m2')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Tapping compact terminal row opens trip create with that device preselected.
      await tester.tap(find.byKey(const ValueKey('nav-terminals')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('小屏测试车'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('trip-start-btn')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Quick-create dialog fits on 320x568.
      await tester.tap(find.byKey(const ValueKey('trip-quick-create-terminal')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('dialog-close')));
      await tester.pumpAndSettle();

      // Monitor detail drawer tabs (logs + custom packet, flags, 1078 manual push).
      await tester.tap(find.byKey(const ValueKey('nav-monitor')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('monitor-open-task-m2')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('发送自定义报文'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('发送自定义报文'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('报警标志位'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('1078'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(ValueKey('video-manual-${seededTerminal.id}')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('video-manual-${seededTerminal.id}')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // B. Standard phone with OS text scale 1.3x.
      await _pumpApp(
        tester,
        size: const Size(390, 844),
        textScale: 1.3,
        workspace: workspace,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('nav-settings')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('nav-monitor')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('monitor-open-task-m2')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // C. Phone with soft keyboard open (bottom viewInset 300px).
      await _pumpApp(
        tester,
        size: const Size(390, 844),
        viewInsets: const EdgeInsets.only(bottom: 300),
        workspace: workspace,
      );
      await tester.tap(find.byKey(const ValueKey('nav-routes')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('create-route')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('route-builder-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nav-monitor')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('monitor-open-task-m2')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // D. Landscape phone 812x375 (shows navigation rail cleanly).
      await _pumpApp(tester, size: const Size(812, 375), workspace: workspace);
      expect(find.byKey(const ValueKey('sim-navigation-rail')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('nav-monitor')));
      await tester.pumpAndSettle();
      final openTaskD = find.byKey(const ValueKey('monitor-open-task-m2'));
      if (openTaskD.evaluate().isNotEmpty) {
        await tester.tap(openTaskD);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    },
  );
}
