import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:geolocator/geolocator.dart';
import '../../../../services/location_service.dart';
import '../../../../services/mobile_camera_h264_service.dart';
import '../../../../utils/async_state.dart';
import '../../../../utils/failure.dart';
import '../../data/hive_simulator_repository.dart';
import '../../data/protocol/jt1078_streamer.dart';
import '../../data/protocol/jt808_client.dart';
import '../../data/protocol/jt808_codec.dart';
import '../../domain/route_player.dart';
import '../../domain/simulator_models.dart';
import '../../domain/simulator_repository.dart';

export '../../domain/simulator_models.dart';
export '../../domain/simulator_repository.dart';
export '../../domain/route_player.dart';

final simulatorProvider = ChangeNotifierProvider<SimulatorController>(
  (ref) => SimulatorController(HiveSimulatorRepository())..load(),
);

enum TaskPhase { stopped, running, paused, completed }

class TerminalRuntime {
  ConnectionPhase phase = ConnectionPhase.disconnected;
  String details = '';
  LocationFix location = const LocationFix();
  int sent = 0, received = 0;
  DateTime? lastSent;
  Map<int, List<int>> parameters = {};
  List<VideoStreamSnapshot> videoStreams = const [];
  String? customH264Name;
  Uint8List? customH264Bytes;
  bool mobileGpsActive = false;
  bool mobileCameraActive = false;
  int mobileCameraFrames = 0;
  bool get busy =>
      phase != ConnectionPhase.disconnected && phase != ConnectionPhase.failed;
}

class TaskRuntime {
  TaskRuntime(this.player, {this.mileageOffset = 0});
  final RoutePlayer player;
  final double mileageOffset;
  final Stopwatch clock = Stopwatch();
  TaskPhase phase = TaskPhase.stopped;
}

class SimulatorController extends ChangeNotifier {
  SimulatorController(
    this.repository, {
    this.livePositionStreamFactory,
    MobileCameraH264Source? cameraSource,
  }) : _cameraSource = cameraSource ?? MobileCameraH264Service.instance;
  final SimulatorRepository repository;
  final Stream<Position> Function()? livePositionStreamFactory;
  final MobileCameraH264Source _cameraSource;
  final Map<String, StreamSubscription<Position>> _mobileGpsSubs = {};
  StreamSubscription<EncodedH264Frame>? _mobileCameraSub;
  String? _mobileCameraTerminalId;
  bool get isMobileCameraSupported => _cameraSource.isSupported;
  SimulatorWorkspace _workspace = SimulatorWorkspace();
  RequestState<void> loadState = const RequestInitial();
  RequestState<void> saveState = const RequestInitial();
  SimulatorWorkspace get workspace => _workspace;
  List<TerminalConfig> get terminals => _workspace.terminals;
  List<DriveRoute> get routes => _workspace.routes;
  List<DriveTask> get tasks => _workspace.tasks;
  final Map<String, TerminalRuntime> _runtimes = {};
  final Map<String, TaskRuntime> taskRuntimes = {};
  final Map<String, Jt808Client> _clients = {};
  final Map<String, StreamSubscription<ClientEvent>> _subscriptions = {};
  final Map<String, int> _epochs = {};
  final List<ProtocolLog> _logs = [];
  List<ProtocolLog> get logs => List.unmodifiable(_logs);
  static const logLimit = 2000;
  int get onlineCount =>
      _runtimes.values.where((r) => r.phase == ConnectionPhase.online).length;
  int get sentCount => _runtimes.values.fold(0, (total, r) => total + r.sent);
  int get receivedCount =>
      _runtimes.values.fold(0, (total, r) => total + r.received);
  int get runningCount =>
      taskRuntimes.values.where((r) => r.phase == TaskPhase.running).length;
  bool _disposed = false;
  Future<void> _writes = Future.value();
  int _id = 0;
  String newId() => '${DateTime.now().microsecondsSinceEpoch}-${_id++}';
  TerminalRuntime runtime(String id) =>
      _runtimes.putIfAbsent(id, TerminalRuntime.new);
  TerminalConfig terminal(String id) => terminals.firstWhere((t) => t.id == id);
  DriveRoute route(String id) => routes.firstWhere((t) => t.id == id);

  Future<void> load() async {
    loadState = const RequestLoading();
    _changed();
    try {
      _workspace = await repository.load();
      for (final t in terminals) {
        runtime(t.id);
      }
      loadState = const RequestSuccess(null);
    } catch (error) {
      loadState = RequestFailure(
        CacheFailure('workspace_load_failed', error: error),
      );
    }
    _changed();
  }

  Future<void> _commit(SimulatorWorkspace next) async {
    _workspace = next;
    saveState = const RequestLoading();
    _changed();
    final snapshot = next;
    final write = _writes.then((_) => repository.save(snapshot));
    // The queue recovers after a failed disk write; the operation still reports it.
    _writes = write.catchError((Object _) {});
    try {
      await write;
      saveState = const RequestSuccess(null);
    } catch (error) {
      saveState = RequestFailure(
        CacheFailure('workspace_save_failed', error: error),
      );
    }
    _changed();
  }

