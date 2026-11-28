import CryptoKit
import Foundation

struct BundleManifest: Codable {
  var format = 1
  var records: [Idea]
  var config: LibraryConfig
  var draft: CaptureDraft
  var compositions: [String: String]?
  var layout: [String: CGPoint]?
}
enum Exchange {
  static let fm = FileManager.default
  static func temporary() throws -> URL {
    let d = fm.temporaryDirectory.appendingPathComponent(
      "IdeaBox-" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(
      at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return d
  }
  static func backup(_ db: Database, to output: URL) throws {
    let tmp = try temporary()
    defer { try? fm.removeItem(at: tmp) }
    let dir = tmp.appendingPathComponent("content")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try db.transaction {
      let records = try db.all()
      let draft = try db.get("capture", CaptureDraft.self) ?? CaptureDraft()
      let m = BundleManifest(
        records: records, config: try db.get("config", LibraryConfig.self) ?? LibraryConfig(),
        draft: draft, compositions: try db.compositions(),
        layout: try db.get("graphPositions", [String: CGPoint].self))
      try JSONEncoder().encode(m).write(to: dir.appendingPathComponent("manifest.json"))
      for h in Set((records.flatMap(\.assets) + draft.assets).map(\.hash)) {
        try db.blob(h).write(to: dir.appendingPathComponent(h))
      }
    }
    let archive = tmp.appendingPathComponent("archive.zip")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    p.arguments = ["-c", "-k", "--norsrc", "--noextattr", dir.path, archive.path]
    try p.run()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw Problem("备份压缩失败。") }
    try Data(contentsOf: archive, options: .mappedIfSafe).write(to: output, options: .atomic)
  }
  static func restore(_ db: Database, from file: URL) throws -> Int {
    let tmp = try temporary()
    defer { try? fm.removeItem(at: tmp) }
    guard ib_extract(file.path, tmp.path) == 0 else { throw Problem("备份结构无效、超过容量限制或包含不安全的路径。") }
    let m = try JSONDecoder().decode(
      BundleManifest.self, from: Data(contentsOf: tmp.appendingPathComponent("manifest.json")))
    guard m.format == 1, Set(m.records.map(\.id)).count == m.records.count else {
      throw Problem("不支持的备份格式或存在重复记录。")
    }
    return try db.transaction {
      for h in Set((m.records.flatMap(\.assets) + m.draft.assets).map(\.hash)) {
        guard validHash(h) else { throw Problem("附件名称无效。") }
        let data = try Data(contentsOf: tmp.appendingPathComponent(h), options: .mappedIfSafe)
        guard digest(data) == h else { throw Problem("备份附件校验失败。") }
        _ = try db.addBlob(data)
      }
      let count = try merge(m.records, db: db)
      if let layout = m.layout {
        let existing = try db.get("graphPositions", [String: CGPoint].self) ?? [:]
        try db.set("graphPositions", existing.merging(layout) { original, _ in original })
      }
      for (key, value) in m.compositions ?? [:]
      where key.hasPrefix("compose-") || key.hasPrefix("kind-") {
        let existing = try db.get(key, String.self) ?? ""
        if existing.isEmpty {
          try db.set(key, value)
        } else if key.hasPrefix("compose-") && !value.isEmpty && value != existing
          && !existing.contains(value)
        {
          try db.set(key, existing + "\n\n—— 备份中的草稿 ——\n" + value)
        }
      }
      var c = try db.get("config", LibraryConfig.self) ?? m.config
      for cat in m.config.categories where !c.categories.contains(where: { $0.name == cat.name }) {
        c.categories.append(cat)
      }
      for t in m.config.templates where !c.templates.contains(where: { $0.id == t.id }) {
        c.templates.append(t)
      }
      try db.set("config", c)
      let old = try db.get("capture", CaptureDraft.self) ?? CaptureDraft()
      if old == CaptureDraft() {
        try db.set("capture", m.draft)
      } else if m.draft != old && m.draft != CaptureDraft() {
        var draftIdea = Idea(title: m.draft.title, body: m.draft.body)
        draftIdea.category = m.draft.category
        draftIdea.tags = m.draft.tags.tagList
        draftIdea.source = m.draft.source
        draftIdea.assets = m.draft.assets
        draftIdea.id = stableID("draft-" + digest(try JSONEncoder.sorted.encode(m.draft)))
        draftIdea.revision = draftIdea.id
        _ = try merge([draftIdea], db: db)
      }
      return count
    }
  }
  static func validHash(_ h: String) -> Bool {
    h.utf8.count == 64 && h.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }
  static func stableID(_ s: String) -> UUID {
    let b = Array(SHA256.hash(data: Data(s.utf8)).prefix(16))
    return UUID(
      uuid: (
        b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13],
        b[14], b[15]
      ))
  }
  static func merge(_ items: [Idea], db: Database) throws -> Int {
    var local = Dictionary(uniqueKeysWithValues: try db.all().map { ($0.id, $0) })
    var count = 0
    for incoming in items.sorted(by: { $0.ancestors.count < $1.ancestors.count }) {
      guard let prior = local[incoming.id] else {
        try db.save(incoming)
        local[incoming.id] = incoming
        count += 1
        continue
      }
      if prior.revision == incoming.revision || prior.ancestors.contains(incoming.revision) {
        continue
      }
      if incoming.ancestors.contains(prior.revision) {
        try db.save(incoming)
        local[incoming.id] = incoming
        count += 1
        continue
      }
      let winner = prior.revision.uuidString > incoming.revision.uuidString ? prior : incoming
      let other = winner.revision == prior.revision ? incoming : prior
      var copy = other
      copy.id = stableID(other.id.uuidString + other.revision.uuidString)
      copy.title = "冲突副本 · " + other.displayTitle
      if local[copy.id] == nil {
        copy.edges.append(Edge(target: other.id, kind: "同步冲突"))
        try db.save(copy)
        local[copy.id] = copy
        count += 1
      }
      if prior.revision != winner.revision {
        try db.save(winner)
        local[winner.id] = winner
        count += 1
      }
    }
    return count
  }
  static func syncCatalog(_ db: Database, root: URL) throws -> Int {
    let dir = root.appendingPathComponent("catalog")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    if let c = try db.get("config", LibraryConfig.self), let rev = c.revision {
      let file = dir.appendingPathComponent(rev.uuidString + ".json")
      if !fm.fileExists(atPath: file.path) {
        try JSONEncoder().encode(c).write(to: file, options: .atomic)
      }
    }
    let files = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter {
      $0.pathExtension == "json"
    }
    return try db.transaction {
      var c = try db.get("config", LibraryConfig.self) ?? LibraryConfig()
      let seen = Set((c.ancestors ?? []) + [c.revision].compactMap { $0 })
      var candidates: [LibraryConfig] = []
      for url in files {
        guard let key = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
          !seen.contains(key)
        else { continue }
        let incoming = try JSONDecoder().decode(LibraryConfig.self, from: Data(contentsOf: url))
        guard incoming.revision == key else { throw Problem("同步目录中的分类版本无效。") }
        candidates.append(incoming)
      }
      var changed = false
      for next in candidates.sorted(by: { ($0.ancestors ?? []).count < ($1.ancestors ?? []).count })
      {
        guard let revision = next.revision else { continue }
        if c.revision == revision || c.ancestors?.contains(revision) == true { continue }
        if c.revision == nil || next.ancestors?.contains(c.revision!) == true {
          c = next
          changed = true
          continue
        }
        let parents = Set((next.ancestors ?? []) + (c.ancestors ?? []) + [c.revision!, revision])
          .sorted { $0.uuidString < $1.uuidString }
        let chooseLocal = c.revision!.uuidString > revision.uuidString
        var winner = chooseLocal ? c : next
        let other = chooseLocal ? next : c
        for cat in other.categories
        where !winner.categories.contains(where: { $0.name == cat.name || $0.id == cat.id }) {
          winner.categories.append(cat)
        }
        for t in other.templates
        where !winner.templates.contains(where: {
          $0.name == t.name && $0.questions == t.questions || $0.id == t.id
        }) { winner.templates.append(t) }
        winner.ancestors = parents
        winner.revision = stableID("catalog" + parents.map(\.uuidString).joined())
        c = winner
        changed = true
      }
      if changed { try db.set("config", c) }
      return changed ? 1 : 0
    }
  }
  static func sync(_ db: Database, folder: URL) throws -> Int {
    let root = folder.appendingPathComponent("IdeaBox-Sync-v1")
    let records = root.appendingPathComponent("records")
    let assets = root.appendingPathComponent("assets")
    for d in [records, assets] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
    let local = try db.all()
    for v in local {
      let dest = records.appendingPathComponent(
        v.id.uuidString + "_" + v.revision.uuidString + ".json")
      for a in v.assets {
        guard validHash(a.hash) else { throw Problem("附件指纹无效。") }
        let file = assets.appendingPathComponent(a.hash)
        if !fm.fileExists(atPath: file.path) {
          try db.blob(a.hash).write(to: file, options: .atomic)
        }
      }
      if !fm.fileExists(atPath: dest.path) {
        try JSONEncoder().encode(v).write(to: dest, options: .atomic)
      }
    }
    let urls = try fm.contentsOfDirectory(
      at: records, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    let known = Set(
      local.flatMap { v in
        ([v.revision] + v.ancestors).map { v.id.uuidString + "_" + $0.uuidString + ".json" }
      })
    var changes: [Idea] = []
    for url in urls where url.pathExtension == "json" && !known.contains(url.lastPathComponent) {
      let item = try JSONDecoder().decode(Idea.self, from: Data(contentsOf: url))
      for a in item.assets {
        guard validHash(a.hash) else { throw Problem("同步附件指纹无效。") }
        if try !db.hasBlob(a.hash) {
          let bytes = try Data(contentsOf: assets.appendingPathComponent(a.hash))
          guard digest(bytes) == a.hash else { throw Problem("同步附件尚未完整下载，请稍后重试。") }
          _ = try db.addBlob(bytes)
        }
      }
      changes.append(item)
    }
    let catalogCount = try syncCatalog(db, root: root)
    if changes.isEmpty { return catalogCount }
    return try db.transaction { try merge(changes, db: db) } + catalogCount
  }
}
extension JSONEncoder {
  static var sorted: JSONEncoder {
    let e = JSONEncoder()
    e.outputFormatting = .sortedKeys
    return e
  }
}
