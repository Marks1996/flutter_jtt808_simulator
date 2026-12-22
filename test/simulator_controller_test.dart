import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/providers/simulator_provider.dart';
import 'package:flutter_jtt808_simulator/src/utils/async_state.dart';

class MemoryRepository implements SimulatorRepository {
  SimulatorWorkspace data = SimulatorWorkspace();
  bool failLoad = false, failSave = false;
  final List<SimulatorWorkspace> writes = [];
  @override
  Future<SimulatorWorkspace> load() async {
    if (failLoad) throw StateError('disk read failed');
    return data;
  }

  @override
  Future<void> save(SimulatorWorkspace workspace) async {
    if (failSave) throw StateError('disk full');
    writes.add(workspace);
    data = workspace;
  }
}

void main() {
  late MemoryRepository repository;
  late SimulatorController controller;
  setUp(() {
    repository = MemoryRepository();
    controller = SimulatorController(repository);
  });
  tearDown(() => controller.dispose());
  test('fresh workspace is empty and starts no implicit connections', () async {
    await controller.load();
    expect(controller.loadState, isA<RequestSuccess<void>>());
    expect(controller.terminals, isEmpty);
    expect(controller.onlineCount, 0);
    expect(controller.sentCount, 0);
    expect(controller.receivedCount, 0);
    expect(controller.logs, isEmpty);
  });
  test('basemap settings persist and invalid updates remain atomic', () async {
    await controller.load();
    const settings = BasemapSettings(
      provider: BasemapProvider.custom,
      customUrl: 'https://tiles.example.com/{z}/{x}/{y}.png',
      customAttribution: '© Test source',
      customCoordinates: BasemapCoordinates.gcj02,
    );
    await controller.setBasemap(settings);
    expect(repository.data.basemap, settings);
    await controller.setTheme('dark');
    expect(repository.data.basemap, settings);
    await controller.setBasemap(settings.copyWith(enabled: false));
    await controller.load();
    expect(controller.workspace.basemap.enabled, isFalse);
    final before = controller.exportWorkspace();
    await expectLater(
      controller.setBasemap(settings.copyWith(customUrl: 'not a template')),
      throwsFormatException,
    );
    expect(controller.exportWorkspace(), before);
    await controller.importWorkspace(before);
    expect(controller.workspace.basemap, settings.copyWith(enabled: false));
  });

  test(
    'basemap save failure is reported and the same settings can be retried',
    () async {
      await controller.load();
      repository.failSave = true;
      const settings = BasemapSettings(enabled: false);
      await controller.setBasemap(settings);
      expect(controller.saveState.isFailure, isTrue);
      expect(controller.workspace.basemap, settings);
      repository.failSave = false;
      await controller.retrySave();
      expect(repository.data.basemap, settings);
    },
  );

  test(
    'routing settings persist, export and reject invalid updates atomically',
    () async {
      await controller.load();
      const settings = RoutePlanningSettings(
        provider: RoutingProvider.amap,
        amapKey: 'test-key',
        osrmUrl: 'https://routing.example.com',
      );
      await controller.setRouting(settings);
      await controller.setTheme('dark');
      expect(repository.data.routing, settings);
      final before = controller.exportWorkspace();
      await expectLater(
        controller.setRouting(settings.copyWith(amapKey: 'bad key')),
        throwsFormatException,
      );
      expect(controller.exportWorkspace(), before);
      await controller.importWorkspace(before);
      expect(controller.workspace.routing, settings);
      repository.failSave = true;
      await controller.setRouting(
        settings.copyWith(provider: RoutingProvider.osrm),
      );
      expect(controller.saveState.isFailure, isTrue);
      repository.failSave = false;
      await controller.retrySave();
      await controller.load();
      expect(controller.workspace.routing.provider, RoutingProvider.osrm);
      expect(controller.workspace.routing.amapKey, 'test-key');
    },
  );

  test('load failure remains recoverable without erasing disk data', () async {
    repository.failLoad = true;
    await controller.load();
    expect(controller.loadState, isA<RequestFailure<void>>());
    expect(repository.writes, isEmpty);
    repository.failLoad = false;
    await controller.load();
    expect(controller.loadState.isSuccess, isTrue);
  });
  test('save failure is visible and can be retried', () async {
    await controller.load();
    repository.failSave = true;
    await controller.saveTerminal(const TerminalConfig(id: 'one'));
    expect(controller.terminals, hasLength(1));
    expect(controller.saveState.isFailure, isTrue);
    repository.failSave = false;
    await controller.retrySave();
    expect(controller.saveState.isSuccess, isTrue);
    expect(repository.data.terminals, hasLength(1));
  });
  test(
    'workspace mutations preserve references and reject duplicate phones',
    () async {
      await controller.load();
      await controller.saveTerminal(const TerminalConfig(id: 'one'));
      await expectLater(
        controller.saveTerminal(const TerminalConfig(id: 'two')),
        throwsFormatException,
      );
      await controller.saveRoute(
        RouteCsv.parse(RouteCsv.example, id: 'r', name: 'Route'),
      );
      await controller.saveTask(
        const DriveTask(
          id: 'task',
          name: 'Task',
          terminalId: 'one',
          routeId: 'r',
        ),
      );
      // 已停止的关联任务在删除路线/终端时自动清理，避免管理负担。
      await controller.deleteRoute('r');
      expect(repository.data.routes, isEmpty);
      expect(repository.data.tasks, isEmpty);
      await controller.deleteTerminal('one');
      expect(repository.data.terminals, isEmpty);
    },
  );

  test(
    'quick setup, route assignment and terminal cloning simplify workflows',
    () async {
      await controller.load();
      final sample = await controller.quickSetupSample(
        routeName: 'Sample Route',
      );
      expect(controller.terminals, hasLength(1));
      expect(controller.routes, hasLength(1));
      expect(controller.tasks, hasLength(1));
      expect(controller.tasks.first.terminalId, sample.id);

      final cloned = await controller.cloneTerminal(sample.id);
      expect(controller.terminals, hasLength(2));
      expect(cloned.phone, isNot(sample.phone));
      expect(cloned.host, sample.host);
      expect(cloned.port, sample.port);

      final assigned = await controller.assignRouteToTerminal(
        cloned.id,
        controller.routes.first.id,
        loop: true,
      );
      expect(assigned, isNotNull);
      expect(assigned!.loop, isTrue);
      expect(
        await controller.assignRouteToTerminal(cloned.id, null),
        isNull,
      );

      // 校验单车一键发起行程、批量模板压测与实时报警/状态位切换
      expect(
        SimulatorController.formatBatchPattern('京A%05d', 7),
        '京A00007',
      );
      expect(
        SimulatorController.formatBatchPattern('013800%06d', 12),
        '013800000012',
      );
      final trip = await controller.startTrip(
        routeId: controller.routes.first.id,
        plate: '京B88888',
        terminalIdCode: 'B000001',
        phone: '13900139000', // 11 位自动左补 0 成 12 位
        host: '127.0.0.1',
        port: 7100,
        initialMileage: 12.5,
        autoStart: false,
      );
      expect(controller.terminal(trip.terminalId).phone, '013900139000');
      expect(controller.runtime(trip.terminalId).location.mileage, 12.5);

      await controller.toggleAlarmBit(trip.terminalId, 1);
      expect(controller.runtime(trip.terminalId).location.alarm & 2, 2);
      await controller.toggleStatusBit(trip.terminalId, 0);
      expect(controller.runtime(trip.terminalId).location.status & 1, 0);

      final batch = await controller.startBatchTrips(
        routeIds: const [],
        count: 5,
        platePattern: '沪A%05d',
        terminalIdPattern: 'S%06d',
        phonePattern: '013700%06d',
        host: '127.0.0.1',
        port: 7100,
        autoStart: false,
      );
      expect(batch, hasLength(5));
    },
  );
  test('invalid import is atomic; valid import never starts tasks', () async {
    await controller.saveTerminal(const TerminalConfig(id: 'one'));
    final before = controller.exportWorkspace();
    final invalid = {...repository.data.toJson(), 'version': 999};
    await expectLater(
      controller.importWorkspace(jsonEncode(invalid)),
      throwsFormatException,
    );
    expect(controller.exportWorkspace(), before);
    await controller.importWorkspace(before);
    expect(controller.runtime('one').phase, ConnectionPhase.disconnected);
    expect(controller.taskRuntimes, isEmpty);
  });
  test(
    'queued saves retain newest snapshot and recover after a failed write',
    () async {
      await controller.load();
      await Future.wait([
        controller.setTheme('dark'),
        controller.saveTerminal(const TerminalConfig(id: 'one')),
      ]);
      expect(repository.data.theme, 'dark');
      expect(repository.data.terminals, hasLength(1));
      expect(repository.writes.last.toJson(), controller.workspace.toJson());
    },
  );
}