  Future<void> retrySave() => _commit(_workspace);
  Future<void> setTheme(String theme) async {
    if (!['light', 'dark', 'system'].contains(theme)) {
      throw const FormatException('invalid_theme');
    }
    await _commit(_workspace.copyWith(theme: theme));
  }

  Future<void> setBasemap(BasemapSettings settings) async {
    if (settings.validationKey case final key?) throw FormatException(key);
    await _commit(_workspace.copyWith(basemap: settings));
  }

  Future<void> setRouting(RoutePlanningSettings settings) async {
    if (settings.validationKey case final key?) throw FormatException(key);
    await _commit(_workspace.copyWith(routing: settings));
  }

  Future<void> setMcp(McpSettings settings) async {
    if (settings.validationKey case final key?) throw FormatException(key);
    await _commit(_workspace.copyWith(mcp: settings));
  }

  Future<void> saveTerminal(TerminalConfig config) async {
    if (config.validationKey case final key?) throw FormatException(key);
    if (runtime(config.id).busy) {
      throw const FormatException('disconnect_before_edit');
    }
    if (terminals.any((t) => t.id != config.id && t.phone == config.phone)) {
      throw const FormatException('duplicate_phone');
    }
    final list = [...terminals];
    final index = list.indexWhere((t) => t.id == config.id);
    if (index < 0) {
      list.add(config);
    } else {
      list[index] = config;
    }
    await _release(config.id);
    await _commit(_workspace.copyWith(terminals: list));
  }

  Future<void> deleteTerminal(String id) async {
    await disconnect(id);
    await _release(id);
    final relatedTasks = tasks.where((t) => t.terminalId == id).toList();
    for (final task in relatedTasks) {
      stopTask(task.id);
      taskRuntimes.remove(task.id);
    }
    _runtimes.remove(id);
    await _commit(
      _workspace.copyWith(
        terminals: terminals.where((t) => t.id != id).toList(),
        tasks: tasks.where((t) => t.terminalId != id).toList(),
      ),
    );
  }

  /// 快速克隆一台终端，自动递增手机号、名称与终端编号，便于多车联调。
  Future<TerminalConfig> cloneTerminal(String sourceId) async {
    final source = terminal(sourceId);
    final existingPhones = terminals.map((t) => t.phone).toSet();
    var phoneNum = int.tryParse(source.phone) ?? 13800138000;
    String nextPhone;
    do {
      phoneNum++;
      nextPhone = phoneNum.toString().padLeft(12, '0');
      if (nextPhone.length > 12) {
        nextPhone = nextPhone.substring(nextPhone.length - 12);
      }
    } while (existingPhones.contains(nextPhone));

    final seq = terminals.length + 1;
    final nextTerminalId = seq.toString().padLeft(7, '0');
    final nextConfig = TerminalConfig(
      id: newId(),
      name: '${source.name}-$seq',
      host: source.host,
      port: source.port,
      phone: nextPhone,
      province: source.province,
      city: source.city,
      manufacturer: source.manufacturer,
      model: source.model,
      terminalId: nextTerminalId.length > 7
          ? nextTerminalId.substring(nextTerminalId.length - 7)
          : nextTerminalId,
      plate: 'TEST${seq.toString().padLeft(3, '0')}',
      plateColor: source.plateColor,
      authCode: '',
      heartbeatSeconds: source.heartbeatSeconds,
      locationIntervalSeconds: source.locationIntervalSeconds,
      autoReconnect: source.autoReconnect,
    );
    await saveTerminal(nextConfig);
    return nextConfig;
  }

  /// 为当前终端绑定或切换回放路线，省去手工新建和管理独立任务的步骤。
  Future<DriveTask?> assignRouteToTerminal(
    String terminalId,
    String? routeId, {
    bool? loop,
  }) async {
    final t = terminal(terminalId);
    final existing = tasks
        .where((item) => item.terminalId == terminalId)
        .firstOrNull;
    if (existing != null) {
      final phase = taskRuntimes[existing.id]?.phase ?? TaskPhase.stopped;
      if (phase == TaskPhase.running || phase == TaskPhase.paused) {
        throw const FormatException('stop_before_edit');
      }
    }
    if (routeId == null || routeId.isEmpty) {
      if (existing != null) await deleteTask(existing.id);
      return null;
    }
    final r = route(routeId);
    final updated = DriveTask(
      id: existing?.id ?? newId(),
      name: '${t.name} · ${r.name}',
      terminalId: terminalId,
      routeId: routeId,
      loop: loop ?? existing?.loop ?? false,
    );
    await saveTask(updated);
    return updated;
  }

