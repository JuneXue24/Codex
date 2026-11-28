import SwiftUI
import UniformTypeIdentifiers
import WebKit

func esc(_ s: String) -> String {
  s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
    .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
}
func renderMD(_ s: String) -> String {
  guard let p = ib_markdown(s) else { return esc(s) }
  defer { free(p) }
  return String(cString: p)
}
let css = """
  :root{color-scheme:light dark}*{box-sizing:border-box}html,body{margin:0;padding:0;background:transparent}body{font:14px/1.65 -apple-system,BlinkMacSystemFont,sans-serif;color:#293a30;overflow-wrap:anywhere}p{margin:0 0 .65em}p:last-child{margin:0}h1,h2,h3{font-family:Georgia,serif;line-height:1.35}blockquote{border-left:3px solid #82a487;color:#66806a;margin:.6em 0;padding-left:12px}pre{padding:10px;background:#e9eee6;border-radius:7px;white-space:pre-wrap;word-break:break-word}code{font:12px/1.6 Menlo,monospace}table{width:100%;border-collapse:collapse;table-layout:fixed}th,td{border:1px solid #b6c4b9;padding:5px;text-align:left;overflow-wrap:anywhere}img,svg{max-width:100%;height:auto}img{max-height:65vh;object-fit:contain}a{color:#327a60}mark{background:#e8d690}hr{border:0;border-top:1px solid #c3cbbf}li{margin:.2em 0}.kw{color:#966137} @media(prefers-color-scheme:dark){body{color:#e4ebe5}pre{background:#354138}a{color:#8acdb0}} @media print{*{color:#202a21!important}img{max-height:700px}tr,img,h1,h2,h3{break-inside:avoid}h1,h2,h3{break-after:avoid}pre{white-space:pre-wrap}body{font-size:11pt}}
  """
