import AppKit
import SwiftUI

@main
struct IconTool {
    @MainActor
    static func main() throws {
        let tile = RoundedRectangle(cornerRadius: 46, style: .continuous)
        let art = ZStack {
            tile.fill(LinearGradient(colors: [.white, Color(rgb: 0xE3F9FF), Color(rgb: 0x97D8FD)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(tile.strokeBorder(.white.opacity(0.82), lineWidth: 1.5))
                .frame(width: 206, height: 206)
                .shadow(color: .black.opacity(0.19), radius: 3, y: 3)
            FolderArtwork().frame(width: 202, height: 170).offset(y: 2)
        }
        .frame(width: 256, height: 256)
        .environment(\.colorScheme, .light)
        var body = Data()
        func sizeBytes(_ size: Int) -> Data {
            withUnsafeBytes(of: UInt32(size).bigEndian) { Data($0) }
        }
        for (type, pixels) in [("icp4",16), ("icp5",32), ("icp6",64), ("ic07",128), ("ic08",256),
                               ("ic09",512), ("ic10",1024), ("ic11",32), ("ic12",64), ("ic13",256), ("ic14",512)] {
            let renderer = ImageRenderer(content: art)
            renderer.scale = CGFloat(pixels) / 256
            guard let image = renderer.cgImage,
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw CocoaError(.fileWriteUnknown) }
            body.append(Data(type.utf8))
            body.append(sizeBytes(png.count + 8))
            body.append(png)
        }
        let icon = Data("icns".utf8) + sizeBytes(body.count + 8) + body
        try icon.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
    }
}
