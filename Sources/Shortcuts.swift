import AppIntents
import AppKit

struct CaptureIntent: AppIntent {
  static var title: LocalizedStringResource = "记录一条灵感"
  static var description = IntentDescription("在拾念快速记录窗口中打开文字，确认后保存。")
  static var openAppWhenRun = true
  @Parameter(title: "灵感内容") var content: String?
  @MainActor func perform() async throws -> some IntentResult {
    guard let app = NSApp.delegate as? AppDelegate, app.s != nil else { throw Problem("请先打开拾念。") }
    guard !app.s.locked else {
      app.mainWindow()
      throw Problem("请先解锁拾念。")
    }
    if let content, !content.isEmpty { app.prefill(content) } else { app.capture() }
    return .result()
  }
}
struct IdeaBoxShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: CaptureIntent(), phrases: ["用\(.applicationName)记录灵感"], shortTitle: "快速记录",
      systemImageName: "square.and.pencil")
  }
}
