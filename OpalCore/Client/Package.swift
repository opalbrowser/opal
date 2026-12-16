// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "OpalCoreClient", platforms: [.macOS(.v13)],
    products: [.library(name: "OpalCoreClient", targets: ["OpalCoreClient"]),
               .executable(name: "OpalCoreProbe", targets: ["OpalCoreProbe"])],
    targets: [.target(name: "OpalCoreClient"),
              .executableTarget(name: "OpalCoreProbe", dependencies: ["OpalCoreClient"]),
              .testTarget(name: "OpalCoreClientTests", dependencies: ["OpalCoreClient"])])
