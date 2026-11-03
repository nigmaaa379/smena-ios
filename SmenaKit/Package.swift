// swift-tools-version: 6.0
// SmenaKit — модели, правила, сетевой клиент и view-модели приложения «насмену».
// Без UIKit/SwiftUI: собирается и тестируется и на macOS/iOS, и на Linux (`swift test`).
import PackageDescription

let package = Package(
    name: "SmenaKit",
    defaultLocalization: "ru",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SmenaKit", targets: ["SmenaKit"]),
    ],
    targets: [
        .target(name: "SmenaKit"),
        .testTarget(
            name: "SmenaKitTests",
            dependencies: ["SmenaKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
