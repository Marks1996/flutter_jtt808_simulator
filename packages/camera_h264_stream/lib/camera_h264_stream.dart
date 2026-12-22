import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A single hardware-encoded H.264 Annex-B frame (`00 00 00 01` start codes).
/// Keyframes prepend SPS/PPS NAL units so decoders can start mid-stream.
class EncodedH264Frame {
  const EncodedH264Frame({
    required this.bytes,
    required this.isKeyFrame,
    this.deviceId,
  });

  final Uint8List bytes;
  final bool isKeyFrame;
  final String? deviceId;
}

/// Metadata for an available camera capture device.
class CameraH264Device {
  const CameraH264Device({
    required this.id,
    required this.name,
    required this.position,
  });

  final String id;
  final String name;
  final String position;

  factory CameraH264Device.fromMap(Map<Object?, Object?> map) =>
      CameraH264Device(
        id: map['id'] as String? ?? '',
        name: map['name'] as String? ?? '',
        position: map['position'] as String? ?? 'unspecified',
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CameraH264Device &&
          other.id == id &&
          other.name == name &&
          other.position == position;

  @override
  int get hashCode => Object.hash(id, name, position);
}

/// Platform plugin streaming hardware-encoded H.264 Annex-B frames from the
/// host camera without passing uncompressed pixel buffers through Dart.
class CameraH264Stream {
  CameraH264Stream({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    bool? isSupportedOverride,
  }) : _methodChannel = methodChannel ?? defaultMethodChannel,
       _eventChannel = eventChannel ?? defaultEventChannel,
       _supported = isSupportedOverride;

  static const MethodChannel defaultMethodChannel = MethodChannel(
    'com.marks.camera_h264_stream/methods',
  );
  static const EventChannel defaultEventChannel = EventChannel(
    'com.marks.camera_h264_stream/frames',
  );

  static final CameraH264Stream instance = CameraH264Stream();

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final bool? _supported;
  Stream<EncodedH264Frame>? _framesStream;

  bool get isSupported =>
      _supported ??
      (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.macOS));

  Stream<EncodedH264Frame> get frames {
    _framesStream ??= _eventChannel
        .receiveBroadcastStream()
        .map((event) {
          if (event is! Map) return null;
          final raw = event['bytes'];
          if (raw is! Uint8List || raw.isEmpty) return null;
          return EncodedH264Frame(
            bytes: raw,
            isKeyFrame: event['isKeyFrame'] == true,
            deviceId: event['deviceId'] as String?,
          );
        })
        .where((frame) => frame != null)
        .cast<EncodedH264Frame>();
    return _framesStream!;
  }

  /// Enumerates video capture devices on supported platforms.
  Future<List<CameraH264Device>> listCameras() async {
    if (!isSupported) return const [];
    final raw = await _methodChannel.invokeListMethod<Object?>('listCameras');
    if (raw == null) return const [];
    return [
      for (final item in raw)
        if (item is Map) CameraH264Device.fromMap(item),
    ];
  }

  /// Starts camera capture and hardware H.264 Annex-B encoding.
  ///
  /// When [deviceId] is omitted, [front] hints which lens to prefer on mobile.
  Future<void> start({
    int width = 640,
    int height = 360,
    int fps = 15,
    int bitrate = 500000,
    String? deviceId,
    bool? front,
  }) async {
    if (!isSupported) {
      throw UnsupportedError(
        'camera_h264_stream currently implements Android, iOS, and macOS.',
      );
    }
    await _methodChannel.invokeMethod<void>('start', {
      'width': width,
      'height': height,
      'fps': fps,
      'bitrate': bitrate,
      if (deviceId != null && deviceId.isNotEmpty) 'deviceId': deviceId,
      'front': ?front,
    });
  }

  /// Stops camera capture and releases the hardware encoder.
  Future<void> stop() async {
    if (!isSupported) return;
    await _methodChannel.invokeMethod<void>('stop');
  }

  /// Cycles to the next available camera device and returns its metadata.
  Future<CameraH264Device?> switchCamera() async {
    if (!isSupported) return null;
    final raw = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'switchCamera',
    );
    return raw == null ? null : CameraH264Device.fromMap(raw);
  }
}
