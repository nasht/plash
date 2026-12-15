import Foundation
import ImageIO

public let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "tif", "tiff", "bmp"]

public enum Orientation { case any, portrait, landscape }

/// Pixel size of an image as displayed, with its EXIF orientation applied. Nil if unreadable.
public func displaySize(of url: URL) -> CGSize? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
    let o = p[kCGImagePropertyOrientation] as? Int ?? 1
    return o >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h) // 5-8 rotate by 90 or 270
}

/// Cycles through a folder. Each screen draws the next image matching its orientation.
public final class Deck {
    public let folder: URL
    let shuffle: Bool
    var queue: [URL] = []
    var orientations: [URL: Orientation?] = [:]

    public init(folder: URL, shuffle: Bool) {
        self.folder = folder
        self.shuffle = shuffle
    }

    public func scan() -> [URL] {
        let en = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var files: [URL] = []
        while let u = en?.nextObject() as? URL {
            if imageExtensions.contains(u.pathExtension.lowercased()),
               (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                files.append(u)
            }
        }
        files.sort { $0.path < $1.path }
        return shuffle ? files.shuffled() : files
    }

    func orientation(of u: URL) -> Orientation? {
        if let o = orientations[u] { return o }
        let o = displaySize(of: u).map { $0.height > $0.width ? Orientation.portrait : .landscape }
        orientations[u] = o // nil: unreadable, never matches, still usable as a last resort
        return o
    }

    public func next(_ want: Orientation) throws -> URL {
        for _ in 0..<2 { // current round, then one fresh round (picks up new files)
            if let i = queue.firstIndex(where: { want == .any || orientation(of: $0) == want }) {
                return queue.remove(at: i)
            }
            queue += scan()
        }
        guard !queue.isEmpty else { throw ConfigError("no images found in \(folder.path)") }
        return queue.removeFirst() // no image of that orientation: use anything
    }
}
