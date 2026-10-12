#!/usr/bin/env swift
import Cocoa

typealias CGSConnectionID = Int32

@_silgen_name("CGSMainConnectionID")
func CGSMainConnectionID() -> CGSConnectionID

@_silgen_name("CGSGetActiveSpace")
func CGSGetActiveSpace(_ cid: CGSConnectionID) -> UInt64

@_silgen_name("CGSCopyManagedDisplaySpaces")
func CGSCopyManagedDisplaySpaces(_ cid: CGSConnectionID) -> Unmanaged<CFArray>

let conn = CGSMainConnectionID()

let desktopNames: [Int: String] = [
    1: "personal",
    2: "---",
    3: "lmn",
]

struct SpaceInfo {
    let id: UInt64
    let index: Int?
    let display: String?
}

func currentSpaceInfo() -> SpaceInfo {
    let activeID = CGSGetActiveSpace(conn)
    let displays = (CGSCopyManagedDisplaySpaces(conn).takeRetainedValue() as NSArray) as? [[String: Any]] ?? []

    for display in displays {
        let displayID = display["Display Identifier"] as? String
        guard let spaces = display["Spaces"] as? [[String: Any]] else { continue }
        for (i, space) in spaces.enumerated() {
            if let sid = (space["id64"] as? NSNumber)?.uint64Value, sid == activeID {
                return SpaceInfo(id: activeID, index: i + 1, display: displayID)
            }
        }
    }
    return SpaceInfo(id: activeID, index: nil, display: nil)
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var lastID: UInt64 = 0
    var timer: DispatchSourceTimer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "…"

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        statusItem.menu = menu

        update()

        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.update() }
        t.resume()
        timer = t
    }

    func update() {
        let info = currentSpaceInfo()
        if info.id == lastID { return }
        lastID = info.id

        let label: String
        if let idx = info.index {
            label = desktopNames[idx] ?? "desktop \(idx)"
        } else {
            label = "desktop ?"
        }
        statusItem.button?.title = label
        print(label)
        fflush(stdout)
    }

    @objc func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
