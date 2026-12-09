import SwiftUI
import AppKit
import UniformTypeIdentifiers

// ---------- helpers ----------
func ago(_ d: Date) -> String {
  let s = Date().timeIntervalSince(d)
  if s < 60 { return "now" }
  if s < 3600 { return "\(Int(s / 60))m" }
  if s < 86400 { return "\(Int(s / 3600))h" }
  return "\(Int(s / 86400))d"
}

func projectName(_ cwd: String) -> String {
  cwd.isEmpty || cwd == NSHomeDirectory() || cwd == NSHomeDirectory() + "/Documents"
    ? "No project" : (cwd as NSString).lastPathComponent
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

// Pastilles de projet façon T3 (initiales colorées).
func initials(_ name: String) -> String {
  let w = name.split(whereSeparator: { " -_.".contains($0) }).filter { !$0.isEmpty }
  if w.count >= 2 { return (String(w.first!.prefix(1)) + String(w.last!.prefix(1))).uppercased() }
  guard let f = name.first, let l = name.last else { return "?" }
  return (String(f) + String(l)).uppercased()
}

let badgeColors: [UInt32] = [0xFF9F43, 0x4ADE80, 0xC084FC, 0xF87171, 0xE879F9, 0xA78BFA, 0x60A5FA, 0x2DD4BF, 0xFBBF24]
func badgeColor(_ s: String) -> Color {
  var h: UInt32 = 5381
  for c in s.unicodeScalars { h = (h &* 33) &+ c.value }
  return Color(hex: badgeColors[Int(h % UInt32(badgeColors.count))])
}

struct ProjectBadge: View {
  let path: String
  var compact = false
  var body: some View {
    let n = projectName(path)
    let w: CGFloat = compact ? 20 : 24
    let h: CGFloat = compact ? 19 : 22
    if n == "No project" {
      Image(systemName: "square.dashed")
        .font(.system(size: compact ? 13 : 14.5))
        .foregroundColor(T.sideMuted)
        .frame(width: w, height: h)
    } else {
      let c = badgeColor(n)
      Text(initials(n))
        .font(.system(size: compact ? 9.5 : 10.5, weight: .bold, design: .monospaced))
        .foregroundColor(c)
        .frame(width: w, height: h)
        .background(RoundedRectangle(cornerRadius: compact ? 5 : 6).fill(c.opacity(0.16)))
        .overlay(RoundedRectangle(cornerRadius: compact ? 5 : 6).stroke(c.opacity(0.24), lineWidth: 0.5))
    }
  }
}

struct IconButton: View {
  let name: String
  var help = ""
  var active = false
  var size: CGFloat = 14.5
  var action: () -> Void = {}
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Image(systemName: name)
        .font(.system(size: size, weight: .medium))
        .foregroundColor(active ? T.text : (hover ? T.text : T.sideMuted))
        .frame(width: 29, height: 29)
        .background(RoundedRectangle(cornerRadius: 7).fill(active ? T.rowActive : (hover ? T.rowHover : .clear)))
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
    .pointerStyle(.link)
    .help(help)
  }
}

// Panneau flottant façon T3 Code.
struct Panel<C: View>: View {
  let content: C
  init(@ViewBuilder _ c: () -> C) { content = c() }
  var body: some View {
    content
      .background(RoundedRectangle(cornerRadius: 14).fill(T.surfaceOverlay))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(T.borderStrong, lineWidth: 1))
      .clipShape(RoundedRectangle(cornerRadius: 14))
      .shadow(color: .black.opacity(0.65), radius: 24, y: 10)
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
      // En-tête aligné avec les feux tricolores macOS
      HStack(spacing: 8) {
        Spacer().frame(width: 70)
        Q3Mark(size: 18)
        Text("Q3 Code").font(.system(size: 15.5, weight: .semibold)).foregroundColor(T.text)
        Spacer()
      }
      .frame(height: 48)
      .contentShape(Rectangle())
      .onTapGesture(count: 2) { zoomWindow() }

