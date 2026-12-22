import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import 'package:flutter_jtt808_simulator/src/features/simulator/data/protocol/jt1078_streamer.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/data/protocol/jt808_binary.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/data/protocol/jt808_client.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/data/protocol/jt808_codec.dart';
import 'package:flutter_jtt808_simulator/src/features/simulator/presentation/providers/simulator_provider.dart';
import 'package:flutter_jtt808_simulator/src/services/mobile_camera_h264_service.dart';

class _MemRepo implements SimulatorRepository {
  SimulatorWorkspace value = SimulatorWorkspace();
  @override
  Future<SimulatorWorkspace> load() async => value;
  @override
  Future<void> save(SimulatorWorkspace workspace) async => value = workspace;
}

class _FakeCameraSource implements MobileCameraH264Source {
  final controller = StreamController<EncodedH264Frame>.broadcast();
  bool started = false;
  int switchCount = 0;

  @override
  bool get isSupported => true;

  @override
  Stream<EncodedH264Frame> get frames => controller.stream;

  @override
  Future<void> start({
    int width = 640,
    int height = 360,
    int fps = 15,
    int bitrate = 500000,
    bool front = false,
  }) async {
    started = true;
  }

  @override
  Future<void> stop() async {
    started = false;
  }

  @override
  Future<void> switchCamera() async {
    switchCount++;
  }

  Future<void> dispose() => controller.close();
}

