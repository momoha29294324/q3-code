import SwiftUI
import AppKit
import UniformTypeIdentifiers

// ---------- helpers ----------
func ago(_ d: Date) -> String {
  let s = Date().timeIntervalSince(d)
  if s < 60 { return "just now" }
  if s < 3600 { return "\(Int(s / 60))m" }
  if s < 86400 { return "\(Int(s / 3600))h" }
  return "\(Int(s / 86400))d"
}

func projectName(_ cwd: String) -> String {
  cwd.isEmpty || cwd == NSHomeDirectory() || cwd == NSHomeDirectory() + "/Documents"
    ? "No project" : (cwd as NSString).lastPathComponent
}

// Un texte très long dans UN seul Text devient un calque d'écran géant : au-delà de ~8 000 pt de haut
// (16 384 px en Retina) il ne se dessine plus et la zone reste noire/vide. On le découpe donc en morceaux
// d'au plus `maxLines` lignes / `maxChars` octets UTF-8, coupés à un retour à la ligne.
// Une ligne plus longue qu'un morceau est coupée de préférence juste après une espace.
// Un seul passage sur les octets (O(n)), jamais au milieu d'un caractère UTF-8.
func textChunks(_ input: String, maxChars: Int = 1_500, maxLines: Int = 40) -> [String] {
  if input.utf8.count <= maxChars {
    var nl = 0
    for b in input.utf8 where b == 0x0A { nl += 1 }
    if nl < maxLines { return [input] }
  }
  var s = input
  s.makeContiguousUTF8()   // texte venu de JSONSerialization = NSString : on le passe en UTF-8 contigu une fois
  let result: [String]? = s.utf8.withContiguousStorageIfAvailable { buf -> [String] in
    let total = buf.count
    var out: [String] = []
    func emit(_ a: Int, _ b: Int) {
      out.append(String(decoding: UnsafeBufferPointer(rebasing: buf[a..<b]), as: UTF8.self))
    }
    var hasChunk = false
    var cStart = 0
    var cEnd = 0
    var cLines = 0
    func flush() {
      if hasChunk { emit(cStart, cEnd) }
      hasChunk = false
      cLines = 0
    }
    var ls = 0
    while true {
      var le = ls
      while le < total && buf[le] != 0x0A { le += 1 }
      var a = ls
      // Ligne plus longue qu'un morceau (réflexion sans retour à la ligne, code minifié…)
      if le - a > maxChars {
        flush()
        while le - a > maxChars {
          var cut = a + maxChars
          let floor = max(a + 1, cut - 200)
          var k = cut
          while k > floor && buf[k - 1] != 0x20 { k -= 1 }
          if k > floor { cut = k }
          while cut > a + 1 && (buf[cut] & 0xC0) == 0x80 { cut -= 1 }
          emit(a, cut)
          a = cut
        }
      }
      if hasChunk && (le - cStart > maxChars || cLines >= maxLines) { flush() }
      if !hasChunk { cStart = a; hasChunk = true }
      cEnd = le
      cLines += 1
      if le >= total { break }
      ls = le + 1
    }
    flush()
    return out
  }
  return result ?? [input]
}

// Découpe faite une seule fois par version du texte (le rendu SwiftUI rappelle body souvent).
// Cache borné en octets : pendant l'écriture, chaque version du texte est une nouvelle entrée.
@MainActor final class TextChunkCache {
  static let shared = TextChunkCache()
  private struct Key: Hashable {
    let text: String
    let maxChars: Int
    let maxLines: Int
  }
  private var map: [Key: [String]] = [:]
  private var order: [Key] = []
  private var bytes = 0

  func chunks(_ s: String, maxChars: Int = 1_500, maxLines: Int = 40) -> [String] {
    // Texte court : rien à mettre en cache.
    if s.utf8.count <= maxChars { return textChunks(s, maxChars: maxChars, maxLines: maxLines) }
    let k = Key(text: s, maxChars: maxChars, maxLines: maxLines)
    if let hit = map[k] { return hit }
    let r = textChunks(s, maxChars: maxChars, maxLines: maxLines)
    map[k] = r
    order.append(k)
    bytes += s.utf8.count
    while bytes > 3_000_000, order.count > 1 {
      let old = order.removeFirst()
      bytes -= old.text.utf8.count
      map.removeValue(forKey: old)
    }
    return r
  }
}

// Texte brut long, affiché en morceaux empilés (même rendu qu'un seul Text, sans limite de hauteur).
struct LongText: View {
  let text: String
  var size: CGFloat = 14.5
  var color: Color = T.text
  var lineSpacing: CGFloat = 4
  var design: Font.Design = .default

  var body: some View {
    let parts = TextChunkCache.shared.chunks(text)
    if parts.count == 1 {
      piece(parts[0])
    } else {
      VStack(alignment: .leading, spacing: lineSpacing) {
        ForEach(parts.indices, id: \.self) { i in piece(parts[i]) }
      }
    }
  }

  private func piece(_ s: String) -> some View {
    Text(s)
      .font(.system(size: size, design: design))
      .foregroundColor(color)
      .lineSpacing(lineSpacing)
      .fixedSize(horizontal: false, vertical: true)
  }
}

func speedColor(_ v: Double) -> Color {
  v >= 70 ? Color(hex: 0x40F27F) : (v >= 50 ? Color(hex: 0xFFD93F) : (v > 0 ? Color(hex: 0xFF8040) : T.text.opacity(0.75)))
}

func thinkingLabel(_ raw: String) -> String {
  switch raw.lowercased() {
  case "off": return "Off"
  case "minimal": return "Minimal"
  case "low": return "Low"
  case "medium": return "Medium"
  case "high": return "High"
  case "xhigh": return "Extra High"
  case "max": return "Max"
  default: return raw.capitalized
  }
}

let q3Logo: NSImage? = Bundle.main.url(forResource: "q3-mark", withExtension: "png").flatMap { NSImage(contentsOf: $0) }

struct QwenMark: View {
  var size: CGFloat = 16
  var body: some View {
    // Marque neutre pour le modèle (pas le logo officiel de Qwen, marque d'Alibaba)
    Image(systemName: "sparkle")
      .font(.system(size: size * 0.82, weight: .semibold))
      .foregroundColor(Color(hex: 0x1A3BFF))
      .frame(width: size, height: size)
  }
}

struct Q3Mark: View {
  var size: CGFloat = 18
  var body: some View {
    if let i = q3Logo {
      Image(nsImage: i).resizable().interpolation(.high).frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
    } else {
      QwenMark(size: size)
    }
  }
}

struct Hoverable: ViewModifier {
  var radius: CGFloat = 8
  var fill = true
  @State private var hover = false
  func body(content: Content) -> some View {
    content
      .background(RoundedRectangle(cornerRadius: radius).fill(fill && hover ? T.rowHover : .clear))
      .contentShape(Rectangle())
      .onHover { hover = $0 }
      .pointerStyle(.link)
  }
}

extension View {
  func clickable(_ r: CGFloat = 8, fill: Bool = true) -> some View {
    modifier(Hoverable(radius: r, fill: fill))
  }
}

func zoomWindow() {
  (NSApp.keyWindow ?? NSApp.windows.first)?.zoom(nil)
}

// Pastilles de projet de T3 (ProjectMonogram + projectMonogram + projectColor).
// Initiales : 1re lettre du 1er mot + (1er chiffre du 1er mot, sinon 1re lettre du dernier mot, sinon dernière lettre).
func initials(_ name: String) -> String {
  let words = name.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces)
    .split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
  guard let firstWord = words.first, let first = firstWord.first else { return "PR" }
  let second: Character =
    firstWord.dropFirst().first(where: { $0.isNumber })
      ?? (words.count > 1 ? words.last!.first : firstWord.last)
      ?? first
  return String(String(first).uppercased().prefix(1)) + String(String(second).uppercased().prefix(1))
}

// index = (index × 31 + point de code) mod 18, sur le nom en minuscules.
func badgeColor(_ s: String) -> Color {
  let seed = s.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces).lowercased()
  var index = 0
  for u in (seed.isEmpty ? "project" : seed).unicodeScalars {
    index = (index * 31 + Int(u.value)) % T.projectColors.count
  }
  return Color(hex: T.projectColors[index])
}

struct ProjectBadge: View {
  let path: String
  var compact = false
  var size: CGFloat = 16   // T3 : size-4
  var body: some View {
    let n = projectName(path)
    if n == "No project" {
      Image(systemName: "folder")
        .font(.system(size: size * 0.8))
        .foregroundColor(T.sidebarIcon)
        .frame(width: size, height: size)
    } else {
      let c = badgeColor(n)
      let txt = initials(n)
      Text(txt)
        .font(.system(size: size * 8.25 / 16, weight: .bold, design: .monospaced))
        .tracking(txt.count == 1 ? 0 : -0.2)
        .foregroundColor(c)
        .frame(width: size, height: size)
        .background(RoundedRectangle(cornerRadius: size * 0.25).fill(c.opacity(0.14)))
    }
  }
}

// Bouton icône de T3 (Button variant « ghost », taille « icon-sm ») : 28 px, rayon 8, icône 16 px en
// muted-foreground ; survol et état enfoncé : fond --accent (blanc 4 %) ; léger rétrécissement au clic.
struct IconButton: View {
  let name: String
  var help = ""
  var active = false
  var size: CGFloat = 14
  var action: () -> Void = {}
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Image(systemName: name)
        .font(.system(size: size, weight: .regular))
        .foregroundColor(active || hover ? T.text : T.muted)
        .frame(width: 28, height: 28)
        .background(RoundedRectangle(cornerRadius: R.control).fill(active || hover ? T.accentFill : .clear))
    }
    .buttonStyle(PressScaleStyle())
    .onHover { hover = $0 }
    .pointerStyle(.link)
    .help(help)
  }
}

// Flèche du bouton Envoyer de T3 (SVG 14×14 : « M7 11.5V2.5 M7 2.5L3 6.5 M7 2.5L11 6.5 »).
struct SendArrow: Shape {
  func path(in r: CGRect) -> Path {
    let k = r.width / 14
    var p = Path()
    p.move(to: CGPoint(x: r.minX + 7 * k, y: r.minY + 11.5 * k))
    p.addLine(to: CGPoint(x: r.minX + 7 * k, y: r.minY + 2.5 * k))
    p.move(to: CGPoint(x: r.minX + 7 * k, y: r.minY + 2.5 * k))
    p.addLine(to: CGPoint(x: r.minX + 3 * k, y: r.minY + 6.5 * k))
    p.move(to: CGPoint(x: r.minX + 7 * k, y: r.minY + 2.5 * k))
    p.addLine(to: CGPoint(x: r.minX + 11 * k, y: r.minY + 6.5 * k))
    return p
  }
}

// T3 : [&:active]:scale-[0.97] sur les boutons.
struct PressScaleStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1)
  }
}

// Panneau flottant de T3 (menus : « dropdown-glass ») : verre --popover ≈ 84 % avec flou de 16 px,
// bordure foreground à 10 %, rayon 8 (rounded-lg), ombre 0 18px 44px -18px noir 80 %.
struct Panel<C: View>: View {
  let content: C
  init(@ViewBuilder _ c: () -> C) { content = c() }
  var body: some View {
    content
      .background(
        RoundedRectangle(cornerRadius: R.lg).fill(T.surfaceOverlay.opacity(0.84))
          .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: R.lg))
      )
      .overlay(RoundedRectangle(cornerRadius: R.lg).strokeBorder(T.text.opacity(0.10), lineWidth: 1))
      .clipShape(RoundedRectangle(cornerRadius: R.lg))
      .shadow(color: .black.opacity(0.6), radius: 22, y: 14)
  }
}

// ---------- Menu Projets (barre latérale) ----------
struct ProjectMenu: View {
  @Environment(Store.self) var s
  @State private var q = ""
  @FocusState private var focus: Bool
  var close: () -> Void

  var body: some View {
    Panel {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass").font(.system(size: 13.5)).foregroundColor(T.muted)
          TextField("Search projects...", text: $q)
            .textFieldStyle(.plain)
            .font(.system(size: 14.5))
            .foregroundColor(T.text)
            .focused($focus)
          if !q.isEmpty {
            Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundColor(T.muted)
              .pointerStyle(.link).onTapGesture { q = "" }
          }
        }
        .padding(.horizontal, 12).padding(.top, 11).padding(.bottom, 8)
        Rectangle().fill(focus ? T.accent : T.border).frame(height: 1).padding(.horizontal, 12).padding(.bottom, 6)

        item(icon: AnyView(Image(systemName: "folder.badge.plus").font(.system(size: 14)).foregroundColor(T.link)), "New project folder…", selected: false) {
          close()
          s.openCreateProjectModal(returnToNewThread: false)
        }
        item(icon: AnyView(Image(systemName: "plus.rectangle.on.folder").font(.system(size: 13.5)).foregroundColor(T.text)), "Open existing folder…", selected: false) {
          let p = NSOpenPanel()
          p.canChooseDirectories = true
          p.canChooseFiles = false
          p.canCreateDirectories = true
          if p.runModal() == .OK, let u = p.url { s.addProject(u.path); s.selectProject(u.path) }
          close()
        }
        item(icon: AnyView(Image(systemName: "folder").font(.system(size: 14)).foregroundColor(T.text)), "All projects", selected: s.projectFilter == nil) {
          s.projectFilter = nil; close()
        }
        item(icon: AnyView(ProjectBadge(path: "")), "No project", selected: s.projectFilter == "") {
          s.selectProject(""); close()
        }

        let filtered = s.projects.filter { q.isEmpty || projectName($0).localizedCaseInsensitiveContains(q) || $0.localizedCaseInsensitiveContains(q) }
        if !filtered.isEmpty {
          Rectangle().fill(T.border).frame(height: 1).padding(.horizontal, 12).padding(.vertical, 4)
          ScrollView {
            VStack(spacing: 2) {
              ForEach(filtered, id: \.self) { p in
                item(icon: AnyView(ProjectBadge(path: p)), projectName(p), selected: s.projectFilter == p) {
                  s.selectProject(p); close()
                }
              }
            }
          }
          .hideScrollbars()
          .frame(maxHeight: 300)
        }
      }
      .padding(.bottom, 8)
      .frame(width: 312)
    }
    .onAppear { focus = true }
    .onKeyPress(.escape) { close(); return .handled }
  }

  func item(icon: AnyView, _ t: String, selected: Bool, _ a: @escaping () -> Void) -> some View {
    HStack(spacing: 10) {
      icon.frame(width: 24)
      Text(t).font(.system(size: 14.5)).foregroundColor(T.text).lineLimit(1)
      Spacer()
      if selected { Image(systemName: "checkmark").font(.system(size: 11.5, weight: .bold)).foregroundColor(T.accent) }
    }
    .padding(.horizontal, 10).padding(.vertical, 7.5)
    .background(RoundedRectangle(cornerRadius: 8).fill(selected ? T.rowActive.opacity(0.6) : .clear))
    .clickable(8)
    .padding(.horizontal, 6)
    .onTapGesture(perform: a)
  }
}

