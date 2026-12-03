import AppKit
import NextStepKit

PermissionGuide.handleProbeIfNeeded()      // 权限活探针子进程：必须是第一件事

// 命令行：--seed-credentials 把模型 key 与 flomo webhook 写进钥匙串（条目由本 App 创建，运行时读取不弹授权框）。
// 只打印成败，不打印任何值。
if CommandLine.arguments.contains("--seed-credentials") {
    Credentials.seed().forEach { print($0) }
    exit(0)
}

// 命令行：--l10n-probe 打印当前系统语言下的实际生效语言与几条文案（验证打包后的资源包查表与回落，不建任何窗口）。
// 例：Zapthen --l10n-probe -AppleLanguages "(ja)"
if CommandLine.arguments.contains("--l10n-probe") {
    print("language=\(Localizer.effectiveLanguage) copy=\(L("复制")) ask=\(L("问一下")) quit=\(L("退出 Zapthen")) display=\(Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] as? String ?? "-") reminders=\((Bundle.main.localizedInfoDictionary?["NSRemindersUsageDescription"] as? String ?? "-").prefix(40))")
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.unhideWithoutActivation()       // `open -j`（隐藏启动）之后小条和面板才能上屏；不激活
    if CommandLine.arguments.contains("--ask-selftest") {
        SelfTest.runAsk()
    } else if CommandLine.arguments.contains("--local-selftest") {
        SelfTest.runLocal()         // 0.69.0：本机模型改写 / 接着改 / 问一下，不起界面
    } else if CommandLine.arguments.contains("--signals-selftest") {
        SelfTest.runSignals()       // 卡 54：系统信号读取自检——只读电源断言与进程路径，不起界面、不读写剪贴板，跑完直接 exit
    } else if CommandLine.arguments.contains("--entry-selftest") {
        SelfTest.runEntry()
    } else if CommandLine.arguments.contains("--browsers-selftest") {
        SelfTest.runBrowsers()      // 卡 16：浏览器体检（内核、是否识别为浏览器、AX 策略，可选 --ax-probe=<bundle>）——只读，不起界面，跑完直接 exit
    } else if CommandLine.arguments.contains("--tools-selftest") {
        SelfTest.runTools()         // 卡 17：识别器 / 稿纸 / 二维码 / 书签三格式 / 图片处理自检——临时目录夹具，不起界面、不读写剪贴板，跑完直接 exit
    } else if CommandLine.arguments.contains("--expand-selftest") {
        SelfTest.runExpand()        // 卡 18：片段缩写展开自检——不装键盘监听、不合成按键、文本框在从不上屏的窗口里、不读写剪贴板，跑完直接 exit
    } else if CommandLine.arguments.contains("--sync-selftest") {
        SelfTest.runSync()          // 卡 19：同步文件夹自检——临时目录里模拟两台 Mac，不起界面、不碰真实库 / 钥匙串 / 云盘目录、不读写剪贴板，跑完直接 exit
    } else if CommandLine.arguments.contains("--library-selftest") {
        SelfTest.runLibrary()       // 卡 15：剪贴板记图片与窗口列表模型自检——临时库、假剪贴板，不起界面，跑完直接 exit
    } else if CommandLine.arguments.contains("--clip-selftest") {
        SelfTest.runClip()
    } else if CommandLine.arguments.contains("--excerpt-selftest") {
        SelfTest.runExcerpt()
    } else if CommandLine.arguments.contains("--bar-selftest") {
        SelfTest.runBar()
    } else if CommandLine.arguments.contains("--panel-selftest") {
        SelfTest.runSearch()        // 卡 12：随手面板搜索自检——只跑纯逻辑与目录扫描，不起任何界面、不连真实数据库，跑完直接 exit
    } else if CommandLine.arguments.contains("--underMouse-selftest") {
        SelfTest.runUnderMouse()    // 卡 13：「鼠标下有没有字」白名单自检——只读，不起界面、不登记快捷键，跑完直接 exit
    } else if CommandLine.arguments.contains("--perf-selftest") {
        SelfTest.runPerf()          // 2026-11-18：面板呼出、打字、小条弹出耗时探针——屏幕外，只打印数字，跑完直接 exit
    } else if CommandLine.arguments.contains("--home-selftest") {
        SelfTest.runHome()          // 卡 12：随手面板屏幕外上屏，核对输入框是第一响应者、不激活 App
    } else if CommandLine.arguments.contains("--window-selftest") {
        SelfTest.run()      // 面板放在屏幕外自检（原 --panel-selftest），不连数据库、不注册 URL scheme
    } else {
        let delegate = AppDelegate()
        app.delegate = delegate
    }
    app.run()
}
