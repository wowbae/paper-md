// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PaperGit",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "PaperGit", targets: ["PaperGit"])],
    targets: [
        .binaryTarget(name: "CLibgit2", path: "CLibgit2.xcframework"),
        .target(name: "PaperGit", dependencies: ["CLibgit2"], linkerSettings: [
            .linkedFramework("Security"), .linkedFramework("CoreFoundation"), .linkedLibrary("iconv")
        ]),
        .testTarget(name: "PaperGitTests", dependencies: ["PaperGit", "CLibgit2"])
    ]
)
