import CoreGraphics
import Foundation
import ImageIO

enum HeaderAssetError: Error {
    case invalidImage(URL)
    case missingContext
    case cannotWrite(URL)
}

let designDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let repositoryDirectory = designDirectory.deletingLastPathComponent().deletingLastPathComponent()
let resourceDirectory = repositoryDirectory.appendingPathComponent("Sources/ClashBar/Resources/Assets.xcassets")

func writeHeader(source: URL, output: URL, color: CGColor) throws {
    guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(input, 0, nil)
    else { throw HeaderAssetError.invalidImage(source) }

    guard let context = CGContext(
        data: nil, width: image.width, height: image.height,
        bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw HeaderAssetError.missingContext }

    let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    context.draw(image, in: bounds)
    context.setBlendMode(.sourceIn)
    context.setFillColor(color)
    context.fill(bounds)

    guard let result = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(output as CFURL, "public.png" as CFString, 1, nil)
    else { throw HeaderAssetError.cannotWrite(output) }
    CGImageDestinationAddImage(destination, result, nil)
    guard CGImageDestinationFinalize(destination) else { throw HeaderAssetError.cannotWrite(output) }
}

let emerald = CGColor(srgbRed: 22 / 255, green: 149 / 255, blue: 104 / 255, alpha: 1)
let amber = CGColor(srgbRed: 1, green: 176 / 255, blue: 32 / 255, alpha: 1)
for (name, suffix, color) in [("Run", "", emerald), ("Tun", "Tun", emerald), ("Warning", "Warning", amber)] {
    let state = name.lowercased()
    let fileName = suffix.isEmpty ? "logo-header.png" : "logo-header-\(state).png"
    try writeHeader(
        source: resourceDirectory.appendingPathComponent("Brand\(name).imageset/icon-\(state).png"),
        output: resourceDirectory.appendingPathComponent("BrandHeader\(suffix).imageset/\(fileName)"),
        color: color)
}

let sleepSource = resourceDirectory.appendingPathComponent("BrandSleep.imageset/icon-sleep.png")
let sleepOutput = resourceDirectory.appendingPathComponent("BrandHeaderSleep.imageset/logo-header-sleep.png")
try Data(contentsOf: sleepSource).write(to: sleepOutput, options: .atomic)
