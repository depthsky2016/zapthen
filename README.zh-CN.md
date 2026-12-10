<p align="center"><img src="assets/icon-256.png" width="96" alt="Zapthen"></p>

<h1 align="center">Zapthen</h1>

<p align="center"><b>免费开源的 Mac 菜单栏工具，把 PopClip、Paste、Bartender 常用的那部分放进一个 App。</b></p>

<p align="center">
  <a href="https://zapthen.com/?ct=github-zapthen-badge"><img src="https://img.shields.io/badge/%E5%AE%98%E7%BD%91-zapthen.com-1F2B45?style=for-the-badge&logo=safari&logoColor=white" height="40" alt="官网: zapthen.com"></a>
  &nbsp;
  <a href="https://github.com/depthsky2016/zapthen/releases/latest"><img src="https://img.shields.io/badge/%E4%B8%8B%E8%BD%BD-%E5%85%8D%E8%B4%B9%20%C2%B7%20Mac-1F1A13?style=for-the-badge&logo=apple&logoColor=white" height="40" alt="下载"></a>
</p>

<p align="center"><a href="README.md">English</a> · 中文 · <a href="https://zapthen.com/?ct=github-zapthen">官网</a> · <a href="https://github.com/depthsky2016/zapthen/releases/latest">下载</a> · <a href="https://zapthen.com/changelog">更新记录</a></p>

<p align="center">
  <a href="https://github.com/depthsky2016/zapthen/stargazers"><img src="https://img.shields.io/github/stars/depthsky2016/zapthen?style=flat-square" alt="Stars"></a>
  <a href="https://github.com/depthsky2016/zapthen/releases/latest"><img src="https://img.shields.io/github/v/release/depthsky2016/zapthen?style=flat-square&label=version" alt="Version"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="MIT"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black?style=flat-square&logo=apple" alt="macOS 26+">
</p>

<p align="center"><a href="https://zapthen.com/?ct=github-zapthen-hero"><img src="assets/hero-zh.png" width="880" alt="一行被选中的大字，旁边是 Zapthen 的小条，翻译排在第一个"></a></p>

```sh
brew install --cask gatheon-apps/tap/zapthen
```

选中一段字，旁边出一条小条，最可能用的那一步排第一。在任何地方按住右键 0.3 秒，或按 ⌥空格，指针旁边出来一个面板。复制过的东西以后都能搜到，带着来源 App 和网页。

![按住右键之后出来的面板](assets/panel-home-zh-light.webp)

## 它替你省掉哪几个

| 你可能在用的 | 它干什么 | 价格 | Zapthen 里怎么做（免费） |
|---|---|---|---|
| PopClip | 选中文字弹出一排按钮 | 付费买断 | 选中文字弹出小条，按内容把最可能的那一步排第一 |
| Bob / Easydict | 划词翻译 | Bob 免费加内购，Easydict 免费 | 选中外文，翻译排第一，用系统翻译在本机完成 |
| Raycast / Alfred / uTools | 启动 App、算数、搜设置 | Raycast Pro 每月 10 美元，Alfred Powerpack 40 英镑 | 按住右键或 ⌥空格出面板，拼音首字母搜 App，一句话算汇率、房贷、个税 |
| Paste / Maccy | 剪贴板历史 | Paste 每年 29.99 美元，Maccy 免费 | 文字、链接、图片都记，能搜，任何输入框里按住右键贴最近几条 |
| Bartender / Ice | 收起菜单栏图标 | Bartender 付费 | 菜单栏只留一个 «，点一下放出（需要 macOS 27） |
| Stretchly / Time Out | 休息提醒 | 免费 / 每年 19.99 美元 | 久坐、喝水、护眼提醒，开会和看视频时自动安静 |

每一款它都只做了大家每天在用的那部分，放在一个地方，不用账号。

## 安装

```sh
brew install --cask gatheon-apps/tap/zapthen
```

