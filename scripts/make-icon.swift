import AppKit
import Foundation

// 生成 macOS 26 分层图标 Resources/AppIcon.icon（Icon Composer 格式）：
// 背景用系统天蓝自动渐变，前景为纯净白色云端上传图库 SF Symbol，液态玻璃高光与深色/着色外观交给 macOS 26 系统渲染。
let outIcon = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.icon"

let canvas = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: canvas,
    pixelsHigh: canvas,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let s = CGFloat(canvas)
let symbolName = "icloud.and.arrow.up"
let config = NSImage.SymbolConfiguration(pointSize: s * 0.43, weight: .semibold)
    .applying(.init(paletteColors: [.white]))

if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
    .withSymbolConfiguration(config)
{
    let size = symbol.size
    symbol.draw(in: CGRect(
        x: (s - size.width) / 2,
        y: (s - size.height) / 2,
        width: size.width,
        height: size.height
    ))
}
NSGraphicsContext.restoreGraphicsState()

let json = """
{
  "fill" : {
    "automatic-gradient" : "extended-srgb:0.03922,0.51765,1.00000,1.00000"
  },
  "groups" : [
    {
      "layers" : [
        {
          "image-name" : "symbol.png",
          "name" : "symbol"
        }
      ],
      "shadow" : {
        "kind" : "neutral",
        "opacity" : 0.42
      },
      "translucency" : {
        "enabled" : true,
        "value" : 0.35
      }
    }
  ],
  "supported-platforms" : {
    "squares" : "shared"
  }
}

"""

let fm = FileManager.default
let root = URL(fileURLWithPath: outIcon)
try? fm.removeItem(at: root)
try fm.createDirectory(at: root.appendingPathComponent("Assets"), withIntermediateDirectories: true)
try rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent("Assets/symbol.png"))
try json.write(to: root.appendingPathComponent("icon.json"), atomically: true, encoding: .utf8)
print("icon: \(outIcon)")
