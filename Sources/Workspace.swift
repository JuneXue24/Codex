import AppKit
import SwiftUI
import UniformTypeIdentifiers

let appTitle = "拾念 · IdeaBox"
let fm = FileManager.default
enum Route: String, CaseIterable {
  case today = "今日仪表盘"
  case inbox = "灵感收件箱"
  case all = "全部灵感"
  case waiting = "待思考"
  case thinking = "思考中"
  case verify = "待验证"
  case starred = "重要灵感"
  case review = "随机回顾"
  case projects = "项目与行动"
  case graph = "知识图谱"
  case calendar = "日历与时间轴"
  case archive = "已归档"
  case trash = "废纸篓"
  case category = "分类"
  var icon: String {
    switch self {
    case .today: return "sun.max"
    case .inbox: return "tray"
    case .all: return "square.stack.3d.up"
    case .waiting: return "hourglass"
    case .thinking: return "brain"
    case .verify: return "flask"
    case .starred: return "star"
    case .review: return "shuffle"
    case .projects: return "flag"
    case .graph: return "point.3.connected.trianglepath.dotted"
    case .calendar: return "calendar"
    case .archive: return "archivebox"
    case .trash: return "trash"
    case .category: return "folder"
    }
  }
}
struct Filters {
  var category = "", tags = "", stage = "", attachments = false, linked = false, important = false,
    useDates = false
  var start = Calendar.current.date(byAdding: .month, value: -1, to: Date())!, end = Date()
  var active: Bool {
    !category.isEmpty || !tags.isEmpty || !stage.isEmpty || attachments || linked || important
      || useDates
  }
}
final class Workspace: ObservableObject {
  let db: Database
  @Published var items: [Idea] = []
  @Published var config = LibraryConfig()
  @Published var route: Route = .inbox
  @Published var selected: UUID?
  @Published var category = ""
  @Published var query = ""
  @Published var filter = Filters()
  @Published var sort = "最近创建"
  @Published var compact = false
  @Published var left = true
  @Published var middle = true
  @Published var immersive = false
  @Published var detailTab = "思考"
  @Published var settings = false
  @Published var sheet: String?
  @Published var notice: String?
  @Published var draft = CaptureDraft()
  @Published var recent: [UUID] = []
  @Published var syncing = false
  @Published var syncStatus = "尚未同步"
  @Published var locked = false
  @Published var loading = true
  @Published var focusID: UUID?
  @Published var focusStart: Date?
  @Published var focusMinutes = 15
  private(set) var index: [UUID: String] = [:]
  var capture: () -> Void = {}, showMain: () -> Void = {}, closeCapture: () -> Void = {},
    setupHotKey: () -> Void = {}, refreshMenu: () -> Void = {}, lockWindows: () -> Void = {}
  var active: [Idea] { items.filter { !$0.deleted && $0.stage != .archived } }
  var current: Idea? { selected.flatMap { id in items.first { $0.id == id } } }
  init(db: Database) { self.db = db }
  func load() throws {
    items = try db.all()
    index = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.searchText) })
    config = try db.get("config", LibraryConfig.self) ?? LibraryConfig()
    draft = try db.get("capture", CaptureDraft.self) ?? CaptureDraft()
    focusID = try db.get("focusID", UUID?.self) ?? nil
    focusStart = try db.get("focusStart", Date?.self) ?? nil
    focusMinutes = try db.get("focusMinutes", Int.self) ?? 15
    loading = false
    refreshMenu()
  }
  func report(_ error: Error) {
    notice = error.localizedDescription
    if NSApp.keyWindow == nil { showMain() }
  }
  @discardableResult func attempt(_ block: () throws -> Void) -> Bool {
    do {
      try block()
      return true
    } catch {
      report(error)
      return false
    }
  }
  func persist(_ v: Idea) throws {
    try db.save(v)
    SystemBridge.spotlight(v)
    index[v.id] = v.searchText
    if let i = items.firstIndex(where: { $0.id == v.id }) {
      items[i] = v
    } else {
      items.insert(v, at: 0)
    }
    refreshMenu()
  }
  @discardableResult func change(_ id: UUID, _ fn: (inout Idea) -> Void) -> Bool {
    guard var v = items.first(where: { $0.id == id }) else { return false }
    let before = v
    fn(&v)
    if before == v { return true }
    v.advance()
    let ok = attempt { try persist(v) }
    if ok
      && (v.actions != before.actions || v.questions != before.questions
        || v.deleted != before.deleted || v.stage != before.stage
        || v.reviewDate != before.reviewDate)
    {
      if ["每日", "回顾", "搁置", "验证", "截止", "行动"].contains(where: {
        UserDefaults.standard.bool(forKey: "notify-" + $0)
      }) {
        SystemBridge.refreshNotifications(self)
      }
    }
    return ok
  }
  func saveConfig(_ value: LibraryConfig) {
    var c = value
    c.advance()
    if attempt({ try db.set("config", c) }) { config = c }
  }
  func setDraft(_ d: CaptureDraft) { if attempt({ try db.set("capture", d) }) { draft = d } }
  func saveCapture() -> Bool {
    let d = draft
    guard !d.body.trim.isEmpty || !d.assets.isEmpty else { return false }
    var v = Idea(title: d.title, body: d.body.trim.isEmpty ? (d.assets.first?.name ?? "") : d.body)
    v.category = d.category
    v.tags = d.tags.tagList
    v.assets = d.assets
    v.source = d.source
    v.record("灵感产生", v.displayTitle)
    let ok = attempt {
      try db.transaction {
        try db.save(v)
        try db.set("capture", CaptureDraft())
      }
    }
    if ok {
      SystemBridge.spotlight(v)
      items.insert(v, at: 0)
      index[v.id] = v.searchText
      draft = CaptureDraft()
      selected = v.id
      refreshMenu()
    }
    return ok
  }
  func navigate(_ r: Route, cat: String = "") {
    route = r
    category = cat
    query = ""
    filter = Filters()
    immersive = false
    selected = nil
    middle = true
  }
  func open(_ id: UUID) {
    guard let idea = items.first(where: { $0.id == id }) else { return }
    navigate(idea.deleted ? .trash : (idea.stage == .archived ? .archive : .all))
    selected = id
    detailTab = "思考"
    showMain()
  }
  func related(_ id: UUID) -> [(UUID, String)] {
    let outgoing =
      items.first { $0.id == id }?.edges.compactMap { e in
        items.contains(where: { $0.id == e.target && !$0.deleted }) ? (e.target, e.kind) : nil
      } ?? []
    return outgoing
      + items.filter { !$0.deleted && $0.id != id }.flatMap { v in
        v.edges.filter { $0.target == id }.map { (v.id, $0.kind + " ↩") }
      }
  }
  func visible() -> [Idea] {
    let words = query.folded.split(whereSeparator: { $0.isWhitespace })
    let tags = Set(filter.tags.tagList)
    let linkedIDs =
      filter.linked
      ? Set(items.filter { !$0.deleted }.flatMap { i in i.edges.flatMap { [i.id, $0.target] } })
      : []
    return items.filter { v in
      if route == .trash { if !v.deleted { return false } } else if v.deleted { return false }
      switch route {
      case .inbox: if v.stage != .new { return false }
      case .waiting: if v.stage != .waiting { return false }
      case .thinking: if v.stage != .thinking { return false }
      case .verify:
        if v.stage != .verify && !v.questions.contains(where: { $0.status == "待验证" }) {
          return false
        }
      case .starred: if !v.important || v.stage == .archived { return false }
      case .archive: if v.stage != .archived { return false }
      case .category: if v.category != category { return false }
      default: break
      }
      if !filter.category.isEmpty && v.category != filter.category { return false }
      if !filter.stage.isEmpty && v.stage.rawValue != filter.stage { return false }
      if filter.important && !v.important || filter.attachments && v.assets.isEmpty
        || filter.linked && !linkedIDs.contains(v.id)
      {
        return false
      }
      if !tags.isSubset(of: Set(v.tags)) { return false }
      if filter.useDates
        && (v.created < Calendar.current.startOfDay(for: filter.start)
          || v.created >= dayEnd(filter.end))
      {
        return false
      }
      let text = index[v.id] ?? ""
      return words.allSatisfy { text.contains($0) }
    }.sorted { a, b in
      if sort == "重要优先" && a.important != b.important { return a.important }
      return sort == "最近编辑" ? a.modified > b.modified : a.created > b.created
    }
  }
  func draw(_ pool: [Idea], minutes: Int?) -> Idea? {
    let fresh = pool.filter { !recent.contains($0.id) }
    let candidates = fresh.isEmpty ? pool.filter { $0.id != recent.last } : fresh
    let choices = candidates.isEmpty ? pool : candidates
    guard !choices.isEmpty else { return nil }
    let weights = choices.map { rank($0, minutes: minutes) }
    var target = Double.random(in: 0..<weights.reduce(0, +))
    var pick = choices.last!
    for (v, w) in zip(choices, weights) {
      target -= w
      if target < 0 {
        pick = v
        break
      }
    }
    recent = Array((recent + [pick.id]).suffix(8))
    _ = change(pick.id) { $0.lastReview = Date() }
    return pick
  }
  func startFocus(_ id: UUID, minutes: Int) {
    if focusID != nil && !stopFocus() { return }
    let now = Date()
    if attempt({
      try db.transaction {
        try db.set("focusID", id)
        try db.set("focusStart", now)
        try db.set("focusMinutes", minutes)
      }
    }) {
      focusID = id
      focusStart = now
      focusMinutes = minutes
      _ = change(id) {
        $0.setStage(.thinking)
        $0.lastReview = now
      }
    }
  }
  @discardableResult func stopFocus() -> Bool {
    guard let id = focusID, let start = focusStart, var v = items.first(where: { $0.id == id })
    else { return true }
    let sec = max(0, Int(Date().timeIntervalSince(start)))
    v.sessions.append(Session(date: start, seconds: sec))
    v.record("专注结束", "\(sec / 60) 分 \(sec % 60) 秒")
    v.advance()
    let ok = attempt {
      try db.transaction {
        try db.save(v)
        try db.set("focusID", Optional<UUID>.none)
        try db.set("focusStart", Optional<Date>.none)
      }
    }
    if ok {
      focusID = nil
      focusStart = nil
      if let i = items.firstIndex(where: { $0.id == id }) { items[i] = v }
    }
    return ok
  }
  func importFiles(_ urls: [URL], to id: UUID? = nil) {
    var assets: [Asset] = []
    if attempt({
      for url in urls {
        let meta = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard meta.isRegularFile == true, (meta.fileSize ?? 0) <= 256 * 1024 * 1024 else {
          throw Problem("请选择不超过 256 MB 的单个文件。")
        }
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        assets.append(Asset(name: url.lastPathComponent, hash: try db.addBlob(bytes)))
      }
    }) {
      if let id {
        _ = change(id) { $0.assets += assets }
      } else {
        var d = draft
        d.assets += assets
        setDraft(d)
      }
    }
  }
  func paste(to id: UUID? = nil) {
    let board = NSPasteboard.general
    if let urls = board.readObjects(
      forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty
    {
      importFiles(urls, to: id)
      return
    }
    if let image = NSImage(pasteboard: board), let data = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: data),
      let png = rep.representation(using: .png, properties: [:])
    {
      _ = attempt {
        let a = Asset(name: "剪贴板图片.png", hash: try db.addBlob(png))
        if let id {
          _ = change(id) { $0.assets.append(a) }
        } else {
          var d = draft
          d.assets.append(a)
          setDraft(d)
        }
      }
      return
    }
    if let s = board.string(forType: .string) {
      if let id {
        _ = change(id) { $0.entries.append(Entry(kind: "延伸思考", text: s)) }
      } else {
        var d = draft
        d.body += (d.body.isEmpty ? "" : "\n") + s
        setDraft(d)
      }
    }
  }
  func syncFolder(_ url: URL) {
    guard !syncing else { return }
    syncing = true
    syncStatus = "正在同步…"
    DispatchQueue.global(qos: .utility).async {
      do {
        let n = try Exchange.sync(self.db, folder: url)
        DispatchQueue.main.async {
          self.syncing = false
          self.syncStatus = "\(Date().formatted(date:.omitted,time:.shortened)) 已同步 · 接收 \(n) 条"
          if n > 0 { _ = self.attempt { try self.load() } }
        }
      } catch {
        DispatchQueue.main.async {
          self.syncing = false
          self.syncStatus = "同步失败 · " + error.localizedDescription
        }
      }
    }
  }
}
func dayEnd(_ date: Date) -> Date {
  Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: date))!
}
func openFiles(multiple: Bool = true, folders: Bool = false, types: [UTType] = []) -> [URL] {
  let p = NSOpenPanel()
  p.allowsMultipleSelection = multiple
  p.canChooseDirectories = folders
  p.canChooseFiles = !folders
  if !types.isEmpty { p.allowedContentTypes = types }
  return p.runModal() == .OK ? p.urls : []
}
func saveURL(_ name: String, _ type: UTType) -> URL? {
  let p = NSSavePanel()
  p.isExtensionHidden = false
  p.nameFieldStringValue = name
  p.allowedContentTypes = [type]
  return p.runModal() == .OK ? p.url : nil
}
func confirm(_ title: String, _ message: String, _ label: String) -> Bool {
  let a = NSAlert()
  a.messageText = title
  a.informativeText = message
  a.addButton(withTitle: label)
  a.addButton(withTitle: "取消")
  return a.runModal() == .alertFirstButtonReturn
}
