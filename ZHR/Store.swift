//
//  Store.swift
//  ZHR
//
//  Typed wrapper over `UserDefaults`.
//
//  `UserDefaults` is a required-reason API on Apple's list, so the app ships a
//  `PrivacyInfo.xcprivacy` declaring `NSPrivacyAccessedAPICategoryUserDefaults`.
//  No health measurements are stored here — HealthKit is the system of record
//  for those, and duplicating them would be both redundant and a privacy risk.
//

import Foundation

nonisolated enum Store {

    private static let defaults = UserDefaults.standard
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    enum Key: String {
        case patientName
        case didOnboard
        case reminders
        case caregivers
        case safeZones
        case alerts
        case trail
        case battery
        case lastSequence
    }

    // MARK: Primitives

    static func string(_ key: Key) -> String? {
        defaults.string(forKey: key.rawValue)
    }

    static func set(_ value: String?, _ key: Key) {
        if let value {
            defaults.set(value, forKey: key.rawValue)
        } else {
            defaults.removeObject(forKey: key.rawValue)
        }
    }

    static func bool(_ key: Key) -> Bool {
        defaults.bool(forKey: key.rawValue)
    }

    static func set(_ value: Bool, _ key: Key) {
        defaults.set(value, forKey: key.rawValue)
    }

    static func int(_ key: Key) -> Int {
        defaults.integer(forKey: key.rawValue)
    }

    static func set(_ value: Int, _ key: Key) {
        defaults.set(value, forKey: key.rawValue)
    }

    // MARK: Codable

    static func value<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        guard let data = defaults.data(forKey: key.rawValue) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    static func set<T: Encodable>(_ value: T?, _ key: Key) {
        guard let value, let data = try? encoder.encode(value) else {
            defaults.removeObject(forKey: key.rawValue)
            return
        }
        defaults.set(data, forKey: key.rawValue)
    }
}

/// File-backed storage for the two collections that can grow large.
///
/// The position trail and the battery history together can reach a few hundred
/// kilobytes, which does not belong in `UserDefaults` — that store is meant for
/// preferences, and loading it happens on every launch.
nonisolated enum FileStore {

    enum Name: String {
        case trail = "trail.json"
        case battery = "battery.json"
        case alerts = "alerts.json"
    }

    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ZHR", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static func load<T: Decodable>(_ type: T.Type, from name: Name) -> T? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name.rawValue))
        else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, to name: Name) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: directory.appendingPathComponent(name.rawValue), options: .atomic)
    }

    static func remove(_ name: Name) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name.rawValue))
    }
}
