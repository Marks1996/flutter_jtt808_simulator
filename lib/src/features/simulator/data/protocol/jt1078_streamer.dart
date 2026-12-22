import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'jt808_binary.dart';

/// JT/T 1078 实时音视频传输请求（平台下发 `0x9101`）。
class LiveAvRequest {
  const LiveAvRequest({
    required this.serverIp,
    required this.tcpPort,
    required this.udpPort,
    required this.channelId,
    this.dataType = 0,
    this.streamType = 1,
  });

  final String serverIp;
  final int tcpPort;
  final int udpPort;
  final int channelId;

  /// 0=音视频, 1=视频, 2=双向对讲, 3=监听, 4=中心广播, 5=透传
  final int dataType;

  /// 0=主码流, 1=子码流
  final int streamType;

  static LiveAvRequest decode(List<int> body) {
    if (body.length < 8) {
      throw const FormatException('0x9101 body too short');
    }
    final reader = Jt808Reader(body);
    final ipLen = reader.byte();
    if (ipLen == 0 || reader.remaining < ipLen + 7) {
      throw const FormatException('0x9101 invalid server IP length');
    }
    final ipBytes = reader.take(ipLen);
    final ip = String.fromCharCodes(ipBytes).trim();
    final tcpPort = reader.word();
    final udpPort = reader.word();
    final channelId = reader.byte();
    final dataType = reader.byte();
    final streamType = reader.byte();
    reader.requireEnd();
    if (ip.isEmpty) {
      throw const FormatException('0x9101 server IP is empty');
    }
    if (channelId < 1) {
      throw const FormatException('0x9101 channelId must be >= 1');
    }
    if (dataType > 5) {
      throw const FormatException('0x9101 invalid dataType');
    }
    if (streamType > 1) {
      throw const FormatException('0x9101 invalid streamType');
    }
    return LiveAvRequest(
      serverIp: ip,
      tcpPort: tcpPort,
      udpPort: udpPort,
      channelId: channelId,
      dataType: dataType,
      streamType: streamType,
    );
  }

  List<int> encode() {
    final ipBytes = serverIp.trim().codeUnits;
    if (ipBytes.isEmpty || ipBytes.length > 255) {
      throw const FormatException('0x9101 invalid server IP');
    }
    if (channelId < 1 || channelId > 255) {
      throw const FormatException('0x9101 invalid channelId');
    }
    if (dataType < 0 || dataType > 5 || streamType < 0 || streamType > 1) {
      throw const FormatException('0x9101 invalid dataType or streamType');
    }
    final w = Jt808Writer()
      ..byte(ipBytes.length)
      ..bytes(ipBytes)
      ..word(tcpPort)
      ..word(udpPort)
      ..byte(channelId)
      ..byte(dataType)
      ..byte(streamType);
    return w.toBytes();
  }
}

/// JT/T 1078 实时音视频传输控制（平台下发 `0x9102`，固定 4 字节）。
class LiveAvControl {
  const LiveAvControl({
    required this.channelId,
    required this.controlCmd,
    this.closeAvType = 0,
    this.switchStreamType = 0,
  });

  final int channelId;

  /// 0=关闭, 1=切换码流, 2=暂停, 3=恢复, 4=关闭双向对讲
  final int controlCmd;

  /// 0=关闭音视频, 1=仅关闭音频, 2=仅关闭视频
  final int closeAvType;

  /// 0=主码流, 1=子码流
  final int switchStreamType;

  static LiveAvControl decode(List<int> body) {
    if (body.length != 4) {
      throw const FormatException('0x9102 body must be exactly 4 bytes');
    }
    final channelId = body[0];
    final controlCmd = body[1];
    final closeAvType = body[2];
    final switchStreamType = body[3];
    if (channelId < 1 ||
        controlCmd > 4 ||
        closeAvType > 2 ||
        switchStreamType > 1) {
      throw const FormatException('0x9102 invalid control fields');
    }
    return LiveAvControl(
      channelId: channelId,
      controlCmd: controlCmd,
      closeAvType: closeAvType,
      switchStreamType: switchStreamType,
    );
  }