// ---------- Modal Nouveau Fil / Projets & Palette ⌘K & Création de dossier (façon T3 Code) ----------
struct PaletteEntry: Identifiable {
  enum Kind {
    case project(String)
    case noProject
    case createProject
    case openFolder
    case thread(ThreadInfo)
    case action(String, () -> Void)
  }
  let id: String
  let section: String
  let title: String
  let subtitle: String?
  let shortcut: String?
  let kind: Kind
}

struct CommandPalette: View {
  @Environment(Store.self) var s
  @State private var q = ""
  @State private var sel = 0
  @FocusState private var focus: Bool

  // État pour la création d'un nouveau dossier projet
  @State private var newFolderName = ""
  @State private var parentDir: String = {
    let dev = NSHomeDirectory() + "/Developer"
    return FileManager.default.fileExists(atPath: dev) ? dev : NSHomeDirectory()
  }()
  @State private var createError: String? = nil
  @FocusState private var folderFocus: Bool

  private var mode: PaletteMode { s.paletteMode ?? .command }

  private var orderedProjects: [String] {
    var list = s.projects
    if !s.isAbli, projectName(s.cwd) != "No project" {
      list.removeAll { $0 == s.cwd }
      list.insert(s.cwd, at: 0)
    }
    return list
  }

  var entries: [PaletteEntry] {
    let query = q.trimmingCharacters(in: .whitespacesAndNewlines)
    var out: [PaletteEntry] = []

    let allProjs = orderedProjects
    let matchedProjs = allProjs.filter {
      query.isEmpty || projectName($0).localizedCaseInsensitiveContains(query) || $0.localizedCaseInsensitiveContains(query)
    }

    // 1. Projet courant en premier (avec "Current · Local · /path" et ⌘1), puis "No project" (⌥⌘N), puis les autres (⌘2..⌘9)
    let hasCurrentFirst = !matchedProjs.isEmpty && matchedProjs[0] == s.cwd && projectName(s.cwd) != "No project"
    var cmdIdx = 1

    if hasCurrentFirst {
      let p = matchedProjs[0]
      out.append(PaletteEntry(
        id: "p:\(p)",
        section: "Projects",
        title: projectName(p),
        subtitle: "Current · Local · \(p)",
        shortcut: "⌘\(cmdIdx)",
        kind: .project(p)
      ))
      cmdIdx += 1
    }

    if query.isEmpty || "no project".localizedCaseInsensitiveContains(query) || "sans projet".localizedCaseInsensitiveContains(query) {
      out.append(PaletteEntry(
        id: "p:none",
        section: "Projects",
        title: "No project",
        subtitle: nil,
        shortcut: "⌥⌘N",
        kind: .noProject
      ))
    }

    let rest = hasCurrentFirst ? Array(matchedProjs.dropFirst()) : matchedProjs
    for p in rest {
      out.append(PaletteEntry(
        id: "p:\(p)",
        section: "Projects",
        title: projectName(p),
        subtitle: "Local · \(p)",
        shortcut: cmdIdx <= 9 ? "⌘\(cmdIdx)" : nil,
        kind: .project(p)
      ))
      cmdIdx += 1
    }

    // Option créer un nouveau dossier projet directement sur le Mac
    let createLabel = query.isEmpty ? "Create new project folder…" : "Create folder \"\(query)\"…"
    out.append(PaletteEntry(
      id: "p:create",
      section: "Projects",
      title: createLabel,
      subtitle: "Créer un dossier sur ce Mac et lancer un fil dedans",
      shortcut: "⇧⌘N",
      kind: .createProject
    ))
    if query.isEmpty || "open".localizedCaseInsensitiveContains(query) || "ouvrir".localizedCaseInsensitiveContains(query) || "folder".localizedCaseInsensitiveContains(query) {
      out.append(PaletteEntry(
        id: "p:open",
        section: "Projects",
        title: "Open existing folder…",
        subtitle: "Choisir un dossier existant sur ce Mac",
        shortcut: nil,
        kind: .openFolder
      ))
    }

    // En mode Palette complète (⌘K), on ajoute les fils récents + les actions rapides
    if mode == .command {
      let matchedThreads = s.threads.filter {
        query.isEmpty ? true : ($0.title.localizedCaseInsensitiveContains(query) || projectName($0.cwd).localizedCaseInsensitiveContains(query))
      }.prefix(query.isEmpty ? 5 : 10)
      for t in matchedThreads {
        out.append(PaletteEntry(
          id: "t:\(t.path)",
          section: "Threads",
          title: t.title,
          subtitle: "\(projectName(t.cwd)) · \(ago(t.date))",
          shortcut: nil,
          kind: .thread(t)
        ))
      }

      let actions: [(String, String, String, String?, () -> Void)] = [
        ("a:new", "New thread", "square.and.pencil", "⌘N", { s.openNewThreadModal() }),
        ("a:sidebar", "Toggle Sidebar", "sidebar.left", "⌘B", { NotificationCenter.default.post(name: .toggleSidebar, object: nil) }),
        ("a:info", "Toggle Info Card", "list.bullet.rectangle", "⌘I", { NotificationCenter.default.post(name: .toggleInfo, object: nil) }),
        ("a:browser", "Toggle Remote Browser", "globe", "⇧⌘B", { NotificationCenter.default.post(name: .toggleBrowser, object: nil) }),
        ("a:classic", "Switch to Qwen4 35B-A3B", "cpu", "⇧⌘1", { s.setMode("classic") }),
        ("a:abli", "Switch to Qwen4 abliterated (VM)", "shippingbox", "⇧⌘2", { s.setMode("abli") }),
        ("a:vision", s.vision ? "Disable Vision" : "Enable Vision", s.vision ? "eye.slash" : "eye", nil, { s.setVision(!s.vision) }),
        ("a:stop", "Stop Qwen Server", "stop.circle", nil, { s.stopServer() }),
      ]
      for a in actions where query.isEmpty || a.1.localizedCaseInsensitiveContains(query) {
        out.append(PaletteEntry(id: a.0, section: "Actions", title: a.1, subtitle: nil, shortcut: a.3, kind: .action(a.2, a.4)))
      }
    }

    return out
  }

  var body: some View {
    if case .createProject(let returnTo) = mode {
      createProjectView(returnTo: returnTo)
    } else {
      listPickerView
    }
  }

  // ---------- Vue 1 : Sélecteur de Projets (Nouveau fil) / Palette ⌘K ----------
  private var listPickerView: some View {
    let list = entries
    let isNewThread = (mode == .newThread)
    return Panel {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 12) {
          Button(action: { s.paletteMode = nil }) {
            Image(systemName: isNewThread ? "arrow.left" : "magnifyingglass")
              .font(.system(size: 15, weight: .medium))
              .foregroundColor(T.muted)
              .frame(width: 24, height: 24)
          }
          .buttonStyle(.plain)
          .pointerStyle(.link)

          TextField(isNewThread ? "Search..." : "Search projects, threads, actions...", text: $q)
            .textFieldStyle(.plain)
            .font(.system(size: 16.5))
            .foregroundColor(T.text)
            .focused($focus)

          if !q.isEmpty {
            Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundColor(T.muted)
              .pointerStyle(.link).onTapGesture { q = "" }
          }
        }
        .padding(.horizontal, 16).padding(.vertical, 15)

        Rectangle().fill(T.border).frame(height: 1)

        if list.isEmpty {
          Text("Aucun résultat").font(.system(size: 14.5)).foregroundColor(T.muted)
            .frame(maxWidth: .infinity).padding(.vertical, 32)
        } else {
          ScrollViewReader { pr in
            ScrollView {
              LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, e in
                  if i == 0 || list[i - 1].section != e.section {
                    Text(e.section)
                      .font(.system(size: 12.5, weight: .medium))
                      .foregroundColor(T.muted)
                      .padding(.horizontal, 12)
                      .padding(.top, i == 0 ? 12 : 16)
                      .padding(.bottom, 5)
                  }
                  paletteRow(e, selected: i == sel)
                    .onTapGesture { run(e) }
                    .onHover { if $0 { sel = i } }
                    .id(i)
                }
              }
              .padding(.horizontal, 8)
              .padding(.bottom, 10)
            }
            .hideScrollbars()
            .frame(maxHeight: 420)
            .onChange(of: sel) { _, v in pr.scrollTo(v) }
          }
        }

        Rectangle().fill(T.border).frame(height: 1)
        HStack(spacing: 12) {
          HStack(spacing: 4) { keyCap("↑"); keyCap("↓") }
          Text("Navigate")
          keyCap("Enter"); Text("Select")
          if isNewThread {
            keyCap("Backspace"); Text("Back")
          }
          keyCap("Esc"); Text("Close")
          Spacer()
        }
        .font(.system(size: 12.5)).foregroundColor(T.muted)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(T.canvas)
      }
      .frame(width: 640)
    }
    .onAppear { focus = true; sel = 0 }
    .onChange(of: q) { _, _ in sel = 0 }
    .onKeyPress(.downArrow) { if !list.isEmpty { sel = min(list.count - 1, sel + 1) }; return .handled }
    .onKeyPress(.upArrow) { sel = max(0, sel - 1); return .handled }
    .onKeyPress(.return) { if sel < list.count { run(list[sel]) }; return .handled }
    .onKeyPress(.escape) { s.paletteMode = nil; return .handled }
    .onKeyPress(.delete) {
      if isNewThread && q.isEmpty { s.paletteMode = nil; return .handled }
      return .ignored
    }
    .onKeyPress(phases: .down) { k in
      if k.modifiers.contains(.command), let d = Int(String(k.characters)), d >= 1, d <= orderedProjects.count {
        let p = orderedProjects[d - 1]
        s.paletteMode = nil
        s.startThreadInProject(p)
        return .handled
      }
      if k.modifiers.contains([.command, .option]), k.characters.lowercased() == "n" {
        s.paletteMode = nil
        s.startThreadInProject("")
        return .handled
      }
      return .ignored
    }
  }

  // ---------- Vue 2 : Créer un nouveau dossier projet sur le Mac ----------
  private func createProjectView(returnTo: Bool) -> some View {
    let cleaned = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
    let previewPath = (parentDir as NSString).appendingPathComponent(cleaned.isEmpty ? "mon-projet" : cleaned)
    let quickParents: [(String, String)] = {
      var res: [(String, String)] = []
      let home = NSHomeDirectory()
      let dev = home + "/Developer"
      if FileManager.default.fileExists(atPath: dev) { res.append(("~/Developer", dev)) }
      res.append(("~/Documents", home + "/Documents"))
      res.append(("~", home))
      return res
    }()

    return Panel {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 12) {
          Button(action: {
            createError = nil
            s.paletteMode = returnTo ? .newThread : nil
          }) {
            Image(systemName: "arrow.left")
              .font(.system(size: 15, weight: .medium))
              .foregroundColor(T.muted)
              .frame(width: 24, height: 24)
          }
          .buttonStyle(.plain)
          .pointerStyle(.link)

          Text("New project folder")
            .font(.system(size: 16.5, weight: .medium))
            .foregroundColor(T.text)
          Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 15)

        Rectangle().fill(T.border).frame(height: 1)

        VStack(alignment: .leading, spacing: 16) {
          VStack(alignment: .leading, spacing: 6) {
            Text("Nom du dossier")
              .font(.system(size: 13, weight: .medium))
              .foregroundColor(T.sideMuted)
            TextField("ex: mon-app-swift", text: $newFolderName)
              .textFieldStyle(.plain)
              .font(.system(size: 15.5))
              .foregroundColor(T.text)
              .padding(.horizontal, 12).padding(.vertical, 10)
              .background(RoundedRectangle(cornerRadius: 9).fill(T.canvas))
              .overlay(RoundedRectangle(cornerRadius: 9).stroke(folderFocus ? T.accent : T.borderStrong, lineWidth: 1))
              .focused($folderFocus)
              .onSubmit { submitCreate() }
          }

          VStack(alignment: .leading, spacing: 8) {
            Text("Emplacement sur ce Mac")
              .font(.system(size: 13, weight: .medium))
              .foregroundColor(T.sideMuted)
            HStack(spacing: 8) {
              ForEach(quickParents, id: \.1) { label, path in
                let active = parentDir == path
                Text(label)
                  .font(.system(size: 13, weight: active ? .semibold : .regular, design: .monospaced))
                  .foregroundColor(active ? T.text : T.sideMuted)
                  .padding(.horizontal, 10).padding(.vertical, 6)
                  .background(RoundedRectangle(cornerRadius: 8).fill(active ? T.rowSelected : T.canvas))
                  .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? T.accent.opacity(0.6) : T.border, lineWidth: 1))
                  .pointerStyle(.link)
                  .onTapGesture { parentDir = path }
              }
              Spacer()
              HStack(spacing: 5) {
                Image(systemName: "folder").font(.system(size: 12.5))
                Text("Choisir…").font(.system(size: 13, weight: .medium))
              }
              .foregroundColor(T.textSecondary)
              .padding(.horizontal, 10).padding(.vertical, 6)
              .background(RoundedRectangle(cornerRadius: 8).fill(T.surfaceRaised))
              .overlay(RoundedRectangle(cornerRadius: 8).stroke(T.borderStrong, lineWidth: 1))
              .pointerStyle(.link)
              .onTapGesture {
                let p = NSOpenPanel()
                p.canChooseDirectories = true
                p.canChooseFiles = false
                p.canCreateDirectories = true
                p.directoryURL = URL(fileURLWithPath: parentDir)
                if p.runModal() == .OK, let u = p.url { parentDir = u.path }
              }
            }

            HStack(spacing: 8) {
              Image(systemName: "folder.fill").font(.system(size: 12.5)).foregroundColor(T.link)
              Text(previewPath)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundColor(cleaned.isEmpty ? T.muted : T.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(T.codeBg))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(T.border, lineWidth: 1))
          }

          if let err = createError {
            Text(err)
              .font(.system(size: 13))
              .foregroundColor(T.error)
          }

          HStack {
            Spacer()
            Text("Annuler")
              .font(.system(size: 14))
              .foregroundColor(T.muted)
              .padding(.horizontal, 14).padding(.vertical, 8)
              .clickable(8)
              .onTapGesture {
                createError = nil
                s.paletteMode = returnTo ? .newThread : nil
              }

            Button(action: submitCreate) {
              Text("Créer et lancer")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(cleaned.isEmpty ? T.input : T.accent))
            }
            .buttonStyle(.plain)
            .disabled(cleaned.isEmpty)
            .pointerStyle(cleaned.isEmpty ? nil : .link)
          }
        }
        .padding(18)

        Rectangle().fill(T.border).frame(height: 1)
        HStack(spacing: 12) {
          keyCap("Enter"); Text("Create & start")
          keyCap("Esc"); Text("Back")
          Spacer()
        }
        .font(.system(size: 12.5)).foregroundColor(T.muted)
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(T.canvas)
      }
      .frame(width: 580)
    }
    .onAppear {
      createError = nil
      folderFocus = true
    }
    .onKeyPress(.escape) {
      createError = nil
      s.paletteMode = returnTo ? .newThread : nil
      return .handled
    }
  }

  private func submitCreate() {
    let (ok, msg) = s.createProject(name: newFolderName, parentPath: parentDir)
    if ok {
      newFolderName = ""
      createError = nil
      s.paletteMode = nil
    } else {
      createError = msg
    }
  }

  @ViewBuilder func paletteRow(_ e: PaletteEntry, selected: Bool) -> some View {
    HStack(spacing: 12) {
      switch e.kind {
      case .project(let p): ProjectBadge(path: p)
      case .noProject: ProjectBadge(path: "")
      case .createProject:
        Image(systemName: "folder.badge.plus").font(.system(size: 15)).foregroundColor(T.link).frame(width: 24, height: 22)
      case .openFolder:
        Image(systemName: "plus.rectangle.on.folder").font(.system(size: 14)).foregroundColor(T.sideMuted).frame(width: 24, height: 22)
      case .thread(let t): ProjectBadge(path: t.cwd)
      case .action(let icon, _):
        Image(systemName: icon).font(.system(size: 14)).foregroundColor(T.sideMuted).frame(width: 24, height: 22)
      }
      VStack(alignment: .leading, spacing: 2.5) {
        Text(e.title).font(.system(size: 15, weight: .regular)).foregroundColor(T.text).lineLimit(1)
        if let sub = e.subtitle {
          Text(sub).font(.system(size: 12.5)).foregroundColor(T.muted).lineLimit(1).truncationMode(.middle)
        }
      }
      Spacer()
      if let sc = e.shortcut {
        Text(sc).font(.system(size: 12.5, weight: .medium)).foregroundColor(T.muted)
          .padding(.horizontal, 6).padding(.vertical, 2.5)
      }
    }
    .padding(.horizontal, 12).padding(.vertical, 8.5)
    .background(RoundedRectangle(cornerRadius: 9).fill(selected ? T.rowSelected : .clear))
    .contentShape(Rectangle())
    .pointerStyle(.link)
  }

  func keyCap(_ t: String) -> some View {
    Text(t).font(.system(size: 11.5, weight: .medium)).foregroundColor(T.textSecondary)
      .padding(.horizontal, 6).padding(.vertical, 2.5)
      .background(RoundedRectangle(cornerRadius: 5).fill(T.rowActive))
      .overlay(RoundedRectangle(cornerRadius: 5).stroke(T.borderStrong, lineWidth: 0.5))
  }

  func run(_ e: PaletteEntry) {
    switch e.kind {
    case .project(let p):
      s.paletteMode = nil
      s.startThreadInProject(p)
    case .noProject:
      s.paletteMode = nil
      s.startThreadInProject("")
    case .createProject:
      let seed = q.trimmingCharacters(in: .whitespacesAndNewlines)
      if !seed.isEmpty { newFolderName = seed }
      s.paletteMode = .createProject(returnTo: mode == .newThread)
    case .openFolder:
      s.paletteMode = nil
      let p = NSOpenPanel()
      p.canChooseDirectories = true
      p.canChooseFiles = false
      p.canCreateDirectories = true
      if p.runModal() == .OK, let u = p.url {
        s.addProject(u.path)
        s.startThreadInProject(u.path)
      }
    case .thread(let t):
      s.paletteMode = nil
      s.open(t)
    case .action(_, let fn):
      s.paletteMode = nil
      fn()
    }
  }
}

