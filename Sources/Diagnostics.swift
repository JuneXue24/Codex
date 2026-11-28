import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

// Runs through the same Workspace operations used by the native views, with an isolated database.
enum Diagnostics {
  static func run() throws {
    let root = try Exchange.temporary()
    defer { try? FileManager.default.removeItem(at: root) }
    var preferences: [String: Any] = ["spotlight": false]
    for kind in ["每日", "回顾", "搁置", "验证", "截止", "行动"] { preferences["notify-" + kind] = false }
    UserDefaults.standard.setVolatileDomain(preferences, forName: UserDefaults.argumentDomain)
    let db = try Database(root)
    let s = Workspace(db: db)
    try s.load()
    func check(_ ok: Bool, _ label: String) throws {
      if !ok { throw Problem(label) }
      print("PASS · " + label)
    }
    var draft = CaptureDraft()
    draft.body = "课堂上的等待时间\n观察孩子怎样发起下一轮。"
    draft.tags = "课堂,复盘"
    s.setDraft(draft)
    try check(s.saveCapture(), "快速记录与落库")
    let id = s.items[0].id
    try check(s.visible().first?.id == id && s.draft == CaptureDraft(), "收件箱与草稿清理")
    _ = s.change(id) { v in
      v.edit(title: "轮流发起", body: "先给孩子等待时间")
      v.setStage(.thinking)
      v.entries.append(Entry(kind: "延伸思考", text: "保留轮流角色的线索"))
      v.entries.append(Entry(kind: "阶段结论", text: "减少提示"))
      v.questions.append(Question(text: "角色线索是否有效？"))
      v.actions.append(ActionItem(title: "记录主动发起", progress: 40))
    }
    s.navigate(.thinking)
    s.query = "角色 线索"
    try check(s.visible().count == 1, "全文检索与生命周期筛选")
    s.filter.tags = "课堂 复盘"
    try check(s.visible().count == 1, "标签交集")
    var second = Idea(title: "轮流规则", body: "第二个想法")
    second.edges = [Edge(target: id, kind: "支撑关系")]
    try s.persist(second)
    try check(s.related(id).count == 1 && s.related(second.id).count == 1, "双向关系")
    let first = s.draw(s.active, minutes: 15)
    let next = s.draw(s.active, minutes: 15)
    try check(first?.id != next?.id, "随机回顾短期去重")
    s.startFocus(id, minutes: 5)
    try check(
      s.focusID == id && s.stopFocus() && s.items.first { $0.id == id }?.sessions.count == 1,
      "专注开始与结算")
    let value = s.items.first { $0.id == id }!
    let md = markdown(value, all: s.items, opt: ExportOptions())
    try check(
      ["原文历史", "角色线索是否有效", "记录主动发起", "减少提示", "轮流规则"].allSatisfy { md.contains($0) },
      "Markdown 导出完整思考链")
    let rich = try htmlContent(
      "## 标题\n\n| A | B |\n|---|---|\n|1|2|\n\n$$x^2$$\n\n\u{60}\u{60}\u{60}mermaid\nflowchart TD\nA[捕捉] --> B[思考]\n\u{60}\u{60}\u{60}",
      [], db)
    try check(
      ["<table>", "<math", "<svg", "<msup>"].allSatisfy { rich.contains($0) }, "离线表格、公式与流程图渲染")
    let file = root.appendingPathComponent("原始.txt")
    try Data("附件".utf8).write(to: file)
    s.importFiles([file], to: id)
    try FileManager.default.removeItem(at: file)
    let asset = s.items.first { $0.id == id }!.assets[0]
    try check(try db.blob(asset.hash) == Data("附件".utf8), "移除外部源文件后附件仍可读取")
    _ = s.change(id) { $0.deleted = true }
    s.navigate(.trash)
    try check(s.visible().count == 1, "软删除与废纸篓")
    _ = s.change(id) { $0.deleted = false }
    s.navigate(.all)
    let reopened = Workspace(db: try Database(root))
    try reopened.load()
    try check(
      reopened.items.count == 2 && reopened.items.first { $0.id == id }?.versions.count == 1,
      "重启后还原版本、关联和行动")
    var catalog = s.config
    catalog.categories.append(Category(name: "新主题", emoji: "💡", color: "39766A"))
    s.saveConfig(catalog)
    let folder = root.appendingPathComponent("cloud")
    let mirror = try Database(root.appendingPathComponent("mirror"))
    _ = try Exchange.sync(db, folder: folder)
    _ = try Exchange.sync(mirror, folder: folder)
    try check(
      try mirror.get("config", LibraryConfig.self)?.categories.contains { $0.name == "新主题" }
        == true, "跨目录同步自定义分类")
    let raster = CGContext(
      data: nil, width: 100, height: 72, bitsPerComponent: 8, bytesPerRow: 400,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    raster.setFillColor(CGColor(red: 0, green: 0.6, blue: 0.2, alpha: 1))
    raster.fill(CGRect(x: 0, y: 0, width: 100, height: 72))
    let imageBytes = NSMutableData()
    let imageDest = CGImageDestinationCreateWithData(
      imageBytes, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(imageDest, raster.makeImage()!, nil)
    CGImageDestinationFinalize(imageDest)
    let picture = Asset(name: "照片.png", hash: try db.addBlob(imageBytes as Data))
    let pdf = root.appendingPathComponent("pagination.pdf")
    let longTable = String(repeating: "| 演示内容 | 一段需要自动换行的中文说明，与长表格一起跨页。 |\n", count: 100)
    let sample =
      "# 拾念分页测试\n\n![照片](asset:" + picture.hash + ")\n\n| 项目 | 记录 |\n|---|---|\n" + longTable
      + "\nFINAL-MARKER"
    let pages = try PDFDocumentWriter.write(markdown: sample, assets: [picture], db: db, to: pdf)
    let doc = PDFDocument(url: pdf)
    try check(
      (2...12).contains(pages) && doc?.pageCount == pages
        && doc?.page(at: pages - 1)?.string?.contains("FINAL-MARKER") == true, "A4 长表跨页与末尾正文完整")
    let pdfData = try Data(contentsOf: pdf)
    try check(
      pdfData.range(of: Data("/Subtype /Image".utf8)) != nil && pdfData.count < 2_000_000,
      "PDF 嵌入图片且输出大小有界")
    print("WORKSPACE_CHECKS_PASSED")
  }
}