      // Barre de recherche + boutons Projets / Nouveau fil (modal Projets T3)
      HStack(spacing: 6) {
        HStack(spacing: 7) {
          Image(systemName: "magnifyingglass").font(.system(size: 13.5)).foregroundColor(T.muted)
          TextField("Search", text: $store.search)
            .textFieldStyle(.plain)
            .font(.system(size: 14.5))
            .foregroundColor(T.text)
            .focused($searchFocus)
          if !s.search.isEmpty {
            Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundColor(T.muted)
              .pointerStyle(.link).onTapGesture { s.search = "" }
          }
        }
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(searchFocus ? T.surface : .clear))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(searchFocus ? T.borderStrong : .clear, lineWidth: 1))

        if !s.isAbli {
          IconButton(name: "folder", help: "Projets", active: s.showProjectMenu || s.projectFilter != nil) {
            s.showPicker = false
            s.paletteMode = nil
            withAnimation(.easeOut(duration: 0.14)) { s.showProjectMenu.toggle() }
          }
        }
        IconButton(name: "square.and.pencil", help: "Nouveau fil (⌘N)") {
          s.openNewThreadModal()
        }
      }
      .padding(.horizontal, 10).padding(.bottom, 8)

      // Filtre projet actif
      if let f = s.projectFilter, !s.isAbli {
        HStack(spacing: 8) {
          ProjectBadge(path: f, compact: true)
          Text(f.isEmpty ? "No project" : projectName(f)).font(.system(size: 13.5, weight: .medium)).foregroundColor(T.text).lineLimit(1)
          Spacer()
          Image(systemName: "xmark").font(.system(size: 10.5, weight: .bold)).foregroundColor(T.muted)
            .frame(width: 20, height: 20).clickable(5).onTapGesture { s.projectFilter = nil }
        }
        .padding(.horizontal, 10).padding(.vertical, 5.5)
        .background(RoundedRectangle(cornerRadius: 8).fill(T.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(T.border, lineWidth: 1))
        .padding(.horizontal, 10).padding(.bottom, 8)
      }

      if s.isAbli {
        HStack(spacing: 6) {
          Image(systemName: "shippingbox").font(.system(size: 12.5))
          Text("Sandbox VM · fils de l'agent").font(.system(size: 13, weight: .medium))
        }
        .foregroundColor(T.warning)
        .padding(.horizontal, 14).padding(.bottom, 8)
      }

      // Liste des fils (Working → Actifs → Settled dépliable dessous)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 2) {
          if !working.isEmpty {
            sectionHeader("Working", count: working.count)
            ForEach(working) { row($0, settled: false, working: true) }
          }

          if active.isEmpty && working.isEmpty && settled.isEmpty {
            VStack(spacing: 6) {
              Text(s.search.isEmpty ? "Aucun fil pour l'instant" : "Aucun résultat")
                .font(.system(size: 14)).foregroundColor(T.muted)
            }
            .frame(maxWidth: .infinity).padding(.top, 40)
          } else {
            ForEach(active) { row($0, settled: false, working: false) }
          }

          if !settled.isEmpty {
            Rectangle().fill(T.border).frame(height: 1).padding(.horizontal, 6).padding(.top, 10).padding(.bottom, 4)
            HStack(spacing: 6) {
              Text("Settled").foregroundColor(T.sideMuted)
              Spacer()
              Text("\(settled.count)").monospacedDigit().foregroundColor(T.muted)
              Image(systemName: s.showSettled ? "chevron.down" : "chevron.right")
                .font(.system(size: 10.5, weight: .semibold)).foregroundColor(T.muted)
            }
            .font(.system(size: 13.5, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .clickable(8)
            .onTapGesture { withAnimation(.easeOut(duration: 0.14)) { s.showSettled.toggle() } }

            if s.showSettled {
              ForEach(settled) { row($0, settled: true, working: false).opacity(0.74) }
            }
          }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 16)
      }
      .hideScrollbars()
    }
    .background(T.sidebar)
    .onChange(of: s.focusSearchTick) { _, _ in searchFocus = true }
  }

  func sectionHeader(_ title: String, count: Int) -> some View {
    HStack {
      Text(title).foregroundColor(T.sideMuted)
      Spacer()
      Text("\(count)").monospacedDigit().foregroundColor(T.muted)
    }
    .font(.system(size: 12.5, weight: .medium))
    .padding(.horizontal, 10).padding(.vertical, 6)
  }

  func row(_ t: ThreadInfo, settled: Bool, working: Bool) -> some View {
    ThreadRow(
      t: t,
      selected: s.current?.path == t.path,
      isWorking: working,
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

// Ligne isolée sans @Environment(Store) → 0 re-render inutile !
struct ThreadRow: View {
  let t: ThreadInfo
  let selected: Bool
  let isWorking: Bool
  let isSettled: Bool
  let isAbli: Bool
  let onToggleSettle: () -> Void
  @State private var hover = false

  var body: some View {
    VStack(alignment: .leading, spacing: 3.5) {
      HStack(spacing: 6) {
        ProjectBadge(path: t.cwd, compact: true)
        Text(projectName(t.cwd)).font(.system(size: 12.5)).foregroundColor(T.sideMuted).lineLimit(1)
        Spacer(minLength: 4)
        if isWorking {
          ProgressView().controlSize(.mini).scaleEffect(0.75)
          Text("Working").font(.system(size: 12.5, weight: .medium)).foregroundColor(T.link)
        } else if hover {
          Text(isSettled ? "Unsettle" : "Settle")
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(T.text)
            .padding(.horizontal, 7.5).padding(.vertical, 2)
            .background(Capsule().fill(T.rowSelected))
            .overlay(Capsule().stroke(T.borderStrong, lineWidth: 0.5))
            .pointerStyle(.link)
            .onTapGesture(perform: onToggleSettle)
        } else {
          Text(ago(t.date)).font(.system(size: 12.5)).foregroundColor(T.muted).monospacedDigit()
        }
      }

      Text(t.title)
        .font(.system(size: 14.5, weight: selected ? .medium : .regular))
        .foregroundColor(selected ? T.text : T.text.opacity(0.92))
        .lineLimit(1)

      HStack(spacing: 5) {
        Image(systemName: isAbli ? "shippingbox" : "laptopcomputer")
          .font(.system(size: 11.5)).foregroundColor(T.muted)
        Text(isAbli ? "qwen-sandbox" : localHostName)
          .font(.system(size: 12.5)).foregroundColor(T.muted).lineLimit(1)
        Spacer()
        QwenMark(size: 12.5).opacity(selected || hover ? 0.95 : 0.45)
      }
    }
    .padding(.horizontal, 10).padding(.vertical, 9)
    .background(RoundedRectangle(cornerRadius: 10).fill(selected ? T.rowActive : (hover ? T.rowHover : .clear)))
    .contentShape(Rectangle())
    .onHover { hover = $0 }
    .pointerStyle(.link)
  }
}

// ---------- Réflexion visible en clair ----------
struct ThoughtBlock: View, Equatable {
  let st: Step
  @State private var full = false

  static func == (lhs: ThoughtBlock, rhs: ThoughtBlock) -> Bool {
    lhs.st == rhs.st
  }

  private var displayText: String {
    if st.running {
      // Seulement la fin : le bloc est de hauteur fixe et collé en bas, le début coupé est caché (pas de saut de mise en page)
      let s = st.detail
      if s.count > 2400 { return String(s.suffix(2400)) }
      return s
    }
    let raw = st.detail.trimmingCharacters(in: .whitespacesAndNewlines)
    return raw.replacingOccurrences(of: "\n\n\n", with: "\n\n")
  }

  private var isLong: Bool {
    !st.running && (st.detail.count > 360 || st.detail.filter({ $0 == "\n" }).count > 6)
  }

  var body: some View {
    let txt = displayText
    HStack(alignment: .top, spacing: 11) {
      Image(systemName: "brain")
        .font(.system(size: 13.5))
        .foregroundColor(st.running ? T.link : T.muted)
        .frame(width: 19).padding(.top, 3)

      VStack(alignment: .leading, spacing: 5) {
        if txt.isEmpty {
          Text("Thinking…").font(.system(size: 14.5)).foregroundColor(T.muted)
        } else {
          if st.running {
            // Pendant la réflexion : fenêtre fixe de ~7 lignes, ancrée en bas, fondu en haut.
            // Le texte s'ajoute en bas et remonte ; la coupe du début reste hors champ, donc rien ne « twitch ».
            Text(txt)
              .font(.system(size: 14.5))
              .foregroundColor(Color(hex: 0x9C9CA3))
              .lineSpacing(4)
              .fixedSize(horizontal: false, vertical: true)
              .frame(maxWidth: .infinity, minHeight: 0, maxHeight: 150, alignment: .bottomLeading)
              .clipped()
              .mask(LinearGradient(colors: [.clear, .black, .black], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35)))
              .transaction { $0.animation = nil }
          } else {
            Text(txt)
              .font(.system(size: 14.5))
              .foregroundColor(Color(hex: 0x9C9CA3))
              .lineSpacing(4)
              .textSelection(.enabled)
              .lineLimit(full ? nil : 6)
              .fixedSize(horizontal: false, vertical: true)
          }

          if isLong {
            HStack(spacing: 4) {
              Text(full ? "Réduire" : "Afficher tout")
              Image(systemName: full ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(T.link)
            .padding(.top, 1)
            .pointerStyle(.link)
            .onTapGesture { withAnimation(.easeOut(duration: 0.14)) { full.toggle() } }
          }
        }
      }
    }
    .padding(.horizontal, 6).padding(.vertical, 4)
  }
}

// ---------- Étape outil compacte dépliable ----------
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

  var body: some View {
    if st.kind == "thought" {
      ThoughtBlock(st: st).equatable()
    } else if st.kind == "note" {
      MarkdownView(text: st.title, fontSize: 14.5, textColor: Color(hex: 0xA8A8B0)).equatable()
        .padding(.horizontal, 8).padding(.vertical, 4)
    } else {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
          Image(systemName: icon)
            .font(.system(size: 13.5))
            .foregroundColor(st.isError ? T.error : (st.kind == "server" ? T.accent : (st.running ? T.link : T.muted)))
            .frame(width: 19)

          HStack(spacing: 6) {
            if !st.verb.isEmpty {
              Text(st.running && st.kind == "bash" ? "Running" : st.verb)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundColor(st.isError ? T.error : T.muted)
            }
            Text(st.title)
              .font(.system(size: 14.5, design: (st.kind == "bash" || st.kind == "edit" || st.kind == "read") ? .monospaced : .default))
              .foregroundColor(st.isError ? T.error : (st.running || hover ? T.text : T.textSecondary))
              .lineLimit(1)
              .truncationMode(.middle)
          }

          if st.running { ProgressView().controlSize(.mini).scaleEffect(0.75) }
          Spacer(minLength: 8)

          if expandable {
            Text(st.time, style: .time)
              .font(.system(size: 12.5)).foregroundColor(T.muted).monospacedDigit()
              .opacity(open || hover ? 1 : 0)
            Image(systemName: open ? "chevron.down" : "chevron.right")
              .font(.system(size: 10.5, weight: .semibold)).foregroundColor(T.muted)
          }
        }
        .padding(.vertical, 5.5).padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(expandable && hover ? T.rowHover : .clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .pointerStyle(expandable ? .link : nil)
        .onTapGesture { if expandable { withAnimation(.easeOut(duration: 0.14)) { open.toggle() } } }

        if open {
          VStack(alignment: .trailing, spacing: 4) {
            HStack {
              Text(st.isError ? "Erreur" : "Sortie").font(.system(size: 12, weight: .medium)).foregroundColor(st.isError ? T.error : T.muted)
              Spacer()
              HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11.5))
                Text(copied ? "Copié" : "Copier").font(.system(size: 12))
              }
              .foregroundColor(copied ? T.success : T.muted)
              .padding(.horizontal, 6).padding(.vertical, 2)
              .clickable(5)
              .onTapGesture {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(st.detail, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
              }
            }
            .padding(.horizontal, 10).padding(.top, 7)

            ScrollView {
              Text(st.detail)
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(st.isError ? T.error.opacity(0.9) : T.textSecondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.bottom, 9)
            }
            .scrollIndicators(.never)
            .frame(maxHeight: 240)
          }
          .background(RoundedRectangle(cornerRadius: 8).fill(T.codeBg))
          .overlay(RoundedRectangle(cornerRadius: 8).stroke(st.isError ? T.error.opacity(0.35) : T.border, lineWidth: 1))
          .padding(.leading, 29)
        }
      }
    }
  }
}

