import SwiftUI
import AppKit
@testable import NextStepKit

// 2026-12-01 APPSO 投稿配图用的画面：示意用的桌面、文档、名片都是自己画的，小条 / 面板 / 设置页是真视图。

/// 渐变桌面（不带 Desktop 里那张半露的文档）
struct ApsoBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.79, green: 0.85, blue: 0.92), Color(red: 0.89, green: 0.89, blue: 0.92), Color(red: 0.95, green: 0.89, blue: 0.83)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { geo in
                Circle().fill(Color(red: 0.95, green: 0.56, blue: 0.49).opacity(0.45)).frame(width: 220)
                    .offset(x: geo.size.width - 120, y: geo.size.height - 120)
            }
        }
    }
}

struct ApsoTriangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.closeSubpath()
        return p
    }
}

/// 黑色圆角标签 + 指向下方的小三角：标出小条第一个按钮是什么（小条上只有图标，读的人需要一句字）
struct ApsoCallout: View {
    let text: String
    var caretX: CGFloat = 20
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.84)))
            ApsoTriangle().fill(Color.black.opacity(0.84)).frame(width: 14, height: 7).offset(x: caretX - 7)
        }
    }
}

/// 图 01：同一个位置，选中的字不同，小条第一个按钮跟着变（窄画布，小条占宽度约 37%）
struct ApsoDocScene: View {
    let title: String, note: String, selected: String
    let first: String
    let bar: BarModel
    var body: some View {
        ZStack(alignment: .topLeading) {
            ApsoBackdrop()
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white).frame(width: 448, height: 240)
                .shadow(color: .black.opacity(0.08), radius: 12, y: 3).offset(x: 16, y: 16)
            Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.black.opacity(0.86)).offset(x: 36, y: 34)
            ApsoCallout(text: first).offset(x: 30, y: 78)
            BarView(model: bar).offset(x: 30, y: 121)
            Text(selected).font(.system(size: 17)).foregroundStyle(Color.black.opacity(0.86))
                .background(Color(nsColor: .selectedTextBackgroundColor).opacity(0.5)).offset(x: 36, y: 166)
        }
        .frame(width: 480, height: 215, alignment: .topLeading).clipped()
    }
}

/// 示例名片（虚构）：左上品牌、姓名、职位，左下联系方式，右下留空给小条
struct ApsoBusinessCard: View {
    var highlight = false
    private func line(_ t: String, _ size: CGFloat, _ w: Font.Weight = .regular, _ c: Color = Color.black.opacity(0.85)) -> some View {
        Text(t).font(.system(size: size, weight: w)).foregroundStyle(c)
            .padding(.horizontal, 3).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(highlight ? Color(red: 0.2, green: 0.5, blue: 1).opacity(0.16) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(highlight ? Color(red: 0.2, green: 0.5, blue: 1).opacity(0.75) : .clear, lineWidth: 1.2))
    }
    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(colors: [Color.white, Color(red: 0.95, green: 0.97, blue: 1.0)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
            Circle().fill(LinearGradient(colors: [Color(red: 0.25, green: 0.45, blue: 0.95), Color(red: 0.5, green: 0.3, blue: 0.9)], startPoint: .top, endPoint: .bottom))
                .frame(width: 44, height: 44).offset(x: 336, y: 24)
            VStack(alignment: .leading, spacing: 5) {
                line("星河数据", 20, .semibold, Color(red: 0.2, green: 0.3, blue: 0.7))
                Spacer().frame(height: 16)
                line("周明远", 30, .bold)
                line("产品经理", 15, .regular, Color.black.opacity(0.6))
                Spacer().frame(height: 26)
                line("手机  138 0000 1234", 14)
                line("mingyuan.zhou@example.com", 14)
            }.padding(.leading, 28).padding(.top, 26)
        }
        .frame(width: 400, height: 236)
    }
}

enum ApsoCardStep { case press, recognizing, bar, result }

struct ApsoCardScene: View {
    let step: ApsoCardStep
    let first: String
    let bar: BarModel
    let result: AnyView
    private let ring = CGPoint(x: 330, y: 206)
    private func pill(_ t: String) -> some View {
        Text(t).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.84)))
    }
    var body: some View {
        ZStack(alignment: .topLeading) {
            ApsoBackdrop()
            ApsoBusinessCard(highlight: step != .press).offset(x: 20, y: 20)
            if step == .press || step == .recognizing {
                Circle().stroke(Color(red: 0.95, green: 0.45, blue: 0.3), lineWidth: 3).frame(width: 44, height: 44)
                    .background(Circle().fill(Color(red: 0.95, green: 0.45, blue: 0.3).opacity(0.18)))
                    .offset(x: ring.x - 22, y: ring.y - 22)
                pill(step == .press ? "按住右键 0.3 秒" : "识别图上的字…").offset(x: ring.x - 60, y: ring.y + 30)
            }
            if step == .bar {
                ApsoCallout(text: first).offset(x: 256, y: 124)
                BarView(model: bar).offset(x: 256, y: 167)
            }
            if step == .result {
                result.offset(x: 280, y: 148)
                pill("到微信里，粘进备注框").offset(x: 280, y: 272)
            }
        }
        .frame(width: 700, height: 310, alignment: .topLeading).clipped()
    }
}

