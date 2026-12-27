import Foundation
import SQLite3

enum ReadOnlyStore {
    /// The caller must close the connection before the next poll.
    /// Avoid creating sidecars on inactive stores, but include committed WAL
    /// changes when the owning app has a live shared-memory index.
    static func open(_ file: URL, timeoutMS: Int32 = 40) -> OpaquePointer? {
        let files = FileManager.default
        let wal = file.path + "-wal"
        var options = "?mode=ro&immutable=1"
        if files.fileExists(atPath: wal) {
            guard let attrs = try? files.attributesOfItem(atPath: wal), let size = attrs[.size] as? NSNumber else {
                return nil
            }
            if size.int64Value > 0 {
                guard files.fileExists(atPath: file.path + "-shm") else { return nil }
                options = "?mode=ro"
            }
        }
        var connection: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(file.absoluteString + options, &connection, flags, nil) == SQLITE_OK else {
            sqlite3_close(connection)
            return nil
        }
        sqlite3_busy_timeout(connection, timeoutMS)
        return connection
    }
}
