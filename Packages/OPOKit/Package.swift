// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OPOKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "OPOKit", targets: ["OPOKit"]),
    ],
    targets: [
        .target(name: "OPOKit"),
        .testTarget(name: "OPOKitTests", dependencies: ["OPOKit"]),
    ]
)
