<p align="center"><img src="assets/icon-256.png" width="96" alt="Zapthen"></p>

<h1 align="center">Zapthen</h1>

<p align="center"><b>A free, open-source alternative to PopClip, Paste and Bartender, in one Mac menu bar app.</b></p>

<p align="center">
  <a href="https://zapthen.com/en/?ct=github-zapthen-badge"><img src="https://img.shields.io/badge/Website-zapthen.com-1F2B45?style=for-the-badge&logo=safari&logoColor=white" height="40" alt="Website: zapthen.com"></a>
  &nbsp;
  <a href="https://github.com/depthsky2016/zapthen/releases/latest"><img src="https://img.shields.io/badge/Download-Free%20%C2%B7%20Mac-1F1A13?style=for-the-badge&logo=apple&logoColor=white" height="40" alt="Download"></a>
</p>

<p align="center">English · <a href="README.zh-CN.md">中文</a> · <a href="https://zapthen.com/en/?ct=github-zapthen">Website</a> · <a href="https://github.com/depthsky2016/zapthen/releases/latest">Download</a> · <a href="https://zapthen.com/en/changelog">Changelog</a></p>

<p align="center">
  <a href="https://github.com/depthsky2016/zapthen/stargazers"><img src="https://img.shields.io/github/stars/depthsky2016/zapthen?style=flat-square" alt="Stars"></a>
  <a href="https://github.com/depthsky2016/zapthen/releases/latest"><img src="https://img.shields.io/github/v/release/depthsky2016/zapthen?style=flat-square&label=version" alt="Version"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=flat-square" alt="MIT"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black?style=flat-square&logo=apple" alt="macOS 26+">
</p>

<p align="center"><a href="https://zapthen.com/en/?ct=github-zapthen-hero"><img src="assets/hero-en.png" width="880" alt="A selected line of text with the Zapthen bar beside it, Translate first"></a></p>

```sh
brew install --cask gatheon-apps/tap/zapthen
```

Select text and a small bar appears with the action you most likely want first. Hold the right mouse button for 0.3 seconds anywhere, or press ⌥Space, and a panel opens next to the pointer. Everything you copy is searchable later, with the app and page it came from.

![The panel that opens after holding the right mouse button](assets/panel-home-en-light.webp)

## What it replaces

| If you use | What it does | Price | In Zapthen (free) |
|---|---|---|---|
| PopClip | Buttons above selected text | Paid, one-time | A bar above selected text, with the most likely action first |
| Bob / Easydict | Translate selected text | Freemium / free | Foreign text gets Translate first, done on-device with system translation |
| Raycast / Alfred | Launch apps, calculate, find settings | Raycast Pro $10/mo, Alfred Powerpack £40 | Hold right-click or ⌥Space: find apps, do math, jump into System Settings |
| Paste / Maccy | Clipboard history | Paste $29.99/yr, Maccy free | Text, links and images, searchable; paste recent items into any field |
| Bartender / Ice | Hide menu bar icons | Bartender paid | One « in the menu bar, click to show the rest (macOS 27) |
| Stretchly / Time Out | Break reminders | Free / $19.99/yr | Sitting, water and eye reminders that stay quiet in meetings and videos |

It does not try to be any of them in full. It covers the part most people use every day, in one place, with no account.

## Install

```sh
brew install --cask gatheon-apps/tap/zapthen
```

Or download the DMG from [Releases](https://github.com/depthsky2016/zapthen/releases/latest) and drag it to Applications. The file on the [website](https://zapthen.com/en/?ct=github-zapthen) is the same one.

- macOS 26 or later, Apple silicon and Intel
- About 11.3 MB, notarized by Apple, updates itself
- About 130 MB of memory while running (measured on a 16 GB Mac after nearly 2 days of continuous use)
- 8 interface languages: English, 简体中文, 繁體中文, 日本語, 한국어, Deutsch, Français, Español
- Free, no account

## Build from source

```sh
brew install xcodegen
./build.sh          # output: dist/Zapthen.app, ad-hoc signed
```

Needs macOS 26 and Xcode. A build from source:

- uses the bundle ID `dev.local.zapthen`, so it asks for Accessibility permission again and does not share settings with the official build;
- sends no usage statistics and has no auto-update unless you pass the addresses listed at the top of `build.sh`;
- uses only the tools and extension list shipped in the repository, without fetching the online catalog;
- runs AI actions through the OpenAI-compatible endpoint, model and key you enter in Settings.

The official build and a build from source keep their data in the same folder (`~/Library/Application Support/Zapthen`). Quit one before opening the other.

Tests: `cd Kit && swift test`.

## Privacy

- Clipboard history, notes and everything you select stay on this Mac. There is no account.
- Text leaves the Mac only when you pick an action that needs the network: asking your AI service, saving to flomo, or opening a search in the browser. System translation, copy, paste and dictionary lookup run locally.
- The official build sends anonymous usage events (feature used, app and system version, a random install ID), never your text, URLs or file names. You can turn it off in Settings. A build from source sends nothing.

## What is in this repository

| Folder | Contents |
|---|---|
| [`App/`](App) | The macOS app: menu bar, panel, selection bar, settings |
| [`Kit/`](Kit) | `NextStepKit`, the logic shared by the app and tests: ranking, clipboard store, packs runtime |
| [`packs/`](packs) | Small tools. Each one is a manifest, one JavaScript file and a set of test vectors. How to write one: [`docs/writing-a-pack.md`](docs/writing-a-pack.md) |
| [`popclip/`](popclip) | A PopClip extension that hands the selected text to Zapthen, if you want to keep PopClip as the trigger |
| `Helper/` | `zapthen-mcp`, the bridge that lets Claude Code or Claude Desktop query your clipboard history |

Issues and pull requests are welcome, especially new small tools and reports of apps where the selection bar does not appear.

## About the developer

I have a day job and build products with AI in the two hours I get each evening. I write down how it all works at [Side Giants](https://sidegiants.com/en/?ct=github-zapthen) and post shorter notes [on X](https://x.com/sidegiants). More tools and recent posts are on [my GitHub profile](https://github.com/depthsky2016).

- [Filewise](https://github.com/depthsky2016/filewise): renames files by what is inside them, on-device. An open-source Hazel alternative that needs no rules.
- [Shotbox](https://github.com/depthsky2016/shotbox): reads the text in every screenshot on-device, so you can find it later by any word.
- [Freshen](https://github.com/depthsky2016/freshen): checks every app on your Mac for updates at once, installs them in one click and keeps the old version for 3 days.

## License

[MIT](LICENSE). The name Zapthen and its icon are not covered by the license; see [TRADEMARK.md](TRADEMARK.md). Third-party notices: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

Contact: zapthen@zapthen.com
