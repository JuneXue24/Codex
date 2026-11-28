import Foundation

// Transform only cmark's escaped text and fenced-code output. Unknown syntax stays readable.
enum RichSyntax {
  static func replacing(_ s: String, _ pattern: String, _ fn: ([String]) -> String) -> String {
    guard let r = try? NSRegularExpression(pattern: pattern) else { return s }
    let source = s as NSString
    let out = NSMutableString(string: s)
    for m in r.matches(in: s, range: NSRange(location: 0, length: source.length)).reversed() {
      let groups = (0..<m.numberOfRanges).map {
        m.range(at: $0).location == NSNotFound ? "" : source.substring(with: m.range(at: $0))
      }
      out.replaceCharacters(in: m.range, with: fn(groups))
    }
    return out as String
  }
  static func enhance(_ input: String) -> String {
    var blocks: [String] = []
    let prefix = "IDEABOX" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    var html = replacing(input, #"(?s)<pre><code(?: class="language-([^"]+)")?>(.*?)</code></pre>"#)
    { g in
      var block = g[0]
      if g[1] == "mermaid", let svg = flow(g[2]) {
        block = svg
      } else if ["swift", "c", "cpp", "python", "js", "javascript", "json", "sh"].contains(g[1]) {
        let colored = replacing(
          g[2],
          #"\b(func|let|var|if|else|return|for|while|class|struct|int|void|char|unsigned|const|static|def|import|switch|case|break|true|false|null|self|enum|try|throw)\b"#
        ) { "<span class='kw'>" + $0[0] + "</span>" }
        block = "<pre><code>" + colored + "</code></pre>"
      }
      blocks.append(block)
      return prefix + String(blocks.count - 1) + "END"
    }
    html = replacing(html, #"(?s)<code>.*?</code>|<[^>]+>|[^<]+"#) { g in
      let t = g[0]
      if t.hasPrefix("<") { return t }
      var z = replacing(t, #"==([^=\n]+)=="#) { "<mark>" + $0[1] + "</mark>" }
      z = replacing(z, #"(?s)\$\$(.+?)\$\$|\$([^$\n]+)\$"#) { m in
        let f = m[1].isEmpty ? m[2] : m[1]
        var parser = MathParser(f)
        let math = parser.row()
        return "<math xmlns='http://www.w3.org/1998/Math/MathML' display='"
          + (m[1].isEmpty ? "inline" : "block") + "'><mrow>" + math + "</mrow></math>"
      }
      return z
    }
    for (i, b) in blocks.enumerated() {
      html = html.replacingOccurrences(of: prefix + String(i) + "END", with: b)
    }
    return html
  }
  static func flow(_ encoded: String) -> String? {
    let src = encoded.replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(
      of: "&lt;", with: "<"
    ).replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
    let lines = src.components(separatedBy: CharacterSet(charactersIn: "\n;")).map(\.trim).filter {
      !$0.isEmpty
    }
    guard let header = lines.first, header.hasPrefix("flowchart ") || header.hasPrefix("graph "),
      lines.count <= 70
    else { return nil }
    var names: [String: String] = [:]
    var order: [String] = []
    var edges: [(String, String)] = []
    let regex = try! NSRegularExpression(
      pattern: #"^([\w-]+)(?:\[([^\]]+)\]|\(([^)]+)\)|\{([^}]+)\})?$"#)
    for l in lines.dropFirst() {
      var prev: String?
      for bit in l.components(separatedBy: "-->") {
        let t = bit.trim as NSString
        guard
          let m = regex.firstMatch(in: t as String, range: NSRange(location: 0, length: t.length))
        else { return nil }
        let id = t.substring(with: m.range(at: 1))
        if names[id] == nil {
          order.append(id)
          names[id] = id
        }
        for i in 2...4 where m.range(at: i).location != NSNotFound {
          names[id] = t.substring(with: m.range(at: i)).trimmingCharacters(
            in: CharacterSet(charactersIn: "\""))
        }
        if let prev { edges.append((prev, id)) }
        prev = id
      }
    }
    guard !order.isEmpty else { return nil }
    var levels = Dictionary(uniqueKeysWithValues: order.map { ($0, 0) })
    for _ in 0..<order.count {
      var changed = false
      for (a, b) in edges where levels[b]! <= levels[a]! {
        levels[b] = levels[a]! + 1
        changed = true
      }
      if !changed { break }
    }
    if (levels.values.max() ?? 0) >= order.count {
      levels = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
    }
    let groups = Dictionary(grouping: order) { levels[$0]! }
    let wide = header.hasSuffix("LR") || header.hasSuffix("RL")
    let maxBreadth = groups.values.map(\.count).max() ?? 1
    let depth = (levels.values.max() ?? 0) + 1
    let width = (wide ? depth : maxBreadth) * 154
    let height = (wide ? maxBreadth : depth) * 68
    func xy(_ v: String) -> (Int, Int) {
      let d = levels[v]!
      let n = groups[d]!.firstIndex(of: v)!
      return (12 + (wide ? d : n) * 154, 12 + (wide ? n : d) * 68)
    }
    var svg =
      "<svg role='img' aria-label='流程图' viewBox='0 0 \(width) \(height)' xmlns='http://www.w3.org/2000/svg'><defs><marker id='tip' viewBox='0 0 10 10' refX='9' refY='5' markerWidth='6' markerHeight='6' orient='auto'><path d='M0 0L10 5L0 10z' fill='#628575'/></marker></defs>"
    for (a, b) in edges {
      let p = xy(a)
      let q = xy(b)
      svg +=
        "<path d='M\(p.0+(wide ? 122:61)) \(p.1+(wide ? 16:32)) L\(q.0+(wide ? 0:61)) \(q.1+(wide ? 16:0))' fill='none' stroke='#628575' marker-end='url(#tip)'/>"
    }
    for v in order {
      let p = xy(v)
      svg +=
        "<rect x='\(p.0)' y='\(p.1)' width='122' height='32' rx='7' fill='#e2ebdf' stroke='#8ca38e'/><text x='\(p.0+61)' y='\(p.1+21)' text-anchor='middle' font-size='12' fill='#284936'>\(esc(names[v]!))</text>"
    }
    return svg + "</svg>"
  }
}
private struct MathParser {
  var chars: [Character], i = 0
  init(_ s: String) { chars = Array(s.prefix(4096)) }
  mutating func row(_ depth: Int = 0) -> String {
    var out = ""
    while i < chars.count && chars[i] != "}" {
      let start = i
      var b = atom(depth)
      var sub = ""
      var sup = ""
      while i < chars.count && (chars[i] == "_" || chars[i] == "^") {
        let op = chars[i]
        i += 1
        let a = atom(depth + 1)
        if op == "_" { sub = a } else { sup = a }
      }
      if !sub.isEmpty && !sup.isEmpty {
        b = "<msubsup>" + b + sub + sup + "</msubsup>"
      } else if !sub.isEmpty {
        b = "<msub>" + b + sub + "</msub>"
      } else if !sup.isEmpty {
        b = "<msup>" + b + sup + "</msup>"
      }
      out += b
      if start == i { break }
    }
    return out
  }
  mutating func atom(_ depth: Int) -> String {
    while i < chars.count && chars[i].isWhitespace { i += 1 }
    guard i < chars.count else { return "<mrow/>" }
    let c = chars[i]
    i += 1
    if c == "{" && depth < 40 {
      let r = row(depth + 1)
      if i < chars.count && chars[i] == "}" { i += 1 }
      return "<mrow>" + r + "</mrow>"
    }
    if c == "\\" {
      var name = ""
      while i < chars.count && chars[i].isLetter {
        name.append(chars[i])
        i += 1
      }
      if name == "frac" && depth < 40 {
        let a = atom(depth + 1)
        let b = atom(depth + 1)
        return "<mfrac>" + a + b + "</mfrac>"
      }
      if name == "sqrt" && depth < 40 { return "<msqrt>" + atom(depth + 1) + "</msqrt>" }
      let syms = [
        "alpha": "α", "beta": "β", "gamma": "γ", "theta": "θ", "pi": "π", "sigma": "σ", "sum": "∑",
        "int": "∫", "times": "×", "cdot": "·", "infty": "∞", "le": "≤", "ge": "≥", "neq": "≠",
        "mu": "μ", "Delta": "Δ",
      ]
      return "<mi>" + esc(syms[name] ?? name) + "</mi>"
    }
    let tag = c.isNumber ? "mn" : c.isLetter ? "mi" : "mo"
    return "<" + tag + ">" + esc(String(c)) + "</" + tag + ">"
  }
}
