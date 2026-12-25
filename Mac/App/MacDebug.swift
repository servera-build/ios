#if DEBUG
import AppKit
import os
import SwiftUI
import UserNotifications

/// Launch arguments a development build takes, for screenshots and checks without a pointer:
///
/// - `-macSignIn "https://host|email|password"` signs in and pairs at launch.
/// - `-at`, `-show`: see DebugStart.
/// - `-macQuiet YES` keeps the app out of the Dock and its windows behind everything, awake and drawn
///   as if in front, for pictures while someone works on this Mac.
/// - `-macMenu YES` shows the menu bar's menu in place of the pages.
/// - `-openLink servera://open?…` opens a place, as a notification would.
/// - `-macAppearance dark|light` sets the app's appearance.
/// - `-macSize 900x600` sets the main window's size.
/// - `-macStore <name>` keeps a list of installations of its own; `-macIgnoreMouse YES` lets the
///   real pointer pass, so captures show no hover.
/// - `-macDropFixture static|node|mono|compose|images|prisma|php|git|photos` drops a folder written in the app's container
///   on the projects page, as if from Finder (MacFolderDrop); `-macDropSimulate YES` makes the
///   pointer drag a folder while it is over the page, to look at the liquid without Finder, and
///   `-macDropPath "1000,300;720,830"` drags one along points and lets go, with nobody's pointer
///   (`-macDropWhat node` for another of the folders).
/// - `-macSetup "step,percent"` holds the entrance in one state (MacFirstRun): `welcome`, `signin`, `signin-here`,
///   `code`, `recovery`, `locked`, `account`, `allow`, `starting`, `off`, `removing`, `download,42`, `start,12`,
///   `install,37` (seconds), `owner`, `stopped`, `stopped-install`, `ready`; and over an installation `drop`,
///   `dragging`, `over`, `building`, `live`, `failed`. `moving` after it lets the field breathe, `reduced`
///   shows it as with Reduce Motion (alone: with nothing held); `play` walks through all of it. `-macSetupDrop static|node` lets a
///   folder named `try-entrance` go onto `drop`: a real deploy.
/// - `-macUpdate offer|checking|newest|old|download,42|install|waits|failed|notice` shows the update window, or the
///   note about an update, in one state. `-macUpdates YES` lets a debug build look for updates, `-macCheckUpdates
///   now|background` at launch, `-macFeed <url>` in another appcast, `-macTellAgain YES` says it at every launch.
/// - `-macClosed YES` shows the page of a Mac that is off or on its way.
/// - `-macLeftover "why"`: Remove finds that something would stay at Cloudflare.
/// - `-macSecond lastWay|unread`: this Mac is a server of the installation, and its Remove asks the second question. Nothing is removed.
/// - `-macDeliveredNotifications YES` logs the notifications Notification Center holds for the app
///   (title and text, public), to check what the notification extension made of them.
@MainActor
enum MacDebug {
    static var quiet: Bool { UserDefaults.standard.bool(forKey: "macQuiet") }

    /// `-macInstall "installer URL|images URL|version|names service URL"`: what Use This Mac installs, in
    /// place of the newest release (docs/mac.md).
    static var install: HostInstall.Dev? {
        let parts = (UserDefaults.standard.string(forKey: "macInstall") ?? "").split(separator: "|").map(String.init)
        return parts.count == 4 ? .init(installer: parts[0], images: parts[1], version: parts[2], names: parts[3]) : nil
    }

