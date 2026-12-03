// 本文件由 scripts/gen_icons.py 生成，别手改。源：icons-src/svg/*.svg + icons-src/icons.csv（112 个）。
// 层数据：命令是展平的 Double（0=M 1=L 2=C 3=Q 4=Z），画布 64x64；强调层的颜色由 ZIcon 决定（默认取 accent）。

enum ZIconData {
    struct Layer { let stroke: Bool; let accent: Bool; let dash: [Double]; let cmds: [Double] }
    struct Def { let category: String; let accent: UInt32?; let layers: [Layer] }

    private static let i_tool_fx = Def(category: "calc", accent: 0xFFC83D, layers: [
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 24.5, 19, 2, 24.5, 23.14, 27.86, 26.5, 32, 26.5, 2, 36.14, 26.5, 39.5, 23.14, 39.5, 19, 2, 39.5, 14.86, 36.14, 11.5, 32, 11.5, 2, 27.86, 11.5, 24.5, 14.86, 24.5, 19, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 33, 1, 47, 33, 0, 40, 26, 1, 47, 33, 1, 40, 40]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 48, 47, 1, 17, 47, 0, 24, 40, 1, 17, 47, 1, 24, 54]),
    ])
    private static let i_tool_date = Def(category: "dateTime", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 21, 19, 1, 43, 19, 2, 46.31, 19, 49, 21.69, 49, 25, 1, 49, 43, 2, 49, 46.31, 46.31, 49, 43, 49, 1, 21, 49, 2, 17.69, 49, 15, 46.31, 15, 43, 1, 15, 25, 2, 15, 21.69, 17.69, 19, 21, 19, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 15, 29, 1, 49, 29, 0, 24, 14, 1, 24, 23, 0, 40, 14, 1, 40, 23]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 32, 33.5, 1, 32, 44, 0, 26.8, 38.8, 1, 37.2, 38.8]),
    ])
    private static let i_tool_mortgage = Def(category: "calc", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 31, 1, 32, 16, 1, 50, 31, 0, 19, 27, 1, 19, 48, 1, 45, 48, 1, 45, 27]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 26, 36, 1, 38, 36, 0, 26, 42, 1, 38, 42]),
    ])
    private static let i_tool_tax = Def(category: "calc", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 17, 14, 1, 47, 14, 1, 47, 50, 1, 42, 46, 1, 37, 50, 1, 32, 46, 1, 27, 50, 1, 22, 46, 1, 17, 50, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 24, 25, 1, 40, 25, 0, 24, 33, 1, 34, 33]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 35.5, 38, 2, 35.5, 41.59, 38.41, 44.5, 42, 44.5, 2, 45.59, 44.5, 48.5, 41.59, 48.5, 38, 2, 48.5, 34.41, 45.59, 31.5, 42, 31.5, 2, 38.41, 31.5, 35.5, 34.41, 35.5, 38, 4]),
    ])
    private static let i_tool_holiday = Def(category: "dateTime", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 13, 35, 2, 13, 26.72, 19.72, 20, 28, 20, 2, 36.28, 20, 43, 26.72, 43, 35, 1, 13, 35]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 28, 35, 1, 28, 47, 3, 28, 52, 23, 51]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 41.5, 17, 2, 41.5, 20.04, 43.96, 22.5, 47, 22.5, 2, 50.04, 22.5, 52.5, 20.04, 52.5, 17, 2, 52.5, 13.96, 50.04, 11.5, 47, 11.5, 2, 43.96, 11.5, 41.5, 13.96, 41.5, 17, 4]),
    ])
    private static let i_tool_unit = Def(category: "calc", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 17, 16, 1, 47, 16, 2, 49.21, 16, 51, 17.79, 51, 20, 1, 51, 29, 2, 51, 31.21, 49.21, 33, 47, 33, 1, 17, 33, 2, 14.79, 33, 13, 31.21, 13, 29, 1, 13, 20, 2, 13, 17.79, 14.79, 16, 17, 16, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 21, 16, 1, 21, 23, 0, 29, 16, 1, 29, 21, 0, 37, 16, 1, 37, 23, 0, 45, 16, 1, 45, 21]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 18, 46, 1, 46, 46, 0, 24, 40, 1, 18, 46, 1, 24, 52, 0, 40, 40, 1, 46, 46, 1, 40, 52]),
    ])
    private static let i_tool_timezone = Def(category: "dateTime", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 32, 2, 16, 40.84, 23.16, 48, 32, 48, 2, 40.84, 48, 48, 40.84, 48, 32, 2, 48, 23.16, 40.84, 16, 32, 16, 2, 23.16, 16, 16, 23.16, 16, 32, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 32, 16, 1, 32, 19, 0, 32, 45, 1, 32, 48, 0, 16, 32, 1, 19, 32, 0, 45, 32, 1, 48, 32]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 32, 32, 1, 32, 24, 0, 32, 32, 1, 38, 36]),
    ])
    private static let i_tool_percent = Def(category: "calc", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 17.5, 22, 2, 17.5, 25.04, 19.96, 27.5, 23, 27.5, 2, 26.04, 27.5, 28.5, 25.04, 28.5, 22, 2, 28.5, 18.96, 26.04, 16.5, 23, 16.5, 2, 19.96, 16.5, 17.5, 18.96, 17.5, 22, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 45, 17, 1, 19, 47]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 35.5, 42, 2, 35.5, 45.04, 37.96, 47.5, 41, 47.5, 2, 44.04, 47.5, 46.5, 45.04, 46.5, 42, 2, 46.5, 38.96, 44.04, 36.5, 41, 36.5, 2, 37.96, 36.5, 35.5, 38.96, 35.5, 42, 4]),
    ])
    private static let i_tool_rmb = Def(category: "calc", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 15, 1, 32, 29, 1, 42, 15, 0, 32, 29, 1, 32, 49, 0, 22, 35, 1, 42, 35, 0, 22, 42, 1, 42, 42]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 43, 15, 2, 43, 17.21, 44.79, 19, 47, 19, 2, 49.21, 19, 51, 17.21, 51, 15, 2, 51, 12.79, 49.21, 11, 47, 11, 2, 44.79, 11, 43, 12.79, 43, 15, 4]),
    ])
    private static let i_tool_timestamp = Def(category: "dateTime", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 20, 14, 1, 44, 14, 0, 20, 50, 1, 44, 50, 0, 22, 14, 1, 22, 19, 3, 22, 27, 32, 32, 3, 22, 37, 22, 45, 1, 22, 50, 0, 42, 14, 1, 42, 19, 3, 42, 27, 32, 32, 3, 42, 37, 42, 45, 1, 42, 50]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 26, 47, 1, 38, 47, 1, 32, 40, 4]),
    ])
    private static let i_tool_random = Def(category: "calc", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 24, 14, 1, 40, 14, 2, 45.52, 14, 50, 18.48, 50, 24, 1, 50, 40, 2, 50, 45.52, 45.52, 50, 40, 50, 1, 24, 50, 2, 18.48, 50, 14, 45.52, 14, 40, 1, 14, 24, 2, 14, 18.48, 18.48, 14, 24, 14, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 24, 24, 1, 24.01, 24]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 40, 40, 1, 40.01, 40]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 32, 32, 1, 32.01, 32]),
    ])
    private static let i_tool_wordcount = Def(category: "calc", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 20, 1, 50, 20, 0, 14, 31, 1, 50, 31, 0, 14, 42, 1, 31, 42]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 40, 38, 1, 47, 38, 2, 48.66, 38, 50, 39.34, 50, 41, 1, 50, 45, 2, 50, 46.66, 48.66, 48, 47, 48, 1, 40, 48, 2, 38.34, 48, 37, 46.66, 37, 45, 1, 37, 41, 2, 37, 39.34, 38.34, 38, 40, 38, 4]),
    ])
    private static let i_tool_timer = Def(category: "timer", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 17, 35, 2, 17, 43.28, 23.72, 50, 32, 50, 2, 40.28, 50, 47, 43.28, 47, 35, 2, 47, 26.72, 40.28, 20, 32, 20, 2, 23.72, 20, 17, 26.72, 17, 35, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 26, 14, 1, 38, 14]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 32, 35, 1, 32, 26]),
    ])
    private static let i_tool_json = Def(category: "developer", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 26, 16, 2, 21, 16, 22, 22, 22, 26, 2, 22, 29, 20, 31, 18, 32, 2, 20, 33, 22, 35, 22, 38, 2, 22, 42, 21, 48, 26, 48, 0, 38, 16, 2, 43, 16, 42, 22, 42, 26, 2, 42, 29, 44, 31, 46, 32, 2, 44, 33, 42, 35, 42, 38, 2, 42, 42, 43, 48, 38, 48]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 29, 32, 2, 29, 33.66, 30.34, 35, 32, 35, 2, 33.66, 35, 35, 33.66, 35, 32, 2, 35, 30.34, 33.66, 29, 32, 29, 2, 30.34, 29, 29, 30.34, 29, 32, 4]),
    ])
    private static let i_tool_encoding = Def(category: "developer", accent: 0x6EC1FF, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 23, 21, 1, 13, 32, 1, 23, 43, 0, 41, 21, 1, 51, 32, 1, 41, 43]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 36, 19, 1, 28, 45]),
    ])
    private static let i_tool_hash = Def(category: "developer", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 26, 14, 1, 22, 50, 0, 42, 14, 1, 38, 50, 0, 14, 25, 1, 50, 25]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 12, 39, 1, 48, 39]),
    ])
    private static let i_tool_uuid = Def(category: "developer", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 21, 15, 1, 43, 15, 2, 46.87, 15, 50, 18.13, 50, 22, 1, 50, 42, 2, 50, 45.87, 46.87, 49, 43, 49, 1, 21, 49, 2, 17.13, 49, 14, 45.87, 14, 42, 1, 14, 22, 2, 14, 18.13, 17.13, 15, 21, 15, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 20.5, 28, 2, 20.5, 30.49, 22.51, 32.5, 25, 32.5, 2, 27.49, 32.5, 29.5, 30.49, 29.5, 28, 2, 29.5, 25.51, 27.49, 23.5, 25, 23.5, 2, 22.51, 23.5, 20.5, 25.51, 20.5, 28, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 34, 26, 1, 42, 26, 0, 34, 33, 1, 42, 33, 0, 21, 40, 1, 43, 40]),
    ])
    private static let i_tool_textCase = Def(category: "developer", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 12, 48, 1, 23, 16, 1, 34, 48, 0, 16.5, 37, 1, 29.5, 37]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 37, 40, 2, 37, 43.31, 39.69, 46, 43, 46, 2, 46.31, 46, 49, 43.31, 49, 40, 2, 49, 36.69, 46.31, 34, 43, 34, 2, 39.69, 34, 37, 36.69, 37, 40, 4, 0, 49, 34, 1, 49, 47]),
    ])
    private static let i_tool_radix = Def(category: "developer", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 21.5, 17, 1, 21.5, 17, 2, 26.19, 17, 30, 20.81, 30, 25.5, 1, 30, 38.5, 2, 30, 43.19, 26.19, 47, 21.5, 47, 1, 21.5, 47, 2, 16.81, 47, 13, 43.19, 13, 38.5, 1, 13, 25.5, 2, 13, 20.81, 16.81, 17, 21.5, 17, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 39, 24, 1, 46, 18, 1, 46, 47]),
    ])
    private static let i_tool_qr = Def(category: "image", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 17, 14, 1, 24, 14, 2, 25.66, 14, 27, 15.34, 27, 17, 1, 27, 24, 2, 27, 25.66, 25.66, 27, 24, 27, 1, 17, 27, 2, 15.34, 27, 14, 25.66, 14, 24, 1, 14, 17, 2, 14, 15.34, 15.34, 14, 17, 14, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 40, 14, 1, 47, 14, 2, 48.66, 14, 50, 15.34, 50, 17, 1, 50, 24, 2, 50, 25.66, 48.66, 27, 47, 27, 1, 40, 27, 2, 38.34, 27, 37, 25.66, 37, 24, 1, 37, 17, 2, 37, 15.34, 38.34, 14, 40, 14, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 17, 37, 1, 24, 37, 2, 25.66, 37, 27, 38.34, 27, 40, 1, 27, 47, 2, 27, 48.66, 25.66, 50, 24, 50, 1, 17, 50, 2, 15.34, 50, 14, 48.66, 14, 47, 1, 14, 40, 2, 14, 38.34, 15.34, 37, 17, 37, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 38.5, 37, 1, 43.5, 37, 2, 44.33, 37, 45, 37.67, 45, 38.5, 1, 45, 43.5, 2, 45, 44.33, 44.33, 45, 43.5, 45, 1, 38.5, 45, 2, 37.67, 45, 37, 44.33, 37, 43.5, 1, 37, 38.5, 2, 37, 37.67, 37.67, 37, 38.5, 37, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 49, 49, 1, 49.01, 49]),
    ])
    private static let i_tool_kill = Def(category: "developer", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 32, 2, 16, 40.84, 23.16, 48, 32, 48, 2, 40.84, 48, 48, 40.84, 48, 32, 2, 48, 23.16, 40.84, 16, 32, 16, 2, 23.16, 16, 16, 23.16, 16, 32, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 26, 26, 1, 38, 38, 0, 38, 26, 1, 26, 38]),
    ])
    private static let i_tool_image = Def(category: "image", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 19, 16, 1, 45, 16, 2, 48.31, 16, 51, 18.69, 51, 22, 1, 51, 42, 2, 51, 45.31, 48.31, 48, 45, 48, 1, 19, 48, 2, 15.69, 48, 13, 45.31, 13, 42, 1, 13, 22, 2, 13, 18.69, 15.69, 16, 19, 16, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 15, 43, 1, 27, 31, 1, 34, 38, 1, 40, 33, 1, 49, 42]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 36.4, 25, 2, 36.4, 26.99, 38.01, 28.6, 40, 28.6, 2, 41.99, 28.6, 43.6, 26.99, 43.6, 25, 2, 43.6, 23.01, 41.99, 21.4, 40, 21.4, 2, 38.01, 21.4, 36.4, 23.01, 36.4, 25, 4]),
    ])
    private static let i_tool_ocr = Def(category: "image", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 15, 24, 1, 15, 19, 3, 15, 15, 19, 15, 1, 24, 15, 0, 40, 15, 1, 45, 15, 3, 49, 15, 49, 19, 1, 49, 24, 0, 49, 40, 1, 49, 45, 3, 49, 49, 45, 49, 1, 40, 49, 0, 24, 49, 1, 19, 49, 3, 15, 49, 15, 45, 1, 15, 40]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 25, 27, 1, 39, 27, 0, 32, 27, 1, 32, 41]),
    ])
    private static let i_tool_pdf = Def(category: "file", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 13, 1, 37, 13, 1, 48, 24, 1, 48, 47, 3, 48, 51, 44, 51, 1, 20, 51, 3, 16, 51, 16, 47, 4, 0, 37, 13, 1, 37, 24, 1, 48, 24]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 24, 35, 1, 40, 35, 2, 41.66, 35, 43, 36.34, 43, 38, 1, 43, 40, 2, 43, 41.66, 41.66, 43, 40, 43, 1, 24, 43, 2, 22.34, 43, 21, 41.66, 21, 40, 1, 21, 38, 2, 21, 36.34, 22.34, 35, 24, 35, 4]),
    ])
    private static let i_tool_pdfImage = Def(category: "file", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16.5, 13, 1, 30.5, 13, 2, 32.99, 13, 35, 15.01, 35, 17.5, 1, 35, 36.5, 2, 35, 38.99, 32.99, 41, 30.5, 41, 1, 16.5, 41, 2, 14.01, 41, 12, 38.99, 12, 36.5, 1, 12, 17.5, 2, 12, 15.01, 14.01, 13, 16.5, 13, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 34, 26, 1, 47, 26, 2, 49.76, 26, 52, 28.24, 52, 31, 1, 52, 46, 2, 52, 48.76, 49.76, 51, 47, 51, 1, 34, 51, 2, 31.24, 51, 29, 48.76, 29, 46, 1, 29, 31, 2, 29, 28.24, 31.24, 26, 34, 26, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 33, 46, 1, 39, 38, 1, 44, 44, 1, 47, 40]),
    ])
    private static let i_tool_cutout = Def(category: "file", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [0.01, 8.2], cmds: [0, 22, 13, 1, 42, 13, 2, 46.97, 13, 51, 17.03, 51, 22, 1, 51, 42, 2, 51, 46.97, 46.97, 51, 42, 51, 1, 22, 51, 2, 17.03, 51, 13, 46.97, 13, 42, 1, 13, 22, 2, 13, 17.03, 17.03, 13, 22, 13, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 26, 27, 2, 26, 30.31, 28.69, 33, 32, 33, 2, 35.31, 33, 38, 30.31, 38, 27, 2, 38, 23.69, 35.31, 21, 32, 21, 2, 28.69, 21, 26, 23.69, 26, 27, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 21, 47, 3, 21, 36, 32, 36, 3, 43, 36, 43, 47, 4]),
    ])
    private static let i_tool_rename = Def(category: "file", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 13, 20, 1, 32, 20, 0, 13, 32, 1, 32, 32, 0, 13, 44, 1, 32, 44]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 42, 18, 1, 42, 46, 0, 37, 18, 1, 47, 18, 0, 37, 46, 1, 47, 46]),
    ])
    private static let i_tool_keepAwake = Def(category: "resident", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 15, 27, 1, 42, 27, 1, 42, 37, 3, 42, 47, 32, 47, 1, 25, 47, 3, 15, 47, 15, 37, 4, 0, 42, 30, 1, 46, 30, 3, 50, 30, 50, 35, 3, 50, 40, 44, 40]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 23, 13, 3, 26, 17, 23, 21, 0, 32, 13, 3, 35, 17, 32, 21]),
    ])
    private static let i_tool_menuBarTidy = Def(category: "resident", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 12, 22, 1, 52, 22, 0, 12, 42, 1, 52, 42]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 32, 1, 24, 32, 0, 30, 32, 1, 34, 32]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 42, 26, 1, 42, 38]),
    ])
    private static let i_tool_webShortcut = Def(category: "resident", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 19, 14, 1, 45, 14, 2, 48.87, 14, 52, 17.13, 52, 21, 1, 52, 43, 2, 52, 46.87, 48.87, 50, 45, 50, 1, 19, 50, 2, 15.13, 50, 12, 46.87, 12, 43, 1, 12, 21, 2, 12, 17.13, 15.13, 14, 19, 14, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 12, 24, 1, 52, 24]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 35, 27, 1, 27, 38, 1, 33, 38, 1, 30, 47, 1, 40, 34, 1, 34, 34, 4]),
    ])
    private static let i_tool_health = Def(category: "health", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 32, 49, 2, 14, 38, 14, 22, 24, 20, 2, 28, 19, 31, 21, 32, 24, 2, 33, 21, 36, 19, 40, 20, 2, 50, 22, 50, 38, 32, 49, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 23, 35, 1, 28, 35, 1, 31, 29, 1, 35, 41, 1, 38, 35, 1, 41, 35]),
    ])
    private static let i_tool_countdown = Def(category: "dateTime", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 20, 14, 1, 20, 50, 0, 13, 50, 1, 30, 50]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 22, 16, 1, 46, 16, 1, 40, 24, 1, 46, 32, 1, 22, 32, 4]),
    ])
    private static let i_tool_nextMeeting = Def(category: "dateTime", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 19, 23, 2, 19, 26.31, 21.69, 29, 25, 29, 2, 28.31, 29, 31, 26.31, 31, 23, 2, 31, 19.69, 28.31, 17, 25, 17, 2, 21.69, 17, 19, 19.69, 19, 23, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 47, 3, 14, 35, 25, 35, 3, 36, 35, 36, 47]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 38, 27, 2, 38, 29.76, 40.24, 32, 43, 32, 2, 45.76, 32, 48, 29.76, 48, 27, 2, 48, 24.24, 45.76, 22, 43, 22, 2, 40.24, 22, 38, 24.24, 38, 27, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 41, 38, 3, 50, 38, 50, 47]),
    ])
    private static let i_tool_quotes = Def(category: "quotes", accent: 0x5FE0B0, layers: [
        Layer(stroke: false, accent: false, dash: [], cmds: [0, 15.5, 34, 1, 19.5, 34, 2, 20.88, 34, 22, 35.12, 22, 36.5, 1, 22, 47.5, 2, 22, 48.88, 20.88, 50, 19.5, 50, 1, 15.5, 50, 2, 14.12, 50, 13, 48.88, 13, 47.5, 1, 13, 36.5, 2, 13, 35.12, 14.12, 34, 15.5, 34, 4]),
        Layer(stroke: false, accent: false, dash: [], cmds: [0, 29.5, 24, 1, 33.5, 24, 2, 34.88, 24, 36, 25.12, 36, 26.5, 1, 36, 47.5, 2, 36, 48.88, 34.88, 50, 33.5, 50, 1, 29.5, 50, 2, 28.12, 50, 27, 48.88, 27, 47.5, 1, 27, 26.5, 2, 27, 25.12, 28.12, 24, 29.5, 24, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 43.5, 13, 1, 47.5, 13, 2, 48.88, 13, 50, 14.12, 50, 15.5, 1, 50, 47.5, 2, 50, 48.88, 48.88, 50, 47.5, 50, 1, 43.5, 50, 2, 42.12, 50, 41, 48.88, 41, 47.5, 1, 41, 15.5, 2, 41, 14.12, 42.12, 13, 43.5, 13, 4]),
    ])
    private static let i_tool_web = Def(category: "resident", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 26, 12, 1, 38, 12, 2, 41.87, 12, 45, 15.13, 45, 19, 1, 45, 45, 2, 45, 48.87, 41.87, 52, 38, 52, 1, 26, 52, 2, 22.13, 52, 19, 48.87, 19, 45, 1, 19, 19, 2, 19, 15.13, 22.13, 12, 26, 12, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 19, 22, 1, 45, 22]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 26.5, 28, 1, 37.5, 28, 2, 38.88, 28, 40, 29.12, 40, 30.5, 1, 40, 34.5, 2, 40, 35.88, 38.88, 37, 37.5, 37, 1, 26.5, 37, 2, 25.12, 37, 24, 35.88, 24, 34.5, 1, 24, 30.5, 2, 24, 29.12, 25.12, 28, 26.5, 28, 4]),
    ])
    private static let i_tool_systemSwitch = Def(category: "system", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 21, 1, 42, 21, 2, 48.08, 21, 53, 25.92, 53, 32, 1, 53, 32, 2, 53, 38.08, 48.08, 43, 42, 43, 1, 22, 43, 2, 15.92, 43, 11, 38.08, 11, 32, 1, 11, 32, 2, 11, 25.92, 15.92, 21, 22, 21, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 36, 32, 2, 36, 35.31, 38.69, 38, 42, 38, 2, 45.31, 38, 48, 35.31, 48, 32, 2, 48, 28.69, 45.31, 26, 42, 26, 2, 38.69, 26, 36, 28.69, 36, 32, 4]),
    ])
    private static let i_tool_systemReadout = Def(category: "system", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 23, 17, 1, 41, 17, 2, 44.31, 17, 47, 19.69, 47, 23, 1, 47, 41, 2, 47, 44.31, 44.31, 47, 41, 47, 1, 23, 47, 2, 19.69, 47, 17, 44.31, 17, 41, 1, 17, 23, 2, 17, 19.69, 19.69, 17, 23, 17, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 26, 11, 1, 26, 17, 0, 38, 11, 1, 38, 17, 0, 26, 47, 1, 26, 53, 0, 38, 47, 1, 38, 53, 0, 11, 26, 1, 17, 26, 0, 11, 38, 1, 17, 38, 0, 47, 26, 1, 53, 26, 0, 47, 38, 1, 53, 38]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 29, 27, 1, 35, 27, 2, 36.1, 27, 37, 27.9, 37, 29, 1, 37, 35, 2, 37, 36.1, 36.1, 37, 35, 37, 1, 29, 37, 2, 27.9, 37, 27, 36.1, 27, 35, 1, 27, 29, 2, 27, 27.9, 27.9, 27, 29, 27, 4]),
    ])
    private static let i_tool_timeProgress = Def(category: "dateTime", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 18, 25, 1, 46, 25, 2, 49.87, 25, 53, 28.13, 53, 32, 1, 53, 32, 2, 53, 35.87, 49.87, 39, 46, 39, 1, 18, 39, 2, 14.13, 39, 11, 35.87, 11, 32, 1, 11, 32, 2, 11, 28.13, 14.13, 25, 18, 25, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 18, 29.5, 1, 33, 29.5, 2, 34.38, 29.5, 35.5, 30.62, 35.5, 32, 1, 35.5, 32, 2, 35.5, 33.38, 34.38, 34.5, 33, 34.5, 1, 18, 34.5, 2, 16.62, 34.5, 15.5, 33.38, 15.5, 32, 1, 15.5, 32, 2, 15.5, 30.62, 16.62, 29.5, 18, 29.5, 4]),
    ])
    private static let i_tool_chineseConvert = Def(category: "text", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 32, 12, 1, 32, 18]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 16, 25, 1, 48, 25]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 37, 29, 3, 33, 41, 17, 50, 0, 27, 29, 3, 33, 42, 48, 50]),
    ])
    private static let i_tool_pinyin = Def(category: "text", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 25, 1, 22, 51, 0, 22, 31, 2, 26.13, 27.91, 31.93, 28.46, 35.4, 32.27, 2, 38.87, 36.09, 38.87, 41.91, 35.4, 45.73, 2, 31.93, 49.54, 26.13, 50.09, 22, 47]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 36, 14, 1, 41, 19, 1, 46, 14]),
    ])
    private static let i_tool_password = Def(category: "developer", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 36, 2, 16, 39.87, 19.13, 43, 23, 43, 2, 26.87, 43, 30, 39.87, 30, 36, 2, 30, 32.13, 26.87, 29, 23, 29, 2, 19.13, 29, 16, 32.13, 16, 36, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 30, 36, 1, 49, 36, 0, 43, 36, 1, 43, 43, 0, 49, 36, 1, 49, 41]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 41, 12, 1, 42.3, 17.7, 1, 48, 19, 1, 42.3, 20.3, 1, 41, 26, 1, 39.7, 20.3, 1, 34, 19, 1, 39.7, 17.7, 4]),
    ])
    private static let i_tool_colorPick = Def(category: "image", accent: 0x6EC1FF, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 45.5, 15.91, 1, 45.5, 15.91, 2, 47.61, 17.69, 47.89, 20.84, 46.11, 22.96, 1, 46.11, 22.96, 2, 44.34, 25.07, 41.19, 25.35, 39.07, 23.57, 1, 39.07, 23.57, 2, 36.96, 21.8, 36.68, 18.64, 38.45, 16.53, 1, 38.45, 16.53, 2, 40.23, 14.41, 43.38, 14.14, 45.5, 15.91, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 31.01, 20.73, 1, 43.27, 31.01, 0, 34.08, 23.3, 1, 22.51, 37.09, 1, 21.72, 44.26, 1, 28.64, 42.23, 1, 40.21, 28.44]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 13.6, 50, 2, 13.6, 51.57, 14.44, 53.02, 15.8, 53.81, 2, 17.16, 54.6, 18.84, 54.6, 20.2, 53.81, 2, 21.56, 53.02, 22.4, 51.57, 22.4, 50, 2, 22.4, 48.43, 21.56, 46.98, 20.2, 46.19, 2, 18.84, 45.4, 17.16, 45.4, 15.8, 46.19, 2, 14.44, 46.98, 13.6, 48.43, 13.6, 50, 4]),
    ])
    private static let i_tool_pinScreen = Def(category: "image", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 26, 14, 1, 38, 14, 0, 28, 14, 1, 27, 28, 3, 19, 31, 19, 37, 1, 45, 37, 3, 45, 31, 37, 28, 1, 36, 14]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 32, 38, 1, 32, 51]),
    ])
    private static let i_tool_spark = Def(category: "dateTime", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 30, 14, 1, 32.4, 28.6, 1, 47, 31, 1, 32.4, 33.4, 1, 30, 48, 1, 27.6, 33.4, 1, 13, 31, 1, 27.6, 28.6, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 47, 10.5, 1, 48.2, 15.8, 1, 53.5, 17, 1, 48.2, 18.2, 1, 47, 23.5, 1, 45.8, 18.2, 1, 40.5, 17, 1, 45.8, 15.8, 4]),
    ])
    private static let i_tool_network = Def(category: "network", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 34, 2, 14, 42.84, 21.16, 50, 30, 50, 2, 38.84, 50, 46, 42.84, 46, 34, 2, 46, 25.16, 38.84, 18, 30, 18, 2, 21.16, 18, 14, 25.16, 14, 34, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 34, 1, 46, 34, 0, 30, 18, 2, 23, 25, 23, 43, 30, 50, 2, 37, 43, 37, 25, 30, 18]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 40.5, 19, 2, 40.5, 22.04, 42.96, 24.5, 46, 24.5, 2, 49.04, 24.5, 51.5, 22.04, 51.5, 19, 2, 51.5, 15.96, 49.04, 13.5, 46, 13.5, 2, 42.96, 13.5, 40.5, 15.96, 40.5, 19, 4]),
    ])
    private static let i_cat_calc = Def(category: "calc", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 12, 1, 42, 12, 2, 45.87, 12, 49, 15.13, 49, 19, 1, 49, 45, 2, 49, 48.87, 45.87, 52, 42, 52, 1, 22, 52, 2, 18.13, 52, 15, 48.87, 15, 45, 1, 15, 19, 2, 15, 15.13, 18.13, 12, 22, 12, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 24, 40, 1, 24.01, 40]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 40, 40, 1, 40.01, 40]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 23.5, 18, 1, 40.5, 18, 2, 41.88, 18, 43, 19.12, 43, 20.5, 1, 43, 24.5, 2, 43, 25.88, 41.88, 27, 40.5, 27, 1, 23.5, 27, 2, 22.12, 27, 21, 25.88, 21, 24.5, 1, 21, 20.5, 2, 21, 19.12, 22.12, 18, 23.5, 18, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 32, 40, 1, 32.01, 40]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 24, 47, 1, 24.01, 47]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 32, 47, 1, 32.01, 47]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 40, 47, 1, 40.01, 47]),
    ])
    private static let i_cat_dateTime = Def(category: "dateTime", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 34, 13, 2, 24.54, 12.88, 16.43, 19.75, 14.99, 29.1, 2, 13.55, 38.45, 19.21, 47.44, 28.26, 50.18, 2, 37.32, 52.93, 47.01, 48.58, 51, 40, 2, 43.54, 44.69, 33.69, 42.46, 29, 35, 2, 24.31, 27.54, 26.54, 17.69, 34, 13, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 42.5, 20, 2, 42.5, 22.49, 44.51, 24.5, 47, 24.5, 2, 49.49, 24.5, 51.5, 22.49, 51.5, 20, 2, 51.5, 17.51, 49.49, 15.5, 47, 15.5, 2, 44.51, 15.5, 42.5, 17.51, 42.5, 20, 4]),
    ])
    private static let i_cat_timer = Def(category: "timer", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 32, 14, 2, 22, 14, 20, 22, 20, 30, 1, 20, 37, 1, 15, 43, 1, 49, 43, 1, 44, 37, 1, 44, 30, 2, 44, 22, 42, 14, 32, 14, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 28, 49, 2, 28, 51.21, 29.79, 53, 32, 53, 2, 34.21, 53, 36, 51.21, 36, 49, 2, 36, 46.79, 34.21, 45, 32, 45, 2, 29.79, 45, 28, 46.79, 28, 49, 4]),
    ])
    private static let i_cat_image = Def(category: "image", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 23, 1, 37, 23, 2, 39.76, 23, 42, 25.24, 42, 28, 1, 42, 44, 2, 42, 46.76, 39.76, 49, 37, 49, 1, 16, 49, 2, 13.24, 49, 11, 46.76, 11, 44, 1, 11, 28, 2, 11, 25.24, 13.24, 23, 16, 23, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 21, 15, 1, 46, 15, 3, 51, 15, 51, 20, 1, 51, 38]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 17.8, 32, 2, 17.8, 33.14, 18.41, 34.2, 19.4, 34.77, 2, 20.39, 35.34, 21.61, 35.34, 22.6, 34.77, 2, 23.59, 34.2, 24.2, 33.14, 24.2, 32, 2, 24.2, 30.86, 23.59, 29.8, 22.6, 29.23, 2, 21.61, 28.66, 20.39, 28.66, 19.4, 29.23, 2, 18.41, 29.8, 17.8, 30.86, 17.8, 32, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 13, 45, 1, 22, 38, 1, 28, 43, 1, 33, 39, 1, 40, 46]),
    ])
    private static let i_cat_file = Def(category: "file", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 13, 21, 1, 13, 44, 3, 13, 49, 18, 49, 1, 46, 49, 3, 51, 49, 51, 44, 1, 51, 26, 3, 51, 22, 47, 22, 1, 31, 22, 1, 26, 15, 1, 18, 15, 3, 13, 15, 13, 20, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 13, 30, 1, 51, 30]),
    ])
    private static let i_cat_text = Def(category: "text", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 18, 1, 48, 18, 0, 32, 18, 1, 32, 47]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 22, 47, 1, 42, 47]),
    ])
    private static let i_cat_resident = Def(category: "resident", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 17, 13, 1, 47, 13, 2, 50.87, 13, 54, 16.13, 54, 20, 1, 54, 20, 2, 54, 23.87, 50.87, 27, 47, 27, 1, 17, 27, 2, 13.13, 27, 10, 23.87, 10, 20, 1, 10, 20, 2, 10, 16.13, 13.13, 13, 17, 13, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 41.2, 20, 2, 41.2, 21, 41.73, 21.92, 42.6, 22.42, 2, 43.47, 22.93, 44.53, 22.93, 45.4, 22.42, 2, 46.27, 21.92, 46.8, 21, 46.8, 20, 2, 46.8, 19, 46.27, 18.08, 45.4, 17.58, 2, 44.53, 17.07, 43.47, 17.07, 42.6, 17.58, 2, 41.73, 18.08, 41.2, 19, 41.2, 20, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 18, 38, 1, 46, 38, 0, 24, 47, 1, 40, 47]),
    ])
    private static let i_cat_health = Def(category: "health", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 15, 32, 2, 15, 41.39, 22.61, 49, 32, 49, 2, 41.39, 49, 49, 41.39, 49, 32, 2, 49, 22.61, 41.39, 15, 32, 15, 2, 22.61, 15, 15, 22.61, 15, 32, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 32, 23, 1, 32, 41, 0, 23, 32, 1, 41, 32]),
    ])
    private static let i_cat_system = Def(category: "system", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 20, 1, 50, 20, 0, 14, 32, 1, 50, 32, 0, 14, 44, 1, 50, 44]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 19.5, 20, 2, 19.5, 23.04, 21.96, 25.5, 25, 25.5, 2, 28.04, 25.5, 30.5, 23.04, 30.5, 20, 2, 30.5, 16.96, 28.04, 14.5, 25, 14.5, 2, 21.96, 14.5, 19.5, 16.96, 19.5, 20, 4]),
        Layer(stroke: false, accent: false, dash: [], cmds: [0, 35.5, 32, 2, 35.5, 35.04, 37.96, 37.5, 41, 37.5, 2, 44.04, 37.5, 46.5, 35.04, 46.5, 32, 2, 46.5, 28.96, 44.04, 26.5, 41, 26.5, 2, 37.96, 26.5, 35.5, 28.96, 35.5, 32, 4]),
        Layer(stroke: false, accent: false, dash: [], cmds: [0, 23.5, 44, 2, 23.5, 47.04, 25.96, 49.5, 29, 49.5, 2, 32.04, 49.5, 34.5, 47.04, 34.5, 44, 2, 34.5, 40.96, 32.04, 38.5, 29, 38.5, 2, 25.96, 38.5, 23.5, 40.96, 23.5, 44, 4]),
    ])
    private static let i_cat_quotes = Def(category: "quotes", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 44, 1, 26, 32, 1, 33, 38, 1, 46, 24]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 38, 22, 1, 47, 22, 1, 47, 31]),
    ])
    private static let i_cat_network = Def(category: "network", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 32, 22, 1, 19, 42, 0, 32, 22, 1, 45, 42, 0, 20, 45, 1, 44, 45]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 26, 19, 2, 26, 22.31, 28.69, 25, 32, 25, 2, 35.31, 25, 38, 22.31, 38, 19, 2, 38, 15.69, 35.31, 13, 32, 13, 2, 28.69, 13, 26, 15.69, 26, 19, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 13, 46, 2, 13, 48.21, 14.79, 50, 17, 50, 2, 19.21, 50, 21, 48.21, 21, 46, 2, 21, 43.79, 19.21, 42, 17, 42, 2, 14.79, 42, 13, 43.79, 13, 46, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 43, 46, 2, 43, 48.21, 44.79, 50, 47, 50, 2, 49.21, 50, 51, 48.21, 51, 46, 2, 51, 43.79, 49.21, 42, 47, 42, 2, 44.79, 42, 43, 43.79, 43, 46, 4]),
    ])
    private static let i_cat_developer = Def(category: "developer", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 17, 20, 1, 29, 32, 1, 17, 44]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 34, 45, 1, 49, 45]),
    ])
    private static let i_obj_clipboard = Def(category: "clip", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 19, 1, 42, 19, 2, 45.31, 19, 48, 21.69, 48, 25, 1, 48, 44, 2, 48, 47.31, 45.31, 50, 42, 50, 1, 22, 50, 2, 18.69, 50, 16, 47.31, 16, 44, 1, 16, 25, 2, 16, 21.69, 18.69, 19, 22, 19, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 28.5, 14, 1, 35.5, 14, 2, 37.43, 14, 39, 15.57, 39, 17.5, 1, 39, 19.5, 2, 39, 21.43, 37.43, 23, 35.5, 23, 1, 28.5, 23, 2, 26.57, 23, 25, 21.43, 25, 19.5, 1, 25, 17.5, 2, 25, 15.57, 26.57, 14, 28.5, 14, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 23, 33, 1, 41, 33, 0, 23, 40, 1, 34, 40]),
    ])
    private static let i_obj_selection = Def(category: "clip", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 20, 18, 1, 44, 18, 0, 32, 18, 1, 32, 46, 0, 26, 46, 1, 38, 46]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 13, 32, 1, 19, 32, 0, 45, 32, 1, 51, 32]),
    ])
    private static let i_obj_note = Def(category: "note", accent: 0x6EC1FF, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 21, 14, 1, 37, 14, 2, 40.31, 14, 43, 16.69, 43, 20, 1, 43, 43, 2, 43, 46.31, 40.31, 49, 37, 49, 1, 21, 49, 2, 17.69, 49, 15, 46.31, 15, 43, 1, 15, 20, 2, 15, 16.69, 17.69, 14, 21, 14, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 25, 1, 36, 25, 0, 22, 32, 1, 36, 32, 0, 22, 39, 1, 29, 39]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 39, 47, 1, 47, 39]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 47, 39, 1, 50, 36]),
    ])
    private static let i_obj_water = Def(category: "health", accent: 0x6EC1FF, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 32, 14, 2, 32, 14, 18, 28, 18, 37, 2, 18, 44.73, 24.27, 51, 32, 51, 2, 39.73, 51, 46, 44.73, 46, 37, 2, 46, 28, 32, 14, 32, 14, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 24, 39, 3, 28, 36, 32, 39, 3, 36, 42, 40, 39]),
    ])
    private static let i_obj_sit = Def(category: "health", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 15, 14, 1, 19, 33]),
        Layer(stroke: false, accent: false, dash: [], cmds: [0, 19, 33, 1, 38, 33, 2, 39.66, 33, 41, 34.34, 41, 36, 1, 41, 38, 2, 41, 39.66, 39.66, 41, 38, 41, 1, 19, 41, 2, 17.34, 41, 16, 39.66, 16, 38, 1, 16, 36, 2, 16, 34.34, 17.34, 33, 19, 33, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 20, 42, 1, 20, 51, 0, 36, 42, 1, 36, 51]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 51, 45, 1, 51, 23, 0, 44.5, 29.5, 1, 51, 23, 1, 57.5, 29.5]),
    ])
    private static let i_obj_eye = Def(category: "health", accent: 0x6EC1FF, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 11, 32, 3, 32, 12, 53, 32, 3, 32, 52, 11, 32, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 26, 32, 2, 26, 35.31, 28.69, 38, 32, 38, 2, 35.31, 38, 38, 35.31, 38, 32, 2, 38, 28.69, 35.31, 26, 32, 26, 2, 28.69, 26, 26, 28.69, 26, 32, 4]),
    ])
    private static let i_obj_result = Def(category: "calc", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 17, 22, 1, 29, 22, 0, 23, 16, 1, 23, 28]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 35, 17, 1, 47, 29, 0, 47, 17, 1, 35, 29]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 17, 41, 1, 29, 41, 0, 17, 47, 1, 29, 47]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 37, 43, 1, 41, 47, 1, 48, 38]),
    ])
    private static let i_obj_favorite = Def(category: "quotes", accent: nil, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 32, 13, 1, 37.6, 25.2, 1, 51, 26.7, 1, 41, 35.8, 1, 43.8, 49, 1, 32, 42.3, 1, 20.2, 49, 1, 23, 35.8, 1, 13, 26.7, 1, 26.4, 25.2, 4]),
    ])
    private static let i_obj_secret = Def(category: "system", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 29, 1, 42, 29, 2, 45.31, 29, 48, 31.69, 48, 35, 1, 48, 44, 2, 48, 47.31, 45.31, 50, 42, 50, 1, 22, 50, 2, 18.69, 50, 16, 47.31, 16, 44, 1, 16, 35, 2, 16, 31.69, 18.69, 29, 22, 29, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 29, 1, 22, 24, 2, 22, 18.48, 26.48, 14, 32, 14, 2, 37.52, 14, 42, 18.48, 42, 24, 1, 42, 29]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 28.7, 38.5, 2, 28.7, 39.68, 29.33, 40.77, 30.35, 41.36, 2, 31.37, 41.95, 32.63, 41.95, 33.65, 41.36, 2, 34.67, 40.77, 35.3, 39.68, 35.3, 38.5, 2, 35.3, 37.32, 34.67, 36.23, 33.65, 35.64, 2, 32.63, 35.05, 31.37, 35.05, 30.35, 35.64, 2, 29.33, 36.23, 28.7, 37.32, 28.7, 38.5, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 32, 41, 1, 32, 45]),
    ])
    private static let i_obj_folder = Def(category: "file", accent: nil, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 13, 21, 1, 13, 44, 3, 13, 49, 18, 49, 1, 46, 49, 3, 51, 49, 51, 44, 1, 51, 26, 3, 51, 22, 47, 22, 1, 31, 22, 1, 26, 15, 1, 18, 15, 3, 13, 15, 13, 20, 4]),
    ])
    private static let i_obj_web = Def(category: "resident", accent: nil, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 32, 2, 16, 40.84, 23.16, 48, 32, 48, 2, 40.84, 48, 48, 40.84, 48, 32, 2, 48, 23.16, 40.84, 16, 32, 16, 2, 23.16, 16, 16, 23.16, 16, 32, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 32, 1, 48, 32, 0, 32, 16, 2, 25, 23, 25, 41, 32, 48, 2, 39, 41, 39, 23, 32, 16]),
    ])
    private static let i_sidebar_general = Def(category: "system", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 19, 32, 2, 19, 39.18, 24.82, 45, 32, 45, 2, 39.18, 45, 45, 39.18, 45, 32, 2, 45, 24.82, 39.18, 19, 32, 19, 2, 24.82, 19, 19, 24.82, 19, 32, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 49.5, 32, 1, 53, 32, 0, 44.4, 44.4, 1, 46.8, 46.8, 0, 32, 49.5, 1, 32, 53, 0, 19.6, 44.4, 1, 17.2, 46.8, 0, 14.5, 32, 1, 11, 32, 0, 19.6, 19.6, 1, 17.2, 17.2, 0, 32, 14.5, 1, 32, 11, 0, 44.4, 19.6, 1, 46.8, 17.2]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 27.5, 32, 2, 27.5, 34.49, 29.51, 36.5, 32, 36.5, 2, 34.49, 36.5, 36.5, 34.49, 36.5, 32, 2, 36.5, 29.51, 34.49, 27.5, 32, 27.5, 2, 29.51, 27.5, 27.5, 29.51, 27.5, 32, 4]),
    ])
    private static let i_sidebar_tools = Def(category: "resident", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 17.5, 13, 1, 24.5, 13, 2, 26.99, 13, 29, 15.01, 29, 17.5, 1, 29, 24.5, 2, 29, 26.99, 26.99, 29, 24.5, 29, 1, 17.5, 29, 2, 15.01, 29, 13, 26.99, 13, 24.5, 1, 13, 17.5, 2, 13, 15.01, 15.01, 13, 17.5, 13, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 39.5, 13, 1, 46.5, 13, 2, 48.99, 13, 51, 15.01, 51, 17.5, 1, 51, 24.5, 2, 51, 26.99, 48.99, 29, 46.5, 29, 1, 39.5, 29, 2, 37.01, 29, 35, 26.99, 35, 24.5, 1, 35, 17.5, 2, 35, 15.01, 37.01, 13, 39.5, 13, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 17.5, 35, 1, 24.5, 35, 2, 26.99, 35, 29, 37.01, 29, 39.5, 1, 29, 46.5, 2, 29, 48.99, 26.99, 51, 24.5, 51, 1, 17.5, 51, 2, 15.01, 51, 13, 48.99, 13, 46.5, 1, 13, 39.5, 2, 13, 37.01, 15.01, 35, 17.5, 35, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 40, 36, 1, 46, 36, 2, 48.21, 36, 50, 37.79, 50, 40, 1, 50, 46, 2, 50, 48.21, 48.21, 50, 46, 50, 1, 40, 50, 2, 37.79, 50, 36, 48.21, 36, 46, 1, 36, 40, 2, 36, 37.79, 37.79, 36, 40, 36, 4]),
    ])
    private static let i_sidebar_selection = Def(category: "clip", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 13, 18, 1, 51, 18, 0, 13, 46, 1, 36, 46]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 16, 27, 1, 40, 27, 2, 41.66, 27, 43, 28.34, 43, 30, 1, 43, 35, 2, 43, 36.66, 41.66, 38, 40, 38, 1, 16, 38, 2, 14.34, 38, 13, 36.66, 13, 35, 1, 13, 30, 2, 13, 28.34, 14.34, 27, 16, 27, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 46, 28, 1, 46, 46.5]),
    ])
    private static let i_sidebar_panel = Def(category: "network", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 28, 2, 16, 34.63, 21.37, 40, 28, 40, 2, 34.63, 40, 40, 34.63, 40, 28, 2, 40, 21.37, 34.63, 16, 28, 16, 2, 21.37, 16, 16, 21.37, 16, 28, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 37, 37, 1, 49, 49]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 46, 9.5, 1, 47.2, 14.8, 1, 52.5, 16, 1, 47.2, 17.2, 1, 46, 22.5, 1, 44.8, 17.2, 1, 39.5, 16, 1, 44.8, 14.8, 4]),
    ])
    private static let i_sidebar_clipboard = Def(category: "note", accent: 0x6EC1FF, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 21, 19, 1, 43, 19, 2, 46.31, 19, 49, 21.69, 49, 25, 1, 49, 45, 2, 49, 48.31, 46.31, 51, 43, 51, 1, 21, 51, 2, 17.69, 51, 15, 48.31, 15, 45, 1, 15, 25, 2, 15, 21.69, 17.69, 19, 21, 19, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 28.5, 13, 1, 35.5, 13, 2, 37.43, 13, 39, 14.57, 39, 16.5, 1, 39, 18.5, 2, 39, 20.43, 37.43, 22, 35.5, 22, 1, 28.5, 22, 2, 26.57, 22, 25, 20.43, 25, 18.5, 1, 25, 16.5, 2, 25, 14.57, 26.57, 13, 28.5, 13, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 23, 33, 1, 41, 33, 0, 23, 41, 1, 34, 41]),
    ])
    private static let i_sidebar_ai = Def(category: "calc", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 20, 14, 1, 44, 14, 3, 52, 14, 52, 22, 1, 52, 34, 3, 52, 42, 44, 42, 1, 31, 42, 1, 21, 51, 1, 21, 42, 1, 20, 42, 3, 12, 42, 12, 34, 1, 12, 22, 3, 12, 14, 20, 14, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 32, 19.5, 1, 33.7, 26.3, 1, 40.5, 28, 1, 33.7, 29.7, 1, 32, 36.5, 1, 30.3, 29.7, 1, 23.5, 28, 1, 30.3, 26.3, 4]),
    ])
    private static let i_sidebar_permissions = Def(category: "system", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 29, 1, 42, 29, 2, 45.31, 29, 48, 31.69, 48, 35, 1, 48, 44, 2, 48, 47.31, 45.31, 50, 42, 50, 1, 22, 50, 2, 18.69, 50, 16, 47.31, 16, 44, 1, 16, 35, 2, 16, 31.69, 18.69, 29, 22, 29, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 29, 1, 22, 24, 2, 22, 18.48, 26.48, 14, 32, 14, 2, 37.52, 14, 42, 18.48, 42, 24, 1, 42, 29]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 28.7, 38.5, 2, 28.7, 39.68, 29.33, 40.77, 30.35, 41.36, 2, 31.37, 41.95, 32.63, 41.95, 33.65, 41.36, 2, 34.67, 40.77, 35.3, 39.68, 35.3, 38.5, 2, 35.3, 37.32, 34.67, 36.23, 33.65, 35.64, 2, 32.63, 35.05, 31.37, 35.05, 30.35, 35.64, 2, 29.33, 36.23, 28.7, 37.32, 28.7, 38.5, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 32, 41, 1, 32, 45]),
    ])
    private static let i_sidebar_shortcuts = Def(category: "system", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 20, 1, 50, 20, 0, 14, 32, 1, 50, 32, 0, 14, 44, 1, 50, 44]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 19.5, 20, 2, 19.5, 23.04, 21.96, 25.5, 25, 25.5, 2, 28.04, 25.5, 30.5, 23.04, 30.5, 20, 2, 30.5, 16.96, 28.04, 14.5, 25, 14.5, 2, 21.96, 14.5, 19.5, 16.96, 19.5, 20, 4]),
        Layer(stroke: false, accent: false, dash: [], cmds: [0, 35.5, 32, 2, 35.5, 35.04, 37.96, 37.5, 41, 37.5, 2, 44.04, 37.5, 46.5, 35.04, 46.5, 32, 2, 46.5, 28.96, 44.04, 26.5, 41, 26.5, 2, 37.96, 26.5, 35.5, 28.96, 35.5, 32, 4]),
        Layer(stroke: false, accent: false, dash: [], cmds: [0, 23.5, 44, 2, 23.5, 47.04, 25.96, 49.5, 29, 49.5, 2, 32.04, 49.5, 34.5, 47.04, 34.5, 44, 2, 34.5, 40.96, 32.04, 38.5, 29, 38.5, 2, 25.96, 38.5, 23.5, 40.96, 23.5, 44, 4]),
    ])
    private static let i_sidebar_notes = Def(category: "note", accent: 0x6EC1FF, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 21, 14, 1, 37, 14, 2, 40.31, 14, 43, 16.69, 43, 20, 1, 43, 43, 2, 43, 46.31, 40.31, 49, 37, 49, 1, 21, 49, 2, 17.69, 49, 15, 46.31, 15, 43, 1, 15, 20, 2, 15, 16.69, 17.69, 14, 21, 14, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 25, 1, 36, 25, 0, 22, 32, 1, 36, 32, 0, 22, 39, 1, 29, 39]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 39, 47, 1, 47, 39]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 47, 39, 1, 50, 36]),
    ])
    private static let i_sidebar_shelf = Def(category: "file", accent: nil, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 13, 21, 1, 13, 44, 3, 13, 49, 18, 49, 1, 46, 49, 3, 51, 49, 51, 44, 1, 51, 26, 3, 51, 22, 47, 22, 1, 31, 22, 1, 26, 15, 1, 18, 15, 3, 13, 15, 13, 20, 4]),
    ])
    private static let i_sidebar_health = Def(category: "health", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 32, 49, 2, 14, 38, 14, 22, 24, 20, 2, 28, 19, 31, 21, 32, 24, 2, 33, 21, 36, 19, 40, 20, 2, 50, 22, 50, 38, 32, 49, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 23, 35, 1, 28, 35, 1, 31, 29, 1, 35, 41, 1, 38, 35, 1, 41, 35]),
    ])
    private static let i_sidebar_menubar = Def(category: "resident", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 12, 22, 1, 52, 22, 0, 12, 42, 1, 52, 42]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 32, 1, 24, 32, 0, 30, 32, 1, 34, 32]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 42, 26, 1, 42, 38]),
    ])
    private static let i_sidebar_quotes = Def(category: "quotes", accent: 0x5FE0B0, layers: [
        Layer(stroke: false, accent: false, dash: [], cmds: [0, 15.5, 34, 1, 19.5, 34, 2, 20.88, 34, 22, 35.12, 22, 36.5, 1, 22, 47.5, 2, 22, 48.88, 20.88, 50, 19.5, 50, 1, 15.5, 50, 2, 14.12, 50, 13, 48.88, 13, 47.5, 1, 13, 36.5, 2, 13, 35.12, 14.12, 34, 15.5, 34, 4]),
        Layer(stroke: false, accent: false, dash: [], cmds: [0, 29.5, 24, 1, 33.5, 24, 2, 34.88, 24, 36, 25.12, 36, 26.5, 1, 36, 47.5, 2, 36, 48.88, 34.88, 50, 33.5, 50, 1, 29.5, 50, 2, 28.12, 50, 27, 48.88, 27, 47.5, 1, 27, 26.5, 2, 27, 25.12, 28.12, 24, 29.5, 24, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 43.5, 13, 1, 47.5, 13, 2, 48.88, 13, 50, 14.12, 50, 15.5, 1, 50, 47.5, 2, 50, 48.88, 48.88, 50, 47.5, 50, 1, 43.5, 50, 2, 42.12, 50, 41, 48.88, 41, 47.5, 1, 41, 15.5, 2, 41, 14.12, 42.12, 13, 43.5, 13, 4]),
    ])
    private static let i_sidebar_web = Def(category: "resident", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 26, 12, 1, 38, 12, 2, 41.87, 12, 45, 15.13, 45, 19, 1, 45, 45, 2, 45, 48.87, 41.87, 52, 38, 52, 1, 26, 52, 2, 22.13, 52, 19, 48.87, 19, 45, 1, 19, 19, 2, 19, 15.13, 22.13, 12, 26, 12, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 19, 22, 1, 45, 22]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 26.5, 28, 1, 37.5, 28, 2, 38.88, 28, 40, 29.12, 40, 30.5, 1, 40, 34.5, 2, 40, 35.88, 38.88, 37, 37.5, 37, 1, 26.5, 37, 2, 25.12, 37, 24, 35.88, 24, 34.5, 1, 24, 30.5, 2, 24, 29.12, 25.12, 28, 26.5, 28, 4]),
    ])
    private static let i_sidebar_since = Def(category: "text", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 19, 12, 1, 45, 12, 2, 48.87, 12, 52, 15.13, 52, 19, 1, 52, 19, 2, 52, 22.87, 48.87, 26, 45, 26, 1, 19, 26, 2, 15.13, 26, 12, 22.87, 12, 19, 1, 12, 19, 2, 12, 15.13, 15.13, 12, 19, 12, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 21, 15.5, 2, 22.93, 15.5, 24.5, 17.07, 24.5, 19, 2, 24.5, 20.93, 22.93, 22.5, 21, 22.5, 2, 19.07, 22.5, 17.5, 20.93, 17.5, 19, 2, 17.5, 17.07, 19.07, 15.5, 21, 15.5, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 20, 51, 1, 20, 43, 0, 32, 51, 1, 32, 38, 0, 44, 51, 1, 44, 34]),
    ])
    private static let i_action_ask = Def(category: "calc", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 24, 24, 3, 24, 14, 33, 14, 3, 42, 14, 42, 23, 3, 42, 30, 33, 33, 3, 32, 35, 32, 38]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 28.6, 48, 2, 28.6, 49.21, 29.25, 50.34, 30.3, 50.94, 2, 31.35, 51.55, 32.65, 51.55, 33.7, 50.94, 2, 34.75, 50.34, 35.4, 49.21, 35.4, 48, 2, 35.4, 46.79, 34.75, 45.66, 33.7, 45.06, 2, 32.65, 44.45, 31.35, 44.45, 30.3, 45.06, 2, 29.25, 45.66, 28.6, 46.79, 28.6, 48, 4]),
    ])
    private static let i_action_translate = Def(category: "developer", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 30, 50, 1, 39, 27, 1, 48, 50, 0, 33.5, 42, 1, 44.5, 42]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 13, 20, 1, 31, 20, 0, 22, 14, 1, 22, 20, 0, 27, 20, 3, 24, 31, 14, 36, 0, 17, 22, 3, 21, 31, 31, 36]),
    ])
    private static let i_action_flomo = Def(category: "health", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 14, 1, 48, 14, 1, 48, 37, 1, 36, 50, 1, 16, 50, 4, 0, 36, 50, 1, 36, 37, 1, 48, 37]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 23, 25, 1, 40, 25, 0, 23, 33, 1, 30, 33]),
    ])
    private static let i_action_calendar = Def(category: "dateTime", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 21, 18, 1, 43, 18, 2, 46.87, 18, 50, 21.13, 50, 25, 1, 50, 43, 2, 50, 46.87, 46.87, 50, 43, 50, 1, 21, 50, 2, 17.13, 50, 14, 46.87, 14, 43, 1, 14, 25, 2, 14, 21.13, 17.13, 18, 21, 18, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 28, 1, 50, 28, 0, 24, 13, 1, 24, 22, 0, 40, 13, 1, 40, 22]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 34.5, 35, 1, 39.5, 35, 2, 40.88, 35, 42, 36.12, 42, 37.5, 1, 42, 41.5, 2, 42, 42.88, 40.88, 44, 39.5, 44, 1, 34.5, 44, 2, 33.12, 44, 32, 42.88, 32, 41.5, 1, 32, 37.5, 2, 32, 36.12, 33.12, 35, 34.5, 35, 4]),
    ])
    private static let i_action_todo = Def(category: "quotes", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 15, 32, 2, 15, 41.39, 22.61, 49, 32, 49, 2, 41.39, 49, 49, 41.39, 49, 32, 2, 49, 22.61, 41.39, 15, 32, 15, 2, 22.61, 15, 15, 22.61, 15, 32, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 23, 33, 1, 29.5, 39.5, 1, 41.5, 26]),
    ])
    private static let i_action_dayOne = Def(category: "clip", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 32, 18, 3, 22, 14, 14, 17, 1, 14, 47, 3, 22, 44, 32, 48, 3, 42, 44, 50, 47, 1, 50, 17, 3, 42, 14, 32, 18, 1, 32, 48]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 38, 15, 1, 38, 29, 1, 42.5, 25, 1, 47, 29, 1, 47, 15, 4]),
    ])
    private static let i_action_google = Def(category: "network", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 15, 27, 2, 15, 33.63, 20.37, 39, 27, 39, 2, 33.63, 39, 39, 33.63, 39, 27, 2, 39, 20.37, 33.63, 15, 27, 15, 2, 20.37, 15, 15, 20.37, 15, 27, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 36, 36, 1, 49, 49]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 21, 23, 3, 23, 19, 27, 19]),
    ])
    private static let i_action_kagi = Def(category: "timer", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 27, 2, 14, 34.18, 19.82, 40, 27, 40, 2, 34.18, 40, 40, 34.18, 40, 27, 2, 40, 19.82, 34.18, 14, 27, 14, 2, 19.82, 14, 14, 19.82, 14, 27, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 37, 37, 1, 49, 49]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 22, 27, 2, 22, 29.76, 24.24, 32, 27, 32, 2, 29.76, 32, 32, 29.76, 32, 27, 2, 32, 24.24, 29.76, 22, 27, 22, 2, 24.24, 22, 22, 24.24, 22, 27, 4]),
    ])
    private static let i_action_openURL = Def(category: "clip", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 13.62, 39.07, 1, 22.1, 30.59, 2, 25.22, 27.46, 30.29, 27.46, 33.41, 30.59, 1, 33.41, 30.59, 2, 36.54, 33.71, 36.54, 38.78, 33.41, 41.9, 1, 24.93, 50.38, 2, 21.8, 53.51, 16.74, 53.51, 13.62, 50.38, 1, 13.62, 50.38, 2, 10.49, 47.26, 10.49, 42.2, 13.62, 39.07, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 30.59, 22.1, 1, 39.07, 13.62, 2, 42.2, 10.49, 47.26, 10.49, 50.38, 13.62, 1, 50.38, 13.62, 2, 53.51, 16.74, 53.51, 21.8, 50.38, 24.93, 1, 41.9, 33.41, 2, 38.78, 36.54, 33.71, 36.54, 30.59, 33.41, 1, 30.59, 33.41, 2, 27.46, 30.29, 27.46, 25.22, 30.59, 22.1, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 26.34, 37.66, 1, 37.66, 26.34]),
    ])
    private static let i_action_copy = Def(category: "system", accent: nil, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 27, 21, 1, 42, 21, 2, 45.31, 21, 48, 23.69, 48, 27, 1, 48, 44, 2, 48, 47.31, 45.31, 50, 42, 50, 1, 27, 50, 2, 23.69, 50, 21, 47.31, 21, 44, 1, 21, 27, 2, 21, 23.69, 23.69, 21, 27, 21, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 40, 1, 16, 18, 3, 16, 14, 20, 14, 1, 38, 14]),
    ])
    private static let i_action_cut = Def(category: "system", accent: nil, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 15, 46, 2, 15, 49.31, 17.69, 52, 21, 52, 2, 24.31, 52, 27, 49.31, 27, 46, 2, 27, 42.69, 24.31, 40, 21, 40, 2, 17.69, 40, 15, 42.69, 15, 46, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 37, 46, 2, 37, 49.31, 39.69, 52, 43, 52, 2, 46.31, 52, 49, 49.31, 49, 46, 2, 49, 42.69, 46.31, 40, 43, 40, 2, 39.69, 40, 37, 42.69, 37, 46, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 25, 41, 1, 41, 14, 0, 39, 41, 1, 23, 14]),
    ])
    private static let i_action_paste = Def(category: "system", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 19, 1, 42, 19, 2, 45.31, 19, 48, 21.69, 48, 25, 1, 48, 44, 2, 48, 47.31, 45.31, 50, 42, 50, 1, 22, 50, 2, 18.69, 50, 16, 47.31, 16, 44, 1, 16, 25, 2, 16, 21.69, 18.69, 19, 22, 19, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 28.5, 14, 1, 35.5, 14, 2, 37.43, 14, 39, 15.57, 39, 17.5, 1, 39, 19.5, 2, 39, 21.43, 37.43, 23, 35.5, 23, 1, 28.5, 23, 2, 26.57, 23, 25, 21.43, 25, 19.5, 1, 25, 17.5, 2, 25, 15.57, 26.57, 14, 28.5, 14, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 32, 29, 1, 32, 43, 0, 26, 37, 1, 32, 43, 1, 38, 37]),
    ])
    private static let i_action_lookup = Def(category: "file", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 32, 18, 3, 22, 14, 14, 17, 1, 14, 47, 3, 22, 44, 32, 48, 3, 42, 44, 50, 47, 1, 50, 17, 3, 42, 14, 32, 18, 1, 32, 48]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 36.5, 31, 2, 36.5, 33.49, 38.51, 35.5, 41, 35.5, 2, 43.49, 35.5, 45.5, 33.49, 45.5, 31, 2, 45.5, 28.51, 43.49, 26.5, 41, 26.5, 2, 38.51, 26.5, 36.5, 28.51, 36.5, 31, 4]),
    ])
    private static let i_action_notes = Def(category: "note", accent: 0x6EC1FF, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 21, 15, 1, 43, 15, 2, 46.87, 15, 50, 18.13, 50, 22, 1, 50, 44, 2, 50, 47.87, 46.87, 51, 43, 51, 1, 21, 51, 2, 17.13, 51, 14, 47.87, 14, 44, 1, 14, 22, 2, 14, 18.13, 17.13, 15, 21, 15, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22, 10, 1, 22, 19, 0, 32, 10, 1, 32, 19, 0, 42, 10, 1, 42, 19]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 22, 31, 1, 42, 31, 0, 22, 39, 1, 33, 39]),
    ])
    private static let i_action_excerpt = Def(category: "text", accent: 0xFFC83D, layers: [
        Layer(stroke: false, accent: false, dash: [], cmds: [0, 13, 36, 1, 13, 27, 3, 13, 19, 21, 19, 1, 21, 24, 3, 18, 24, 18, 28, 1, 22, 28, 1, 22, 36, 4]),
        Layer(stroke: false, accent: false, dash: [], cmds: [0, 31, 36, 1, 31, 27, 3, 31, 19, 39, 19, 1, 39, 24, 3, 36, 24, 36, 28, 1, 40, 28, 1, 40, 36, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 13, 46, 1, 51, 46]),
    ])
    private static let i_action_rewrite = Def(category: "text", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 20, 1, 44, 20]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 30, 1, 34, 30]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 40, 1, 24, 40]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 32, 50, 1, 34, 42, 1, 46, 30, 1, 52, 36, 1, 40, 48, 4]),
    ])
    private static let i_action_pasteHistory = Def(category: "clip", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 32, 2, 14.02, 23.75, 19.64, 16.56, 27.65, 14.57, 2, 35.66, 12.57, 44, 16.28, 47.88, 23.56, 2, 51.77, 30.85, 50.2, 39.84, 44.08, 45.38, 2, 37.96, 50.92, 28.86, 51.59, 22, 47]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 11, 22, 1, 14, 32, 1, 23, 28]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 32, 22, 1, 32, 32, 1, 39, 36]),
    ])
    private static let i_action_toolsMore = Def(category: "developer", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 21, 1, 28, 32, 1, 16, 43]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 33, 44, 2, 33, 45.66, 34.34, 47, 36, 47, 2, 37.66, 47, 39, 45.66, 39, 44, 2, 39, 42.34, 37.66, 41, 36, 41, 2, 34.34, 41, 33, 42.34, 33, 44, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 43, 44, 2, 43, 45.66, 44.34, 47, 46, 47, 2, 47.66, 47, 49, 45.66, 49, 44, 2, 49, 42.34, 47.66, 41, 46, 41, 2, 44.34, 41, 43, 42.34, 43, 44, 4]),
    ])
    private static let i_searchrow_note = Def(category: "note", accent: 0x6EC1FF, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 14, 1, 48, 14, 1, 48, 50, 1, 16, 50, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 24, 24, 1, 40, 24, 0, 24, 31, 1, 34, 31]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 38, 42, 1, 46, 42, 0, 42, 38, 1, 42, 46]),
    ])
    private static let i_searchrow_todo = Def(category: "quotes", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 15, 32, 2, 15, 41.39, 22.61, 49, 32, 49, 2, 41.39, 49, 49, 41.39, 49, 32, 2, 49, 22.61, 41.39, 15, 32, 15, 2, 22.61, 15, 15, 22.61, 15, 32, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 23, 33, 1, 29.5, 39.5, 1, 41.5, 26]),
    ])
    private static let i_searchrow_search = Def(category: "network", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 14, 26, 2, 14, 32.63, 19.37, 38, 26, 38, 2, 32.63, 38, 38, 32.63, 38, 26, 2, 38, 19.37, 32.63, 14, 26, 14, 2, 19.37, 14, 14, 19.37, 14, 26, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 35, 35, 1, 45, 45]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 45, 18, 1, 54, 18, 1, 54, 27, 0, 54, 18, 1, 44, 28]),
    ])
    private static let i_searchrow_ask = Def(category: "calc", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 24, 24, 3, 24, 14, 33, 14, 3, 42, 14, 42, 23, 3, 42, 30, 33, 33, 3, 32, 35, 32, 38]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 28.6, 48, 2, 28.6, 49.21, 29.25, 50.34, 30.3, 50.94, 2, 31.35, 51.55, 32.65, 51.55, 33.7, 50.94, 2, 34.75, 50.34, 35.4, 49.21, 35.4, 48, 2, 35.4, 46.79, 34.75, 45.66, 33.7, 45.06, 2, 32.65, 44.45, 31.35, 44.45, 30.3, 45.06, 2, 29.25, 45.66, 28.6, 46.79, 28.6, 48, 4]),
    ])
    private static let i_searchrow_flomo = Def(category: "health", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 16, 14, 1, 48, 14, 1, 48, 37, 1, 36, 50, 1, 16, 50, 4, 0, 36, 50, 1, 36, 37, 1, 48, 37]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 23, 25, 1, 40, 25, 0, 23, 33, 1, 30, 33]),
    ])
    private static let i_searchrow_settings = Def(category: "system", accent: 0x5FE0B0, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 19, 32, 2, 19, 39.18, 24.82, 45, 32, 45, 2, 39.18, 45, 45, 39.18, 45, 32, 2, 45, 24.82, 39.18, 19, 32, 19, 2, 24.82, 19, 19, 24.82, 19, 32, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 49.5, 32, 1, 53, 32, 0, 44.4, 44.4, 1, 46.8, 46.8, 0, 32, 49.5, 1, 32, 53, 0, 19.6, 44.4, 1, 17.2, 46.8, 0, 14.5, 32, 1, 11, 32, 0, 19.6, 19.6, 1, 17.2, 17.2, 0, 32, 14.5, 1, 32, 11, 0, 44.4, 19.6, 1, 46.8, 17.2]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 27.5, 32, 2, 27.5, 34.49, 29.51, 36.5, 32, 36.5, 2, 34.49, 36.5, 36.5, 34.49, 36.5, 32, 2, 36.5, 29.51, 34.49, 27.5, 32, 27.5, 2, 29.51, 27.5, 27.5, 29.51, 27.5, 32, 4]),
    ])
    private static let i_searchrow_window = Def(category: "timer", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 18, 20, 1, 38, 20, 2, 41.31, 20, 44, 22.69, 44, 26, 1, 44, 42, 2, 44, 45.31, 41.31, 48, 38, 48, 1, 18, 48, 2, 14.69, 48, 12, 45.31, 12, 42, 1, 12, 26, 2, 12, 22.69, 14.69, 20, 18, 20, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 12, 29, 1, 44, 29]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 38, 24, 1, 51, 11, 0, 42, 11, 1, 51, 11, 1, 51, 20]),
    ])
    private static let i_searchrow_web = Def(category: "network", accent: 0xFF8A78, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 13, 28, 2, 13, 36.28, 19.72, 43, 28, 43, 2, 36.28, 43, 43, 36.28, 43, 28, 2, 43, 19.72, 36.28, 13, 28, 13, 2, 19.72, 13, 13, 19.72, 13, 28, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 13, 28, 1, 43, 28, 0, 28, 13, 2, 21, 20, 21, 36, 28, 43, 2, 35, 36, 35, 20, 28, 13]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 37.5, 44, 2, 37.5, 47.59, 40.41, 50.5, 44, 50.5, 2, 47.59, 50.5, 50.5, 47.59, 50.5, 44, 2, 50.5, 40.41, 47.59, 37.5, 44, 37.5, 2, 40.41, 37.5, 37.5, 40.41, 37.5, 44, 4]),
        Layer(stroke: true, accent: true, dash: [], cmds: [0, 49, 49, 1, 54, 54]),
    ])
    private static let i_new_browser = Def(category: "clip", accent: 0xFFC83D, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 19, 14, 1, 45, 14, 2, 49.42, 14, 53, 17.58, 53, 22, 1, 53, 42, 2, 53, 46.42, 49.42, 50, 45, 50, 1, 19, 50, 2, 14.58, 50, 11, 46.42, 11, 42, 1, 11, 22, 2, 11, 17.58, 14.58, 14, 19, 14, 4]),
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 22.5, 21, 1, 41.5, 21, 2, 43.99, 21, 46, 23.01, 46, 25.5, 1, 46, 25.5, 2, 46, 27.99, 43.99, 30, 41.5, 30, 1, 22.5, 30, 2, 20.01, 30, 18, 27.99, 18, 25.5, 1, 18, 25.5, 2, 18, 23.01, 20.01, 21, 22.5, 21, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 21.4, 25.5, 2, 21.4, 26.94, 22.56, 28.1, 24, 28.1, 2, 25.44, 28.1, 26.6, 26.94, 26.6, 25.5, 2, 26.6, 24.06, 25.44, 22.9, 24, 22.9, 2, 22.56, 22.9, 21.4, 24.06, 21.4, 25.5, 4]),
    ])
    private static let i_tool_packs = Def(category: "fun", accent: 0xFFD66B, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 30, 14, 2, 31, 26, 38, 33, 50, 34, 2, 38, 35, 31, 42, 30, 54, 2, 29, 42, 22, 35, 10, 34, 2, 22, 33, 29, 26, 30, 14, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 44.5, 15, 2, 44.5, 18.04, 46.96, 20.5, 50, 20.5, 2, 53.04, 20.5, 55.5, 18.04, 55.5, 15, 2, 55.5, 11.96, 53.04, 9.5, 50, 9.5, 2, 46.96, 9.5, 44.5, 11.96, 44.5, 15, 4]),
    ])
    private static let i_cat_fun = Def(category: "fun", accent: 0xFFD66B, layers: [
        Layer(stroke: true, accent: false, dash: [], cmds: [0, 30, 12, 2, 31, 25, 39, 33, 52, 34, 2, 39, 35, 31, 43, 30, 56, 2, 29, 43, 21, 35, 8, 34, 2, 21, 33, 29, 25, 30, 12, 4]),
        Layer(stroke: false, accent: true, dash: [], cmds: [0, 44.5, 15, 2, 44.5, 18.04, 46.96, 20.5, 50, 20.5, 2, 53.04, 20.5, 55.5, 18.04, 55.5, 15, 2, 55.5, 11.96, 53.04, 9.5, 50, 9.5, 2, 46.96, 9.5, 44.5, 11.96, 44.5, 15, 4]),
    ])

    static let all: [String: Def] = {
        var m: [String: Def] = [:]
        m["tool.fx"] = i_tool_fx
        m["tool.date"] = i_tool_date
        m["tool.mortgage"] = i_tool_mortgage
        m["tool.tax"] = i_tool_tax
        m["tool.holiday"] = i_tool_holiday
        m["tool.unit"] = i_tool_unit
        m["tool.timezone"] = i_tool_timezone
        m["tool.percent"] = i_tool_percent
        m["tool.rmb"] = i_tool_rmb
        m["tool.timestamp"] = i_tool_timestamp
        m["tool.random"] = i_tool_random
        m["tool.wordcount"] = i_tool_wordcount
        m["tool.timer"] = i_tool_timer
        m["tool.json"] = i_tool_json
        m["tool.encoding"] = i_tool_encoding
        m["tool.hash"] = i_tool_hash
        m["tool.uuid"] = i_tool_uuid
        m["tool.textCase"] = i_tool_textCase
        m["tool.radix"] = i_tool_radix
        m["tool.qr"] = i_tool_qr
        m["tool.kill"] = i_tool_kill
        m["tool.image"] = i_tool_image
        m["tool.ocr"] = i_tool_ocr
        m["tool.pdf"] = i_tool_pdf
        m["tool.pdfImage"] = i_tool_pdfImage
        m["tool.cutout"] = i_tool_cutout
        m["tool.rename"] = i_tool_rename
        m["tool.keepAwake"] = i_tool_keepAwake
        m["tool.menuBarTidy"] = i_tool_menuBarTidy
        m["tool.webShortcut"] = i_tool_webShortcut
        m["tool.health"] = i_tool_health
        m["tool.countdown"] = i_tool_countdown
        m["tool.nextMeeting"] = i_tool_nextMeeting
        m["tool.quotes"] = i_tool_quotes
        m["tool.web"] = i_tool_web
        m["tool.systemSwitch"] = i_tool_systemSwitch
        m["tool.systemReadout"] = i_tool_systemReadout
        m["tool.timeProgress"] = i_tool_timeProgress
        m["tool.chineseConvert"] = i_tool_chineseConvert
        m["tool.pinyin"] = i_tool_pinyin
        m["tool.password"] = i_tool_password
        m["tool.colorPick"] = i_tool_colorPick
        m["tool.pinScreen"] = i_tool_pinScreen
        m["tool.spark"] = i_tool_spark
        m["tool.network"] = i_tool_network
        m["cat.calc"] = i_cat_calc
        m["cat.dateTime"] = i_cat_dateTime
        m["cat.timer"] = i_cat_timer
        m["cat.image"] = i_cat_image
        m["cat.file"] = i_cat_file
        m["cat.text"] = i_cat_text
        m["cat.resident"] = i_cat_resident
        m["cat.health"] = i_cat_health
        m["cat.system"] = i_cat_system
        m["cat.quotes"] = i_cat_quotes
        m["cat.network"] = i_cat_network
        m["cat.developer"] = i_cat_developer
        m["obj.clipboard"] = i_obj_clipboard
        m["obj.selection"] = i_obj_selection
        m["obj.note"] = i_obj_note
        m["obj.water"] = i_obj_water
        m["obj.sit"] = i_obj_sit
        m["obj.eye"] = i_obj_eye
        m["obj.result"] = i_obj_result
        m["obj.favorite"] = i_obj_favorite
        m["obj.secret"] = i_obj_secret
        m["obj.folder"] = i_obj_folder
        m["obj.web"] = i_obj_web
        m["sidebar.general"] = i_sidebar_general
        m["sidebar.tools"] = i_sidebar_tools
        m["sidebar.selection"] = i_sidebar_selection
        m["sidebar.panel"] = i_sidebar_panel
        m["sidebar.clipboard"] = i_sidebar_clipboard
        m["sidebar.ai"] = i_sidebar_ai
        m["sidebar.permissions"] = i_sidebar_permissions
        m["sidebar.shortcuts"] = i_sidebar_shortcuts
        m["sidebar.notes"] = i_sidebar_notes
        m["sidebar.shelf"] = i_sidebar_shelf
        m["sidebar.health"] = i_sidebar_health
        m["sidebar.menubar"] = i_sidebar_menubar
        m["sidebar.quotes"] = i_sidebar_quotes
        m["sidebar.web"] = i_sidebar_web
        m["sidebar.since"] = i_sidebar_since
        m["action.ask"] = i_action_ask
        m["action.translate"] = i_action_translate
        m["action.flomo"] = i_action_flomo
        m["action.calendar"] = i_action_calendar
        m["action.todo"] = i_action_todo
        m["action.dayOne"] = i_action_dayOne
        m["action.google"] = i_action_google
        m["action.kagi"] = i_action_kagi
        m["action.openURL"] = i_action_openURL
        m["action.copy"] = i_action_copy
        m["action.cut"] = i_action_cut
        m["action.paste"] = i_action_paste
        m["action.lookup"] = i_action_lookup
        m["action.notes"] = i_action_notes
        m["action.excerpt"] = i_action_excerpt
        m["action.rewrite"] = i_action_rewrite
        m["action.pasteHistory"] = i_action_pasteHistory
        m["action.toolsMore"] = i_action_toolsMore
        m["searchrow.note"] = i_searchrow_note
        m["searchrow.todo"] = i_searchrow_todo
        m["searchrow.search"] = i_searchrow_search
        m["searchrow.ask"] = i_searchrow_ask
        m["searchrow.flomo"] = i_searchrow_flomo
        m["searchrow.settings"] = i_searchrow_settings
        m["searchrow.window"] = i_searchrow_window
        m["searchrow.web"] = i_searchrow_web
        m["new.browser"] = i_new_browser
        m["tool.packs"] = i_tool_packs
        m["cat.fun"] = i_cat_fun
        return m
    }()
}
