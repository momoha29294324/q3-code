import SwiftUI
import AppKit
import SystemConfiguration

// Palette sombre reprise de T3 Code (MIT, Copyright (c) 2026 T3 Tools Inc., pingdotgg/t3code).
// Valeurs exactes de apps/web/src/index.css (thème sombre de base, contraste par défaut),
// couleurs Tailwind v4 converties d'OKLCH en sRGB.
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
  // Surfaces (T3 : --background #000 ; --card / --popover / --surface-raised = neutral-950 97 % + blanc).
  static let sidebar = Color(hex: 0x000000)            // [data-app-sidebar] --sidebar
  static let canvas = Color(hex: 0x000000)             // --background
  static let surface = Color(hex: 0x111111)            // --card
  static let surfaceRaised = Color(hex: 0x111111)      // --surface-raised
  static let surfaceOverlay = Color(hex: 0x111111)     // --popover
  static let codeBg = Color.white.opacity(0.11 * 0.32) // bloc de code : bg-input/32
  static let codeHeader = Color.white.opacity(0.11 * 0.32)
  static let message = Color(hex: 0x1E1E1E)            // --message-surface (bulle utilisateur)
  // Traits (T3 : --border blanc 8 %, --input blanc 11 %).
  static let border = Color.white.opacity(0.08)
  static let borderStrong = Color.white.opacity(0.11)
  static let input = Color.white.opacity(0.11)
  // Texte.
  static let text = Color(hex: 0xF5F5F5)               // --foreground (neutral-100)
  static let textSecondary = Color(hex: 0xDCDCDC)      // texte des réponses : foreground à 90 %
  static let muted = Color(hex: 0xA1A1A1)              // --muted-foreground (neutral-400) = secondary-label
  static let sideMuted = Color(hex: 0xA3A3A3)          // sidebar --muted-foreground
  static let sidebarText = Color(hex: 0xF1F3F7)        // sidebar --foreground
  static let sidebarLabel = Color(hex: 0x8F8F8F)       // sidebar --secondary-label (heure, projet, machine)
  static let sidebarIcon = Color(hex: 0x8B8B8B)        // --sidebar-icon-color
  // Accents.
  static let accent = Color(hex: 0x346BF1)             // --primary oklch(0.571 0.21 264)
  static let accentHover = Color(hex: 0x2F60D9)        // --message-action-hover
  static let link = Color(hex: 0x51A2FF)               // --info-foreground (blue-400)
  // Lignes de la sidebar (T3 : couleur du texte de la sidebar à 8 / 11 / 7 %).
  static let rowHover = Color(hex: 0xF1F3F7).opacity(0.08)
  static let rowActive = Color(hex: 0xF1F3F7).opacity(0.11)
  static let rowSelected = Color(hex: 0xF1F3F7).opacity(0.07)
  static let accentFill = Color.white.opacity(0.04)    // --accent (survol dans la zone principale)
  // États.
  static let warning = Color(hex: 0xFE9A00)            // --warning (amber-500)
  static let warningText = Color(hex: 0xFFB900)        // --warning-foreground (amber-400)
  static let error = Color(hex: 0xFB414A)              // --error
  static let errorText = Color(hex: 0xFF6467)          // --error-foreground (red-400)
  static let success = Color(hex: 0x00D492)            // --success-foreground (emerald-400)
  static let qwen = Color(hex: 0x8B6CFF)
  // Composer (T3 : verre --surface-raised à 80 %, contour blanc 5 %, reflet blanc 3 %).
  static let composerOutline = Color.white.opacity(0.05)
  static let composerHighlight = Color.white.opacity(0.03)
  // Pastilles de projet (T3 : 18 teintes « 400 », choisies par le nom du projet).
  static let projectColors: [UInt32] = [
    0x99A1AF, 0xFF6467, 0xFF8904, 0xFFB900, 0xFDC700, 0x9AE600, 0x05DF72, 0x00D492, 0x00D5BE,
    0x00D3F2, 0x00BCFF, 0x51A2FF, 0x7C86FF, 0xA684FF, 0xC27AFF, 0xED6AFF, 0xFB64B6, 0xFF637E,
  ]
}

// Rayons T3 (--radius 0.5rem) : sm 4, md 6, lg 8, xl 12, 2xl 16 ; contrôles 8.
enum R {
  static let sm: CGFloat = 4
  static let md: CGFloat = 6
  static let lg: CGFloat = 8
  static let xl: CGFloat = 12
  static let xxl: CGFloat = 16
  static let control: CGFloat = 8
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