  /// 格式化批量模板（支持 `%d` 和 `%0Nd`，例如 `京A%05d`、`013800%06d`）。
  static String formatBatchPattern(String pattern, int index) {
    final regex = RegExp(r'%0?(\d*)d');
    if (!regex.hasMatch(pattern)) return '$pattern$index';
    return pattern.replaceAllMapped(regex, (match) {
      final width = int.tryParse(match.group(1) ?? '') ?? 0;
      final digits = '$index';
      return width > 0 ? digits.padLeft(width, '0') : digits;
    });
  }

  /// 一键创建并启动单车模拟行程（对齐 jtt808-simulator：选线路+填车辆与网关参数即刻发车）。
  Future<DriveTask> startTrip({
    required String routeId,
    required String plate,
    required String terminalIdCode,
    required String phone,
    required String host,
    required int port,
    String? existingTerminalId,
    double initialMileage = 0,
    bool loop = true,
    int? heartbeatSeconds,
    int? locationIntervalSeconds,
    bool autoStart = true,
  }) async {
    final targetRoute = route(routeId);
    // 兼容 11 位手机号，自动左补 0 成 12 位 BCD 规范。
    final normalizedPhone = phone.trim().length == 11
        ? '0${phone.trim()}'
        : phone.trim();
    final normalizedTerminalId = terminalIdCode
        .trim()
        .toUpperCase()
        .padLeft(7, '0');
    final safeTerminalId = normalizedTerminalId.length > 7
        ? normalizedTerminalId.substring(normalizedTerminalId.length - 7)
        : normalizedTerminalId;
    final normalizedPlate = plate.trim();

    final matchedById = existingTerminalId == null
        ? null
        : terminals.where((t) => t.id == existingTerminalId).firstOrNull;
    final existingTerminal =
        matchedById ??
        terminals.where((t) => t.phone == normalizedPhone).firstOrNull;
    if (existingTerminal != null && runtime(existingTerminal.id).busy) {
      throw FormatException(
        matchedById != null ? 'disconnect_before_edit' : 'duplicate_phone',
      );
    }

    final config = existingTerminal != null
        ? TerminalConfig(
            id: existingTerminal.id,
            name: existingTerminal.plate == normalizedPlate
                ? existingTerminal.name
                : normalizedPlate,
            host: host.trim(),
            port: port,
            phone: normalizedPhone,
            province: existingTerminal.province,
            city: existingTerminal.city,
            manufacturer: existingTerminal.manufacturer,
            model: existingTerminal.model,
            terminalId: safeTerminalId,
            plate: normalizedPlate,
            plateColor: existingTerminal.plateColor,
            authCode: existingTerminal.authCode,
            heartbeatSeconds:
                heartbeatSeconds ?? existingTerminal.heartbeatSeconds,
            locationIntervalSeconds:
                locationIntervalSeconds ??
                existingTerminal.locationIntervalSeconds,
            autoReconnect: existingTerminal.autoReconnect,
          )
        : TerminalConfig(
            id: newId(),
            name: normalizedPlate,
            host: host.trim(),
            port: port,
            phone: normalizedPhone,
            terminalId: safeTerminalId,
            plate: normalizedPlate,
            heartbeatSeconds: heartbeatSeconds ?? 30,
            locationIntervalSeconds: locationIntervalSeconds ?? 5,
            autoReconnect: false,
          );
    if (config.validationKey case final key?) throw FormatException(key);

    await saveTerminal(config);
    final firstPoint = targetRoute.points.first;
    updateLocation(
      config.id,
      runtime(config.id).location.copyWith(
        latitude: firstPoint.latitude,
        longitude: firstPoint.longitude,
        speed: firstPoint.speed,
        mileage: initialMileage.clamp(0, 429496729.5).toDouble(),
      ),
    );
    final task = (await assignRouteToTerminal(
      config.id,
      routeId,
      loop: loop,
    ))!;
    if (autoStart) {
      unawaited(startTask(task.id).catchError((Object _) {}));
    }
    return task;
  }

