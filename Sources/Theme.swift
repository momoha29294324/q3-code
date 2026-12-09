import SwiftUI
import AppKit
import SystemConfiguration

// Palette sombre inspirée de T3 Code (MIT, pingdotgg/t3code).
extension Color {
  init(hex: UInt32, _ a: Double = 1) {
    self.init(
      .sRGB,
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255,
      opacity: a
    )
  }
}

enum T {
  static let sidebar = Color(hex: 0x000000)
  static let canvas = Color(hex: 0x0A0A0A)
  static let surface = Color(hex: 0x121213)
  static let surfaceRaised = Color(hex: 0x171719)
  static let surfaceOverlay = Color(hex: 0x111112)
  static let codeBg = Color(hex: 0x0D0D0F)
  static let codeHeader = Color(hex: 0x141416)
  static let message = Color(hex: 0x1C1C1E)
  static let border = Color(hex: 0x1D1D1F)
  static let borderStrong = Color(hex: 0x2C2C30)
  static let input = Color(hex: 0x26262A)
  static let text = Color(hex: 0xF5F5F5)
  static let textSecondary = Color(hex: 0xC8C8CC)
  static let muted = Color(hex: 0x86868B)
  static let sideMuted = Color(hex: 0x98989E)
  static let accent = Color(hex: 0x346BF1)
  static let rowHover = Color(hex: 0x141416)
  static let rowActive = Color(hex: 0x1D1E21)
  static let rowSelected = Color(hex: 0x222327)
  static let warning = Color(hex: 0xFE9A00)
  static let error = Color(hex: 0xFB414A)
  static let success = Color(hex: 0x34D399)
  static let link = Color(hex: 0x51A2FF)
  static let qwen = Color(hex: 0x8B6CFF)
}

// Nom local du Mac lu une seule fois via SCDynamicStore (instantané, zéro DNS).
let localHostName: String = {
  if let name = SCDynamicStoreCopyComputerName(nil, nil) as String?, !name.isEmpty { return name }
  return ProcessInfo.processInfo.hostName
}()

// Supprime les barres de défilement natives macOS une seule fois au montage (zéro coût dans updateNSView).
struct NoScrollbars: NSViewRepresentable {
  func makeNSView(context: Context) -> NSView {
    let v = ScrollbarHiderView()
    v.translatesAutoresizingMaskIntoConstraints = false
    return v
  }
  func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class ScrollbarHiderView: NSView {
  private var applied = false

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window != nil else { return }
    applyOnce()
  }

  override func viewDidMoveToSuperview() {
    super.viewDidMoveToSuperview()
    guard superview != nil else { return }
    applyOnce()
  }

  private func applyOnce() {
    if hideEnclosing() {
      applied = true
      return
    }
    guard !applied else { return }
    DispatchQueue.main.async { [weak self] in
      if self?.hideEnclosing() == true { self?.applied = true }
    }
  }

  @discardableResult
  func hideEnclosing() -> Bool {
    var cur: NSView? = superview
    var found = false
    while let v = cur {
      if let sv = v as? NSScrollView {
        if sv.hasVerticalScroller { sv.hasVerticalScroller = false }
        if sv.hasHorizontalScroller { sv.hasHorizontalScroller = false }
        if sv.scrollerStyle != .overlay { sv.scrollerStyle = .overlay }
        sv.verticalScroller?.alphaValue = 0
        sv.horizontalScroller?.alphaValue = 0
        found = true
      }
      cur = v.superview
    }
    return found
  }
}

extension View {
  func hideScrollbars() -> some View {
    self.scrollIndicators(.never).background(NoScrollbars().allowsHitTesting(false))
  }
}