// Sous-vue légère montée UNIQUEMENT pendant qu'un tour travaille.
struct LiveTurnHeader: View {
  @Environment(QwenMonitor.self) var mon
  let start: Date
  let open: Bool

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { ctx in
      let s = max(0, Int(ctx.date.timeIntervalSince(start)))
      HStack(spacing: 7) {
        ProgressView().controlSize(.mini).scaleEffect(0.75)
        Text("Working for \(fmtSecs(s))").font(.system(size: 14.5)).foregroundColor(T.muted).monospacedDigit()
        if mon.decoding && mon.live > 0 {
          Text(String(format: "· ⚡ %.0f tok/s", mon.live))
            .font(.system(size: 13.5, weight: .medium).monospacedDigit())
            .foregroundColor(speedColor(mon.live))
        }
        if mon.prefilling {
          Text("· lecture du contexte…").font(.system(size: 13.5)).foregroundColor(T.link)
        }
        Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundColor(T.muted)
      }
    }
  }
}

func fmtSecs(_ s: Int) -> String { s < 60 ? "\(s)s" : "\(s / 60)m \(s % 60)s" }

struct TurnView: View, Equatable {
  let t: Turn
  var isLast = false
  @State private var collapsed: Bool? = nil
  @State private var copied = false

  static func == (lhs: TurnView, rhs: TurnView) -> Bool {
    lhs.t == rhs.t && lhs.isLast == rhs.isLast
  }