  /// 批量创建并启动多车压测行程（支持随机分配线路和 `%0Nd` 编号模板）。
  Future<List<DriveTask>> startBatchTrips({
    required List<String> routeIds,
    required int count,
    required String platePattern,
    required String terminalIdPattern,
    required String phonePattern,
    required String host,
    required int port,
    bool loop = true,
    bool autoStart = true,
  }) async {
    if (count < 1 || count > 500) {
      throw const FormatException('invalid_batch_count');
    }
    final pool = routeIds.isEmpty
        ? routes
        : routes.where((r) => routeIds.contains(r.id)).toList();
    if (pool.isEmpty) {
      throw const FormatException('task_dependencies');
    }
    final rng = math.Random();
    final usedPhones = terminals.map((t) => t.phone).toSet();
    final nextTerminals = [...terminals];
    final nextTasks = [...tasks];
    final createdTasks = <DriveTask>[];

    var seq = 1;
    for (var i = 0; i < count; i++) {
      String phone;
      do {
        var raw = formatBatchPattern(phonePattern.trim(), seq);
        if (raw.length < 12) raw = raw.padLeft(12, '0');
        if (raw.length > 12) raw = raw.substring(raw.length - 12);
        phone = raw;
        seq++;
      } while (usedPhones.contains(phone));
      usedPhones.add(phone);

      final index = seq - 1;
      final plate = formatBatchPattern(platePattern.trim(), index);
      var termCode = formatBatchPattern(
        terminalIdPattern.trim(),
        index,
      ).toUpperCase();
      if (termCode.length > 7) {
        termCode = termCode.substring(termCode.length - 7);
      }
      final pickedRoute = pool.length == 1
          ? pool.first
          : pool[rng.nextInt(pool.length)];

      final config = TerminalConfig(
        id: newId(),
        name: plate,
        host: host.trim(),
        port: port,
        phone: phone,
        terminalId: termCode,
        plate: plate,
      );
      if (config.validationKey case final key?) throw FormatException(key);

      final task = DriveTask(
        id: newId(),
        name: '${config.name} · ${pickedRoute.name}',
        terminalId: config.id,
        routeId: pickedRoute.id,
        loop: loop,
      );
      nextTerminals.add(config);
      nextTasks.add(task);
      createdTasks.add(task);
    }

    await _commit(
      _workspace.copyWith(terminals: nextTerminals, tasks: nextTasks),
    );
    for (final task in createdTasks) {
      final firstPoint = route(task.routeId).points.first;
      runtime(task.terminalId).location = runtime(task.terminalId).location
          .copyWith(
            latitude: firstPoint.latitude,
            longitude: firstPoint.longitude,
            speed: firstPoint.speed,
          );
      if (autoStart) {
        unawaited(startTask(task.id).catchError((Object _) {}));
      }
    }
    return createdTasks;
  }

  /// 终止单条行程并断开其 TCP 连接。
  Future<void> terminateTrip(String taskId) async {
    final task = tasks.where((t) => t.id == taskId).firstOrNull;
    if (task == null) return;
    stopTask(taskId);
    await disconnect(task.terminalId);
  }

  /// 一键停止全部行程并断开全部连接。
  Future<void> stopAllTrips() async {
    for (final task in tasks) {
      stopTask(task.id);
    }
    await disconnectAll();
  }

  /// 实时置位/清位报警标志，终端在线时立即补发一帧位置消息。
  Future<void> toggleAlarmBit(String terminalId, int bit) async {
    final r = runtime(terminalId);
    final mask = 1 << bit;
    final nextAlarm = (r.location.alarm & mask) != 0
        ? r.location.alarm & ~mask
        : r.location.alarm | mask;
    updateLocation(terminalId, r.location.copyWith(alarm: nextAlarm));
    if (r.phase == ConnectionPhase.online) {
      await sendLocation(terminalId);
    }
  }

  /// 实时置位/清位车辆状态标志，终端在线时立即补发一帧位置消息。
  Future<void> toggleStatusBit(String terminalId, int bit) async {
    final r = runtime(terminalId);
    final mask = 1 << bit;
    final nextStatus = (r.location.status & mask) != 0
        ? r.location.status & ~mask
        : r.location.status | mask;
    updateLocation(terminalId, r.location.copyWith(status: nextStatus));
    if (r.phase == ConnectionPhase.online) {
      await sendLocation(terminalId);
    }
  }

  /// 空工作区一键初始化：创建一台默认本地终端和一条示例路线并完成绑定。
  Future<TerminalConfig> quickSetupSample({
    required String routeName,
  }) async {
    final createdTerminal = TerminalConfig(id: newId());
    final createdRoute = RouteCsv.parse(
      RouteCsv.example,
      id: newId(),
      name: routeName,
    );
    final createdTask = DriveTask(
      id: newId(),
      name: '${createdTerminal.name} · ${createdRoute.name}',
      terminalId: createdTerminal.id,
      routeId: createdRoute.id,
      loop: true,
    );
    await _commit(
      _workspace.copyWith(
        terminals: [...terminals, createdTerminal],
        routes: [...routes, createdRoute],
        tasks: [...tasks, createdTask],
      ),
    );
    runtime(createdTerminal.id);
    return createdTerminal;
  }

  Future<void> saveRoute(DriveRoute value) async {
    if (tasks.any(
      (t) =>
          t.routeId == value.id &&
          taskRuntimes[t.id]?.phase == TaskPhase.running,
    )) {
      throw const FormatException('stop_before_edit');
    }
    if (value.planning?.isValid == false) {
      throw const FormatException('routing_points');
    }
    RoutePlayer(
      value,
    ); // One shared validation for editor, playback, and imports.
    final list = [...routes];
    final index = list.indexWhere((r) => r.id == value.id);
    if (index < 0) {
      list.add(value);
    } else {
      list[index] = value;
    }
    for (final t in tasks.where((t) => t.routeId == value.id)) {
      taskRuntimes.remove(t.id);
    }
    await _commit(_workspace.copyWith(routes: list));
  }