/// 图 03：选中英文单词 → 翻译排第一 → 译文卡
struct ApsoTranslateScene: View {
    let first: String
    let bar: BarModel
    let card: AnyView
    var body: some View {
        ZStack(alignment: .topLeading) {
            ApsoBackdrop()
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white).frame(width: 450, height: 440)
                .shadow(color: .black.opacity(0.08), radius: 14, y: 4).offset(x: 40, y: 50)
            Group {
                Text("Reading notes").font(.system(size: 22, weight: .semibold)).offset(x: 76, y: 84)
                Text("It felt like pure luck. The team called it").offset(x: 76, y: 128)
                Text("serendipity").background(Color(nsColor: .selectedTextBackgroundColor).opacity(0.5)).offset(x: 76, y: 256)
                Text("and wrote it on the whiteboard.").offset(x: 76, y: 306)
            }
            .font(.system(size: 16)).foregroundStyle(Color.black.opacity(0.86))
            ApsoCallout(text: first).offset(x: 70, y: 160)
            BarView(model: bar).offset(x: 70, y: 211)
            card.offset(x: 520, y: 70)
        }
        .frame(width: 1010, height: 560)
    }
}

/// 图 05：聊天输入框里按住右键，粘贴小列表（输入框是示意，列表是真视图，从输入框上方长出来；窗口只留下半截）
struct ApsoPasteScene: View {
    let list: AnyView
    var body: some View {
        ZStack(alignment: .topLeading) {
            ApsoBackdrop()
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) {
                        Circle().fill($0).frame(width: 11, height: 11)
                    }
                    Spacer(); Text("周会讨论").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.black.opacity(0.55)); Spacer()
                }.padding(.horizontal, 14).frame(height: 34)
                Divider()
                VStack(alignment: .trailing, spacing: 10) {
                    bubble("材料发我一份。", right: false)
                    bubble("好的，我整理完就发。", right: true)
                }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                Divider()
                HStack { Text("|").font(.system(size: 17)).foregroundStyle(Color.black.opacity(0.8)); Spacer() }
                    .padding(.horizontal, 16).frame(height: 52)
            }
            .frame(width: 688, height: 558).background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.14), radius: 12, y: 4).offset(x: 16, y: 16)
            VStack { Spacer(minLength: 0); list }.frame(height: 510, alignment: .bottom).offset(x: 40, y: 0)
        }
        .frame(width: 720, height: 590)
    }
    private func bubble(_ t: String, right: Bool) -> some View {
        HStack { if right { Spacer() }
            Text(t).font(.system(size: 14)).padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(right ? Color(red: 0.8, green: 0.93, blue: 0.82) : Color.black.opacity(0.06)))
            if !right { Spacer() } }
    }
}

/// 图 06：复制前后。上面是浏览器地址栏里的原始链接（跟踪参数标红），下面是 Zapthen 剪贴板里实际记下的那条
struct ApsoLinkCompare: View {
    let dirty: String
    let clean: String
    let library: AnyView
    private var cleanKeys: Set<String> {
        Set((URLComponents(string: clean)?.percentEncodedQueryItems ?? []).map(\.name))
    }
    private var dirtyText: Text {
        let comps = URLComponents(string: dirty)
        let base = dirty.components(separatedBy: "?").first ?? dirty
        var t = Text(base).foregroundColor(Color.black.opacity(0.85))
        let q = comps?.percentEncodedQuery ?? ""
        t = t + Text("?").foregroundColor(Color.black.opacity(0.85))
        for (i, part) in q.components(separatedBy: "&").enumerated() {
            let key = part.components(separatedBy: "=").first ?? ""
            let tracker = !cleanKeys.contains(key)
            if i > 0 { t = t + Text("&").foregroundColor(Color.black.opacity(0.85)) }
            t = t + Text(part).foregroundColor(tracker ? Color(red: 0.86, green: 0.2, blue: 0.2) : Color.black.opacity(0.85))
        }
        return t
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                tag("复制前 · 浏览器地址栏里的链接", Color(red: 0.86, green: 0.2, blue: 0.2))
                HStack { Image(systemName: "lock.fill").font(.system(size: 12)).foregroundStyle(Color.black.opacity(0.4))
                    dirtyText.font(.system(size: 15, design: .monospaced)).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                    .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(.white))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.black.opacity(0.1)))
                Text("红色的部分是跟踪参数，发给别人也会带过去").font(.system(size: 13)).foregroundStyle(Color.black.opacity(0.5))
            }
            Image(systemName: "arrow.down").font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.black.opacity(0.35)).frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 8) {
                tag("复制后 · Zapthen 剪贴板里记下的", Color(red: 0.16, green: 0.6, blue: 0.3))
                library
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.black.opacity(0.1)))
            }
        }
        .padding(34).frame(width: 860)
        .background(ApsoBackdrop())
    }
    private func tag(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 5).background(Capsule().fill(c))
    }
}
