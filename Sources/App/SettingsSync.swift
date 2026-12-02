// Settings as one file (spec §11: the presets file, with this app's preferences under
// `app.mac`): Export, Import, and sync through iCloud Drive, as in Choose With.
//
// Sync, per Mac:
//   - local change:  this Mac's settings differ from what they were after the last sync
//   - remote change: the file differs from the last version this Mac read or wrote
// Local only → write the file. Remote only → apply it. Both → the newer one wins.
// Before anything is replaced, the version being replaced is saved as a backup.
//
// The file is untrusted input, read and validated exactly like Import. Per-Mac state
// (sync on or off, the window's last Settings tab) never leaves this Mac.

import AppKit
import CryptoKit

extension Notification.Name {
    /// Posted when this app's settings change (presets saved, preferences set).
    static let settingsChanged = Notification.Name("RepeatAndCropSettingsChanged")   // also posted by PresetsStore.save
    /// Posted when the sync status changes (for Settings).
    static let syncChanged = Notification.Name("RepeatAndCropSyncChanged")
}

/// This app's preferences that travel with the settings file (`app.mac`).
enum MacPreferences {
    /// Keys in UserDefaults, and how a value from a file is checked.
    private static let keys: [(key: String, check: (JSONValue) -> Any?)] = [
        (Units.storageKey, { $0.string.flatMap { LengthUnit(rawValue: $0) }?.rawValue }),
        (Units.dpiKey, { $0.number.flatMap { (1...10000).contains($0) ? $0 : nil } }),
        (SmartField.settingKey, { $0.bool }),
        (AppDefaults.autoBackgroundKey, { $0.bool }),
        (AppDefaults.lowDPIKey, { $0.number.flatMap { (50...1200).contains($0) ? $0 : nil } }),
    ]

    /// Where the file came from, for "Synced … from Studio Mac" (not compared).
    static let computerKey = "computer"
    static let exportedAtKey = "exportedAt"

    /// The preferences set on this Mac.
    static func current() -> [String: JSONValue] {
        let d = UserDefaults.standard
        var out: [String: JSONValue] = [:]
        for (key, _) in keys {
            switch d.object(forKey: key) {
            case let s as String: out[key] = .string(s)
            case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): out[key] = .bool(n.boolValue)
            case let n as NSNumber: out[key] = .number(n.doubleValue)
            default: break
            }
        }
        return out
    }

    /// Sets the valid ones; invalid or unknown values are ignored (§11, §13).
    static func apply(_ prefs: [String: JSONValue]) {
        let d = UserDefaults.standard
        for (key, check) in keys {
            if let v = prefs[key], let value = check(v) { d.set(value, forKey: key) }
        }
    }

    /// Human descriptions of what applying `prefs` would change here.
    static func changes(_ prefs: [String: JSONValue]) -> [String] {
        let now = current()
        let names = [Units.storageKey: "units", Units.dpiKey: "pixel dpi", SmartField.settingKey: "Apple Intelligence",
                     AppDefaults.autoBackgroundKey: "matching the background", AppDefaults.lowDPIKey: "the low resolution warning"]
        return keys.compactMap { k in
            guard let v = prefs[k.key], k.check(v) != nil, now[k.key] != v else { return nil }
            return names[k.key]
        }
    }
}

/// Export, Import and the pieces sync shares with them.
enum SettingsFile {
    static let appName = Credits.appName

    static func computerName() -> String { Host.current().localizedName ?? "a Mac" }

    /// Everything to export: presets, layouts, and this Mac's preferences.
    static func current() -> PresetsFile {
        var p = PresetsStore.loadSeeded()
        var prefs = MacPreferences.current()
        prefs[MacPreferences.computerKey] = .string(computerName())
        prefs[MacPreferences.exportedAtKey] = .string(ISO8601DateFormatter().string(from: Date()))
        p.setMacPreferences(prefs)
        return p.user
    }

    static func exportData() -> Data { current().encoded() }

