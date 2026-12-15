import Foundation

/// What plash shows and how. Shared by the menu bar app and the CLI through one JSON file.
public struct Config: Codable, Equatable {
    public enum Kind: String, Codable, CaseIterable { case website, image, folder }
    public enum Fit: String, Codable, CaseIterable { case fill, fit, stretch, center }

    public static let defaultImage = "/System/Library/Desktop Pictures/Sonoma.heic"

    public var kind: Kind = .image
    /// A URL for a website (http, https or file), otherwise an absolute path.
    public var location: String = Config.defaultImage
    /// Website only: take clicks and keys. The overlay then sits above the desktop icons.
    public var interactive = false
    public var fit: Fit = .fill
    public var background = "#000000"
    /// Folder only: seconds per image, crossfade seconds, order, and portrait-for-portrait matching.
    public var interval: Double = 300
    public var fade: Double = 1
    public var shuffle = true
    public var matchOrientation = true

    public init() {}

    // Missing keys fall back to defaults, so a hand-edited file with a few keys still loads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? d.kind
        location = try c.decodeIfPresent(String.self, forKey: .location) ?? d.location
        interactive = try c.decodeIfPresent(Bool.self, forKey: .interactive) ?? d.interactive
        fit = try c.decodeIfPresent(Fit.self, forKey: .fit) ?? d.fit
        background = try c.decodeIfPresent(String.self, forKey: .background) ?? d.background
        interval = try c.decodeIfPresent(Double.self, forKey: .interval) ?? d.interval
        fade = try c.decodeIfPresent(Double.self, forKey: .fade) ?? d.fade
        shuffle = try c.decodeIfPresent(Bool.self, forKey: .shuffle) ?? d.shuffle
        matchOrientation = try c.decodeIfPresent(Bool.self, forKey: .matchOrientation) ?? d.matchOrientation
    }

    public static let settableKeys = ["interactive", "fit", "background", "interval", "fade", "order", "match-orientation"]

    /// Applies `plash set <key> <value>`.
    public mutating func set(_ key: String, _ value: String) throws {
        func bool() throws -> Bool {
            switch value.lowercased() {
            case "on", "true", "yes", "1": return true
            case "off", "false", "no", "0": return false
            case "toggle": return key == "interactive" ? !interactive : !matchOrientation
            default: throw ConfigError("\(key) must be on, off or toggle")
            }
        }
        func seconds() throws -> Double {
            guard let v = Double(value), v >= 0, v.isFinite else { throw ConfigError("\(key) must be a number of seconds") }
            return v
        }
        switch key {
        case "interactive": interactive = try bool()
        case "match-orientation": matchOrientation = try bool()
        case "fit":
            guard let f = Fit(rawValue: value) else {
                throw ConfigError("fit must be one of \(Fit.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            fit = f
        case "background":
            guard parseHexColour(value) != nil else { throw ConfigError("background must look like #rrggbb") }
            background = value
        case "interval":
            interval = try seconds()
            if interval < 1 { throw ConfigError("interval must be at least 1 second") }
        case "fade": fade = try seconds()
        case "order":
            guard value == "shuffle" || value == "name" else { throw ConfigError("order must be shuffle or name") }
            shuffle = value == "shuffle"
        default:
            throw ConfigError("unknown setting \(key). Settings: \(Config.settableKeys.joined(separator: ", "))")
        }
    }

    /// Points the config at a website, image or folder. Paths are made absolute against `cwd`.
    public mutating func show(_ kind: Kind, _ target: String, cwd: String = FileManager.default.currentDirectoryPath) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        func absolute(_ p: String) -> String {
            let expanded = (p as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, relativeTo: URL(fileURLWithPath: cwd, isDirectory: true)).standardizedFileURL.path
        }
        switch kind {
        case .website:
            if let u = URL(string: target), let s = u.scheme?.lowercased(), ["http", "https", "file"].contains(s) {
                location = target
            } else if fm.fileExists(atPath: absolute(target)) {
                location = URL(fileURLWithPath: absolute(target)).absoluteString // a local .html file
            } else {
                location = "https://" + target // "example.com"
            }
        case .image:
            let p = absolute(target)
            guard fm.fileExists(atPath: p, isDirectory: &isDir), !isDir.boolValue else { throw ConfigError("no such image: \(target)") }
            location = p
        case .folder:
            let p = absolute(target)
            guard fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue else { throw ConfigError("not a folder: \(target)") }
            location = p
        }
        self.kind = kind
    }

    public var summary: String {
        switch kind {
        case .website: return "website \(location)\(interactive ? " (interactive)" : "")"
        case .image: return "image \(location)"
        case .folder: return "folder \(location), every \(formatSeconds(interval))"
        }
    }
}

public struct ConfigError: Error, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}

public func formatSeconds(_ s: Double) -> String {
    if s >= 3600, s.truncatingRemainder(dividingBy: 3600) == 0 { return "\(Int(s / 3600)) h" }
    if s >= 60, s.truncatingRemainder(dividingBy: 60) == 0 { return "\(Int(s / 60)) min" }
    return s == s.rounded() ? "\(Int(s)) s" : "\(s) s"
}

/// Parses #rgb or #rrggbb into 0...1 components.
public func parseHexColour(_ s: String) -> (r: Double, g: Double, b: Double)? {
    guard s.hasPrefix("#") else { return nil }
    var hex = String(s.dropFirst())
    if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
    guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
    return (Double(v >> 16 & 0xFF) / 255, Double(v >> 8 & 0xFF) / 255, Double(v & 0xFF) / 255)
}

/// Where the config and the running app's pid live: ~/Library/Application Support/plash.
public struct Store {
    public let dir: URL
    public var configURL: URL { dir.appendingPathComponent("config.json") }
    public var pidURL: URL { dir.appendingPathComponent("plash.pid") }

    public init(dir: URL? = nil) {
        self.dir = dir ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("plash")
    }

    public func load() throws -> Config {
        guard let data = try? Data(contentsOf: configURL) else { return Config() }
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch {
            throw ConfigError("can't read \(configURL.path): \(error.localizedDescription)")
        }
    }

    public func save(_ c: Config) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(c).write(to: configURL, options: .atomic)
    }

    /// The pid of a running plash app, if there is one.
    public func runningPID() -> pid_t? {
        guard let s = try? String(contentsOf: pidURL, encoding: .utf8),
              let pid = pid_t(s.trimmingCharacters(in: .whitespacesAndNewlines)),
              kill(pid, 0) == 0 else { return nil }
        return pid
    }
}

/// The CLI tells the running app what to do through distributed notifications carrying one of these.
public enum Message: String {
    /// config: the file changed, apply it. reload: reload the page or image even if nothing changed.
    case config, reload, next, quit
    public static let name = Notification.Name("dev.plash.message")
}
