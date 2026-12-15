import AppKit
import PlashCore

let usage = """
usage: plash <command>

Shows a website, an image or a folder slideshow on your desktop, under the desktop icons, on every screen.

  plash start                 start the menu bar app in the background
  plash run                   run it in this terminal (Ctrl+C to stop)
  plash quit                  stop the running app

  plash website <url|file>    show a website or a local .html file
  plash image <path>          show one image
  plash folder <path>         show a slideshow of the images in a folder
  plash set <key> <value>     change a setting (see below)
  plash next                  folder: show the next images now
  plash reload                reload the website or image
  plash status                show the current settings

settings:
  interactive on|off|toggle   website takes clicks and keys (covers the desktop icons while on)
  fit fill|fit|stretch|center how images fit the screen
  background #rrggbb          colour behind fit and center
  interval SECONDS            folder: time per image (default 300)
  fade SECONDS                crossfade length, 0 for none (default 1)
  order shuffle|name          folder: image order
  match-orientation on|off    folder: portrait images on portrait screens

Settings live in ~/Library/Application Support/plash/config.json. The menu bar icon changes the same file.

"""

let store = Store()

func fail(_ msg: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write("plash: \(msg)\n".data(using: .utf8)!)
    exit(code)
}

func send(_ m: Message) {
    DistributedNotificationCenter.default().postNotificationName(Message.name, object: m.rawValue, userInfo: nil, deliverImmediately: true)
}

func update(_ change: (inout Config) throws -> Void) {
    do {
        var c = try store.load()
        try change(&c)
        try store.save(c)
        print("plash: \(c.summary)")
        if store.runningPID() != nil {
            send(.config)
        } else {
            print("plash isn't running yet. Start it with: plash start")
        }
    } catch {
        fail("\(error)")
    }
}

func requireRunning() {
    if store.runningPID() == nil { fail("plash isn't running. Start it with: plash start") }
}

func start() {
    if let pid = store.runningPID() {
        print("plash is already running (pid \(pid))")
        return
    }
    let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/plash.log")
    FileManager.default.createFile(atPath: logs.path, contents: nil)
    let log = try? FileHandle(forWritingTo: logs)
    log?.seekToEndOfFile()
    let p = Process()
    p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    if !FileManager.default.isExecutableFile(atPath: p.executableURL!.path), let path = Bundle.main.executablePath {
        p.executableURL = URL(fileURLWithPath: path) // started through $PATH, so argv[0] is a bare name
    }
    p.arguments = ["run", "--detached"]
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = log ?? FileHandle.nullDevice
    p.standardError = log ?? FileHandle.nullDevice
    do { try p.run() } catch { fail("can't start: \(error)") }
    for _ in 0..<40 { // wait up to 2 s for the app to come up
        if let pid = store.runningPID() {
            print("plash: started (pid \(pid)), showing \((try? store.load())?.summary ?? "?")")
            return
        }
        if !p.isRunning { break }
        usleep(50_000)
    }
    fail("it didn't start. See \(logs.path)")
}

var args = Array(CommandLine.arguments.dropFirst())
let command = args.isEmpty ? "help" : args.removeFirst()

switch command {
case "run":
    if args.first == "--detached" { signal(SIGHUP, SIG_IGN) } // keep going after the terminal closes
    runApp(store: store)
case "start":
    start()
case "quit":
    requireRunning()
    send(.quit)
case "website", "image", "folder":
    guard args.count == 1 else { fail("usage: plash \(command) <\(command == "website" ? "url" : "path")>", code: 2) }
    update { try $0.show(Config.Kind(rawValue: command)!, args[0]) }
case "set":
    guard args.count == 2 else { fail("usage: plash set <key> <value>. Keys: \(Config.settableKeys.joined(separator: ", "))", code: 2) }
    update { try $0.set(args[0], args[1]) }
case "next", "reload":
    requireRunning()
    send(Message(rawValue: command)!)
case "status":
    do {
        let c = try store.load()
        let running = store.runningPID().map { "running (pid \($0))" } ?? "not running"
        print("plash: \(running), showing \(c.summary)")
        print("config: \(store.configURL.path)")
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(data: try enc.encode(c), encoding: .utf8)!)
    } catch {
        fail("\(error)")
    }
case "help", "-h", "--help":
    print(usage, terminator: "")
default:
    FileHandle.standardError.write(usage.data(using: .utf8)!)
    fail("unknown command \(command)", code: 2)
}
