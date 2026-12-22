import Foundation

// MARK: - iPhone и iPad по кабелю для «Файл менеджера»
//
// Связь — через системный MobileDevice.framework (тот же, что у Finder). Он закрытый, функции берутся через dlopen.
// Доступно то же, что в Finder на вкладке «Файлы»: папки программ с общим доступом к файлам, и ещё фото и видео (DCIM, только чтение).
// Панель показывает устройство как «сервер» (RemoteProto.ios): копирование, замена, удаление и переименование — общие с FTP и SFTP.
//
// Пути: "/" — список программ и «Фото и видео»; "/<программа>/…" — папка Documents этой программы.

struct IOSError: LocalizedError {
    let text: String
    init(_ t: String) { text = t }
    var errorDescription: String? { text }
}

/// Функции MobileDevice.framework
private enum MD {
    typealias Ref = UnsafeMutableRawPointer
    typealias Out = UnsafeMutablePointer<UnsafeMutableRawPointer?>
    typealias StrOut = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
    typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void

    static let handle: UnsafeMutableRawPointer? =
        dlopen("/Library/Apple/System/Library/PrivateFrameworks/MobileDevice.framework/MobileDevice", RTLD_NOW)
        ?? dlopen("/System/Library/PrivateFrameworks/MobileDevice.framework/MobileDevice", RTLD_NOW)

