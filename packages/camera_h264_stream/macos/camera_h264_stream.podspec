Pod::Spec.new do |s|
  s.name             = 'camera_h264_stream'
  s.version          = '0.1.0'
  s.summary          = 'Native macOS camera capture with VideoToolbox H.264 Annex-B streaming.'
  s.description      = <<-DESC
Captures macOS camera video via AVFoundation and emits hardware-encoded H.264 Annex-B frames via VideoToolbox.
                       DESC
  s.homepage         = 'https://example.invalid/camera_h264_stream'
  s.license          = { :type => 'LicenseRef-MITNC-1.0' }
  s.author           = { 'JT808 Simulator' => 'dev@example.invalid' }
  s.source           = { :path => '.' }
  s.source_files     = 'camera_h264_stream/Sources/camera_h264_stream/**/*.swift'
  s.dependency 'FlutterMacOS'
  s.frameworks       = 'AVFoundation', 'CoreMedia', 'CoreVideo', 'VideoToolbox'

  s.platform = :osx, '12.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'
end
