// Run with swift Samples/generate_icon.swift from the prototype directory.
import AppKit

let root = URL(fileURLWithPath: "Artwork.xcassets", isDirectory: true)
let directory = root.appendingPathComponent("AppIcon.appiconset")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
let info = ["author":"xcode", "version":1] as [String:Any]
func save(_ object: [String:Any], at target: URL) throws {
    try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        .write(to: target.appendingPathComponent("Contents.json"))
}
try save(["info": info], at: root)
func render(_ size: Int, mac: Bool) throws -> String {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(size)/1024, y: CGFloat(size)/1024)
    if mac { ctx.translateBy(x: 96, y: 96);ctx.scaleBy(x: 0.8125, y: 0.8125) }
    let green = NSColor(srgbRed: 0.025, green: 0.30, blue: 0.26, alpha: 1)
    let cream = NSColor(srgbRed: 1, green: 0.977, blue: 0.89, alpha: 1)
    green.setFill()
    NSBezierPath(roundedRect: NSRect(x: 0,y: 0,width: 1024,height: 1024), xRadius: mac ? 227 : 0, yRadius: mac ? 227 : 0).fill()
    ctx.saveGState()
    ctx.translateBy(x: 510, y: 520)
    ctx.rotate(by: 0.15)
    NSColor(srgbRed: 0.4,green: 0.77,blue: 0.68,alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: -285,y: -255,width: 423,height: 566),xRadius: 36,yRadius: 36).fill()
    ctx.restoreGState()
    cream.setFill()
    NSBezierPath(roundedRect: NSRect(x: 337,y: 200,width: 469,height: 596),xRadius: 37,yRadius: 37).fill()
    green.setFill()
    for (i,w) in [292,194].enumerated() {
        NSBezierPath(roundedRect: NSRect(x: 424,y: 637-i*87,width: w,height: 39),xRadius: 19,yRadius: 19).fill()
    }
    NSColor(srgbRed: 1,green: 0.64,blue: 0.25,alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 520,y: 95,width: 345,height: 345)).fill()
    let path = NSBezierPath()
    path.lineWidth = 49;path.lineCapStyle = .round;path.lineJoinStyle = .round
    path.move(to: NSPoint(x: 611,y: 269))
    path.line(to: NSPoint(x: 669,y: 214))
    path.line(to: NSPoint(x: 777,y: 329))
    green.setStroke()
    path.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let name = "\(mac ? "mac" : "ios")-\(size).png"
    let target = directory.appendingPathComponent(name)
    if mac {
        try bitmap.representation(using: .png, properties: [:])!.write(to: target)
    } else {
        let flat = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        flat.draw(bitmap.cgImage!, in: CGRect(x:0, y:0, width:size, height:size))
        let destination = CGImageDestinationCreateWithURL(target as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, flat.makeImage()!, nil)
        _ = CGImageDestinationFinalize(destination)
    }
    return name
}
var images = [["filename":try render(1024, mac:false), "platform":"ios", "idiom":"universal", "size":"1024x1024"]]
for points in [16, 32, 128, 256, 512] {
    for scale in [1,2] {
        images.append(["filename":try render(points*scale, mac:true), "scale":"\(scale)x", "idiom":"mac", "size":"\(points)x\(points)"])
    }
}
try save(["images":images, "info":info], at:directory)
