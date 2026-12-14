// 生成 PicView 图标：1024x1024 PNG（经典「相册照片」造型，纯 CoreGraphics 绘制）
// 用法：swiftc -O -o /tmp/makeicon tools/make-icon.swift && /tmp/makeicon <输出.png>
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let canvas = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()

guard let context = CGContext(
    data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0,
    space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    FileHandle.standardError.write("无法创建绘图上下文\n".data(using: .utf8)!)
    exit(1)
}

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

func gradient(_ colors: [CGColor], from: CGPoint, to: CGPoint) -> CGGradient {
    CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil)!
}

// MARK: 底板：蓝紫渐变圆角方形（macOS 图标风格，四周留透明边）

let side = CGFloat(canvas)
context.saveGState()
let plate = CGRect(x: 56, y: 56, width: side - 112, height: side - 112)
context.addPath(CGPath(roundedRect: plate, cornerWidth: 205, cornerHeight: 205, transform: nil))
context.clip()
context.drawLinearGradient(
    gradient([color(0x6E9BFF), color(0x8F6BFF)], from: .zero, to: .zero),
    start: CGPoint(x: plate.minX, y: plate.maxY),
    end: CGPoint(x: plate.maxX, y: plate.minY),
    options: []
)
context.restoreGState()

// MARK: 白色相片卡（略微倾斜）

context.saveGState()
context.translateBy(x: side / 2, y: side / 2)
context.rotate(by: -6 * .pi / 180)
context.setShadow(offset: CGSize(width: 0, height: -16), blur: 70, color: color(0x1B1636, 0.35))
let card = CGRect(x: -278, y: -262, width: 556, height: 524)
context.setFillColor(color(0xFFFFFF))
context.addPath(CGPath(roundedRect: card, cornerWidth: 68, cornerHeight: 68, transform: nil))
context.fillPath()
context.restoreGState()

// MARK: 相片内容：日落风景

context.saveGState()
context.translateBy(x: side / 2, y: side / 2)
context.rotate(by: -6 * .pi / 180)
let photo = card.insetBy(dx: 30, dy: 30)
context.addPath(CGPath(roundedRect: photo, cornerWidth: 42, cornerHeight: 42, transform: nil))
context.clip()

context.drawLinearGradient(
    gradient([color(0xFFE0A3), color(0xFF9F6B), color(0xFF7A5C)], from: .zero, to: .zero),
    start: CGPoint(x: photo.minX, y: photo.maxY),
    end: CGPoint(x: photo.maxX, y: photo.minY),
    options: []
)

// 太阳
context.setFillColor(color(0xFFF6D8))
context.fillEllipse(in: CGRect(x: photo.maxX - 205, y: photo.minY + 268, width: 116, height: 116))

// 远山
let farMountain = CGMutablePath()
farMountain.move(to: CGPoint(x: photo.minX, y: photo.minY + 8))
farMountain.addLine(to: CGPoint(x: photo.minX + 190, y: photo.minY + 246))
farMountain.addLine(to: CGPoint(x: photo.minX + 372, y: photo.minY + 8))
farMountain.closeSubpath()
context.setFillColor(color(0x6B4CA0, 0.55))
context.addPath(farMountain)
context.fillPath()

// 近山
let nearMountain = CGMutablePath()
nearMountain.move(to: CGPoint(x: photo.minX + 96, y: photo.minY + 8))
nearMountain.addLine(to: CGPoint(x: photo.minX + 292, y: photo.minY + 286))
nearMountain.addLine(to: CGPoint(x: photo.minX + 400, y: photo.minY + 152))
nearMountain.addLine(to: CGPoint(x: photo.maxX + 2, y: photo.minY + 60))
nearMountain.addLine(to: CGPoint(x: photo.maxX + 2, y: photo.minY + 8))
nearMountain.closeSubpath()
context.setFillColor(color(0x3D2C63))
context.addPath(nearMountain)
context.fillPath()

context.restoreGState()

// MARK: 输出 PNG

guard let image = context.makeImage() else { exit(1) }
let url = URL(fileURLWithPath: outputPath)
guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    FileHandle.standardError.write("无法写入 \(outputPath)\n".data(using: .utf8)!)
    exit(1)
}
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { exit(1) }
print("已生成 \(outputPath)")
