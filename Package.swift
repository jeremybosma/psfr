// swift-tools-version:5.10
import PackageDescription

let vendor = "\(Context.packageDirectory)/vendor"
let brew = "/opt/homebrew"

let package = Package(
    name: "PS5FrameGen",
    platforms: [.macOS("27.0")],
    targets: [
        .target(
            name: "CChiakiShim",
            cSettings: [.unsafeFlags(["-I\(vendor)/chiaki-ng/lib/include", "-I\(vendor)/build/lib/include"])],
            linkerSettings: [
                .unsafeFlags([
                    "-L\(vendor)/build/lib", "-L\(vendor)/build/third-party", "-L\(vendor)/build/third-party/nanopb",
                    "-L\(brew)/opt/openssl@3/lib", "-L\(brew)/opt/curl/lib", "-L\(brew)/lib",
                ]),
                .linkedLibrary("chiaki"), .linkedLibrary("jerasure"), .linkedLibrary("gf_complete"),
                .linkedLibrary("protobuf-nanopb"), .linkedLibrary("opus"), .linkedLibrary("json-c"),
                .linkedLibrary("miniupnpc"), .linkedLibrary("event"), .linkedLibrary("curl"),
                .linkedLibrary("ssl"), .linkedLibrary("crypto"), .linkedFramework("CoreServices"),
            ]
        ),
        .target(name: "FGCore"),
        .target(name: "FGRemote", dependencies: ["FGCore", "CChiakiShim"]),
        .executableTarget(name: "PS5FrameGen", dependencies: ["FGCore", "FGRemote"]),
        .executableTarget(name: "fgctl", dependencies: ["FGCore"]),
        .executableTarget(name: "fgbench", dependencies: ["FGCore"]),
        .testTarget(name: "FGCoreTests", dependencies: ["FGCore"]),
    ]
)
