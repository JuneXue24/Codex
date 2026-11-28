import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class CapturePanel: NSPanel {
  var onEscape: () -> Void = {}
  var onSave: () -> Void = {}
  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { onEscape() }
  override func sendEvent(_ e: NSEvent) {
    if e.type == .keyDown && [36, 76].contains(Int(e.keyCode)) && e.modifierFlags.contains(.command)
    {
      onSave()
      return
    }
    if e.type == .keyDown && e.keyCode == 53 {
      onEscape()
      return
    }
    super.sendEvent(e)
  }
}
final class Recorder: ObservableObject {
  @Published var active = false
  private var recorder: AVAudioRecorder?, file: URL?
  func start(_ s: Workspace) {
    AVCaptureDevice.requestAccess(for: .audio) { allowed in
      DispatchQueue.main.async {
        guard allowed else {
          s.report(Problem("请在系统设置的麦克风权限中允许拾念录音。"))
          return
        }
        do {
          let dir = try Exchange.temporary()
          let url = dir.appendingPathComponent("语音记录.m4a")
          let r = try AVAudioRecorder(
            url: url,
            settings: [
              AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
            ])
          guard r.record() else { throw Problem("未能开始录音。") }
          self.file = url
          self.recorder = r
          self.active = true
        } catch { s.report(error) }
      }
    }
  }
  func finish(_ s: Workspace) {
    guard active, let file else { return }
    recorder?.stop()
    active = false
    s.importFiles([file])
    recorder = nil
    self.file = nil
    try? fm.removeItem(at: file.deletingLastPathComponent())
  }
}
struct CaptureText: NSViewRepresentable {
  @Binding var text: String
  let pasteAsset: () -> Void
  class TextBox: NSTextView {
    var assetAction: () -> Void = {}
    override func paste(_ sender: Any?) {
      let p = NSPasteboard.general
      if p.availableType(from: [.fileURL, .png, .tiff]) != nil {
        assetAction()
      } else {
        pasteAsPlainText(sender)
      }
    }
  }
  class Coordinator: NSObject, NSTextViewDelegate {
    var parent: CaptureText
    init(_ p: CaptureText) { parent = p }
    func textDidChange(_ n: Notification) {
      if let t = n.object as? NSTextView { parent.text = t.string }
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    let t = TextBox()
    t.isRichText = false
    t.allowsUndo = true
    t.drawsBackground = false
    t.font = .systemFont(ofSize: 16)
    t.textColor = .textColor
    t.textContainerInset = NSSize(width: 9, height: 9)
    t.isVerticallyResizable = true
    t.autoresizingMask = [.width]
    t.textContainer?.widthTracksTextView = true
    t.delegate = context.coordinator
    t.assetAction = pasteAsset
    t.string = text
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.documentView = t
    DispatchQueue.main.async { t.window?.makeFirstResponder(t) }
    return scroll
  }
  func updateNSView(_ ns: NSScrollView, context: Context) {
    context.coordinator.parent = self
    if let t = ns.documentView as? TextBox {
      if t.string != text { t.string = text }
      t.assetAction = pasteAsset
    }
  }
}
struct CaptureView: View {
  @ObservedObject var s: Workspace
  @ObservedObject var mic: Recorder
  @ViewState var more = false
  @ViewState var over = false
  let cancel: () -> Void
  func field<T>(_ kp: WritableKeyPath<CaptureDraft, T>) -> Binding<T> {
    Binding(
      get: { s.draft[keyPath: kp] },
      set: {
        var d = s.draft
        d[keyPath: kp] = $0
        s.setDraft(d)
      })
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Brand()
        Spacer()
        Text("快速记录").font(.headline).foregroundStyle(muted)
      }
      ZStack(alignment: .topLeading) {
        if s.draft.body.isEmpty {
          Text("此刻，你在想什么？").font(.system(size: 17, design: .serif)).foregroundStyle(muted).padding(
            15
          ).allowsHitTesting(false)
        }
        CaptureText(text: field(\.body), pasteAsset: { s.paste() }).frame(minHeight: 116)
      }.background(panel, in: RoundedRectangle(cornerRadius: 11)).overlay(
        RoundedRectangle(cornerRadius: 11).stroke(over ? pine : line))
      if !s.draft.assets.isEmpty {
        ScrollView(.horizontal) {
          HStack {
            ForEach(s.draft.assets) { a in
              HStack {
                Image(systemName: "paperclip")
                Text(a.name)
                Button {
                  var d = s.draft
                  d.assets.removeAll { $0.id == a.id }
                  s.setDraft(d)
                } label: {
                  Image(systemName: "xmark")
                }.buttonStyle(.plain)
              }.font(.caption).padding(5).background(wash, in: Capsule())
            }
          }
        }
      }
      DisclosureGroup("标题、标签与来源", isExpanded: $more) {
        VStack(alignment: .leading) {
          TextField("可选标题", text: field(\.title))
          HStack {
            Picker("分类", selection: field(\.category)) {
              ForEach(s.config.categories) { Text($0.name).tag($0.name) }
            }
            TextField("标签", text: field(\.tags))
          }
          TextField("来源应用或网页", text: field(\.source))
        }.padding(.vertical, 3)
      }
      HStack(spacing: 12) {
        Button {
          s.importFiles(openFiles())
        } label: {
          Image(systemName: "paperclip")
        }.help("添加图片、PDF 或文件")
        Button {
          s.paste()
        } label: {
          Image(systemName: "doc.on.clipboard")
        }.help("粘贴文本、图片或文件")
        Button {
          if mic.active { mic.finish(s) } else { mic.start(s) }
        } label: {
          Label(mic.active ? "结束录音" : "录音", systemImage: mic.active ? "stop.circle.fill" : "mic")
        }.foregroundStyle(mic.active ? .red : pine)
        Spacer()
        Button("取消", action: cancel).keyboardShortcut(.cancelAction)
        Button("保存  ⌘↩") {
          mic.finish(s)
          if s.saveCapture() { s.closeCapture() }
        }.keyboardShortcut(.return, modifiers: .command).buttonStyle(AccentButton()).disabled(
          s.draft.body.trim.isEmpty && s.draft.assets.isEmpty && !mic.active)
      }
    }.padding(20).frame(width: 510).background(paper).foregroundStyle(ink).tint(pine)
      .onDrop(of: [UTType.fileURL.identifier], isTargeted: $over) { providers in
        for p in providers {
          p.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { d, _ in
            if let d, let url = URL(dataRepresentation: d, relativeTo: nil) {
              DispatchQueue.main.async { s.importFiles([url]) }
            }
          }
        }
        return true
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
