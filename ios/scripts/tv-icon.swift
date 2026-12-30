// Draws the Apple TV app's icon and Top Shelf pictures from the layers of the iPhone's
// (satvis/AppIcon.icon), which Icon Composer does not do for tvOS. Run from ios/ again
// when the logo changes:
//
//   swift scripts/tv-icon.swift
import AppKit

let layers = URL(filePath: "satvis/AppIcon.icon/Assets")
let brand = URL(filePath: "satvisTV/Assets.xcassets/App Icon & Top Shelf Image.brandassets")
/// AppIcon.icon's fill, the logo's background.
let background = NSColor(srgbRed: 0x0B / 255, green: 0x22 / 255, blue: 0x2D / 255, alpha: 1)

func art(_ name: String) -> NSImage {
    guard let image = NSImage(contentsOf: layers.appending(path: "\(name).svg")) else {
        fatalError("No \(name).svg")
    }
    return image
}

/// A PNG `size` pixels large, drawn by `draw`; opaque where the App Store asks for it.
func png(_ size: CGSize, opaque: Bool, _ draw: (CGRect) -> Void) -> Data {
    let context = CGContext(
        data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    context.interpolationQuality = .high
    draw(CGRect(origin: .zero, size: size))
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

/// The logo's square on the middle of the bottom edge, `share` of the picture's height.
func square(in frame: CGRect, share: CGFloat) -> CGRect {
    let side = frame.height * share
    return CGRect(x: frame.midX - side / 2, y: frame.minY, width: side, height: side)
}

/// The sky's clouds and stars, repeated each side of the logo's own to the edges of a wide
/// picture, every other one mirrored: the clouds run off the logo's sides, and meet there.
func sky(_ frame: CGRect, share: CGFloat) {
    background.setFill()
    frame.fill()
    let middle = square(in: frame, share: share)
    let sky = art("sky")
    for step in stride(from: -ceil(frame.width / middle.width / 2), through: ceil(frame.width / middle.width / 2), by: 1) {
        // Overlapping by a sliver, or the smoothed edges leave a line where the clouds meet.
        let tile = middle.offsetBy(dx: step * middle.width * 0.99, dy: 0)
        let context = NSGraphicsContext.current!.cgContext
        context.saveGState()
        if !step.truncatingRemainder(dividingBy: 2).isZero {
            context.translateBy(x: 2 * tile.midX, y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        sky.draw(in: tile)
        context.restoreGState()
    }
}

/// The hills along the bottom, drawn out to the picture's width.
func hills(_ frame: CGRect, share: CGFloat) {
    let middle = square(in: frame, share: share)
    art("hills").draw(in: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: middle.height))
}

func shuttle(_ frame: CGRect, share: CGFloat) {
    art("exhaust").draw(in: square(in: frame, share: share))
    art("shuttle").draw(in: square(in: frame, share: share))
}

func write(_ data: Data, _ path: String) throws {
    let file = brand.appending(path: path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: file)
}

func contents(_ path: String, _ body: [String: Any]) throws {
    var body = body
    body["info"] = ["author": "xcode", "version": 1]
    try write(JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) + Data("\n".utf8), path.isEmpty ? "Contents.json" : "\(path)/Contents.json")
}

/// The picture at each scale, and its imageset's index.
func imageset(_ path: String, _ size: CGSize, scales: [Int], opaque: Bool, _ draw: (CGRect) -> Void) throws {
    for scale in scales {
        try write(png(CGSize(width: size.width * CGFloat(scale), height: size.height * CGFloat(scale)), opaque: opaque, draw), "\(path)/\(scale)x.png")
    }
    try contents(path, ["images": scales.map { ["filename": "\($0)x.png", "idiom": "tv", "scale": "\($0)x"] }])
}

try? FileManager.default.removeItem(at: brand)
// The shuttle is drawn a little under full height: the focus grows the icon and crops it.
let share: CGFloat = 0.94
let stack: [(name: String, opaque: Bool, draw: (CGRect) -> Void)] = [
    ("Front", false, { shuttle($0, share: share) }),
    ("Middle", false, { hills($0, share: share) }),
    ("Back", true, { sky($0, share: share) }),
]
for (icon, size, scales) in [("App Icon", CGSize(width: 400, height: 240), [1, 2]), ("App Icon - App Store", CGSize(width: 1280, height: 768), [1])] {
    for layer in stack {
        let path = "\(icon).imagestack/\(layer.name).imagestacklayer"
        try imageset("\(path)/Content.imageset", size, scales: scales, opaque: layer.opaque, layer.draw)
        try contents(path, [:])
    }
    try contents("\(icon).imagestack", ["layers": stack.map { ["filename": "\($0.name).imagestacklayer"] }])
}
for (name, size) in [("Top Shelf Image", CGSize(width: 1920, height: 720)), ("Top Shelf Image Wide", CGSize(width: 2320, height: 720))] {
    try imageset("\(name).imageset", size, scales: [1, 2], opaque: true) { frame in
        sky(frame, share: 1)
        hills(frame, share: 1)
        shuttle(frame, share: 1)
    }
}
try contents(
    "",
    [
        "assets": [
            ["filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"],
            ["filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"],
            ["filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"],
            ["filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"],
        ]
    ])
