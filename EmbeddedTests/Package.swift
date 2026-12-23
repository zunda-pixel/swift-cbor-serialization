// swift-tools-version: 6.4

import PackageDescription

// The library's checks as a program, because Swift Testing does not run in Embedded
// Swift. It is built for Embedded Swift on WebAssembly and run in a Wasm runtime,
// where `Int` has 32 bits and a trap ends the program.
let package = Package(
  name: "EmbeddedTests",
  platforms: [
    .macOS("27")
  ],
  dependencies: [
    .package(name: "swift-cbor-serialization", path: ".."),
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
    .executableTarget(
      name: "EmbeddedTests",
      dependencies: [
        .product(name: "CBORSerialization", package: "swift-cbor-serialization"),
        .product(name: "CBOR", package: "swift-cbor"),
        .product(name: "Serialization", package: "swift-serialization"),
      ],
      swiftSettings: [
        .enableExperimentalFeature("Lifetimes"),
        .enableExperimentalFeature("SuppressedAssociatedTypesWithDefaults"),
      ],
      linkerSettings: [
        // Code from `@CommonDeserializable` matches the names of fields as `String`
        // compares, which needs Unicode's tables.
        .linkedLibrary("swiftUnicodeDataTables", .when(platforms: [.wasi]))
      ]
    )
  ]
)