  List<int> encode() => [channelId, controlCmd, closeAvType, switchStreamType];
}

/// JT/T 1078 终端音视频属性上报体（`0x1003`，响应平台 `0x9003`，固定 10 字节）。
class Jt1078AvAttributes {
  static List<int> defaultBody() => (Jt808Writer()
        ..byte(6) // 输入音频编码方式: 6=G.711A
        ..byte(1) // 输入音频声道数: 1
        ..byte(0) // 输入音频采样率: 0=8kHz
        ..byte(1) // 输入音频采样位数: 1=16bit
        ..word(320) // 音频帧长度
        ..byte(1) // 是否支持音频输出: 1=支持
        ..byte(98) // 视频编码方式: 98=H.264
        ..byte(4) // 终端支持的最大音频物理通道数量
        ..byte(4)) // 终端支持的最大视频物理通道数量
      .toBytes();
}

enum Jt1078StreamPhase { connecting, streaming, paused, stopped, failed }

/// 单路 JT/T 1078 媒体推流的只读状态快照（供 UI 展示）。
class Jt1078StreamStatus {
  const Jt1078StreamStatus({
    required this.channelId,
    required this.serverIp,
    required this.tcpPort,
    required this.streamType,
    required this.phase,
    this.packetsSent = 0,
    this.bytesSent = 0,
    this.error = '',
  });

  final int channelId;
  final String serverIp;
  final int tcpPort;
  final int streamType;
  final Jt1078StreamPhase phase;
  final int packetsSent;
  final int bytesSent;
  final String error;
}

/// 标准 JT/T 1078-2016 RTP 封包器（表 19 帧头布局，单包载荷上限 950B）。
class Jt1078Packetizer {
  Jt1078Packetizer({
    required this.phone,
    required this.channelId,
    this.payloadType = 98,
    this.maxPayloadBytes = 950,
  }) : _simBcd = _encodeSimBcd(phone);

  final String phone;
  final int channelId;
  final int payloadType;
  final int maxPayloadBytes;
  final Uint8List _simBcd;
  int _sequence = 0;

  static Uint8List _encodeSimBcd(String phone) {
    final normalized = phone.padLeft(12, '0');
    final out = Uint8List(6);
    for (var i = 0; i < 6; i++) {
      final hi = normalized.codeUnitAt(i * 2) - 48;
      final lo = normalized.codeUnitAt(i * 2 + 1) - 48;
      out[i] = ((hi & 0x0f) << 4) | (lo & 0x0f);
    }
    return out;
  }

