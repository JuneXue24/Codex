import SwiftUI

struct GraphView: View {
  @ObservedObject var s: Workspace
  @ViewState var positions: [String: CGPoint] = [:]
  @ViewState var zoom: CGFloat = 1
  @ViewState var pan = CGSize.zero
  @ViewState var transient = CGSize.zero
  @ViewState var dragID: UUID?
  @ViewState var nodeOffset = CGSize.zero
  @ViewState var cat = ""
  @ViewState var tags = ""
  @ViewState var search = ""
  @ViewState var local: UUID?
  @ViewState var page = 0
  var pool: [Idea] {
    let allowed = local.map { Set(s.related($0).map { $0.0 } + [$0]) }
    return s.items.filter { v in
      !v.deleted && (cat.isEmpty || cat == v.category)
        && Set(tags.tagList).isSubset(of: Set(v.tags)) && (allowed?.contains(v.id) ?? true)
    }.sorted { $0.created < $1.created }
  }
  func point(_ id: UUID, _ index: Int, _ count: Int) -> CGPoint {
    if let p = positions[id.uuidString] { return p }
    if count == 1 { return .zero }
    let ring = index / 10
    let angle = Double(index % 10) * 2 * Double.pi / Double(min(10, count - ring * 10))
    return CGPoint(
      x: cos(angle) * (170 + CGFloat(ring) * 110), y: sin(angle) * (110 + CGFloat(ring) * 90))
  }
  var body: some View {
    let list = pool
    let rows = Array(list.dropFirst(min(page * 70, list.count)).prefix(70))
    return VStack(alignment: .leading, spacing: 10) {
      PageTop(s: s, title: "知识图谱", symbol: "point.3.connected.trianglepath.dotted")
      HStack {
        TextField("搜索并定位节点", text: $search).onSubmit { locate(list) }
        Button("定位") { locate(list) }
        Picker("分类", selection: $cat) {
          Text("全部").tag("")
          ForEach(s.config.categories) { Text($0.name).tag($0.name) }
        }
        TextField("标签", text: $tags).frame(maxWidth: 120)
      }
      HStack {
        Picker("网络", selection: $local) {
          Text("全局关系").tag(Optional<UUID>.none)
          ForEach(s.items.filter { !$0.deleted }.sorted { $0.displayTitle < $1.displayTitle }) {
            v in Text(v.displayTitle).tag(Optional(v.id))
          }
        }.frame(maxWidth: 260)
        Spacer()
        Button("−") { zoom = max(0.25, zoom / 1.2) }
        Text("\(Int(zoom*100))%").monospacedDigit()
        Button("+") { zoom = min(3, zoom * 1.2) }
        Button("居中") {
          zoom = 1
          pan = .zero
        }
      }
      GeometryReader { geo in
        let origin = CGPoint(
          x: geo.size.width / 2 + pan.width + transient.width,
          y: geo.size.height / 2 + pan.height + transient.height)
        ZStack {
          Rectangle().fill(panel).contentShape(Rectangle()).gesture(
            DragGesture().onChanged { transient = $0.translation }.onEnded {
              pan.width += $0.translation.width
              pan.height += $0.translation.height
              transient = .zero
            })
          Canvas { ctx, _ in
            let pts = Dictionary(
              uniqueKeysWithValues: rows.enumerated().map {
                ($0.element.id, screen($0.element.id, $0.offset, rows.count, origin))
              })
            for v in rows {
              for edge in v.edges {
                guard let a = pts[v.id], let b = pts[edge.target] else { continue }
                var p = Path()
                p.move(to: a)
                p.addLine(to: b)
                ctx.stroke(p, with: .color(muted.opacity(0.65)), lineWidth: 1.3)
                ctx.draw(
                  Text(edge.kind).font(.caption2).foregroundColor(muted),
                  at: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - 7))
              }
            }
          }.allowsHitTesting(false)
          ForEach(Array(rows.enumerated()), id: \.element.id) { i, v in
            let tint = Color(
              hex: s.config.categories.first { $0.name == v.category }?.color ?? "658876")
            Button {
              s.open(v.id)
            } label: {
              HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 8, height: 8)
                Text(v.displayTitle).lineLimit(1)
              }.font(.caption).padding(7).frame(maxWidth: 128).background(panel, in: Capsule())
                .overlay(
                  Capsule().stroke(
                    search.trim.isEmpty || !v.displayTitle.localizedCaseInsensitiveContains(search)
                      ? tint : .orange, lineWidth: 1.6))
            }.buttonStyle(.plain).fixedSize().position(screen(v.id, i, rows.count, origin))
              .highPriorityGesture(
                DragGesture(minimumDistance: 5).onChanged {
                  dragID = v.id
                  nodeOffset = $0.translation
                }.onEnded { val in
                  let p = point(v.id, i, rows.count)
                  positions[v.id.uuidString] = CGPoint(
                    x: p.x + val.translation.width / zoom, y: p.y + val.translation.height / zoom)
                  dragID = nil
                  nodeOffset = .zero
                  _ = s.attempt { try s.db.set("graphPositions", positions) }
                })
          }
          if rows.isEmpty {
            Blank(
              symbol: "point.3.connected.trianglepath.dotted", title: "暂无可显示的节点",
              info: "每条灵感都会成为一个节点。在灵感详情的“关联”中连接两条灵感。"
            ).allowsHitTesting(false)
          }
        }.clipShape(RoundedRectangle(cornerRadius: 12)).overlay(
          RoundedRectangle(cornerRadius: 12).stroke(line))
      }
      HStack {
        Text("拖动节点调整布局 · 拖动空白处平移 · 点击打开详情").font(.caption).foregroundStyle(muted)
        Spacer()
        if list.count > 70 {
          Button("上一组") { page = max(0, page - 1) }.disabled(page == 0)
          Button("下一组") { page += 1 }.disabled((page + 1) * 70 >= list.count)
        }
      }
    }.padding(22).onAppear {
      positions = (try? s.db.get("graphPositions", [String: CGPoint].self)) ?? [:]
    }.onChange(of: cat) { _ in page = 0 }.onChange(of: local) { _ in page = 0 }.onChange(of: tags) {
      _ in page = 0
    }
  }
  func screen(_ id: UUID, _ i: Int, _ n: Int, _ origin: CGPoint) -> CGPoint {
    let p = point(id, i, n)
    return CGPoint(
      x: origin.x + p.x * zoom + (dragID == id ? nodeOffset.width : 0),
      y: origin.y + p.y * zoom + (dragID == id ? nodeOffset.height : 0))
  }
  func locate(_ list: [Idea]) {
    guard !search.trim.isEmpty,
      let i = list.firstIndex(where: { $0.displayTitle.localizedCaseInsensitiveContains(search) })
    else { return }
    page = i / 70
    let p = point(list[i].id, i % 70, min(70, list.count - page * 70))
    pan = CGSize(width: -p.x * zoom, height: -p.y * zoom)
  }
}
