// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AgentLights",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "AgentLights"),
        .testTarget(name: "AgentLightsTests", dependencies: ["AgentLights"])
    ]
)
