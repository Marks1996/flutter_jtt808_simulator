// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "camera_h264_stream",
  platforms: [
    .macOS("12.0")
  ],
  products: [
    .library(name: "camera-h264-stream", targets: ["camera_h264_stream"])
  ],
  dependencies: [],
  targets: [
    .target(
      name: "camera_h264_stream",
      dependencies: [],
      linkerSettings: [
        .linkedFramework("AVFoundation"),
        .linkedFramework("CoreMedia"),
        .linkedFramework("CoreVideo"),
        .linkedFramework("VideoToolbox"),
      ]
    )
  ]
)
