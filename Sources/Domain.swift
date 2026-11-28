import CryptoKit
import Foundation

enum Stage: String, Codable, CaseIterable {
  case new = "新灵感"
  case waiting = "待思考"
  case thinking = "思考中"
  case verify = "待验证"
  case ready = "可执行"
  case done = "已完成"
  case archived = "已归档"
  var symbol: String {
    switch self {
    case .new: return "lightbulb"
    case .waiting: return "tray"
    case .thinking: return "brain"
    case .verify: return "magnifyingglass"
    case .ready: return "paperplane"
    case .done: return "checkmark.circle"
    case .archived: return "archivebox"
    }
  }
}
struct Entry: Identifiable, Codable, Equatable {
  var id = UUID()
  var date = Date()
  var kind: String
  var text: String
}
struct Asset: Identifiable, Codable, Equatable {
  var id = UUID()
  var name: String
  var hash: String
}
struct Question: Identifiable, Codable, Equatable {
  var id = UUID()
  var text = ""
  var status = "待验证"
  var method = ""
  var reference = ""
  var result = ""
  var conclusion = ""
}
struct ActionItem: Identifiable, Codable, Equatable {
  var id = UUID()
  var kind = "待办事项"
  var title = ""
  var detail = ""
  var priority = "普通"
  var start = Date()
  var due: Date?
  var reminder: Date?
  var steps: [String] = [], checked: [String] = [], progress = 0
  static let kinds = ["待办事项", "研究任务", "学习计划", "文章选题", "产品需求", "独立项目", "实验计划"]
}
struct Edge: Identifiable, Codable, Equatable {
  var id = UUID()
  var target: UUID
  var kind: String
  static let kinds = ["相关主题", "延伸关系", "因果关系", "支撑关系", "对立观点", "共同问题", "前置知识", "解决方案", "项目成员"]
}
struct Original: Identifiable, Codable, Equatable {
  var id = UUID()
  var date = Date()
  var title: String
  var text: String
}
struct Session: Identifiable, Codable, Equatable {
  var id = UUID()
  var date = Date()
  var seconds: Int
}
struct Idea: Identifiable, Codable, Equatable {
  var id = UUID()
  var revision = UUID()
  var ancestors: [UUID] = []
  var created = Date()
  var modified = Date()
  var title: String, body: String, category = "未分类", tags: [String] = [], stage = Stage.new
  var important = false, deleted = false, project = false, source = "", background = ""
  var lastReview: Date?, reviewDate: Date?, expected = 15
  var entries: [Entry] = [], events: [Entry] = [], versions: [Original] = [],
    questions: [Question] = [], actions: [ActionItem] = [], edges: [Edge] = [],
    assets: [Asset] = [], sessions: [Session] = []
  var displayTitle: String {
    title.trim.isEmpty
      ? String(body.trim.split(separator: "\n").first.map(String.init)?.prefix(44) ?? "灵感") : title
  }
  var searchText: String {
    let base = [displayTitle, body, category, tags.joined(separator: " "), source, background]
    let extra =
      entries.map(\.text)
      + questions.map {
        [$0.text, $0.method, $0.reference, $0.result, $0.conclusion].joined(separator: " ")
      } + assets.map(\.name) + actions.map { $0.title + " " + $0.detail }
    return (base + extra).joined(separator: "\n").folded
  }
  mutating func record(_ kind: String, _ text: String) {
    events.append(Entry(kind: kind, text: text))
  }
  mutating func advance() {
    ancestors.append(revision)
    revision = UUID()
    modified = Date()
  }
  mutating func edit(title: String, body: String) {
    guard self.title != title || self.body != body else { return }
    versions.append(Original(title: self.title, text: self.body))
    self.title = title
    self.body = body
    record("原文修改", "保存了新的原文版本")
  }
  mutating func setStage(_ s: Stage) {
    if stage != s {
      record("状态变化", "\(stage.rawValue) → \(s.rawValue)")
      stage = s
    }
  }
}
struct Category: Identifiable, Codable, Equatable {
  var id = UUID()
  var name: String
  var emoji: String
  var color: String
  var parent: String = ""
  static var defaults: [Self] {
    zip(
      ["技术学习", "科学研究", "产品创意", "投资研究", "工作思考", "知识积累", "个人成长", "生活感悟", "随机问题", "未分类"],
      ["💻", "🔬", "🛠️", "📈", "💼", "📚", "🌱", "🌏", "❓", "💭"]
    ).enumerated().map { Self(name: $1.0, emoji: $1.1, color: palette[$0 % palette.count]) }
  }
}
let palette = ["39766A", "7586B3", "BD8657", "AF6973", "867AB3", "6397A0", "83996B", "CE9255"]
struct ThinkTemplate: Identifiable, Codable, Equatable {
  var id = UUID()
  var name: String
  var emoji = "✦"
  var color = "39766A"
  var questions: String
  static var defaults: [Self] {
    [
      Self(
        name: "通用思考",
        questions: "我的想法是什么？\n为什么值得思考？\n它解决了什么问题？\n判断依据是什么？\n存在哪些不确定性？\n还有其他解释吗？\n下一步可以做什么？"),
      Self(
        name: "产品创意", emoji: "🛠️", questions: "用户痛点\n目标用户\n核心功能\n使用场景\n现有解决方案\n差异化优势\n技术可行性\n最小可行产品"),
      Self(name: "技术研究", emoji: "🔬", questions: "技术问题\n已知知识\n未知知识\n原理分析\n技术方案\n实验验证\n测试结果\n最终总结"),
      Self(
        name: "投资研究", emoji: "📈", questions: "核心假设\n行业背景\n公司及竞争格局\n支撑证据\n反面证据\n关键风险\n待验证指标\n后续跟踪事项"),
      Self(name: "工作复盘", emoji: "💼", questions: "事件背景\n实际表现\n问题分析\n原因假设\n改进策略\n后续验证"),
      Self(name: "开放式思考", emoji: "🌱", questions: ""),
    ]
  }
}
struct LibraryConfig: Codable {
  var categories = Category.defaults
  var templates = ThinkTemplate.defaults
  var revision: UUID?
  var ancestors: [UUID]?
  mutating func advance() {
    if let revision { ancestors = (ancestors ?? []) + [revision] }
    revision = UUID()
  }
}
struct CaptureDraft: Codable, Equatable {
  var title = "", body = "", category = "未分类", tags = "", source = "", assets: [Asset] = []
}
extension String {
  var trim: String { trimmingCharacters(in: .whitespacesAndNewlines) }
  var folded: String {
    folding(
      options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
  }
  var tagList: [String] {
    var seen = Set<String>()
    return components(separatedBy: CharacterSet(charactersIn: "#,，、 \n")).map(\.trim).filter {
      !$0.isEmpty && seen.insert($0).inserted
    }
  }
}
func digest(_ data: Data) -> String {
  SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}
struct Problem: LocalizedError {
  var message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
func rank(_ idea: Idea, minutes: Int?, now: Date = Date()) -> Double {
  let days = max(0, now.timeIntervalSince(idea.lastReview ?? idea.created) / 86400)
  var value = 1 + min(days, 180) / 8 + (idea.important ? 5 : 0)
  if idea.reviewDate.map({ $0 <= now }) == true { value += 20 }
  if !idea.entries.contains(where: { $0.kind == "阶段结论" }) { value += 1 }
  if let minutes { value /= 1 + Double(abs(idea.expected - minutes)) / 8 }
  return value
}
