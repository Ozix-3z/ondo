// Gera Resources/AppIcon.icns (desenho próprio: degradê + laço com seta + play).
// Uso: swift scripts/make-icon.swift   (precisa de sips e iconutil, que vêm com o macOS)
import AppKit

let size = 1024
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

// Fundo: quadrado arredondado na grade de ícones do macOS (824 px com margem de 100).
let card = CGRect(x: 100, y: 100, width: 824, height: 824)
ctx.addPath(CGPath(roundedRect: card, cornerWidth: 185, cornerHeight: 185, transform: nil))
ctx.clip()
let colors = [CGColor(srgbRed: 0.36, green: 0.17, blue: 0.88, alpha: 1), CGColor(srgbRed: 0.10, green: 0.60, blue: 1.00, alpha: 1)]
let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 100, y: 924), end: CGPoint(x: 924, y: 100), options: [])

// Laço: arco de 300° (anti-horário, de 100° até 400°) com ponta de seta no fim.
let center = CGPoint(x: 512, y: 512), radius: CGFloat = 250
let start = CGFloat(100) * .pi / 180, end = CGFloat(40) * .pi / 180
ctx.setStrokeColor(.white)
ctx.setLineWidth(72)
ctx.setLineCap(.round)
ctx.addArc(center: center, radius: radius, startAngle: start, endAngle: end + 2 * .pi, clockwise: false)
ctx.strokePath()

let tip = CGPoint(x: center.x + radius * cos(end), y: center.y + radius * sin(end))
let forward = CGPoint(x: -sin(end), y: cos(end)) // tangente no sentido anti-horário
let outward = CGPoint(x: cos(end), y: sin(end))
ctx.setFillColor(.white)
ctx.move(to: CGPoint(x: tip.x + forward.x * 95, y: tip.y + forward.y * 95))
ctx.addLine(to: CGPoint(x: tip.x + outward.x * 95 - forward.x * 20, y: tip.y + outward.y * 95 - forward.y * 20))
ctx.addLine(to: CGPoint(x: tip.x - outward.x * 95 - forward.x * 20, y: tip.y - outward.y * 95 - forward.y * 20))
ctx.closePath()
ctx.fillPath()

// Play no centro.
ctx.move(to: CGPoint(x: 455, y: 410))
ctx.addLine(to: CGPoint(x: 455, y: 614))
ctx.addLine(to: CGPoint(x: 630, y: 512))
ctx.closePath()
ctx.fillPath()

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