  var open: Bool { collapsed.map { !$0 } ?? (t.working || t.answer.isEmpty) }
  var secs: Int { max(0, Int((t.end ?? Date()).timeIntervalSince(t.start))) }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if t.working || !t.steps.isEmpty {
        HStack(spacing: 7) {
          if t.working {
            LiveTurnHeader(start: t.start, open: open)
          } else {
            Text("Worked for \(fmtSecs(secs))").font(.system(size: 14.5)).foregroundColor(T.muted).monospacedDigit()
            Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundColor(T.muted)
          }
        }
        .padding(.vertical, 4).padding(.horizontal, 6)
        .clickable(6)
        .onTapGesture { withAnimation(.easeOut(duration: 0.14)) { collapsed = open } }

        Rectangle().fill(T.border).frame(height: 1)

        if open {
          HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1).fill(T.borderStrong.opacity(0.75)).frame(width: 2)
              .padding(.leading, 12).padding(.vertical, 2)
            LazyVStack(alignment: .leading, spacing: 4) {
              ForEach(t.steps) { StepRow(st: $0).equatable() }
            }
          }
          .padding(.bottom, 4)
        }
        if t.working && t.steps.isEmpty {
          HStack(spacing: 11) {
            Image(systemName: "brain").font(.system(size: 13.5)).foregroundColor(T.link).frame(width: 19)
            Text("Thinking…").font(.system(size: 14.5)).foregroundColor(T.muted)
          }
          .padding(.leading, 6).padding(.vertical, 4)
        }
      }

      if !t.answer.isEmpty {
        MarkdownView(text: t.answer, fontSize: 15.5, textColor: MDCache.bodyTextColor, streaming: t.working)
          .equatable()
          .padding(.horizontal, 6)
          .padding(.top, t.steps.isEmpty ? 0 : 8)

        if !t.working {
          HStack(spacing: 10) {
            HStack(spacing: 4) {
              Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 12.5))
                .foregroundColor(copied ? T.success : T.muted)
              if copied {
                Text("Copié").font(.system(size: 12.5, weight: .medium)).foregroundColor(T.success)
              }
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .clickable(6)
            .help("Copier la réponse")
            .onTapGesture {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(t.answer, forType: .string)
              copied = true
              DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }

            Text(t.end ?? Date(), style: .time)
              .font(.system(size: 12.5)).foregroundColor(T.muted).monospacedDigit()
          }
          .padding(.horizontal, 2)
        }
      }
    }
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
          // Contexte : 32K / 64K / 128K
          HStack(spacing: 2) {
            ForEach([(32768, "32K"), (65536, "64K"), (131072, "128K")], id: \.0) { c, l in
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
    tv.font = NSFont.systemFont(ofSize: 15.5)
    tv.textColor = NSColor(red: 0.96, green: 0.96, blue: 0.96, alpha: 1)
    tv.insertionPointColor = NSColor.white
    tv.isAutomaticQuoteSubstitutionEnabled = false
    tv.isAutomaticDashSubstitutionEnabled = false
    tv.isAutomaticTextReplacementEnabled = false
    tv.textContainerInset = NSSize(width: 0, height: 4)
    tv.textContainer?.lineFragmentPadding = 2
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
      let used = lm.usedRect(for: tc).height + tv.textContainerInset.height * 2
      let target = min(200, max(36, ceil(used)))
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
  @State private var editorHeight: CGFloat = 36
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
        .background(RoundedRectangle(cornerRadius: 12).fill(T.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(T.border, lineWidth: 1))
        .transition(.opacity)
      }

      if !slashList.isEmpty {
        Panel {
          ScrollView {
            VStack(alignment: .leading, spacing: 2) {
              ForEach(Array(slashList.enumerated()), id: \.element.id) { i, cmd in
                HStack(spacing: 10) {
                  Text(cmd.name)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundColor(T.text)
                  Text(cmd.description)
                    .font(.system(size: 13.5))
                    .foregroundColor(T.muted)
                    .lineLimit(1)
                  Spacer()
                }
                .padding(.horizontal, 10).padding(.vertical, 7.5)
                .background(RoundedRectangle(cornerRadius: 7).fill(i == slashSel ? T.rowSelected : .clear))
                .contentShape(Rectangle())
                .pointerStyle(.link)
                .onHover { if $0 { slashSel = i } }
                .onTapGesture { applySlash(cmd) }
              }
            }
            .padding(6)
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
                      .clipShape(RoundedRectangle(cornerRadius: 9))
                      .overlay(RoundedRectangle(cornerRadius: 9).stroke(T.borderStrong, lineWidth: 1))
                  } else {
                    HStack(spacing: 6) {
                      Image(systemName: "doc.text").font(.system(size: 13)).foregroundColor(T.sideMuted)
                      Text(a.name).font(.system(size: 13)).foregroundColor(T.text).lineLimit(1)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 9).fill(T.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(T.borderStrong, lineWidth: 1))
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
          if text.isEmpty {
            Text("Ask anything. / commands")
              .font(.system(size: 15.5))
              .foregroundColor(T.muted)
              .padding(.leading, 3).padding(.top, 4)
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
        .padding(.horizontal, 16).padding(.top, attachments.isEmpty ? 13 : 8).padding(.bottom, 6)
        .contentShape(Rectangle())
        .onTapGesture { focusTrigger += 1 }

        HStack(spacing: 8) {
          IconButton(name: "paperclip", help: "Joindre une image ou un fichier (ou coller ⌘V)", size: 15.5) {
            pickFiles()
          }

          Spacer()

          HStack(spacing: 6) {
            QwenMark(size: 15.5)
            Text(chip).font(.system(size: 14.5, weight: .medium)).foregroundColor(T.text)
            if s.vision {
              Image(systemName: "eye.fill").font(.system(size: 11.5)).foregroundColor(T.link)
            }
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundColor(T.muted)
          }
          .padding(.horizontal, 10).padding(.vertical, 6)
          .background(RoundedRectangle(cornerRadius: 9).fill(s.showPicker ? T.rowSelected : .clear))
          .clickable(9, fill: !s.showPicker)
          .help(s.configLabel)
          .onTapGesture {
            s.showProjectMenu = false
            s.paletteMode = nil
            withAnimation(.easeOut(duration: 0.14)) { s.showPicker.toggle() }
          }

          // Bouton Arrêter seulement sur le fil où Qwen travaille ; ailleurs le bandeau au-dessus s'en charge.
          let showStop = s.working && s.liveShown
          Button(action: { showStop ? s.stop() : submit() }) {
            Image(systemName: showStop ? "stop.fill" : "arrow.up")
              .font(.system(size: showStop ? 12 : 14, weight: .bold))
              .foregroundColor(showStop ? .white : (canSend ? Color.black : T.muted))
              .frame(width: 33, height: 33)
              .background(Circle().fill(showStop ? T.error : (canSend ? T.text : T.input)))
          }
          .buttonStyle(.plain)
          .disabled(!showStop && !canSend)
          .pointerStyle(showStop || canSend ? .link : nil)
          .help(showStop ? "Arrêter" : "Envoyer (Entrée)")
        }
        .padding(.horizontal, 12).padding(.bottom, 10).padding(.top, 4)
      }
      .background(RoundedRectangle(cornerRadius: 20).fill(T.surface))
      .overlay(
        RoundedRectangle(cornerRadius: 20)
          .stroke(isTargeted ? T.accent : (isFocused ? T.borderStrong : T.border), lineWidth: isTargeted ? 1.5 : 1)
      )
      .shadow(color: .black.opacity(0.32), radius: 12, y: 4)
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
      text = ""
      s.send(cmd.name)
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
    editorHeight = 36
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
        Capsule().fill(Color(hex: 0x242428))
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
    .background(RoundedRectangle(cornerRadius: 16).fill(T.surface))
    .overlay(RoundedRectangle(cornerRadius: 16).stroke(T.border, lineWidth: 1))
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

  var body: some View {
    HStack(spacing: 8) {
      if !showSidebar { Spacer().frame(width: 70) }
      IconButton(name: "sidebar.left", help: "Barre latérale (⌘B)", active: !showSidebar) {
        withAnimation(.easeOut(duration: 0.16)) { showSidebar.toggle() }
      }
      HStack(spacing: 7) {
        ProjectBadge(path: s.isAbli ? "" : s.cwd, compact: true)
        Text(s.isAbli ? "Sandbox" : projectName(s.cwd))
          .font(.system(size: 14.5, weight: .medium)).foregroundColor(T.sideMuted)
      }
      .padding(.horizontal, 6).padding(.vertical, 4)
      .clickable(6)
      .onTapGesture { if !s.isAbli { s.openNewThreadModal() } }
      .help("Changer de projet (⌘N)")

      Text("/").font(.system(size: 14.5)).foregroundColor(T.muted.opacity(0.7))

      Text(s.current?.title ?? "New thread")
        .font(.system(size: 14.5, weight: .medium))
        .foregroundColor(T.text)
        .lineLimit(1)
        .padding(.horizontal, 6).padding(.vertical, 4)
        .clickable(6, fill: s.current != nil)
        .help(s.current != nil ? "Cliquer pour renommer ce fil" : "")
        .onTapGesture { if let cur = s.current { s.renamingThread = cur } }

      Spacer(minLength: 16)

      IconButton(name: "list.bullet.rectangle", help: "Infos Qwen & Mac (⌘I)", active: showInfo) {
        withAnimation(.easeOut(duration: 0.16)) { showInfo.toggle() }
      }
      IconButton(name: "globe", help: "Navigateur distant (⇧⌘B)", active: showBrowser) {
        withAnimation(.easeOut(duration: 0.16)) { showBrowser.toggle() }
      }
    }
    .padding(.horizontal, 14)
    .frame(height: 48)
    .background(Color.black.opacity(0.001).onTapGesture(count: 2) { zoomWindow() })
  }
}

// ---------- Contrôleur natif AppKit du défilement du fil ----------
// - Suit automatiquement le bas par défaut pendant le streaming (scroll direct NSScrollView, 0 lag)
// - Dès que l'utilisateur scrolle vers le haut (geste scrollWheel deltaY > 0 ou liveScroll montant),
//   coupe immédiatement autoFollow et ne touche plus JAMAIS à la position de défilement
// - Rallume autoFollow uniquement quand l'utilisateur revient à <= 30 px du bas ou clique « Scroll to end ».
@MainActor final class ChatScrollController {
  weak var scrollView: NSScrollView?
  var autoFollow = true
  private var isLiveScrolling = false
  private var lastLiveDist: CGFloat = 0
  private var showButton = false
  var onShowButtonChange: ((Bool) -> Void)?

  private var observers: [NSObjectProtocol] = []
  private var wheelMonitor: Any?

  func attach(to sv: NSScrollView) {
    if scrollView === sv { return }
    detach()
    scrollView = sv
    if sv.hasVerticalScroller { sv.hasVerticalScroller = false }
    if sv.hasHorizontalScroller { sv.hasHorizontalScroller = false }
    if sv.scrollerStyle != .overlay { sv.scrollerStyle = .overlay }
    sv.verticalScroller?.alphaValue = 0
    sv.horizontalScroller?.alphaValue = 0
    sv.contentView.postsBoundsChangedNotifications = true

    let nc = NotificationCenter.default
    observers.append(nc.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: sv, queue: .main) { [weak self] _ in
      Task { @MainActor in
        guard let self, let sv = self.scrollView else { return }
        self.isLiveScrolling = true
        self.lastLiveDist = self.distanceFromBottom(sv)
      }
    })
    observers.append(nc.addObserver(forName: NSScrollView.didLiveScrollNotification, object: sv, queue: .main) { [weak self] _ in
      Task { @MainActor in self?.handleUserScrollProgress() }
    })
    observers.append(nc.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: sv, queue: .main) { [weak self] _ in
      Task { @MainActor in
        guard let self, let sv = self.scrollView else { return }
        self.isLiveScrolling = false
        let dist = self.distanceFromBottom(sv)
        if dist <= 30 { self.autoFollow = true }
        self.syncButton(dist: dist)
      }
    })
    observers.append(nc.addObserver(forName: NSView.boundsDidChangeNotification, object: sv.contentView, queue: .main) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.isLiveScrolling else { return }
        self.handleUserScrollProgress()
      }
    })

    // Détection instantanée du geste molette/trackpad AVANT même le premier frame de scroll
    wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] ev in
      guard let self, let sv = self.scrollView, ev.window === sv.window else { return ev }
      let pt = sv.convert(ev.locationInWindow, from: nil)
      guard sv.bounds.contains(pt) else { return ev }
      if ev.scrollingDeltaY > 0.5 {
        // Utilisateur remonte dans le fil -> coupe le suivi sur-le-champ !
        if self.autoFollow {
          self.autoFollow = false
          self.syncButton(dist: max(31, self.distanceFromBottom(sv)))
        }
      } else if ev.scrollingDeltaY < -0.5 {
        // Utilisateur redescend -> vérifier sur la frame suivante s'il a atteint le bas (<= 30 px)
        DispatchQueue.main.async { [weak self] in
          guard let self, let sv = self.scrollView else { return }
          let dist = self.distanceFromBottom(sv)
          if dist <= 30 {
            self.autoFollow = true
            self.syncButton(dist: dist)
          } else {
            self.syncButton(dist: dist)
          }
        }
      }
      return ev
    }
  }

  func detach() {
    for o in observers { NotificationCenter.default.removeObserver(o) }
    observers.removeAll()
    if let m = wheelMonitor { NSEvent.removeMonitor(m); wheelMonitor = nil }
    scrollView = nil
  }

  deinit {
    for o in observers { NotificationCenter.default.removeObserver(o) }
    if let m = wheelMonitor { NSEvent.removeMonitor(m) }
  }

  private func distanceFromBottom(_ sv: NSScrollView) -> CGFloat {
    guard let doc = sv.documentView else { return 0 }
    let visH = sv.contentView.bounds.height
    let docH = doc.frame.height
    if docH <= visH + 1 { return 0 }
    if doc.isFlipped {
      return max(0, (docH - visH) - sv.contentView.bounds.origin.y)
    } else {
      return max(0, sv.contentView.bounds.origin.y)
    }
  }

  private func handleUserScrollProgress() {
    guard let sv = scrollView else { return }
    let dist = distanceFromBottom(sv)
    if dist > lastLiveDist + 1.5 {
      autoFollow = false
    } else if dist <= 30 {
      autoFollow = true
    }
    lastLiveDist = dist
    syncButton(dist: dist)
  }

  private func syncButton(dist: CGFloat) {
    let next = !autoFollow && dist > 30
    if next != showButton {
      showButton = next
      onShowButtonChange?(next)
    }
  }

  func scrollToBottomIfFollowing() {
    guard autoFollow && !isLiveScrolling, scrollView != nil else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.autoFollow && !self.isLiveScrolling, let sv = self.scrollView, let doc = sv.documentView else { return }
      let visH = sv.contentView.bounds.height
      let docH = doc.frame.height
      guard docH > visH else { return }
      let targetY: CGFloat = doc.isFlipped ? max(0, docH - visH) : 0
      if abs(sv.contentView.bounds.origin.y - targetY) > 1 {
        sv.contentView.scroll(to: NSPoint(x: 0, y: targetY))
        sv.reflectScrolledClipView(sv.contentView)
      }
    }
  }

  func forceScrollToBottom() {
    autoFollow = true
    syncButton(dist: 0)
    DispatchQueue.main.async { [weak self] in
      guard let self, let sv = self.scrollView, let doc = sv.documentView else { return }
      let visH = sv.contentView.bounds.height
      let docH = doc.frame.height
      guard docH > visH else { return }
      let targetY: CGFloat = doc.isFlipped ? max(0, docH - visH) : 0
      sv.contentView.scroll(to: NSPoint(x: 0, y: targetY))
      sv.reflectScrolledClipView(sv.contentView)
    }
  }
}

