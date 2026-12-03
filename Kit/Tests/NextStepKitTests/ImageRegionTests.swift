import XCTest
import CoreGraphics
@testable import NextStepKit

/// 0.65.0：长按右键按在图片 / 气泡上，从截图里找出按住的那一块
final class ImageRegionTests: XCTestCase {
    /// 画一张 w×h 的底色图，在 rects 里填上别的颜色（可选：里面再点几个底色像素，模拟图片里有和底色一样的点）
    private func canvas(_ w: Int, _ h: Int, bg: (UInt8, UInt8, UInt8) = (245, 245, 245),
                        fills: [(CGRect, (UInt8, UInt8, UInt8))]) -> ImageRegion.Pixels {
        var data = [UInt8](repeating: 255, count: w * h * 4)
        func put(_ x: Int, _ y: Int, _ c: (UInt8, UInt8, UInt8)) {
            let i = (y * w + x) * 4; data[i] = c.0; data[i + 1] = c.1; data[i + 2] = c.2
        }
        for y in 0..<h { for x in 0..<w { put(x, y, bg) } }
        for (r, c) in fills { for y in Int(r.minY)..<Int(r.maxY) { for x in Int(r.minX)..<Int(r.maxX) { put(x, y, c) } } }
        return ImageRegion.Pixels(width: w, height: h, data: data)
    }

    func testFindsTheImageUnderThePoint() {
        let card = CGRect(x: 100, y: 80, width: 300, height: 180)
        let p = canvas(800, 600, fills: [(card, (40, 90, 160)), (CGRect(x: 120, y: 120, width: 200, height: 20), (255, 255, 255))])
        XCTAssertEqual(ImageRegion.find(in: p, at: (200, 200), minSize: (80, 48)), .region(card))
        XCTAssertEqual(ImageRegion.find(in: p, at: (130, 125), minSize: (80, 48)), .region(card), "按在图里的白字上也一样")
    }

    func testBlankAreaIsBlank() {
        let p = canvas(800, 600, fills: [(CGRect(x: 100, y: 80, width: 300, height: 180), (40, 90, 160))])
        XCTAssertEqual(ImageRegion.find(in: p, at: (600, 500), minSize: (80, 48)), .blank)
    }

    func testTwoBubblesSeparatedByBackgroundStayApart() {
        let a = CGRect(x: 100, y: 50, width: 200, height: 100), b = CGRect(x: 100, y: 170, width: 260, height: 120)
        let p = canvas(800, 600, fills: [(a, (149, 236, 105)), (b, (255, 255, 255))])
        XCTAssertEqual(ImageRegion.find(in: p, at: (150, 200), minSize: (80, 48)), .region(b))
    }

    func testIconsAndAvatarsAreTooSmall() {
        let p = canvas(800, 600, fills: [(CGRect(x: 20, y: 20, width: 36, height: 36), (200, 60, 60))])
        XCTAssertEqual(ImageRegion.find(in: p, at: (30, 30), minSize: (80, 48)), .tooSmall)
    }

    func testContentFillingTheCaptureIsUnbounded() {
        let p = canvas(400, 300, fills: [(CGRect(x: 0, y: 0, width: 400, height: 120), (10, 10, 10))])
        // 底色是出现最多的那个；黑块撑到左、上、右三条边
        XCTAssertEqual(ImageRegion.find(in: p, at: (200, 60), minSize: (80, 48)), .unbounded)
    }

    func testCropReturnsTheRegionFromACGImage() throws {
        let p = canvas(320, 240, fills: [(CGRect(x: 40, y: 30, width: 160, height: 100), (30, 30, 200))])
        var bytes = p.data
        let image = try XCTUnwrap(bytes.withUnsafeMutableBytes { raw -> CGImage? in
            CGContext(data: raw.baseAddress, width: 320, height: 240, bitsPerComponent: 8, bytesPerRow: 320 * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        })
        let (crop, outcome) = ImageRegion.crop(image, at: (100, 80), minSize: (40, 24))
        XCTAssertEqual(outcome, .region(CGRect(x: 40, y: 30, width: 160, height: 100)))
        XCTAssertEqual(crop?.width, 160)
        XCTAssertEqual(crop?.height, 100)
    }

    /// 11-20 微信名片：上半截和聊天背景几乎同色、只隔一圈 1 像素边框，按在姓名旁边的空白处也要认出整张名片
    func testCardSameColorAsBackgroundInsideAThinBorder() {
        let card = CGRect(x: 100, y: 80, width: 300, height: 180)
        let border: (UInt8, UInt8, UInt8) = (222, 222, 222)
        let p = canvas(800, 600, bg: (243, 243, 243), fills: [
            (CGRect(x: 100, y: 80, width: 300, height: 1), border), (CGRect(x: 100, y: 259, width: 300, height: 1), border),
            (CGRect(x: 100, y: 80, width: 1, height: 180), border), (CGRect(x: 399, y: 80, width: 1, height: 180), border),
            (CGRect(x: 101, y: 180, width: 298, height: 79), (24, 40, 110)),          // 下半截深蓝
            (CGRect(x: 250, y: 120, width: 60, height: 14), (90, 90, 90)),            // 姓名
        ])
        XCTAssertEqual(ImageRegion.find(in: p, at: (150, 130), minSize: (80, 48)), .region(card))
        XCTAssertEqual(ImageRegion.find(in: p, at: (380, 100), minSize: (80, 48)), .region(card), "靠近边框的角落也一样")
        XCTAssertEqual(ImageRegion.find(in: p, at: (600, 400), minSize: (80, 48)), .blank, "名片外面还是空白")
    }

    /// 四周都有东西（上下是气泡、左边头像、右边自己发的气泡），但没有哪一块把鼠标点包住：还是空白
    func testBackgroundSurroundedByBubblesIsStillBlank() {
        let p = canvas(800, 600, fills: [
            (CGRect(x: 100, y: 50, width: 200, height: 100), (255, 255, 255)),
            (CGRect(x: 100, y: 200, width: 200, height: 100), (255, 255, 255)),
            (CGRect(x: 20, y: 140, width: 40, height: 40), (200, 60, 60)),
            (CGRect(x: 600, y: 160, width: 100, height: 30), (149, 236, 105)),
        ])
        XCTAssertEqual(ImageRegion.find(in: p, at: (200, 175), minSize: (80, 48)), .blank)
    }
}