// ---------- Barre latérale ----------
struct Sidebar: View {
  @Environment(Store.self) var s
  @FocusState private var searchFocus: Bool
  @State private var searchHover = false
  @State private var workingExpanded = true

  var visible: [ThreadInfo] {
    let q = s.search
    let pf = s.projectFilter
    return s.threads.filter { t in
      (q.isEmpty || t.title.localizedCaseInsensitiveContains(q) || projectName(t.cwd).localizedCaseInsensitiveContains(q)) &&
      (pf == nil || (pf == "" ? projectName(t.cwd) == "No project" : t.cwd == pf))
    }
  }

  var body: some View {
    @Bindable var store = s
    let vis = visible
    let livePath = s.livePath
    let isWorkingNow = s.working
    let working = vis.filter { isWorkingNow && livePath == $0.path }
    let workingPaths = Set(working.map(\.path))
    let active = vis.filter { !s.isSettled($0) && !workingPaths.contains($0.path) }
    let settled = vis.filter { s.isSettled($0) && !workingPaths.contains($0.path) }

    VStack(alignment: .leading, spacing: 0) {
      // Barre de titre (T3 : 52 px). Après les feux tricolores : la marque puis « Code » estompé
      // (T3 SidebarBrandMark : text-sm font-medium tracking-tight, « Code » en muted-foreground).
      // T3 : après les feux, le bouton de repli de la sidebar (28 px), puis la marque.
      HStack(spacing: 6) {
        Spacer().frame(width: 70)
        SidebarIconButton(name: "sidebar.left", help: "Replier la barre latérale (⌘B)") {
          NotificationCenter.default.post(name: .toggleSidebar, object: nil)
        }
        Q3Mark(size: 16).padding(.leading, 4)
        Text("Code").font(.system(size: 14, weight: .medium)).tracking(-0.35).foregroundColor(T.muted)
        Spacer()
      }
      .frame(height: 52)
      .contentShape(Rectangle())
      .onTapGesture(count: 2) { zoomWindow() }

      // T3 SidebarThreadHeader : recherche (h-8, rounded-md, px-2) + boutons icône de 28 px. SidebarHeader : p-2.
      HStack(spacing: 4) {
        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(searchFocus || searchHover ? T.sidebarText : T.sidebarIcon)
            .frame(width: 16, height: 16)
          TextField("", text: $store.search, prompt: Text("Search").foregroundColor(T.sideMuted))
            .textFieldStyle(.plain)
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(T.sidebarText)
            .focused($searchFocus)
          if !s.search.isEmpty {
            Image(systemName: "xmark")
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundColor(T.sideMuted)
              .frame(width: 20, height: 20)
              .clickable(R.md)
              .onTapGesture { s.search = "" }
          }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: R.md).fill(searchFocus || searchHover ? T.rowHover : .clear))
        .overlay(RoundedRectangle(cornerRadius: R.md).strokeBorder(searchFocus ? T.accent.opacity(0.7) : .clear, lineWidth: 1))
        .onHover { searchHover = $0 }

        if !s.isAbli {
          SidebarIconButton(name: "folder", help: "Projets", active: s.showProjectMenu || s.projectFilter != nil) {
            s.showPicker = false
            s.paletteMode = nil
            withAnimation(.easeOut(duration: 0.14)) { s.showProjectMenu.toggle() }
          }
        }
        SidebarIconButton(name: "square.and.pencil", help: "Nouveau fil (⌘N)") {
          s.openNewThreadModal()
        }
      }
      .padding(8)

      // Filtre projet actif
      if let f = s.projectFilter, !s.isAbli {
        HStack(spacing: 8) {
          ProjectBadge(path: f)
          Text(f.isEmpty ? "No project" : projectName(f)).font(.system(size: 14, weight: .medium)).foregroundColor(T.sidebarText).lineLimit(1)
          Spacer()
          Image(systemName: "xmark").font(.system(size: 9.5, weight: .semibold)).foregroundColor(T.sideMuted)
            .frame(width: 20, height: 20).clickable(R.md).onTapGesture { s.projectFilter = nil }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: R.control).fill(T.rowSelected))
        .padding(.horizontal, 8).padding(.bottom, 4)
      }

      if s.isAbli {
        HStack(spacing: 6) {
          Image(systemName: "shippingbox").font(.system(size: 12))
          Text("Sandbox VM · fils de l'agent").font(.system(size: 12, weight: .medium))
        }
        .foregroundColor(T.warningText)
        .padding(.horizontal, 18).padding(.bottom, 6)
      }

      // Liste des fils actifs (cartes de 78 px séparées de 2 px). Les fils « Settled » dépliés viennent à la suite.
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if active.isEmpty && working.isEmpty && settled.isEmpty {
            Text(s.search.isEmpty ? "Aucun fil pour l'instant" : "Aucun résultat")
              .font(.system(size: 12)).foregroundColor(T.sideMuted)
              .frame(maxWidth: .infinity).padding(.top, 40)
          } else {
            ForEach(active) { row($0, settled: false, working: false) }
          }
          if s.showSettled && !settled.isEmpty {
            shelfHeader("Settled", count: settled.count, expanded: true) {
              withAnimation(.easeOut(duration: 0.14)) { s.showSettled = false }
            }
            .padding(.top, 4)
            ForEach(settled) { row($0, settled: true, working: false) }
          }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
      }
      .hideScrollbars()

      // T3 : les étagères « Working » et « Settled » restent en bas de la sidebar, sous la liste.
      VStack(alignment: .leading, spacing: 0) {
        if !working.isEmpty {
          shelfHeader("Working", count: working.count, expanded: workingExpanded) {
            withAnimation(.easeOut(duration: 0.14)) { workingExpanded.toggle() }
          }
          if workingExpanded {
            ForEach(working) { row($0, settled: false, working: true) }
          }
        }
        if !settled.isEmpty && !s.showSettled {
          shelfHeader("Settled", count: settled.count, expanded: false) {
            withAnimation(.easeOut(duration: 0.14)) { s.showSettled = true }
          }
        }
      }
      .padding(.horizontal, 8)

      // T3 SidebarChromeFooter : rangée de boutons icône de 32 px (icône 16 px) en bas de la sidebar.
      HStack(spacing: 0) {
        SidebarFooterButton(name: "slider.horizontal.3", help: "Modèle et réglages de Qwen") {
          s.showProjectMenu = false
          s.paletteMode = nil
          withAnimation(.easeOut(duration: 0.14)) { s.showPicker.toggle() }
        }
        SidebarFooterButton(name: "list.bullet.rectangle", help: "Infos Qwen & Mac (⌘I)") {
          NotificationCenter.default.post(name: .toggleInfo, object: nil)
        }
        SidebarFooterButton(name: "globe", help: "Navigateur distant (⇧⌘B)") {
          NotificationCenter.default.post(name: .toggleBrowser, object: nil)
        }
        SidebarFooterButton(name: "command", help: "Palette de commandes (⌘K)") {
          s.showPicker = false
          s.showProjectMenu = false
          withAnimation(.easeOut(duration: 0.14)) { s.paletteMode = s.paletteMode == nil ? .command : nil }
        }
        Spacer()
      }
      .padding(8)
    }
    .background(T.sidebar)
    .onChange(of: s.focusSearchTick) { _, _ in searchFocus = true }
  }

  // T3 CollapsibleSectionHeader : h-8, px-2, text-xs font-medium, couleur sidebar-muted ; compteur puis chevron (size-3).
  func shelfHeader(_ title: String, count: Int, expanded: Bool, toggle: (() -> Void)?) -> some View {
    HStack(spacing: 8) {
      Text(title).lineLimit(1)
      Spacer(minLength: 8)
      Text("\(count)").fontWeight(.regular).monospacedDigit()
      Image(systemName: "chevron.down")
        .font(.system(size: 8.5, weight: .bold))
        .frame(width: 12, height: 12)
        .rotationEffect(.degrees(expanded ? 0 : -90))
    }
    .font(.system(size: 12, weight: .medium))
    .foregroundColor(T.sideMuted)
    .padding(.horizontal, 8)
    .frame(height: 32)
    .contentShape(Rectangle())
    .padding(.horizontal, 2)
    .onTapGesture { toggle?() }
    .pointerStyle(toggle == nil ? nil : .link)
  }

  func row(_ t: ThreadInfo, settled: Bool, working: Bool) -> some View {
    ThreadRow(
      t: t,
      selected: s.current?.path == t.path,
      isWorking: working,
      workStart: working ? s.turnStart : nil,
      isSettled: settled,
      isAbli: s.isAbli,
      onToggleSettle: { s.settle(t, !settled) }
    )
    .onTapGesture { s.open(t) }
    .contextMenu {
      Button("Renommer…") { s.renamingThread = t }
      if settled { Button("Unsettle") { s.settle(t, false) } }
      else { Button("Settle") { s.settle(t, true) } }
      if !s.isAbli && !t.cwd.isEmpty {
        Divider()
        Button("Ouvrir le dossier dans le Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: t.cwd)) }
      }
      Button("Copier le chemin") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t.path, forType: .string)
        s.showToast("Chemin copié")
      }
    }
  }
}

// Bouton du pied de sidebar (T3 SidebarMenuButton size « icon » : 32 px, rayon 8, icône 16 px en --sidebar-icon-color ;
// survol : fond row-hover, icône claire).
struct SidebarFooterButton: View {
  let name: String
  var help = ""
  var action: () -> Void = {}
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Image(systemName: name)
        .font(.system(size: 14, weight: .regular))
        .foregroundColor(hover ? T.sidebarText : T.sidebarIcon)
        .frame(width: 32, height: 32)
        .background(RoundedRectangle(cornerRadius: R.control).fill(hover ? T.rowHover : .clear))
    }
    .buttonStyle(PressScaleStyle())
    .onHover { hover = $0 }
    .pointerStyle(.link)
    .help(help)
  }
}

// Bouton icône de la sidebar (T3 SidebarHeaderIconButton : 28 px, rayon 8, icône 16 px couleur --sidebar-icon-color ;
// survol : fond row-hover et icône claire ; actif : fond row-selected).
struct SidebarIconButton: View {
  let name: String
  var help = ""
  var active = false
  var action: () -> Void = {}
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Image(systemName: name)
        .font(.system(size: 13.5, weight: .medium))
        .foregroundColor(active || hover ? T.sidebarText : T.sidebarIcon)
        .frame(width: 28, height: 28)
        .background(RoundedRectangle(cornerRadius: R.control).fill(active ? T.rowSelected : (hover ? T.rowHover : .clear)))
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
    .pointerStyle(.link)
    .help(help)
  }
}

// T3 formatWorkingDurationLabel : 12s, 3m, 1h 5m.
func workingDuration(_ secs: Int) -> String {
  if secs < 60 { return "\(max(0, secs))s" }
  let m = secs / 60
  if m < 60 { return "\(m)m" }
  return "\(m / 60)h \(m % 60)m"
}

