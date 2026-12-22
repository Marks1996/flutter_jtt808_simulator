# camera_h264_stream

Local Flutter plugin that captures camera video natively and emits hardware-encoded **H.264 Annex-B** frames (`00 00 00 01` start codes, SPS/PPS prepended to keyframes) directly over `EventChannel` — uncompressed pixel buffers never cross into Dart.

## Platform support

| Platform | Status | Backend |
|---|---|---|
| Android | Implemented | Camera2 `Surface` + `MediaCodec` (`video/avc`) |
| iOS | Implemented | `AVCaptureSession` + `VideoToolbox` (`VTCompressionSession`) |
| macOS | Implemented | `AVCaptureSession` + `VideoToolbox` (`VTCompressionSession`) |
| Windows | Planned | Can be added under `windows/` with Media Foundation on a Windows host |

## Host app permissions

- **Android** (`AndroidManifest.xml`): `android.permission.CAMERA` (also declared by plugin manifest)
- **iOS** (`ios/Runner/Info.plist`): `NSCameraUsageDescription`
- **macOS** (`macos/Runner/Info.plist` + entitlements): `NSCameraUsageDescription` and `com.apple.security.device.camera`
