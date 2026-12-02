<p align="center"><img src="assets/icon-256.png" width="96" alt="Zapthen"></p>

# Zapthen

English: A menu bar tool for Mac. Hold the right mouse button for 0.3 seconds anywhere and a panel opens next to the pointer. [Read in English](README.en.md)

Mac 菜单栏小工具。在任何地方按住右键 0.3 秒，指针旁边出来一个面板。

[官网](https://zapthen.com) · [下载最新版](https://github.com/depthsky2016/zapthen/releases/latest) · [更新记录](https://zapthen.com/changelog)

![按住右键之后出来的面板](assets/panel-home-zh-light.webp)

<p align="center"><a href="assets/promo-2026-11-29-9x16.mp4"><img src="assets/promo-2026-11-29-9x16.webp" width="270" alt="Zapthen 29 秒演示，点击播放"></a><br><sub>点图播放 29 秒演示。片中人物和镜头由 AI 生成，故事是虚构的。 · <a href="https://zapthen.com">官网</a></sub></p>

## 它做什么

- **按住右键 0.3 秒，或按 ⌥空格**：出来随手面板。打 wx 回车开微信，打 12*3+4 得 40，打「蓝牙」直接进系统设置里那一页。短按右键还是原来的菜单。
- **选中一段字**：旁边出一条小条，翻译、问 AI、搜索、记成待办都在上面，最可能用的排第一。句子里有时间，记成待办时会自动填上。
- **复制链接**：utm、xsec_token 这类跟踪参数自动去掉。
- **剪贴板与笔记**：复制过的、随手记下的都能搜到，每条带着来源 App、网页和时间。只存在这台 Mac 上。
- **接给你自己的 Claude**：在设置里接上 Claude Code 或 Claude 桌面版，可以直接问「我今天复制过哪些链接」。
- **小工具**：面板里打一句话就出结果，比如「今年还剩几个周末」「这场会多少钱」。源码在本仓库的 [`packs/`](packs)。

![选中文字后旁边的小条](assets/bar-translate.png)

## 安装

到 [Releases](https://github.com/depthsky2016/zapthen/releases/latest) 下载 DMG，拖进「应用程序」。也可以从[官网](https://zapthen.com)下载，是同一个文件。

- macOS 26 或更新，Apple 芯片和 Intel 都支持
- 安装包 11.7 MB，已通过 Apple 公证，装好后自动更新
- 常驻内存约 130 MB（16 GB 的 Mac 上连续运行近 2 天实测）
- 界面 8 种语言：简体中文、繁體中文、English、日本語、한국어、Deutsch、Français、Español
- 没有账号。目前免费，以后如果收费，会先在官网和更新记录里写明

## 这个仓库里有什么

Zapthen 主程序不开源。这里开源的是可以单独拿出来看、拿出来改的部分：

| 目录 | 内容 |
|---|---|
| [`packs/`](packs) | 10 个小工具的全部源码。每个是一份清单、一段 JavaScript 和一组测试数据 |
| [`docs/writing-a-pack.md`](docs/writing-a-pack.md) | 怎么写一个小工具：文件格式、能用的接口、界面块 |
| [`popclip/`](popclip) | PopClip 扩展，把选中的字交给 Zapthen |

使用上的问题、想要的功能、想加的小工具，都可以开 [issue](https://github.com/depthsky2016/zapthen/issues)。

## 小工具

![九个小工具的分享图](assets/packs-overview.png)

| 小工具 | 在面板里打 | 得到 |
|---|---|---|
| [上班赚钱计时器](packs/salary-ticker) | 今天赚了多少 | 今天已经赚到的钱，每秒在跳 |
| [赚回来换算](packs/earn-back) | 买 3999 | 买这件东西要上几天班 |
| [还有几天放假](packs/holiday-countdown) | 几天放假 | 离下个假期还要上几天班，调休补班算在内 |
| [拼假](packs/leave-planner) | 国庆怎么请 | 请 3 天休 13 天这样的请假方案 |
| [今年还剩](packs/weekends-left) | 今年还剩几个周末 | 剩几个周末、几天班、几天法定假日 |
| [会议成本](packs/meeting-cost) | 会议成本 8 人 45 分钟 | 这场会花掉多少钱 |
| [带薪如厕](packs/paid-toilet) | 带薪如厕 | 进去计时，出来算这一趟赚了多少 |
| [今天吃什么](packs/what-to-eat) | 今天吃什么 | 替你抽一个，最近 7 次不重复 |
| [摸鱼运势](packs/fish-fortune) | 摸鱼运势 | 每天一签 |
| [黑话词典](packs/jargon) | 抓手什么意思 | 一句大白话的解释和一个例句 |

小工具在 Zapthen 里运行时拿不到文件、剪贴板和网络，只能用清单里声明过的接口。工资这类数字只存在本机，分享图上默认打码。

### 自己写一个

一个小工具是三个文件：

```
packs/<id>/
  pack.json    清单：名字、口令、用到哪些接口
  main.js      逻辑：纯函数，输入输出都是 JSON
  tests.json   测试数据
```

最短的例子看 [`packs/weekends-left`](packs/weekends-left)，完整说明看 [`docs/writing-a-pack.md`](docs/writing-a-pack.md)。写好了提 PR，合并后我会测试并发布到线上目录，装了 Zapthen 的人不用更新 App 就能用上。

## 同一个开发者的其他 Mac 工具

- [Shotbox](https://github.com/depthsky2016/shotbox)：截图后在本机识别图里的字，记得一个词就能搜回原图。免费，开源。
- [Filewise](https://github.com/depthsky2016/filewise)：会读文件内容的文件管理器，把「下载 (3).pdf」改成看得懂的名字。免费，开源。

## 许可

本仓库里的小工具源码、文档和 PopClip 扩展按 [MIT](LICENSE) 许可。Zapthen 主程序、名称和图标不在此列。

联系：zapthen@zapthen.com