// Carte de fil de T3 (SidebarThreadRow, variante « card », disposition par défaut) :
//   haut   : pastille projet + nom du projet ······ heure ou statut (Working en bleu, avec sa durée)
//   milieu : titre (14 px)
//   bas    : machine ······ modèle
// Hauteur 78 px (py 8 + 20 + 4+20 + 2+16), coins de 6 px, 2 px entre deux cartes.
// Un fil qui n'est pas ouvert passe « en retrait » (T3 shouldRecedeThreadListRow) : titre normal à 75 %.
// Ligne isolée sans @Environment(Store) → 0 re-render inutile !
struct ThreadRow: View {
  let t: ThreadInfo
  let selected: Bool
  let isWorking: Bool
  var workStart: Date? = nil
  let isSettled: Bool
  let isAbli: Bool
  let onToggleSettle: () -> Void
  @State private var hover = false
  @State private var actionHover = false

  private var recede: Bool { !selected }

  private var titleColor: Color {
    if isSettled && !selected && !hover { return T.sidebarLabel }
    if recede && !hover { return T.sidebarText.opacity(0.75) }
    return T.sidebarText
  }

  private var labelColor: Color { T.sidebarLabel }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        ProjectBadge(path: t.cwd)
        Text(projectName(t.cwd))
          .font(.system(size: 12))
          .foregroundColor(labelColor)
          .lineLimit(1)
        Spacer(minLength: 6)
        statusSlot
      }
      .frame(height: 20)

      Text(t.title)
        .font(.system(size: 14, weight: recede ? .regular : .medium))
        .foregroundColor(titleColor)
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(height: 20, alignment: .leading)
        .padding(.top, 4)

      HStack(spacing: 6) {
        HStack(spacing: 6) {
          Image(systemName: isAbli ? "shippingbox" : "laptopcomputer")
            .font(.system(size: 10.5))
            .foregroundColor(T.muted)
            .frame(width: 14, height: 14)
          Text(isAbli ? "qwen-sandbox" : localHostName)
            .font(.system(size: 12))
            .foregroundColor(labelColor)
            .lineLimit(1)
        }
        Spacer(minLength: 6)
        QwenMark(size: 14)
      }
      .frame(minHeight: 16)
      .padding(.top, 2)
    }
    .padding(.horizontal, 10).padding(.vertical, 8)
    .frame(height: 78, alignment: .top)
    .background(RoundedRectangle(cornerRadius: R.md).fill(selected ? T.rowActive : (hover ? T.rowHover : .clear)))
    // T3 : un fil en cours qui n'est pas ouvert est atténué (opacity-70), pleinement visible au survol.
    .opacity(isWorking && recede && !hover ? 0.7 : 1)
    .contentShape(Rectangle())
    .onHover { hover = $0 }
    .pointerStyle(.link)
    .padding(.vertical, 2)
  }

  // Emplacement de droite de la ligne du haut : statut, sinon heure ; au survol, Settle / Unsettle.
  @ViewBuilder private var statusSlot: some View {
    if isWorking {
      TimelineView(.periodic(from: .now, by: 1)) { ctx in
        let secs = Int(ctx.date.timeIntervalSince(workStart ?? ctx.date))
        HStack(spacing: 4) {
          Image(systemName: "circle.dashed").font(.system(size: 12, weight: .medium))
          Text("Working")
          Text(workingDuration(secs)).monospacedDigit()
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(T.link)
      }
    } else if hover {
      HStack(spacing: 4) {
        Image(systemName: isSettled ? "arrow.uturn.backward" : "checkmark").font(.system(size: 10.5, weight: .semibold))
        Text(isSettled ? "Unsettle" : "Settle")
      }
      .font(.system(size: 12))
      .foregroundColor(actionHover ? T.text : T.muted)
      .padding(.horizontal, 6)
      .frame(height: 20)
      .contentShape(Rectangle())
      .onHover { actionHover = $0 }
      .onTapGesture(perform: onToggleSettle)
    } else {
      Text(ago(t.date))
        .font(.system(size: 12))
        .foregroundColor(labelColor)
        .monospacedDigit()
    }
  }
}

// ---------- Réflexion visible en clair ----------
struct ThoughtBlock: View, Equatable {
  let st: Step
  // Choix explicite de l'utilisateur (nil = comportement par défaut : ouverte pendant l'écriture, repliée après).
  // Un choix fait pendant l'écriture est gardé quand la réflexion se termine.
  @State private var userExpanded: Bool? = nil
  @State private var hover = false

  static func == (lhs: ThoughtBlock, rhs: ThoughtBlock) -> Bool {
    lhs.st == rhs.st
  }

  private var expanded: Bool { userExpanded ?? st.running }

  // T3 : aperçu sur une ligne = les ~2 000 premiers caractères de la réflexion, retours à la ligne aplatis.
  private var preview: String {
    st.detail.prefix(2_048)
      .split(whereSeparator: \.isNewline)
      .joined(separator: " ")
      .trimmingCharacters(in: .whitespaces)
  }

  // T3 (WorkEntryLogRow, réflexion) : ligne de 24 px — icône cerveau, aperçu en foreground/80, chevron à droite ;
  // dépliée, le texte entier dans une boîte de 384 px max, décalée de 28 px, qui suit l'écriture en direct.
  var body: some View {
    let pv = preview
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Image(systemName: "brain")
          .font(.system(size: 13))
          .foregroundColor(T.muted)
          .frame(width: 24, height: 24)
        Text(expanded || pv.isEmpty ? (st.running ? "Thinking" : "Thought") : pv)
          .font(.system(size: 14))
          .foregroundColor(T.text.opacity(0.8))
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(maxWidth: .infinity, alignment: .leading)
        if !st.detail.isEmpty {
          Image(systemName: "chevron.right")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundColor(T.muted.opacity(0.7))
            .rotationEffect(.degrees(expanded ? 90 : 0))
            .frame(width: 16, height: 16)
        }
      }
      .frame(minHeight: 24)
      .padding(.horizontal, 2).padding(.vertical, 2)
      .background(RoundedRectangle(cornerRadius: R.md).fill(hover && !st.detail.isEmpty ? T.accentFill : .clear))
      .contentShape(Rectangle())
      .onHover { hover = $0 }
      .pointerStyle(st.detail.isEmpty ? nil : .link)
      .onTapGesture {
        guard !st.detail.isEmpty else { return }
        let next = !expanded
        withAnimation(.easeOut(duration: 0.2)) { userExpanded = next }
      }

      if expanded && !st.detail.isEmpty {
        LiveTextBox(text: st.detail, running: st.running, size: 14, color: T.text, lineSpacing: 6)
          .padding(.leading, 28).padding(.vertical, 4)
          .transaction { $0.animation = nil }
      }
    }
  }
}

// Boîte de texte long de T3 (WorkLogDetails « text » : max-h-96, défilement propre, suit le bas pendant l'écriture
// tant que l'on y est). Liste paresseuse à l'intérieur : seuls les morceaux visibles sont mis en page,
// même pour une réflexion de plusieurs centaines de milliers de caractères.
struct LiveTextBox: View {
  let text: String
  var running = false
  var size: CGFloat = 14
  var color: Color = T.text
  var lineSpacing: CGFloat = 6
  var design: Font.Design = .default
  var maxHeight: CGFloat = 384
  @State private var contentH: CGFloat = 0
  @State private var atBottom = true

  var body: some View {
    let parts = TextChunkCache.shared.chunks(text)
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: lineSpacing) {
          ForEach(parts.indices, id: \.self) { i in
            Text(parts[i])
              .font(.system(size: size, design: design))
              .foregroundColor(color)
              .lineSpacing(lineSpacing)
              .textSelection(.enabled)
              .fixedSize(horizontal: false, vertical: true)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          Color.clear.frame(height: 1).id("live-end")
        }
        .padding(.horizontal, 2)
      }
      .scrollIndicators(.never)
      .frame(height: min(max(contentH, size * 1.7), maxHeight))
      .onScrollGeometryChange(for: CGSize.self) { g in
        CGSize(width: g.contentSize.height, height: g.contentOffset.y + g.containerSize.height)
      } action: { _, v in
        if abs(contentH - v.width) > 0.5 { contentH = v.width }
        atBottom = v.height >= v.width - 6
      }
      .onAppear { if running { proxy.scrollTo("live-end", anchor: .bottom) } }
      .onChange(of: text.utf8.count) { _, _ in
        if running && atBottom { proxy.scrollTo("live-end", anchor: .bottom) }
      }
    }
  }
}

// ---------- Étape outil (T3 WorkEntryLogRow / WorkLogRow) ----------
// Ligne de 24 px : icône 16 px dans une colonne de 24 px, libellé 14 px en secondary-label (une ligne),
// heure au survol, chevron à droite ; dépliée : sortie en monospace 11 px, décalée de 28 px, 256 px max.
struct StepRow: View, Equatable {
  let st: Step
  @State private var open = false
  @State private var hover = false
  @State private var copied = false

  static func == (lhs: StepRow, rhs: StepRow) -> Bool {
    lhs.st == rhs.st
  }

  var icon: String {
    switch st.kind {
    case "bash": return "terminal"
    case "edit": return "square.and.pencil"
    case "read": return "doc.text"
    case "web": return "globe"
    case "search": return "magnifyingglass"
    case "server": return "bolt.horizontal.circle"
    default: return "wrench.and.screwdriver"
    }
  }

  var expandable: Bool { !st.detail.isEmpty }

  var label: String {
    let verb = st.running && st.kind == "bash" ? "Running" : st.verb
    return verb.isEmpty ? st.title : verb + " " + st.title
  }

  var body: some View {
    if st.kind == "thought" {
      ThoughtBlock(st: st).equatable()
    } else if st.kind == "note" {
      // Texte intermédiaire de Qwen entre deux outils : comme une réponse (T3 : message assistant, px-1 py-0.5).
      MarkdownView(text: st.title, fontSize: 14, textColor: T.textSecondary).equatable()
        .padding(.horizontal, 4).padding(.vertical, 2)
    } else {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 6) {
          Image(systemName: icon)
            .font(.system(size: 13))
            .foregroundColor(st.isError ? T.error : (st.kind == "server" ? T.accent : T.muted))
            .frame(width: 24, height: 24)

          Text(label)
            .font(.system(size: 14, weight: st.isError ? .medium : .regular))
            .foregroundColor(st.isError ? T.error : (st.running ? T.textSecondary : T.muted))
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)

          if st.running && st.kind != "server" {
            ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 16, height: 16)
          }

          if hover || open {
            Text(st.time, style: .time)
              .font(.system(size: 12)).foregroundColor(T.muted).monospacedDigit()
          }
          if open {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
              .font(.system(size: 10.5))
              .foregroundColor(copied ? T.success : T.muted)
              .frame(width: 16, height: 16)
              .contentShape(Rectangle())
              .help("Copier la sortie")
              .onTapGesture {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(st.detail, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
              }
          }
          if expandable {
            Image(systemName: "chevron.right")
              .font(.system(size: 8.5, weight: .bold))
              .foregroundColor(T.muted.opacity(0.7))
              .rotationEffect(.degrees(open ? 90 : 0))
              .frame(width: 16, height: 16)
          }
        }
        .frame(minHeight: 24)
        .padding(.horizontal, 2).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: R.md).fill(expandable && hover ? T.accentFill : .clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .pointerStyle(expandable ? .link : nil)
        .onTapGesture { if expandable { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } }

        if open {
          LiveTextBox(
            text: st.detail, running: st.running, size: 11,
            color: st.isError ? T.errorText : T.muted, lineSpacing: 4.5, design: .monospaced, maxHeight: 256
          )
          .padding(.leading, 28).padding(.vertical, 4)
        }
      }
    }
  }
}

func fmtSecs(_ s: Int) -> String { s < 60 ? "\(s)s" : "\(s / 60)m \(s % 60)s" }

// T3 (work-log presentation) : plusieurs commandes terminées à la suite deviennent une seule ligne « Ran N commands ».
enum StepSegment: Identifiable {
  case one(Step)
  case commands([Step])
  var id: String {
    switch self {
    case .one(let s): return s.id
    case .commands(let a): return "cmds-" + (a.first?.id ?? "")
    }
  }
}

func stepSegments(_ steps: [Step]) -> [StepSegment] {
  var out: [StepSegment] = []
  var run: [Step] = []
  func flush() {
    if run.count >= 2 { out.append(.commands(run)) } else { out.append(contentsOf: run.map { .one($0) }) }
    run = []
  }
  for st in steps {
    if st.kind == "bash" && !st.running { run.append(st) } else { flush(); out.append(.one(st)) }
  }
  flush()
  return out
}

// Ligne de groupe : même gabarit qu'une étape (24 px, icône terminal, libellé gris, chevron) ;
// dépliée, chaque commande en dessous, décalée de 28 px.
struct CommandGroupRow: View {
  let steps: [Step]
  @State private var open = false
  @State private var hover = false

  var body: some View {
    let failed = steps.contains { $0.isError }
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Image(systemName: "terminal")
          .font(.system(size: 13))
          .foregroundColor(failed ? T.error : T.muted)
          .frame(width: 24, height: 24)
        Text("Ran \(steps.count) commands")
          .font(.system(size: 14))
          .foregroundColor(T.muted)
          .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "chevron.right")
          .font(.system(size: 8.5, weight: .bold))
          .foregroundColor(T.muted.opacity(0.7))
          .rotationEffect(.degrees(open ? 90 : 0))
          .frame(width: 16, height: 16)
      }
      .frame(minHeight: 24)
      .padding(.horizontal, 2).padding(.vertical, 2)
      .background(RoundedRectangle(cornerRadius: R.md).fill(hover ? T.accentFill : .clear))
      .contentShape(Rectangle())
      .onHover { hover = $0 }
      .pointerStyle(.link)
      .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } }

      if open {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(steps) { StepRow(st: $0).equatable() }
        }
        .padding(.leading, 28)
      }
    }
  }
}

// T3 WorkingTimelineRow : « Working for 1m 20s » en 14 px gris, ligne de 24 px, trait fin dessous (border/60).
// Q3 y ajoute la vitesse de Qwen et la lecture du contexte.
struct WorkingRow: View {
  @Environment(QwenMonitor.self) var mon
  let start: Date

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { ctx in
      let s = max(0, Int(ctx.date.timeIntervalSince(start)))
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text("Working for \(fmtSecs(s))")
        if mon.decoding && mon.live > 0 {
          Text(String(format: "%.0f tok/s", mon.live))
            .fontWeight(.medium)
            .foregroundColor(speedColor(mon.live))
        }
        if mon.prefilling {
          Text("lecture du contexte…").foregroundColor(T.link)
        }
        Spacer(minLength: 0)
      }
      .font(.system(size: 14))
      .foregroundColor(T.muted)
      .monospacedDigit()
      .frame(height: 24)
      .padding(.horizontal, 4)
      .padding(.top, 4).padding(.bottom, 8)
      .overlay(alignment: .bottom) { Rectangle().fill(T.border.opacity(0.6)).frame(height: 1) }
    }
  }
}

// T3 TurnFoldTimelineRow : « Worked for 3m 20s » + chevron, heure au survol à droite, trait fin dessous.
struct TurnFoldRow: View {
  let label: String
  let expanded: Bool
  let time: Date?
  let toggle: () -> Void
  @State private var hover = false