func htmlDoc(_ body: String) -> String {
  "<!doctype html><html lang='zh-CN'><head><meta charset='utf-8'><meta http-equiv='Content-Security-Policy' content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'\"><style>\(css)</style></head><body>\(body)</body></html>"
}
func htmlContent(_ text: String, _ assets: [Asset], _ db: Database) throws -> String {
  var html = RichSyntax.enhance(renderMD(text))
  for a in assets where html.contains("asset:" + a.hash) {
    let bytes = try db.blob(a.hash)
    let mime =
      UTType(filenameExtension: (a.name as NSString).pathExtension)?.preferredMIMEType
      ?? "application/octet-stream"
    html = html.replacingOccurrences(
      of: "asset:" + a.hash, with: "data:" + mime + ";base64," + bytes.base64EncodedString())
  }
  return html
}
struct MarkdownView: View {
  var text: String, assets: [Asset], db: Database
  @ViewState var height: CGFloat = 28
  var simple: Bool {
    !text.contains(where: { "*_#[]<>\u{60}|~=$\\\n".contains($0) }) && !text.contains("http")
  }
  var body: some View {
    Group {
      if simple {
        Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
          .lineSpacing(3)
      } else {
        PreviewWeb(text: text, assets: assets, db: db, height: $height).frame(height: height)
      }
    }
  }
}
struct PreviewWeb: NSViewRepresentable {
  let text: String, assets: [Asset], db: Database
  @Binding var height: CGFloat
  class Coord: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    var parent: PreviewWeb, key = ""
    init(_ p: PreviewWeb) { parent = p }
    func userContentController(
      _ userContentController: WKUserContentController, didReceive m: WKScriptMessage
    ) {
      if let n = m.body as? Double {
        let h = max(24, ceil(n))
        if abs(parent.height - h) > 1 { DispatchQueue.main.async { self.parent.height = h } }
      }
    }
    func webView(
      _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      if action.navigationType == .linkActivated {
        if let url = action.request.url,
          ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "")
        {
          NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
      } else {
        decisionHandler(.allow)
      }
    }
  }
  func makeCoordinator() -> Coord { Coord(self) }
  func makeNSView(context: Context) -> WKWebView {
    let c = WKWebViewConfiguration()
    c.websiteDataStore = .nonPersistent()
    let ctrl = c.userContentController
    ctrl.add(context.coordinator, name: "size")
    ctrl.addUserScript(
      WKUserScript(
        source:
          "new ResizeObserver(()=>window.webkit.messageHandlers.size.postMessage(document.body.getBoundingClientRect().height)).observe(document.body);",
        injectionTime: .atDocumentEnd, forMainFrameOnly: true))
    let w = WKWebView(frame: .zero, configuration: c)
    w.navigationDelegate = context.coordinator
    w.setValue(false, forKey: "drawsBackground")
    return w
  }
  func updateNSView(_ w: WKWebView, context: Context) {
    let c = context.coordinator
    c.parent = self
    let key = text + assets.map(\.hash).joined()
    guard key != c.key else { return }
    c.key = key
    w.loadHTMLString(htmlDoc((try? htmlContent(text, assets, db)) ?? esc(text)), baseURL: nil)
  }
  static func dismantleNSView(_ w: WKWebView, coordinator: Coord) {
    w.configuration.userContentController.removeScriptMessageHandler(forName: "size")
    w.stopLoading()
  }
}
struct ExportOptions {
  var original = true, history = true, category = true, assets = true, links = true, actions = true,
    conclusions = true
}
func markdown(_ v: Idea, all: [Idea], opt: ExportOptions) -> String {
  var parts = ["# " + v.displayTitle, stamp(v.created) + " · " + v.stage.rawValue]
  if opt.category {
    parts.append(([v.category] + v.tags.map { "#" + $0 }).joined(separator: " · "))
  }
  if opt.original {
    parts += ["## 原始灵感", v.body]
    if !v.background.isEmpty { parts += ["## 背景与起因", v.background] }
    if !v.source.isEmpty { parts += ["## 来源", v.source] }
  }
  for e in v.entries where e.kind == "阶段结论" ? opt.conclusions : opt.history {
    parts += ["## " + e.kind + " · " + stamp(e.date), e.text]
  }
  if opt.history {
    for q in v.questions {
      parts += [
        "## 待验证问题 · " + q.text,
        [q.status, q.method, q.reference, q.result, q.conclusion].filter { !$0.isEmpty }.joined(
          separator: "\n\n"),
      ]
    }
    for o in v.versions { parts += ["## 原文历史 · " + stamp(o.date), o.title, o.text] }
  }
  if opt.assets && !v.assets.isEmpty {
    parts.append("## 附件")
    for a in v.assets {
      let img =
        UTType(filenameExtension: (a.name as NSString).pathExtension)?.conforms(to: .image) == true
      parts.append(
        (img ? "!" : "") + "[" + a.name.replacingOccurrences(of: "]", with: "\\]") + "](asset:"
          + a.hash + ")")
    }
  }
  if opt.links {
    let connections =
      v.edges.compactMap { e in
        all.first { $0.id == e.target }.map { e.kind + " · " + $0.displayTitle }
      }
      + all.filter { $0.edges.contains(where: { $0.target == v.id }) }.map {
        "关联来源 · " + $0.displayTitle
      }
    if !connections.isEmpty {
      parts += ["## 关联灵感", connections.map { "- " + $0 }.joined(separator: "\n")]
    }
  }
  if opt.actions {
    for a in v.actions {
      parts += ["## " + a.kind + " · " + a.title, "\(a.priority) · \(a.progress)%", a.detail]
      if let d = a.due { parts.append("截止 " + stamp(d)) }
      parts.append(
        a.steps.map { (a.checked.contains($0) ? "- [x] " : "- [ ] ") + $0 }.joined(separator: "\n"))
    }
  }
  return parts.joined(separator: "\n\n")
}
struct ExportSheet: View {
  @ObservedObject var s: Workspace
  var initial: UUID?
  @ViewState var scope = "当前灵感"
  @ViewState var format = "Markdown"
  @ViewState var category = ""
  @ViewState var opt = ExportOptions()
  @ViewState var picked = Set<UUID>()
  @Environment(\.dismiss) var dismiss
  var rows: [Idea] {
    s.items.filter { v in
      !v.deleted
        && (scope == "全部灵感" || scope == "当前灵感" && v.id == initial
          || scope == "指定分类" && v.category == category || scope == "多选" && picked.contains(v.id))
    }
  }
  var body: some View {
    SheetFrame(title: "导出灵感") {
      Picker("范围", selection: $scope) {
        ForEach(["当前灵感", "多选", "指定分类", "全部灵感"], id: \.self) { Text($0) }
      }
      if scope == "指定分类" {
        Picker("分类", selection: $category) {
          ForEach(s.config.categories) { Text($0.name).tag($0.name) }
        }
      }
      if scope == "多选" {
        List(s.items.filter { !$0.deleted }) { v in
          Toggle(
            v.displayTitle,
            isOn: Binding(
              get: { picked.contains(v.id) },
              set: { if $0 { picked.insert(v.id) } else { picked.remove(v.id) } }))
        }.frame(height: 124)
      }
      Picker("格式", selection: $format) {
        ForEach(["Markdown", "HTML", "PDF", "TXT", "CSV", "JSON"], id: \.self) { Text($0) }
      }
      if format != "JSON" && format != "CSV" {
        Text("包含内容").font(.headline)
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading) {
          Toggle("原始灵感", isOn: $opt.original)
          Toggle("思考历史", isOn: $opt.history)
          Toggle("分类与标签", isOn: $opt.category)
          Toggle("图片与附件", isOn: $opt.assets)
          Toggle("关联关系", isOn: $opt.links)
          Toggle("行动计划", isOn: $opt.actions)
          Toggle("阶段结论", isOn: $opt.conclusions)
        }
      } else {
        Text(format == "JSON" ? "导出完整记录结构。附件文件随 ZIP 备份跨设备迁移。" : "导出标题、正文、分类、标签、状态及创建时间。").font(
          .caption
        ).foregroundStyle(muted)
      }
      Button("导出 \(rows.count) 条…") { export() }.buttonStyle(AccentButton()).disabled(rows.isEmpty)
    }.onAppear {
      if initial == nil { scope = "全部灵感" }
      category = s.config.categories.first?.name ?? ""
    }
  }
  func export() {
    let format = self.format
    let values = rows
    let ext = [
      "Markdown": "md", "HTML": "html", "PDF": "pdf", "TXT": "txt", "CSV": "csv", "JSON": "json",
    ][format]!
    let name = (values.count == 1 ? String(values[0].displayTitle.prefix(48)) : "拾念导出")
      .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    guard let url = saveURL(name + "." + ext, UTType(filenameExtension: ext) ?? .data) else {
      return
    }
    if s.attempt({
      if format == "JSON" {
        try JSONEncoder.sorted.encode(values).write(to: url, options: .atomic)
        return
      }
      if format == "CSV" {
        func cell(_ x: String) -> String {
          let prefix = x.first.map { "=+-@".contains($0) } == true ? "'" : ""
          return "\"" + prefix + x.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let lines = values.map {
          [
            $0.displayTitle, $0.body, $0.category, $0.tags.joined(separator: " "),
            $0.stage.rawValue, stamp($0.created),
          ].map(cell).joined(separator: ",")
        }
        try ("\u{feff}标题,正文,分类,标签,状态,创建时间\r\n" + lines.joined(separator: "\r\n")).write(
          to: url, atomically: true, encoding: .utf8)
        return
      }
      var md = values.map { markdown($0, all: s.items, opt: opt) }.joined(separator: "\n\n---\n\n")
      let assets = opt.assets ? values.flatMap(\.assets) : []
      if format == "PDF" {
        _ = try PDFDocumentWriter.write(markdown: md, assets: assets, db: s.db, to: url)
        return
      }
      if format == "HTML" {
        try htmlDoc(try htmlContent(md, assets, s.db)).write(
          to: url, atomically: true, encoding: .utf8)
        return
      }
      if format == "Markdown" && !assets.isEmpty {
        let folder = url.deletingLastPathComponent().appendingPathComponent("IdeaBox-assets")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for a in assets {
          let suffix = (URL(fileURLWithPath: a.name).pathExtension).filter {
            $0.isLetter || $0.isNumber
          }
          let n = a.hash + (suffix.isEmpty ? "" : "." + suffix)
          try s.db.blob(a.hash).write(to: folder.appendingPathComponent(n), options: .atomic)
          md = md.replacingOccurrences(of: "asset:" + a.hash, with: "IdeaBox-assets/" + n)
        }
      }
      try md.write(to: url, atomically: true, encoding: .utf8)
    }) {
      dismiss()
    }
  }
}
