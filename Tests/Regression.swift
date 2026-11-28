import CoreGraphics
import CryptoKit
import Foundation

@main enum Regression {
  static var count = 0
  static func check(_ title: String, _ ok: @autoclosure () throws -> Bool) throws {
    guard try ok() else { throw Problem("FAILED " + title) }
    count += 1
    print("PASS \(count) · " + title)
  }
  static func main() throws {
    let root = try Exchange.temporary()
    defer { try? FileManager.default.removeItem(at: root) }
    func folder(_ n: String) -> URL { root.appendingPathComponent(n) }
    let a = try Database(folder("A"))
    let b = try Database(folder("B"))
    var note = Idea(title: "", body: "第一行灵感\n第二行内容")
    try check("首行自动标题", note.displayTitle == "第一行灵感")
    note.edit(title: "声音与数量", body: "记录孩子在轮流活动中的观察。")
    note.setStage(.thinking)
    note.entries.append(Entry(kind: "延伸思考", text: "一次只改变一个条件"))
    note.questions.append(Question(text: "换材料后仍能迁移吗？", method: "更换积木", reference: "书目"))
    note.actions.append(ActionItem(title: "下一节课验证"))
    note.tags = ["课堂观察"]
    let bytes = Data("shared attachment payload".utf8)
    let hash = try a.addBlob(bytes)
    note.assets = [Asset(name: "课堂记录.txt", hash: hash)]
    try a.save(note)
    try check("原文版本与状态轨迹", note.versions.first?.text == "第一行灵感\n第二行内容" && note.events.count == 2)
    try check(
      "深层搜索索引",
      ["一次只改变", "换材料", "课堂记录.txt", "下一节课", "书目", "课堂观察"].allSatisfy { note.searchText.contains($0) }
    )
    try check("附件内容寻址去重", try a.addBlob(bytes) == hash && a.blob(hash) == bytes)
    var draft = CaptureDraft()
    draft.body = "未保存草稿"
    draft.assets = note.assets
    try a.set("capture", draft)
    try check(
      "重开后恢复草稿与独立记录",
      try Database(folder("A")).get("capture", CaptureDraft.self) == draft && a.all().first == note)
    do {
      try a.transaction {
        try a.save(Idea(title: "回滚", body: "中断"))
        throw Problem("模拟中断")
      }
    } catch {}
    try check("事务中断回滚", try a.all().count == 1)
    try a.set("compose-" + note.id.uuidString, "待补充的思考草稿")
    let zip = folder("portable.zip")
    try Exchange.backup(a, to: zip)
    try check(
      "完整 ZIP 备份恢复",
      try Exchange.restore(b, from: zip) == 1 && b.all().first == note && b.blob(hash) == bytes
        && b.get("capture", CaptureDraft.self) == draft)
    try check("ZIP 恢复深度思考草稿", try b.get("compose-" + note.id.uuidString, String.self) == "待补充的思考草稿")
    try check("重复恢复幂等", try Exchange.restore(b, from: zip) == 0 && b.all().count == 1)
    let shared = folder("OneDrive")
    let remote = try Database(folder("C"))
    _ = try Exchange.sync(a, folder: shared)
    _ = try Exchange.sync(remote, folder: shared)
    try check("跨库同步记录与附件", try remote.all().first == note && remote.blob(hash) == bytes)
    var left = note
    var right = note
    left.edit(title: "设备 A", body: "A 的独立编辑")
    left.advance()
    right.edit(title: "设备 B", body: "B 的独立编辑")
    right.advance()
    try a.save(left)
    try remote.save(right)
    _ = try Exchange.sync(a, folder: shared)
    _ = try Exchange.sync(remote, folder: shared)
    _ = try Exchange.sync(a, folder: shared)
    _ = try Exchange.sync(remote, folder: shared)
    let ac = try a.all()
    let rc = try remote.all()
    try check(
      "离线分支冲突两边内容保留且副本标识收敛",
      ac.count == 2 && Set(ac.map(\.body)) == Set([left.body, right.body])
        && Set(ac.map(\.id)) == Set(rc.map(\.id)))
    _ = try Exchange.sync(a, folder: shared)
    try check("重复同步没有重复条目", try a.all().count == 2)
    var gone = (try a.all())[0]
    gone.deleted = true
    gone.advance()
    try a.save(gone)
    _ = try Exchange.sync(a, folder: shared)
    _ = try Exchange.sync(remote, folder: shared)
    try check(
      "废纸篓状态传播且共享附件可恢复",
      try remote.all().first { $0.id == gone.id }?.deleted == true && remote.blob(hash) == bytes)
    let bad = folder("bad")
    try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
    try Data("bad".utf8).write(to: bad.appendingPathComponent("unapproved.txt"))
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    p.arguments = ["-c", "-k", "--norsrc", bad.path, folder("bad.zip").path]
    try p.run()
    p.waitUntilExit()
    var rejected = false
    do { _ = try Exchange.restore(b, from: folder("bad.zip")) } catch { rejected = true }
    try check("备份拒绝非白名单条目并保留原库", rejected && (try b.all().count) == 1)
    let corrupted = folder("corrupted")
    try FileManager.default.createDirectory(at: corrupted, withIntermediateDirectories: true)
    guard ib_extract(zip.path, corrupted.path) == 0 else { throw Problem("测试备份解包失败") }
    try Data("invalid".utf8).write(to: corrupted.appendingPathComponent(hash))
    let corruptZip = folder("corrupt.zip")
    let cp = Process()
    cp.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    cp.arguments = ["-c", "-k", "--norsrc", corrupted.path, corruptZip.path]
    try cp.run()
    cp.waitUntilExit()
    rejected = false
    do { _ = try Exchange.restore(b, from: corruptZip) } catch { rejected = true }
    try check(
      "损坏附件的备份整笔拒绝，原始记录与文件可读",
      rejected && (try b.blob(hash)) == bytes && (try b.all().first) == note)
    let key = Data(repeating: 0x42, count: 32)
    try b.enableEncryption(testKey: key)
    let locked = try Database(folder("B"), testKey: key)
    try check(
      "加密后重开记录、草稿与附件",
      try locked.all().first == note && locked.blob(hash) == bytes
        && locked.get("capture", CaptureDraft.self) == draft)
    let binary = try Data(contentsOf: folder("B/ideas.sqlite"))
    try check(
      "密文数据库未包含测试正文或附件明文",
      binary.range(of: Data(note.body.utf8)) == nil && binary.range(of: bytes) == nil)
    let wrong = try Database(folder("B"), testKey: Data(repeating: 5, count: 32))
    rejected = false
    do { _ = try wrong.all() } catch { rejected = true }
    try check("错误密钥无法打开加密记录", rejected)
    try locked.execute("UPDATE blobs SET payload=zeroblob(48)")
    rejected = false
    do { _ = try locked.blob(hash) } catch { rejected = true }
    try check("篡改后的附件认证失败", rejected)
    let vault = try Database(folder("perf"))
    var t = Date()
    try vault.transaction {
      for i in 0..<10000 {
        var n = Idea(title: "笔记 \(i)", body: "嵌入式课堂笔记 \(i)")
        n.tags = ["测试"]
        if i == 7777 { n.entries = [Entry(kind: "结论", text: "独特同步词")] }
        try vault.save(n)
      }
    }
    let write = Date().timeIntervalSince(t)
    t = Date()
    let all = try vault.all()
    let index = all.map(\.searchText)
    let load = Date().timeIntervalSince(t)
    t = Date()
    let matches = index.filter { $0.contains("独特同步词") }
    let search = Date().timeIntervalSince(t)
    try check("一万条数据读取与思考词检索", all.count == 10000 && matches.count == 1)
    print(
      String(
        format: "10k synthetic records: write %.2f s, read+index %.2f s, query %.3f s", write, load,
        search))
    let snap = folder("snapshot")
    try FileManager.default.createDirectory(at: snap, withIntermediateDirectories: true)
    try vault.snapshot(to: snap.appendingPathComponent("ideas.sqlite"))
    try check("数据库一致性快照恢复", try Database(snap).all().count == 10000)
    let migr = try Database(folder("migration"))
    try migr.execute("DROP TABLE blobs")
    try migr.execute("DROP TABLE flags")
    try migr.execute("PRAGMA user_version=1")
    let upgraded = try Database(folder("migration"))
    try check("v1 自动迁移到 v2", try upgraded.addBlob(bytes) == hash)
    let html = String(
      cString: ib_markdown("| A | B |\n|---|---|\n| 1 | 2 |\n\n<script>alert(1)</script>")!)
    try check("表格渲染且未执行原始 HTML", html.contains("<table>") && !html.contains("<script>"))
    print("ALL \(count) CHECKS PASSED")
  }
}
