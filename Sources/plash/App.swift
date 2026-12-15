import AppKit
import PlashCore
import UniformTypeIdentifiers

func runApp(store: Store) -> Never {
    if let pid = store.runningPID(), pid != getpid() { fail("already running (pid \(pid))") }
    let app = NSApplication.shared
    let controller = AppController(store: store)
    app.delegate = controller
    app.setActivationPolicy(.accessory) // menu bar only: no Dock icon, not in Cmd-Tab
    app.run()
    exit(0)
}

/// The menu bar item, plus one overlay window per screen.
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store: Store
    var config = Config()
    var overlays: [CGDirectDisplayID: Overlay] = [:]
    var deck: Deck?
    var timer: Timer?
    var statusItem: NSStatusItem!
    var signalSources: [DispatchSourceSignal] = []

    init(store: Store) {
        self.store = store
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        try? FileManager.default.createDirectory(at: store.dir, withIntermediateDirectories: true)
        try? "\(getpid())\n".write(to: store.pidURL, atomically: true, encoding: .utf8)
        for sig in [SIGINT, SIGTERM] { // Ctrl+C and kill go through terminate, so the pid file is removed
            signal(sig, SIG_IGN)
            let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            s.setEventHandler { NSApp.terminate(nil) }
            s.resume()
            signalSources.append(s)
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(systemSymbolName: "photo.on.rectangle.angled", accessibilityDescription: "plash")
        icon?.isTemplate = true
        statusItem.button?.image = icon
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(received(_:)),
                                                            name: Message.name, object: nil, suspensionBehavior: .deliverImmediately)
        do { config = try store.load() } catch { log("\(error), using defaults") }
        syncScreens()
        showContent()
        log("running (pid \(getpid())), showing \(config.summary)")
    }

    func applicationWillTerminate(_ note: Notification) {
        if store.runningPID() == getpid() { try? FileManager.default.removeItem(at: store.pidURL) }
    }

    func log(_ s: String) {
        FileHandle.standardError.write("plash: \(s)\n".data(using: .utf8)!)
    }

    // MARK: screens

    @objc func screensChanged() {
        if syncScreens() { showContent() }
    }

    /// Matches overlays to the connected screens. Returns true if a screen was added or rotated,
    /// since those need new content picked for them.
    @discardableResult
    func syncScreens() -> Bool {
        var seen = Set<CGDirectDisplayID>()
        var redo = false
        for screen in NSScreen.screens {
            let id = screen.displayID
            seen.insert(id)
            if let o = overlays[id] {
                let wasPortrait = o.isPortrait
                o.move(to: screen) // resolution, arrangement or rotation changed
                redo = redo || o.isPortrait != wasPortrait
            } else {
                overlays[id] = Overlay(screen: screen, config: config)
                redo = true
            }
        }
        for (id, o) in overlays where !seen.contains(id) {
            o.close()
            overlays[id] = nil
        }
        return redo
    }

    // MARK: content

    func showContent() {
        timer?.invalidate()
        timer = nil
        deck = nil
        switch config.kind {
        case .website:
            overlays.values.forEach { $0.showWebsite(config.location) }
        case .image:
            overlays.values.forEach { $0.showImage(URL(fileURLWithPath: config.location), fade: config.fade) }
        case .folder:
            deck = Deck(folder: URL(fileURLWithPath: config.location), shuffle: config.shuffle)
            nextRound()
            startTimer()
        }
    }

    func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: max(1, config.interval), repeats: true) { [weak self] _ in
            self?.nextRound()
        }
    }

    func nextRound() {
        guard let deck else { return }
        // Sorted so the same screen draws first each round.
        for o in overlays.values.sorted(by: { $0.screen.frame.minX < $1.screen.frame.minX }) {
            let want: Orientation = !config.matchOrientation ? .any : o.isPortrait ? .portrait : .landscape
            do {
                o.showImage(try deck.next(want), fade: config.fade)
            } catch {
                log("\(error)")
                return
            }
        }
    }

    /// Applies a new config, redrawing only what changed.
    func apply(_ new: Config) {
        let old = config
        config = new
        overlays.values.forEach { $0.update(new) }
        if new.kind != old.kind || new.location != old.location || new.shuffle != old.shuffle
            || new.matchOrientation != old.matchOrientation {
            showContent()
        } else if new.kind == .folder && new.interval != old.interval {
            startTimer()
        } else if new.kind == .image && new.fit != old.fit {
            showContent() // reload at the right size for the new fit
        }
    }

    func change(_ f: (inout Config) throws -> Void) {
        var c = config
        do {
            try f(&c)
            try store.save(c)
            apply(c)
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = "plash"
            a.informativeText = "\(error)"
            a.runModal()
        }
    }

    @objc func received(_ n: Notification) {
        guard let s = n.object as? String, let m = Message(rawValue: s) else { return }
        switch m {
        case .config, .reload:
            do {
                let c = try store.load()
                if m == .config {
                    apply(c)
                } else {
                    config = c
                    overlays.values.forEach { $0.update(c) }
                    overlays.values.forEach { $0.reloadWebsite() }
                    if c.kind != .website { showContent() }
                }
            } catch {
                log("\(error)")
            }
        case .next:
            nextRound()
            if timer != nil { startTimer() }
        case .quit:
            NSApp.terminate(nil)
        }
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let name = config.kind == .website
            ? (URL(string: config.location)?.host ?? config.location)
            : (config.location as NSString).lastPathComponent
        menu.addItem(withTitle: "Showing \(config.kind.rawValue): \(name)", action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())

        item(menu, "Website…", #selector(chooseWebsite), on: config.kind == .website)
        item(menu, "Image…", #selector(chooseImage), on: config.kind == .image && config.location != Config.defaultImage)
        item(menu, "Folder…", #selector(chooseFolder), on: config.kind == .folder)
        item(menu, "macOS wallpaper", #selector(useDefault), on: config.kind == .image && config.location == Config.defaultImage)
        menu.addItem(.separator())

        let interactive = item(menu, "Interactive website", #selector(toggleInteractive), on: config.interactive)
        interactive.isEnabled = config.kind == .website
        interactive.toolTip = "Lets you click and type in the website. Covers the desktop icons while on."

        let fit = NSMenu()
        for f in Config.Fit.allCases {
            let i = item(fit, f.rawValue.capitalized, #selector(chooseFit(_:)), on: config.fit == f)
            i.representedObject = f.rawValue
        }
        let fitItem = menu.addItem(withTitle: "Fit", action: nil, keyEquivalent: "")
        fitItem.submenu = fit
        fitItem.isEnabled = config.kind != .website

        let every = NSMenu()
        for s in [60.0, 300, 900, 1800, 3600] {
            let i = item(every, formatSeconds(s), #selector(chooseInterval(_:)), on: config.interval == s)
            i.representedObject = s
        }
        let everyItem = menu.addItem(withTitle: "Change every", action: nil, keyEquivalent: "")
        everyItem.submenu = every
        everyItem.isEnabled = config.kind == .folder

        item(menu, "Next image", #selector(nextNow), on: false).isEnabled = config.kind == .folder
        item(menu, "Reload", #selector(reloadNow), on: false)
        menu.addItem(.separator())
        item(menu, "Open config file", #selector(openConfig), on: false)
        item(menu, "Quit plash", #selector(quit), on: false)
    }

    @discardableResult
    func item(_ menu: NSMenu, _ title: String, _ action: Selector, on: Bool) -> NSMenuItem {
        let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        i.target = self
        i.state = on ? .on : .off
        return i
    }

    @objc func chooseWebsite() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Show a website"
        a.informativeText = "Enter a URL, like https://example.com"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = config.kind == .website ? config.location : "https://"
        a.accessoryView = field
        a.addButton(withTitle: "Show")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        if a.runModal() == .alertFirstButtonReturn {
            change { try $0.show(.website, field.stringValue.trimmingCharacters(in: .whitespaces)) }
        }
    }

    func pick(folder: Bool) -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.canChooseFiles = !folder
        p.canChooseDirectories = folder
        p.allowedContentTypes = folder ? [] : [.image]
        p.prompt = "Show"
        if config.kind != .website {
            let loc = URL(fileURLWithPath: config.location)
            p.directoryURL = config.kind == .folder ? loc : loc.deletingLastPathComponent()
        }
        return p.runModal() == .OK ? p.url : nil
    }

    @objc func chooseImage() {
        if let u = pick(folder: false) { change { try $0.show(.image, u.path) } }
    }

    @objc func chooseFolder() {
        if let u = pick(folder: true) { change { try $0.show(.folder, u.path) } }
    }

    @objc func useDefault() { change { try $0.show(.image, Config.defaultImage) } }
    @objc func toggleInteractive() { change { $0.interactive.toggle() } }
    @objc func chooseFit(_ i: NSMenuItem) { change { try $0.set("fit", i.representedObject as! String) } }
    @objc func chooseInterval(_ i: NSMenuItem) { change { $0.interval = i.representedObject as! Double } }

    @objc func nextNow() {
        nextRound()
        startTimer()
    }

    @objc func reloadNow() {
        overlays.values.forEach { $0.reloadWebsite() }
        if config.kind != .website { showContent() }
    }

    @objc func openConfig() {
        if !FileManager.default.fileExists(atPath: store.configURL.path) { try? store.save(config) }
        NSWorkspace.shared.open(store.configURL)
    }

    @objc func quit() { NSApp.terminate(nil) }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }
}