  Future<void> deleteRoute(String id) async {
    final busy = tasks.any(
      (t) =>
          t.routeId == id &&
          [
            TaskPhase.running,
            TaskPhase.paused,
          ].contains(taskRuntimes[t.id]?.phase),
    );
    if (busy) {
      throw const FormatException('route_in_use');
    }
    for (final t in tasks.where((t) => t.routeId == id)) {
      taskRuntimes.remove(t.id);
    }
    await _commit(
      _workspace.copyWith(
        routes: routes.where((r) => r.id != id).toList(),
        tasks: tasks.where((t) => t.routeId != id).toList(),
      ),
    );
  }

  Future<void> saveTask(DriveTask task) async {
    if (task.name.trim().isEmpty) throw const FormatException('required');
    if (!terminals.any((t) => t.id == task.terminalId) ||
        !routes.any((r) => r.id == task.routeId)) {
      throw const FormatException('task_dependencies');
    }
    if (taskRuntimes[task.id]?.phase == TaskPhase.running) {
      throw const FormatException('stop_before_edit');
    }
    final list = [...tasks];
    final index = list.indexWhere((t) => t.id == task.id);
    if (index < 0) {
      list.add(task);
    } else {
      list[index] = task;
    }
    taskRuntimes.remove(task.id);
    await _commit(_workspace.copyWith(tasks: list));
  }

  Future<void> deleteTask(String id) async {
    stopTask(id);
    taskRuntimes.remove(id);
    await _commit(
      _workspace.copyWith(tasks: tasks.where((t) => t.id != id).toList()),
    );
  }

  Future<void> connect(String id) async {
    final config = terminal(id);
    if (runtime(id).busy) return;
    final epoch = (_epochs[id] ?? 0) + 1;
    _epochs[id] = epoch;
    runtime(id).phase = ConnectionPhase.connecting;
    _changed();
    await _release(id);
    if (_disposed || _epochs[id] != epoch) return;
    final client = Jt808Client(
      config: config,
      initialLocation: runtime(id).location,
      locationProvider: () => _prepareLocation(id),
    );
    if (runtime(id).customH264Bytes case final bytes?) {
      client.videoSource = bytes;
    }
    if (runtime(id).mobileCameraActive) {
      client.setLiveCameraMode(true);
    }
    _clients[id] = client;
    _subscriptions[id] = client.events.listen((event) => _onEvent(id, event));
    await client.connect();
  }

  Future<void> disconnect(String id) async {
    _epochs[id] = (_epochs[id] ?? 0) + 1;
    _prepareLocation(id);
    for (final task in tasks.where((t) => t.terminalId == id)) {
      taskRuntimes[task.id]?.clock.stop();
    }
    for (final t in tasks.where((t) => t.terminalId == id)) {
      final r = taskRuntimes[t.id];
      if (r?.phase == TaskPhase.running) r!.phase = TaskPhase.paused;
    }
    await _clients[id]?.disconnect();
    runtime(id).phase = ConnectionPhase.disconnected;
    _changed();
  }

  Future<void> connectAll() async {
    await Future.wait(
      terminals.where((t) => !runtime(t.id).busy).map((t) => connect(t.id)),
    );
  }

  Future<void> disconnectAll() async {
    await Future.wait(terminals.map((t) => disconnect(t.id)));
  }

  void _onEvent(String id, ClientEvent event) {
    if (_disposed) return;
    final r = runtime(id);
    switch (event) {
      case ConnectionChanged(:final phase, :final details):
        _prepareLocation(id);
        r.phase = phase;
        r.details = details;
        for (final task in tasks.where((t) => t.terminalId == id)) {
          final run = taskRuntimes[task.id];
          if (run == null) continue;
          run.clock.stop();
          run.clock.reset();
          if (phase == ConnectionPhase.online &&
              run.phase == TaskPhase.running) {
            run.clock.start();
          } else if (phase == ConnectionPhase.failed &&
              !terminal(id).autoReconnect &&
              run.phase == TaskPhase.running) {
            run.phase = TaskPhase.paused;
            r.location = r.location.copyWith(speed: 0);
          }
        }
      case LogEmitted(:final log):
        _logs.add(log);
        if (_logs.length > logLimit) {
          _logs.removeRange(0, _logs.length - logLimit);
        }
        if (log.direction == LogDirection.sent) {
          r.sent++;
          if (log.messageId == 0x0200 || log.messageId == 0x0201) {
            r.lastSent = log.time;
          }
        }
        if (log.direction == LogDirection.received) r.received++;
      case AuthenticationCodeReceived(:final code):
        final updated = terminals
            .map((t) => t.id == id ? t.withAuthCode(code) : t)
            .toList();
        unawaited(_commit(_workspace.copyWith(terminals: updated)));
      case ParametersChanged(:final parameters):
        r.parameters = parameters;
        int parameter(int key, int fallback) =>
            parameters[key]?.fold<int>(
              0,
              (value, byte) => (value << 8) | byte,
            ) ??
            fallback;
        final config = terminal(id);
        final updated = TerminalConfig.fromJson({
          ...config.toJson(),
          'heartbeatSeconds': parameter(0x0001, config.heartbeatSeconds),
          'locationIntervalSeconds': parameter(
            0x0029,
            config.locationIntervalSeconds,
          ),
        });
        unawaited(
          _commit(
            _workspace.copyWith(
              terminals: terminals
                  .map((t) => t.id == id ? updated : t)
                  .toList(),
            ),
          ),
        );
      case VideoStreamsChanged(:final streams):
        r.videoStreams = streams;
    }
    _changed();
  }

