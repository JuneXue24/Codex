import CryptoKit
import Foundation
import SQLite3
import Security

enum Keyring {
  static let service = "studio.shinian.IdeaBox"
  static func query(_ name: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrAccount as String: name,
    ]
  }
  static func read(_ name: String) throws -> Data? {
    var q = query(name)
    q[kSecReturnData as String] = true
    var result: CFTypeRef?
    let s = SecItemCopyMatching(q as CFDictionary, &result)
    if s == errSecItemNotFound { return nil }
    guard s == errSecSuccess else { throw Problem("无法读取钥匙串（\(s)）。") }
    return result as? Data
  }
  static func put(_ name: String, _ data: Data) throws {
    let q = query(name)
    let attrs = [kSecValueData as String: data]
    var s = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
    if s == errSecItemNotFound {
      var add = q.merging(attrs) { $1 }
      add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      s = SecItemAdd(add as CFDictionary, nil)
    }
    guard s == errSecSuccess else { throw Problem("无法写入钥匙串（\(s)）。") }
  }
}
final class Database {
  private let db: OpaquePointer
  let folder: URL
  private var key: SymmetricKey?
  var encrypted: Bool { key != nil }
  private let lock = NSRecursiveLock()
  private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
  static let encoder = JSONEncoder()
  static let decoder = JSONDecoder()
  init(_ folder: URL, testKey: Data? = nil) throws {
    self.folder = folder
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    var handle: OpaquePointer?
    let rc = sqlite3_open_v2(
      folder.appendingPathComponent("ideas.sqlite").path, &handle,
      SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
    guard rc == SQLITE_OK, let handle else {
      if let handle { sqlite3_close(handle) }
      throw Problem("无法打开本地数据库。")
    }
    db = handle
    sqlite3_busy_timeout(db, 5000)
    do {
      try execute("PRAGMA journal_mode=WAL")
      try execute("PRAGMA synchronous=FULL")
      try execute("PRAGMA secure_delete=ON")
      var version = 0
      try rows("PRAGMA user_version") { version = Int(sqlite3_column_int($0, 0)) }
      guard version <= 2 else { throw Problem("数据库来自更新的版本，请升级拾念。") }
      if version < 1 {
        try transaction {
          try execute("CREATE TABLE records (id TEXT PRIMARY KEY, payload BLOB NOT NULL)")
          try execute("CREATE TABLE kv (id TEXT PRIMARY KEY, payload BLOB NOT NULL)")
          try execute("PRAGMA user_version=1")
        }
      }
      if version < 2 {
        try transaction {
          try execute("CREATE TABLE blobs (id TEXT PRIMARY KEY, payload BLOB NOT NULL)")
          try execute("CREATE TABLE flags (id TEXT PRIMARY KEY, payload BLOB NOT NULL)")
          try execute("PRAGMA user_version=2")
        }
      }
      if try raw("flags", "encrypted") == Data([1]) {
        guard let bytes = try testKey ?? Keyring.read("database-key"), bytes.count == 32 else {
          throw Problem("本机加密密钥不可用。请解锁钥匙串或在原设备导出备份。")
        }
        key = SymmetricKey(data: bytes)
      }
    } catch { throw error }
  }
  deinit { sqlite3_close(db) }
  func transaction<T>(_ block: () throws -> T) throws -> T {
    lock.lock()
    defer { lock.unlock() }
    try execute("BEGIN IMMEDIATE")
    do {
      let v = try block()
      try execute("COMMIT")
      return v
    } catch {
      try? execute("ROLLBACK")
      throw error
    }
  }
  private func rows(
    _ sql: String, _ id: String? = nil, _ data: Data? = nil, block: (OpaquePointer) throws -> Void
  ) throws {
    lock.lock()
    defer { lock.unlock() }
    var ptr: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &ptr, nil) == SQLITE_OK, let ptr else { throw error() }
    defer { sqlite3_finalize(ptr) }
    if let id {
      guard sqlite3_bind_text(ptr, 1, id, -1, transient) == SQLITE_OK else { throw error() }
    }
    if let data {
      let rc =
        data.isEmpty
        ? sqlite3_bind_zeroblob(ptr, 2, 0)
        : data.withUnsafeBytes {
          sqlite3_bind_blob64(ptr, 2, $0.baseAddress, UInt64(data.count), transient)
        }
      guard rc == SQLITE_OK else { throw error() }
    }
    while true {
      let rc = sqlite3_step(ptr)
      if rc == SQLITE_DONE { return }
      guard rc == SQLITE_ROW else { throw error() }
      try block(ptr)
    }
  }
  private func error() -> Problem { Problem("SQLite · " + String(cString: sqlite3_errmsg(db))) }
  func execute(_ sql: String) throws { try rows(sql) { _ in } }
  private func bytes(_ s: OpaquePointer, _ i: Int32) -> Data {
    guard let p = sqlite3_column_blob(s, i) else { return Data() }
    return Data(bytes: p, count: Int(sqlite3_column_bytes(s, i)))
  }
  private func raw(_ table: String, _ id: String) throws -> Data? {
    var out: Data?
    try rows("SELECT payload FROM \(table) WHERE id=?", id) { out = bytes($0, 0) }
    return out
  }
  private func putRaw(_ table: String, _ id: String, _ data: Data) throws {
    try rows(
      "INSERT INTO \(table)(id,payload) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload",
      id, data
    ) { _ in }
  }
  private func seal(_ d: Data, _ k: SymmetricKey?) throws -> Data {
    guard let k else { return d }
    return try AES.GCM.seal(d, using: k).combined!
  }
  private func open(_ d: Data, _ k: SymmetricKey?) throws -> Data {
    guard let k else { return d }
    return try AES.GCM.open(AES.GCM.SealedBox(combined: d), using: k)
  }
  func enableEncryption(testKey: Data? = nil) throws {
    lock.lock()
    defer { lock.unlock() }
    guard key == nil else { return }
    let data: Data
    if let testKey {
      data = testKey
    } else if let saved = try Keyring.read("database-key") {
      data = saved
    } else {
      data = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      try Keyring.put("database-key", data)
    }
    let new = SymmetricKey(data: data)
    try transaction {
      for table in ["records", "blobs", "kv"] {
        var ids: [String] = []
        try rows("SELECT id FROM \(table)") {
          ids.append(String(cString: sqlite3_column_text($0, 0)))
        }
        for id in ids { if let d = try raw(table, id) { try putRaw(table, id, seal(d, new)) } }
      }
      try putRaw("flags", "encrypted", Data([1]))
    }
    key = new
    try execute("PRAGMA wal_checkpoint(TRUNCATE)")
    try execute("VACUUM")
    try execute("PRAGMA wal_checkpoint(TRUNCATE)")
  }
  func save(_ item: Idea) throws {
    lock.lock()
    defer { lock.unlock() }
    try putRaw("records", item.id.uuidString, seal(JSONEncoder().encode(item), key))
  }
  func all() throws -> [Idea] {
    var out: [Idea] = []
    try rows("SELECT payload FROM records") {
      out.append(try JSONDecoder().decode(Idea.self, from: open(bytes($0, 0), key)))
    }
    return out
  }
  func set<T: Encodable>(_ id: String, _ value: T) throws {
    lock.lock()
    defer { lock.unlock() }
    try putRaw("kv", id, seal(JSONEncoder().encode(value), key))
  }
  func get<T: Decodable>(_ id: String, _ t: T.Type) throws -> T? {
    lock.lock()
    defer { lock.unlock() }
    guard let d = try raw("kv", id) else { return nil }
    return try JSONDecoder().decode(t, from: open(d, key))
  }
  func addBlob(_ d: Data) throws -> String {
    lock.lock()
    defer { lock.unlock() }
    let h = digest(d)
    if try !hasBlob(h) { try putRaw("blobs", h, seal(d, key)) }
    return h
  }
  func hasBlob(_ h: String) throws -> Bool {
    var yes = false
    try rows("SELECT 1 FROM blobs WHERE id=?", h) { _ in yes = true }
    return yes
  }
  func blob(_ hash: String) throws -> Data {
    lock.lock()
    defer { lock.unlock() }
    guard let d = try raw("blobs", hash) else { throw Problem("附件尚未到达或已丢失。") }
    let plain = try open(d, key)
    guard digest(plain) == hash else { throw Problem("附件校验失败。") }
    return plain
  }
  func compositions() throws -> [String: String] {
    var dict: [String: String] = [:]
    try rows("SELECT id,payload FROM kv WHERE id LIKE 'compose-%' OR id LIKE 'kind-%'") { row in
      let name = String(cString: sqlite3_column_text(row, 0))
      dict[name] = try JSONDecoder().decode(String.self, from: open(bytes(row, 1), key))
    }
    return dict
  }
  func snapshot(to url: URL) throws {
    lock.lock()
    defer { lock.unlock() }
    var target: OpaquePointer?
    guard sqlite3_open(url.path, &target) == SQLITE_OK, let target else { throw Problem("无法创建快照。") }
    defer { sqlite3_close(target) }
    guard let b = sqlite3_backup_init(target, "main", db, "main") else { throw error() }
    let rc = sqlite3_backup_step(b, -1)
    let end = sqlite3_backup_finish(b)
    guard rc == SQLITE_DONE && end == SQLITE_OK else { throw Problem("快照未完成（\(rc)）。") }
  }
}
