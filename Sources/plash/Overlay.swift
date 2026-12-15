import AppKit
import ImageIO
import PlashCore
import WebKit

/// Borderless windows can't take keyboard focus by default; an interactive website needs it.
final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// One full-screen window on one screen, at desktop level: above the wallpaper, below the desktop icons.
final class Overlay {
    private(set) var screen: NSScreen
    let window: OverlayWindow
    private let container: NSView
    private let imageLayer = CALayer()
    private var webView: WKWebView?
    private var config: Config
    private var imageURL: URL?
    private var loadToken = 0

    var isPortrait: Bool { screen.frame.height > screen.frame.width }

    init(screen: NSScreen, config: Config) {
        self.screen = screen
        self.config = config
        window = OverlayWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.setFrame(screen.frame, display: false)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.animationBehavior = .none

        container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        container.wantsLayer = true
        container.autoresizingMask = [.width, .height]
        imageLayer.frame = container.bounds
        imageLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        imageLayer.contentsScale = screen.backingScaleFactor
        container.layer?.addSublayer(imageLayer)
        window.contentView = container

        update(config)
        window.orderFrontRegardless()
    }

    func update(_ c: Config) {
        config = c
        let interactive = c.kind == .website && c.interactive
        // Interactive sits just above the icons, so the icons' own full-screen window doesn't eat the clicks.
        let level = interactive ? CGWindowLevelForKey(.desktopIconWindow) + 1 : CGWindowLevelForKey(.desktopWindow)
        window.level = NSWindow.Level(rawValue: Int(level))
        window.ignoresMouseEvents = !interactive
        if let (r, g, b) = parseHexColour(c.background) {
            imageLayer.backgroundColor = CGColor(red: r, green: g, blue: b, alpha: 1)
        }
        imageLayer.contentsGravity = switch c.fit {
        case .fill: .resizeAspectFill
        case .fit: .resizeAspect
        case .stretch: .resize
        case .center: .center
        }
        imageLayer.masksToBounds = true
        window.orderFrontRegardless()
    }

    func move(to s: NSScreen) {
        let resized = s.frame.size != screen.frame.size || s.backingScaleFactor != screen.backingScaleFactor
        screen = s
        window.setFrame(s.frame, display: true)
        imageLayer.contentsScale = s.backingScaleFactor
        if resized, let u = imageURL { showImage(u, fade: 0) } // redraw at the new size
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }

    func showWebsite(_ location: String) {
        imageURL = nil
        loadToken += 1
        imageLayer.contents = nil
        imageLayer.isHidden = true
        guard let url = URL(string: location) else { return }
        let wv = webView ?? makeWebView()
        if url.isFileURL {
            wv.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            wv.load(URLRequest(url: url))
        }
    }

    private func makeWebView() -> WKWebView {
        let wv = WKWebView(frame: container.bounds, configuration: WKWebViewConfiguration())
        wv.autoresizingMask = [.width, .height]
        wv.setValue(false, forKey: "drawsBackground") // transparent pages show the wallpaper through
        container.addSubview(wv)
        webView = wv
        return wv
    }

    func reloadWebsite() { webView?.reload() }

    func showImage(_ url: URL, fade: Double) {
        webView?.removeFromSuperview()
        webView = nil
        imageLayer.isHidden = false
        imageURL = url
        loadToken += 1
        let token = loadToken
        let pixels = CGSize(width: screen.frame.width * screen.backingScaleFactor,
                            height: screen.frame.height * screen.backingScaleFactor)
        let fit = config.fit
        DispatchQueue.global(qos: .userInitiated).async {
            let img = loadImage(url, for: pixels, fit: fit)
            DispatchQueue.main.async { [weak self] in
                guard let self, token == self.loadToken else { return } // a newer image was asked for
                guard let img else {
                    FileHandle.standardError.write("plash: can't read image \(url.path)\n".data(using: .utf8)!)
                    return
                }
                if fade > 0, self.imageLayer.contents != nil {
                    let t = CATransition()
                    t.type = .fade
                    t.duration = fade
                    self.imageLayer.add(t, forKey: "fade")
                }
                CATransaction.begin()
                CATransaction.setDisableActions(fade <= 0)
                self.imageLayer.contents = img
                CATransaction.commit()
            }
        }
    }
}

/// Decodes an image upright (EXIF applied), scaled down to no more than the screen needs.
func loadImage(_ url: URL, for screen: CGSize, fit: Config.Fit) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let size = displaySize(of: url) else { return nil }
    let sx = screen.width / size.width, sy = screen.height / size.height
    let scale = switch fit {
    case .fill, .stretch: max(sx, sy)
    case .fit: min(sx, sy)
    case .center: 1.0
    }
    let longest = max(size.width, size.height) * min(scale, 1) // never upscale here; the layer does that
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: Int(longest.rounded(.up)),
        kCGImageSourceShouldCacheImmediately: true,
    ]
    return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
}
