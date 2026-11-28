import AppKit
import UniformTypeIdentifiers

@objc(IdeaBoxShareController)
final class ShareController: NSViewController {
  private let editor = NSTextView()
  private let status = NSTextField(labelWithString: "")
  override func loadView() {
    preferredContentSize = NSSize(width: 440, height: 255)
    let container = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))
    let title = NSTextField(labelWithString: "分享到拾念")
    title.font = .systemFont(ofSize: 20, weight: .semibold)
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    editor.isRichText = false
    editor.font = .systemFont(ofSize: 14)
    editor.isVerticallyResizable = true
    editor.autoresizingMask = [.width]
    editor.textContainer?.widthTracksTextView = true
    scroll.documentView = editor
    let create = NSButton(title: "在拾念中继续", target: self, action: #selector(openCapture))
    create.keyEquivalent = "\r"
    let cancel = NSButton(title: "取消", target: self, action: #selector(cancelShare))
    let buttons = NSStackView(views: [cancel, create])
    let stack = NSStackView(views: [title, scroll, status, buttons])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    stack.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
      stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
      stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
      scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 105),
      scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])
    view = container
  }
  override func viewDidLoad() {
    super.viewDidLoad()
    let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
    editor.string = items.compactMap { $0.attributedContentText?.string }.joined(separator: "\n")
    for provider in items.flatMap({ $0.attachments ?? [] }) {
      let type = [UTType.url, UTType.plainText].first {
        provider.hasItemConformingToTypeIdentifier($0.identifier)
      }
      guard let type else { continue }
      provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { value, _ in
        let text =
          (value as? URL)?.absoluteString ?? (value as? String) ?? (value as? Data).flatMap {
            String(data: $0, encoding: .utf8)
          } ?? ""
        DispatchQueue.main.async {
          if !text.isEmpty && !self.editor.string.contains(text) {
            self.editor.string += (self.editor.string.isEmpty ? "" : "\n") + text
          }
        }
      }
    }
  }
  @objc private func openCapture() {
    let text = editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else {
      status.stringValue = "请先输入文字或网页链接。"
      return
    }
    guard text.utf8.count <= 32000 else {
      status.stringValue = "文字较长，请复制到拾念的快速记录窗口。"
      return
    }
    var parts = URLComponents()
    parts.scheme = "ideabox"
    parts.host = "capture"
    parts.queryItems = [URLQueryItem(name: "text", value: text)]
    guard let url = parts.url, NSWorkspace.shared.open(url) else {
      status.stringValue = "无法打开拾念，请先启动主应用。"
      return
    }
    extensionContext?.completeRequest(returningItems: nil)
  }
  @objc private func cancelShare() {
    extensionContext?.cancelRequest(
      withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
  }
}