private final class ChatScrollAnchorNSView: NSView {
  weak var controller: ChatScrollController?
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { bindEnclosing() }
    else { controller?.detach() }
  }
  override func viewDidMoveToSuperview() {
    super.viewDidMoveToSuperview()
    if superview != nil { bindEnclosing() }
  }
  func bindEnclosing() {
    var cur: NSView? = superview
    while let v = cur {
      if let sv = v as? NSScrollView {
        controller?.attach(to: sv)
        return
      }
      cur = v.superview
    }
    DispatchQueue.main.async { [weak self] in
      var c: NSView? = self?.superview
      while let v = c {
        if let sv = v as? NSScrollView { self?.controller?.attach(to: sv); return }
        c = v.superview
      }
    }
  }
}

struct ChatScrollBridge: NSViewRepresentable {
  let controller: ChatScrollController
  func makeNSView(context: Context) -> NSView {
    let v = ChatScrollAnchorNSView()
    v.controller = controller
    return v
  }
  func updateNSView(_ nsView: NSView, context: Context) {
    (nsView as? ChatScrollAnchorNSView)?.controller = controller
  }
}

// ---------- Zone de conversation isolée (zéro flash d'accueil, suivi de défilement 100% fidèle au geste) ----------
struct ChatArea: View {
  @Environment(Store.self) var s
  let width: CGFloat
  let onComposerFrame: (CGRect) -> Void
  @State private var scrollCtrl = ChatScrollController()
  @State private var showScrollToEnd = false