void main() {
  test('0x9101, 0x9102 and 0x1003 match JT/T 1078 byte layouts', () {
    const req = LiveAvRequest(
      serverIp: '127.0.0.1',
      tcpPort: 10000,
      udpPort: 0,
      channelId: 1,
      dataType: 0,
      streamType: 1,
    );
    final encodedReq = req.encode();
    expect(encodedReq.length, 1 + 9 + 7);
    expect(encodedReq[0], 9);
    final decodedReq = LiveAvRequest.decode(encodedReq);
    expect(decodedReq.serverIp, '127.0.0.1');
    expect(decodedReq.tcpPort, 10000);
    expect(decodedReq.udpPort, 0);
    expect(decodedReq.channelId, 1);
    expect(decodedReq.dataType, 0);
    expect(decodedReq.streamType, 1);

    const ctrl = LiveAvControl(
      channelId: 2,
      controlCmd: 1,
      closeAvType: 0,
      switchStreamType: 1,
    );
    expect(ctrl.encode(), [2, 1, 0, 1]);
    final decodedCtrl = LiveAvControl.decode(ctrl.encode());
    expect(decodedCtrl.channelId, 2);
    expect(decodedCtrl.controlCmd, 1);
    expect(decodedCtrl.switchStreamType, 1);

    expect(Jt1078AvAttributes.defaultBody().length, 10);
    expect(() => LiveAvControl.decode([1, 9, 0, 0]), throwsFormatException);
    expect(() => LiveAvRequest.decode([0, 0, 0]), throwsFormatException);
  });

  test('Jt1078Packetizer builds 30-byte video headers and fragments >950B payloads losslessly', () {
    final packetizer = Jt1078Packetizer(
      phone: '013800138000',
      channelId: 1,
    );
    final largePayload = Uint8List.fromList(
      List<int>.generate(2100, (i) => i & 0xff),
    );
    final packets = packetizer.packFrame(
      payload: largePayload,
      dataType: 0,
      timestampMs: 1700000000000,
    );
    expect(packets, hasLength(3));

    final rebuilt = BytesBuilder();
    final expectedSubFlags = [1, 3, 2]; // 首包、中间包、尾包
    for (var i = 0; i < packets.length; i++) {
      final p = packets[i];
      // 魔数 0x30 0x31 0x63 0x64
      expect(p.sublist(0, 4), [0x30, 0x31, 0x63, 0x64]);
      expect(p[4], 0x81);
      // 仅尾包 M=1
      expect((p[5] >> 7) & 1, i == 2 ? 1 : 0);
      expect(p[5] & 0x7f, 98);
      // 通道号 & 数据类型(0=I帧) | 分包标记
      expect(p[14], 1);
      expect(p[15], (0 << 4) | expectedSubFlags[i]);
      final bodyLen = ByteData.sublistView(p).getUint16(28, Endian.big);
      expect(p.length, 30 + bodyLen);
      rebuilt.add(p.sublist(30));
    }
    expect(rebuilt.toBytes(), largePayload);
  });

  test('Jt808Client handles 0x9003, 0x9101 and 0x9102 over real loopback sockets', () async {
    const codec = Jt808Codec();
    final mediaServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(mediaServer.close);

    final mediaBytes = Completer<Uint8List>();
    final mediaClosed = Completer<void>();
    mediaServer.listen((socket) {
      final buf = BytesBuilder();
      socket.listen(
        (chunk) {
          buf.add(chunk);
          if (!mediaBytes.isCompleted && buf.length >= 30) {
            mediaBytes.complete(buf.toBytes());
          }
        },
        onDone: () {
          if (!mediaClosed.isCompleted) mediaClosed.complete();
        },
      );
    });

    final gateway = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(gateway.close);

    final receivedFrames = <Jt808Frame>[];
    final got1003 = Completer<Jt808Frame>();
    final got9101Ack = Completer<Jt808Frame>();
    final got9102Ack = Completer<Jt808Frame>();

    late Socket gatewaySocket;
    final framer = Jt808PacketFramer(onError: (_, _) {});
    gateway.listen((socket) {
      gatewaySocket = socket;
      socket.listen((chunk) {
        for (final rawFrame in framer.add(chunk)) {
          final frame = codec.decode(rawFrame);
          receivedFrames.add(frame);
          if (frame.messageId == 0x0100) {
            // 平台注册应答 0x8100（成功 + 鉴权码 AUTH1078）
            final body = (Jt808Writer()
                  ..word(frame.sequence)
                  ..byte(0)
                  ..bytes('AUTH1078'.codeUnits))
                .toBytes();
            socket.add(
              codec.encode(
                Jt808Frame(
                  messageId: 0x8100,
                  phone: frame.phone,
                  sequence: 1,
                  body: body,
                ),
              ),
            );
          } else if (frame.messageId == 0x0102) {
            // 平台通用应答 0x8001（鉴权成功）
            final body = (Jt808Writer()
                  ..word(frame.sequence)
                  ..word(0x0102)
                  ..byte(0))
                .toBytes();
            socket.add(
              codec.encode(
                Jt808Frame(
                  messageId: 0x8001,
                  phone: frame.phone,
                  sequence: 2,
                  body: body,
                ),
              ),
            );
          } else if (frame.messageId == 0x1003 && !got1003.isCompleted) {
            got1003.complete(frame);
          } else if (frame.messageId == 0x0001) {
            final r = Jt808Reader(frame.body);
            final reqSeq = r.word();
            final reqId = r.word();
            if (reqId == 0x9101 && reqSeq == 11 && !got9101Ack.isCompleted) {
              got9101Ack.complete(frame);
            } else if (reqId == 0x9102 &&
                reqSeq == 12 &&
                !got9102Ack.isCompleted) {
              got9102Ack.complete(frame);
            }
          }
        }
      });
    });

    final client = Jt808Client(
      config: TerminalConfig(
        id: 't-1078',
        host: InternetAddress.loopbackIPv4.address,
        port: gateway.port,
        phone: '013800138000',
      ),
    );
    addTearDown(client.dispose);

    final online = Completer<void>();
    final activeStreamEvents = <List<VideoStreamSnapshot>>[];
    final sub = client.events.listen((event) {
      if (event is ConnectionChanged &&
          event.phase == ConnectionPhase.online &&
          !online.isCompleted) {
        online.complete();
      } else if (event is VideoStreamsChanged) {
        activeStreamEvents.add(event.streams);
      }
    });
    addTearDown(sub.cancel);

    await client.connect();
    await online.future.timeout(const Duration(seconds: 5));

    // 1. 平台下发 0x9003 查询音视频属性
    gatewaySocket.add(
      codec.encode(
        Jt808Frame(
          messageId: 0x9003,
          phone: '013800138000',
          sequence: 10,
          body: const [],
        ),
      ),
    );
    final attrFrame = await got1003.future.timeout(const Duration(seconds: 5));
    expect(attrFrame.body.length, 10);

    // 2. 平台下发 0x9101 请求实时视频推流至本地 Mock 1078 端口
    gatewaySocket.add(
      codec.encode(
        Jt808Frame(
          messageId: 0x9101,
          phone: '013800138000',
          sequence: 11,
          body: LiveAvRequest(
            serverIp: InternetAddress.loopbackIPv4.address,
            tcpPort: mediaServer.port,
            udpPort: 0,
            channelId: 1,
            dataType: 1,
            streamType: 1,
          ).encode(),
        ),
      ),
    );
    final ack9101 = await got9101Ack.future.timeout(const Duration(seconds: 5));
    expect(ack9101.body[4], 0); // 结果 = 0 成功

    final rtpChunk = await mediaBytes.future.timeout(const Duration(seconds: 5));
    expect(rtpChunk.sublist(0, 4), [0x30, 0x31, 0x63, 0x64]);
    expect(rtpChunk[14], 1); // 逻辑通道 1

    // 3. 平台下发 0x9102（关闭实时视频）
    gatewaySocket.add(
      codec.encode(
        Jt808Frame(
          messageId: 0x9102,
          phone: '013800138000',
          sequence: 12,
          body: const LiveAvControl(channelId: 1, controlCmd: 0).encode(),
        ),
      ),
    );
    final ack9102 = await got9102Ack.future.timeout(const Duration(seconds: 5));
    expect(ack9102.body[4], 0);
    await mediaClosed.future.timeout(const Duration(seconds: 5));
    expect(activeStreamEvents.last, isEmpty);
  });

  test('mobile GPS stream updates terminal LocationFix speed, heading, altitude and mileage', () async {
    final gpsStream = StreamController<Position>();
    addTearDown(gpsStream.close);
    final fakeCamera = _FakeCameraSource();
    addTearDown(fakeCamera.dispose);

    final controller = SimulatorController(
      _MemRepo(),
      livePositionStreamFactory: () => gpsStream.stream,
      cameraSource: fakeCamera,
    );
    addTearDown(controller.dispose);
    await controller.load();
    await controller.saveTerminal(const TerminalConfig(id: 'mobile-1'));

    await controller.toggleMobileGps('mobile-1', true);
    expect(controller.runtime('mobile-1').mobileGpsActive, isTrue);

    gpsStream.add(
      Position(
        latitude: 31.2304,
        longitude: 121.4737,
        timestamp: DateTime.utc(2026, 12, 18, 5, 0, 0),
        accuracy: 5,
        altitude: 18.4,
        altitudeAccuracy: 3,
        heading: 92.6,
        headingAccuracy: 2,
        speed: 10, // 36.0 km/h
        speedAccuracy: 1,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final firstFix = controller.runtime('mobile-1').location;
    expect(firstFix.latitude, closeTo(31.2304, 1e-6));
    expect(firstFix.longitude, closeTo(121.4737, 1e-6));
    expect(firstFix.speed, closeTo(36.0, 1e-4));
    expect(firstFix.direction, 93);
    expect(firstFix.altitude, 18);

    // 移动约 1.1km，校验里程累加
    gpsStream.add(
      Position(
        latitude: 31.2404,
        longitude: 121.4737,
        timestamp: DateTime.utc(2026, 12, 18, 5, 1, 0),
        accuracy: 5,
        altitude: 20,
        altitudeAccuracy: 3,
        heading: 0,
        headingAccuracy: 2,
        speed: 15,
        speedAccuracy: 1,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.runtime('mobile-1').location.mileage, greaterThan(1.0));

    await controller.toggleMobileGps('mobile-1', false);
    expect(controller.runtime('mobile-1').mobileGpsActive, isFalse);

    // 校验手机摄像头开关与镜头切换
    await controller.toggleMobileCamera('mobile-1', true);
    expect(fakeCamera.started, isTrue);
    expect(controller.runtime('mobile-1').mobileCameraActive, isTrue);
    fakeCamera.controller.add(
      EncodedH264Frame(bytes: defaultH264AnnexBStream, isKeyFrame: true),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.runtime('mobile-1').mobileCameraFrames, 1);
    await controller.switchMobileCamera();
    expect(fakeCamera.switchCount, 1);
    await controller.toggleMobileCamera('mobile-1', false);
    expect(fakeCamera.started, isFalse);
    expect(controller.runtime('mobile-1').mobileCameraActive, isFalse);
  });
}
