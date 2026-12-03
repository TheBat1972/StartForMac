import AppKit

/// Место окна «Монтажа» вместе с монитором: на том же мониторе окно открывается там же (даже если мониторы переставили местами),
/// а если этого монитора сейчас нет — на основном мониторе, тем же размером (сколько влезет)
enum MWindowPlace {
    private static var tracked = Set<ObjectIdentifier>()

    private static func displayID(_ s: NSScreen) -> UInt32 {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    static func save(_ w: NSWindow, _ key: String) {
        guard w.isVisible, let s = w.screen ?? NSScreen.main else { return }
        let f = w.frame, sf = s.frame
        let d: [String: Any] = ["id": Int(displayID(s)), "name": s.localizedName,
                                "x": Double(f.minX - sf.minX), "y": Double(f.minY - sf.minY),
                                "w": Double(f.width), "h": Double(f.height)]
        UserDefaults.standard.set(d, forKey: "montageWinPlace." + key)
    }

    /// Подгоняет рамку под видимую часть экрана
    private static func fit(_ r: NSRect, in v: NSRect) -> NSRect {
        var f = r
        f.size.width = min(f.width, v.width)
        f.size.height = min(f.height, v.height)
        f.origin.x = min(max(f.minX, v.minX), v.maxX - f.width)
        f.origin.y = min(max(f.minY, v.minY), v.maxY - f.height)
        return f
    }

    private static func restore(_ w: NSWindow, _ key: String) -> Bool {
        guard let d = UserDefaults.standard.dictionary(forKey: "montageWinPlace." + key),
              let x = d["x"] as? Double, let y = d["y"] as? Double, let ww = d["w"] as? Double, let hh = d["h"] as? Double else { return false }
        let id = UInt32((d["id"] as? Int) ?? 0), name = d["name"] as? String ?? ""
        let size = w.styleMask.contains(.resizable) ? NSSize(width: ww, height: hh) : w.frame.size
        if let s = NSScreen.screens.first(where: { displayID($0) == id }) ?? NSScreen.screens.first(where: { $0.localizedName == name && !name.isEmpty }) {
            w.setFrame(fit(NSRect(origin: NSPoint(x: s.frame.minX + x, y: s.frame.minY + y), size: size), in: s.visibleFrame), display: false)
        } else {
            let v = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            var f = fit(NSRect(origin: v.origin, size: size), in: v)
            f.origin = NSPoint(x: v.midX - f.width / 2, y: v.midY - f.height / 2)
            w.setFrame(f, display: false)
        }
        return true
    }

    /// Ставит окно на запомненное место (или по старой записи AppKit legacy) и дальше запоминает каждое его перемещение и изменение размера.
    /// false — запомненного места нет: окно ставит вызывающий
    @discardableResult
    static func apply(_ w: NSWindow, _ key: String, legacy: String? = nil) -> Bool {
        var ok = restore(w, key)
        if !ok { ok = w.setFrameUsingName(legacy ?? key) }      // прежнее место, запомненное системой до этой версии
        let oid = ObjectIdentifier(w)
        if !tracked.contains(oid) {
            tracked.insert(oid)
            let nc = NotificationCenter.default
            for n in [NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification, NSWindow.willCloseNotification] {
                _ = nc.addObserver(forName: n, object: w, queue: .main) { [weak w] _ in
                    if let w = w { save(w, key) }
                }
            }
        }
        return ok
    }
}
