import SwiftUI
import UniformTypeIdentifiers

struct DetailView: View {
  @ObservedObject var s: Workspace
  let id: UUID
  @ViewState private var modal = ""
  @ViewState private var compose = ""
  @ViewState private var kind = "延伸思考"
  @ViewState private var minutes = 15
  @ViewState private var preview = false
  @ViewState private var pickedQuestion: Question?
  @ViewState private var pickedTask: ActionItem?
  @ViewState private var editVersion: Original?
  var v: Idea { s.items.first { $0.id == id }! }
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        if s.immersive {
          Button {
            s.immersive = false
          } label: {
            Label("退出专注", systemImage: "arrow.down.right.and.arrow.up.left")
          }
        } else {
          if !s.left || !s.middle {
            Button {
              s.left = true
              s.middle = true
            } label: {
              Image(systemName: "sidebar.left")
            }
          }
          Text(s.config.categories.first { $0.name == v.category }?.emoji ?? "💭")
          Text(v.category).font(.caption).foregroundStyle(muted)
        }
        Spacer()
        if s.focusID == id { ClockBadge(s: s) }
        if !s.immersive {
          Button {
            s.immersive = true
            s.detailTab = "思考"
          } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
          }.help("沉浸式思考")
        }
        Menu {
          Button("编辑原始记录") { modal = "编辑原文" }
          Button("调整分类、标签和回顾时间") { modal = "整理" }
          Button("导出…") { s.sheet = "导出" }
          Button(v.deleted ? "恢复到工作台" : "移到废纸篓") {
            _ = s.change(id) { $0.deleted.toggle() }
            s.selected = nil
          }
        } label: {
          Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).fixedSize()
      }.buttonStyle(.borderless).padding(.horizontal, 22).padding(.vertical, 12)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          HStack(alignment: .top) {
            Text(v.displayTitle).font(serif).textSelection(.enabled)
            Spacer()
            Button {
              _ = s.change(id) { $0.important.toggle() }
            } label: {
              Image(systemName: v.important ? "star.fill" : "star")
            }.buttonStyle(.plain).foregroundStyle(v.important ? Color.orange : muted).help("标记重要")
          }
          HStack {
            Menu {
              ForEach(Stage.allCases, id: \.self) { st in
                Button(st.rawValue) { _ = s.change(id) { $0.setStage(st) } }
              }
            } label: {
              Pill(value: v.stage.rawValue)
            }.menuStyle(.borderlessButton).fixedSize()
            Text(stamp(v.created)).font(.caption).foregroundStyle(muted)
            if !v.tags.isEmpty {
              Text(v.tags.map { "#" + $0 }.joined(separator: " ")).font(.caption).lineLimit(1)
                .foregroundStyle(pine)
            }
          }
          if !s.immersive {
            Picker("详情", selection: $s.detailTab) {
              ForEach(["思考", "验证", "关联", "行动", "轨迹"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented).labelsHidden()
          }
          if s.immersive || s.detailTab == "思考" {
            thoughts
          } else if s.detailTab == "验证" {
            validations
          } else if s.detailTab == "关联" {
            connections
          } else if s.detailTab == "行动" {
            actions
          } else {
            timeline
          }
        }.padding(24).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
      }
    }.background(paper).onAppear {
      compose = (try? s.db.get("compose-" + id.uuidString, String.self)) ?? ""
      kind = (try? s.db.get("kind-" + id.uuidString, String.self)) ?? "延伸思考"
    }
    .onChange(of: compose) { t in _ = s.attempt { try s.db.set("compose-" + id.uuidString, t) } }
    .onChange(of: kind) { t in _ = s.attempt { try s.db.set("kind-" + id.uuidString, t) } }
    .sheet(isPresented: Binding(get: { !modal.isEmpty }, set: { if !$0 { modal = "" } })) {
      switch modal {
      case "编辑原文": OriginalEditor(s: s, v: v, close: { modal = "" })
      case "整理": OrganizeEditor(s: s, v: v, close: { modal = "" })
      case "问题":
        QuestionEditor(s: s, v: v, question: pickedQuestion ?? Question(), close: { modal = "" })
      case "行动": ActionEditor(s: s, v: v, task: pickedTask ?? ActionItem(), close: { modal = "" })
      case "关联": LinkEditor(s: s, v: v, close: { modal = "" })
      case "AI": AIView(s: s, v: v)
      case "历史":
        SheetFrame(title: "原文历史版本") {
          if let old = editVersion {
            Text(stamp(old.date))
            Text(old.title).font(.headline)
            ScrollView { Text(old.text).textSelection(.enabled) }.frame(maxHeight: 340)
            Button("恢复此版本") {
              if s.change(id, { $0.edit(title: old.title, body: old.text) }) { modal = "" }
            }
          }
        }
      default: EmptyView()
      }
    }
  }
  var thoughts: some View {
    Group {
      Block(title: "原始灵感") {
        MarkdownView(text: v.body, assets: v.assets, db: s.db)
        if !v.source.isEmpty {
          Text("来源 · " + v.source).font(.caption).foregroundStyle(muted).textSelection(.enabled)
        }
        if !v.background.isEmpty {
          Divider()
          Text("背景与起因").font(.caption.bold()).foregroundStyle(muted)
          Text(v.background).textSelection(.enabled)
        }
        HStack {
          Button("编辑原文") { modal = "编辑原文" }
          Spacer()
          Button("整理") { modal = "整理" }
        }.buttonStyle(.link).font(.caption)
      }
      if !v.assets.isEmpty || !s.immersive {
        DisclosureGroup("参考资料与附件（\(v.assets.count)）") {
          VStack(alignment: .leading) {
            ForEach(v.assets) { a in
              HStack {
                Thumb(db: s.db, a: a)
                Text(a.name).lineLimit(1)
                Spacer()
                Button("另存为") {
                  if let dest = saveURL(
                    URL(fileURLWithPath: a.name).lastPathComponent,
                    UTType(filenameExtension: (a.name as NSString).pathExtension) ?? .data)
                  {
                    _ = s.attempt { try s.db.blob(a.hash).write(to: dest, options: .atomic) }
                  }
                }
                Button {
                  compose +=
                    "\n"
                    + (UTType(filenameExtension: (a.name as NSString).pathExtension)?.conforms(
                      to: .image) == true ? "!" : "") + "[" + a.name + "](asset:" + a.hash + ")\n"
                } label: {
                  Image(systemName: "text.insert")
                }.help("插入思考记录")
              }
            }
            HStack {
              Button("添加附件…") { s.importFiles(openFiles(), to: id) }
              Button("从剪贴板添加") { s.paste(to: id) }
            }
          }.padding(.top, 6)
        }
      }
      ForEach(v.entries) { e in
        Block(title: e.kind) {
          Text(stamp(e.date)).font(.caption).foregroundStyle(muted)
          MarkdownView(text: e.text, assets: v.assets, db: s.db)
        }
      }
      Block(title: "继续思考") {
        HStack {
          Picker("记录类型", selection: $kind) {
            ForEach(["延伸思考", "反对观点", "新的问题", "阶段结论", "参考资料"], id: \.self) { Text($0) }
          }.labelsHidden()
          Spacer()
          Menu("思考模板") {
            ForEach(s.config.templates) { t in
              Button(t.emoji + " " + t.name) {
                let p = t.questions.split(separator: "\n").map { "## " + $0 + "\n" }.joined(
                  separator: "\n")
                compose += (compose.isEmpty ? "" : "\n") + p
              }
            }
          }.fixedSize()
        }
        if preview {
          MarkdownView(text: compose, assets: v.assets, db: s.db)
        } else {
          TextEditor(text: $compose).font(.body).scrollContentBackground(.hidden).frame(
            minHeight: s.immersive ? 180 : 100
          ).padding(7).background(paper, in: RoundedRectangle(cornerRadius: 8))
        }
        HStack {
          Button(preview ? "编辑" : "预览") { preview.toggle() }
          Menu("插入") {
            ForEach(["标题", "引用", "清单", "表格", "代码", "公式", "流程图", "高亮"], id: \.self) { k in
              Button(k) {
                compose +=
                  "\n"
                  + ([
                    "标题": "## ", "引用": "> ", "清单": "- [ ] ",
                    "表格": "| 项目 | 内容 |\n| --- | --- |\n|  |  |",
                    "代码": "\u{60}\u{60}\u{60}swift\n\n\u{60}\u{60}\u{60}",
                    "公式": "$$\na^2 + b^2 = c^2\n$$",
                    "流程图":
                      "\u{60}\u{60}\u{60}mermaid\nflowchart TD\nA[想法] --> B[验证]\n\u{60}\u{60}\u{60}",
                    "高亮": "==重点==",
                  ][k] ?? "")
              }
            }
          }.fixedSize()
          Spacer()
          Button("保存记录") {
            let value = compose.trim
            if s.change(
              id,
              {
                $0.entries.append(Entry(kind: kind, text: value))
                $0.record(kind, String(value.prefix(90)))
              })
            {
              compose = ""
              preview = false
            }
          }.buttonStyle(AccentButton()).disabled(compose.trim.isEmpty)
        }
      }
      HStack {
        if s.focusID == id {
          Button("结束并记录专注") { _ = s.stopFocus() }
        } else {
          Picker("时长", selection: $minutes) {
            ForEach([5, 15, 30, 60, 0], id: \.self) { Text($0 == 0 ? "自由思考" : "\($0) 分钟").tag($0) }
          }.fixedSize()
          Button("开始专注") { s.startFocus(id, minutes: minutes) }
        }
        Spacer()
        Button("AI 辅助…") { modal = "AI" }
      }.font(.callout)
    }
  }
  var validations: some View {
    VStack(alignment: .leading, spacing: 12) {
      Button {
        pickedQuestion = nil
        modal = "问题"
      } label: {
        Label("提出待验证问题", systemImage: "plus")
      }.buttonStyle(AccentButton())
      ForEach(v.questions) { q in
        Block(title: q.text) {
          Pill(value: q.status)
          ForEach(
            [
              ["验证方式", q.method], ["参考资料", q.reference], ["验证结果", q.result],
              ["最终结论", q.conclusion],
            ].filter { !$0[1].isEmpty }, id: \.first
          ) { pair in
            Text(pair[0]).font(.caption.bold()).foregroundStyle(muted)
            Text(pair[1]).textSelection(.enabled)
          }
          Button("更新验证") {
            pickedQuestion = q
            modal = "问题"
          }
        }
      }
    }
  }
  var connections: some View {
    VStack(alignment: .leading, spacing: 12) {
      Button {
        modal = "关联"
      } label: {
        Label("建立关联", systemImage: "link.badge.plus")
      }.buttonStyle(AccentButton())
      ForEach(Array(s.related(id).enumerated()), id: \.offset) { _, rel in
        if let other = s.items.first(where: { $0.id == rel.0 }) {
          Block(title: other.displayTitle) {
            Pill(value: rel.1)
            Button("打开灵感") { s.open(other.id) }
          }
        }
      }
    }
  }
  var actions: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Button {
          pickedTask = nil
          modal = "行动"
        } label: {
          Label("转化为行动", systemImage: "plus")
        }.buttonStyle(AccentButton())
        if !v.project {
          Button("建立关联项目") {
            var proj = Idea(title: v.displayTitle + " · 项目", body: v.body)
            proj.project = true
            proj.category = v.category
            proj.edges = [Edge(target: id, kind: "项目成员")]
            if s.attempt({ try s.persist(proj) }) { s.open(proj.id) }
          }
        }
      }
      ForEach(v.actions) { a in
        Block(title: a.title) {
          HStack {
            Pill(value: a.kind)
            Text(a.priority)
            Spacer()
            Text("\(a.progress)%")
          }
          ProgressView(value: Double(a.progress), total: 100)
          if !a.detail.isEmpty { Text(a.detail) }
          if let d = a.due { Text("截止 " + stamp(d)).foregroundStyle(muted) }
          Button("编辑行动") {
            pickedTask = a
            modal = "行动"
          }
        }
      }
    }
  }
  var timeline: some View {
    VStack(alignment: .leading, spacing: 12) {
      ForEach(v.events.sorted { $0.date > $1.date }) { e in
        Block(title: e.kind) {
          Text(stamp(e.date)).font(.caption).foregroundStyle(muted)
          Text(e.text)
        }
      }
      if !v.versions.isEmpty {
        Block(title: "原文历史版本") {
          ForEach(v.versions.reversed()) { o in
            Button(stamp(o.date) + " · " + String((o.title.isEmpty ? o.text : o.title).prefix(30)))
            {
              editVersion = o
              modal = "历史"
            }
          }
        }
      }
    }
  }
}
struct ClockBadge: View {
  @ObservedObject var s: Workspace
  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let elapsed = max(0, Int(context.date.timeIntervalSince(s.focusStart ?? context.date)))
      let remaining = s.focusMinutes * 60 - elapsed
      let n = s.focusMinutes == 0 ? elapsed : abs(remaining)
      Text(
        (s.focusMinutes > 0 && remaining < 0 ? "已超时 " : "专注 ")
          + String(format: "%02d:%02d", n / 60, n % 60)
      ).font(.callout.monospacedDigit()).foregroundStyle(pine)
    }
  }
}
struct OriginalEditor: View {
  @ObservedObject var s: Workspace
  let v: Idea, close: () -> Void
  @ViewState var title = ""
  @ViewState var bodyText = ""
  @ViewState var bg = ""
  var body: some View {
    SheetFrame(title: "编辑原始灵感", width: 535) {
      TextField("可选标题", text: $title)
      Text("原始正文").font(.caption)
      TextEditor(text: $bodyText).frame(height: 145)
      Text("背景与起因").font(.caption)
      TextEditor(text: $bg).frame(height: 60)
      Button("保存新版本") {
        if s.change(
          v.id,
          {
            $0.edit(title: title, body: bodyText)
            if $0.background != bg {
              $0.record("背景更新", $0.background)
              $0.background = bg
            }
          })
        {
          close()
        }
      }.buttonStyle(AccentButton()).disabled(bodyText.trim.isEmpty)
    }.onAppear {
      title = v.title
      bodyText = v.body
      bg = v.background
    }
  }
}
struct OrganizeEditor: View {
  @ObservedObject var s: Workspace
  let v: Idea, close: () -> Void
  @ViewState var cat = ""
  @ViewState var tags = ""
  @ViewState var due = false
  @ViewState var date = Date()
  @ViewState var expected = 15
  @ViewState var calendar = false
  var body: some View {
    SheetFrame(title: "整理灵感") {
      Picker("分类", selection: $cat) {
        ForEach(s.config.categories) { Text($0.emoji + " " + $0.name).tag($0.name) }
      }
      TextField("标签，用空格分隔", text: $tags)
      Picker("预计思考时长", selection: $expected) {
        ForEach([5, 15, 30, 60], id: \.self) { Text("\($0) 分钟") }
      }
      Toggle("安排回顾", isOn: $due)
      if due {
        DatePicker("回顾时间", selection: $date)
        Toggle("写入系统日历", isOn: $calendar)
      }
      Button("保存") {
        if s.change(
          v.id,
          {
            $0.category = cat
            $0.tags = tags.tagList
            $0.expected = expected
            $0.reviewDate = due ? date : nil
          })
        {
          SystemBridge.schedule(
            item: v.id.uuidString, title: v.displayTitle, date: due ? date : nil, type: "回顾")
          SystemBridge.calendar(
            id: v.id.uuidString, title: "回顾 · " + v.displayTitle,
            date: due && calendar ? date : nil, store: s)
          close()
        }
      }.buttonStyle(AccentButton())
    }.onAppear {
      cat = v.category
      tags = v.tags.joined(separator: " ")
      due = v.reviewDate != nil
      date = v.reviewDate ?? dayEnd(Date())
      expected = v.expected
      calendar = UserDefaults.standard.string(forKey: "event-" + v.id.uuidString) != nil
    }
  }
}
struct QuestionEditor: View {
  @ObservedObject var s: Workspace
  let v: Idea
  @ViewState var question: Question
  let close: () -> Void
  var body: some View {
    SheetFrame(title: "验证问题") {
      TextField("想验证什么？", text: $question.text)
      Picker("验证状态", selection: $question.status) {
        ForEach(["待验证", "验证中", "已验证", "暂缓"], id: \.self) { Text($0) }
      }
      TextField("验证方式", text: $question.method)
      TextField("参考资料或网页链接", text: $question.reference)
      TextField("验证结果", text: $question.result, axis: .vertical)
      TextField("最终结论", text: $question.conclusion, axis: .vertical)
      Button("保存验证") {
        if s.change(
          v.id,
          {
            if let i = $0.questions.firstIndex(where: { $0.id == question.id }) {
              $0.questions[i] = question
            } else {
              $0.questions.append(question)
            }
            $0.record("验证更新", question.status + " · " + question.text + " " + question.result)
          })
        {
          close()
        }
      }.buttonStyle(AccentButton()).disabled(question.text.trim.isEmpty)
    }
  }
}
struct ActionEditor: View {
  @ObservedObject var s: Workspace
  let v: Idea
  @ViewState var task: ActionItem
  let close: () -> Void
  @ViewState var steps = ""
  @ViewState var due = false
  @ViewState var dueDate = Date()
  @ViewState var remind = false
  @ViewState var remindDate = Date()
  @ViewState var calendar = false
  var body: some View {
    SheetFrame(title: "行动计划", width: 500) {
      TextField("行动标题", text: $task.title)
      Picker("类型", selection: $task.kind) { ForEach(ActionItem.kinds, id: \.self) { Text($0) } }
      TextField("任务内容", text: $task.detail, axis: .vertical)
      Picker("优先级", selection: $task.priority) {
        ForEach(["低", "普通", "高"], id: \.self) { Text($0) }
      }
      DatePicker("开始时间", selection: $task.start)
      HStack {
        Toggle("截止", isOn: $due)
        if due { DatePicker("", selection: $dueDate).labelsHidden() }
      }
      HStack {
        Toggle("提醒", isOn: $remind)
        if remind { DatePicker("", selection: $remindDate).labelsHidden() }
      }
      if due { Toggle("写入系统日历", isOn: $calendar) }
      TextField("子任务，每行一项", text: $steps, axis: .vertical).lineLimit(2...4)
      ForEach(task.steps, id: \.self) { t in
        Toggle(
          t,
          isOn: Binding(
            get: { task.checked.contains(t) },
            set: { on in
              task.checked.removeAll { $0 == t }
              if on { task.checked.append(t) }
              task.progress = 100 * task.checked.count / max(1, task.steps.count)
            }))
      }
      Stepper("完成进度 \(task.progress)%", value: $task.progress, in: 0...100, step: 5)
      Button("保存行动") {
        task.steps =
          Array(
            NSOrderedSet(
              array: steps.components(separatedBy: .newlines).map(\.trim).filter { !$0.isEmpty }))
          as? [String] ?? []
        task.checked = task.checked.filter { task.steps.contains($0) }
        task.due = due ? dueDate : nil
        task.reminder = remind ? remindDate : nil
        if s.change(
          v.id,
          {
            if let i = $0.actions.firstIndex(where: { $0.id == task.id }) {
              $0.actions[i] = task
            } else {
              $0.actions.append(task)
            }
            $0.record("行动计划", task.title + " · \(task.progress)%")
          })
        {
          SystemBridge.schedule(
            item: task.id.uuidString, title: task.title,
            date: task.progress < 100 ? task.reminder : nil, type: "行动")
          SystemBridge.calendar(
            id: task.id.uuidString, title: task.title, date: due && calendar ? dueDate : nil,
            store: s)
          close()
        }
      }.buttonStyle(AccentButton()).disabled(
        task.title.trim.isEmpty || (due && dueDate < task.start))
    }.onAppear {
      steps = task.steps.joined(separator: "\n")
      due = task.due != nil
      dueDate = task.due ?? dayEnd(Date())
      remind = task.reminder != nil
      remindDate = task.reminder ?? dayEnd(Date())
      calendar = UserDefaults.standard.string(forKey: "event-" + task.id.uuidString) != nil
    }
  }
}
struct LinkEditor: View {
  @ObservedObject var s: Workspace
  let v: Idea, close: () -> Void
  @ViewState var q = ""
  @ViewState var kind = "相关主题"
  @ViewState var target: UUID?
  @ViewState var custom = ""
  var body: some View {
    SheetFrame(title: "建立灵感关联") {
      TextField("查找另一条灵感", text: $q)
      Picker("关系", selection: $kind) { ForEach(Edge.kinds + ["自定义"], id: \.self) { Text($0) } }
      if kind == "自定义" { TextField("关系名称", text: $custom) }
      List(selection: $target) {
        ForEach(
          s.items.filter {
            !$0.deleted && $0.id != v.id
              && (q.isEmpty || $0.displayTitle.localizedCaseInsensitiveContains(q))
          }
        ) { o in Text(o.displayTitle).tag(o.id) }
      }.frame(height: 165)
      Button("建立关联") {
        if let target {
          let k = kind == "自定义" ? custom.trim : kind
          if s.change(
            v.id,
            {
              if !$0.edges.contains(where: { $0.target == target && $0.kind == k }) {
                $0.edges.append(Edge(target: target, kind: k))
                $0.record("建立关联", k)
              }
            })
          {
            close()
          }
        }
      }.buttonStyle(AccentButton()).disabled(target == nil || kind == "自定义" && custom.trim.isEmpty)
    }
  }
}