  /// 为指定终端设置自定义 `.h264` 裸流文件（传入 null 恢复默认内置测试流）。
  void setVideoSource(String terminalId, {String? name, Uint8List? bytes}) {
    final r = runtime(terminalId);
    r.customH264Name = name;
    r.customH264Bytes = bytes;
    _clients[terminalId]?.videoSource = bytes;
    _changed();
  }

  /// 手动向指定流媒体服务器发起一路 JT/T 1078 RTP over TCP 推流（便于不经 0x9101 直接联调 ZLM）。
  Future<void> startManualVideoStream({
    required String terminalId,
    required String serverIp,
    required int tcpPort,
    int channelId = 1,
    int streamType = 1,
  }) async {
    final client = _clients[terminalId];
    if (client == null) {
      throw const FormatException('connect_first');
    }
    await client.startVideoStream(
      LiveAvRequest(
        serverIp: serverIp.trim(),
        tcpPort: tcpPort,
        udpPort: 0,
        channelId: channelId,
        dataType: 1,
        streamType: streamType,
      ),
    );
  }

  /// 手动停止指定终端的某路 JT/T 1078 视频流。
  Future<void> stopVideoStream(String terminalId, int channelId) async {
    await _clients[terminalId]?.stopVideoStream(channelId);
  }

  /// 手机端实时 GPS 定位模拟开关：订阅设备真实 GPS，将经纬度/速度/航向/海拔实时写入并上报 0x0200。
  Future<void> toggleMobileGps(String terminalId, bool enabled) async {
    final r = runtime(terminalId);
    if (!enabled) {
      await _mobileGpsSubs.remove(terminalId)?.cancel();
      r.mobileGpsActive = false;
      _changed();
      return;
    }
    if (_mobileGpsSubs.containsKey(terminalId)) return;

    // 开启手机真实 GPS 时先暂停当前终端的轨迹回放，避免坐标源冲突。
    for (final task in tasks.where((t) => t.terminalId == terminalId)) {
      if (taskRuntimes[task.id]?.phase == TaskPhase.running) {
        pauseTask(task.id);
      }
    }

    Stream<Position> stream;
    if (livePositionStreamFactory != null) {
      stream = livePositionStreamFactory!();
    } else {
      final enabledResult = await LocationService.instance
          .isLocationServiceEnabled();
      final serviceOn = enabledResult.fold((_) => false, (v) => v);
      if (!serviceOn) {
        throw const FormatException('mobile_location_disabled');
      }
      var perm = (await LocationService.instance.checkPermission()).fold(
        (_) => LocationPermission.denied,
        (v) => v,
      );
      if (perm == LocationPermission.denied) {
        perm = (await LocationService.instance.requestPermission()).fold(
          (_) => LocationPermission.denied,
          (v) => v,
        );
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        throw const FormatException('mobile_location_denied');
      }
      stream = LocationService.instance.getPositionStream(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 2,
      );
    }

    r.mobileGpsActive = true;
    _changed();
    _mobileGpsSubs[terminalId] = stream.listen(
      (pos) {
        if (_disposed) return;
        final prev = r.location;
        final speedKmh = pos.speed.isFinite && pos.speed >= 0
            ? (pos.speed * 3.6).clamp(0.0, 6553.5)
            : 0.0;
        final heading = pos.heading.isFinite && pos.heading >= 0
            ? pos.heading.round() % 360
            : prev.direction;
        final altitude = pos.altitude.isFinite && pos.altitude >= 0
            ? pos.altitude.round().clamp(0, 65535)
            : 0;
        final rawNext = prev.copyWith(
          latitude: pos.latitude,
          longitude: pos.longitude,
          speed: speedKmh,
          direction: heading,
          altitude: altitude,
          recordedAt: pos.timestamp,
        );
        final deltaKm = distanceBetween(prev, rawNext);
        // 过滤定位初始化首次大幅跳变（>5km 不计入累计里程）
        final nextMileage = deltaKm > 0 && deltaKm < 5
            ? prev.mileage + deltaKm
            : prev.mileage;
        updateLocation(terminalId, rawNext.copyWith(mileage: nextMileage));
      },
      onError: (_) {
        r.mobileGpsActive = false;
        _mobileGpsSubs.remove(terminalId);
        _changed();
      },
      onDone: () {
        r.mobileGpsActive = false;
        _mobileGpsSubs.remove(terminalId);
        _changed();
      },
    );
  }

