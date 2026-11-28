import Charts
import SwiftUI

struct PageTop: View {
  @ObservedObject var s: Workspace
  var title: String, symbol: String
  var body: some View {
    HStack(spacing: 13) {
      Button {
        s.left.toggle()
      } label: {
        Image(systemName: "sidebar.left")
      }.buttonStyle(.borderless).help("展开或收起导航")
      Image(systemName: symbol).foregroundStyle(pine)
      Text(title).font(serif)
      Spacer()
    }.padding(.bottom, 4)
  }
}
struct ReviewView: View {
  @ObservedObject var s: Workspace
  @ViewState var mode = "全部未归档"
  @ViewState var cat = ""
  @ViewState var tag = ""
  @ViewState var minutes = 15
  @ViewState var selected: UUID?
  @ViewState var from = Date().addingTimeInterval(-30 * 86400)
  @ViewState var to = Date()
  var pool: [Idea] {
    let now = Date()
    let cal = Calendar.current
    return s.items.filter { v in
      guard !v.deleted && v.stage != .archived else { return false }
      if !cat.isEmpty && v.category != cat || !Set(tag.tagList).isSubset(of: Set(v.tags)) {
        return false
      }
      switch mode {
      case "尚未深入思考": return v.entries.isEmpty
      case "重要灵感": return v.important
      case "被遗忘的灵感": return now.timeIntervalSince(v.lastReview ?? v.created) > 30 * 86400
      case "长期搁置": return now.timeIntervalSince(v.modified) > 60 * 86400 && v.stage != .done
      case "尚未解决的问题": return v.questions.contains { $0.status != "已验证" }
      case "已完成再研究": return v.stage == .done
      case "去年的今天":
        return cal.isDate(v.created, inSameDayAs: cal.date(byAdding: .year, value: -1, to: now)!)
      case "一个月前":
        return cal.isDate(v.created, inSameDayAs: cal.date(byAdding: .month, value: -1, to: now)!)
      case "指定日期": return v.created >= cal.startOfDay(for: from) && v.created < dayEnd(to)
      default: return v.reviewDate.map { $0 <= now } ?? true
      }
    }
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        PageTop(s: s, title: "随机回顾", symbol: "shuffle")
        Block(title: "这次想回顾什么？") {
          HStack {
            Picker("范围", selection: $mode) {
              ForEach(
                [
                  "全部未归档", "尚未深入思考", "重要灵感", "被遗忘的灵感", "长期搁置", "尚未解决的问题", "已完成再研究", "去年的今天", "一个月前",
                  "指定日期",
                ], id: \.self
              ) { Text($0) }
            }
            Picker("分类", selection: $cat) {
              Text("不限").tag("")
              ForEach(s.config.categories) { Text($0.name).tag($0.name) }
            }
          }
          if mode == "指定日期" {
            HStack {
              DatePicker("从", selection: $from, displayedComponents: .date)
              DatePicker("至", selection: $to, displayedComponents: .date)
            }
          }
          TextField("筛选标签", text: $tag)
          Picker("空闲时间", selection: $minutes) {
            ForEach([5, 15, 30, 60, 0], id: \.self) { Text($0 == 0 ? "不限" : "\($0) 分钟").tag($0) }
          }.pickerStyle(.segmented)
          HStack {
            Text("\(pool.count) 条符合条件").font(.caption).foregroundStyle(muted)
            Spacer()
            Button(selected == nil ? "抽取一条" : "换一条") {
              selected = s.draw(pool, minutes: minutes == 0 ? nil : minutes)?.id
            }.buttonStyle(AccentButton()).disabled(pool.isEmpty)
          }
        }
        if let id = selected, let v = pool.first(where: { $0.id == id }) {
          Block(title: v.displayTitle) {
            Text(v.body).lineLimit(8)
            HStack {
              Button("开始思考") {
                s.open(id)
                s.immersive = true
                s.startFocus(id, minutes: minutes)
              }.buttonStyle(AccentButton())
              Button("明天回顾") {
                _ = s.change(id) { $0.reviewDate = dayEnd(Date()) }
                selected = nil
              }
              Button(v.important ? "取消重要" : "标记重要") { _ = s.change(id) { $0.important.toggle() } }
              Button("归档") {
                _ = s.change(id) { $0.setStage(.archived) }
                selected = nil
              }
            }
          }
        } else if pool.isEmpty {
          Blank(symbol: "leaf", title: "这个范围暂时没有灵感", info: "调整范围、分类或标签，再抽取一次。")
        }
      }.padding(26).frame(maxWidth: 950)
    }.frame(maxWidth: .infinity).background(paper)
  }
}
struct Measure: Identifiable {
  var id: String { label }
  var label: String, value: Int
}
struct TimePoint: Identifiable {
  var id: Date { day }
  var day: Date, count: Int, seconds: Int
}
struct Dashboard: View {
  @ObservedObject var s: Workspace
  @ViewState var period = "月"
  @ViewState var start = Date().addingTimeInterval(-30 * 86400)
  @ViewState var end = Date()
  @AppStorage("dailyEnabled") var daily = true
  @AppStorage("dailyCount") var limit = 4
  var range: DateInterval {
    let c = Calendar.current
    if period == "自定义" {
      return DateInterval(
        start: min(c.startOfDay(for: start), dayEnd(end)),
        end: max(c.startOfDay(for: start), dayEnd(end)))
    }
    return c.dateInterval(
      of: ["日": .day, "周": .weekOfYear, "月": .month, "年": .year][period] ?? .month, for: Date())!
  }
  var body: some View {
    let all = s.items.filter { !$0.deleted }
    let r = range
    let cohort = all.filter { r.contains($0.created) }
    let sessions = all.flatMap(\.sessions).filter { r.contains($0.date) }
    let cal = Calendar.current
    let categories = Dictionary(grouping: cohort, by: \.category).map {
      Measure(label: $0.key, value: $0.value.count)
    }.sorted { $0.value > $1.value }
    let cday = Dictionary(grouping: cohort) { cal.startOfDay(for: $0.created) }
    let sday = Dictionary(grouping: sessions) { cal.startOfDay(for: $0.date) }
    let days = Set(cday.keys).union(sday.keys).sorted().map {
      TimePoint(
        day: $0, count: cday[$0]?.count ?? 0, seconds: sday[$0]?.reduce(0) { $0 + $1.seconds } ?? 0)
    }
    return ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        PageTop(s: s, title: "今日仪表盘", symbol: "sun.max")
        HStack {
          Text(Date().formatted(.dateTime.year().month(.wide).day().weekday(.wide)))
            .foregroundStyle(muted)
          Spacer()
          Picker("统计范围", selection: $period) {
            ForEach(["日", "周", "月", "年", "自定义"], id: \.self) { Text($0) }
          }.frame(width: 185)
        }
        if period == "自定义" {
          HStack {
            DatePicker("从", selection: $start, displayedComponents: .date)
            DatePicker("至", selection: $end, displayedComponents: .date)
          }
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 10) {
          metric("今日新增", "\(all.filter{cal.isDateInToday($0.created)}.count)")
          metric(
            "本周新增",
            "\(all.filter{cal.isDate($0.created,equalTo:Date(),toGranularity:.weekOfYear)}.count)")
          metric("累计灵感", "\(all.count)")
          metric("待思考", "\(cohort.filter{$0.stage == .waiting}.count)")
          metric("思考中", "\(cohort.filter{$0.stage == .thinking}.count)")
          metric("已完成", "\(cohort.filter{$0.stage == .done}.count)")
          metric("累计专注", "\(all.flatMap(\.sessions).reduce(0){$0+$1.seconds}/60) 分")
          metric("区间专注", "\(sessions.reduce(0){$0+$1.seconds}/60) 分")
          metric(
            "区间行动转化",
            cohort.isEmpty
              ? "—" : "\(100*cohort.filter{!$0.actions.isEmpty || $0.project}.count/cohort.count)%")
          metric(
            "30 天未回顾",
            "\(s.active.filter{Date().timeIntervalSince($0.lastReview ?? $0.created)>30*86400}.count)"
          )
        }
        if daily {
          Block(title: "今天值得回顾") {
            let now = Date()
            let pool = s.active.filter {
              ($0.reviewDate ?? .distantPast) <= now
                && !cal.isDateInToday($0.lastReview ?? .distantPast)
            }.sorted { rank($0, minutes: nil) > rank($1, minutes: nil) }
            if pool.isEmpty { Text("当天没有待回顾的灵感。").foregroundStyle(muted) }
            ForEach(pool.prefix(limit)) { v in
              Button {
                s.open(v.id)
                _ = s.change(v.id) { $0.lastReview = Date() }
              } label: {
                HStack {
                  Image(systemName: v.important ? "star.fill" : "arrow.uturn.forward")
                  Text(v.displayTitle)
                  Spacer()
                  Text(v.stage.rawValue).font(.caption)
                }
              }.buttonStyle(.plain)
              Divider()
            }
          }
        }
        Block(title: "记录趋势") {
          if days.isEmpty {
            Text("所选时段还没有记录。").foregroundStyle(muted)
          } else {
            Chart(days) { d in
              LineMark(x: .value("日期", d.day), y: .value("新增", d.count))
              PointMark(x: .value("日期", d.day), y: .value("新增", d.count))
            }.foregroundStyle(pine).frame(height: 145)
          }
        }
        HStack(alignment: .top) {
          Block(title: "分类分布") {
            if categories.isEmpty {
              Text("暂无分类数据").foregroundStyle(muted)
            } else {
              Chart(categories) { m in
                SectorMark(angle: .value("数量", m.value), innerRadius: .ratio(0.60)).foregroundStyle(
                  by: .value("分类", m.label))
              }.frame(height: 180)
            }
          }
          Block(title: "状态分布") {
            ForEach(Stage.allCases, id: \.self) { st in
              HStack {
                Text(st.rawValue).font(.caption)
                ProgressView(
                  value: Double(cohort.filter { $0.stage == st }.count),
                  total: Double(max(1, cohort.count)))
                Text("\(cohort.filter{$0.stage==st}.count)").font(.caption)
              }
            }
          }
        }
        Block(title: "每日记录热力图") {
          let anchor = min(Date(), r.end.addingTimeInterval(-1))
          let n = min(
            365, max(1, (cal.dateComponents([.day], from: r.start, to: anchor).day ?? 0) + 1))
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 13, maximum: 19))], spacing: 3) {
            ForEach(0..<n, id: \.self) { i in
              let d = cal.startOfDay(for: cal.date(byAdding: .day, value: i - n + 1, to: anchor)!)
              let count = cday[d]?.count ?? 0
              RoundedRectangle(cornerRadius: 3).fill(
                count == 0 ? line : pine.opacity(min(1, 0.32 + Double(count) * 0.14))
              ).frame(height: 13).help(dateLabel(d) + " · \(count) 条")
            }
          }
        }
        Block(title: "专注时间（分钟）") {
          if sessions.isEmpty {
            Text("结束一次专注后，这里会显示实际用时。").foregroundStyle(muted)
          } else {
            Chart(days) { d in
              BarMark(x: .value("日期", d.day), y: .value("分钟", Double(d.seconds) / 60))
            }.foregroundStyle(pine).frame(height: 115)
          }
        }
        Block(title: "灵感转化") {
          ForEach([
            Measure(label: "已记录", value: cohort.count),
            Measure(label: "有思考记录", value: cohort.filter { !$0.entries.isEmpty }.count),
            Measure(label: "已形成行动", value: cohort.filter { !$0.actions.isEmpty }.count),
            Measure(
              label: "含已完成行动",
              value: cohort.filter { $0.actions.contains { $0.progress == 100 } }.count),
          ]) { m in
            HStack {
              Text(m.label).frame(width: 95, alignment: .leading)
              ProgressView(value: Double(m.value), total: Double(max(1, cohort.count)))
              Text("\(m.value)")
            }
          }
        }
      }.padding(26).frame(maxWidth: 1080)
    }.frame(maxWidth: .infinity).background(paper)
  }
  func metric(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(label).font(.caption).foregroundStyle(muted)
      Text(value).font(.system(size: 23, weight: .medium, design: .rounded))
    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(
      panel, in: RoundedRectangle(cornerRadius: 10))
  }
}
struct ProjectsPage: View {
  @ObservedObject var s: Workspace
  @ViewState var adding = false
  @ViewState var title = ""
  @ViewState var members = Set<UUID>()
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        PageTop(s: s, title: "项目与行动", symbol: "flag")
        Button("汇集灵感，建立项目") { adding = true }.buttonStyle(AccentButton())
        let projects = s.items.filter { !$0.deleted && $0.project }
        ForEach(projects) { p in
          Block(title: p.displayTitle) {
            Text("关联 \(s.related(p.id).count) 条灵感").foregroundStyle(muted)
            Button("打开项目") { s.open(p.id) }
          }
        }
        let rows = s.items.filter { !$0.deleted && !$0.actions.isEmpty }
        if projects.isEmpty && rows.isEmpty {
          Blank(symbol: "flag", title: "把想法推进一步", info: "选择一条灵感，在“行动”里添加下一步。也可以把多条灵感汇集成项目。")
        }
        ForEach(rows) { v in
          Block(title: v.displayTitle) {
            ForEach(v.actions) { a in
              HStack {
                Image(systemName: a.progress == 100 ? "checkmark.circle.fill" : "circle")
                Text(a.title)
                Spacer()
                Text("\(a.progress)%").font(.caption)
                Button("查看") {
                  s.open(v.id)
                  s.detailTab = "行动"
                }
              }
            }
          }
        }
      }.padding(26).frame(maxWidth: 950)
    }.frame(maxWidth: .infinity).sheet(isPresented: $adding) {
      SheetFrame(title: "建立项目") {
        TextField("项目名称", text: $title)
        Text("选择关联的灵感").font(.headline)
        List(s.active) { v in
          Toggle(
            v.displayTitle,
            isOn: Binding(
              get: { members.contains(v.id) },
              set: { if $0 { members.insert(v.id) } else { members.remove(v.id) } }))
        }.frame(height: 220)
        Button("创建项目") {
          var v = Idea(title: title, body: title)
          v.project = true
          v.edges = members.map { Edge(target: $0, kind: "项目成员") }
          v.record("项目建立", "关联 \(members.count) 条灵感")
          if s.attempt({ try s.persist(v) }) {
            adding = false
            title = ""
            members = []
            s.open(v.id)
          }
        }.buttonStyle(AccentButton()).disabled(title.trim.isEmpty)
      }
    }
  }
}
struct CalendarEvent: Identifiable {
  var id = UUID()
  var date: Date
  var title: String
  var kind: String
  var idea: UUID
}
struct CalendarPage: View {
  @ObservedObject var s: Workspace
  @ViewState var selected = Date()
  @ViewState var mode = "日"
  var events: [CalendarEvent] {
    s.items.filter { !$0.deleted }.flatMap { v -> [CalendarEvent] in
      var all = v.events.map {
        CalendarEvent(date: $0.date, title: $0.text, kind: $0.kind, idea: v.id)
      }
      if !all.contains(where: { $0.kind == "灵感产生" }) {
        all.append(CalendarEvent(date: v.created, title: v.displayTitle, kind: "灵感产生", idea: v.id))
      }
      if let d = v.reviewDate {
        all.append(CalendarEvent(date: d, title: v.displayTitle, kind: "回顾", idea: v.id))
      }
      for a in v.actions {
        all.append(CalendarEvent(date: a.start, title: a.title, kind: "计划开始", idea: v.id))
        if let due = a.due {
          all.append(CalendarEvent(date: due, title: a.title, kind: "截止", idea: v.id))
        }
      }
      return all
    }.sorted { $0.date > $1.date }
  }
  var body: some View {
    let cal = Calendar.current
    let all = events
    let r = cal.dateInterval(
      of: ["日": .day, "周": .weekOfYear, "月": .month, "年": .year][mode]!, for: selected)!
    let rows = all.filter { r.contains($0.date) }
    let month = cal.dateInterval(of: .month, for: selected)!
    let days = cal.range(of: .day, in: .month, for: selected)!
    let offset = (cal.component(.weekday, from: month.start) + 5) % 7
    let counts = Dictionary(grouping: all, by: { cal.startOfDay(for: $0.date) })
    return ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        PageTop(s: s, title: "日历与时间轴", symbol: "calendar")
        HStack {
          Button {
            selected = cal.date(byAdding: .month, value: -1, to: selected)!
          } label: {
            Image(systemName: "chevron.left")
          }
          Text(selected.formatted(.dateTime.year().month(.wide))).font(.headline)
          Button {
            selected = cal.date(byAdding: .month, value: 1, to: selected)!
          } label: {
            Image(systemName: "chevron.right")
          }
          Spacer()
          Button("今天") { selected = Date() }
        }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 5) {
          ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) {
            Text($0).font(.caption).foregroundStyle(muted)
          }
          ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(height: 38) }
          ForEach(Array(days), id: \.self) { n in
            let d = cal.date(byAdding: .day, value: n - 1, to: month.start)!
            let e = counts[d] ?? []
            Button {
              selected = d
            } label: {
              VStack(spacing: 2) {
                Text("\(n)")
                Text(e.isEmpty ? " " : "\(e.filter{$0.kind=="灵感产生"}.count) 条 · \(e.count) 项").font(
                  .system(size: 9))
              }.frame(maxWidth: .infinity).padding(.vertical, 5).background(
                cal.isDate(d, inSameDayAs: selected) ? wash : panel,
                in: RoundedRectangle(cornerRadius: 5))
            }.buttonStyle(.plain)
          }
        }
        HStack {
          Text("发展轨迹").font(.title3.bold())
          Spacer()
          Picker("范围", selection: $mode) { ForEach(["日", "周", "月", "年"], id: \.self) { Text($0) } }
            .pickerStyle(.segmented).frame(width: 185)
        }
        if rows.isEmpty { Text("这个时段没有记录或计划。").foregroundStyle(muted) }
        ForEach(rows) { e in
          Button {
            s.open(e.idea)
          } label: {
            HStack {
              Pill(value: e.kind)
              Text(e.title).lineLimit(1)
              Spacer()
              Text(stamp(e.date)).font(.caption).foregroundStyle(muted)
            }.padding(9).contentShape(Rectangle())
          }.buttonStyle(.plain)
          Divider()
        }
      }.padding(26).frame(maxWidth: 1000)
    }.frame(maxWidth: .infinity)
  }
}
