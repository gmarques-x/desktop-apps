// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Notes",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "NotesCore", targets: ["NotesCore"]),
        .library(name: "NotesUI", targets: ["NotesUI"]),
        .executable(name: "Notes", targets: ["NotesApp"])
    ],
    dependencies: [
        .package(path: "../DotfilesUI")
    ],
    targets: [
        .target(
            name: "NotesCore"
        ),
        .target(
            name: "NotesUI",
            dependencies: [
                "NotesCore",
                .product(name: "DotfilesUI", package: "DotfilesUI")
            ],
            linkerSettings: [
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "NotesApp",
            dependencies: [
                "NotesUI"
            ]
        ),
        .testTarget(
            name: "NotesCoreTests",
            dependencies: [
                "NotesCore",
                "NotesUI"
            ]
        )
    ]
)
