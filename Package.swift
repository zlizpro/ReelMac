// swift-tools-version: 5.9
import PackageDescription

let manifestPath = #filePath
let vendor = String(manifestPath[..<manifestPath.lastIndex(of: "/")!]) + "/Vendor"

let package = Package(
    name: "ReelMac",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "GuoDuoCore"
        ),
        .target(
            name: "GuoDuoKit",
            dependencies: ["GuoDuoCore"],
            resources: [.copy("Resources")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "GuoDuoProbe",
            dependencies: ["GuoDuoKit"]
        ),
        .testTarget(
            name: "ReelMacTests",
            dependencies: ["GuoDuoKit", "GuoDuoCore"]
        ),
        .executableTarget(
            name: "GuoDuoPlayerDemo",
            dependencies: ["GuoDuoKit"]
        ),
        .executableTarget(
            name: "ReelMac",
            dependencies: ["GuoDuoKit"],
            swiftSettings: [
                // 让 Swift 编译器能找到本地 vendored 的 Sparkle.framework module
                .unsafeFlags(["-F\(vendor)/SparkleDist"])
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-F\(vendor)/SparkleDist",
                    "-framework", "Sparkle",
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"
                ])
            ]
        ),
    ]
)
