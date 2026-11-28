import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// Name the property-wrapper type explicitly on SDKs that also expose a State macro.
typealias ViewState<Value> = SwiftUI.State<Value>
extension Color {
  init(hex: String) {
    let n = Int(hex, radix: 16) ?? 0x39766A
    self.init(
      red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255,
      blue: Double(n & 255) / 255)
  }
}
func adaptive(_ light: String, _ dark: String) -> Color {
  Color(
    nsColor: NSColor(name: nil) { a in
      NSColor(Color(hex: a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light))
    })
}
let ink = adaptive("24362F", "E4EBE5")
let pine = adaptive("286653", "8FC9AD")
let paper = adaptive("FAF9F5", "202522")
let side = adaptive("EFEFE8", "272E29")
let panel = adaptive("FFFFFF", "2A302C")
let line = adaptive("DDDFD5", "40473F")
let muted = adaptive("646F65", "B1B9AE")
let wash = adaptive("E1EDE1", "344B3D")
let serif = Font.system(size: 29, weight: .semibold, design: .serif)
struct Mark: View {
  var body: some View {
    Canvas { ctx, size in
      let s = min(size.width, size.height)
      func shape(_ coordinates: [CGPoint], _ color: Color) {
        var p = Path()
        for (i, q) in coordinates.enumerated() {
          let v = CGPoint(x: q.x * s, y: q.y * s)
          if i == 0 { p.move(to: v) } else { p.addLine(to: v) }
        }
        p.closeSubpath()
        ctx.fill(p, with: .color(color))
      }
      let pts: (Double, Double) -> CGPoint = { CGPoint(x: $0, y: $1) }
      shape(
        [pts(0.14, 0.52), pts(0.56, 0.34), pts(0.88, 0.51), pts(0.47, 0.77)], Color(hex: "78A48C"))
      shape(
        [pts(0.14, 0.52), pts(0.47, 0.70), pts(0.47, 0.90), pts(0.14, 0.69)], Color(hex: "D2E4C9"))
      shape(
        [pts(0.47, 0.70), pts(0.87, 0.48), pts(0.87, 0.67), pts(0.47, 0.90)], Color(hex: "94B99B"))
      shape(
        [pts(0.20, 0.39), pts(0.57, 0.20), pts(0.81, 0.35), pts(0.44, 0.56)], Color(hex: "EDEBD3"))
      shape(
        [pts(0.29, 0.23), pts(0.59, 0.08), pts(0.77, 0.18), pts(0.46, 0.35)], Color(hex: "F2CA7D"))
    }.accessibilityHidden(true)
  }
}
struct Brand: View {
  var body: some View {
    HStack(spacing: 10) {
      Mark().padding(3).frame(width: 37, height: 37).background(
        Color(hex: "254E40"), in: RoundedRectangle(cornerRadius: 11))
      VStack(alignment: .leading, spacing: 0) {
        Text("拾念").font(.system(size: 20, weight: .semibold, design: .serif))
        Text("IdeaBox").font(.caption2).tracking(1.3).foregroundStyle(muted)
      }
    }
  }
}
struct AccentButton: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).padding(
      .horizontal, 13
    ).padding(.vertical, 8).background(Color(hex: "32674F"), in: RoundedRectangle(cornerRadius: 8))
      .opacity(configuration.isPressed ? 0.72 : 1)
  }
}
struct Blank: View {
  var symbol: String, title: String, info: String, action: String? = nil, run: () -> Void = {}
  var body: some View {
    VStack(spacing: 13) {
      Image(systemName: symbol).font(.system(size: 29, weight: .light)).foregroundStyle(pine).frame(
        width: 65, height: 65
      ).background(wash, in: RoundedRectangle(cornerRadius: 20))
      Text(title).font(.title3.weight(.semibold))
      Text(info).foregroundStyle(muted).multilineTextAlignment(.center).fixedSize(
        horizontal: false, vertical: true)
      if let action { Button(action, action: run).buttonStyle(AccentButton()).padding(.top, 3) }
    }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
struct Pill: View {
  var value: String
  var color: Color = pine
  var body: some View {
    Text(value).font(.caption).foregroundStyle(color).padding(.horizontal, 7).padding(.vertical, 3)
      .background(color.opacity(0.1), in: Capsule())
  }
}
struct Block<Content: View>: View {
  var title: String
  @ViewBuilder var content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title).font(.headline).foregroundStyle(ink)
      content
    }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(
      panel, in: RoundedRectangle(cornerRadius: 12)
    ).overlay(RoundedRectangle(cornerRadius: 12).stroke(line, lineWidth: 0.7))
  }
}
struct SheetFrame<Content: View>: View {
  let title: String
  var width: CGFloat = 470
  @ViewBuilder var content: Content
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text(title).font(.title2.weight(.semibold))
        Spacer()
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark.circle.fill")
        }.buttonStyle(.plain).foregroundStyle(muted).accessibilityLabel("关闭")
      }
      content
    }.padding(24).frame(width: width).background(paper).foregroundStyle(ink)
  }
}
func dateLabel(_ date: Date) -> String {
  let f = DateFormatter()
  f.locale = Locale(identifier: "zh_CN")
  f.dateFormat = "M 月 d 日"
  return f.string(from: date)
}
func stamp(_ date: Date) -> String {
  let f = DateFormatter()
  f.locale = Locale(identifier: "zh_CN")
  f.dateFormat = "yyyy-MM-dd HH:mm"
  return f.string(from: date)
}
func thumbnail(_ db: Database, _ a: Asset, _ size: Int = 160) -> NSImage? {
  guard let ext = UTType(filenameExtension: (a.name as NSString).pathExtension),
    ext.conforms(to: .image), let d = try? db.blob(a.hash),
    let src = CGImageSourceCreateWithData(d as CFData, nil)
  else { return nil }
  let opts =
    [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size,
    ] as CFDictionary
  return CGImageSourceCreateThumbnailAtIndex(src, 0, opts).map { NSImage(cgImage: $0, size: .zero) }
}
struct Thumb: View {
  let db: Database, a: Asset
  @ViewState var image: NSImage?
  var body: some View {
    Group {
      if let image {
        Image(nsImage: image).resizable().scaledToFill()
      } else {
        Image(systemName: "paperclip").foregroundStyle(muted)
      }
    }.frame(width: 36, height: 32).background(wash).clipShape(RoundedRectangle(cornerRadius: 5))
      .task(id: a.hash) {
        let database = db
        let asset = a
        image = await Task.detached(priority: .utility) { thumbnail(database, asset) }.value
      }
  }
}
func highlighted(_ s: String, _ q: String) -> Text {
  guard let word = q.trim.split(whereSeparator: { $0.isWhitespace }).first, !word.isEmpty else {
    return Text(s)
  }
  var a = AttributedString(s)
  var r = a.startIndex..<a.endIndex
  while let part = a[r].range(of: String(word), options: [.caseInsensitive, .diacriticInsensitive])
  {
    a[part].backgroundColor = Color.yellow.opacity(0.45)
    r = part.upperBound..<a.endIndex
  }
  return Text(a)
}
