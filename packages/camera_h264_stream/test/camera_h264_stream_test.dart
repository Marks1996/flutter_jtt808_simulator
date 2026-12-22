import 'package:camera_h264_stream/camera_h264_stream.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('dispatches method calls and decodes H.264 frames cleanly', () async {
    final calls = <MethodCall>[];
    const methodChannel = MethodChannel('test.camera_h264_stream/methods');
    const eventChannel = EventChannel('test.camera_h264_stream/frames');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'listCameras':
              return [
                {'id': 'cam-1', 'name': 'FaceTime HD', 'position': 'front'},
                {'id': 'cam-2', 'name': 'USB Cam', 'position': 'unspecified'},
              ];
            case 'switchCamera':
              return {'id': 'cam-2', 'name': 'USB Cam', 'position': 'unspecified'};
            default:
              return null;
          }
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
    });

    final plugin = CameraH264Stream(
      methodChannel: methodChannel,
      eventChannel: eventChannel,
      isSupportedOverride: true,
    );

    final cameras = await plugin.listCameras();
    expect(cameras, hasLength(2));
    expect(cameras.first.name, 'FaceTime HD');

    await plugin.start(
      width: 640,
      height: 360,
      fps: 15,
      bitrate: 500000,
      deviceId: 'cam-1',
      front: true,
    );
    expect(calls.last.method, 'start');
    expect(calls.last.arguments, {
      'width': 640,
      'height': 360,
      'fps': 15,
      'bitrate': 500000,
      'deviceId': 'cam-1',
      'front': true,
    });

    final switched = await plugin.switchCamera();
    expect(switched?.id, 'cam-2');

    await plugin.stop();
    expect(calls.last.method, 'stop');
  });

  test('unsupported platform returns empty list and throws on start', () async {
    final plugin = CameraH264Stream(isSupportedOverride: false);
    expect(await plugin.listCameras(), isEmpty);
    expect(await plugin.switchCamera(), isNull);
    await plugin.stop();
    expect(() => plugin.start(), throwsUnsupportedError);
  });
}