  /// 将一帧完整的视频数据（如 H.264 Access Unit）按 1078 规范分片封包。
  /// [dataType]: 0=视频 I 帧, 1=视频 P 帧, 2=视频 B 帧, 3=音频帧。
  List<Uint8List> packFrame({
    required Uint8List payload,
    required int dataType,
    required int timestampMs,
    int lastIFrameInterval = 66,
    int lastFrameInterval = 66,
  }) {
    if (payload.isEmpty) return const [];
    final packets = <Uint8List>[];
    final totalChunks = (payload.length + maxPayloadBytes - 1) ~/ maxPayloadBytes;
    final isAudio = dataType == 3;
    final headerLen = isAudio ? 26 : 30;

    for (var i = 0; i < totalChunks; i++) {
      final start = i * maxPayloadBytes;
      final end = (start + maxPayloadBytes > payload.length)
          ? payload.length
          : start + maxPayloadBytes;
      final chunkLen = end - start;
      final isLast = i == totalChunks - 1;
      // 分包处理标记：0=原子包, 1=首包, 2=尾包, 3=中间包
      final subpacketFlag = totalChunks == 1
          ? 0
          : i == 0
          ? 1
          : isLast
          ? 2
          : 3;

      final out = Uint8List(headerLen + chunkLen);
      final bd = ByteData.sublistView(out);
      // 4B 帧头标识 0x30 0x31 0x63 0x64
      out[0] = 0x30;
      out[1] = 0x31;
      out[2] = 0x63;
      out[3] = 0x64;
      // V=2, P=0, X=0, CC=1
      out[4] = 0x81;
      // M(1bit) | PT(7bit)：尾包或原子包置 M=1
      out[5] = ((isLast ? 1 : 0) << 7) | (payloadType & 0x7f);
      // 2B 包序号
      bd.setUint16(6, _sequence & 0xffff, Endian.big);
      _sequence = (_sequence + 1) & 0xffff;
      // 6B SIM BCD
      out.setRange(8, 14, _simBcd);
      // 1B 逻辑通道号
      out[14] = channelId & 0xff;
      // 1B 数据类型(高4位) | 分包标记(低4位)
      out[15] = ((dataType & 0x0f) << 4) | (subpacketFlag & 0x0f);
      // 8B 时间戳（毫秒）
      bd.setUint64(16, timestampMs, Endian.big);
      if (isAudio) {
        bd.setUint16(24, chunkLen, Endian.big);
      } else {
        bd.setUint16(24, lastIFrameInterval & 0xffff, Endian.big);
        bd.setUint16(26, lastFrameInterval & 0xffff, Endian.big);
        bd.setUint16(28, chunkLen, Endian.big);
      }
      out.setRange(headerLen, headerLen + chunkLen, payload, start);
      packets.add(out);
    }
    return packets;
  }
}

/// 最小合法的 H.264 Annex-B Baseline 帧（SPS + PPS + 16x16 IDR 关键帧），
/// 用于用户未指定本地 `.h264` 文件时的开箱即用测试推流。
final Uint8List defaultH264AnnexBStream = Uint8List.fromList(<int>[
  // SPS (NAL type 7): 16x16 Baseline profile level 3.0
  0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0xC0, 0x1E, 0xD9, 0x01, 0x41, 0xFB,
  0x01, 0x10, 0x00, 0x00, 0x03, 0x00, 0x10, 0x00, 0x00, 0x03, 0x01, 0xE0,
  0xF1, 0x42, 0x99, 0x60,
  // PPS (NAL type 8)
  0x00, 0x00, 0x00, 0x01, 0x68, 0xCE, 0x38, 0x80,
  // IDR slice (NAL type 5)
  0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x00, 0x33, 0xFF, 0xFE, 0xF5,
  0x00, 0x04, 0x00, 0x00, 0x03, 0x00, 0x40, 0x00, 0x00, 0x03, 0x00, 0x40,
]);

/// 按 Annex-B 起始码将 H.264 裸流拆分为可按帧推送的 Access Unit 列表。
List<({Uint8List bytes, bool isKeyFrame})> splitH264AccessUnits(
  Uint8List raw,
) {
  final starts = <int>[];
  for (var i = 0; i < raw.length - 3; i++) {
    if (raw[i] == 0 && raw[i + 1] == 0) {
      if (raw[i + 2] == 1) {
        starts.add(i);
        i += 2;
      } else if (i + 3 < raw.length && raw[i + 2] == 0 && raw[i + 3] == 1) {
        starts.add(i);
        i += 3;
      }
    }
  }
  if (starts.isEmpty) {
    return [(bytes: raw, isKeyFrame: true)];
  }
  final nalus = <({Uint8List bytes, int nalType})>[];
  for (var i = 0; i < starts.length; i++) {
    final s = starts[i];
    final e = i + 1 < starts.length ? starts[i + 1] : raw.length;
    final headerOffset = raw[s + 2] == 1 ? 3 : 4;
    if (s + headerOffset >= e) continue;
    final nalType = raw[s + headerOffset] & 0x1f;
    nalus.add((bytes: Uint8List.sublistView(raw, s, e), nalType: nalType));
  }
  // 将 SPS(7)/PPS(8) 与紧随其后的 IDR(5) 合并为一个关键帧单元，保证解码器可直接起播。
  final frames = <({Uint8List bytes, bool isKeyFrame})>[];
  final pendingPrefix = BytesBuilder(copy: false);
  for (final nalu in nalus) {
    if (nalu.nalType == 7 || nalu.nalType == 8 || nalu.nalType == 6) {
      pendingPrefix.add(nalu.bytes);
      continue;
    }
    final isKey = nalu.nalType == 5;
    if (pendingPrefix.length > 0) {
      pendingPrefix.add(nalu.bytes);
      frames.add((bytes: pendingPrefix.takeBytes(), isKeyFrame: isKey));
    } else {
      frames.add((bytes: nalu.bytes, isKeyFrame: isKey));
    }
  }
  if (frames.isEmpty) {
    return [(bytes: raw, isKeyFrame: true)];
  }
  return frames;
}