  var body: some View {
    HStack(spacing: 4) {
      HStack(spacing: 4) {
        Text(label).monospacedDigit()
        Image(systemName: expanded ? "chevron.down" : "chevron.right")
          .font(.system(size: 9.5, weight: .semibold))
          .frame(width: 14, height: 14)
      }
      .font(.system(size: 14))
      .foregroundColor(hover ? T.text : T.muted)
      .padding(.horizontal, 4)
      .frame(height: 24)
      .contentShape(Rectangle())
      .onTapGesture(perform: toggle)
      .pointerStyle(.link)
      Spacer(minLength: 0)
      if hover, let time {
        Text(time, style: .time).font(.system(size: 12)).foregroundColor(T.muted).monospacedDigit()
      }
    }
    .padding(.top, 4).padding(.bottom, 8).padding(.trailing, 2)
    .overlay(alignment: .bottom) { Rectangle().fill(T.border.opacity(0.6)).frame(height: 1) }
    .onHover { hover = $0 }
  }
}

// Un tour de Qwen, dans l'ordre de T3 :
//   fini    : « Worked for … » (repliable, replié par défaut) → étapes si déplié → réponse → copier / heure au survol ;
//   en cours: étapes → réponse qui s'écrit → « Working for … » en bas.
struct TurnView: View, Equatable {
  let t: Turn
  var isLast = false
  @State private var collapsed: Bool? = nil
  @State private var copied = false
  @State private var hover = false

  static func == (lhs: TurnView, rhs: TurnView) -> Bool {
    lhs.t == rhs.t && lhs.isLast == rhs.isLast
  }

  var open: Bool { collapsed.map { !$0 } ?? (t.working || t.answer.isEmpty) }
  var secs: Int { max(0, Int((t.end ?? Date()).timeIntervalSince(t.start))) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !t.working && !t.steps.isEmpty {
        TurnFoldRow(label: "Worked for \(fmtSecs(secs))", expanded: open, time: t.end) {
          withAnimation(.easeOut(duration: 0.2)) { collapsed = open }
        }
        .padding(.bottom, 6)
      }

      if (t.working || open) && !t.steps.isEmpty {
        // T3 WorkLogBlock : lignes sans espace entre elles, 8 px après le groupe.
        // Pile simple (pas paresseuse) : une liste paresseuse dans la liste du fil laissait des trous
        // vides pendant le défilement automatique (« juste une barre verticale »).
        VStack(alignment: .leading, spacing: 0) {
          ForEach(stepSegments(t.steps)) { seg in
            switch seg {
            case .one(let st): StepRow(st: st).equatable()
            case .commands(let sts): CommandGroupRow(steps: sts)
            }
          }
        }
        .padding(.bottom, 8)
      }

      if t.working && t.steps.isEmpty && t.answer.isEmpty {
        HStack(spacing: 6) {
          Image(systemName: "brain").font(.system(size: 13)).foregroundColor(T.muted).frame(width: 24, height: 24)
          Text("Thinking").font(.system(size: 14)).foregroundColor(T.text.opacity(0.8))
        }
        .padding(.horizontal, 2).padding(.vertical, 2)
        .padding(.bottom, 8)
      }

      if !t.answer.isEmpty {
        // T3 : message assistant en text-sm, leading-relaxed, foreground à 90 % ; px-1 py-0.5, 8 px après.
        MarkdownView(text: t.answer, fontSize: 14, textColor: MDCache.bodyTextColor, streaming: t.working)
          .equatable()
          .padding(.horizontal, 4).padding(.vertical, 2)
          .padding(.bottom, 8)

        if !t.working {
          HStack(spacing: 8) {
            HStack(spacing: 4) {
              Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11))
                .foregroundColor(copied ? T.success : T.muted)
              if copied {
                Text("Copié").font(.system(size: 12, weight: .medium)).foregroundColor(T.success)
              }
            }
            .frame(height: 24).padding(.horizontal, 6)
            .clickable(R.md)
            .help("Copier la réponse")
            .onTapGesture {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(t.answer, forType: .string)
              copied = true
              DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }

            Text(t.end ?? Date(), style: .time)
              .font(.system(size: 12)).foregroundColor(T.muted).monospacedDigit()
          }
          .padding(.horizontal, 2)
          .opacity(hover || copied || isLast ? 1 : 0)
        }
      }

      if t.working {
        WorkingRow(start: t.start)
          .padding(.bottom, 6)
      }
    }
    .onHover { hover = $0 }
  }
}

// ---------- Sélecteur de modèle T3 Code ----------
struct ModelPicker: View {
  @Environment(Store.self) var s
  @Environment(QwenMonitor.self) var mon
  @State private var query = ""
  @State private var railFilter: String = "all"
  @FocusState private var searchFocus: Bool
  var close: () -> Void

  struct ModelItem: Identifiable {
    let id: String
    let name: String
    let subtitle: String
    let shortcut: String
    let abli: Bool
  }

  let allModels: [ModelItem] = [
    ModelItem(id: "classic", name: "Qwen4 35B-A3B", subtitle: "Local sur le Mac · Splash", shortcut: "⇧⌘1", abli: false),
    ModelItem(id: "abli", name: "Qwen4 abliterated", subtitle: "Pi dans la VM qwen-sandbox", shortcut: "⇧⌘2", abli: true),
  ]

  var filteredModels: [ModelItem] {
    allModels.filter { m in
      let railOK = railFilter == "all" || railFilter == m.id
      let qOK = query.isEmpty || m.name.localizedCaseInsensitiveContains(query) || m.subtitle.localizedCaseInsensitiveContains(query)
      return railOK && qOK
    }
  }

  var body: some View {
    Panel {
      VStack(spacing: 0) {
        HStack(alignment: .top, spacing: 0) {
          VStack(spacing: 10) {
            railBtn(id: "all", help: "Tous les modèles") {
              Image(systemName: "star.fill").font(.system(size: 15.5))
                .foregroundColor(railFilter == "all" ? T.text : T.muted)
            }
            railBtn(id: "classic", help: "Qwen4 local (Mac)") {
              QwenMark(size: 20).opacity(railFilter == "classic" || s.mode == "classic" ? 1 : 0.6)
            }
            railBtn(id: "abli", help: "Qwen4 abliterated (VM)") {
              ZStack(alignment: .bottomTrailing) {
                QwenMark(size: 20).opacity(railFilter == "abli" || s.mode == "abli" ? 1 : 0.6)
                Image(systemName: "shippingbox.fill").font(.system(size: 9)).foregroundColor(T.warning).offset(x: 4, y: 3)
              }
            }
          }
          .padding(.vertical, 12)
          .frame(width: 58)

          Rectangle().fill(T.border).frame(width: 1)

          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
              Image(systemName: "magnifyingglass").font(.system(size: 13.5)).foregroundColor(T.muted)
              TextField("Search models...", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 14.5))
                .foregroundColor(T.text)
                .focused($searchFocus)
              if !query.isEmpty {
                Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundColor(T.muted)
                  .pointerStyle(.link).onTapGesture { query = "" }
              }
            }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 6)
            Rectangle().fill(searchFocus ? T.accent : T.border).frame(height: 1).padding(.horizontal, 12).padding(.bottom, 6)

            ForEach(filteredModels) { m in
              modelRow(m)
            }
            Spacer(minLength: 0)
          }
          .frame(width: 344)

          Rectangle().fill(T.border).frame(width: 1)

          VStack(alignment: .leading, spacing: 2) {
            HStack {
              Text("Reasoning").foregroundColor(T.muted)
              Spacer()
              Text(s.isAbli ? "abliterated" : "Qwen4").foregroundColor(T.sideMuted)
            }
            .font(.system(size: 13.5, weight: .medium))
            .padding(.horizontal, 12).padding(.top, 13).padding(.bottom, 7)

            Rectangle().fill(T.border).frame(height: 1).padding(.horizontal, 12).padding(.bottom, 5)

            ScrollView {
              VStack(spacing: 2) {
                ForEach(s.levels, id: \.self) { l in
                  HStack {
                    Text(thinkingLabel(l))
                      .font(.system(size: 14.5, weight: l == s.thinking ? .medium : .regular))
                      .foregroundColor(l == s.thinking ? T.text : T.textSecondary)
                    Spacer()
                    if l == "high" && s.thinking != l {
                      Text("Default").font(.system(size: 12.5)).foregroundColor(T.muted)
                    }
                    if l == s.thinking {
                      Image(systemName: "checkmark").font(.system(size: 11.5, weight: .semibold)).foregroundColor(T.accent)
                    }
                  }
                  .padding(.horizontal, 10).padding(.vertical, 7)
                  .background(RoundedRectangle(cornerRadius: 7).fill(l == s.thinking ? T.rowActive : .clear))
                  .clickable(7)
                  .padding(.horizontal, 6)
                  .onTapGesture { s.setThinking(l) }
                }
              }
              .padding(.bottom, 8)
            }
            .hideScrollbars()
          }
          .frame(width: 264)
        }
        .frame(height: 332)

        Rectangle().fill(T.border).frame(height: 1)

        HStack(spacing: 8) {
          // Contexte : 32K / 64K / 128K / 256K
          HStack(spacing: 2) {
            ForEach([(32768, "32K"), (65536, "64K"), (131072, "128K"), (262144, "256K")], id: \.0) { c, l in
              Text(l)
                .font(.system(size: 13, weight: s.ctx == c ? .semibold : .regular))
                .foregroundColor(s.ctx == c ? T.text : T.muted)
                .padding(.horizontal, 8.5).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6.5).fill(s.ctx == c ? T.rowSelected : .clear))
                .contentShape(Rectangle())
                .pointerStyle(.link)
                .onTapGesture { s.setCtx(c) }
            }
          }
          .padding(3)
          .background(RoundedRectangle(cornerRadius: 9).fill(T.canvas))
          .overlay(RoundedRectangle(cornerRadius: 9).stroke(T.border, lineWidth: 1))

          // Format du cache KV : int8 / nvfp4 (QWEN4_KV)
          HStack(spacing: 2) {
            Text("KV")
              .font(.system(size: 12, weight: .medium))
              .foregroundColor(T.muted)
              .padding(.leading, 6).padding(.trailing, 3)
            ForEach(["int8", "nvfp4"], id: \.self) { fmt in
              Text(fmt)
                .font(.system(size: 13, weight: s.kv == fmt ? .semibold : .regular, design: .monospaced))
                .foregroundColor(s.kv == fmt ? T.text : T.muted)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6.5).fill(s.kv == fmt ? T.rowSelected : .clear))
                .contentShape(Rectangle())
                .pointerStyle(.link)
                .onTapGesture { s.setKv(fmt) }
            }
          }
          .padding(3)
          .background(RoundedRectangle(cornerRadius: 9).fill(T.canvas))
          .overlay(RoundedRectangle(cornerRadius: 9).stroke(T.border, lineWidth: 1))
          .help("Format du cache KV (QWEN4_KV)")

          // Vision
          HStack(spacing: 5) {
            Image(systemName: s.vision ? "eye.fill" : "eye.slash")
              .font(.system(size: 12.5))
              .foregroundColor(s.vision ? T.link : T.muted)
            Text("Vision").font(.system(size: 13, weight: s.vision ? .medium : .regular))
          }
          .foregroundColor(s.vision ? T.text : T.muted)
          .padding(.horizontal, 9.5).padding(.vertical, 6)
          .background(RoundedRectangle(cornerRadius: 8.5).fill(s.vision ? T.accent.opacity(0.18) : T.canvas))
          .overlay(RoundedRectangle(cornerRadius: 8.5).stroke(s.vision ? T.accent.opacity(0.5) : T.border, lineWidth: 1))
          .pointerStyle(.link)
          .onTapGesture { s.setVision(!s.vision) }

          Spacer(minLength: 4)

          HStack(spacing: 5) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Text(status).lineLimit(1)
          }
          .font(.system(size: 12.5)).foregroundColor(T.muted)

          if mon.serverUp {
            Text("Arrêter")
              .font(.system(size: 12.5, weight: .medium))
              .foregroundColor(T.error)
              .padding(.horizontal, 8).padding(.vertical, 4)
              .background(RoundedRectangle(cornerRadius: 6).fill(T.error.opacity(0.12)))
              .clickable(6, fill: false)
              .onTapGesture { s.stopServer() }
          }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(T.surface)
      }
      .frame(width: 668)
    }
    .onKeyPress(.escape) { close(); return .handled }
  }

  func railBtn<Icon: View>(id: String, help: String, @ViewBuilder icon: () -> Icon) -> some View {
    icon()
      .frame(width: 36, height: 34)
      .background(RoundedRectangle(cornerRadius: 9).fill(railFilter == id ? T.rowActive : .clear))
      .overlay(RoundedRectangle(cornerRadius: 9).stroke(railFilter == id ? T.borderStrong : .clear, lineWidth: 1))
      .clickable(9, fill: railFilter != id)
      .help(help)
      .onTapGesture {
        railFilter = id
        if id == "classic" || id == "abli" { s.setMode(id) }
      }
  }

  func modelRow(_ m: ModelItem) -> some View {
    let selected = s.mode == m.id
    return HStack(spacing: 10) {
      ZStack(alignment: .bottomTrailing) {
        QwenMark(size: 19)
        if m.abli {
          Image(systemName: "shippingbox.fill").font(.system(size: 8.5)).foregroundColor(T.warning).offset(x: 4, y: 3)
        }
      }
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(m.name).font(.system(size: 14.5, weight: selected ? .semibold : .regular)).foregroundColor(T.text)
          if selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(T.accent) }
        }
        Text(m.subtitle).font(.system(size: 12.5)).foregroundColor(T.muted).lineLimit(1)
      }
      Spacer()
      Text(m.shortcut).font(.system(size: 12, weight: .medium)).foregroundColor(T.muted)
        .padding(.horizontal, 6).padding(.vertical, 2.5)
        .background(RoundedRectangle(cornerRadius: 5).fill(T.surfaceRaised))
    }
    .padding(.horizontal, 10).padding(.vertical, 8.5)
    .background(RoundedRectangle(cornerRadius: 9).fill(selected ? T.rowActive : .clear))
    .clickable(9, fill: !selected)
    .padding(.horizontal, 6)
    .onTapGesture { s.setMode(m.id) }
  }

  var dot: Color { s.starting ? T.warning : (!mon.serverUp ? T.muted : (s.serverMatches ? T.success : T.warning)) }
  var status: String {
    if s.starting { return "Démarrage…" }
    if !mon.serverUp { return "Arrêté · démarre au 1er message" }
    let kvPart = mon.kvFormat.isEmpty ? "" : " · \(mon.kvFormat)"
    return s.serverMatches ? "Prêt" : "Relance (\(mon.maxLen / 1024)K\(kvPart)\(mon.vision ? " · vision" : ""))"
  }
}

