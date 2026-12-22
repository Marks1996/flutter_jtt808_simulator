import 'dart:async';

import 'package:camera_h264_stream/camera_h264_stream.dart' as camera_plugin;
import 'package:flutter/services.dart';

import '../utils/platform_info.dart';

/// 单帧实时硬编 H.264 Annex-B 视频数据（Android MediaCodec / iOS & macOS VideoToolbox）。
class EncodedH264Frame {
  const EncodedH264Frame({required this.bytes, required this.isKeyFrame});
  final Uint8List bytes;
  final bool isKeyFrame;
}

/// 摄像头实时 H.264 硬编采集桥接接口（测试中可替换实现）。
abstract interface class MobileCameraH264Source {
  bool get isSupported;
  Stream<EncodedH264Frame> get frames;
  Future<void> start({
    int width = 640,
    int height = 360,
    int fps = 15,
    int bitrate = 500000,
    bool front = false,
  });
  Future<void> stop();
  Future<void> switchCamera();
}

/// 统一委托给本地插件 `camera_h264_stream`（支持 Android / iOS / macOS）。
class MobileCameraH264Service implements MobileCameraH264Source {
  MobileCameraH264Service._();
  static final MobileCameraH264Service instance = MobileCameraH264Service._();

  final camera_plugin.CameraH264Stream _plugin =
      camera_plugin.CameraH264Stream.instance;
  Stream<EncodedH264Frame>? _framesStream;

  @override
  bool get isSupported =>
      (PlatformInfo.isAndroid || PlatformInfo.isIOS || PlatformInfo.isMacOS) &&
      _plugin.isSupported;

  @override
  Stream<EncodedH264Frame> get frames {
    _framesStream ??= _plugin.frames.map(
      (frame) =>
          EncodedH264Frame(bytes: frame.bytes, isKeyFrame: frame.isKeyFrame),
    );
    return _framesStream!;
  }

  @override
  Future<void> start({
    int width = 640,
    int height = 360,
    int fps = 15,
    int bitrate = 500000,
    bool front = false,
  }) async {
    if (!isSupported) {
      throw UnsupportedError(
        'Camera H.264 capture is only available on Android, iOS, and macOS',
      );
    }
    await _plugin.start(
      width: width,
      height: height,
      fps: fps,
      bitrate: bitrate,
      front: front,
    );
  }

  @override
  Future<void> stop() async {
    if (!isSupported) return;
    await _plugin.stop();
  }

  @override
  Future<void> switchCamera() async {
    if (!isSupported) return;
    await _plugin.switchCamera();
  }
}
