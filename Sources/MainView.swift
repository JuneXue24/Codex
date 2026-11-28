import SwiftUI

struct RootView: View {
  @ObservedObject var s: Workspace
  var body: some View {
    Group {
      if s.locked {
        Blank(symbol: "lock", title: "拾念已锁定", info: "使用 Touch ID 或 Mac 登录密码解锁。", action: "解锁工作台") {
          SystemBridge.unlock(s)
        }
      } else if s.loading {
        ProgressView("正在打开本地工作台…")
      } else {
        HSplitView {
          if s.left && !s.immersive {
            Sidebar(s: s).frame(minWidth: 165, idealWidth: 192, maxWidth: 280)
          }
          switch s.route {
          case .today: Dashboard(s: s)
          case .review: ReviewView(s: s)
          case .graph: GraphView(s: s)
          case .calendar: CalendarPage(s: s)
          case .projects: ProjectsPage(s: s)
          default:
            if s.middle && !s.immersive {
              IdeaList(s: s).frame(minWidth: 245, idealWidth: 305, maxWidth: 510)
            }
            if let v = s.current {
              DetailView(s: s, id: v.id).id(v.id).frame(minWidth: 340, maxWidth: .infinity)
            } else {
              EmptyDesk(s: s).frame(minWidth: 330, maxWidth: .infinity)
            }
          }
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(paper).foregroundStyle(ink).tint(
      pine
    )
    .sheet(isPresented: $s.settings) { SettingsView(s: s) }
    .sheet(isPresented: Binding(get: { s.sheet != nil }, set: { if !$0 { s.sheet = nil } })) {
      if s.sheet == "搜索" {
        SearchSheet(s: s)
      } else if s.sheet == "导出" {
        ExportSheet(s: s, initial: s.selected)
      }
    }
    .alert(
      "拾念提醒", isPresented: Binding(get: { s.notice != nil }, set: { if !$0 { s.notice = nil } })
    ) {
      Button("好") { s.notice = nil }
    } message: {
      Text(s.notice ?? "")
    }
  }
}
struct Sidebar: View {
  @ObservedObject var s: Workspace
  func nav(_ r: Route, _ count: Int? = nil) -> some View {
    Button {
      s.navigate(r)
    } label: {
      HStack(spacing: 11) {
        Image(systemName: r.icon).frame(width: 18)
        Text(r.rawValue)
        Spacer()
        if let count { Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(muted) }
      }.padding(.horizontal, 10).padding(.vertical, 7).background(
        s.route == r ? wash : .clear, in: RoundedRectangle(cornerRadius: 7)
      ).contentShape(Rectangle())
    }.buttonStyle(.plain).foregroundStyle(s.route == r ? pine : ink)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      Brand().padding(.horizontal, 10).padding(.top, 13)
      Button(action: s.capture) {
        HStack {
          Image(systemName: "plus")
          Text("快速记录")
          Spacer()
          Image(systemName: "square.and.pencil")
        }.frame(maxWidth: .infinity)
      }.buttonStyle(AccentButton())
      ScrollView {
        VStack(alignment: .leading, spacing: 1) {
          Text("工作台").font(.caption).foregroundStyle(muted).padding(.leading, 10).padding(
            .vertical, 6)
          nav(.today)
          nav(.inbox, s.items.filter { !$0.deleted && $0.stage == .new }.count)
          nav(.all)
          nav(.starred)
          ForEach([Route.waiting, .thinking, .verify], id: \.self) { nav($0) }
          Divider().padding(.vertical, 7)
          ForEach([Route.review, .projects, .graph, .calendar], id: \.self) { nav($0) }
          DisclosureGroup("分类") {
            ForEach(s.config.categories) { c in
              Button {
                s.navigate(.category, cat: c.name)
              } label: {
                HStack {
                  Text(c.emoji)
                  Text(c.name)
                  Spacer()
                }.padding(.leading, c.parent.isEmpty ? 5 : 16).padding(.vertical, 3).contentShape(
                  Rectangle())
              }.buttonStyle(.plain).foregroundStyle(
                s.route == .category && s.category == c.name ? pine : muted)
            }
          }.padding(.horizontal, 9).padding(.vertical, 8)
          nav(.archive)
          nav(.trash)
        }
      }
      Divider()
      Button {
        s.settings = true
      } label: {
        Label("设置", systemImage: "gearshape").padding(.leading, 9)
      }.buttonStyle(.plain).padding(.bottom, 7)
    }.padding(.horizontal, 12).padding(.vertical, 9).background(side)
  }
}
struct EmptyDesk: View {
  @ObservedObject var s: Workspace
  var body: some View {
    VStack(alignment: .leading) {
      HStack {
        if !s.left || !s.middle {
          Button {
            s.left = true
            s.middle = true
          } label: {
            Image(systemName: "sidebar.left")
          }.help("展开侧栏")
        }
        Spacer()
        Text("思考工作台").font(.caption).foregroundStyle(muted)
      }.padding(20)
      Spacer()
      VStack(alignment: .leading, spacing: 16) {
        Mark().frame(width: 74, height: 74).padding(4).background(
          Color(hex: "315C4B"), in: RoundedRectangle(cornerRadius: 20))
        Text(s.items.isEmpty ? "记下此刻的想法" : "选择一条灵感").font(serif)
        Text(s.items.isEmpty ? "先写下一句话。等有空时，再回来补充依据、提出问题，或安排下一步行动。" : "在这里查看原文，接着上一次的思路继续写。")
          .foregroundStyle(muted).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
        Button(action: s.capture) { Label("记录灵感", systemImage: "plus") }.buttonStyle(AccentButton())
      }.frame(maxWidth: 350, alignment: .leading).padding(34)
      Spacer()
      Spacer()
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}
struct IdeaList: View {
  @ObservedObject var s: Workspace
  @ViewState var filters = false
  @ViewState var batch = false
  @ViewState var ids = Set<UUID>()
  @ViewState var batchTags = ""
  @ViewState var tagSheet = false
  var body: some View {
    let rows = s.visible()
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Button {
          s.left.toggle()
        } label: {
          Image(systemName: "sidebar.left")
        }.help("展开或收起导航")
        Spacer()
        Button {
          batch.toggle()
          ids = []
        } label: {
          Image(systemName: batch ? "checkmark.circle.fill" : "checklist")
        }.help("批量整理")
        Button {
          s.compact.toggle()
        } label: {
          Image(systemName: s.compact ? "rectangle.grid.1x2" : "list.bullet")
        }.help("切换列表或卡片")
        Button {
          s.middle = false
        } label: {
          Image(systemName: "sidebar.right")
        }.help("收起列表")
      }.buttonStyle(.borderless).foregroundStyle(muted)
      HStack(alignment: .lastTextBaseline) {
        Text(s.route == .category ? s.category : s.route.rawValue).font(
          .system(size: 24, weight: .semibold, design: .serif))
        Spacer()
        Text("\(rows.count) 条").font(.caption).foregroundStyle(muted)
      }
      HStack {
        Image(systemName: "magnifyingglass")
        TextField("搜索灵感", text: $s.query).textFieldStyle(.plain)
        if !s.query.isEmpty {
          Button {
            s.query = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain)
        }
      }.padding(8).background(panel, in: RoundedRectangle(cornerRadius: 7)).overlay(
        RoundedRectangle(cornerRadius: 7).stroke(line))
      HStack {
        Menu {
          Picker("排序", selection: $s.sort) {
            ForEach(["最近创建", "最近编辑", "重要优先"], id: \.self) { Text($0) }
          }
        } label: {
          Label(s.sort, systemImage: "arrow.up.arrow.down")
        }.menuStyle(.borderlessButton).fixedSize()
        Spacer()
        Button {
          filters.toggle()
        } label: {
          Label(
            "筛选",
            systemImage: s.filter.active
              ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }.buttonStyle(.borderless).popover(isPresented: $filters) { FilterView(s: s) }
      }.font(.caption).foregroundStyle(muted)
      if batch {
        HStack {
          Button(ids.count == rows.count ? "取消全选" : "全选") {
            ids = ids.count == rows.count ? [] : Set(rows.map(\.id))
          }
          Menu("整理 \(ids.count) 条") {
            Menu("分类") {
              ForEach(s.config.categories) { c in Button(c.name) { apply { $0.category = c.name } }
              }
            }
            Button("添加标签") { tagSheet = true }
            Button("归档") { apply { $0.setStage(.archived) } }
            Button("移到废纸篓") { apply { $0.deleted = true } }
          }.disabled(ids.isEmpty)
        }.font(.caption)
      }
      Divider()
      if rows.isEmpty {
        Blank(
          symbol: "tray", title: s.query.isEmpty && !s.filter.active ? "这里还没有灵感" : "没有匹配的灵感",
          info: s.query.isEmpty && !s.filter.active ? "新记录会自动进入收件箱。" : "可以减少关键词或调整筛选条件。")
      } else {
        ScrollView {
          LazyVStack(spacing: s.compact ? 2 : 8) {
            ForEach(rows) { v in
              Button {
                if batch {
                  if !ids.insert(v.id).inserted { ids.remove(v.id) }
                } else {
                  s.selected = v.id
                  s.detailTab = "思考"
                }
              } label: {
                VStack(alignment: .leading, spacing: 7) {
                  HStack {
                    if batch {
                      Image(systemName: ids.contains(v.id) ? "checkmark.circle.fill" : "circle")
                    }
                    highlighted(v.displayTitle, s.query).font(.headline).lineLimit(2)
                    Spacer()
                    if v.important {
                      Image(systemName: "star.fill").font(.caption2).foregroundStyle(
                        Color(hex: "AD7E34"))
                    }
                  }
                  if !s.compact {
                    highlighted(v.body, s.query).font(.callout).foregroundStyle(muted).lineLimit(2)
                    HStack(spacing: 4) {
                      Pill(value: v.stage.rawValue)
                      if v.category != "未分类" { Text(v.category).lineLimit(1) }
                      Spacer()
                      Text(dateLabel(v.created))
                    }.font(.caption2).foregroundStyle(muted)
                    if !v.tags.isEmpty || !v.assets.isEmpty || !v.edges.isEmpty {
                      HStack {
                        if let a = v.assets.first { Thumb(db: s.db, a: a) }
                        Text(v.tags.prefix(3).map { "#" + $0 }.joined(separator: " ")).lineLimit(1)
                        Spacer()
                        if !v.edges.isEmpty { Label("\(v.edges.count)", systemImage: "link") }
                      }.font(.caption2).foregroundStyle(pine)
                    }
                  }
                }.padding(s.compact ? 8 : 12).frame(maxWidth: .infinity, alignment: .leading)
                  .background(
                    s.selected == v.id ? wash : panel, in: RoundedRectangle(cornerRadius: 9)
                  ).overlay(
                    RoundedRectangle(cornerRadius: 9).stroke(
                      s.selected == v.id ? pine.opacity(0.6) : line, lineWidth: 0.8))
              }.buttonStyle(.plain).contextMenu {
                Button("进入深度思考") {
                  s.selected = v.id
                  s.immersive = true
                }
                Button("明天回顾") { _ = s.change(v.id) { $0.reviewDate = dayEnd(Date()) } }
                Button(v.deleted ? "恢复" : "移到废纸篓") { _ = s.change(v.id) { $0.deleted.toggle() } }
              }
            }
          }
        }
      }
    }.padding(14).background(adaptive("F6F6EF", "242925")).sheet(isPresented: $tagSheet) {
      SheetFrame(title: "批量添加标签") {
        TextField("用空格或逗号分隔", text: $batchTags)
        Button("应用") {
          let tags = batchTags.tagList
          apply { $0.tags = Array(Set($0.tags + tags)).sorted() }
          batchTags = ""
          tagSheet = false
        }.buttonStyle(AccentButton())
      }
    }.onChange(of: s.route) { _ in
      ids = []
      batch = false
    }
  }
  func apply(_ fn: (inout Idea) -> Void) {
    for id in ids { _ = s.change(id, fn) }
    ids = []
    batch = false
  }
}
struct FilterView: View {
  @ObservedObject var s: Workspace
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("组合筛选").font(.headline)
      Picker("分类", selection: $s.filter.category) {
        Text("全部").tag("")
        ForEach(s.config.categories) { Text($0.name).tag($0.name) }
      }
      Picker("状态", selection: $s.filter.stage) {
        Text("全部").tag("")
        ForEach(Stage.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
      }
      TextField("同时包含的标签", text: $s.filter.tags)
      Toggle("仅重要灵感", isOn: $s.filter.important)
      Toggle("含有附件", isOn: $s.filter.attachments)
      Toggle("存在关联", isOn: $s.filter.linked)
      Toggle("限定创建日期", isOn: $s.filter.useDates)
      if s.filter.useDates {
        DatePicker("从", selection: $s.filter.start, displayedComponents: .date)
        DatePicker("至", selection: $s.filter.end, displayedComponents: .date)
      }
      Button("清除筛选") { s.filter = Filters() }
    }.padding(18).frame(width: 245).background(paper)
  }
}
struct SearchSheet: View {
  @ObservedObject var s: Workspace
  @ViewState var q = ""
  @FocusState var focus: Bool
  var results: [Idea] {
    let words = q.folded.split(whereSeparator: { $0.isWhitespace })
    return s.items.filter { v in
      !v.deleted && words.allSatisfy { (s.index[v.id] ?? "").contains($0) }
    }.sorted { $0.modified > $1.modified }
  }
  var body: some View {
    SheetFrame(title: "搜索整个工作台", width: 560) {
      TextField("标题、正文、思考、标签、附件或验证问题", text: $q).textFieldStyle(.roundedBorder).focused($focus)
      Text("找到 \(results.count) 条").font(.caption).foregroundStyle(muted)
      ScrollView {
        LazyVStack(alignment: .leading) {
          ForEach(results.prefix(150)) { v in
            Button {
              s.sheet = nil
              s.open(v.id)
            } label: {
              VStack(alignment: .leading) {
                highlighted(v.displayTitle, q).font(.headline)
                let snippet =
                  (s.index[v.id] ?? "").components(separatedBy: "\n").first {
                    !q.isEmpty && $0.contains(q.folded)
                  } ?? v.body
                highlighted(snippet, q).lineLimit(1).foregroundStyle(muted)
              }.frame(maxWidth: .infinity, alignment: .leading).padding(7).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Divider()
          }
        }
      }.frame(height: 300)
    }.onAppear { focus = true }
  }
}
