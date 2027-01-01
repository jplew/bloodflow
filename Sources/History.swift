import Foundation
import Combine
import SQLite3

struct Dictation: Identifiable, Equatable {
    let id: String
    let date: Date
    var text: String
    var draft: Bool
    var canceled = false
}

// The current draft and final text share a row. A hard exit leaves a draft
// behind. Only an Esc cancellation keeps audio until recovery or deletion.
final class History: ObservableObject {
    @Published private(set) var entries: [Dictation] = []
    @Published private(set) var warning: String?
    @Published private(set) var recovering: Set<String> = []
    @Published private(set) var recoveryErrors: [String: String] = [:]
    private let recoveryQueue = DispatchQueue(label: "bloodflow.recovery", qos: .userInitiated)
    private var unsavedAudio: [String: Data] = [:]
    private var db: OpaquePointer?
    private var active: Dictation?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Bloodflow")) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                  attributes: [.posixPermissions: 0o700])
        } catch { warning = "History folder unavailable. New text is in memory only."; return }
        let path = folder.appending(path: "History.sqlite").path
        guard sqlite3_open(path, &db) == SQLITE_OK,
              sqlite3_exec(db, """
              PRAGMA secure_delete=ON;
              PRAGMA foreign_keys=ON;
              CREATE TABLE IF NOT EXISTS dictations(
                  id TEXT PRIMARY KEY, started REAL NOT NULL, transcript TEXT NOT NULL, draft INTEGER NOT NULL
              );
              CREATE TABLE IF NOT EXISTS canceled_audio(
                  id TEXT PRIMARY KEY REFERENCES dictations(id) ON DELETE CASCADE, pcm BLOB NOT NULL
              );
              """, nil, nil, nil) == SQLITE_OK else {
            warning = "Cannot open local history. New text is in memory only."
            sqlite3_close(db)
            db = nil
            return
        }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(db, "SELECT id,started,transcript,draft,id IN (SELECT id FROM canceled_audio) FROM dictations ORDER BY started DESC",
                                 -1, &query, nil) == SQLITE_OK else {
            warning = "Could not load saved history."
            return
        }
        var loaded = [Dictation]()
        var status = sqlite3_step(query)
        while status == SQLITE_ROW {
            loaded.append(Dictation(id: String(cString: sqlite3_column_text(query, 0)),
                                    date: Date(timeIntervalSince1970: sqlite3_column_double(query, 1)),
                                    text: String(cString: sqlite3_column_text(query, 2)),
                                    draft: sqlite3_column_int(query, 3) != 0,
                                    canceled: sqlite3_column_int(query, 4) != 0))
            status = sqlite3_step(query)
        }
        if status != SQLITE_DONE { warning = "Some saved entries could not be read." }
        entries = loaded
    }

    deinit { sqlite3_close(db) }

    // REPLACE deletes the previous row and its associated canceled audio
    // atomically. A failed replacement leaves the recording retryable.
    @discardableResult
    private func write(_ entry: Dictation) -> Bool {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard let db,
              sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO dictations VALUES (?,?,?,?)",
                                 -1, &stmt, nil) == SQLITE_OK,
              sqlite3_bind_text(stmt, 1, entry.id, -1, transient) == SQLITE_OK,
              sqlite3_bind_double(stmt, 2, entry.date.timeIntervalSince1970) == SQLITE_OK,
              sqlite3_bind_text(stmt, 3, entry.text, -1, transient) == SQLITE_OK,
              sqlite3_bind_int(stmt, 4, entry.draft ? 1 : 0) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_DONE else {
            warning = "Could not save to disk. Copy your transcript before quitting."
            return false
        }
        return true
    }

    func begin() {
        active = Dictation(id: UUID().uuidString, date: Date(), text: "", draft: true)
    }

    func checkpoint(_ text: String) {
        guard var entry = active, !text.isEmpty, entry.text != text else { return }
        entry.text = text
        active = entry
        write(entry)
    }

    @discardableResult
    func finish(_ final: String? = nil) -> Bool {
        guard var entry = active else { return false }
        active = nil
        if let final, !final.isEmpty {
            entry.text = final
            entry.draft = false
            write(entry)
        }
        guard !entry.text.isEmpty else { return false }
        entries.insert(entry, at: 0)
        return true
    }

    func detach() -> Dictation? {
        defer { active = nil }
        return active
    }

    func saveCanceled(_ item: Dictation, audio: Data) -> Bool {
        var entry = item
        guard !audio.isEmpty || !entry.text.isEmpty else { return false }
        if !audio.isEmpty {
            entry.canceled = true
            if !write(entry) || !storeAudio(audio, id: entry.id) {
                unsavedAudio[entry.id] = audio
                warning = "Canceled audio is in memory only. Recover it before quitting."
            }
        }
        entries.insert(entry, at: entries.firstIndex { $0.date < entry.date } ?? entries.endIndex)
        return entry.canceled
    }

    private func storeAudio(_ audio: Data, id: String) -> Bool {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard let db,
              sqlite3_prepare_v2(db, "INSERT INTO canceled_audio VALUES (?,?)", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_bind_text(stmt, 1, id, -1, transient) == SQLITE_OK else { return false }
        return audio.withUnsafeBytes { bytes in
            sqlite3_bind_blob64(stmt, 2, bytes.baseAddress, UInt64(bytes.count), nil) == SQLITE_OK &&
                sqlite3_step(stmt) == SQLITE_DONE
        }
    }

    func audio(for id: String) -> Data? {
        if let audio = unsavedAudio[id] { return audio }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard let db,
              sqlite3_prepare_v2(db, "SELECT pcm FROM canceled_audio WHERE id=?", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_bind_text(stmt, 1, id, -1, transient) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
    }

    func recover(_ id: String, resources: URL? = Bundle.main.resourceURL) {
        guard !recovering.contains(id), entries.contains(where: { $0.id == id && $0.canceled }) else { return }
        guard let data = audio(for: id) else { recoveryErrors[id] = "Audio unavailable"; return }
        recovering.insert(id)
        recoveryErrors[id] = nil
        recoveryQueue.async {
            let result = Result { try Stream.recover(data, resources: resources) }
            DispatchQueue.main.async {
                self.recovering.remove(id)
                guard let index = self.entries.firstIndex(where: { $0.id == id && $0.canceled }) else { return }
                switch result {
                case .success(let text):
                    var entry = self.entries[index]
                    entry.text = text
                    entry.draft = false
                    entry.canceled = false
                    if self.write(entry) { self.unsavedAudio[id] = nil }
                    self.entries[index] = entry
                case .failure(let error):
                    self.recoveryErrors[id] = error.localizedDescription
                }
            }
        }
    }

    func discard() {
        if let entry = active, !entry.text.isEmpty { remove(entry.id) }
        active = nil
    }

    // A nil id clears saved history, excluding an in-progress recording.
    func remove(_ id: String?) {
        let sql = id == nil ? "DELETE FROM dictations WHERE id != ?" : "DELETE FROM dictations WHERE id = ?"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        if let db {
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
                  sqlite3_bind_text(stmt, 1, id ?? active?.id ?? "", -1, transient) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_DONE else {
                warning = "Could not delete from disk."
                return
            }
        }
        for entry in entries where id == nil || entry.id == id {
            unsavedAudio[entry.id] = nil
            recoveryErrors[entry.id] = nil
        }
        entries.removeAll { id == nil || $0.id == id }
    }
}