  var body: some View {
    let pad: CGFloat = width < 680 ? 20 : 36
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
          .frame(maxWidth: 780)
          .padding(.top, 14)

        HStack(spacing: 6) {
          Spacer()
          Image(systemName: s.isAbli ? "lock.shield" : "lock.open").font(.system(size: 12.5))
          Text(s.isAbli ? "Agent enfermé dans la VM" : "Full access").font(.system(size: 13.5))
        }
        .foregroundColor(T.muted)
        .frame(maxWidth: 760)
        Spacer(); Spacer()
      }
      .padding(.horizontal, pad)
      .frame(maxWidth: .infinity)
    } else {
      VStack(spacing: 0) {
        ZStack(alignment: .bottom) {
          ScrollView {
            let lastId = s.items.last?.id
            LazyVStack(alignment: .leading, spacing: 26) {
              ForEach(s.items) { it in
                switch it {
                case .user(_, let txt, let imgs, _):
                  HStack {
                    Spacer(minLength: width < 680 ? 36 : 110)
                    VStack(alignment: .trailing, spacing: 8) {
                      if !imgs.isEmpty {
                        HStack(spacing: 6) {
                          ForEach(Array(imgs.enumerated()), id: \.offset) { _, img in
                            Image(nsImage: img)
                              .resizable().aspectRatio(contentMode: .fill)
                              .frame(width: 96, height: 96)
                              .clipShape(RoundedRectangle(cornerRadius: 12))
                              .overlay(RoundedRectangle(cornerRadius: 12).stroke(T.borderStrong, lineWidth: 1))
                          }
                        }
                      }
                      if !txt.isEmpty {
                        Text(txt)
                          .font(.system(size: 15.5))
                          .foregroundColor(T.text)
                          .lineSpacing(4.5)
                          .textSelection(.enabled)
                          .padding(.horizontal, 16).padding(.vertical, 11)
                          .background(RoundedRectangle(cornerRadius: 18).fill(T.message))
                          .overlay(RoundedRectangle(cornerRadius: 18).stroke(T.border, lineWidth: 0.75))
                      }
                    }
                  }
                case .turn(let t):
                  TurnView(t: t, isLast: it.id == lastId).equatable()
                }
              }
              Color.clear.frame(height: 18)
            }
            .frame(maxWidth: 780)
            .padding(.horizontal, pad)
            .padding(.top, 18)
            .frame(maxWidth: .infinity)
            .background(ChatScrollBridge(controller: scrollCtrl).allowsHitTesting(false))
          }
          .scrollIndicators(.never)
          .onAppear {
            scrollCtrl.onShowButtonChange = { show in showScrollToEnd = show }
            scrollCtrl.forceScrollToBottom()
          }
          .onChange(of: s.current?.path) { _, _ in
            scrollCtrl.forceScrollToBottom()
          }
          .onChange(of: s.working) { _, isWorking in
            if isWorking { scrollCtrl.forceScrollToBottom() }
          }
          .onChange(of: s.items.count) { _, _ in
            scrollCtrl.scrollToBottomIfFollowing()
          }
          .onChange(of: s.streamTick) { _, _ in
            scrollCtrl.scrollToBottomIfFollowing()
          }

          if showScrollToEnd && !s.items.isEmpty {
            Button(action: { scrollCtrl.forceScrollToBottom() }) {
              HStack(spacing: 6) {
                Image(systemName: "chevron.down")
                  .font(.system(size: 11, weight: .semibold))
                Text("Scroll to end")
                  .font(.system(size: 12.5, weight: .medium))
              }
              .foregroundColor(T.textSecondary)
              .padding(.horizontal, 12).padding(.vertical, 7)
              .background(Capsule().fill(T.surfaceRaised))
              .overlay(Capsule().stroke(T.borderStrong, lineWidth: 1))
              .shadow(color: .black.opacity(0.5), radius: 10, y: 3)
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .padding(.bottom, 12)
            .transition(.opacity.combined(with: .scale(scale: 0.94)))
          }
        }

        Composer(onFrameChange: onComposerFrame)
          .frame(maxWidth: 780)
          .padding(.horizontal, pad)
          .padding(.top, 6)
          .padding(.bottom, 16)
      }
    }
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
      let sideW: CGFloat = showSidebar ? 286 : 0
      let mainW = max(480, rootGeo.size.width - sideW)
      let browserW = showBrowser ? max(380, mainW * 0.45) : 0
      let chatW = mainW - browserW
      let infoColW: CGFloat = 342
      let wide = chatW >= 780 + 2 * infoColW

      HStack(spacing: 0) {
        if showSidebar {
          Sidebar().frame(width: 285)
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
      withAnimation(.easeOut(duration: 0.16)) { showBrowser.toggle() }
    }
  }

  func updateComposerFrame(_ f: CGRect) {
    guard abs(f.minX - composerFrame.minX) > 1 || abs(f.minY - composerFrame.minY) > 1
            || abs(f.width - composerFrame.width) > 1 || abs(f.height - composerFrame.height) > 1 else { return }
    DispatchQueue.main.async { composerFrame = f }
  }
}
