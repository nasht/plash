import CoreGraphics
import Foundation
import ImageIO
import PlashCore
import UniformTypeIdentifiers
import XCTest

final class PlashCoreTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try writeImage("land.jpg", 400, 200)
        try writeImage("port.png", 200, 400, type: .png)
        try writeImage("rot.jpg", 400, 200, orientation: 6) // stored landscape, displays portrait
        try "ignored".write(to: dir.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func writeImage(_ name: String, _ w: Int, _ h: Int, type: UTType = .jpeg, orientation: Int? = nil) throws {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let dest = CGImageDestinationCreateWithURL(dir.appendingPathComponent(name) as CFURL, type.identifier as CFString, 1, nil)!
        let props = orientation.map { [kCGImagePropertyOrientation: $0] as CFDictionary }
        CGImageDestinationAddImage(dest, ctx.makeImage()!, props)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    func testDisplaySizeAppliesOrientation() {
        XCTAssertEqual(displaySize(of: dir.appendingPathComponent("rot.jpg")), CGSize(width: 200, height: 400))
        XCTAssertEqual(displaySize(of: dir.appendingPathComponent("land.jpg")), CGSize(width: 400, height: 200))
        XCTAssertNil(displaySize(of: dir.appendingPathComponent("notes.txt")))
    }

    func testDeckMatchesOrientation() throws {
        let deck = Deck(folder: dir, shuffle: false)
        let picks = try (0..<4).map { _ in try deck.next(.portrait).lastPathComponent }
        XCTAssertEqual(Set(picks), ["port.png", "rot.jpg"])
        XCTAssertEqual(try deck.next(.landscape).lastPathComponent, "land.jpg")
        XCTAssertEqual(Deck(folder: dir, shuffle: false).scan().count, 3)
    }

    func testDeckEmptyFolderThrows() throws {
        let empty = dir.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertThrowsError(try Deck(folder: empty, shuffle: true).next(.any))
    }

    func testShowResolvesTargets() throws {
        var c = Config()
        try c.show(.folder, ".", cwd: dir.path)
        XCTAssertEqual(c.kind, .folder)
        XCTAssertEqual(c.location, dir.standardizedFileURL.path)
        try c.show(.image, "land.jpg", cwd: dir.path)
        XCTAssertEqual(c.location, dir.appendingPathComponent("land.jpg").standardizedFileURL.path)
        try c.show(.website, "example.com", cwd: dir.path)
        XCTAssertEqual(c.location, "https://example.com")
        try c.show(.website, "http://localhost:3000/x", cwd: dir.path)
        XCTAssertEqual(c.location, "http://localhost:3000/x")
        XCTAssertThrowsError(try c.show(.image, "missing.png", cwd: dir.path))
        XCTAssertThrowsError(try c.show(.folder, "land.jpg", cwd: dir.path))
    }

    func testSet() throws {
        var c = Config()
        try c.set("interactive", "on")
        XCTAssertTrue(c.interactive)
        try c.set("interactive", "toggle")
        XCTAssertFalse(c.interactive)
        try c.set("fit", "center")
        XCTAssertEqual(c.fit, .center)
        try c.set("interval", "60")
        XCTAssertEqual(c.interval, 60)
        try c.set("order", "name")
        XCTAssertFalse(c.shuffle)
        try c.set("background", "#111")
        for (k, v) in [("fit", "zoom"), ("interval", "-1"), ("interactive", "maybe"), ("background", "red"), ("nope", "1")] {
            XCTAssertThrowsError(try c.set(k, v), "\(k)=\(v)")
        }
    }

    func testStoreRoundTripAndPartialFile() throws {
        let store = Store(dir: dir.appendingPathComponent("cfg"))
        XCTAssertEqual(try store.load(), Config()) // no file yet: defaults
        var c = Config()
        c.interactive = true
        try store.save(c)
        XCTAssertEqual(try store.load(), c)
        try #"{"kind": "website", "location": "https://example.com"}"#.write(to: store.configURL, atomically: true, encoding: .utf8)
        let partial = try store.load()
        XCTAssertEqual(partial.kind, .website)
        XCTAssertEqual(partial.interval, 300)
        XCTAssertNil(store.runningPID())
    }

    func testHexColour() {
        XCTAssertEqual(parseHexColour("#ff8000")?.g ?? 0, 128.0 / 255, accuracy: 0.001)
        XCTAssertEqual(parseHexColour("#111")?.r ?? 0, 17.0 / 255, accuracy: 0.001)
        XCTAssertNil(parseHexColour("123456"))
    }
}
