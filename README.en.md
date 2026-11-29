<p align="center"><img src="assets/icon-256.png" width="96" alt="Zapthen"></p>

# Zapthen

A menu bar tool for Mac. Hold the right mouse button for 0.3 seconds anywhere and a panel opens next to the pointer.

[Website](https://zapthen.com/en/) · [Download](https://github.com/depthsky2016/zapthen/releases/latest) · [Changelog](https://zapthen.com/en/changelog) · [中文](README.md)

![The panel that opens after holding the right mouse button](assets/panel-home-en-light.webp)

## What it does

- **Hold the right mouse button for 0.3 s, or press ⌥Space**: the panel opens. Type an app name and press Return, type `12*3+4` to get 40, type "Bluetooth" to jump to that page in System Settings. A short right-click still opens the normal menu.
- **Select some text**: a small bar appears next to it with translate, ask AI, search and add a reminder. The most likely action comes first. If the sentence contains a time, the reminder gets it filled in.
- **Copy a link**: tracking parameters such as `utm_*` are removed.
- **Clipboard and notes**: everything you copied or jotted down is searchable, each item with the app, page and time it came from. It stays on this Mac.
- **Connect your own Claude**: connect Claude Code or Claude Desktop in Settings, then ask "which links did I copy today?".
- **Small tools**: type a phrase in the panel and get an answer. Their source is in [`packs/`](packs).

## Install

Download the DMG from [Releases](https://github.com/depthsky2016/zapthen/releases/latest) and drag it to Applications. The file on the [website](https://zapthen.com/en/) is the same one.

- macOS 26 or later, Apple silicon and Intel
- 11.6 MB, notarized by Apple, updates itself
- About 130 MB of memory while running (measured on a 16 GB Mac after nearly 2 days of continuous use)
- 8 interface languages
- No account. Free at the moment; if that changes it will be announced on the website and in the changelog first

## What is in this repository

The Zapthen app itself is closed source. This repository holds the parts that can be read and changed on their own:

| Folder | Contents |
|---|---|
| [`packs/`](packs) | Full source of 10 small tools. Each one is a manifest, one JavaScript file and a set of test vectors |
| [`docs/writing-a-pack.md`](docs/writing-a-pack.md) | How to write one (in Chinese): file format, available APIs, UI blocks |
| [`popclip/`](popclip) | A PopClip extension that hands the selected text to Zapthen |

Questions, feature requests and ideas for new tools are welcome in [issues](https://github.com/depthsky2016/zapthen/issues).

## More Mac tools by the same developer

- [Shotbox](https://github.com/depthsky2016/shotbox): a screenshot tool that reads the text in every capture on-device, so you can find it later by any word. Free and open source.
- [Filewise](https://github.com/depthsky2016/filewise): a file manager that reads file contents and suggests readable names. Free and open source.

## License

The tool source, docs and PopClip extension in this repository are under the [MIT](LICENSE) license. The Zapthen app, name and icon are not included.

Contact: zapthen@zapthen.com