  /// 手机端摄像头实时硬编 H.264 采集开关：直接向该终端活跃的 JT/T 1078 通道推真实画面。
  Future<void> toggleMobileCamera(String terminalId, bool enabled) async {
    final r = runtime(terminalId);
    if (!enabled) {
      await _stopMobileCamera();
      return;
    }
    if (!_cameraSource.isSupported) {
      throw const FormatException('mobile_camera_unsupported');
    }
    if (_mobileCameraTerminalId != null &&
        _mobileCameraTerminalId != terminalId) {
      await _stopMobileCamera();
    }
    _mobileCameraTerminalId = terminalId;
    r.mobileCameraActive = true;
    r.mobileCameraFrames = 0;
    _clients[terminalId]?.setLiveCameraMode(true);
    _mobileCameraSub = _cameraSource.frames.listen((frame) {
      if (_disposed || _mobileCameraTerminalId != terminalId) return;
      r.mobileCameraFrames++;
      _clients[terminalId]?.pushLiveVideoFrame(
        frame.bytes,
        isKeyFrame: frame.isKeyFrame,
      );
      if (r.mobileCameraFrames == 1 || r.mobileCameraFrames % 15 == 0) {
        _changed();
      }
    });
    try {
      await _cameraSource.start();
    } catch (_) {
      await _stopMobileCamera();
      rethrow;
    }
    _changed();
  }

  /// 切换手机前后摄像头。
  Future<void> switchMobileCamera() => _cameraSource.switchCamera();

  Future<void> _stopMobileCamera() async {
    final prevId = _mobileCameraTerminalId;
    _mobileCameraTerminalId = null;
    await _mobileCameraSub?.cancel();
    _mobileCameraSub = null;
    try {
      await _cameraSource.stop();
    } catch (_) {}
    if (prevId != null && _runtimes.containsKey(prevId)) {
      _runtimes[prevId]!.mobileCameraActive = false;
      _clients[prevId]?.setLiveCameraMode(false);
    }
    _changed();
  }

  /// The TCP client owns report timers, including temporary tracking. Preparing
  /// a report advances the trajectory by real active time, never once per sender.
  LocationFix _prepareLocation(String id) {
    final runtime = this.runtime(id);
    for (final task in tasks.where((t) => t.terminalId == id)) {
      final run = taskRuntimes[task.id];
      if (run == null ||
          run.phase != TaskPhase.running ||
          !run.clock.isRunning) {
        continue;
      }
      final elapsed = run.clock.elapsed;
      run.clock.reset();
      final next = run.player
          .advance(elapsed)
          .copyWith(
            alarm: runtime.location.alarm,
            status: runtime.location.status,
            mileage: run.mileageOffset + run.player.travelledKm,
          );
      runtime.location = next.copyWith(status: next.effectiveStatus);
      if (run.player.finished) {
        run.phase = TaskPhase.completed;
        run.clock.stop();
      }
    }
    _changed();
    return runtime.location;
  }

  void updateLocation(String id, LocationFix location) {
    if (location.validationKey case final key?) throw FormatException(key);
    final normalized = location.copyWith(status: location.effectiveStatus);
    runtime(id).location = normalized;
    _clients[id]?.updateLocation(normalized);
    _changed();
  }

  Future<void> sendLocation(String id) async {
    if (runtime(id).phase != ConnectionPhase.online) {
      throw const FormatException('connect_first');
    }
    await _clients[id]!.sendLocation(_prepareLocation(id));
  }

  Future<void> heartbeat(String id) async {
    if (runtime(id).phase != ConnectionPhase.online) {
      throw const FormatException('connect_first');
    }
    await _clients[id]!.heartbeat();
  }

  Future<void> sendRaw(String id, String hex) async {
    if (runtime(id).phase != ConnectionPhase.online) {
      throw const FormatException('connect_first');
    }
    await _clients[id]!.sendRaw(hex);
  }

