import AVFoundation
import CoreMedia
import CoreVideo
import Flutter
import Foundation
import VideoToolbox

/// iOS camera capture + VideoToolbox hardware H.264 Annex-B encoder plugin.
/// Emits raw Annex-B NAL units (`00 00 00 01` start codes) with SPS/PPS
/// prepended before every IDR keyframe.
public final class CameraH264StreamPlugin: NSObject, FlutterPlugin,
  FlutterStreamHandler, AVCaptureVideoDataOutputSampleBufferDelegate
{
  private let sessionQueue = DispatchQueue(label: "com.marks.camera_h264_stream.encoder")

  private var methodChannel: FlutterMethodChannel?
  private var eventChannel: FlutterEventChannel?
  private var eventSink: FlutterEventSink?
  private var captureSession: AVCaptureSession?
  private var compressionSession: VTCompressionSession?
  private var activeDeviceId: String?
  private var preferFront = false
  private var width: Int32 = 640
  private var height: Int32 = 360
  private var fps: Int32 = 15
  private var bitrate: Int32 = 500_000
  private var running = false

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = CameraH264StreamPlugin()
    let methodChannel = FlutterMethodChannel(
      name: "com.marks.camera_h264_stream/methods",
      binaryMessenger: registrar.messenger()
    )
    let eventChannel = FlutterEventChannel(
      name: "com.marks.camera_h264_stream/frames",
      binaryMessenger: registrar.messenger()
    )
    instance.methodChannel = methodChannel
    instance.eventChannel = eventChannel
    registrar.addMethodCallDelegate(instance, channel: methodChannel)
    eventChannel.setStreamHandler(instance)
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    eventChannel?.setStreamHandler(nil)
    eventSink = nil
    sessionQueue.sync {
      stopOnQueue()
    }
  }

  deinit {
    stopOnQueue()
  }

  public func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    eventSink = events
    return nil
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "listCameras":
      result(discoverCameras().map(deviceMap))
    case "start":
      let args = call.arguments as? [String: Any] ?? [:]
      width = Int32(min(max((args["width"] as? Int) ?? 640, 160), 1920))
      height = Int32(min(max((args["height"] as? Int) ?? 360, 120), 1080))
      fps = Int32(min(max((args["fps"] as? Int) ?? 15, 5), 30))
      bitrate = Int32(min(max((args["bitrate"] as? Int) ?? 500_000, 100_000), 4_000_000))
      if let front = args["front"] as? Bool {
        preferFront = front
      }
      let requestedId = args["deviceId"] as? String
      requestPermissionAndStart(deviceId: requestedId, result: result)
    case "stop":
      sessionQueue.async { [weak self] in
        self?.stopOnQueue()
        DispatchQueue.main.async { result(nil) }
      }
    case "switchCamera":
      let devices = discoverCameras()
      guard !devices.isEmpty else {
        result(
          FlutterError(
            code: "CAMERA_UNAVAILABLE",
            message: "No camera available",
            details: nil
          )
        )
        return
      }
      let nextDevice: AVCaptureDevice
      if let currentId = activeDeviceId,
        let index = devices.firstIndex(where: { $0.uniqueID == currentId })
      {
        nextDevice = devices[(index + 1) % devices.count]
      } else {
        nextDevice = devices[0]
      }
      preferFront = nextDevice.position == .front
      let payload = deviceMap(nextDevice)
      if running {
        requestPermissionAndStart(deviceId: nextDevice.uniqueID) { error in
          if let error = error {
            result(error)
          } else {
            result(payload)
          }
        }
      } else {
        activeDeviceId = nextDevice.uniqueID
        result(payload)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func discoverCameras() -> [AVCaptureDevice] {
    AVCaptureDevice.DiscoverySession(
      deviceTypes: [.builtInWideAngleCamera],
      mediaType: .video,
      position: .unspecified
    ).devices
  }

  private func deviceMap(_ device: AVCaptureDevice) -> [String: String] {
    let position: String
    switch device.position {
    case .front: position = "front"
    case .back: position = "back"
    default: position = "unspecified"
    }
    return [
      "id": device.uniqueID,
      "name": device.localizedName,
      "position": position,
    ]
  }

  private func requestPermissionAndStart(
    deviceId: String?,
    result: @escaping FlutterResult
  ) {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      startInternal(deviceId: deviceId, result: result)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
        DispatchQueue.main.async {
          if granted {
            self?.startInternal(deviceId: deviceId, result: result)
          } else {
            result(
              FlutterError(
                code: "PERMISSION_DENIED",
                message: "Camera permission denied",
                details: nil
              )
            )
          }
        }
      }
    default:
      result(
        FlutterError(
          code: "PERMISSION_DENIED",
          message: "Camera permission denied",
          details: nil
        )
      )
    }
  }

  private func startInternal(deviceId: String?, result: @escaping FlutterResult) {
    sessionQueue.async { [weak self] in
      guard let self = self else { return }
      self.stopOnQueue()

      let devices = self.discoverCameras()
      let preferredPosition: AVCaptureDevice.Position = self.preferFront ? .front : .back
      let chosen = deviceId.flatMap { id in devices.first(where: { $0.uniqueID == id }) }
        ?? devices.first(where: { $0.position == preferredPosition })
        ?? devices.first
        ?? AVCaptureDevice.default(for: .video)
      guard let device = chosen, let input = try? AVCaptureDeviceInput(device: device) else {
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: "CAMERA_UNAVAILABLE",
              message: "No camera available",
              details: nil
            )
          )
        }
        return
      }

      var vtSession: VTCompressionSession?
      let status = VTCompressionSessionCreate(
        allocator: kCFAllocatorDefault,
        width: self.width,
        height: self.height,
        codecType: kCMVideoCodecType_H264,
        encoderSpecification: nil,
        imageBufferAttributes: nil,
        compressedDataAllocator: nil,
        outputCallback: Self.vtOutputCallback,
        refcon: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()),
        compressionSessionOut: &vtSession
      )
      guard status == noErr, let encoder = vtSession else {
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: "ENCODER_INIT",
              message: "VTCompressionSessionCreate failed: \(status)",
              details: nil
            )
          )
        }
        return
      }

      VTSessionSetProperty(encoder, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
      VTSessionSetProperty(
        encoder,
        key: kVTCompressionPropertyKey_AllowFrameReordering,
        value: kCFBooleanFalse
      )
      VTSessionSetProperty(
        encoder,
        key: kVTCompressionPropertyKey_ProfileLevel,
        value: kVTProfileLevel_H264_Baseline_AutoLevel
      )
      VTSessionSetProperty(
        encoder,
        key: kVTCompressionPropertyKey_ExpectedFrameRate,
        value: NSNumber(value: self.fps)
      )
      VTSessionSetProperty(
        encoder,
        key: kVTCompressionPropertyKey_MaxKeyFrameInterval,
        value: NSNumber(value: self.fps * 2)
      )
      VTSessionSetProperty(
        encoder,
        key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration,
        value: NSNumber(value: 2.0)
      )
      VTSessionSetProperty(
        encoder,
        key: kVTCompressionPropertyKey_AverageBitRate,
        value: NSNumber(value: self.bitrate)
      )
      VTCompressionSessionPrepareToEncodeFrames(encoder)
      self.compressionSession = encoder

      let session = AVCaptureSession()
      session.beginConfiguration()
      if self.width <= 640 && session.canSetSessionPreset(.vga640x480) {
        session.sessionPreset = .vga640x480
      } else if self.width <= 1280 && session.canSetSessionPreset(.hd1280x720) {
        session.sessionPreset = .hd1280x720
      } else if session.canSetSessionPreset(.hd1920x1080) {
        session.sessionPreset = .hd1920x1080
      }
      if session.canAddInput(input) {
        session.addInput(input)
      }
      let output = AVCaptureVideoDataOutput()
      output.alwaysDiscardsLateVideoFrames = true
      output.videoSettings = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(
          kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        )
      ]
      output.setSampleBufferDelegate(self, queue: self.sessionQueue)
      if session.canAddOutput(output) {
        session.addOutput(output)
      }
      session.commitConfiguration()

      self.activeDeviceId = device.uniqueID
      self.captureSession = session
      self.running = true
      session.startRunning()

      DispatchQueue.main.async { result(nil) }
    }
  }

  private func stopOnQueue() {
    running = false
    captureSession?.stopRunning()
    captureSession = nil
    if let encoder = compressionSession {
      VTCompressionSessionInvalidate(encoder)
      compressionSession = nil
    }
  }

  public func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard running, let encoder = compressionSession,
      let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
    else { return }
    let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
    VTCompressionSessionEncodeFrame(
      encoder,
      imageBuffer: pixelBuffer,
      presentationTimeStamp: pts,
      duration: duration,
      frameProperties: nil,
      sourceFrameRefcon: nil,
      infoFlagsOut: nil
    )
  }

  private static let vtOutputCallback: VTCompressionOutputCallback = {
    refcon, _, status, _, sampleBuffer in
    guard status == noErr,
      let refcon = refcon,
      let sampleBuffer = sampleBuffer,
      CMSampleBufferDataIsReady(sampleBuffer)
    else { return }
    let plugin = Unmanaged<CameraH264StreamPlugin>.fromOpaque(refcon).takeUnretainedValue()
    plugin.emitEncodedSample(sampleBuffer)
  }

  private func emitEncodedSample(_ sampleBuffer: CMSampleBuffer) {
    guard running else { return }
    let attachments =
      CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
      as? [[CFString: Any]]
    let notSync = (attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
    let isKeyFrame = !notSync

    var annexB = Data()
    let startCode: [UInt8] = [0x00, 0x00, 0x00, 0x01]

    if isKeyFrame, let desc = CMSampleBufferGetFormatDescription(sampleBuffer) {
      var spsPtr: UnsafePointer<UInt8>?
      var spsSize = 0
      var ppsPtr: UnsafePointer<UInt8>?
      var ppsSize = 0
      if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
        desc,
        parameterSetIndex: 0,
        parameterSetPointerOut: &spsPtr,
        parameterSetSizeOut: &spsSize,
        parameterSetCountOut: nil,
        nalUnitHeaderLengthOut: nil
      ) == noErr,
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
          desc,
          parameterSetIndex: 1,
          parameterSetPointerOut: &ppsPtr,
          parameterSetSizeOut: &ppsSize,
          parameterSetCountOut: nil,
          nalUnitHeaderLengthOut: nil
        ) == noErr,
        let sps = spsPtr,
        let pps = ppsPtr
      {
        annexB.append(contentsOf: startCode)
        annexB.append(sps, count: spsSize)
        annexB.append(contentsOf: startCode)
        annexB.append(pps, count: ppsSize)
      }
    }

    guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
    var totalLength = 0
    var dataPointer: UnsafeMutablePointer<Int8>?
    guard CMBlockBufferGetDataPointer(
      blockBuffer,
      atOffset: 0,
      lengthAtOffsetOut: nil,
      totalLengthOut: &totalLength,
      dataPointerOut: &dataPointer
    ) == kCMBlockBufferNoErr,
      let rawPtr = dataPointer
    else { return }

    var offset = 0
    while offset + 4 <= totalLength {
      var naluLen: UInt32 = 0
      memcpy(&naluLen, rawPtr.advanced(by: offset), 4)
      naluLen = CFSwapInt32BigToHost(naluLen)
      offset += 4
      let len = Int(naluLen)
      if len <= 0 || offset + len > totalLength { break }
      annexB.append(contentsOf: startCode)
      rawPtr.advanced(by: offset).withMemoryRebound(to: UInt8.self, capacity: len) { u8Ptr in
        annexB.append(u8Ptr, count: len)
      }
      offset += len
    }

    guard !annexB.isEmpty else { return }
    let payload = FlutterStandardTypedData(bytes: annexB)
    let deviceId = activeDeviceId ?? ""
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?([
        "bytes": payload,
        "isKeyFrame": isKeyFrame,
        "deviceId": deviceId,
      ])
    }
  }
}
