import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Draws bounded A4 pages directly, without a printer, a print driver, or a network request.
final class PDFDocumentWriter {
  private let page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
  private let margin: CGFloat = 42
  private let context: CGContext
  private var top: CGFloat = 0
  private(set) var pages = 0
  private let ink = CGColor(red: 0.14, green: 0.19, blue: 0.16, alpha: 1)
  private let green = CGColor(red: 0.20, green: 0.38, blue: 0.29, alpha: 1)
  private let pale = CGColor(red: 0.90, green: 0.93, blue: 0.89, alpha: 1)
  private var width: CGFloat { page.width - margin * 2 }
  private var bottom: CGFloat { page.height - margin - 18 }
  private init(_ data: NSMutableData) throws {
    var rect = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
    guard let consumer = CGDataConsumer(data: data),
      let pdf = CGContext(consumer: consumer, mediaBox: &rect, nil)
    else { throw Problem("无法创建 PDF。") }
    context = pdf
    beginPage()
  }
  private func beginPage() {
    if pages > 0 { context.endPDFPage() }
    pages += 1
    context.beginPDFPage(nil)
    top = margin + 12
    let footer = "拾念 · IdeaBox   /   \(pages)"
    let line = CTLineCreateWithAttributedString(attributed(footer, size: 9, color: green))
    context.textMatrix = .identity
    context.textPosition = CGPoint(x: margin, y: 24)
    CTLineDraw(line, context)
  }
  private func attributed(
    _ value: String, size: CGFloat, mono: Bool = false, bold: Bool = false, color: CGColor? = nil
  ) -> NSAttributedString {
    let base = CTFontCreateWithName(
      (mono ? "Menlo" : bold ? "PingFangSC-Semibold" : "PingFangSC-Regular") as CFString, size, nil)
    return NSAttributedString(
      string: value,
      attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): base,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color ?? ink,
      ])
  }
  private func lines(
    _ value: String, size: CGFloat, width: CGFloat, mono: Bool = false, bold: Bool = false
  ) -> [CTLine] {
    let text = attributed(value, size: size, mono: mono, bold: bold)
    let setter = CTTypesetterCreateWithAttributedString(text)
    var offset = 0
    var result: [CTLine] = []
    while offset < text.length {
      let length = max(1, CTTypesetterSuggestLineBreak(setter, offset, Double(max(4, width))))
      let count = min(length, text.length - offset)
      result.append(CTTypesetterCreateLine(setter, CFRange(location: offset, length: count)))
      offset += count
    }
    return result
  }
  private func ensure(_ height: CGFloat) { if top + height > bottom { beginPage() } }
  private func draw(_ line: CTLine, x: CGFloat, baseline: CGFloat) {
    context.textMatrix = .identity
    context.textPosition = CGPoint(x: x, y: page.height - baseline)
    CTLineDraw(line, context)
  }
  private func paragraph(
    _ value: String, size: CGFloat = 11.5, bold: Bool = false, mono: Bool = false,
    indent: CGFloat = 0
  ) {
    let leading = ceil(size * 1.65)
    for line in lines(value, size: size, width: width - indent, mono: mono, bold: bold) {
      ensure(leading)
      if mono {
        context.setFillColor(pale)
        context.fill(
          CGRect(x: margin, y: page.height - top - leading, width: width, height: leading))
      }
      draw(line, x: margin + indent, baseline: top + size)
      top += leading
    }
    top += 3
  }
  private func table(_ rows: [[String]]) {
    let columns = rows.map(\.count).max() ?? 1
    // Extremely wide tables use per-row labeled fields to retain legible text.
    if columns > 6 {
      for (i, row) in rows.dropFirst().enumerated() {
        paragraph("第 \(i+1) 行", bold: true)
        for (c, cell) in row.enumerated() {
          paragraph((rows[0].indices.contains(c) ? rows[0][c] : "第 \(c+1) 列") + " · " + cell)
        }
      }
      return
    }
    let col = width / CGFloat(max(1, columns))
    let leading: CGFloat = 17
    for (r, row) in rows.enumerated() {
      let cells = (0..<columns).map { c in
        lines(c < row.count ? row[c] : "", size: 10, width: col - 10, bold: r == 0)
      }
      let maxLines = max(1, cells.map(\.count).max() ?? 1)
      for lineNo in 0..<maxLines {
        ensure(leading)
        for c in 0..<columns {
          let rect = CGRect(
            x: margin + CGFloat(c) * col, y: page.height - top - leading, width: col,
            height: leading)
          if r == 0 {
            context.setFillColor(pale)
            context.fill(rect)
          }
          context.setStrokeColor(pale)
          context.stroke(rect, width: 0.5)
          if lineNo < cells[c].count {
            draw(cells[c][lineNo], x: rect.minX + 5, baseline: top + 12)
          }
        }
        top += leading
      }
    }
    top += 6
  }
  private func image(_ data: Data, _ caption: String) -> Bool {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
    let options =
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1800,
      ] as CFDictionary
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options), image.height > 0,
      image.width > 0
    else { return false }
    let scale = min(width / CGFloat(image.width), (bottom - margin - 80) / CGFloat(image.height), 1)
    let w = CGFloat(image.width) * scale
    let h = CGFloat(image.height) * scale
    ensure(h + 25)
    context.draw(
      image, in: CGRect(x: margin + (width - w) / 2, y: page.height - top - h, width: w, height: h))
    top += h + 6
    paragraph(caption, size: 9)
    return true
  }
  static func write(markdown: String, assets: [Asset], db: Database, to url: URL) throws -> Int {
    let bytes = NSMutableData()
    let writer = try PDFDocumentWriter(bytes)
    var lookup: [String: Asset] = [:]
    for a in assets { lookup[a.hash] = a }
    let rows = markdown.components(separatedBy: "\n")
    var i = 0
    var fenced = false
    let imagePattern = try NSRegularExpression(pattern: #"!\[([^\]]*)\]\(asset:([a-f0-9]{64})\)"#)
    func split(_ line: String) -> [String] {
      var s = line.trim
      if s.hasPrefix("|") { s.removeFirst() }
      if s.hasSuffix("|") { s.removeLast() }
      return s.components(separatedBy: "|").map(\.trim)
    }
    while i < rows.count {
      let raw = rows[i]
      let t = raw.trim
      i += 1
      if t.hasPrefix("\u{60}\u{60}\u{60}") {
        fenced.toggle()
        writer.top += 3
        continue
      }
      if fenced {
        writer.paragraph(raw, size: 9.5, mono: true, indent: 5)
        continue
      }
      if t.isEmpty {
        writer.top += 4
        continue
      }
      if t.contains("|"), i < rows.count, rows[i].contains("-"), rows[i].contains("|"),
        rows[i].allSatisfy({ "|:- \t".contains($0) })
      {
        var tableRows = [split(t)]
        i += 1
        while i < rows.count && rows[i].contains("|") {
          tableRows.append(split(rows[i]))
          i += 1
        }
        writer.table(tableRows)
        continue
      }
      let source = raw as NSString
      let hits = imagePattern.matches(in: raw, range: NSRange(location: 0, length: source.length))
      if !hits.isEmpty {
        var at = 0
        for m in hits {
          if m.range.location > at {
            writer.paragraph(
              source.substring(with: NSRange(location: at, length: m.range.location - at)))
          }
          let h = source.substring(with: m.range(at: 2))
          let label = source.substring(with: m.range(at: 1))
          if let a = lookup[h] {
            if !(writer.image(try db.blob(h), label)) { writer.paragraph("附件 · " + a.name) }
          } else {
            writer.paragraph(label)
          }
          at = NSMaxRange(m.range)
        }
        if at < source.length { writer.paragraph(source.substring(from: at)) }
        continue
      }
      if t == "---" {
        writer.ensure(12)
        writer.context.setStrokeColor(writer.pale)
        writer.context.stroke(
          CGRect(
            x: writer.margin, y: writer.page.height - writer.top - 2, width: writer.width,
            height: 0.6))
        writer.top += 10
        continue
      }
      let level = t.prefix(while: { $0 == "#" }).count
      if (1...6).contains(level), t.dropFirst(level).hasPrefix(" ") {
        writer.ensure(70)
        writer.top += 5
        writer.paragraph(
          String(t.dropFirst(level)).trim, size: level == 1 ? 22 : level == 2 ? 15 : 13, bold: true)
        continue
      }
      var value = raw.replacingOccurrences(of: "- [x] ", with: "☑ ").replacingOccurrences(
        of: "- [ ] ", with: "☐ ")
      if value.hasPrefix("- ") { value = "• " + value.dropFirst(2) }
      value = RichSyntax.replacing(value, #"\[([^\]]+)\]\(asset:[a-f0-9]{64}\)"#) { $0[1] }
      writer.paragraph(value)
    }
    writer.context.endPDFPage()
    writer.context.closePDF()
    try (bytes as Data).write(to: url, options: .atomic)
    return writer.pages
  }
}