/// 单路 JT/T 1078 RTP over TCP 实时推流会话。
class Jt1078ChannelSession {
  Jt1078ChannelSession({
    required this.phone,
    required this.request,
    required this.onStatusChanged,
    required this.onLog,
    Uint8List? h264Source,
    this.liveInputMode = false,
    this.fps = 15,
    this.connectTimeout = const Duration(seconds: 8),
  }) : _packetizer = Jt1078Packetizer(
         phone: phone,
         channelId: request.channelId,
       ),
       _frames = splitH264AccessUnits(h264Source ?? defaultH264AnnexBStream),
       _streamType = request.streamType;

  final String phone;
  final LiveAvRequest request;
  final void Function(Jt1078StreamStatus status) onStatusChanged;
  final void Function(String message, {bool error}) onLog;
  bool liveInputMode;
  final int fps;
  final Duration connectTimeout;

  final Jt1078Packetizer _packetizer;
  final List<({Uint8List bytes, bool isKeyFrame})> _frames;

  Socket? _socket;
  Timer? _timer;
  int _frameIndex = 0;
  int _packetsSent = 0;
  int _bytesSent = 0;
  int _streamType;
  int _lastIFrameMs = 0;
  int _lastFrameMs = 0;
  Jt1078StreamPhase _phase = Jt1078StreamPhase.connecting;
  String _error = '';
  bool _closed = false;

  Jt1078StreamStatus get status => Jt1078StreamStatus(
    channelId: request.channelId,
    serverIp: request.serverIp,
    tcpPort: request.tcpPort,
    streamType: _streamType,
    phase: _phase,
    packetsSent: _packetsSent,
    bytesSent: _bytesSent,
    error: _error,
  );

  Future<void> start() async {
    if (_closed) return;
    if (request.tcpPort <= 0) {
      _fail('0x9101 tcpPort is 0; only TCP 1078 streaming is supported');
      return;
    }
    _emitStatus(Jt1078StreamPhase.connecting);
    try {
      final socket = await Socket.connect(
        request.serverIp,
        request.tcpPort,
        timeout: connectTimeout,
      );
      if (_closed) {
        socket.destroy();
        return;
      }
      _socket = socket;
      socket.listen(
        (_) {},
        onError: (Object error) => _fail('1078 TCP error: $error'),
        onDone: () {
          if (!_closed && _phase != Jt1078StreamPhase.stopped) {
            _fail('1078 media server closed connection');
          }
        },
        cancelOnError: true,
      );
      onLog(
        '1078 ch${request.channelId} connected to ${request.serverIp}:${request.tcpPort}',
      );
      _emitStatus(Jt1078StreamPhase.streaming);
      _startPushing();
    } catch (error) {
      _fail('1078 connect failed (${request.serverIp}:${request.tcpPort}): $error');
    }
  }