也可以到 [Releases](https://github.com/depthsky2016/zapthen/releases/latest) 下载 DMG，拖进「应用程序」。[官网](https://zapthen.com/?ct=github-zapthen)上的是同一个文件。

- macOS 26 或更新，Apple 芯片和 Intel 都支持
- 安装包约 12 MB，已通过 Apple 公证，装好后自动更新
- 常驻内存约 130 MB（16 GB 的 Mac 上连续运行近 2 天实测）
- 界面 8 种语言：简体中文、繁體中文、English、日本語、한국어、Deutsch、Français、Español
- 免费，没有账号

## 从源码构建

```sh
brew install xcodegen
./build.sh          # 产物在 dist/Zapthen.app，ad-hoc 签名
```

需要 macOS 26 和 Xcode。自己构建的版本：

- Bundle ID 是 `dev.local.zapthen`，辅助功能权限要重新给一次，设置和官方版不互通；
- 不发任何统计，也不自动更新，除非你按 `build.sh` 开头写的环境变量自己传地址；
- 只用仓库里自带的小工具和扩展清单，不联网取在线目录；
- AI 动作走你在设置里填的接口地址、模型名和 Key（OpenAI 兼容）。

官方版和自己构建的版本用的是同一个数据目录（`~/Library/Application Support/Zapthen`），打开一个之前先退出另一个。

测试：`cd Kit && swift test`。

## 隐私

- 剪贴板历史、笔记和你选中的内容都只存在这台 Mac 上，没有账号。
- 只有你点了需要联网的动作，文字才会发出去：问你自己的 AI 服务、记到 flomo、在浏览器里搜索。系统翻译、复制、粘贴、查词典都在本机完成。
- 官方安装包会发匿名使用统计（用了哪个功能、App 和系统版本、一个随机安装 ID），不含你的文字、网址和文件名，设置里能关。自己构建的版本什么都不发。

## 仓库里有什么

| 目录 | 内容 |
|---|---|
| [`App/`](App) | macOS App 本体：菜单栏、面板、划词小条、设置 |
| [`Kit/`](Kit) | `NextStepKit`，App 和测试共用的逻辑：排序、剪贴板存储、小工具运行时 |
| [`packs/`](packs) | 小工具。每个是一份清单、一个 JavaScript 文件和一组测试用例。怎么写见 [`docs/writing-a-pack.md`](docs/writing-a-pack.md) |
| [`popclip/`](popclip) | 一个 PopClip 扩展，想继续用 PopClip 触发的话，它把选中的字交给 Zapthen |
| `Helper/` | `zapthen-mcp`，让 Claude Code 或 Claude 桌面版查你剪贴板历史的桥 |

欢迎提 issue 和 PR，尤其是新的小工具，以及「在某个 App 里小条不出来」这类反馈。

## 作者和其他工具

我白天社畜，晚上和 AI 一起做产品，留给产品的只有晚上两个小时。这一路怎么做的，我都记录在[业余巨头](https://sidegiants.com/?ct=github-zapthen)；其他工具和最近在写的东西，在[我的 GitHub 主页](https://github.com/depthsky2016)。

加作者[微信](https://sidegiants.com/wx?p=zapthen&s=github) sidegiants，送一款 App 的永久版，有问题也直接找我。

- [Filewise](https://github.com/depthsky2016/filewise)：在本机读懂文件内容，把「下载 (3).pdf」改成看得懂的名字，不用写规则。
- [Shotbox](https://github.com/depthsky2016/shotbox)：截图后在本机识别图里的字，记得一个词就能搜回原图。
- [常新](https://github.com/depthsky2016/freshen)：一次查完 Mac 上所有 App 的更新，点一下装好，旧版留 3 天可还原。

## 许可

[MIT](LICENSE)。Zapthen 这个名字和图标不在许可范围内，见 [TRADEMARK.md](TRADEMARK.md)。第三方声明见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。

联系：zapthen@zapthen.com