    /// Reads a file with the same checks as any input: regular file, 1 MB, valid.
    static func read(_ url: URL) throws -> PresetsFile { try readWithBytes(url).file }

    /// The file and the exact bytes it was decoded from (read once: what is hashed is what
    /// was checked). Regular files under 1 MB only.
    static func readWithBytes(_ url: URL) throws -> (file: PresetsFile, data: Data) {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, (values.fileSize ?? 0) <= PresetsFile.maxBytes else {
            throw ProjectError(message: "It isn't a settings file under 1 MB.")
        }
        let data = try Data(contentsOf: url)
        guard data.count <= PresetsFile.maxBytes else { throw ProjectError(message: "It isn't a settings file under 1 MB.") }
        return (try PresetsFile.decode(data), data)
    }

    /// Takes `file` as this Mac's settings: presets and layouts replaced, preferences set.
    static func apply(_ file: PresetsFile) throws {
        var p = Presets(user: file)
        let prefs = p.macPreferences
        // The Mac's own copy keeps every app's preferences but not where it came from.
        var stored = prefs
        stored[MacPreferences.computerKey] = nil
        stored[MacPreferences.exportedAtKey] = nil
        p.setMacPreferences(stored)
        try PresetsStore.save(p)
        MacPreferences.apply(prefs)
    }

    /// What applying `file` would change here, in words, for the confirmations.
    static func changes(_ file: PresetsFile) -> [String] {
        let mine = PresetsStore.loadSeeded().user
        var out: [String] = []
        func names<T>(_ a: [T]?, _ name: (T) -> String) -> [String] { (a ?? []).map(name).sorted() }
        if names(mine.layouts, \.name) != names(file.layouts, \.name) || mine.layouts != file.layouts { out.append("layouts") }
        if mine.defaultLayout != file.defaultLayout { out.append("the default layout") }
        if mine.sheets != file.sheets || mine.artwork != file.artwork { out.append("your sizes") }
        if mine.hidden != file.hidden || mine.favourites != file.favourites { out.append("hidden and favourite sizes") }
        out += MacPreferences.changes(Presets(user: file).macPreferences)
        return out
    }

    /// "layouts, your sizes and units".
    static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items.last!
    }
}

enum Sync {
    enum Source { case iCloud, thisMac }


