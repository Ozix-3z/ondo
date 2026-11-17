// Gera Resources/AppIcon.icns: onda feita de caracteres ASCII em âmbar sobre preto (desenho próprio).
// Uso: swift scripts/make-icon.swift   (precisa de sips e iconutil, que vêm com o macOS)
import AppKit
import CoreText

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

// Fundo: quadrado arredondado na grade de ícones do macOS (824 px com margem de 100), preto com vinheta.
let card = CGRect(x: 100, y: 100, width: 824, height: 824)
ctx.addPath(CGPath(roundedRect: card, cornerWidth: 185, cornerHeight: 185, transform: nil))
ctx.clip()
let vignette = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 0.10, green: 0.09, blue: 0.08, alpha: 1),
                                                       CGColor(srgbRed: 0.02, green: 0.02, blue: 0.02, alpha: 1)] as CFArray,
                          locations: [0, 1])!
ctx.drawRadialGradient(vignette, startCenter: CGPoint(x: 512, y: 512), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 512), endRadius: 600, options: [])

// Onda: cada célula vira um caractere da rampa, conforme a distância até a curva.
let ramp = Array(" .:-=+*#%@")
let n = 15
let cell = card.width / CGFloat(n)
let font = CTFontCreateWithName("Menlo-Bold" as CFString, cell * 0.92, nil)
ctx.setShadow(offset: .zero, blur: 22, color: CGColor(srgbRed: 1, green: 0.62, blue: 0.1, alpha: 0.55)) // brilho
for row in 0..<n {
    for col in 0..<n {
        let x = (Double(col) + 0.5) / Double(n), y = (Double(row) + 0.5) / Double(n)
        let curve = 0.58 + 0.15 * sin(2 * .pi * x + 0.3)        // onda principal: crista, vale, crista
        let echo = 0.30 + 0.08 * sin(2 * .pi * x + 1.5)          // onda mais fraca embaixo, como água
        let band = exp(-pow((y - curve) / 0.085, 2)) + 0.45 * exp(-pow((y - echo) / 0.06, 2))
        let grain = 0.06 * sin(x * 23 + y * 17) // textura leve fora das faixas
        let v = min(0.999, max(0, band + grain))
        let index = Int(v * Double(ramp.count))
        guard index > 0 else { continue }
        let alpha = 0.35 + 0.65 * Double(index) / Double(ramp.count - 1)
        let color = CGColor(srgbRed: 1, green: 0.69, blue: 0.13, alpha: alpha)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(ramp[index]),
                                                                       attributes: [.font: font, .foregroundColor: color]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        ctx.textPosition = CGPoint(x: card.minX + CGFloat(col) * cell + (cell - width) / 2,
                                   y: card.minY + CGFloat(row) * cell + cell * 0.22)
        CTLineDraw(line, ctx)
    }
}

// 1024 px -> iconset (16…512 @1x/@2x) -> .icns
let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let master = iconset.appendingPathComponent("icon_512x512@2x.png")
let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: master)

func run(_ args: [String]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    try! p.run()
    p.waitUntilExit()
    precondition(p.terminationStatus == 0, "falhou: \(args.joined(separator: " "))")
}
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] where !(points == 512 && scale == 2) {
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        run(["sips", "-z", "\(points * scale)", "\(points * scale)", master.path, "--out", iconset.appendingPathComponent(name).path])
    }
}
let resources = root.appendingPathComponent("Resources")
try? FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
run(["iconutil", "-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path])
try? FileManager.default.copyItem(at: master, to: resources.appendingPathComponent("AppIcon-1024.png"))
print("OK: Resources/AppIcon.icns")
