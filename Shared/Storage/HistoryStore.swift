import Foundation
import SQLite3

/// Lightweight native SQLite3 battery history recorder with smart deduplication and CSV export.
public final class HistoryStore {
    public static let shared = HistoryStore()

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private let queue = DispatchQueue(label: "com.voltgrid.historyStore", qos: .utility)
    private var db: OpaquePointer?
    private var lastRecorded: [String: (level: Int, isCharging: Bool, date: Date)] = [:]
    private var lastPruneDate: Date = .distantPast

    private init() {
        queue.sync {
            openDatabase()
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func openDatabase() {
        let fm = FileManager.default
        let baseDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let dir = baseDir.appendingPathComponent("VoltGrid", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbURL = dir.appendingPathComponent("battery_history.sqlite")

        if sqlite3_open(dbURL.path, &db) != SQLITE_OK {
            db = nil
            return
        }

        let createSQL = """
        CREATE TABLE IF NOT EXISTS battery_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            device_id TEXT NOT NULL,
            level INTEGER NOT NULL,
            is_charging INTEGER NOT NULL,
            timestamp REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_device_ts ON battery_history(device_id, timestamp);
        """
        sqlite3_exec(db, createSQL, nil, nil, nil)
        seedLastRecorded()
    }

    private func seedLastRecorded() {
        guard let db else { return }
        let sql = """
        SELECT h.device_id, h.level, h.is_charging, h.timestamp
        FROM battery_history h
        INNER JOIN (
            SELECT device_id, MAX(timestamp) AS max_ts
            FROM battery_history
            GROUP BY device_id
        ) latest ON h.device_id = latest.device_id AND h.timestamp = latest.max_ts;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let cStr = sqlite3_column_text(stmt, 0) else { continue }
            let devID = String(cString: cStr)
            let lvl = Int(sqlite3_column_int(stmt, 1))
            let chg = sqlite3_column_int(stmt, 2) != 0
            let ts = sqlite3_column_double(stmt, 3)
            lastRecorded[devID] = (lvl, chg, Date(timeIntervalSince1970: ts))
        }
    }

    public func record(device: BatteryDevice) {
        guard device.historyEnabled, device.batteryLevel >= 0 else { return }
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let now = device.lastUpdated
            if let prev = self.lastRecorded[device.id] {
                let sameLevel = prev.level == device.clampedLevel
                let sameCharge = prev.isCharging == device.isCharging
                if sameLevel && sameCharge && now.timeIntervalSince(prev.date) < 900 {
                    return
                }
            }
            let sql = "INSERT INTO battery_history (device_id, level, is_charging, timestamp) VALUES (?, ?, ?, ?);"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, (device.id as NSString).utf8String, -1, Self.sqliteTransient)
            sqlite3_bind_int(stmt, 2, Int32(device.clampedLevel))
            sqlite3_bind_int(stmt, 3, device.isCharging ? 1 : 0)
            sqlite3_bind_double(stmt, 4, now.timeIntervalSince1970)
            if sqlite3_step(stmt) == SQLITE_DONE {
                self.lastRecorded[device.id] = (device.clampedLevel, device.isCharging, now)
            }

            // Prune entries older than 35 days at most once per hour
            if Date().timeIntervalSince(self.lastPruneDate) > 3600 {
                self.lastPruneDate = Date()
                let cutoff = Date().addingTimeInterval(-35 * 86400).timeIntervalSince1970
                let pruneSQL = "DELETE FROM battery_history WHERE timestamp < ?;"
                var pruneStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, pruneSQL, -1, &pruneStmt, nil) == SQLITE_OK {
                    sqlite3_bind_double(pruneStmt, 1, cutoff)
                    sqlite3_step(pruneStmt)
                    sqlite3_finalize(pruneStmt)
                }
            }
        }
    }

    public func fetchHistory(deviceID: String, range: HistoryRange) -> [BatteryHistoryPoint] {
        queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT id, device_id, level, is_charging, timestamp
            FROM battery_history
            WHERE device_id = ? AND timestamp >= ?
            ORDER BY timestamp ASC;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_text(stmt, 1, (deviceID as NSString).utf8String, -1, Self.sqliteTransient)
            sqlite3_bind_double(stmt, 2, range.sinceDate.timeIntervalSince1970)

            var points: [BatteryHistoryPoint] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_int64(stmt, 0)
                let level = Int(sqlite3_column_int(stmt, 2))
                let charging = sqlite3_column_int(stmt, 3) != 0
                let ts = sqlite3_column_double(stmt, 4)
                points.append(BatteryHistoryPoint(
                    id: id,
                    deviceID: deviceID,
                    level: level,
                    isCharging: charging,
                    timestamp: Date(timeIntervalSince1970: ts)
                ))
            }
            return points
        }
    }

    public func clearHistory(deviceID: String) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let sql = "DELETE FROM battery_history WHERE device_id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, (deviceID as NSString).utf8String, -1, Self.sqliteTransient)
            sqlite3_step(stmt)
            self.lastRecorded.removeValue(forKey: deviceID)
        }
    }

    public func exportCSV(deviceName: String, points: [BatteryHistoryPoint]) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        let escapedName = deviceName.replacingOccurrences(of: "\"", with: "\"\"")
        var lines = ["timestamp,device_name,battery_level,is_charging"]
        for p in points {
            lines.append("\(fmt.string(from: p.timestamp)),\"\(escapedName)\",\(p.level),\(p.isCharging ? "true" : "false")")
        }
        return lines.joined(separator: "\n")
    }
}
