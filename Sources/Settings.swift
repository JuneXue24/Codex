import LocalAuthentication
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct SettingsView: View {
  @ObservedObject var s: Workspace
  @ViewState var tab = "通用"
  @ViewState var key = ""
  @ViewState var status = ""
  @ViewState var login = SMAppService.mainApp.status == .enabled
  @AppStorage("appearance") var appearance = "跟随系统"
  @AppStorage("sourceApp") var source = false
  @AppStorage("sourceWeb") var sourceWeb = false
  @AppStorage("hkKey") var hkKey = "I"
  @AppStorage("hkMods") var mods = "⌘⇧"
  @AppStorage("dailyEnabled") var daily = true
  @AppStorage("dailyCount") var limit = 4
  @AppStorage("autoBackup") var autoBackup = true
  @AppStorage("syncPath") var syncPath = ""
  @AppStorage("autoSync") var autoSync = false
  @AppStorage("spotlight") var spotlight = false
  @AppStorage("lockLaunch") var lockLaunch = false
  @AppStorage("workBegin") var begin = 8
  @AppStorage("workEnd") var end = 22
  @AppStorage("dailyHour") var hour = 19
  @AppStorage("apiBase") var apiBase = ""
  @AppStorage("apiModel") var model = ""
  var body: some View {
    SheetFrame(title: "设置", width: 610) {
      Picker("设置页面", selection: $tab) {
        ForEach(["通用", "分类标签", "模板", "提醒", "数据", "AI"], id: \.self) { Text($0) }
      }.pickerStyle(.segmented)
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          switch tab {
          case "通用": general
          case "分类标签": CategorySettings(s: s)
          case "模板": TemplateSettings(s: s)
          case "提醒": notifications
          case "数据": data
          default: ai
          }
          if !status.isEmpty { Text(status).font(.caption).foregroundStyle(pine) }
        }.padding(.trailing, 4).frame(maxWidth: .infinity, alignment: .leading)
      }.frame(height: 415)
    }.onChange(of: tab) { _ in status = "" }
  }
  var general: some View {
    Group {
      Block(title: "外观与捕捉") {
        Picker("外观", selection: $appearance) {
          ForEach(["跟随系统", "浅色", "深色"], id: \.self) { Text($0) }
        }.onChange(of: appearance) { v in
          NSApp.appearance = v == "跟随系统" ? nil : NSAppearance(named: v == "深色" ? .darkAqua : .aqua)
        }
        HStack {
          Text("全局快捷键")
          Picker("", selection: $mods) {
            ForEach(["⌘⇧", "⌘⌥", "⌃⌥", "⌃⇧"], id: \.self) { Text($0) }
          }.labelsHidden()
          Picker("", selection: $hkKey) {
            ForEach(Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init), id: \.self) { Text($0) }
          }.labelsHidden()
          Button("应用") { s.setupHotKey() }
        }
        Toggle("捕捉时记录前台应用名称", isOn: $source)
        Toggle("允许读取 Safari 或 Chrome 当前网页地址", isOn: $sourceWeb)
        Toggle(
          "登录 Mac 时启动",
          isOn: Binding(
            get: { login },
            set: { on in
              do {
                if on {
                  try SMAppService.mainApp.register()
                } else {
                  try SMAppService.mainApp.unregister()
                }
                login = SMAppService.mainApp.status == .enabled
                status = login ? "登录项已开启" : "登录项状态已更新，可在系统设置中查看。"
              } catch { status = error.localizedDescription }
            }))
      }
      Block(title: "每日回顾") {
        Toggle("显示每日推荐", isOn: $daily)
        Stepper("每日推荐 \(limit) 条", value: $limit, in: 1...20)
      }
      Block(title: "系统搜索与锁定") {
        Toggle("允许 Spotlight 索引标题、正文摘要与标签", isOn: $spotlight).onChange(of: spotlight) { _ in
          SystemBridge.rebuildSpotlight(s)
        }
        Toggle(
          "启动和 Mac 睡眠后锁定工作台",
          isOn: Binding(
            get: { lockLaunch },
            set: { value in
              let ctx = LAContext()
              if value && !ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) {
                status = "请先设置 Mac 登录密码。"
              } else {
                lockLaunch = value
              }
            }))
        Button("立即锁定") {
          s.settings = false
          s.lockWindows()
        }
      }
    }
  }
  var notifications: some View {
    Group {
      Block(title: "系统通知") {
        ForEach(["每日", "回顾", "搁置", "验证", "截止", "行动"], id: \.self) { kind in
          NotificationToggle(s: s, kind: kind)
        }
        Stepper("每日回顾时间 \(hour):00", value: $hour, in: 0...23)
        Stepper("工作时段开始 \(begin):00", value: $begin, in: 0...max(0, end - 1))
        Stepper("工作时段结束 \(end):00", value: $end, in: min(24, begin + 1)...24)
        Button("更新提醒计划") {
          SystemBridge.refreshNotifications(s)
          status = "已按当前工作时段重新安排。"
        }
      }
    }
  }
  var data: some View {
    Group {
      Block(title: "本地数据") {
        Toggle("每天自动备份本地数据库", isOn: $autoBackup)
        HStack {
          Button("创建完整 ZIP 备份…") {
            if let url = saveURL("IdeaBox-" + stamp(Date()).prefix(10) + ".zip", .zip) {
              if s.attempt({ try Exchange.backup(s.db, to: url) }) { status = "完整备份已保存。" }
            }
          }
          Button("恢复或导入…") { importData() }
          Button("打开备份文件夹") {
            _ = s.attempt {
              let folder = s.db.folder.appendingPathComponent("Backups")
              try fm.createDirectory(at: folder, withIntermediateDirectories: true)
              NSWorkspace.shared.open(folder)
            }
          }
        }
        Text("ZIP、导出文件和同步目录保存可移植的明文副本。请妥善保管。").font(.caption).foregroundStyle(muted)
        if s.db.encrypted {
          Pill(value: "数据库内容与附件已加密")
        } else {
          Button("启用本地加密…") {
            if confirm("加密本机数据", "本机钥匙串将保存解密密钥。更换 Mac 前请导出完整 ZIP 备份。以往生成的备份仍保持原格式。", "启用加密") {
              if s.attempt({ try s.db.enableEncryption() }) { status = "已通过 AES-GCM 加密本地记录、草稿与附件。" }
            }
          }
        }
      }
      Block(title: "OneDrive 文件夹同步") {
        Text(syncPath.isEmpty ? "未选择同步目录" : syncPath).font(.caption).textSelection(.enabled)
        HStack {
          Button("选择目录…") {
            if let url = openFiles(multiple: false, folders: true).first { syncPath = url.path }
          }
          Button("立即同步") { s.syncFolder(URL(fileURLWithPath: syncPath)) }.disabled(
            syncPath.isEmpty || s.syncing)
          if !syncPath.isEmpty {
            Button("关闭同步") {
              autoSync = false
              syncPath = ""
            }
          }
        }
        Toggle("每 2 分钟同步一次", isOn: $autoSync).disabled(syncPath.isEmpty)
        Text(s.syncStatus).font(.caption).foregroundStyle(muted)
      }
    }
  }
  var ai: some View {
    Block(title: "兼容 Chat Completions 的服务") {
      TextField("服务地址，例如 https://example.com/v1", text: $apiBase)
      TextField("模型名称", text: $model)
      SecureField("新的 API Key", text: $key)
      HStack {
        Button("将密钥存入钥匙串") {
          if s.attempt({ try Keyring.put("ai-api", Data(key.utf8)) }) {
            key = ""
            status = "密钥已保存。"
          }
        }.disabled(key.isEmpty)
        Button("清除密钥") { if s.attempt({ try Keyring.put("ai-api", Data()) }) { status = "已清除密钥。" } }
      }
      Text("每次使用前都会显示接收服务和待发送文字，生成的内容由你决定是否追加。").font(.caption).foregroundStyle(muted)
    }
  }
  func importData() {
    guard
      let url = openFiles(
        multiple: false,
        types: [
          .zip, .json, .plainText, UTType(filenameExtension: "md") ?? .text,
          UTType(filenameExtension: "sqlite") ?? .data,
        ]
      ).first
    else { return }
    let ext = url.pathExtension.lowercased()
    if ["zip", "sqlite", "json"].contains(ext)
      && !confirm("合并到当前工作台？", "相同版本会跳过，分歧版本会保留为冲突副本。", "导入")
    {
      return
    }
    _ = s.attempt {
      switch ext {
      case "zip":
        let n = try Exchange.restore(s.db, from: url)
        try s.load()
        status = "已合并 \(n) 条记录。"
      case "sqlite":
        let tmp = try Exchange.temporary()
        defer { try? fm.removeItem(at: tmp) }
        try fm.copyItem(at: url, to: tmp.appendingPathComponent("ideas.sqlite"))
        let other = try Database(tmp)
        let pack = tmp.appendingPathComponent("restore.zip")
        try Exchange.backup(other, to: pack)
        let n = try Exchange.restore(s.db, from: pack)
        try s.load()
        status = "已从快照恢复 \(n) 条。"
      case "json":
        let values = try JSONDecoder().decode([Idea].self, from: Data(contentsOf: url))
        for v in values {
          for a in v.assets where try !s.db.hasBlob(a.hash) {
            throw Problem("这份 JSON 引用了本机缺少的附件，请使用完整 ZIP 备份恢复。")
          }
        }
        let n = try s.db.transaction { try Exchange.merge(values, db: s.db) }
        try s.load()
        status = "已合并 \(n) 条。"
      default:
        let text = try String(contentsOf: url, encoding: .utf8)
        guard !text.trim.isEmpty else { throw Problem("文件没有正文。") }
        var v = Idea(title: url.deletingPathExtension().lastPathComponent, body: text)
        v.record("灵感产生", "从文件导入")
        try s.persist(v)
        status = "已导入收件箱。"
      }
    }
  }
}
struct NotificationToggle: View {
  @ObservedObject var s: Workspace
  let kind: String
  @ViewState var on = false
  var body: some View {
    Toggle(
      ["每日": "每日回顾", "回顾": "自定义回顾", "搁置": "长期未思考", "验证": "待验证问题", "截止": "项目或任务截止", "行动": "行动任务提醒"][
        kind] ?? kind,
      isOn: Binding(
        get: { on },
        set: { value in
          if value {
            SystemBridge.center.requestAuthorization(options: [.alert, .sound]) { allowed, e in
              DispatchQueue.main.async {
                on = allowed
                UserDefaults.standard.set(allowed, forKey: "notify-" + kind)
                if !allowed { s.report(Problem(e?.localizedDescription ?? "请在系统设置里允许拾念发送通知。")) }
                SystemBridge.refreshNotifications(s)
              }
            }
          } else {
            on = false
            UserDefaults.standard.set(false, forKey: "notify-" + kind)
            SystemBridge.refreshNotifications(s)
          }
        })
    ).onAppear { on = UserDefaults.standard.bool(forKey: "notify-" + kind) }
  }
}
struct CategorySettings: View {
  @ObservedObject var s: Workspace
  @ViewState var c = Category(name: "", emoji: "💭", color: "39766A")
  @ViewState var editing = false
  @ViewState var merge = ""
  @ViewState var into = ""
  @ViewState var tag = ""
  @ViewState var newTag = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Block(title: "分类") {
        ForEach(Array(s.config.categories.enumerated()), id: \.element.id) { i, cat in
          HStack {
            Circle().fill(Color(hex: cat.color)).frame(width: 9, height: 9)
            Text((cat.parent.isEmpty ? "" : cat.parent + " / ") + cat.emoji + " " + cat.name)
            Spacer()
            Button("↑") {
              var cfg = s.config
              cfg.categories.swapAt(i, i - 1)
              s.saveConfig(cfg)
            }.disabled(i == 0)
            Button("↓") {
              var cfg = s.config
              cfg.categories.swapAt(i, i + 1)
              s.saveConfig(cfg)
            }.disabled(i + 1 == s.config.categories.count)
            Button("编辑") {
              c = cat
              editing = true
            }
          }
        }
        Button("添加分类") {
          c = Category(name: "", emoji: "💭", color: palette.randomElement()!)
          editing = true
        }
      }
      Block(title: "合并分类") {
        HStack {
          Picker("从", selection: $merge) {
            Text("选择").tag("")
            ForEach(s.config.categories.filter { $0.name != "未分类" }) { Text($0.name).tag($0.name) }
          }
          Picker("到", selection: $into) {
            Text("选择").tag("")
            ForEach(s.config.categories) { Text($0.name).tag($0.name) }
          }
          Button("合并") {
            if confirm("合并分类？", "“" + merge + "”中的记录将移至“" + into + "”。", "合并") {
              rename(merge, into, remove: true)
              merge = ""
            }
          }.disabled(merge.isEmpty || into.isEmpty || merge == into)
        }
      }
      Block(title: "标签合并或重命名") {
        Picker("已有标签", selection: $tag) {
          Text("选择").tag("")
          ForEach(Set(s.items.flatMap(\.tags)).sorted(), id: \.self) { Text($0) }
        }
        TextField("目标标签", text: $newTag)
        Button("应用") {
          for v in s.items where v.tags.contains(tag) {
            _ = s.change(v.id) {
              $0.tags = Array(Set($0.tags.filter { $0 != tag } + [newTag.trim])).sorted()
            }
          }
          tag = ""
          newTag = ""
        }.disabled(tag.isEmpty || newTag.trim.isEmpty)
      }
    }.sheet(isPresented: $editing) {
      SheetFrame(title: "分类") {
        TextField("名称", text: $c.name).disabled(
          s.config.categories.first { $0.id == c.id }?.name == "未分类")
        TextField("Emoji", text: $c.emoji)
        TextField("颜色（六位十六进制）", text: $c.color)
        Picker("上级分类", selection: $c.parent) {
          Text("无").tag("")
          ForEach(parents) { Text($0.name).tag($0.name) }
        }
        Button("保存") {
          var cfg = s.config
          let old = cfg.categories.first { $0.id == c.id }
          c.name = c.name.trim
          if let i = cfg.categories.firstIndex(where: { $0.id == c.id }) {
            cfg.categories[i] = c
          } else {
            cfg.categories.append(c)
          }
          s.saveConfig(cfg)
          if let old, old.name != c.name { rename(old.name, c.name, remove: false) }
          editing = false
        }.buttonStyle(AccentButton()).disabled(
          c.name.trim.isEmpty || c.color.count != 6 || Int(c.color, radix: 16) == nil
            || s.config.categories.contains { $0.id != c.id && $0.name == c.name.trim })
      }
    }
  }
  var parents: [Category] {
    s.config.categories.filter { item in
      var name = item.name
      var seen = Set<String>()
      while !name.isEmpty && seen.insert(name).inserted {
        if name == c.name { return false }
        name = s.config.categories.first { $0.name == name }?.parent ?? ""
      }
      return true
    }
  }
  func rename(_ old: String, _ new: String, remove: Bool) {
    for v in s.items where v.category == old { _ = s.change(v.id) { $0.category = new } }
    var cfg = s.config
    if remove { cfg.categories.removeAll { $0.name == old } }
    for i in cfg.categories.indices where cfg.categories[i].parent == old {
      cfg.categories[i].parent = cfg.categories[i].name == new ? "" : new
    }
    s.saveConfig(cfg)
  }
}
struct TemplateSettings: View {
  @ObservedObject var s: Workspace
  @ViewState var t = ThinkTemplate(name: "", questions: "")
  @ViewState var edit = false
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(s.config.templates) { v in
        HStack {
          Circle().fill(Color(hex: v.color)).frame(width: 9, height: 9)
          Text(v.emoji + " " + v.name)
          Spacer()
          Button("编辑") {
            t = v
            edit = true
          }
          Button("复制") {
            var copy = v
            copy.id = UUID()
            copy.name += " 副本"
            var c = s.config
            c.templates.append(copy)
            s.saveConfig(c)
          }
          Button("删除") {
            if confirm("删除模板？", "已保存的思考记录会保留。", "删除") {
              var c = s.config
              c.templates.removeAll { $0.id == v.id }
              s.saveConfig(c)
            }
          }
        }.padding(8).background(panel, in: RoundedRectangle(cornerRadius: 7))
      }
      Button("新增模板") {
        t = ThinkTemplate(name: "", questions: "")
        edit = true
      }.buttonStyle(AccentButton())
    }.sheet(isPresented: $edit) {
      SheetFrame(title: "思考模板") {
        TextField("模板名称", text: $t.name)
        HStack {
          TextField("Emoji", text: $t.emoji)
          TextField("六位主题色", text: $t.color)
        }
        Text("引导问题，每行一个").font(.headline)
        TextEditor(text: $t.questions).frame(height: 160)
        Button("保存") {
          var c = s.config
          if let i = c.templates.firstIndex(where: { $0.id == t.id }) {
            c.templates[i] = t
          } else {
            c.templates.append(t)
          }
          s.saveConfig(c)
          edit = false
        }.buttonStyle(AccentButton()).disabled(
          t.name.trim.isEmpty || t.color.count != 6 || Int(t.color, radix: 16) == nil)
      }
    }
  }
}