// ---------- Champ texte natif ultra-fluide (NSTextView, ⌘V image, Entrée/Shift+Entrée, zéro lag) ----------
final class Q3InputTextView: NSTextView {
  var onReturn: (() -> Bool)?
  var onTab: (() -> Bool)?
  var onArrowUp: (() -> Bool)?
  var onArrowDown: (() -> Bool)?
  var onEscape: (() -> Bool)?
  var onPasteImage: ((NSImage) -> Void)?
  var onFocusChange: ((Bool) -> Void)?

  override func becomeFirstResponder() -> Bool {
    let ok = super.becomeFirstResponder()
    if ok { onFocusChange?(true) }
    return ok
  }

  override func resignFirstResponder() -> Bool {
    let ok = super.resignFirstResponder()
    if ok { onFocusChange?(false) }
    return ok
  }

  override func keyDown(with event: NSEvent) {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    switch event.keyCode {
    case 36, 76: // Return / Enter
      if !flags.contains(.shift) && !flags.contains(.option), onReturn?() == true { return }
    case 48: // Tab
      if onTab?() == true { return }
    case 126: // Up arrow
      if onArrowUp?() == true { return }
    case 125: // Down arrow
      if onArrowDown?() == true { return }
    case 53: // Escape
      if onEscape?() == true { return }
    default:
      break
    }
    super.keyDown(with: event)
  }

  override func paste(_ sender: Any?) {
    let pb = NSPasteboard.general
    if let img = NSImage(pasteboard: pb), pb.string(forType: .string) == nil {
      onPasteImage?(img)
      return
    }
    super.pasteAsPlainText(sender)
  }
}

struct ComposerTextView: NSViewRepresentable {
  // T3 : text-sm (14 px), leading-relaxed (1,625 → 22,75 px), texte --foreground.
  // CSS centre le texte dans sa ligne : on décale la ligne de base d'une demi-interligne.
  static let lineHeight: CGFloat = 22.75
  static let font = NSFont.systemFont(ofSize: 14)
  static let color = NSColor(srgbRed: 0xF5 / 255.0, green: 0xF5 / 255.0, blue: 0xF5 / 255.0, alpha: 1)
  static let paragraph: NSParagraphStyle = {
    let p = NSMutableParagraphStyle()
    p.minimumLineHeight = lineHeight
    p.maximumLineHeight = lineHeight
    return p
  }()
  static let attributes: [NSAttributedString.Key: Any] = [
    .font: font,
    .foregroundColor: color,
    .paragraphStyle: paragraph,
    .baselineOffset: (lineHeight - (font.ascender - font.descender + font.leading)) / 2,
  ]

  @Binding var text: String
  @Binding var height: CGFloat
  @Binding var focused: Bool
  var focusTrigger: Int
  var onReturn: () -> Bool
  var onTab: () -> Bool
  var onArrowUp: () -> Bool
  var onArrowDown: () -> Bool
  var onEscape: () -> Bool
  var onPasteImage: (NSImage) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> NSScrollView {
    let sv = NSScrollView()
    sv.drawsBackground = false
    sv.hasVerticalScroller = false
    sv.hasHorizontalScroller = false
    sv.autohidesScrollers = true
    sv.borderType = .noBorder

    let tv = Q3InputTextView()
    tv.isRichText = false
    tv.importsGraphics = false
    tv.drawsBackground = false
    tv.font = ComposerTextView.font
    tv.textColor = ComposerTextView.color
    tv.insertionPointColor = NSColor.white
    tv.defaultParagraphStyle = ComposerTextView.paragraph
    tv.typingAttributes = ComposerTextView.attributes
    tv.isAutomaticQuoteSubstitutionEnabled = false
    tv.isAutomaticDashSubstitutionEnabled = false
    tv.isAutomaticTextReplacementEnabled = false
    tv.textContainerInset = NSSize(width: 0, height: 0)
    tv.textContainer?.lineFragmentPadding = 0
    tv.textContainer?.widthTracksTextView = true
    tv.isHorizontallyResizable = false
    tv.isVerticallyResizable = true
    tv.autoresizingMask = [.width]
    tv.delegate = context.coordinator

    context.coordinator.bindCallbacks(tv)
    sv.documentView = tv
    context.coordinator.textView = tv

    DispatchQueue.main.async {
      tv.window?.makeFirstResponder(tv)
      context.coordinator.recalcHeight(tv)
    }
    return sv
  }

  func updateNSView(_ sv: NSScrollView, context: Context) {
    context.coordinator.parent = self
    guard let tv = sv.documentView as? Q3InputTextView else { return }
    context.coordinator.bindCallbacks(tv)
    if tv.string != text {
      tv.string = text
      if let ts = tv.textStorage, ts.length > 0 {
        ts.setAttributes(ComposerTextView.attributes, range: NSRange(location: 0, length: ts.length))
      }
      tv.typingAttributes = ComposerTextView.attributes
      context.coordinator.recalcHeight(tv)
    }
    if context.coordinator.lastFocusTrigger != focusTrigger {
      context.coordinator.lastFocusTrigger = focusTrigger
      DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
    }
  }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: ComposerTextView
    weak var textView: Q3InputTextView?
    var lastFocusTrigger = 0

    init(_ p: ComposerTextView) {
      self.parent = p
      self.lastFocusTrigger = p.focusTrigger
    }

    func bindCallbacks(_ tv: Q3InputTextView) {
      tv.onReturn = { [weak self] in self?.parent.onReturn() ?? false }
      tv.onTab = { [weak self] in self?.parent.onTab() ?? false }
      tv.onArrowUp = { [weak self] in self?.parent.onArrowUp() ?? false }
      tv.onArrowDown = { [weak self] in self?.parent.onArrowDown() ?? false }
      tv.onEscape = { [weak self] in self?.parent.onEscape() ?? false }
      tv.onPasteImage = { [weak self] img in self?.parent.onPasteImage(img) }
      tv.onFocusChange = { [weak self] f in
        DispatchQueue.main.async { self?.parent.focused = f }
      }
    }

    func textDidChange(_ notification: Notification) {
      guard let tv = notification.object as? NSTextView else { return }
      parent.text = tv.string
      recalcHeight(tv)
    }

    func recalcHeight(_ tv: NSTextView) {
      guard let lm = tv.layoutManager, let tc = tv.textContainer else { return }
      lm.ensureLayout(for: tc)
      // T3 : au moins 2 lignes (≈ 46 px), au plus max-h-52 (208 px − 8 px de marge interne).
      let used = lm.usedRect(for: tc).height + tv.textContainerInset.height * 2
      let target = min(200, max(ceil(ComposerTextView.lineHeight * 2), ceil(used)))
      if abs(parent.height - target) > 0.5 {
        DispatchQueue.main.async { self.parent.height = target }
      }
    }
  }
}

// ---------- Zone de saisie (Composer) façon T3 Code + Pièces jointes + / commandes ----------
struct Composer: View {
  @Environment(Store.self) var s
  var onFrameChange: (CGRect) -> Void = { _ in }
  @State private var text = ""
  @State private var editorHeight: CGFloat = 46
  @State private var chipHover = false
  @State private var sendHover = false
  @State private var isFocused = false
  @State private var focusTrigger = 0
  @State private var attachments: [Attachment] = []
  @State private var slashSel = 0
  @State private var isTargeted = false

  private var matchingSlash: [SlashCmd] {
    guard text.hasPrefix("/"), !text.contains("\n"), !text.contains(" ") else { return [] }
    let q = text.lowercased()
    return s.slashCommands.filter { $0.name.lowercased().hasPrefix(q) }
  }

  private var canSend: Bool {
    !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
  }

  var body: some View {
    let slashList = matchingSlash
    VStack(alignment: .leading, spacing: 6) {
      // On lit un autre fil pendant que Qwen travaille : on le dit, avec de quoi y revenir ou l'arrêter.
      if s.working && !s.liveShown {
        HStack(spacing: 8) {
          ProgressView().controlSize(.mini).scaleEffect(0.75)
          Text("Qwen travaille sur « \(s.liveTitle.isEmpty ? "un nouveau fil" : s.liveTitle) »")
            .font(.system(size: 13.5))
            .foregroundColor(T.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 8)
          Text("Voir")
            .font(.system(size: 13, weight: .medium)).foregroundColor(T.link)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .clickable(6)
            .onTapGesture { s.showLiveThread() }
          Text("Arrêter")
            .font(.system(size: 13, weight: .medium)).foregroundColor(T.error)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .clickable(6)
            .onTapGesture { s.stop() }
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: R.xl).fill(T.surfaceRaised))
        .overlay(RoundedRectangle(cornerRadius: R.xl).strokeBorder(T.composerOutline, lineWidth: 1))
        .transition(.opacity)
      }

      // T3 ComposerCommandMenu : menu en verre, lignes de 28 px (rayon 4, px 8), surbrillance --accent.
      if !slashList.isEmpty {
        Panel {
          ScrollView {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(Array(slashList.enumerated()), id: \.element.id) { i, cmd in
                HStack(spacing: 8) {
                  Text(cmd.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(T.text)
                  Text(cmd.description)
                    .font(.system(size: 14))
                    .foregroundColor(T.muted)
                    .lineLimit(1)
                  Spacer()
                }
                .padding(.horizontal, 8)
                .frame(minHeight: 28)
                .background(RoundedRectangle(cornerRadius: R.sm).fill(i == slashSel ? T.accentFill : .clear))
                .contentShape(Rectangle())
                .pointerStyle(.link)
                .onHover { if $0 { slashSel = i } }
                .onTapGesture { applySlash(cmd) }
              }
            }
            .padding(4)
          }
          .hideScrollbars()
          .frame(maxHeight: 220)
        }
        .transition(.opacity)
      }

      VStack(alignment: .leading, spacing: 0) {
        if !attachments.isEmpty {
          ScrollView(.horizontal) {
            HStack(spacing: 8) {
              ForEach(attachments) { a in
                ZStack(alignment: .topTrailing) {
                  if let img = a.preview {
                    Image(nsImage: img)
                      .resizable().aspectRatio(contentMode: .fill)
                      .frame(width: 56, height: 56)
                      .clipShape(RoundedRectangle(cornerRadius: R.lg))
                      .overlay(RoundedRectangle(cornerRadius: R.lg).strokeBorder(T.border, lineWidth: 1))
                  } else {
                    HStack(spacing: 6) {
                      Image(systemName: "doc.text").font(.system(size: 12.5)).foregroundColor(T.muted)
                      Text(a.name).font(.system(size: 14)).foregroundColor(T.text).lineLimit(1)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: R.lg).fill(T.message))
                  }
                  Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundColor(T.text)
                    .background(Circle().fill(T.canvas).padding(2))
                    .offset(x: 5, y: -5)
                    .pointerStyle(.link)
                    .onTapGesture { attachments.removeAll { $0.id == a.id } }
                }
              }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
          }
          .hideScrollbars()
        }

        ZStack(alignment: .topLeading) {
          // T3 : invite en --placeholder (muted-foreground), même police et même interligne que le texte.
          if text.isEmpty {
            Text("Ask anything. / commands")
              .font(.system(size: 14))
              .foregroundColor(T.muted)
              .frame(height: ComposerTextView.lineHeight)
              .allowsHitTesting(false)
          }
          ComposerTextView(
            text: $text,
            height: $editorHeight,
            focused: $isFocused,
            focusTrigger: focusTrigger,
            onReturn: {
              if !slashList.isEmpty {
                let idx = min(slashSel, slashList.count - 1)
                applySlash(slashList[idx])
                return true
              }
              submit()
              return true
            },
            onTab: {
              if !slashList.isEmpty {
                let idx = min(slashSel, slashList.count - 1)
                applySlash(slashList[idx])
                return true
              }
              return false
            },
            onArrowUp: {
              if !slashList.isEmpty { slashSel = max(0, slashSel - 1); return true }
              return false
            },
            onArrowDown: {
              if !slashList.isEmpty { slashSel = min(slashList.count - 1, slashSel + 1); return true }
              return false
            },
            onEscape: {
              if s.showPicker || s.paletteMode != nil || s.showProjectMenu { s.dismissOverlays(); return true }
              return false
            },
            onPasteImage: { img in attachImage(img) }
          )
          .frame(height: editorHeight)
        }
        // T3 : zone de texte à 16 px des bords (8 px en bas).
        .padding(.horizontal, 16).padding(.top, attachments.isEmpty ? 16 : 8).padding(.bottom, 8)
        .contentShape(Rectangle())
        .onTapGesture { focusTrigger += 1 }

        // T3 : barre du bas px-2 pb-2 ; pièce jointe à gauche, contrôles à droite (écart 2 px), puis Envoyer (écart 8 px).
        HStack(spacing: 8) {
          IconButton(name: "paperclip", help: "Joindre une image ou un fichier (ou coller ⌘V)") {
            pickFiles()
          }

          Spacer(minLength: 0)

          // Sélecteur de modèle (T3 : Button ghost « sm », 28 px, px 10, texte 14 medium, icône 16).
          HStack(spacing: 6) {
            QwenMark(size: 16)
            Text(chip).font(.system(size: 14, weight: .medium)).foregroundColor(T.text).lineLimit(1)
            if s.vision {
              Image(systemName: "eye.fill").font(.system(size: 11)).foregroundColor(T.link)
            }
            Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .semibold)).foregroundColor(T.muted)
          }
          .padding(.horizontal, 9)
          .frame(height: 28)
          .background(RoundedRectangle(cornerRadius: R.control).fill(s.showPicker || chipHover ? T.accentFill : .clear))
          .contentShape(Rectangle())
          .onHover { chipHover = $0 }
          .pointerStyle(.link)
          .help(s.configLabel)
          .onTapGesture {
            s.showProjectMenu = false
            s.paletteMode = nil
            withAnimation(.easeOut(duration: 0.14)) { s.showPicker.toggle() }
          }

          // Bouton Arrêter seulement sur le fil où Qwen travaille ; ailleurs le bandeau au-dessus s'en charge.
          let showStop = s.working && s.liveShown
          if showStop {
            // T3 : cercle de 32 px, --destructive à 90 % (100 % au survol), petit carré blanc arrondi.
            Button(action: { s.stop() }) {
              RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.white)
                .frame(width: 8, height: 8)
                .frame(width: 32, height: 32)
                .background(Circle().fill(T.error.opacity(sendHover ? 1 : 0.9)))
            }
            .buttonStyle(PressScaleStyle())
            .onHover { sendHover = $0 }
            .pointerStyle(.link)
            .help("Arrêter")
          } else {
            // T3 : cercle de 32 px --message-action (primary), flèche fine ; survol : un peu plus grand et plus sombre ;
            // désactivé : blanc à 12 % et flèche grise.
            Button(action: { submit() }) {
              SendArrow()
                .stroke(canSend ? Color.white : T.muted, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                .frame(width: 14, height: 14)
                .frame(width: 32, height: 32)
                .background(Circle().fill(canSend ? (sendHover ? T.accentHover : T.accent) : T.text.opacity(0.12)))
                .scaleEffect(canSend && sendHover ? 1.05 : 1)
                .animation(.easeOut(duration: 0.15), value: sendHover)
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!canSend)
            .onHover { sendHover = $0 }
            .pointerStyle(canSend ? .link : nil)
            .help("Envoyer (Entrée)")
          }
        }
        .padding(.horizontal, 8).padding(.bottom, 8)
      }
      // T3 ComposerSurface : verre (--surface-raised à 80 % + flou), rayon 16, contour blanc 5 %,
      // reflet de 1 px en haut (blanc 3 %), pas d'ombre en sombre.
      .background(
        RoundedRectangle(cornerRadius: R.xxl).fill(T.surfaceRaised.opacity(0.8))
          .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: R.xxl))
      )
      .overlay(
        RoundedRectangle(cornerRadius: R.xxl)
          .strokeBorder(
            LinearGradient(colors: [T.composerHighlight, .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.06)),
            lineWidth: 2
          )
          .allowsHitTesting(false)
      )
      .overlay(
        RoundedRectangle(cornerRadius: R.xxl)
          .strokeBorder(isTargeted ? T.accent.opacity(0.7) : T.composerOutline, lineWidth: 1)
          .allowsHitTesting(false)
      )
      .background(GeometryReader { g in
        Color.clear
          .onAppear { onFrameChange(g.frame(in: .named("root"))) }
          .onChange(of: g.frame(in: .named("root"))) { _, f in onFrameChange(f) }
      })
      .onDrop(of: [.fileURL, .image], isTargeted: $isTargeted) { providers in
        handleDrop(providers)
      }
    }
    .onChange(of: text) { _, _ in slashSel = 0 }
  }

  var chip: String { "\(s.isAbli ? "Qwen4 abli" : "Qwen4") \(thinkingLabel(s.thinking))" }

  func applySlash(_ cmd: SlashCmd) {
    if cmd.name == "/rename" {
      text = "/rename "
    } else if cmd.isLocal {
      // Si la commande est refusée (Qwen occupé sur un autre fil), elle reste dans la zone de saisie.
      text = s.send(cmd.name) ? "" : cmd.name
    } else {
      text = cmd.name + " "
    }
    focusTrigger += 1
  }

  func submit() {
    guard canSend else { return }
    // Si le message ne part pas (Qwen occupé sur un autre fil…), on garde le texte.
    guard s.send(text, attachments: attachments) else { return }
    text = ""
    editorHeight = 46
    attachments = []
  }

  func pickFiles() {
    let p = NSOpenPanel()
    p.canChooseFiles = true
    p.canChooseDirectories = false
    p.allowsMultipleSelection = true
    if p.runModal() == .OK {
      for u in p.urls { attachURL(u) }
    }
  }

  func attachImage(_ img: NSImage) {
    guard let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { return }
    let thumb = Store.thumbnail(from: png, maxPx: 160) ?? img
    attachments.append(Attachment(url: nil, name: "capture.png", mimeType: "image/png", isImage: true, data: png, preview: thumb))
  }

  func attachURL(_ u: URL) {
    let ext = u.pathExtension.lowercased()
    let imgExts = ["png", "jpg", "jpeg", "webp", "gif", "heic"]
    if imgExts.contains(ext), let raw = try? Data(contentsOf: u) {
      let mime = ext == "jpg" || ext == "jpeg" ? "image/jpeg" : (ext == "webp" ? "image/webp" : (ext == "gif" ? "image/gif" : "image/png"))
      var payload = raw
      if ext == "heic", let img = NSImage(data: raw), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
        payload = png
      }
      let thumb = Store.thumbnail(from: payload, maxPx: 160)
      attachments.append(Attachment(url: u, name: u.lastPathComponent, mimeType: ext == "heic" ? "image/png" : mime, isImage: true, data: payload, preview: thumb))
    } else {
      attachments.append(Attachment(url: u, name: u.lastPathComponent, mimeType: "application/octet-stream", isImage: false, data: nil, preview: nil))
    }
  }

  func handleDrop(_ providers: [NSItemProvider]) -> Bool {
    var handled = false
    for p in providers {
      if p.canLoadObject(ofClass: URL.self) {
        handled = true
        _ = p.loadObject(ofClass: URL.self) { url, _ in
          if let u = url {
            DispatchQueue.main.async { self.attachURL(u) }
          }
        }
      }
    }
    return handled
  }
}

