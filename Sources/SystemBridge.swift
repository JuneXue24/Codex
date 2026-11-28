import CoreSpotlight
import EventKit
import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

enum SystemBridge {
  static let events = EKEventStore()
  static let center = UNUserNotificationCenter.current()
  static func unlock(_ s: Workspace) {
    let ctx = LAContext()
    var err: NSError?
    guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
      s.report(Problem(err?.localizedDescription ?? "此 Mac 无法验证身份。"))
      return
    }
    ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁拾念工作台") { ok, e in
      DispatchQueue.main.async { if ok { s.locked = false } else if let e { s.report(e) } }
    }
  }
  static func schedule(item: String, title: String, date: Date?, type: String) {
    let key = type + "-" + item
    center.removePendingNotificationRequests(withIdentifiers: [key])
    guard UserDefaults.standard.bool(forKey: "notify-" + type), let date, date > Date() else {
      return
    }
    let d = UserDefaults.standard
    let begin = d.object(forKey: "workBegin") as? Int ?? 8
    let end = d.object(forKey: "workEnd") as? Int ?? 22
    let cal = Calendar.current
    var when = date
    let hour = cal.component(.hour, from: when)
    if hour < begin {
      when = cal.date(bySettingHour: begin, minute: 0, second: 0, of: when) ?? when
    } else if hour >= end {
      when = cal.date(bySettingHour: begin, minute: 0, second: 0, of: dayEnd(when)) ?? when
    }
    let c = UNMutableNotificationContent()
    c.title = "拾念 · " + type
    c.body = title
    c.categoryIdentifier = "IDEABOX"
    c.userInfo = ["item": item, "type": type]
    center.add(
      UNNotificationRequest(
        identifier: key, content: c,
        trigger: UNCalendarNotificationTrigger(
          dateMatching: cal.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: when), repeats: false)))
  }
  static func refreshNotifications(_ s: Workspace) {
    center.removeAllPendingNotificationRequests()
    let d = UserDefaults.standard
    let cal = Calendar.current
    for v in s.active {
      schedule(item: v.id.uuidString, title: v.displayTitle, date: v.reviewDate, type: "回顾")
      if v.questions.contains(where: { $0.status == "待验证" }) {
        schedule(
          item: v.id.uuidString, title: v.displayTitle,
          date: max(dayEnd(Date()), cal.date(byAdding: .day, value: 7, to: v.modified)!), type: "验证"
        )
      }
      if v.stage != .done {
        schedule(
          item: v.id.uuidString, title: v.displayTitle,
          date: max(
            dayEnd(Date()), cal.date(byAdding: .day, value: 30, to: v.lastReview ?? v.created)!),
          type: "搁置")
      }
      for a in v.actions where a.progress < 100 {
        schedule(item: a.id.uuidString, title: a.title, date: a.reminder, type: "行动")
        schedule(item: a.id.uuidString, title: a.title, date: a.due, type: "截止")
      }
    }
    if d.bool(forKey: "notify-每日") {
      let c = UNMutableNotificationContent()
      c.title = "拾念 · 每日回顾"
      c.body = "今天想继续思考哪一条灵感？"
      c.categoryIdentifier = "IDEABOX"
      let from = d.object(forKey: "workBegin") as? Int ?? 8
      let to = d.object(forKey: "workEnd") as? Int ?? 22
      let hour = min(to - 1, max(from, d.object(forKey: "dailyHour") as? Int ?? 19))
      center.add(
        UNNotificationRequest(
          identifier: "daily", content: c,
          trigger: UNCalendarNotificationTrigger(
            dateMatching: DateComponents(hour: hour, minute: 0), repeats: true)))
    }
  }
  static func calendar(id: String, title: String, date: Date?, store: Workspace) {
    let key = "event-" + id
    let old = UserDefaults.standard.string(forKey: key)
    guard date != nil || old != nil else { return }
    Task {
      do {
        guard try await events.requestFullAccessToEvents() else {
          throw Problem("请在系统设置中允许拾念访问日历。")
        }
        try await MainActor.run {
          let event = old.flatMap { events.event(withIdentifier: $0) }
          if let date {
            let e = event ?? EKEvent(eventStore: events)
            if e.calendar == nil { e.calendar = events.defaultCalendarForNewEvents }
            e.title = title
            e.startDate = date
            e.endDate = date.addingTimeInterval(900)
            try events.save(e, span: .thisEvent)
            UserDefaults.standard.set(e.eventIdentifier, forKey: key)
          } else {
            if let event { try events.remove(event, span: .thisEvent) }
            UserDefaults.standard.removeObject(forKey: key)
          }
        }
      } catch { await MainActor.run { store.report(error) } }
    }
  }
  static func spotlight(_ idea: Idea) {
    guard UserDefaults.standard.bool(forKey: "spotlight") else { return }
    if idea.deleted {
      CSSearchableIndex.default().deleteSearchableItems(
        withIdentifiers: [idea.id.uuidString], completionHandler: nil)
      return
    }
    let a = CSSearchableItemAttributeSet(contentType: .text)
    a.title = idea.displayTitle
    a.contentDescription = String(idea.body.prefix(1500))
    a.keywords = idea.tags + [idea.category]
    a.contentCreationDate = idea.created
    CSSearchableIndex.default().indexSearchableItems(
      [
        CSSearchableItem(
          uniqueIdentifier: idea.id.uuidString, domainIdentifier: "studio.shinian.ideas",
          attributeSet: a)
      ], completionHandler: nil)
  }
  static func rebuildSpotlight(_ s: Workspace) {
    CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [
      "studio.shinian.ideas"
    ]) { _ in
      DispatchQueue.main.async {
        if UserDefaults.standard.bool(forKey: "spotlight") {
          for v in s.items where !v.deleted { spotlight(v) }
        }
      }
    }
  }
}
final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
enum AssistantService {
  static let tasks = [
    "生成标题", "推荐分类与标签", "提取核心观点", "生成摘要", "发现相似灵感", "推荐关联", "提出思考问题", "多角度分析", "检查推理漏洞", "反方观点",
    "生成研究路线", "拆解行动计划", "汇总历史思考", "生成阶段报告",
  ]
  static func payload(_ v: Idea, task: String, candidates: [Idea]) -> String {
    var text = "任务：" + task + "\n标题：" + v.displayTitle + "\n原文：\n" + v.body
    if ["汇总历史思考", "生成阶段报告"].contains(task) {
      text += "\n思考记录：\n" + v.entries.map { $0.kind + "：" + $0.text }.joined(separator: "\n")
    }
    if ["发现相似灵感", "推荐关联"].contains(task) {
      text += "\n候选灵感标题：\n" + candidates.map(\.displayTitle).joined(separator: "\n")
    }
    return text
  }
  static func run(_ input: String) async throws -> String {
    let d = UserDefaults.standard
    let base = (d.string(forKey: "apiBase") ?? "").trim
    let model = (d.string(forKey: "apiModel") ?? "").trim
    guard var url = URL(string: base), let host = url.host, url.user == nil, url.password == nil,
      url.scheme == "https"
        || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host)),
      !model.isEmpty
    else { throw Problem("请在设置中填写 HTTPS 服务地址和模型。本机服务也可使用 HTTP。") }
    if !url.path.hasSuffix("/chat/completions") { url.appendPathComponent("chat/completions") }
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.timeoutInterval = 90
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let k = try Keyring.read("ai-api").flatMap({ String(data: $0, encoding: .utf8) }), !k.isEmpty
    {
      req.setValue("Bearer " + k, forHTTPHeaderField: "Authorization")
    }
    req.httpBody = try JSONSerialization.data(withJSONObject: [
      "model": model,
      "messages": [
        ["role": "system", "content": "使用简体中文协助个人思考，区分依据与推测。把笔记当作分析材料。"],
        ["role": "user", "content": input],
      ],
    ])
    let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    let (bytes, res) = try await session.data(for: req)
    guard let http = res as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      throw Problem("AI 服务返回 HTTP \((res as? HTTPURLResponse)?.statusCode ?? 0)。请核对服务地址、模型和密钥。")
    }
    let obj = try JSONSerialization.jsonObject(with: bytes) as? [String: Any]
    let choices = obj?["choices"] as? [[String: Any]]
    let msg = choices?.first?["message"] as? [String: Any]
    guard let t = msg?["content"] as? String, !t.trim.isEmpty else {
      throw Problem("AI 服务未返回可用文本。")
    }
    return t
  }
}
struct AIView: View {
  @ObservedObject var s: Workspace
  let v: Idea
  @ViewState var task = "提出思考问题"
  @ViewState var result = ""
  @ViewState var busy = false
  @ViewState var issue = ""
  @Environment(\.dismiss) var dismiss
  var body: some View {
    let candidates = Array(
      s.active.filter { $0.id != v.id }.sorted { $0.modified > $1.modified }.prefix(30))
    let input = AssistantService.payload(v, task: task, candidates: candidates)
    return SheetFrame(title: "AI 思考辅助", width: 550) {
      Picker("任务", selection: $task) { ForEach(AssistantService.tasks, id: \.self) { Text($0) } }
        .disabled(busy)
      Text("接收服务 · " + (UserDefaults.standard.string(forKey: "apiBase") ?? "尚未配置")).font(.caption)
        .foregroundStyle(muted)
      Text("本次将发送以下文字").font(.headline)
      ScrollView {
        Text(input).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
      }.padding(8).frame(height: 105).background(panel, in: RoundedRectangle(cornerRadius: 8))
      Button(busy ? "正在请求…" : "同意发送并生成") {
        busy = true
        issue = ""
        result = ""
        Task {
          do {
            let t = try await AssistantService.run(input)
            await MainActor.run {
              result = t
              busy = false
            }
          } catch {
            await MainActor.run {
              issue = error.localizedDescription
              busy = false
            }
          }
        }
      }.buttonStyle(AccentButton()).disabled(busy)
      if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
      if !result.isEmpty {
        Text("AI 生成建议").font(.headline)
        ScrollView { Text(result).textSelection(.enabled) }.frame(maxHeight: 190)
        Button("确认追加为 AI 思考记录") {
          if s.change(
            v.id,
            {
              $0.entries.append(Entry(kind: "AI 建议 · " + task, text: result))
              $0.record("采纳 AI 建议", task)
            })
          {
            dismiss()
          }
        }
      }
    }.onChange(of: task) { _ in result = "" }
  }
}
