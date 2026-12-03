# Zapthen 第三方许可声明 / Third-party notices

本文件列出 Zapthen 源码依赖或运行时会访问的第三方组件。依据是 `project.yml`、`Kit/Package.swift` 和源码里的网络请求。许可全文以各自上游为准。

This file lists third-party components the Zapthen source depends on or contacts at run time. It is based on `project.yml`, `Kit/Package.swift` and the network calls in the source. Full license texts are those of the upstream projects.

## 一、随构建产物分发的库

| 名称 | 许可 | 用法 | 来源 |
|---|---|---|---|
| Sparkle（`from: 2.9.1`，写这份声明时解析到 2.10.1） | MIT，另含 bsdiff、sais-lite 等内含组件的各自许可 | SwiftPM 依赖，构建时嵌入 App。默认不启用（没有同时设置更新源和公钥时不启动），见 README | https://github.com/sparkle-project/Sparkle |

- Sparkle 的许可全文：`licenses/Sparkle-LICENSE.txt`（取自 2.10.1 标签的 LICENSE）。
- `Kit/Sources/GatheonFamily/` 是 Gatheon 家族导流共用的小包，按原样拷入，同为 MIT，无第三方依赖。
- 除 Sparkle 外没有别的 SwiftPM 依赖。

## 二、运行时访问的公开服务（用户触发的功能才会请求）

| 服务 | 用途 |
|---|---|
| api.frankfurter.dev、cdn.jsdelivr.net（fawazahmed0 currency-api） | 汇率换算小工具 |
| cdn.jsdelivr.net（NateScarlet/holiday-cn） | 节假日数据 |
| www.cloudflare.com/cdn-cgi/trace、api64.ipify.org、stat.ripe.net、data.iana.org、cloudflare-dns.com | 网络诊断小工具 |
| qt.gtimg.cn、hq.sinajs.cn、data-api.binance.vision | 行情小工具 |
| 你自己填写的模型接口 | 「问一下」「改写」、AI 指令和翻译；地址和密钥由你在设置里填，密钥存进钥匙串 |

## 三、随包数据

随包的数据文件见 `Kit/Sources/NextStepKit/Resources/`。每日诗词（DailyPoems.json）只收作者卒于 1900 年之前的古诗文，属公有领域；每日单词（DailyWords.json）的词条、释义和例句为本项目原创，按 CC0-1.0 放弃权利；行情名称表只含证券代码与名称这类事实信息。每个文件头部的 license 与 source 字段写明了各自来源。

## 四、素材

应用图标是 Gatheon 自制的，不包含在 MIT 授权里，见 `TRADEMARK.md`。