// ---------- Barre de progression + Carte d'infos T3 ----------
struct Bar: View {
  let v: Double
  var mark: Double? = nil
  var color: Color = T.text.opacity(0.8)
  var body: some View {
    GeometryReader { g in
      ZStack(alignment: .leading) {
        Capsule().fill(Color.white.opacity(0.08))
        Capsule().fill(color).frame(width: max(4, g.size.width * min(1, max(0, v))))
        if let m = mark, m > 0 {
          Rectangle().fill(T.text.opacity(0.75)).frame(width: 1.5, height: 10).offset(x: g.size.width * min(1, m))
        }
      }
      .frame(height: 4).frame(maxHeight: .infinity)
    }
    .frame(height: 12)
  }
}

struct InfoCard: View {
  @Environment(Store.self) var s
  @Environment(QwenMonitor.self) var mon
  @State private var sys = SysStats()
  var fullWidth = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        Image(systemName: s.isAbli ? "shippingbox" : "laptopcomputer")
          .font(.system(size: 14)).foregroundColor(T.muted)
        Text(s.isAbli ? "qwen-sandbox (VM)" : localHostName)
          .font(.system(size: 14.5, weight: .medium)).foregroundColor(T.text.opacity(0.9)).lineLimit(1)
        Spacer()
        if !s.isAbli {
          IconButton(name: "folder", help: "Ouvrir dans le Finder", size: 13.5) {
            NSWorkspace.shared.open(URL(fileURLWithPath: s.cwd))
          }
        }
      }
      .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 6)

      HStack(spacing: 10) {
        QwenMark(size: 15)
        Text(qwenTitle).font(.system(size: 14)).foregroundColor(T.textSecondary).lineLimit(1)
        Spacer()
        if !phase.isEmpty {
          HStack(spacing: 5) {
            Circle().fill(phaseColor).frame(width: 6, height: 6)
            Text(phase).font(.system(size: 13, weight: .medium)).foregroundColor(phaseColor)
          }
        }
      }
      .padding(.horizontal, 16).padding(.bottom, 13)

      Rectangle().fill(T.border).frame(height: 1)

      VStack(spacing: 12) {
        row("Écriture", min(1, speed / 120), mark: mon.reqs.isEmpty ? nil : median / 120,
            speed > 0 ? String(format: "%.0f tok/s", speed) : "—",
            mon.serverUp ? speedColor(speed) : speedColor(speed).opacity(0.5))
        row("Brouillon", acc, mark: nil,
            mon.last == nil && !mon.decoding ? "—" : String(format: "%.0f%%", acc * 100),
            mon.serverUp ? Color(hex: 0xB880FF) : Color(hex: 0xB880FF).opacity(0.5))
        row("Context", Double(s.contextUsed) / Double(max(1, s.contextMax)), mark: nil,
            "\(k(s.contextUsed)) / \(k(s.contextMax))")
      }
      .padding(.horizontal, 16).padding(.vertical, 14)

      Rectangle().fill(T.border).frame(height: 1)

      VStack(spacing: 12) {
        row("CPU", sys.cpu, mark: nil, "\(Int(sys.cpu * 100))%")
        row("Memory", sys.memUsed / max(1, sys.memTotal), mark: nil,
            String(format: "%.1f GB / %.0f GB", sys.memUsed, sys.memTotal))
        row("Disk", sys.diskUsed / max(1, sys.diskTotal), mark: nil,
            String(format: "%.0f GB / %.0f GB", sys.diskUsed, sys.diskTotal))
      }
      .padding(.horizontal, 16).padding(.vertical, 14)
    }
    .frame(maxWidth: fullWidth ? .infinity : 318)
    .background(RoundedRectangle(cornerRadius: R.xl).fill(T.surface))
    .overlay(RoundedRectangle(cornerRadius: R.xl).strokeBorder(T.border, lineWidth: 1))
    .shadow(color: .black.opacity(fullWidth ? 0.15 : 0.32), radius: fullWidth ? 6 : 14, y: fullWidth ? 2 : 4)
  }

  var qwenTitle: String {
    mon.serverUp
      ? "\(mon.model.contains("abli") ? "Qwen4 abli" : "Qwen4") · \(mon.maxLen / 1024)K · exp \(mon.experts)"
      : (mon.last != nil ? "Qwen arrêté · dernier run" : "Qwen arrêté")
  }
  var speed: Double { mon.decoding && mon.live > 0 ? mon.live : (mon.last?.tps ?? 0) }
  var median: Double { let v = mon.reqs.filter { $0.out >= 32 }.map(\.tps).sorted(); return v.isEmpty ? 0 : v[v.count / 2] }
  var acc: Double { mon.decoding ? (mon.accept ?? 0) : (mon.last.map { min(1, max(0, 1 - 1 / max(1, $0.tpc))) } ?? 0) }
  var phase: String { s.starting ? "démarrage" : (!mon.serverUp ? "" : (mon.decoding ? "écrit" : (mon.prefilling ? "lit" : "prêt"))) }
  var phaseColor: Color { s.starting ? T.warning : (mon.decoding ? speedColor(mon.live) : (mon.prefilling ? T.link : T.success)) }
  func k(_ n: Int) -> String { n >= 1000 ? "\(n / 1000)k" : "\(n)" }

  func row(_ l: String, _ v: Double, mark: Double?, _ val: String, _ c: Color = T.text.opacity(0.8)) -> some View {
    HStack(spacing: 12) {
      Text(l).foregroundColor(T.muted).frame(width: 72, alignment: .leading)
      Bar(v: v, mark: mark, color: c)
      Text(val).foregroundColor(T.text.opacity(0.88)).monospacedDigit().lineLimit(1).fixedSize()
    }
    .font(.system(size: 13.5))
  }
}

// ---------- Dialogue renommer un fil ----------
struct RenameDialog: View {
  let thread: ThreadInfo
  var onCancel: () -> Void
  var onSave: (String) -> Void
  @State private var name = ""
  @FocusState private var focus: Bool

  var body: some View {
    Panel {
      VStack(alignment: .leading, spacing: 14) {
        Text("Renommer le fil").font(.system(size: 16, weight: .semibold)).foregroundColor(T.text)
        TextField("Nouveau titre", text: $name)
          .textFieldStyle(.plain)
          .font(.system(size: 15))
          .foregroundColor(T.text)
          .padding(.horizontal, 12).padding(.vertical, 9)
          .background(RoundedRectangle(cornerRadius: 9).fill(T.canvas))
          .overlay(RoundedRectangle(cornerRadius: 9).stroke(T.accent, lineWidth: 1))
          .focused($focus)
          .onSubmit { if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { onSave(name) } }
        HStack {
          Spacer()
          Text("Annuler").font(.system(size: 14)).foregroundColor(T.muted)
            .padding(.horizontal, 12).padding(.vertical, 6).clickable(7).onTapGesture(perform: onCancel)
          Text("Enregistrer").font(.system(size: 14, weight: .medium)).foregroundColor(.white)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(T.accent))
            .pointerStyle(.link)
            .onTapGesture { if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { onSave(name) } }
        }
      }
      .padding(18)
      .frame(width: 410)
    }
    .onAppear { name = thread.title; focus = true }
    .onKeyPress(.escape) { onCancel(); return .handled }
  }
}

// ---------- En-tête isolé ----------
struct ChatHeader: View {
  @Environment(Store.self) var s
  @Binding var showSidebar: Bool
  @Binding var showInfo: Bool
  @Binding var showBrowser: Bool

  @State private var projectHover = false
  @State private var titleHover = false

  // T3 ChatHeader + WorkspaceBreadcrumb : 52 px, marges de 20 px, fil d'Ariane en 14 px medium espacé de 12 px :
  // projet (pastille 14 px + nom, gris, blanc au survol) / titre (blanc ; un chevron apparaît au survol).
  var body: some View {
    HStack(spacing: 12) {
      // T3 : le bouton de repli est dans la sidebar ; ici seulement quand elle est fermée.
      if !showSidebar {
        Spacer().frame(width: 64)
        IconButton(name: "sidebar.left", help: "Barre latérale (⌘B)") {
          withAnimation(.easeOut(duration: 0.16)) { showSidebar.toggle() }
        }
      }
      HStack(spacing: 12) {
        HStack(spacing: 6) {
          ProjectBadge(path: s.isAbli ? "" : s.cwd, size: 14)
          Text(s.isAbli ? "Sandbox" : projectName(s.cwd)).lineLimit(1)
        }
        .foregroundColor(projectHover ? T.text : T.muted)
        .contentShape(Rectangle())
        .onHover { projectHover = $0 }
        .pointerStyle(.link)
        .onTapGesture { if !s.isAbli { s.openNewThreadModal() } }
        .help("Nouveau fil dans ce projet (⌘N)")
        .layoutPriority(0)

        Text("/").foregroundColor(T.muted)

        HStack(spacing: 4) {
          Text(s.current?.title ?? "New thread")
            .foregroundColor(T.text)
            .lineLimit(1)
            .truncationMode(.tail)
          if s.current != nil {
            Image(systemName: "chevron.down")
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundColor(T.muted)
              .frame(width: 14, height: 14)
              .opacity(titleHover ? 1 : 0)
          }
        }
        .contentShape(Rectangle())
        .onHover { titleHover = $0 }
        .pointerStyle(s.current != nil ? .link : nil)
        .help(s.current != nil ? "Cliquer pour renommer ce fil" : "")
        .onTapGesture { if let cur = s.current { s.renamingThread = cur } }
        .layoutPriority(1)
      }
      .font(.system(size: 14, weight: .medium))

      Spacer(minLength: 16)

      HStack(spacing: 4) {
        IconButton(name: "list.bullet.rectangle", help: "Infos Qwen & Mac (⌘I)", active: showInfo) {
          withAnimation(.easeOut(duration: 0.16)) { showInfo.toggle() }
        }
        IconButton(name: "globe", help: "Navigateur distant (⇧⌘B)", active: showBrowser) {
          // Pas d'animation : elle refaisait la mise en page du fil à chaque image (lag).
          showBrowser.toggle()
        }
      }
    }
    .padding(.horizontal, 20)
    .frame(height: 52)
    .background(T.canvas.onTapGesture(count: 2) { zoomWindow() })
  }
}

// ---------- Suivi du bas du fil (défilement SwiftUI standard) ----------
// Remplace l'ancien contrôleur AppKit qui déplaçait la vue de défilement « par-dessous » SwiftUI :
// avec les listes paresseuses, la position poussée au-delà du contenu réel laissait le fil tout noir
// pendant que Qwen écrivait. Ici tout passe par SwiftUI :
// - suit le bas tant que l'on y est (≤ 40 pt) ;
// - dès que l'utilisateur remonte, ne touche plus à la position ; « Scroll to end » pour revenir.
struct ChatScrollMetrics: Equatable {
  var offsetY: CGFloat
  var distBottom: CGFloat
}

