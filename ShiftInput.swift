import AppKit
import Carbon
import ServiceManagement

func sourceID(_ source: TISInputSource) -> String {
    guard let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "" }
    return Unmanaged<CFString>.fromOpaque(property).takeUnretainedValue() as String
}

let english = "com.apple.keylayout.ABC"
let chinese = "com.apple.inputmethod.SCIM.ITABC"

func select(_ id: String) -> OSStatus {
    let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
    guard let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
          let source = sources.first else { return -1 }
    return TISSelectInputSource(source)
}

if CommandLine.arguments.contains("--abc") {
    print(select(english))
    exit(0)
}
if CommandLine.arguments.contains("--status") {
    print(sourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue()))
    print("Login item:", SMAppService.mainApp.status.rawValue)
    exit(0)
}

final class Controller: NSObject, NSApplicationDelegate {
    var pressedAt: UInt64?
    var seen = Set<pid_t>()
    var observers: [NSObjectProtocol] = []
    var tap: CFMachPort?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if [.notRegistered, .notFound].contains(SMAppService.mainApp.status) {
            do { try SMAppService.mainApp.register() }
            catch { NSLog("Login registration: %@", String(describing: error)) }
        }
        _ = select(english)
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                              object: nil, queue: .main) { [weak self] note in
            guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  !self.isVirtualMachine(app), self.seen.insert(app.processIdentifier).inserted else { return }
            self.pressedAt = nil
            _ = select(english)
        })
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                              object: nil, queue: .main) { [weak self] note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                self?.seen.remove(app.processIdentifier)
            }
        })
        if !CGPreflightListenEventAccess() { _ = CGRequestListenEventAccess() }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self, self.tap == nil, CGPreflightListenEventAccess() else { return }
            self.installTap()
            if self.tap != nil { timer.invalidate() }
        }
    }

    func isVirtualMachine(_ app: NSRunningApplication?) -> Bool {
        guard let id = app?.bundleIdentifier?.lowercased() else { return false }
        return id == "com.vmware.fusion" || id.hasPrefix("com.vmware.proxyapp.")
    }

    func installTap() {
        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .listenOnly, eventsOfInterest: mask,
                                           callback: { _, type, event, context in
            if let context {
                Unmanaged<Controller>.fromOpaque(context).takeUnretainedValue().handle(type, event)
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        NSLog("Left Shift listener active")
    }

    func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            pressedAt = nil
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard !isVirtualMachine(NSWorkspace.shared.frontmostApplication),
              type == .flagsChanged, event.getIntegerValueField(.keyboardEventKeycode) == 56,
              event.flags.intersection([.maskControl, .maskAlternate, .maskCommand]).isEmpty,
              event.flags.rawValue & 0x4 == 0 else {
            pressedAt = nil
            return
        }
        let leftShiftDown = event.flags.rawValue & 0x2 != 0
        if leftShiftDown {
            pressedAt = event.timestamp
        } else if let start = pressedAt {
            pressedAt = nil
            guard event.timestamp >= start, event.timestamp - start <= 250_000_000 else { return }
            let current = sourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
            _ = select(current == english ? chinese : english)
        }
    }
}

let app = NSApplication.shared
let controller = Controller()
app.delegate = controller
app.run()
