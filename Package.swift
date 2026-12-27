// swift-tools-version: 5.9
import PackageDescription

let manifestPath = #filePath
let vendor = String(manifestPath[..<manifestPath.lastIndex(of: "/")!]) + "/Vendor"

let package = Package(
    name: "GuoDuoMac",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "LvguoCoreC",
            path: "CoreLib",
            publicHeadersPath: "include",
            linkerSettings: [
                .unsafeFlags(["\(vendor)/liblvguo_core.a", "-framework", "Security"])
            ]
        ),
        .target(
            name: "GuoDuoCore",
            dependencies: ["LvguoCoreC"]
        ),
        .target(
            name: "GuoDuoKit",
            dependencies: ["GuoDuoCore"],
            resources: [.copy("Resources")]
        ),
        .executableTarget(
            name: "GuoDuoProbe",
            dependencies: ["GuoDuoKit"]
        ),
        .executableTarget(
            name: "GuoDuoPlayerDemo",
            dependencies: ["GuoDuoKit"]
        ),
        .executableTarget(
            name: "GuoDuoMac",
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
