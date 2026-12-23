// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let settings: [SwiftSetting] = [
  .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("InferIsolatedConformances"),
  .enableUpcomingFeature("ImmutableWeakCaptures"),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
  // The serializers are non-escapable, as swift-serialization's protocols expect.
  .enableExperimentalFeature("Lifetimes"),
  .enableExperimentalFeature("SuppressedAssociatedTypesWithDefaults"),
  .defaultIsolation(nil),
  .strictMemorySafety(),
  // The optimizer warns about code without a source location in release builds of Embedded Swift.
  .treatAllWarnings(as: .error, .when(configuration: .debug)),
]

let package = Package(
  name: "swift-cbor-serialization",
  // swift-serialization needs these.
  platforms: [
    .macOS("27"),
    .iOS("27"),
    .tvOS("27"),
    .watchOS("27"),
    .visionOS("27"),
  ],
  products: [
    .library(name: "CBORSerialization", targets: ["CBORSerialization"])
  ],
  dependencies: [
    // A fork, until brokenhandsio/swift-cbor builds for Embedded Swift.
    .package(
      url: "https://github.com/zunda-pixel/swift-cbor.git",
      branch: "embedded",
      traits: []
    ),
    .package(
      url: "https://github.com/swiftlang/swift-serialization.git",
      .upToNextMinor(from: "0.1.2")
    ),
  ],
  targets: [
    .target(
      name: "CBORSerialization",
      dependencies: [
        .product(name: "CBOR", package: "swift-cbor"),
        .product(name: "Serialization", package: "swift-serialization"),
      ],
      swiftSettings: settings
    ),
    .testTarget(
      name: "CBORSerializationTests",
      dependencies: [
        "CBORSerialization",
        .product(name: "CBOR", package: "swift-cbor"),
        .product(name: "Serialization", package: "swift-serialization"),
      ],
      swiftSettings: settings
    ),
  ]
)