    static var iCloudDrive: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }
    static var folder: URL { iCloudDrive.appendingPathComponent(SettingsFile.appName, isDirectory: true) }
    static var file: URL { folder.appendingPathComponent("\(SettingsFile.appName) Settings.json") }

    /// iCloud Drive is turned on for this Mac's user.
    static var isAvailable: Bool { FileManager.default.fileExists(atPath: iCloudDrive.path) }

    static var backupsFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RepeatAndCrop/Backups", isDirectory: true)
    }
    static let backupsKept = 10

    // MARK: State (per Mac)

    private static var d: UserDefaults { .standard }
    static var isEnabled: Bool {
        get { d.bool(forKey: "sync.enabled") }
        set { d.set(newValue, forKey: "sync.enabled"); NotificationCenter.default.post(name: .syncChanged, object: nil) }
    }
    private static var lastFileHash: String? {
        get { d.string(forKey: "sync.fileHash") } set { d.set(newValue, forKey: "sync.fileHash") }
    }
    private static var lastLocal: Data? {
        get { d.data(forKey: "sync.local") } set { d.set(newValue, forKey: "sync.local") }
    }
    private static var localChangedAt: Date? {
        get { d.object(forKey: "sync.localChangedAt") as? Date } set { d.set(newValue, forKey: "sync.localChangedAt") }
    }
    static var lastSyncAt: Date? {
        get { d.object(forKey: "sync.lastAt") as? Date } set { d.set(newValue, forKey: "sync.lastAt") }
    }
    static var lastSyncFrom: String? {
        get { d.string(forKey: "sync.lastFrom") } set { d.set(newValue, forKey: "sync.lastFrom") }
    }
    static var lastError: String? {
        get { d.string(forKey: "sync.error") }
        set { d.set(newValue, forKey: "sync.error"); NotificationCenter.default.post(name: .syncChanged, object: nil) }
    }

    /// "Synced today at 10:44 · from Studio Mac", or the last problem.
    static var statusText: String {
        if let lastError { return lastError }
        guard let at = lastSyncAt else { return "Not synced yet." }
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .medium
        f.timeStyle = .short
        var text = "Synced " + f.string(from: at)
        if let from = lastSyncFrom { text += " · from " + from }
        return text
    }

    // MARK: Turning it on and off

    enum Remote {
        case none
        case same
        case different(PresetsFile, [String])
        case unreadable(String)
    }

    /// What's in iCloud Drive now, compared with this Mac. For the turn-on question.
    static func remoteState() -> Remote {
        do {
            guard let found = try readFile() else { return .none }
            let changes = SettingsFile.changes(found.file)
            return changes.isEmpty ? .same : .different(found.file, changes)
        } catch {
            return .unreadable((error as? ProjectError)?.message ?? error.localizedDescription)
        }
    }

    /// Turns sync on; `keep` decides which settings win when iCloud Drive has different ones.
    @discardableResult
    static func enable(keep: Source) -> String? {
        guard isAvailable else { return "iCloud Drive isn’t turned on for this Mac." }
        lastError = nil
        let error: String?
        if keep == .iCloud, let found = try? readFile() {
            error = applyRemote(found.data)
        } else {
            if let old = try? readFile() { backup(old.data, "iCloud settings before this Mac’s replaced them") }
            error = writeLocal()
        }
        if error == nil { isEnabled = true }
        return error
    }

    static func disable() {
        isEnabled = false
        lastError = nil
    }

    // MARK: Checking

    /// Brings this Mac and the file in step. Cheap when nothing changed.
    static func check() {
        guard isEnabled, isAvailable else { return }
        let local = fingerprint()
        let localChanged = local != lastLocal
        if localChanged, localChangedAt == nil { localChangedAt = Date() }
        if isWaitingForDownload() { return }
        let data: Data
        do {
            guard let found = try readFile() else { _ = writeLocal(); return }
            data = found.data
        } catch {
            let marker = "unreadable " + error.localizedDescription
            if localChanged, lastFileHash == marker { _ = writeLocal(); return }
            lastFileHash = marker
            lastError = "The settings in iCloud Drive have a problem: " + ((error as? ProjectError)?.message ?? error.localizedDescription)
            return
        }
        let remoteChanged = hash(data) != lastFileHash
        switch (localChanged, remoteChanged) {
        case (false, false): return
        case (true, false): _ = writeLocal()
        case (false, true): _ = applyRemote(data)
        case (true, true):
            let remote = (try? PresetsFile.decode(data)).map { Presets(user: $0).macPreferences }
            let remoteDate = remote?[MacPreferences.exportedAtKey]?.string.flatMap { ISO8601DateFormatter().date(from: $0) }
            if let remoteDate, remoteDate > (localChangedAt ?? .distantPast) {
                _ = applyRemote(data)
            } else {
                backup(data, "iCloud settings replaced by a newer change on this Mac")
                _ = writeLocal()
            }
        }
    }

    // MARK: Writing and applying

    private static func writeLocal() -> String? {
        do {
            let data = SettingsFile.exportData()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var coordError: NSError?
            var writeError: Error?
            NSFileCoordinator(filePresenter: SyncWatcher.shared).coordinate(writingItemAt: file, options: .forReplacing, error: &coordError) { url in
                do { try data.write(to: url, options: .atomic) } catch { writeError = error }
            }
            if let e = writeError ?? coordError { throw e }
            lastFileHash = hash(data)
            settled(from: nil)
            return nil
        } catch {
            lastError = "Couldn’t save to iCloud Drive: " + error.localizedDescription
            return lastError
        }
    }

    private static func applyRemote(_ data: Data) -> String? {
        let file: PresetsFile
        do { file = try PresetsFile.decode(data) } catch {
            lastFileHash = hash(data)
            lastError = "The settings in iCloud Drive have a problem: " + ((error as? ProjectError)?.message ?? error.localizedDescription)
            return lastError
        }
        let from = Presets(user: file).macPreferences[MacPreferences.computerKey]?.string
        if !SettingsFile.changes(file).isEmpty {
            backup(SettingsFile.exportData(), "this Mac’s settings before iCloud settings replaced them")
            do { try SettingsFile.apply(file) } catch {
                lastError = "Couldn’t use the iCloud settings: " + error.localizedDescription
                return lastError
            }
        }
        lastFileHash = hash(data)
        settled(from: from)
        return nil
    }

    private static func settled(from computer: String?) {
        lastLocal = fingerprint()
        localChangedAt = nil
        lastSyncAt = Date()
        lastSyncFrom = computer.flatMap { $0 == SettingsFile.computerName() ? nil : $0 } ?? "this Mac"
        lastError = nil
    }

    // MARK: Pieces

    /// This Mac's synced settings in a stable form (without when and where), to tell when they change.
    static func fingerprint() -> Data {
        var p = PresetsStore.loadSeeded()
        p.setMacPreferences(MacPreferences.current())
        return p.user.encoded()
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The file and its bytes, nil if there's none, or an error if it can't be read safely.
    private static func readFile() throws -> (file: PresetsFile, data: Data)? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try SettingsFile.readWithBytes(file)
    }

    /// iCloud Drive has a newer version that isn't on this Mac yet: ask for it.
    private static func isWaitingForDownload() -> Bool {
        let fm = FileManager.default
        let placeholder = folder.appendingPathComponent("." + file.lastPathComponent + ".icloud")
        let status = (try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
        let waiting = fm.fileExists(atPath: placeholder.path) || (status != nil && status != .current)
        if waiting { try? fm.startDownloadingUbiquitousItem(at: file) }
        return waiting
    }

    /// Saves a replaced version where Import can bring it back. Keeps the newest few.
    static func backup(_ data: Data, _ what: String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: backupsFolder, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let name = "\(SettingsFile.appName) Settings - " + f.string(from: Date()) + " - " + what + ".json"
        try? data.write(to: backupsFolder.appendingPathComponent(name), options: .atomic)
        let all = (try? fm.contentsOfDirectory(at: backupsFolder, includingPropertiesForKeys: [.contentModificationDateKey]))?
            .filter { $0.pathExtension == "json" }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            } ?? []
        for old in all.dropFirst(backupsKept) { try? fm.removeItem(at: old) }
    }
}

