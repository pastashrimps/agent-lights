import Foundation

/// Pass through the original RGB pixels. Discard EXIF, comments, color profiles
/// and any other metadata the host might have attached.
func releasePNG(_ png: Data) throws -> Data {
    var result = png.prefix(8)
    let keep = ["IHDR", "sRGB", "IDAT", "IEND"]
    var offset = 8
    while offset + 12 <= png.count {
        let size = png[offset..<(offset + 4)].reduce(0) { ($0 << 8) + Int($1) }
        let end = offset + size + 12
        guard end <= png.count else { break }
        let type = String(decoding: png[(offset + 4)..<(offset + 8)], as: UTF8.self)
        if keep.contains(type) { result.append(png[offset..<end]) }
        if type == "IEND" { return result }
        offset = end
    }
    throw CocoaError(.fileReadCorruptFile)
}