    static func sym<T>(_ name: String, _ type: T.Type) -> T? {
        guard let h = handle, let p = dlsym(h, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    static let subscribe = sym("AMDeviceNotificationSubscribe", (@convention(c) (Callback, UInt32, UInt32, UnsafeMutableRawPointer?, Out) -> Int32).self)
    static let retain = sym("AMDeviceRetain", (@convention(c) (Ref) -> Void).self)
    static let release = sym("AMDeviceRelease", (@convention(c) (Ref) -> Void).self)
    static let interfaceType = sym("AMDeviceGetInterfaceType", (@convention(c) (Ref) -> Int32).self)
    static let identifier = sym("AMDeviceCopyDeviceIdentifier", (@convention(c) (Ref) -> UnsafeMutableRawPointer?).self)
    static let connect = sym("AMDeviceConnect", (@convention(c) (Ref) -> Int32).self)
    static let disconnect = sym("AMDeviceDisconnect", (@convention(c) (Ref) -> Int32).self)
    static let isPaired = sym("AMDeviceIsPaired", (@convention(c) (Ref) -> Int32).self)
    static let pair = sym("AMDevicePair", (@convention(c) (Ref) -> Int32).self)
    static let validate = sym("AMDeviceValidatePairing", (@convention(c) (Ref) -> Int32).self)
    static let startSession = sym("AMDeviceStartSession", (@convention(c) (Ref) -> Int32).self)
    static let stopSession = sym("AMDeviceStopSession", (@convention(c) (Ref) -> Int32).self)
    static let copyValue = sym("AMDeviceCopyValue", (@convention(c) (Ref, CFString?, CFString) -> UnsafeMutableRawPointer?).self)
    static let lookupApps = sym("AMDeviceLookupApplications", (@convention(c) (Ref, CFDictionary, Out) -> Int32).self)
    static let houseArrest = sym("AMDeviceCreateHouseArrestService", (@convention(c) (Ref, CFString, CFDictionary?, Out) -> Int32).self)

    static let startService = sym("AMDeviceSecureStartService", (@convention(c) (Ref, CFString, CFDictionary?, Out) -> Int32).self)
    static let serviceSocket = sym("AMDServiceConnectionGetSocket", (@convention(c) (Ref) -> Int32).self)
    static let serviceSSL = sym("AMDServiceConnectionGetSecureIOContext", (@convention(c) (Ref) -> UnsafeMutableRawPointer?).self)
    static let afcCreate = sym("AFCConnectionCreate", (@convention(c) (CFAllocator?, Int32, Int32, Int32, UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?).self)
    static let afcSetSSL = sym("AFCConnectionSetSecureContext", (@convention(c) (Ref, UnsafeMutableRawPointer) -> Int32).self)
    static let afcClose = sym("AFCConnectionClose", (@convention(c) (Ref) -> Int32).self)

    static let dirOpen = sym("AFCDirectoryOpen", (@convention(c) (Ref, UnsafePointer<CChar>, Out) -> Int32).self)
    static let dirRead = sym("AFCDirectoryRead", (@convention(c) (Ref, Ref, StrOut) -> Int32).self)
    static let dirClose = sym("AFCDirectoryClose", (@convention(c) (Ref, Ref) -> Int32).self)
    static let infoOpen = sym("AFCFileInfoOpen", (@convention(c) (Ref, UnsafePointer<CChar>, Out) -> Int32).self)
    static let kvRead = sym("AFCKeyValueRead", (@convention(c) (Ref, StrOut, StrOut) -> Int32).self)
    static let kvClose = sym("AFCKeyValueClose", (@convention(c) (Ref) -> Int32).self)
    static let fileOpen = sym("AFCFileRefOpen", (@convention(c) (Ref, UnsafePointer<CChar>, UInt64, UnsafeMutablePointer<UInt64>) -> Int32).self)
    static let fileRead = sym("AFCFileRefRead", (@convention(c) (Ref, UInt64, UnsafeMutableRawPointer, UnsafeMutablePointer<Int>) -> Int32).self)
    static let fileWrite = sym("AFCFileRefWrite", (@convention(c) (Ref, UInt64, UnsafeRawPointer, Int) -> Int32).self)
    static let fileClose = sym("AFCFileRefClose", (@convention(c) (Ref, UInt64) -> Int32).self)
    static let makeDir = sym("AFCDirectoryCreate", (@convention(c) (Ref, UnsafePointer<CChar>) -> Int32).self)
    static let remove = sym("AFCRemovePath", (@convention(c) (Ref, UnsafePointer<CChar>) -> Int32).self)
    static let rename = sym("AFCRenamePath", (@convention(c) (Ref, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Int32).self)
}

private final class IOSDevice {
    let ref: MD.Ref
    let udid: String
    var name = ""
    var session = false
    var apps: [String: String] = [:]          // имя папки в панели → идентификатор программы
    var afc: [String: MD.Ref] = [:]           // идентификатор программы ("" — фото) → соединение
    init(ref: MD.Ref, udid: String) { self.ref = ref; self.udid = udid }
}

private func iosDeviceEvent(_ info: UnsafeMutableRawPointer?, _ arg: UnsafeMutableRawPointer?) {
    guard let info = info, let dev = info.load(as: UnsafeMutableRawPointer?.self) else { return }
    let msg = info.load(fromByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
    IOSDevices.shared.event(dev, msg)
}

final class IOSDevices {
    static let shared = IOSDevices()

    private var devices: [IOSDevice] = []
    private let listLock = NSLock()              // список устройств
    private let io = NSRecursiveLock()           // обмен с устройством: AFC не переносит одновременные вызовы
    private var started = false
    private var subscription: UnsafeMutableRawPointer?
    private var photosTitle: String { T("Фото и видео") }

    /// Подписка на подключение и отключение; вызывается на главном потоке
    func start() {
        guard !started, let sub = MD.subscribe else { return }
        started = true
        let r = sub(iosDeviceEvent, 0, 0, nil, &subscription)
        if r != 0 { MTPLog.log("iOS: подписка на устройства не удалась, код \(r)") }
    }

    fileprivate func event(_ ref: MD.Ref, _ msg: UInt32) {
        if msg == 1 {
            guard MD.interfaceType?(ref) == 1, let p = MD.identifier?(ref) else { return }      // только по кабелю
            let udid = Unmanaged<CFString>.fromOpaque(p).takeRetainedValue() as String
            MD.retain?(ref)
            listLock.lock()
            devices.removeAll { $0.udid == udid }
            devices.append(IOSDevice(ref: ref, udid: udid))
            listLock.unlock()
            MTPLog.log("iOS: подключено устройство")
        } else if msg == 2 {
            listLock.lock()
            let had = devices.contains { $0.ref == ref }
            devices.removeAll { $0.ref == ref }
            listLock.unlock()
            if had { MD.release?(ref); MTPLog.log("iOS: устройство отключено") }
        }
    }

    private var snapshot: [IOSDevice] {
        listLock.lock(); defer { listLock.unlock() }
        return devices
    }

    var udids: [String] { snapshot.map { $0.udid } }

    /// Устройства для меню: имя спрашивается один раз
    func list() -> [(udid: String, name: String)] {
        start()
        return snapshot.map { d -> (udid: String, name: String) in
            if d.name.isEmpty, io.try() {
                defer { io.unlock() }
                if MD.connect?(d.ref) == 0 {
                    d.name = value(d, "DeviceName") ?? ""
                    if !d.session { _ = MD.disconnect?(d.ref) }
                }
            }
            return (d.udid, d.name.isEmpty ? "iPhone / iPad" : d.name)
        }
    }

    private func value(_ d: IOSDevice, _ key: String) -> String? {
        guard let p = MD.copyValue?(d.ref, nil, key as CFString) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(p).takeRetainedValue() as? String
    }

    // MARK: соединение

    private func device(_ udid: String) throws -> IOSDevice {
        guard let d = snapshot.first(where: { $0.udid == udid }) else { throw IOSError(T("Устройство отключено")) }
        return d
    }

    private func ensureSession(_ d: IOSDevice) throws {
        if d.session { return }
        guard MD.connect?(d.ref) == 0 else { throw IOSError(T("Не удалось соединиться с устройством. Переподключите кабель.")) }
        let trust = IOSError(T("Разблокируйте iPhone или iPad, нажмите на нём «Доверять», затем выберите устройство ещё раз."))
        if MD.isPaired?(d.ref) != 1 {
            let r = MD.pair?(d.ref) ?? -1
            if r != 0 { _ = MD.disconnect?(d.ref); MTPLog.log("iOS: сопряжение, код \(r)"); throw trust }
        }
        let v = MD.validate?(d.ref) ?? -1
        let s = v == 0 ? (MD.startSession?(d.ref) ?? -1) : -1
        guard v == 0, s == 0 else {
            _ = MD.disconnect?(d.ref)
            MTPLog.log("iOS: проверка сопряжения \(v), сеанс \(s)")
            throw trust
        }
        d.session = true
    }

    private func drop(_ d: IOSDevice) {
        for c in d.afc.values { _ = MD.afcClose?(c) }
        d.afc = [:]
        if d.session { _ = MD.stopSession?(d.ref); _ = MD.disconnect?(d.ref); d.session = false }
    }

    /// Программы с общим доступом к файлам (те же, что в Finder)
    private func loadApps(_ d: IOSDevice) throws {
        try ensureSession(d)
        let attrs = ["CFBundleIdentifier", "CFBundleDisplayName", "CFBundleName", "UIFileSharingEnabled"]
        var out: UnsafeMutableRawPointer?
        let r = MD.lookupApps?(d.ref, ["ReturnAttributes": attrs] as CFDictionary, &out) ?? -1
        guard r == 0, let p = out else {
            MTPLog.log("iOS: список программ, код \(r)")
            drop(d)
            throw IOSError(T("Не удалось получить список программ. Разблокируйте устройство и повторите."))
        }
        let all = Unmanaged<CFDictionary>.fromOpaque(p).takeRetainedValue() as NSDictionary
        var apps: [String: String] = [:]
        var shared: [(name: String, id: String)] = []
        for (k, v) in all {
            guard let id = k as? String, let info = v as? NSDictionary, (info["UIFileSharingEnabled"] as? NSNumber)?.boolValue == true else { continue }
            let n = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? id
            shared.append((n.replacingOccurrences(of: "/", with: "_"), id))
        }
        for a in shared.sorted(by: { $0.id < $1.id }) {
            var n = a.name, i = 2
            while apps[n] != nil || n == photosTitle { n = a.name + " (\(i))"; i += 1 }
            apps[n] = a.id
        }
        d.apps = apps
    }

    /// Соединение для файлов программы; bundle "" — фото и видео
    private func afc(_ d: IOSDevice, _ bundle: String) throws -> MD.Ref {
        try ensureSession(d)
        if let c = d.afc[bundle] { return c }
        var conn: UnsafeMutableRawPointer?
        if bundle.isEmpty {
            var svc: UnsafeMutableRawPointer?
            let r = MD.startService?(d.ref, "com.apple.afc" as CFString, nil, &svc) ?? -1
            if r == 0, let s = svc, let sock = MD.serviceSocket?(s) {
                conn = MD.afcCreate?(nil, sock, 0, 0, nil)
                if let c = conn, let ssl = MD.serviceSSL?(s) { _ = MD.afcSetSSL?(c, ssl) }
            }
            if conn == nil { MTPLog.log("iOS: служба фото, код \(r)") }
        } else {
            var r = MD.houseArrest?(d.ref, bundle as CFString, ["Command": "VendDocuments"] as CFDictionary, &conn) ?? -1
            if r != 0 || conn == nil {
                MTPLog.log("iOS: папка программы \(bundle), код \(r)")
                r = MD.houseArrest?(d.ref, bundle as CFString, nil, &conn) ?? -1
                if r != 0 { conn = nil; MTPLog.log("iOS: папка программы \(bundle), вторая попытка, код \(r)") }
            }
        }
        guard let c = conn else {
            drop(d)
            throw IOSError(T("Не удалось открыть папку на устройстве. Разблокируйте его и повторите."))
        }
        d.afc[bundle] = c
        return c
    }

    // MARK: пути

    private struct Target {
        let dev: IOSDevice
        let conn: MD.Ref
        let path: String            // путь на устройстве
        let photos: Bool
        let depth: Int              // 1 — сама папка программы
    }

    private func parts(_ p: String) -> [String] { p.split(separator: "/").map(String.init) }

    private func target(_ udid: String, _ path: String) throws -> Target {
        let d = try device(udid)
        var c = parts(path)
        guard let top = c.first else { throw IOSError(T("Откройте папку программы: в списке программ файлы не меняются")) }
        c.removeFirst()
        if top == photosTitle {
            let conn = try afc(d, "")
            return Target(dev: d, conn: conn, path: (["/DCIM"] + c).joined(separator: "/"), photos: true, depth: c.count + 1)
        }
        if d.apps[top] == nil { try loadApps(d) }
        guard let id = d.apps[top] else { throw IOSError(T("Такой программы на устройстве нет")) }
        let conn = try afc(d, id)
        return Target(dev: d, conn: conn, path: (["/Documents"] + c).joined(separator: "/"), photos: false, depth: c.count + 1)
    }

    /// Почему в этой папке нельзя ничего менять; nil — можно
    func writeBlock(_ dir: String) -> String? {
        guard let top = parts(dir).first else { return T("Откройте папку программы: в списке программ файлы не меняются") }
        return top == photosTitle ? T("Фото и видео доступны только для чтения: их можно копировать на Mac") : nil
    }

    /// Путь, который можно менять: внутри папки программы, не она сама
    private func writable(_ udid: String, _ path: String) throws -> Target {
        let c = parts(path)
        if c.first == photosTitle { throw IOSError(T("Фото и видео доступны только для чтения: их можно копировать на Mac")) }
        if c.count < 2 { throw IOSError(T("Откройте папку программы: в списке программ файлы не меняются")) }
        return try target(udid, path)
    }

    private func check(_ r: Int32, _ what: String) throws {
        guard r != 0 else { return }
        MTPLog.log("iOS: \(what), код \(r)")
        switch r {
        case 8: throw IOSError(T("Файл не найден на устройстве"))
        case 10: throw IOSError(T("Нет доступа к файлу на устройстве"))
        case 18: throw IOSError(T("На устройстве не хватает места"))
        default: throw IOSError(Tf("Ошибка обмена с устройством (код %@)", "\(r)"))
        }
    }

    // MARK: список

    private func info(_ conn: MD.Ref, _ path: String) -> [String: String] {
        var it: UnsafeMutableRawPointer?
        guard MD.infoOpen?(conn, path, &it) == 0, let i = it else { return [:] }
        defer { _ = MD.kvClose?(i) }
        var out: [String: String] = [:]
        while true {
            var k: UnsafeMutablePointer<CChar>?, v: UnsafeMutablePointer<CChar>?
            guard MD.kvRead?(i, &k, &v) == 0, let key = k, let val = v else { break }
            out[String(cString: key)] = String(cString: val)
        }
        return out
    }

    private func entry(_ conn: MD.Ref, _ path: String, name: String) -> RemoteEntry {
        let i = info(conn, path)
        let kind = i["st_ifmt"] ?? ""
        let date = i["st_mtime"].flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0 / 1_000_000_000) }
        return RemoteEntry(name: name, isDir: kind == "S_IFDIR", isLink: kind == "S_IFLNK",
                           size: Int64(i["st_size"] ?? "") ?? 0, modified: date)
    }

    private func names(_ conn: MD.Ref, _ path: String) throws -> [String] {
        var dir: UnsafeMutableRawPointer?
        try check(MD.dirOpen?(conn, path, &dir) ?? -1, "открыть папку")
        guard let h = dir else { return [] }
        defer { _ = MD.dirClose?(conn, h) }
        var out: [String] = []
        while true {
            var n: UnsafeMutablePointer<CChar>?
            guard MD.dirRead?(conn, h, &n) == 0, let p = n else { break }
            let s = String(cString: p)
            if s != "." && s != ".." { out.append(s) }
        }
        return out
    }

    func list(_ udid: String, _ path: String) throws -> [RemoteEntry] {
        io.lock(); defer { io.unlock() }
        if parts(path).isEmpty {
            let d = try device(udid)
            try loadApps(d)
            var out = d.apps.keys.map { RemoteEntry(name: $0, isDir: true, isLink: false, size: 0, modified: nil) }
            out.append(RemoteEntry(name: photosTitle, isDir: true, isLink: false, size: 0, modified: nil))
            return out
        }
        do {
            let t = try target(udid, path)
            return try names(t.conn, t.path).map { entry(t.conn, t.path + "/" + $0, name: $0) }
        } catch {
            // соединение могло устареть (устройство спало): открываем заново один раз
            drop(try device(udid))
            let t = try target(udid, path)
            return try names(t.conn, t.path).map { entry(t.conn, t.path + "/" + $0, name: $0) }
        }
    }

    // MARK: копирование

    private static let chunk = 1 << 20

    /// Проценты в строке состояния: большие файлы копируются долго
    private func progress(_ name: String, _ done: Int64, _ total: Int64, _ last: inout Int) {
        guard total > 20_000_000 else { return }
        let p = Int(min(100, done * 100 / total))
        guard p != last else { return }
        last = p
        DispatchQueue.main.async {
            TPState.shared.status = name + " — \(p)%"
            TPState.shared.progress = Double(p) / 100
        }
    }

    func download(_ udid: String, _ path: String, to dest: URL) throws {
        io.lock(); defer { io.unlock() }
        let t = try target(udid, path)
        let meta = entry(t.conn, t.path, name: dest.lastPathComponent)
        var ref: UInt64 = 0
        var opened = MD.fileOpen?(t.conn, t.path, 1, &ref) ?? -1          // 1 — только чтение
        if opened != 0 && !t.photos { opened = MD.fileOpen?(t.conn, t.path, 2, &ref) ?? -1 }
        try check(opened, "открыть файл для чтения")
        defer { _ = MD.fileClose?(t.conn, ref) }
        let fm = FileManager.default
        let part = dest.deletingLastPathComponent().appendingPathComponent(dest.lastPathComponent + ".part")
        try? fm.removeItem(at: part)
        guard fm.createFile(atPath: part.path, contents: nil) else { throw IOSError(T("Не удалось создать файл на Mac")) }
        do {
            let h = try FileHandle(forWritingTo: part)
            defer { try? h.close() }
            var buf = [UInt8](repeating: 0, count: IOSDevices.chunk)
            var done: Int64 = 0, last = -1
            while true {
                var n = IOSDevices.chunk
                let r = buf.withUnsafeMutableBytes { MD.fileRead?(t.conn, ref, $0.baseAddress!, &n) ?? -1 }
                try check(r, "чтение")
                if n <= 0 { break }
                try h.write(contentsOf: Data(buf[0..<n]))
                done += Int64(n)
                progress(dest.lastPathComponent, done, meta.size, &last)
            }
            if done < meta.size { throw IOSError(T("Файл получен не полностью")) }
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: part, to: dest)
        } catch {
            try? fm.removeItem(at: part)
            throw error
        }
        if let m = meta.modified { try? fm.setAttributes([.modificationDate: m], ofItemAtPath: dest.path) }
    }

    func upload(_ udid: String, _ file: URL, toDir dir: String, name: String) throws {
        io.lock(); defer { io.unlock() }
        let t = try writable(udid, dir + name)
        let h = try FileHandle(forReadingFrom: file)
        defer { try? h.close() }
        let total = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        var ref: UInt64 = 0
        try check(MD.fileOpen?(t.conn, t.path, 3, &ref) ?? -1, "открыть файл для записи")
        var ok = false
        defer {
            _ = MD.fileClose?(t.conn, ref)
            if !ok { _ = MD.remove?(t.conn, t.path) }        // недокопированный файл не оставляем
        }
        var done: Int64 = 0, last = -1
        while true {
            let n: Int = try autoreleasepool {
                let data = try h.read(upToCount: IOSDevices.chunk) ?? Data()
                if data.isEmpty { return 0 }
                let r = data.withUnsafeBytes { MD.fileWrite?(t.conn, ref, $0.baseAddress!, data.count) ?? -1 }
                try check(r, "запись")
                return data.count
            }
            if n == 0 { break }
            done += Int64(n)
            progress(name, done, total, &last)
        }
        ok = true
    }

    // MARK: папки, удаление, переименование

    func mkdir(_ udid: String, _ path: String) throws {
        io.lock(); defer { io.unlock() }
        let t = try writable(udid, path)
        try check(MD.makeDir?(t.conn, t.path) ?? -1, "новая папка")
    }

    func remove(_ udid: String, _ path: String) throws {
        io.lock(); defer { io.unlock() }
        let t = try writable(udid, path)
        try check(MD.remove?(t.conn, t.path) ?? -1, "удаление")
    }

    func removeTree(_ udid: String, _ path: String) throws {
        io.lock(); defer { io.unlock() }
        let t = try writable(udid, path)
        try removeAll(t.conn, t.path)
    }

    private func removeAll(_ conn: MD.Ref, _ path: String) throws {
        let e = entry(conn, path, name: "")
        if e.isDir && !e.isLink {
            for n in try names(conn, path) { try removeAll(conn, path + "/" + n) }
        }
        try check(MD.remove?(conn, path) ?? -1, "удаление")
    }

    func rename(_ udid: String, _ from: String, to: String) throws {
        io.lock(); defer { io.unlock() }
        let a = try writable(udid, from), b = try writable(udid, to)
        try check(MD.rename?(a.conn, a.path, b.path) ?? -1, "переименование")
    }
}