/// Runs checks while the app is open: when the file changes, when settings change here,
/// when the app becomes active, and every minute.
final class SyncWatcher: NSObject, NSFilePresenter, @unchecked Sendable {
    static let shared = SyncWatcher()

    var presentedItemURL: URL? { Sync.folder }
    let presentedItemOperationQueue = OperationQueue.main

    private var timer: Timer?
    private var pending: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var presenting = false

    func start() {
        guard observers.isEmpty else { return }
        let nc = NotificationCenter.default
        for name in [Notification.Name.settingsChanged, UserDefaults.didChangeNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.schedule() })
        }
        observers.append(nc.addObserver(forName: .syncChanged, object: nil, queue: .main) { [weak self] _ in self?.update() })
        observers.append(nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.schedule() })
        update()
    }

    private func update() {
        if Sync.isEnabled {
            if !presenting { NSFileCoordinator.addFilePresenter(self); presenting = true }
            if timer == nil {
                let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.schedule() }
                t.tolerance = 15
                RunLoop.main.add(t, forMode: .default)
                timer = t
                schedule()
            }
        } else {
            if presenting { NSFileCoordinator.removeFilePresenter(self); presenting = false }
            timer?.invalidate(); timer = nil
        }
    }

    /// Coalesces bursts of changes into one check.
    func schedule() {
        guard Sync.isEnabled else { return }
        pending?.cancel()
        let work = DispatchWorkItem { Sync.check() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    func presentedSubitemDidChange(at url: URL) { schedule() }
    func presentedItemDidChange() { schedule() }
}