// ---------- Zone de conversation ----------
struct ChatArea: View {
  @Environment(Store.self) var s
  let width: CGFloat
  let onComposerFrame: (CGRect) -> Void
  @State private var follow = true
  @State private var userScrolling = false
  @State private var showScrollToEnd = false
  private let bottomID = "chat-bottom"

  // T3 : colonne de 46rem (736 px) centrée ; marges latérales de 48 px (12 px sous 640 px).
  static let laneMax: CGFloat = 736

  var body: some View {
    let pad: CGFloat = width < 640 ? 12 : 48
    let isHome = (s.current == nil && !s.loadingThread && s.items.isEmpty)

    if let e = s.piError {
      VStack(spacing: 12) {
        Image(systemName: "exclamationmark.triangle").font(.system(size: 28)).foregroundColor(T.warning)
        Text("Pi s'est arrêté").font(.system(size: 18, weight: .semibold)).foregroundColor(T.text)
        Text(e).font(.system(size: 13, design: .monospaced)).foregroundColor(T.muted).lineLimit(12)
          .padding(12).background(RoundedRectangle(cornerRadius: 10).fill(T.codeBg))
        Text("Relancer Pi")
          .font(.system(size: 14.5, weight: .medium)).foregroundColor(.white)
          .padding(.horizontal, 16).padding(.vertical, 8)
          .background(RoundedRectangle(cornerRadius: 9).fill(T.accent))
          .pointerStyle(.link)
          .onTapGesture { s.startPi(cwd: s.cwd) }
      }
      .frame(maxWidth: 560).frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if isHome {
      VStack(spacing: 12) {
        Spacer()
        Text("What should we work on?")
          .font(.system(size: width < 680 ? 28 : 34, weight: .medium))
          .foregroundColor(T.text)
          .multilineTextAlignment(.center)
        HStack(spacing: 7) {
          if !s.isAbli { ProjectBadge(path: s.cwd, compact: true) }
          Text(s.isAbli ? "Sandbox · Qwen4 abliterated" : projectName(s.cwd))
            .font(.system(size: 15, weight: .medium)).foregroundColor(T.textSecondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 5.5)
        .clickable(8, fill: !s.isAbli)
        .onTapGesture { if !s.isAbli { s.openNewThreadModal() } }
        .help(s.isAbli ? "" : "Changer de projet (⌘N)")

        Composer(onFrameChange: onComposerFrame)
          .frame(maxWidth: ChatArea.laneMax)
          .padding(.top, 14)

        HStack(spacing: 6) {
          Spacer()
          Image(systemName: s.isAbli ? "lock.shield" : "lock.open").font(.system(size: 11.5))
          Text(s.isAbli ? "Agent enfermé dans la VM" : "Full access").font(.system(size: 12))
        }
        .foregroundColor(T.muted)
        .frame(maxWidth: ChatArea.laneMax - 16)
        Spacer(); Spacer()
      }
      .padding(.horizontal, pad)
      .frame(maxWidth: .infinity)
    } else {
      VStack(spacing: 0) {
        ScrollViewReader { proxy in
          ZStack(alignment: .bottom) {
            ScrollView {
              let lastId = s.items.last?.id
              // Pile simple : ~70 éléments au plus dans les plus gros fils ; une liste paresseuse estimait mal
              // les hauteurs pendant que le dernier tour grandissait (zones vides / noires).
              // Espacements de T3 : 16 px sous un message de Mohamed ; les tours gèrent les leurs.
              VStack(alignment: .leading, spacing: 0) {
                ForEach(s.items) { it in
                  switch it {
                  case .user(_, let txt, let imgs, _):
                    UserBubble(txt: txt, imgs: imgs, narrow: width < 640)
                      .padding(.bottom, 16)
                  case .turn(let t):
                    TurnView(t: t, isLast: it.id == lastId).equatable()
                  }
                }
                Color.clear.frame(height: 16).id(bottomID)
              }
              .frame(maxWidth: ChatArea.laneMax)
              .padding(.horizontal, pad)
              .padding(.top, 16)
              .frame(maxWidth: .infinity)
            }
            // Un défilement neuf à chaque changement de fil : aucune position héritée du fil précédent.
            .id(s.viewID)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .scrollIndicators(.never)
            .onScrollGeometryChange(for: ChatScrollMetrics.self) { g in
              let maxOffset = g.contentSize.height + g.contentInsets.top + g.contentInsets.bottom - g.containerSize.height
              let offset = g.contentOffset.y + g.contentInsets.top
              return ChatScrollMetrics(offsetY: offset, distBottom: max(0, maxOffset - offset))
            } action: { old, new in
              updateFollow(old, new)
            }
            .onScrollPhaseChange { _, phase in
              userScrolling = (phase == .tracking || phase == .interacting || phase == .decelerating)
            }
            .onAppear {
              follow = true
              showScrollToEnd = false
              stickToBottom(proxy)
            }
            .onChange(of: s.viewID) { _, _ in
              follow = true
              showScrollToEnd = false
              stickToBottom(proxy)
            }
            .onChange(of: s.working) { _, isWorking in
              if isWorking && s.liveShown { follow = true }
              stickToBottom(proxy)
            }
            .onChange(of: s.items.count) { _, _ in stickToBottom(proxy) }
            .onChange(of: s.streamTick) { _, _ in stickToBottom(proxy) }

            if showScrollToEnd && !s.items.isEmpty {
              Button(action: {
                follow = true
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(bottomID, anchor: .bottom) }
              }) {
                // T3 ScrollToEndButton : Button « glass » « xs » — pilule de 24 px, texte 12 px medium.
                HStack(spacing: 6) {
                  Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(T.muted)
                    .frame(width: 14, height: 14)
                  Text("Scroll to end")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(T.text)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                  Capsule().fill(T.canvas.opacity(0.8))
                    .background(.ultraThinMaterial, in: Capsule())
                )
                .overlay(Capsule().strokeBorder(T.border.opacity(0.6), lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
              }
              .buttonStyle(PressScaleStyle())
              .pointerStyle(.link)
              .padding(.bottom, 6)
              .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
          }
        }

        Composer(onFrameChange: onComposerFrame)
          .frame(maxWidth: ChatArea.laneMax)
          .padding(.horizontal, pad)
          .padding(.top, 4)
          .padding(.bottom, 12)
      }
    }
  }

  // Colle au bas si l'on suit l'écriture (jamais pendant un geste de défilement de l'utilisateur).
  private func stickToBottom(_ proxy: ScrollViewProxy) {
    guard follow, !userScrolling else { return }
    proxy.scrollTo(bottomID, anchor: .bottom)
  }

  private func updateFollow(_ old: ChatScrollMetrics, _ new: ChatScrollMetrics) {
    if new.distBottom <= 40 {
      if !follow { follow = true }
    } else if new.offsetY < old.offsetY - 1 {
      // Le contenu est remonté : c'est l'utilisateur (le suivi automatique ne fait que descendre).
      if follow { follow = false }
    }
    let show = !follow && new.distBottom > 40
    if show != showScrollToEnd {
      withAnimation(.easeOut(duration: 0.15)) { showScrollToEnd = show }
    }
  }
}

// Bulle du message de Mohamed (T3 TimelineUserMessageRow) : à droite, 80 % de large au plus, rayon 16,
// fond --message-surface, padding 12, texte 14 px leading-relaxed (découpé en morceaux s'il est très long).
// Images au-dessus (T3 : rayon 8, bordure border/80).
struct UserBubble: View {
  let txt: String
  let imgs: [NSImage]
  let narrow: Bool

  var body: some View {
    TrailingFraction(fraction: 0.8) {
      VStack(alignment: .trailing, spacing: 8) {
        if !imgs.isEmpty {
          HStack(spacing: 8) {
            ForEach(Array(imgs.enumerated()), id: \.offset) { _, img in
              Image(nsImage: img)
                .resizable().aspectRatio(contentMode: .fill)
                .frame(width: 96, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: R.lg))
                .overlay(RoundedRectangle(cornerRadius: R.lg).strokeBorder(T.border.opacity(0.8), lineWidth: 1))
            }
          }
        }
        if !txt.isEmpty {
          LongText(text: txt, size: 14, color: T.text, lineSpacing: 6)
            .textSelection(.enabled)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: R.xxl).fill(T.message))
        }
      }
    }
  }
}

// Place une seule vue contre le bord droit, avec au plus `fraction` de la largeur proposée
// (équivalent SwiftUI du « max-w-[80%] » de T3), sans GeometryReader.
struct TrailingFraction: Layout {
  var fraction: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let v = subviews.first else { return .zero }
    let full = proposal.width
    let inner = v.sizeThatFits(ProposedViewSize(width: full.map { $0 * fraction }, height: nil))
    return CGSize(width: full ?? inner.width, height: inner.height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let v = subviews.first else { return }
    let inner = v.sizeThatFits(ProposedViewSize(width: bounds.width * fraction, height: nil))
    v.place(
      at: CGPoint(x: bounds.maxX - inner.width, y: bounds.minY),
      proposal: ProposedViewSize(width: inner.width, height: inner.height)
    )
  }
}

// ---------- Couche overlays isolée (ouvrir un menu ne re-render JAMAIS le chat ni la sidebar) ----------
struct OverlaysLayer: View {
  @Environment(Store.self) var s
  let composerFrame: CGRect
  let rootSize: CGSize

  var body: some View {
    ZStack {
      if s.showProjectMenu {
        ZStack(alignment: .topLeading) {
          Color.black.opacity(0.001).onTapGesture { s.showProjectMenu = false }
          ProjectMenu(close: { s.showProjectMenu = false })
            .padding(.top, 92).padding(.leading, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .transition(.opacity)
      }

      if s.showPicker {
        let pickerW: CGFloat = 668
        let idealX = composerFrame == .zero ? (rootSize.width - pickerW) / 2 : (composerFrame.maxX - pickerW)
        let x = max(12, min(rootSize.width - pickerW - 12, idealX))
        ZStack(alignment: .topLeading) {
          Color.black.opacity(0.001).onTapGesture { s.showPicker = false }
          ModelPicker(close: { s.showPicker = false })
            .fixedSize()
            .alignmentGuide(.leading) { _ in -x }
            .alignmentGuide(.top) { d in
              let idealY = composerFrame == .zero ? max(60, rootSize.height - d.height - 140) : (composerFrame.minY - d.height - 10)
              return -max(12, min(rootSize.height - d.height - 12, idealY))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .transition(.opacity)
      }

      if s.paletteMode != nil {
        ZStack(alignment: .top) {
          Color.black.opacity(0.45).onTapGesture { s.paletteMode = nil }
          CommandPalette().padding(.top, 90)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transition(.opacity)
      }

      if let t = s.renamingThread {
        ZStack {
          Color.black.opacity(0.45).onTapGesture { s.renamingThread = nil }
          RenameDialog(thread: t, onCancel: { s.renamingThread = nil }, onSave: { newName in
            s.renamingThread = nil
            s.rename(t, to: newName)
          })
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
      }

      if let msg = s.toast {
        VStack {
          Spacer()
          Text(msg)
            .font(.system(size: 13.5, weight: .medium))
            .foregroundColor(T.text)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Capsule().fill(T.surfaceRaised))
            .overlay(Capsule().stroke(T.borderStrong, lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
            .padding(.bottom, 22)
        }
        .allowsHitTesting(false)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
      }
    }
  }
}

// ---------- Vue principale ----------
struct MainView: View {
  @AppStorage("showInfo") private var showInfo = true
  @State private var showBrowser = false
  @AppStorage("showSidebar") private var showSidebar = true
  @State private var composerFrame: CGRect = .zero
  @State private var rootSize: CGSize = CGSize(width: 1200, height: 800)

  var body: some View {
    GeometryReader { rootGeo in
      // T3 : sidebar de 16rem (256 px) avec un trait --sidebar-border (blanc 8 %) à droite.
      let sideW: CGFloat = showSidebar ? 257 : 0
      let mainW = max(480, rootGeo.size.width - sideW)
      let browserW = showBrowser ? max(380, mainW * 0.45) : 0
      let chatW = mainW - browserW
      let infoColW: CGFloat = 342
      let wide = chatW >= ChatArea.laneMax + 96 + 2 * infoColW

      HStack(spacing: 0) {
        if showSidebar {
          Sidebar().frame(width: 256)
          Rectangle().fill(T.border).frame(width: 1)
        }
        VStack(spacing: 0) {
          ChatHeader(showSidebar: $showSidebar, showInfo: $showInfo, showBrowser: $showBrowser)
          HStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
              // Quand le navigateur est ouvert, la carte d'infos passe AU-DESSUS du navigateur, jamais par-dessus le fil.
              let floatInfoOnChat = showInfo && !showBrowser
              let effectiveChatW = (floatInfoOnChat && !wide) ? max(400, chatW - infoColW) : chatW
              ChatArea(
                width: effectiveChatW,
                onComposerFrame: updateComposerFrame
              )
              .frame(width: effectiveChatW)
              .frame(maxWidth: .infinity, alignment: .leading)

              if floatInfoOnChat {
                InfoCard()
                  .padding(.top, 8).padding(.trailing, 14)
                  .transition(.opacity.combined(with: .move(edge: .trailing)))
              }
            }
            .frame(width: chatW)

            if showBrowser {
              Rectangle().fill(T.border).frame(width: 1)
              VStack(spacing: 0) {
                if showInfo {
                  InfoCard(fullWidth: true)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                  Rectangle().fill(T.border).frame(height: 1)
                }
                BrowserPanel()
              }
              .frame(width: browserW)
            }
          }
        }
        .background(T.canvas)
      }
      .onAppear { rootSize = rootGeo.size }
      .onChange(of: rootGeo.size) { _, sz in rootSize = sz }
    }
    .background(T.canvas)
    .ignoresSafeArea()
    .coordinateSpace(name: "root")
    .overlay {
      OverlaysLayer(composerFrame: composerFrame, rootSize: rootSize)
    }
    .preferredColorScheme(.dark)
    .onReceive(NotificationCenter.default.publisher(for: .toggleSidebar)) { _ in
      withAnimation(.easeOut(duration: 0.16)) { showSidebar.toggle() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .toggleInfo)) { _ in
      withAnimation(.easeOut(duration: 0.16)) { showInfo.toggle() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .toggleBrowser)) { _ in
      showBrowser.toggle()
    }
  }

  func updateComposerFrame(_ f: CGRect) {
    guard abs(f.minX - composerFrame.minX) > 1 || abs(f.minY - composerFrame.minY) > 1
            || abs(f.width - composerFrame.width) > 1 || abs(f.height - composerFrame.height) > 1 else { return }
    DispatchQueue.main.async { composerFrame = f }
  }
}