    static func launched(model: AppModel) {
        if quiet { MacQuiet.start() }
        if UserDefaults.standard.string(forKey: "macSecond") != nil { Task { await HostClient.shared.refresh() } }
        if let appearance = UserDefaults.standard.string(forKey: "macAppearance") {
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        if let text = UserDefaults.standard.string(forKey: "macSignIn") {
            let parts = text.split(separator: "|", maxSplits: 2).map(String.init)
            if parts.count == 3, let server = MacSignIn.server(from: parts[0]) {
                Task {
                    do {
                        if case .paired(let link) = try await MacSignIn.start(server: server, email: parts[1], password: parts[2]) {
                            try await model.pair(link)
                        }
                    } catch {
                        NSLog("macSignIn failed: \(error.localizedDescription)")
                    }
                }
            }
        }
        if let text = UserDefaults.standard.string(forKey: "openLink"), let url = URL(string: text) {
            Task {
                try? await Task.sleep(for: .seconds(1))
                MacLinks.shared.handle(url, model: model)
            }
        }
        if UserDefaults.standard.bool(forKey: "macDeliveredNotifications") {
            Task {
                let delivered = await UNUserNotificationCenter.current().deliveredNotifications()
                let log = Logger(subsystem: "build.servera.mac", category: "debug")
                log.notice("delivered notifications: \(delivered.count, privacy: .public)")
                for n in delivered {
                    let c = n.request.content
                    log.notice("delivered \(n.date, privacy: .public): \(c.title, privacy: .public) | \(c.body, privacy: .public) | link=\(c.userInfo["link"] as? String ?? "-", privacy: .public)")
                }
            }
        }
        if let script = UserDefaults.standard.string(forKey: "macDrive") {
            Task { await MacDriver.run(script) }
        }
        // Captures without the real pointer's hover: the windows let it pass (the driver's events
        // still reach them through the app).
        if UserDefaults.standard.bool(forKey: "macIgnoreMouse") {
            Task {
                for _ in 0..<20 {
                    try? await Task.sleep(for: .seconds(0.5))
                    for window in NSApp.windows where window.isVisible { window.ignoresMouseEvents = true }
                }
            }
        }
        if let size = UserDefaults.standard.string(forKey: "macSize") {
            let parts = size.split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 {
                Task {
                    try? await Task.sleep(for: .seconds(0.6))
                    for window in NSApp.windows where window.isVisible && window.frame.width > 400 && window.sheetParent == nil && !window.isSheet {
                        window.setFrame(NSRect(x: 80, y: 80, width: parts[0], height: parts[1]), display: true)
                    }
                }
            }
        }
    }
}

/// The app at work for pictures only: no Dock icon, no window in front of anyone's own, and still
/// drawn as the window in use.
@MainActor
enum MacQuiet {
    static func start() {
        NSApp.setActivationPolicy(.accessory)
        ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "pictures")
        swap(NSWindow.self, #selector(getter: NSWindow.isKeyWindow), #selector(getter: NSWindow.quietIsKey))
        swap(NSWindow.self, #selector(getter: NSWindow.isMainWindow), #selector(getter: NSWindow.quietIsMain))
        swap(NSWindow.self, #selector(NSWindow.makeKeyAndOrderFront(_:)), #selector(NSWindow.quietFront(_:)))
        swap(NSApplication.self, #selector(getter: NSApplication.isActive), #selector(getter: NSApplication.quietIsActive))
        swap(NSWindow.self, #selector(getter: NSWindow.mouseLocationOutsideOfEventStream), #selector(getter: NSWindow.quietPointer))
        if let one = class_getClassMethod(NSPasteboard.self, #selector(getter: NSPasteboard.general)), let other = class_getClassMethod(NSPasteboard.self, #selector(NSPasteboard.ownBoard)) {
            method_exchangeImplementations(one, other)
        }
        Task {
            while true {
                for window in NSApp.windows where window.isVisible && window.frame.width > 300 && window.sheetParent == nil && window.parent == nil {
                    window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
                    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private static func swap(_ type: AnyClass, _ a: Selector, _ b: Selector) {
        guard let one = class_getInstanceMethod(type, a), let other = class_getInstanceMethod(type, b) else { return }
        method_exchangeImplementations(one, other)
    }
}

private extension NSWindow {
    @objc dynamic var quietIsKey: Bool { frame.width > 300 && attachedSheet == nil }
    @objc dynamic var quietIsMain: Bool { frame.width > 300 }
    @objc func quietFront(_ sender: Any?) { orderBack(sender) }
    /// One that lets the real pointer pass does not see it either: SwiftUI asks where it is whenever a page is laid out,
    /// and would light up what lies under it.
    @objc dynamic var quietPointer: NSPoint { ignoresMouseEvents ? NSPoint(x: -10000, y: -10000) : quietPointer }
}

nonisolated(unsafe) private let ownPasteboard = NSPasteboard(name: .init("build.servera.debug.board"))
private extension NSPasteboard {
    @objc class func ownBoard() -> NSPasteboard { ownPasteboard }
}

private extension NSApplication {
    @objc dynamic var quietIsActive: Bool { true }
}

/// Drives the front window with synthetic events, as a person would, for checks without a pointer:
/// `-macDrive "wait:3;drag:400,300,600,420;scroll:500,400,0,-120;key:cmd+k;click:300,200;type:abc"`.
/// `menu:400,300,Rename…` opens the menu there and picks that item, `rightmenu:` the one of a right click.
/// Points are in the window's content, from its top left, in points. Events go through
/// `NSApp.sendEvent`, so they reach gestures, menus and event monitors as real ones do.
@MainActor
enum MacDriver {
    static func run(_ script: String) async {
        if !MacDebug.quiet { NSApp.activate(ignoringOtherApps: true) }
        for step in script.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
            guard let verb = parts.first else { continue }
            let args = parts.count > 1 ? parts[1] : ""
            let numbers = args.split(separator: ",").compactMap { Double($0) }
            switch verb {
            case "wait":
                try? await Task.sleep(for: .seconds(numbers.first ?? 1))
                if !MacDebug.quiet { window?.makeKeyAndOrderFront(nil) }
            case "click" where numbers.count >= 2: await click(CGPoint(x: numbers[0], y: numbers[1]))
            case "doubleclick" where numbers.count >= 2: for count in 1...2 { await click(CGPoint(x: numbers[0], y: numbers[1]), count) }
            case "menu" where numbers.count >= 2: await menu(at: CGPoint(x: numbers[0], y: numbers[1]), pick: args.split(separator: ",").dropFirst(2).joined(separator: ","))
            case "rightmenu" where numbers.count >= 2:
                contextMenu(at: CGPoint(x: numbers[0], y: numbers[1]), pick: args.split(separator: ",").dropFirst(2).joined(separator: ","))
            case "hidclick" where numbers.count >= 2:
                if let window {
                    let screen = window.convertPoint(toScreen: windowPoint(CGPoint(x: numbers[0], y: numbers[1]), in: window))
                    let p = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.height ?? 0) - screen.y)
                    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
                        try? await Task.sleep(for: .milliseconds(80))
                    }
                }
            case "move" where numbers.count >= 2:
                // The pointer itself goes there (hover follows the real cursor), then a move event.
                if let window {
                    let screen = window.convertPoint(toScreen: windowPoint(CGPoint(x: numbers[0], y: numbers[1]), in: window))
                    let mainHeight = NSScreen.screens.first?.frame.height ?? 0
                    let target = CGPoint(x: screen.x, y: mainHeight - screen.y)
                    NSLog("macDrive: move to \(target) window=\(window.frame) content=\(window.contentView?.frame ?? .zero) cursor=\(NSEvent.mouseLocation)")
                    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target, mouseButton: .left)?
                        .post(tap: .cghidEventTap)
                }
            case "drag" where numbers.count >= 4:
                await drag(from: CGPoint(x: numbers[0], y: numbers[1]), to: CGPoint(x: numbers[2], y: numbers[3]))
            case "scroll" where numbers.count >= 4:
                scroll(at: CGPoint(x: numbers[0], y: numbers[1]), dx: numbers[2], dy: numbers[3], command: numbers.count > 4 && numbers[4] == 1)
            case "board":
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(args.replacingOccurrences(of: "\\n", with: "\n"), forType: .string)
            // Into the field that is being typed in, from the board of a quiet app: never the person's.
            case "paste" where MacDebug.quiet:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(args.replacingOccurrences(of: "\\n", with: "\n"), forType: .string)
                if let editor = window.map({ $0.attachedSheet ?? $0 })?.firstResponder { editor.tryToPerform(#selector(NSText.paste(_:)), with: nil) }
            case "key": key(args)
            case "window": chosen = args.isEmpty ? nil : args
            case "hidscroll" where numbers.count >= 3:
                // A real scroll at a point: the pointer goes there, then the wheel turns.
                if let window {
                    let screen = window.convertPoint(toScreen: windowPoint(CGPoint(x: numbers[0], y: numbers[1]), in: window))
                    let target = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.height ?? 0) - screen.y)
                    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target, mouseButton: .left)?.post(tap: .cghidEventTap)
                    try? await Task.sleep(for: .milliseconds(100))
                    for _ in 0..<6 {
                        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(numbers[2] / 6), wheel2: 0, wheel3: 0)?
                            .post(tap: .cghidEventTap)
                        try? await Task.sleep(for: .milliseconds(30))
                    }
                }
            case "hidreturn":
                // A real Return, for windows outside the app (the sandbox's save panel).
                for down in [true, false] {
                    CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: down)?.post(tap: .cghidEventTap)
                }
            case "type": for character in args { key(String(character)) }
            default: NSLog("macDrive: unknown step \(step)")
            }
            NSLog("macDrive: \(step) active=\(NSApp.isActive) key=\(NSApp.keyWindow?.title ?? "-")")
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    /// `window:<title>`: the steps after it are for that one.
    private static var chosen: String?

    /// The main window: points are given in its content, whatever sheet is in front of it.
    private static var window: NSWindow? {
        if let chosen, let window = NSApp.windows.first(where: { $0.isVisible && $0.title == chosen }) { return window }
        // Not the system's own little panels, such as the one that offers a password.
        let key = [NSApp.keyWindow, NSApp.mainWindow].compactMap(\.self).first { $0.isVisible && $0.frame.height > 160 } ?? NSApp.windows.first { $0.isVisible && $0.frame.width > 400 }
        return sequence(first: key, next: { $0?.sheetParent }).compactMap { $0 }.last
    }

    /// A point from the content's top left to the window's own coordinates.
    private static func windowPoint(_ p: CGPoint, in window: NSWindow) -> NSPoint {
        let height = window.contentView?.frame.height ?? window.frame.height
        return NSPoint(x: p.x, y: height - p.y)
    }

    private static func mouse(_ type: NSEvent.EventType, _ p: CGPoint, in window: NSWindow, _ count: Int = 1) {
        // The app's window on top at that point takes it: a sheet over the main window, say.
        let screen = window.convertPoint(toScreen: windowPoint(p, in: window))
        let target = NSApp.orderedWindows.first { $0.isVisible && $0.frame.contains(screen) && !$0.ignoresMouseEvents }
            ?? NSApp.windows.first { $0.isSheet && $0.isVisible && $0.attachedSheet == nil && $0.frame.contains(screen) } ?? window
        guard let event = NSEvent.mouseEvent(with: type, location: target.convertPoint(fromScreen: screen), modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1)
        else { return }
        NSApp.sendEvent(event)
    }

    static func click(_ p: CGPoint, _ count: Int = 1) async {
        guard let window else { return }
        mouse(.leftMouseDown, p, in: window, count)
        try? await Task.sleep(for: .milliseconds(60))
        mouse(.leftMouseUp, p, in: window, count)
    }

    /// Opens the menu at a point and picks the item with that title. A menu runs a loop of its own, so its opening is waited for before the click.
    static func menu(at p: CGPoint, pick title: String) async {
        let opened = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            nonisolated(unsafe) let menu = note.object as? NSMenu
            RunLoop.main.perform(inModes: [.common, .eventTracking]) {
                MainActor.assumeIsolated {
                    guard let menu, let item = menu.items.first(where: { $0.title == title }) else { return NSLog("macDrive: no item \(title)") }
                    menu.cancelTracking()
                    menu.performActionForItem(at: menu.index(of: item))
                }
            }
        }
        await click(p)
        NotificationCenter.default.removeObserver(opened)
    }

    /// The menu of a right click there, asked for and used without being shown.
    static func contextMenu(at p: CGPoint, pick title: String) {
        guard let window, let content = window.contentView,
              let event = NSEvent.mouseEvent(with: .rightMouseDown, location: windowPoint(p, in: window), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        else { return }
        var view = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow), menu: NSMenu?
        while menu == nil, let now = view { menu = now.menu(for: event); view = now.superview }
        guard let menu else { return NSLog("macDrive: no menu") }
        menu.update()
        NSLog("macDrive: menu \(menu.items.map { $0.isEnabled ? $0.title : "(\($0.title))" })")
        guard let item = menu.items.first(where: { $0.title == title }) else { return }
        menu.performActionForItem(at: menu.index(of: item))
    }

    static func drag(from a: CGPoint, to b: CGPoint) async {
        guard let window else { return }
        mouse(.leftMouseDown, a, in: window)
        for i in 1...20 {
            try? await Task.sleep(for: .milliseconds(16))
            let t = CGFloat(i) / 20
            mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), in: window)
        }
        try? await Task.sleep(for: .milliseconds(60))
        mouse(.leftMouseUp, b, in: window)
    }

