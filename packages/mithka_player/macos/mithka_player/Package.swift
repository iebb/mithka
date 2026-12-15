// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "mithka_player",
  platforms: [.macOS("11.0")],
  products: [
    .library(name: "mithka-player", targets: ["mithka_player"])
  ],
  targets: [
    .target(
      name: "mithka_player",
      linkerSettings: [
        .linkedFramework("AVFoundation"),
        .linkedFramework("AVKit")
      ]
    )
  ]
)