  void _startPushing() {
    _timer?.cancel();
    _lastFrameMs = DateTime.now().millisecondsSinceEpoch;
    _lastIFrameMs = _lastFrameMs;
    if (liveInputMode) {
      // 实时摄像头模式：由外部硬件编码器回调 pushLiveFrame 驱动封包发送。
      return;
    }
    final intervalMs = (1000 / fps).round().clamp(16, 1000);
    _sendNextFrame();
    _timer = Timer.periodic(Duration(milliseconds: intervalMs), (_) {
      if (_closed || _phase != Jt1078StreamPhase.streaming || liveInputMode) {
        return;
      }
      _sendNextFrame();
    });
  }

  /// 切换实时外部视频帧输入模式（例如手机摄像头硬件 H.264 编码直推）。
  void setLiveInputMode(bool enabled) {
    if (liveInputMode == enabled) return;
    liveInputMode = enabled;
    if (enabled) {
      _timer?.cancel();
      _timer = null;
    } else if (_phase == Jt1078StreamPhase.streaming && !_closed) {
      _startPushing();
    }
  }

  /// 注入一帧实时采集的 H.264 Annex-B 数据并立即按 JT/T 1078 协议封包发送。
  void pushLiveFrame(Uint8List annexBBytes, {required bool isKeyFrame}) {
    if (_closed ||
        _phase != Jt1078StreamPhase.streaming ||
        annexBBytes.isEmpty) {
      return;
    }
    _writeEncodedFrame(annexBBytes, isKeyFrame: isKeyFrame);
  }

  void _sendNextFrame() {
    final frame = _frames[_frameIndex % _frames.length];
    _writeEncodedFrame(frame.bytes, isKeyFrame: frame.isKeyFrame);
  }

  void _writeEncodedFrame(Uint8List bytes, {required bool isKeyFrame}) {
    final socket = _socket;
    if (socket == null || _closed) return;
    _frameIndex++;
    final now = DateTime.now().millisecondsSinceEpoch;
    final deltaFrame = (now - _lastFrameMs).clamp(0, 0xffff);
    final deltaIFrame = (now - _lastIFrameMs).clamp(0, 0xffff);
    _lastFrameMs = now;
    if (isKeyFrame) _lastIFrameMs = now;

    final packets = _packetizer.packFrame(
      payload: bytes,
      dataType: isKeyFrame ? 0 : 1,
      timestampMs: now,
      lastIFrameInterval: deltaIFrame,
      lastFrameInterval: deltaFrame,
    );
    try {
      for (final pkt in packets) {
        socket.add(pkt);
        _packetsSent++;
        _bytesSent += pkt.length;
      }
      // 每 15 帧（约 1 秒）或首帧刷新一次 UI 计数，避免高频重建 UI。
      if (_frameIndex == 1 || _frameIndex % fps == 0) {
        onStatusChanged(status);
      }
    } catch (error) {
      _fail('1078 TCP write failed: $error');
    }
  }

  void pause() {
    if (_closed || _phase != Jt1078StreamPhase.streaming) return;
    _emitStatus(Jt1078StreamPhase.paused);
    onLog('1078 ch${request.channelId} paused');
  }

  void resume() {
    if (_closed || _phase != Jt1078StreamPhase.paused) return;
    _emitStatus(Jt1078StreamPhase.streaming);
    onLog('1078 ch${request.channelId} resumed');
  }

  void switchStream(int streamType) {
    if (_closed) return;
    _streamType = streamType;
    onLog('1078 ch${request.channelId} switched to streamType=$streamType');
    onStatusChanged(status);
  }

  void _fail(String message) {
    if (_closed) return;
    _error = message;
    _timer?.cancel();
    _timer = null;
    _socket?.destroy();
    _socket = null;
    _emitStatus(Jt1078StreamPhase.failed);
    onLog(message, error: true);
  }

  void _emitStatus(Jt1078StreamPhase phase) {
    _phase = phase;
    onStatusChanged(status);
  }

  Future<void> stop() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _timer = null;
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      try {
        await socket.close();
      } catch (_) {
        socket.destroy();
      }
    }
    _emitStatus(Jt1078StreamPhase.stopped);
    onLog('1078 ch${request.channelId} stopped');
  }
}