  /// Builds and sends a custom JT/T 808-2013 message using the terminal's
  /// phone number, next sequence, XOR checksum, escaping, and 0x7E flags.
  Future<({int sequence, String hex})> sendMessage(
    String id, {
    required int messageId,
    String bodyHex = '',
  }) async {
    if (runtime(id).phase != ConnectionPhase.online) {
      throw const FormatException('connect_first');
    }
    if (messageId < 0 || messageId > 0xffff) {
      throw const FormatException('invalid_message_id');
    }
    final cleaned = bodyHex.replaceAll(RegExp(r'\s'), '');
    final body = cleaned.isEmpty ? const <int>[] : Jt808Codec.parseHex(cleaned);
    if (body.length > Jt808Codec.maxBodyLength) {
      throw const FormatException(
        'Message body exceeds 1023 bytes; segmentation is unsupported',
      );
    }
    return _clients[id]!.sendMessage(messageId, body);
  }

  Future<void> startTask(String id) async {
    final task = tasks.firstWhere((t) => t.id == id);
    if (tasks.any(
      (t) =>
          t.id != id &&
          t.terminalId == task.terminalId &&
          [
            TaskPhase.running,
            TaskPhase.paused,
          ].contains(taskRuntimes[t.id]?.phase),
    )) {
      throw const FormatException('terminal_task_busy');
    }
    var run = taskRuntimes[id];
    if (run == null ||
        run.phase == TaskPhase.completed ||
        run.phase == TaskPhase.stopped) {
      run = TaskRuntime(
        RoutePlayer(route(task.routeId), loop: task.loop),
        mileageOffset: runtime(task.terminalId).location.mileage,
      );
      taskRuntimes[id] = run;
    }
    run.phase = TaskPhase.running;
    run.clock.reset();
    if (runtime(task.terminalId).phase == ConnectionPhase.online) {
      run.clock.start();
    }
    final current = runtime(task.terminalId).location;
    updateLocation(
      task.terminalId,
      run.player.current.copyWith(
        alarm: current.alarm,
        status: current.status,
        mileage: run.mileageOffset + run.player.travelledKm,
      ),
    );
    try {
      await connect(task.terminalId);
    } catch (error) {
      run.phase = TaskPhase.paused;
      run.clock.stop();
      _changed();
      rethrow;
    }
    _changed();
  }

  void pauseTask(String id) {
    final task = tasks.firstWhere((t) => t.id == id);
    _prepareLocation(task.terminalId);
    taskRuntimes[id]?.clock.stop();
    taskRuntimes[id]?.phase = TaskPhase.paused;
    updateLocation(
      task.terminalId,
      runtime(task.terminalId).location.copyWith(speed: 0),
    );
  }

  void stopTask(String id) {
    final task = tasks.firstWhere((t) => t.id == id);
    _prepareLocation(task.terminalId);
    taskRuntimes[id]?.clock.stop();
    taskRuntimes[id]?.phase = TaskPhase.stopped;
    updateLocation(
      task.terminalId,
      runtime(task.terminalId).location.copyWith(speed: 0),
    );
  }

  void clearLogs() {
    _logs.clear();
    _changed();
  }

  String exportLogs({String? terminalId}) =>
      const JsonEncoder.withIndent('  ').convert(
        _logs
            .where((l) => terminalId == null || l.terminalId == terminalId)
            .map(
              (l) => {
                'time': l.time.toIso8601String(),
                'terminalId': l.terminalId,
                'direction': l.direction.name,
                'messageId': l.idHex,
                'sequence': l.sequence,
                'message': l.message,
                'hex': l.hex,
                'error': l.isError,
              },
            )
            .toList(),
      );
  String exportWorkspace() =>
      const JsonEncoder.withIndent('  ').convert(_workspace.toJson());
  Future<void> importWorkspace(String json) async {
    if (_runtimes.values.any((r) => r.busy)) {
      throw const FormatException('disconnect_before_import');
    }
    final imported = SimulatorWorkspace.fromJson(
      Map<String, Object?>.from(jsonDecode(json) as Map),
    );
    for (final id in _clients.keys.toList()) {
      await _release(id);
    }
    _runtimes.clear();
    taskRuntimes.clear();
    await _commit(imported);
  }

  Future<void> _release(String id) async {
    await _mobileGpsSubs.remove(id)?.cancel();
    if (_runtimes.containsKey(id)) _runtimes[id]!.mobileGpsActive = false;
    if (_mobileCameraTerminalId == id) await _stopMobileCamera();
    await _subscriptions.remove(id)?.cancel();
    await _clients.remove(id)?.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final sub in _mobileGpsSubs.values) {
      unawaited(sub.cancel());
    }
    _mobileGpsSubs.clear();
    unawaited(_mobileCameraSub?.cancel());
    _mobileCameraSub = null;
    if (_mobileCameraTerminalId != null) {
      unawaited(_cameraSource.stop().catchError((Object _) {}));
      _mobileCameraTerminalId = null;
    }
    for (final run in taskRuntimes.values) {
      run.clock.stop();
    }
    for (final sub in _subscriptions.values) {
      unawaited(sub.cancel());
    }
    for (final client in _clients.values) {
      unawaited(client.dispose());
    }
    super.dispose();
  }
}
