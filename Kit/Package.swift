// swift-tools-version: 6.0
import PackageDescription

// 核心逻辑 + 面板视图都放在这个包里：单元测试和离屏渲染不需要宿主 App，
// 测试时不会真的拉起 NextStep。
let package = Package(
    name: "NextStepKit",
    defaultLocalization: "en",       // 系统语言不在 8 语里时落英文（键是中文字面量，源语言 zh-Hans）
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "NextStepKit", targets: ["NextStepKit"]),
        // 条目表读写 + MCP 协议：主 App 和命令行小程序 zapthen-mcp 共用，只依赖 Foundation / SQLite3
        .library(name: "ItemsCore", targets: ["ItemsCore"]),
    ],
    targets: [
        .target(name: "ItemsCore", path: "Sources/ItemsCore"),
        // 家族导流共用挑选逻辑：按原样拷自家族导流共用小包（无第三方依赖）
        .target(name: "GatheonFamily", path: "Sources/GatheonFamily"),
        .target(name: "NextStepKit", dependencies: ["ItemsCore", "GatheonFamily"], path: "Sources/NextStepKit", resources: [.process("Resources")]),
        .testTarget(name: "NextStepKitTests", dependencies: ["NextStepKit", "ItemsCore"], path: "Tests/NextStepKitTests", exclude: ["Fixtures"]),
    ],
    swiftLanguageModes: [.v5]
)
