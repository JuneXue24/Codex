import AppKit
import Carbon
import Combine
import CoreSpotlight
import Darwin
import SwiftUI
import UserNotifications

@main enum IdeaBoxMain {
  static func main() {
    if CommandLine.arguments.contains("--self-test") {
      do {
        try Diagnostics.run()
        return
      } catch {
        fputs("SELF TEST FAILED: \(error)\n", stderr)
        exit(2)
      }
    }
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { application.run() }
  }
}
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate,
  UNUserNotificationCenterDelegate
{
  var s: Workspace!, window: NSWindow!, panel: CapturePanel?, status: NSStatusItem!,
    hotKey: EventHotKeyRef?, handler: EventHandlerRef?, oldKey = "", oldMods = "",
    previous: NSRunningApplication?, timer: Timer?, mic = Recorder(), keeping: AnyCancellable?
  var smoke: Bool {
    CommandLine.arguments.contains("--smoke-test")
      || Bundle.main.object(forInfoDictionaryKey: "IdeaBoxTestMode") as? Bool == true
  }
  func applicationDidFinishLaunching(_ n: Notification) {
    do {
      let url =
        smoke
        ? try Exchange.temporary()
        : try fm.url(
          for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("IdeaBox", isDirectory: true)
      let state = Workspace(db: try Database(url))
      s = state
      let appearance = UserDefaults.standard.string(forKey: "appearance")
      if appearance == "浅色" || appearance == "深色" {
        NSApp.appearance = NSAppearance(named: appearance == "深色" ? .darkAqua : .aqua)
      }
      s.locked = !smoke && UserDefaults.standard.bool(forKey: "lockLaunch")
      window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1170, height: 775),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered, defer: false)
      window.title = appTitle
      window.titlebarAppearsTransparent = true
      window.isReleasedWhenClosed = false
      window.minSize = NSSize(width: 850, height: 530)
      window.contentView = NSHostingView(
        rootView: RootView(s: s).environment(\.locale, Locale(identifier: "zh_CN")))
      window.center()
      if !smoke { window.setFrameAutosaveName("IdeaBox.Main") }
      s.capture = { [weak self] in self?.capture() }
      s.closeCapture = { [weak self] in self?.hideCapture() }
      s.showMain = { [weak self] in self?.mainWindow() }
      s.setupHotKey = { [weak self] in self?.registerKey() }
      s.lockWindows = { [weak self] in self?.lock() }
      makeMenus()
      status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
      status.button?.image = NSImage(
        systemSymbolName: "square.stack.3d.up.fill", accessibilityDescription: "拾念")
      let menu = NSMenu()
      menu.delegate = self
      status.menu = menu
      try s.load()
      mainWindow()
      if smoke {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.runSmoke() }
        return
      }
      installHotKey()
      NSApp.servicesProvider = self
      NSUpdateDynamicServices()
      SystemBridge.center.delegate = self
      SystemBridge.center.setNotificationCategories([
        UNNotificationCategory(
          identifier: "IDEABOX",
          actions: [UNNotificationAction(identifier: "snooze", title: "一小时后提醒", options: [])],
          intentIdentifiers: [], options: [])
      ])
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
      maintenance()
      timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
        self?.maintenance()
      }
    } catch {
      if smoke {
        fputs("SMOKE ERROR: \(error)\n", stderr)
        exit(1)
      }
      let a = NSAlert(error: error)
      a.runModal()
      NSApp.terminate(nil)
    }
  }
  func maintenance() {
    let d = UserDefaults.standard
    if d.bool(forKey: "autoSync"), let path = d.string(forKey: "syncPath"), !path.isEmpty {
      s.syncFolder(URL(fileURLWithPath: path))
    }
    if d.object(forKey: "autoBackup") as? Bool ?? true {
      let db = s.db
      DispatchQueue.global(qos: .utility).async {
        do {
          let folder = db.folder.appendingPathComponent("Backups")
          try fm.createDirectory(at: folder, withIntermediateDirectories: true)
          let dest = folder.appendingPathComponent(String(stamp(Date()).prefix(10)) + ".sqlite")
          let dbChange =
            [
              db.folder.appendingPathComponent("ideas.sqlite"),
              db.folder.appendingPathComponent("ideas.sqlite-wal"),
            ].compactMap {
              (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
            }.max() ?? Date()
          if let last = (try? dest.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate, last >= dbChange
          {
            return
          }
          let temp = folder.appendingPathComponent(UUID().uuidString + ".tmp")
          try db.snapshot(to: temp)
          if fm.fileExists(atPath: dest.path) {
            _ = try fm.replaceItemAt(dest, withItemAt: temp)
          } else {
            try fm.moveItem(at: temp, to: dest)
          }
          let list = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter
          { $0.pathExtension == "sqlite" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
          for old in list.dropFirst(14) { try fm.removeItem(at: old) }
        } catch { DispatchQueue.main.async { self.s.report(error) } }
      }
    }
  }
  func makeMenus() {
    let bar = NSMenu()
    let a = NSMenu()
    a.addItem(
      withTitle: "关于拾念", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
      keyEquivalent: "")
    a.addItem(item("设置…", #selector(settings), ","))
    let services = NSMenu()
    let si = NSMenuItem(title: "服务", action: nil, keyEquivalent: "")
    si.submenu = services
    a.addItem(si)
    NSApp.servicesMenu = services
    a.addItem(.separator())
    a.addItem(withTitle: "隐藏拾念", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    a.addItem(withTitle: "退出拾念", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    sub(bar, "拾念", a)
    let file = NSMenu()
    file.addItem(item("快速记录", #selector(capture), "n"))
    file.addItem(item("打开工作台", #selector(mainWindow), "0"))
    file.addItem(item("导出…", #selector(exportItems), "e"))
    file.addItem(
      withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    sub(bar, "文件", file)
    let edit = NSMenu()
    for (t, k, sel) in [
      ("撤销", "z", "undo:"), ("重做", "Z", "redo:"), ("剪切", "x", "cut:"), ("复制", "c", "copy:"),
      ("粘贴", "v", "paste:"), ("全选", "a", "selectAll:"),
    ] { edit.addItem(withTitle: t, action: NSSelectorFromString(sel), keyEquivalent: k) }
    edit.addItem(.separator())
    edit.addItem(item("全局搜索", #selector(search), "k"))
    sub(bar, "编辑", edit)
    let win = NSMenu()
    win.addItem(item("快速记录", #selector(capture), ""))
    win.addItem(item("打开工作台", #selector(mainWindow), ""))
    win.addItem(item("锁定工作台", #selector(lock), ""))
    sub(bar, "窗口", win)
    NSApp.windowsMenu = win
    NSApp.mainMenu = bar
  }
  func sub(_ root: NSMenu, _ title: String, _ menu: NSMenu) {
    let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    menu.title = title
    i.submenu = menu
    root.addItem(i)
  }
  func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
    let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
    i.target = self
    return i
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    if s.locked {
      menu.addItem(item("解锁拾念", #selector(mainWindow)))
      return
    }
    menu.addItem(item("快速记录灵感", #selector(capture)))
    menu.addItem(item("打开工作台", #selector(mainWindow)))
    menu.addItem(item("随机抽取灵感", #selector(random)))
    menu.addItem(
      item(
        "待回顾 · \(s.active.filter{($0.reviewDate ?? .distantFuture)<=Date()}.count) 条",
        #selector(dashboard)))
    menu.addItem(.separator())
    for v in s.active.sorted(by: { $0.created > $1.created }).prefix(5) {
      let i = item(String(v.displayTitle.prefix(35)), #selector(recent(_:)))
      i.representedObject = v.id
      menu.addItem(i)
    }
    menu.addItem(.separator())
    menu.addItem(item("设置…", #selector(settings)))
    menu.addItem(item("退出拾念", #selector(quit)))
  }
  @objc func quit() { NSApp.terminate(nil) }
  @objc func recent(_ sender: NSMenuItem) {
    if !s.locked, let id = sender.representedObject as? UUID { s.open(id) }
  }
  @objc func mainWindow() {
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  @objc func capture() {
    guard !s.locked else {
      mainWindow()
      return
    }
    if let p = panel, p.isVisible {
      p.makeKeyAndOrderFront(nil)
      return
    }
    let front = NSWorkspace.shared.frontmostApplication
    previous = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
    if UserDefaults.standard.bool(forKey: "sourceApp"), s.draft.source.isEmpty,
      let name = previous?.localizedName
    {
      var d = s.draft
      d.source = name
      s.setDraft(d)
    }
    if UserDefaults.standard.bool(forKey: "sourceWeb"), let bundle = previous?.bundleIdentifier,
      s.draft.body.isEmpty, s.draft.assets.isEmpty
    {
      let scripts = [
        "com.apple.Safari": "tell application id \"com.apple.Safari\" to get URL of front document",
        "com.google.Chrome":
          "tell application id \"com.google.Chrome\" to get URL of active tab of front window",
      ]
      if let script = scripts[bundle],
        let address = NSAppleScript(source: script)?.executeAndReturnError(nil).stringValue,
        let url = URL(string: address), ["http", "https"].contains(url.scheme ?? "")
      {
        var d = s.draft
        d.source = address
        s.setDraft(d)
      }
    }
    let p = CapturePanel(
      contentRect: NSRect(x: 0, y: 0, width: 510, height: 300),
      styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView], backing: .buffered,
      defer: false)
    p.titleVisibility = .hidden
    p.titlebarAppearsTransparent = true
    p.level = .floating
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    p.isFloatingPanel = true
    p.hidesOnDeactivate = false
    p.isMovableByWindowBackground = true
    p.isReleasedWhenClosed = false
    let close: () -> Void = { [weak self] in self?.hideCapture() }
    p.onEscape = close
    p.onSave = { [weak self] in
      guard let self else { return }
      mic.finish(s)
      if s.saveCapture() { hideCapture() }
    }
    p.contentView = NSHostingView(
      rootView: CaptureView(s: s, mic: mic, cancel: close).environment(
        \.locale, Locale(identifier: "zh_CN")))
    p.center()
    panel = p
    p.makeKeyAndOrderFront(nil)
    DispatchQueue.main.async {
      func editor(in view: NSView) -> NSTextView? {
        if let text = view as? CaptureText.TextBox { return text }
        if let scroll = view as? NSScrollView,
          let text = scroll.documentView as? CaptureText.TextBox
        {
          return text
        }
        for child in view.subviews { if let text = editor(in: child) { return text } }
        return nil
      }
      if let content = p.contentView {
        content.layoutSubtreeIfNeeded()
        if let text = editor(in: content) {
          p.initialFirstResponder = text
          p.makeFirstResponder(text)
        }
      }
    }
  }
  func hideCapture() {
    mic.finish(s)
    panel?.orderOut(nil)
    panel = nil
    previous?.activate(options: [])
    previous = nil
  }
  @objc func settings() {
    mainWindow()
    guard !s.locked else { return }
    s.settings = true
  }
  @objc func search() {
    mainWindow()
    guard !s.locked else { return }
    s.sheet = "搜索"
  }
  @objc func exportItems() {
    mainWindow()
    guard !s.locked else { return }
    s.sheet = "导出"
  }
  @objc func random() {
    guard !s.locked else {
      mainWindow()
      return
    }
    mainWindow()
    if let v = s.draw(s.active, minutes: nil) { s.open(v.id) } else { s.navigate(.review) }
  }
  @objc func dashboard() {
    mainWindow()
    if !s.locked { s.navigate(.today) }
  }
  @objc func lock() {
    hideCapture()
    s.settings = false
    s.sheet = nil
    s.locked = true
    mainWindow()
  }
  @objc func sleeping() { if UserDefaults.standard.bool(forKey: "lockLaunch") { lock() } }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    mainWindow()
    return true
  }
  func installHotKey() {
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetEventDispatcherTarget(),
      { _, _, ref in
        guard let ref else { return OSStatus(eventNotHandledErr) }
        Unmanaged<AppDelegate>.fromOpaque(ref).takeUnretainedValue().capture()
        return noErr
      }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    registerKey()
  }
  func registerKey() {
    let d = UserDefaults.standard
    let key = d.string(forKey: "hkKey") ?? "I"
    let mods = d.string(forKey: "hkMods") ?? "⌘⇧"
    if key == oldKey && mods == oldMods && hotKey != nil { return }
    let codes = [
      0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6,
    ]
    guard let idx = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").firstIndex(where: { String($0) == key })
    else { return }
    let mask = [
      "⌘⇧": cmdKey | shiftKey, "⌘⌥": cmdKey | optionKey, "⌃⌥": controlKey | optionKey,
      "⌃⇧": controlKey | shiftKey,
    ][mods]!
    var new: EventHotKeyRef?
    let rc = RegisterEventHotKey(
      UInt32(codes[idx]), UInt32(mask), EventHotKeyID(signature: 0x4942_5831, id: 1),
      GetEventDispatcherTarget(), 0, &new)
    if rc != noErr {
      s.notice = "全局快捷键 \(mods)\(key) 未能注册，可能已被其他应用占用。请在设置中更换。"
      if hotKey != nil {
        d.set(oldKey, forKey: "hkKey")
        d.set(oldMods, forKey: "hkMods")
      }
      return
    }
    if let old = hotKey { UnregisterEventHotKey(old) }
    hotKey = new
    oldKey = key
    oldMods = mods
  }
  @objc func captureSelection(
    _ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>
  ) {
    guard !s.locked else {
      mainWindow()
      return
    }
    if let text = p.string(forType: .string) { prefill(text) } else { capture() }
  }
  func prefill(_ text: String) {
    guard !s.locked else {
      mainWindow()
      return
    }
    var d = s.draft
    d.body += (d.body.isEmpty ? "" : "\n") + text
    s.setDraft(d)
    capture()
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls where url.scheme == "ideabox" {
      if url.host == "capture" {
        if let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(
          where: { $0.name == "text" })?.value
        {
          prefill(text)
        } else {
          capture()
        }
      }
    }
  }
  func application(
    _ application: NSApplication, continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
  ) -> Bool {
    guard userActivity.activityType == CSSearchableItemActionType,
      let str = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
      let id = UUID(uuidString: str)
    else { return false }
    mainWindow()
    if !s.locked { s.open(id) }
    return true
  }
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler done: @escaping () -> Void
  ) {
    DispatchQueue.main.async {
      defer { done() }
      let info = response.notification.request.content.userInfo
      if response.actionIdentifier == "snooze" {
        let c = response.notification.request.content
        center.add(
          UNNotificationRequest(
            identifier: UUID().uuidString, content: c,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false)))
        return
      }
      self.mainWindow()
      guard !self.s.locked else { return }
      if let value = info["item"] as? String, let id = UUID(uuidString: value),
        let v = self.s.items.first(where: { $0.id == id || $0.actions.contains { $0.id == id } })
      {
        self.s.open(v.id)
      } else {
        self.s.navigate(.today)
      }
    }
  }
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) { completionHandler([.banner, .list]) }
  func applicationWillTerminate(_ notification: Notification) {
    if mic.active { mic.finish(s) }
    if s?.focusID != nil { _ = s.stopFocus() }
    if let hotKey { UnregisterEventHotKey(hotKey) }
  }
  func runSmoke() {
    let app = self
    do {
      app.capture()
      guard panel?.isVisible == true else { throw Problem("悬浮窗未显示") }
      var d = CaptureDraft()
      d.body = "烟雾测试：观察与验证"
      s.setDraft(d)
      guard s.saveCapture() else { throw Problem("录入失败") }
      hideCapture()
      let v = try s.db.all().first!
      s.open(v.id)
      _ = s.change(v.id) {
        $0.entries.append(Entry(kind: "延伸思考", text: "验证完整流程"))
        $0.setStage(.thinking)
      }
      s.query = "验证完整流程"
      guard s.visible().count == 1 else { throw Problem("搜索失败") }
      window.displayIfNeeded()
      let routes: [Route] = [.today, .review, .graph, .calendar, .projects, .all]
      func next(_ i: Int) {
        if i == routes.count {
          print(
            "GUI_SMOKE_OK native main window, quick panel, capture, detail, search and 6 workspaces"
          )
          fflush(stdout)
          try? fm.removeItem(at: s.db.folder)
          NSApp.terminate(nil)
          return
        }
        s.navigate(routes[i])
        window.displayIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { next(i + 1) }
      }
      next(0)
    } catch {
      fputs("GUI_SMOKE_FAILED \(error)\n", stderr)
      exit(2)
    }
  }
}