    static func scroll(at p: CGPoint, dx: Double, dy: Double, command: Bool) {
        guard let window,
              let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0)
        else { return }
        let local = windowPoint(p, in: window)
        let screen = window.convertPoint(toScreen: local)
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        cg.location = CGPoint(x: screen.x, y: mainHeight - screen.y)
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        if command { cg.flags = .maskCommand }
        guard let event = NSEvent(cgEvent: cg) else { return }
        NSApp.sendEvent(event)
    }

    /// "cmd+k", "escape", "return", "a"…
    static func key(_ text: String) {
        // Keys go where the person types: a sheet, when one is in front.
        guard let window = chosen == nil ? NSApp.keyWindow.flatMap({ $0.frame.height > 160 ? $0 : nil }) ?? window : window else { return }
        var flags: NSEvent.ModifierFlags = []
        var name = text
        let prefixes: [(String, NSEvent.ModifierFlags)] = [("cmd+", .command), ("shift+", .shift), ("opt+", .option), ("ctrl+", .control)]
        while let (prefix, flag) = prefixes.first(where: { name.hasPrefix($0.0) }) {
            flags.insert(flag)
            name.removeFirst(prefix.count)
        }
        let special: [String: (String, UInt16)] = ["escape": ("\u{1b}", 53), "esc": ("\u{1b}", 53), "return": ("\r", 36), "down": ("\u{F701}", 125),
                                                   "up": ("\u{F700}", 126), "tab": ("\t", 48), "delete": ("\u{7f}", 51),
                                                   "pageup": ("\u{F72C}", 116), "pagedown": ("\u{F72D}", 121),
                                                   "left": ("\u{F702}", 123), "right": ("\u{F703}", 124)]
        // US key codes: menus match a shortcut by its key.
        let codes: [Character: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
                                          "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
                                          "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
                                          "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45,
                                          "m": 46, ".": 47, " ": 49, "/": 44, ",": 43, "+": 24]
        let (characters, code) = name == "tab" && flags.contains(.shift) ? ("\u{19}", 48) : special[name] ?? (name, name.first.flatMap { codes[Character($0.lowercased())] } ?? 0)
        // A shortcut comes as the keyboard would send it: menus tell ⌘N and ⇧⌘N apart by the layout.
        if flags.contains(.command), let press = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) {
            press.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
            if let event = NSEvent(cgEvent: press) { return NSApp.postEvent(event, atStart: false) }
        }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: code)
            else { continue }
            // Through the queue, so that what listens for keys in the whole window hears it.
            NSApp.postEvent(event, atStart: false)
        }
    }
}
#endif
