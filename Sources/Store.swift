import Foundation
import SwiftUI
import AppKit
import Darwin
import ImageIO
import Observation

struct Attachment: Identifiable {
  let id = UUID()
  let url: URL?
  let name: String
  let mimeType: String
  let isImage: Bool
  let data: Data?
  let preview: NSImage?
}

struct SlashCmd: Identifiable, Hashable {
  var id: String { name }
  let name: String
  let description: String
  let isLocal: Bool
}

struct Step: Identifiable, Equatable {
  let id: String
  var kind: String
  var verb: String = ""
  var title: String
  var detail: String = ""
  var running = false
  var isError = false
  var time = Date()
}

struct Turn: Identifiable, Equatable {
  let id = UUID()
  var steps: [Step] = []
  var answer = ""
  var start = Date()
  var end: Date?
  var working = true
}

enum Item: Identifiable, Equatable {
  case user(UUID, String, [NSImage], Date)
  case turn(Turn)

  var id: UUID {
    switch self {
    case .user(let i, _, _, _): return i
    case .turn(let t): return t.id
    }
  }

  static func == (lhs: Item, rhs: Item) -> Bool {
    switch (lhs, rhs) {
    case (.user(let i1, let s1, let im1, let d1), .user(let i2, let s2, let im2, let d2)):
      return i1 == i2 && s1 == s2 && im1.count == im2.count && d1 == d2
    case (.turn(let t1), .turn(let t2)):
      return t1 == t2
    default:
      return false
    }
  }
}

struct ThreadInfo: Identifiable, Hashable {
  var id: String { path }
  let path: String
  let cwd: String
  let title: String
  let date: Date
}

enum PaletteMode: Equatable {
  case newThread
  case command
  case createProject(returnTo: Bool) // true -> return to newThread on back, false -> close
}

@Observable @MainActor final class Store {
  var threads: [ThreadInfo] = []
  var items: [Item] = []
  var current: ThreadInfo?
  var loadingThread = false
  var cwd: String = NSHomeDirectory() + "/Documents"
  var working = false
  var modelName = "Qwen4"
  var thinking = "high"
  var levels: [String] = ["off", "minimal", "low", "medium", "high", "xhigh", "max"]
  var contextUsed = 0
  var contextMax = 131072
  var piError: String?
  var search = ""
  // Toujours démarrer en « classic » : ne jamais lancer la VM sans clic explicite sur Qwen4 abliterated.
  var mode: String = "classic"
  var vision: Bool = UserDefaults.standard.bool(forKey: "vision")
  var ctx: Int = UserDefaults.standard.object(forKey: "ctx") as? Int ?? 131072
  var kv: String = UserDefaults.standard.string(forKey: "kv") ?? "int8"
  var serverError: String?
  var starting = false

  // Projets + « settle » façon T3 Code
  var projectFilter: String? = nil      // nil = tous, "" = sans projet
  var addedProjects: [String] = UserDefaults.standard.stringArray(forKey: "projects") ?? []
  var settledMap: [String: Double] = (UserDefaults.standard.dictionary(forKey: "settled") as? [String: Double]) ?? [:]
  var showSettled = false
  var paletteMode: PaletteMode? = nil
  var showPicker = false
  var showProjectMenu = false
  var focusSearchTick = 0
  var renamingThread: ThreadInfo? = nil
  var slashCommands: [SlashCmd] = []
  var toast: String? = nil

  // Monotonique : incrémenté uniquement quand le texte du dernier tour grandit (pour l'auto-scroll fluide).
  var streamTick = 0

  let monitor = QwenMonitor()
  @ObservationIgnored let autoSettleDays = 3.0
  @ObservationIgnored let vmPi = "limactl list --format '{{.Status}}' qwen-sandbox 2>/dev/null | grep -q Running || limactl start qwen-sandbox --tty=false >/dev/null 2>&1; exec limactl shell qwen-sandbox -- sudo -u agent -H bash -lc 'cd ~/projets && exec ~/.local/bin/pi --mode rpc'"
  @ObservationIgnored var turnStart = Date()
  @ObservationIgnored let pi = PiProcess()
  @ObservationIgnored private let ioQueue = DispatchQueue(label: "local.q3code.threads", qos: .userInitiated)
  @ObservationIgnored private var toastWork: DispatchWorkItem?
  @ObservationIgnored private var itemsCache: [String: (date: Date, items: [Item])] = [:]
  @ObservationIgnored private var cacheOrder: [String] = []
  @ObservationIgnored private let maxCachedThreads = 3
  @ObservationIgnored private var trimWork: DispatchWorkItem?
  @ObservationIgnored private var pendingTextDelta = ""
  @ObservationIgnored private var pendingThinkingDelta = ""
  @ObservationIgnored private var flushScheduled = false
  // Gardé sur le disque : si l'appli est tuée (pkill, plantage) alors qu'elle avait allumé la VM, on l'éteint au lancement suivant.
  @ObservationIgnored private var startedVMByApp: Bool {
    get { UserDefaults.standard.bool(forKey: "vmStartedByApp") }
    set { UserDefaults.standard.set(newValue, forKey: "vmStartedByApp") }
  }

  var isAbli: Bool { mode == "abli" }
  var sessionsDir: String { NSHomeDirectory() + "/.pi/agent/sessions" }

  static let builtInCommands: [SlashCmd] = [
    SlashCmd(name: "/new", description: "Démarrer un nouveau fil", isLocal: true),
    SlashCmd(name: "/compact", description: "Compacter le contexte de la session", isLocal: true),
    SlashCmd(name: "/rename", description: "Renommer ce fil (/rename Nouveau titre)", isLocal: true),
    SlashCmd(name: "/vision", description: "Activer ou couper la vision", isLocal: true),
    SlashCmd(name: "/stop", description: "Arrêter le serveur Qwen", isLocal: true),
  ]

  var projects: [String] {
    var seen = Set<String>()
    var out: [String] = []
    for p in addedProjects + threads.map(\.cwd) where !p.isEmpty && projectName(p) != "No project" && !seen.contains(p) {
      seen.insert(p)
      out.append(p)
    }
    return out
  }

  init() {
    slashCommands = Self.builtInCommands
    pi.onEvent = { [weak self] e in self?.handle(e) }
    pi.onExit = { [weak self] err in
      self?.working = false
      self?.piError = err.isEmpty ? "Pi s'est arrêté." : err
    }
    loadThreads()
    startPi(cwd: cwd)
    // L'appli démarre toujours en classic : une VM laissée allumée par une session précédente de Q3 Code est éteinte.
    stopVMIfStartedByApp()
  }

  func showToast(_ msg: String) {
    toastWork?.cancel()
    toast = msg
    let w = DispatchWorkItem { [weak self] in self?.toast = nil }
    toastWork = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: w)
  }

  func dismissOverlays() {
    if showPicker { showPicker = false }
    if paletteMode != nil { paletteMode = nil }
    if showProjectMenu { showProjectMenu = false }
    if renamingThread != nil { renamingThread = nil }
  }

  func openNewThreadModal() {
    showPicker = false
    showProjectMenu = false
    renamingThread = nil
    if isAbli {
      newThread()
    } else {
      paletteMode = .newThread
    }
  }

  func openCommandPalette() {
    showPicker = false
    showProjectMenu = false
    renamingThread = nil
    paletteMode = (paletteMode == .command) ? nil : .command
  }

  func openCreateProjectModal(returnToNewThread: Bool = false) {
    showPicker = false
    showProjectMenu = false
    renamingThread = nil
    paletteMode = .createProject(returnTo: returnToNewThread)
  }

  func addProject(_ p: String) {
    guard !p.isEmpty else { return }
    if !addedProjects.contains(p) {
      addedProjects.insert(p, at: 0)
      UserDefaults.standard.set(addedProjects, forKey: "projects")
    }
  }

  func createProject(name rawName: String, parentPath: String) -> (Bool, String) {
    let clean = rawName
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "/", with: "-")
    guard !clean.isEmpty, clean != ".", clean != ".." else {
      return (false, "Nom de dossier invalide.")
    }
    let expandedParent = (parentPath as NSString).expandingTildeInPath
    let fullPath = (expandedParent as NSString).appendingPathComponent(clean)
    do {
      try FileManager.default.createDirectory(atPath: fullPath, withIntermediateDirectories: true)
      addProject(fullPath)
      selectProject(fullPath, startFreshThread: true)
      showToast("Projet créé : \(clean)")
      return (true, fullPath)
    } catch {
      return (false, error.localizedDescription)
    }
  }

  func selectProject(_ p: String?, startFreshThread: Bool = true) {
    projectFilter = p
    if isAbli { return }
    let target = (p == nil || p == "") ? NSHomeDirectory() + "/Documents" : p!
    if startFreshThread {
      current = nil
      loadingThread = false
      items = []
      contextUsed = 0
      if target != cwd { startPi(cwd: target) } else { pi.send(["type": "new_session"]) }
    }
  }

  func startThreadInProject(_ p: String) {
    if isAbli { newThread(); return }
    let isNoProject = p.isEmpty
    let target = isNoProject ? NSHomeDirectory() + "/Documents" : p
    if !isNoProject { addProject(target) }
    current = nil
    loadingThread = false
    items = []
    contextUsed = 0
    if target != cwd { startPi(cwd: target) } else { pi.send(["type": "new_session"]) }
  }

  func isSettled(_ t: ThreadInfo) -> Bool {
    if working && current?.path == t.path { return false }
    if let v = settledMap[t.path] {
      if v < 0 { return false }
      return t.date.timeIntervalSince1970 <= v + 2
    }
    return Date().timeIntervalSince(t.date) > autoSettleDays * 86400
  }

  func settle(_ t: ThreadInfo, _ on: Bool) {
    settledMap[t.path] = on ? Date().timeIntervalSince1970 : -Date().timeIntervalSince1970
    UserDefaults.standard.set(settledMap, forKey: "settled")
  }

  func rename(_ t: ThreadInfo, to raw: String) {
    let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return }
    let apply = { [weak self] in
      self?.pi.send(["type": "set_session_name", "name": name]) { [weak self] _ in
        guard let self else { return }
        if let idx = self.threads.firstIndex(where: { $0.path == t.path }) {
          let old = self.threads[idx]
          let updated = ThreadInfo(path: old.path, cwd: old.cwd, title: name, date: old.date)
          self.threads[idx] = updated
          if self.current?.path == t.path { self.current = updated }
        }
        self.showToast("Fil renommé")
      }
    }
    if current?.path == t.path {
      apply()
    } else {
      let prev = current
      pi.send(["type": "switch_session", "sessionPath": t.path]) { [weak self] _ in
        apply()
        if let prev { self?.pi.send(["type": "switch_session", "sessionPath": prev.path]) }
      }
    }
  }

  // ---------- modèle / serveur Qwen ----------
  func setMode(_ m: String) {
    guard m != mode else { return }
    mode = m
    current = nil; loadingThread = false; items = []; threads = []; contextUsed = 0
    itemsCache.removeAll(keepingCapacity: false)
    cacheOrder.removeAll(keepingCapacity: false)
    MDCache.shared.purge()
    scheduleMemoryTrim()

    if isAbli {
      // Vérifie si la VM tourne déjà avant de la démarrer : on ne l'éteindra que si c'est Q3 Code qui l'a allumée.
      pi.stop()
      Store.shell("limactl list --format '{{.Status}}' qwen-sandbox 2>/dev/null") { [weak self] _, out in
        guard let self, self.isAbli else { return }
        let alreadyRunning = out.trimmingCharacters(in: .whitespacesAndNewlines) == "Running"
        if !alreadyRunning { self.startedVMByApp = true }
        self.startPi(cwd: self.cwd)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
          guard let self, self.isAbli else { return }
          self.loadThreads()
        }
      }
    } else {
      startPi(cwd: cwd)
      loadThreads()
      stopVMIfStartedByApp()
    }
  }

  func stopVMIfStartedByApp(detached: Bool = false) {
    guard startedVMByApp else { return }
    startedVMByApp = false
    if detached {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/bin/zsh")
      p.arguments = ["-lc", "export PATH=$HOME/.local/bin:/opt/homebrew/bin:$PATH; nohup limactl stop qwen-sandbox >/dev/null 2>&1 </dev/null &"]
      try? p.run()
    } else {
      Store.shell("limactl stop qwen-sandbox >/dev/null 2>&1") { [weak self] code, _ in
        if code == 0 { self?.showToast("VM qwen-sandbox arrêtée") }
      }
    }
  }

  func handleAppWillTerminate() {
    pi.stop()
    stopVMIfStartedByApp(detached: true)
  }

  func setVision(_ v: Bool) {
    vision = v
    UserDefaults.standard.set(v, forKey: "vision")
  }

  func setCtx(_ c: Int) {
    ctx = c
    UserDefaults.standard.set(c, forKey: "ctx")
    if !monitor.serverUp { contextMax = c }
  }

  func setKv(_ format: String) {
    kv = format
    UserDefaults.standard.set(format, forKey: "kv")
  }

  var serverMatches: Bool {
    let kvOK = monitor.kvFormat.isEmpty || monitor.kvFormat == kv
    return monitor.serverUp && monitor.maxLen == ctx && monitor.vision == vision && kvOK && (monitor.model.contains("abli") == isAbli)
  }

  var configLabel: String { "\(ctx / 1024)K · KV \(kv) · \(vision ? "vision" : "sans vision")" }

  static func shell(_ cmd: String, done: @escaping (Int32, String) -> Void) {
    let p = Process()
    let out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-lc", "export PATH=$HOME/.local/bin:/opt/homebrew/bin:$PATH; " + cmd]
    p.standardOutput = out
    p.standardError = out
    final class Buf: @unchecked Sendable {
      var d = Data(); let l = NSLock()
      func add(_ x: Data) { l.lock(); d.append(x); l.unlock() }
      func get() -> Data { l.lock(); defer { l.unlock() }; return d }
    }
    let buf = Buf()
    out.fileHandleForReading.readabilityHandler = { h in
      let d = h.availableData
      if d.isEmpty { h.readabilityHandler = nil; return }
      buf.add(d)
    }
    p.terminationHandler = { pr in
      out.fileHandleForReading.readabilityHandler = nil
      if let rest = try? out.fileHandleForReading.readToEnd(), !rest.isEmpty { buf.add(rest) }
      let s = String(decoding: buf.get(), as: UTF8.self)
      DispatchQueue.main.async { done(pr.terminationStatus, s) }
    }
    do { try p.run() } catch {
      out.fileHandleForReading.readabilityHandler = nil
      done(-1, error.localizedDescription)
    }
  }

  func ensureServer(_ done: @escaping (Bool) -> Void) {
    if serverMatches { done(true); return }
    starting = true
    serverError = nil
    var env = "QWEN4_VISION=\(vision ? 1 : 0) QWEN4_CTX=\(ctx) QWEN4_KV=\(kv)"
    if isAbli {
      env += " QWEN4_MODEL_DIR=$HOME/llm-models/splash-1.8.0/model-abli-heretic-gsq QWEN4_MODEL_NAME=local/qwen4-splash-abli-heretic-gsq"
    }
    Store.shell("services-pause >/dev/null 2>&1; \(env) $HOME/llm-models/qwen4-serve.sh 128k") { [weak self] code, out in
      guard let self else { return }
      self.starting = false
      if code == 0 { self.monitor.fetchModels(); done(true) }
      else { self.serverError = String(out.suffix(800)); done(false) }
    }
  }

  func stopServer() {
    Store.shell("qwen4-stop; services-reprise >/dev/null 2>&1") { [weak self] _, _ in
      self?.showToast("Serveur Qwen arrêté")
    }
  }

  // ---------- fils (sessions Pi) ----------
  func loadThreads() {
    if isAbli { loadVMThreads(); return }
    let dirRoot = sessionsDir
    ioQueue.async { [weak self] in
      let fm = FileManager.default
      var out: [ThreadInfo] = []
      for dir in (try? fm.contentsOfDirectory(atPath: dirRoot)) ?? [] {
        let d = dirRoot + "/" + dir
        for f in (try? fm.contentsOfDirectory(atPath: d)) ?? [] where f.hasSuffix(".jsonl") {
          autoreleasepool {
            let p = d + "/" + f
            guard let h = FileHandle(forReadingAtPath: p) else { return }
            let head = String(decoding: (try? h.read(upToCount: 16_384)) ?? Data(), as: UTF8.self)
            try? h.close()
            var cwd = "", title = "", name = ""
            for l in head.split(separator: "\n") {
              guard let j = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any] else { continue }
              if j["type"] as? String == "session" { cwd = j["cwd"] as? String ?? "" }
              if j["type"] as? String == "session_info", let n = j["name"] as? String { name = n }
              if title.isEmpty, let m = j["message"] as? [String: Any], m["role"] as? String == "user" { title = Store.text(of: m) }
              if !cwd.isEmpty && !title.isEmpty && !name.isEmpty { break }
            }
            if title.isEmpty && name.isEmpty { return }
            let date = (try? fm.attributesOfItem(atPath: p)[.modificationDate] as? Date) ?? .distantPast
            let cleanTitle = name.isEmpty ? String(title.prefix(90)).replacingOccurrences(of: "\n", with: " ") : name
            out.append(ThreadInfo(path: p, cwd: cwd, title: cleanTitle, date: date))
          }
        }
      }
      out.sort { $0.date > $1.date }
      malloc_zone_pressure_relief(nil, 0)
      DispatchQueue.main.async {
        guard let self, !self.isAbli else { return }
        if self.threads != out { self.threads = out }
      }
    }
  }

  func loadVMThreads() {
    let py = """
import json,glob,os
for f in glob.glob(os.path.expanduser('~/.pi/agent/sessions/*/*.jsonl')):
  cwd='';title='';name=''
  try:
    for i,l in enumerate(open(f)):
      if i>400: break
      try: j=json.loads(l)
      except Exception: continue
      if j.get('type')=='session': cwd=j.get('cwd','')
      if j.get('type')=='session_info' and j.get('name'): name=j['name']
      m=j.get('message') or {}
      if not title and m.get('role')=='user':
        c=m.get('content'); title=c if isinstance(c,str) else ' '.join(x.get('text','') for x in c if x.get('type')=='text')
  except Exception: continue
  if title or name: print(json.dumps({'path':f,'cwd':cwd,'title':(name or title)[:90].replace(chr(10),' '),'mtime':os.path.getmtime(f)}))
"""
    let b64 = Data(py.utf8).base64EncodedString()
    Store.shell("limactl shell qwen-sandbox -- sudo -u agent -H bash -lc 'echo \(b64) | base64 -d | python3 -'") { [weak self] _, out in
      guard let self, self.isAbli else { return }
      let parsed = out.split(separator: "\n").compactMap { l -> ThreadInfo? in
        guard let j = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any], let p = j["path"] as? String else { return nil }
        return ThreadInfo(path: p, cwd: j["cwd"] as? String ?? "", title: j["title"] as? String ?? "", date: Date(timeIntervalSince1970: j["mtime"] as? Double ?? 0))
      }.sorted { $0.date > $1.date }
      if self.threads != parsed { self.threads = parsed }
    }
  }

  nonisolated static func text(of m: [String: Any]) -> String {
    if let s = m["content"] as? String { return s }
    return ((m["content"] as? [[String: Any]]) ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
  }

  nonisolated static func cap(_ s: String, limit: Int) -> String {
    guard s.count > limit else { return s }
    return String(s.prefix(limit)) + "\n… (tronqué)"
  }

  nonisolated static func thumbnail(from data: Data, maxPx: Int = 256) -> NSImage? {
    let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard let src = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary) else { return nil }
    let thumbOpts: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPx,
    ]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
  }

  nonisolated static func images(of m: [String: Any]) -> [NSImage] {
    guard let arr = m["content"] as? [[String: Any]] else { return [] }
    return arr.compactMap { b in
      guard b["type"] as? String == "image", let s = b["data"] as? String, let d = Data(base64Encoded: s) else { return nil }
      return thumbnail(from: d)
    }
  }

  // Représentation compacte d'un message extrait ligne par ligne (aucun NSDictionary JSON conservé en RAM !).
  private enum CompactMsg {
    case user(String, [NSImage], Date)
    case assistant(thoughts: [String], texts: [String], calls: [Step], ts: Date)
    case toolResult(id: String, detail: String, isError: Bool)
  }

  // Lecture mappée + streaming ligne par ligne : zéro pic Malloc Large, autoreleasepool sur chaque ligne.
  nonisolated static func loadLocalSession(at path: String) -> [Item]? {
    defer { malloc_zone_pressure_relief(nil, 0) }
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return nil }
    var byId: [String: (parentId: String?, msg: CompactMsg?)] = [:]
    var lastId: String? = nil
    var sequential: [CompactMsg] = []

    data.withUnsafeBytes { raw in
      guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
      let total = raw.count
      var start = 0
      var i = 0
      while i <= total {
        if i == total || base[i] == 0x0A {
          var end = i
          if end > start && base[end - 1] == 0x0D { end -= 1 }
          let len = end - start
          if len > 0 {
            autoreleasepool {
              let slice = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base + start), count: len, deallocator: .none)
              guard let j = try? JSONSerialization.jsonObject(with: slice) as? [String: Any] else { return }
              let id = j["id"] as? String
              let parent = j["parentId"] as? String
              var compact: CompactMsg? = nil
              if j["type"] as? String == "message", let m = j["message"] as? [String: Any] {
                let role = m["role"] as? String ?? ""
                let ts = Date(timeIntervalSince1970: ((m["timestamp"] as? Double) ?? 0) / 1000)
                if role == "user" {
                  compact = .user(cap(text(of: m), limit: 32_000), images(of: m), ts)
                } else if role == "assistant" {
                  var thoughts: [String] = []
                  var texts: [String] = []
                  var calls: [Step] = []
                  for b in (m["content"] as? [[String: Any]]) ?? [] {
                    switch b["type"] as? String {
                    case "thinking":
                      if let s = b["thinking"] as? String, !s.isEmpty { thoughts.append(cap(s, limit: 32_000)) }
                    case "text":
                      if let s = b["text"] as? String, !s.isEmpty { texts.append(s) }
                    case "toolCall":
                      let cid = b["id"] as? String ?? UUID().uuidString
                      calls.append(Store.toolStep(id: cid, name: b["name"] as? String ?? "tool", args: b["arguments"] as? [String: Any] ?? [:], time: ts))
                    default: break
                    }
                  }
                  compact = .assistant(thoughts: thoughts, texts: texts, calls: calls, ts: ts)
                } else if role == "toolResult", let cid = m["toolCallId"] as? String {
                  compact = .toolResult(id: cid, detail: cap(text(of: m), limit: 24_000), isError: m["isError"] as? Bool ?? false)
                }
              }
              if let id {
                byId[id] = (parent, compact)
                lastId = id
              }
              if let compact { sequential.append(compact) }
            }
          }
          start = i + 1
        }
        i += 1
      }
    }

    var active: [CompactMsg] = []
    if let leaf = lastId, !byId.isEmpty {
      var cur: String? = leaf
      var guardCount = 0
      while let cid = cur, guardCount < 50_000 {
        guardCount += 1
        guard let node = byId[cid] else { break }
        if let m = node.msg { active.append(m) }
        cur = node.parentId
      }
      active.reverse()
    } else {
      active = sequential
    }
    byId.removeAll(keepingCapacity: false)
    sequential.removeAll(keepingCapacity: false)

    guard !active.isEmpty else { return nil }
    var items: [Item] = []
    var turn: Turn?
    func flush() { if var t = turn { t.working = false; items.append(.turn(t)); turn = nil } }
    for m in active {
      switch m {
      case .user(let txt, let imgs, let ts):
        flush()
        items.append(.user(UUID(), txt, imgs, ts))
      case .assistant(let thoughts, let texts, let calls, let ts):
        if turn == nil { turn = Turn(start: ts) }
        for th in thoughts {
          turn!.steps.append(Step(id: UUID().uuidString, kind: "thought", title: "Thought", detail: th, time: ts))
        }
        for tx in texts {
          if !turn!.answer.isEmpty { turn!.steps.append(Step(id: UUID().uuidString, kind: "note", title: turn!.answer, time: ts)) }
          turn!.answer = tx
        }
        turn!.steps.append(contentsOf: calls)
        turn!.end = ts
      case .toolResult(let cid, let detail, let isError):
        if let i = turn?.steps.firstIndex(where: { $0.id == cid }) {
          turn!.steps[i].detail = detail
          turn!.steps[i].isError = isError
        }
      }
    }
    flush()
    return items
  }

  private func cacheItems(_ built: [Item], for path: String, date: Date) {
    // Ne garde pas en cache les très gros fils (> 60 messages) : leur lecture disque mappée ne prend que ~3 ms.
    guard built.count <= 60 else {
      itemsCache.removeValue(forKey: path)
      cacheOrder.removeAll { $0 == path }
      return
    }
    itemsCache[path] = (date, built)
    cacheOrder.removeAll { $0 == path }
    cacheOrder.append(path)
    while cacheOrder.count > maxCachedThreads {
      let oldest = cacheOrder.removeFirst()
      itemsCache.removeValue(forKey: oldest)
    }
  }

  private func scheduleMemoryTrim() {
    trimWork?.cancel()
    let w = DispatchWorkItem {
      malloc_zone_pressure_relief(nil, 0)
    }
    trimWork = w
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.2, execute: w)
  }

  func startPi(cwd: String, then: (() -> Void)? = nil) {
    self.cwd = cwd
    piError = nil
    pi.start(cwd: cwd, command: isAbli ? vmPi : "exec pi --mode rpc")
    refreshState()
    then?()
  }

  func refreshState() {
    pi.send(["type": "get_state"]) { [weak self] r in
      guard let self, let d = r["data"] as? [String: Any] else { return }
      if let m = d["model"] as? [String: Any] {
        self.modelName = (m["name"] as? String) ?? (m["id"] as? String) ?? "Qwen4"
        if let cw = m["contextWindow"] as? Int { self.contextMax = cw }
      }
      if let t = d["thinkingLevel"] as? String { self.thinking = t }
    }
    pi.send(["type": "get_available_thinking_levels"]) { [weak self] r in
      if let d = r["data"] as? [String: Any], let l = d["levels"] as? [String], !l.isEmpty { self?.levels = l }
      else if let l = r["data"] as? [String], !l.isEmpty { self?.levels = l }
    }
    pi.send(["type": "get_commands"]) { [weak self] r in
      guard let self else { return }
      let raw = ((r["data"] as? [String: Any])?["commands"] as? [[String: Any]]) ?? (r["data"] as? [[String: Any]]) ?? []
      var cmds = Self.builtInCommands
      var seen = Set(cmds.map(\.name))
      for c in raw {
        guard var name = c["name"] as? String, !name.isEmpty else { continue }
        if !name.hasPrefix("/") { name = "/" + name }
        guard !seen.contains(name) else { continue }
        seen.insert(name)
        cmds.append(SlashCmd(name: name, description: (c["description"] as? String) ?? "Commande Pi", isLocal: false))
      }
      self.slashCommands = cmds
    }
  }

  func setThinking(_ l: String) {
    thinking = l
    pi.send(["type": "set_thinking_level", "level": l])
  }

  func newThread(cwd newCwd: String? = nil) {
    current = nil
    loadingThread = false
    items = []
    contextUsed = 0
    if let c = newCwd, c != cwd, !isAbli { startPi(cwd: c) }
    else { pi.send(["type": "new_session"]) }
  }

  func open(_ t: ThreadInfo) {
    guard current?.path != t.path || (items.isEmpty && !loadingThread) else { return }
    flushStreamDeltas()
    MDCache.shared.purge()
    current = t
    let targetPath = t.path

    // 1. Cache mémoire borné (0 ms, zéro flash !)
    if let cached = itemsCache[targetPath], cached.date == t.date {
      items = cached.items
      loadingThread = false
      scheduleMemoryTrim()
    } else if !isAbli {
      // 2. Lecture locale mappée directe sur disque (~2 ms) sans jamais afficher l'écran d'accueil
      loadingThread = true
      ioQueue.async { [weak self] in
        let built = Store.loadLocalSession(at: targetPath)
        DispatchQueue.main.async {
          guard let self, self.current?.path == targetPath else { return }
          if let built {
            self.cacheItems(built, for: targetPath, date: t.date)
            self.items = built
            self.loadingThread = false
          }
          self.scheduleMemoryTrim()
        }
      }
    } else {
      loadingThread = true
    }

    // 3. Synchronise Pi en arrière-plan (ne bloque jamais l'UI)
    let needRpcMessages = isAbli
    let syncPi: () -> Void = { [weak self] in
      guard let self else { return }
      self.pi.send(["type": "switch_session", "sessionPath": targetPath]) { [weak self] _ in
        guard let self, self.current?.path == targetPath else { return }
        if needRpcMessages || self.loadingThread {
          self.pi.send(["type": "get_messages"]) { [weak self] r in
            guard let self, self.current?.path == targetPath else { return }
            let msgs = ((r["data"] as? [String: Any])?["messages"] as? [[String: Any]]) ?? (r["data"] as? [[String: Any]]) ?? []
            self.ioQueue.async {
              let built = Store.rebuild(msgs)
              malloc_zone_pressure_relief(nil, 0)
              DispatchQueue.main.async {
                guard self.current?.path == targetPath else { return }
                self.cacheItems(built, for: targetPath, date: t.date)
                self.items = built
                self.loadingThread = false
                self.refreshState()
              }
            }
          }
        } else {
          self.refreshState()
        }
      }
    }
    if !isAbli && !t.cwd.isEmpty && t.cwd != cwd { startPi(cwd: t.cwd, then: syncPi) }
    else { syncPi() }
  }

  nonisolated static func rebuild(_ msgs: [[String: Any]]) -> [Item] {
    var items: [Item] = []; var turn: Turn?
    func flush() { if var t = turn { t.working = false; items.append(.turn(t)); turn = nil } }
    for m in msgs {
      let role = m["role"] as? String ?? ""
      let ts = Date(timeIntervalSince1970: ((m["timestamp"] as? Double) ?? 0) / 1000)
      if role == "user" { flush(); items.append(.user(UUID(), text(of: m), images(of: m), ts)); continue }
      if role == "system" { continue }
      if turn == nil { turn = Turn(start: ts) }
      if role == "assistant" {
        for b in (m["content"] as? [[String: Any]]) ?? [] {
          switch b["type"] as? String {
          case "thinking":
            if let s = b["thinking"] as? String, !s.isEmpty {
              turn!.steps.append(Step(id: UUID().uuidString, kind: "thought", title: "Thought", detail: cap(s, limit: 32_000), time: ts))
            }
          case "text":
            if let s = b["text"] as? String, !s.isEmpty {
              if !turn!.answer.isEmpty { turn!.steps.append(Step(id: UUID().uuidString, kind: "note", title: turn!.answer, time: ts)) }
              turn!.answer = s
            }
          case "toolCall":
            let id = b["id"] as? String ?? UUID().uuidString
            turn!.steps.append(Store.toolStep(id: id, name: b["name"] as? String ?? "tool", args: b["arguments"] as? [String: Any] ?? [:], time: ts))
          default: break
          }
        }
        turn!.end = ts
      } else if role == "toolResult", let id = m["toolCallId"] as? String, let i = turn!.steps.firstIndex(where: { $0.id == id }) {
        turn!.steps[i].detail = cap(text(of: m), limit: 24_000)
        turn!.steps[i].isError = m["isError"] as? Bool ?? false
      }
    }
    flush()
    return items
  }

  nonisolated static func toolStep(id: String, name: String, args: [String: Any], time: Date = Date()) -> Step {
    let n = name.lowercased()
    var kind = "tool", verb = "", title = name
    if n == "bash" {
      kind = "bash"; verb = "Ran"; title = args["command"] as? String ?? "bash"
    } else if n == "edit" {
      kind = "edit"; verb = "Edited"; title = args["path"] as? String ?? args["file_path"] as? String ?? name
    } else if n == "write" {
      kind = "edit"; verb = "Wrote"; title = args["path"] as? String ?? args["file_path"] as? String ?? name
    } else if n == "read" {
      kind = "read"; verb = "Read"; title = args["path"] as? String ?? args["file_path"] as? String ?? name
    } else if n.contains("browser") || n.contains("web") || n.contains("search") || n.contains("fetch") {
      kind = "web"; verb = name.replacingOccurrences(of: "_", with: " "); title = (args["url"] as? String) ?? (args["query"] as? String) ?? ""
    } else if n == "grep" || n == "find" || n == "ls" {
      kind = "search"; verb = n == "ls" ? "Listed" : "Searched"
      title = (args["pattern"] as? String) ?? (args["path"] as? String) ?? name
    }
    let cleanTitle = title.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    return Step(id: id, kind: kind, verb: verb, title: cleanTitle.isEmpty ? name : cleanTitle, time: time)
  }

  // ---------- envoi + événements (avec coalescing 50fps en streaming) ----------
  func send(_ text: String, attachments: [Attachment] = []) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty || !attachments.isEmpty else { return }

    if attachments.isEmpty {
      if trimmed == "/new" { openNewThreadModal(); return }
      if trimmed == "/stop" { stopServer(); return }
      if trimmed == "/vision" { setVision(!vision); showToast(vision ? "Vision activée" : "Vision désactivée"); return }
      if trimmed == "/compact" {
        pi.send(["type": "compact"]) { [weak self] _ in self?.showToast("Contexte compacté") }
        return
      }
      if trimmed.hasPrefix("/rename ") {
        let newTitle = String(trimmed.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
        if let cur = current, !newTitle.isEmpty { rename(cur, to: newTitle) }
        else { showToast("Ouvre un fil avant de le renommer") }
        return
      }
    }

    let imgAttachments = attachments.filter { $0.isImage && $0.data != nil }
    let fileAttachments = attachments.filter { !$0.isImage }
    var fullMessage = trimmed
    if !fileAttachments.isEmpty {
      let paths = fileAttachments.compactMap { $0.url?.path ?? $0.name }.map { "@\($0)" }.joined(separator: "\n")
      fullMessage = fullMessage.isEmpty ? paths : (paths + "\n\n" + fullMessage)
    }
    if fullMessage.isEmpty && !imgAttachments.isEmpty { fullMessage = "Analyse cette image." }
    if !imgAttachments.isEmpty && !vision {
      setVision(true)
      showToast("Vision activée automatiquement pour l'image")
    }

    let imgsPayload: [[String: Any]] = imgAttachments.compactMap { a in
      guard let d = a.data else { return nil }
      return ["type": "image", "data": d.base64EncodedString(), "mimeType": a.mimeType]
    }
    let previewImages = imgAttachments.compactMap(\.preview)
    loadingThread = false
    items.append(.user(UUID(), fullMessage, previewImages, Date()))

    var cmd: [String: Any] = ["type": "prompt", "message": fullMessage]
    if !imgsPayload.isEmpty { cmd["images"] = imgsPayload }
    if working {
      cmd["streamingBehavior"] = "steer"
      pi.send(cmd)
      return
    }

    items.append(.turn(Turn()))
    working = true
    turnStart = Date()

    let go = { [weak self] in
      self?.pi.send(cmd) { [weak self] r in
        if r["success"] as? Bool == false {
          self?.working = false
          self?.mutateTurn { $0.working = false; $0.answer = "⚠️ " + (r["error"] as? String ?? "erreur") }
        } else if let d = r["data"] as? [String: Any], d["disposition"] as? String == "handled" {
          self?.working = false
          self?.mutateTurn { $0.working = false; $0.end = Date() }
        }
      }
    }

    if serverMatches { go(); return }
    let label = (isAbli ? "Qwen4 abliterated" : "Qwen4") + " · " + configLabel
    mutateTurn { $0.steps.append(Step(id: "server", kind: "server", verb: "Starting", title: "\(label)…", running: true)) }
    let t0 = Date()
    ensureServer { [weak self] ok in
      guard let self else { return }
      self.mutateTurn { t in
        if let i = t.steps.firstIndex(where: { $0.id == "server" }) {
          t.steps[i].running = false
          t.steps[i].verb = ok ? "Ready" : "Failed"
          t.steps[i].title = ok ? "\(label) en \(Int(Date().timeIntervalSince(t0))) s" : "Échec du démarrage de Qwen"
          t.steps[i].isError = !ok
          t.steps[i].detail = ok ? "" : (self.serverError ?? "")
        }
      }
      if ok { go() }
      else { self.working = false; self.mutateTurn { $0.working = false; $0.end = Date() } }
    }
  }

  func stop() {
    pi.send(["type": "clear_queue"]) { [weak self] _ in
      self?.pi.send(["type": "abort"])
    }
  }

  func mutateTurn(_ f: (inout Turn) -> Void) {
    guard let i = items.lastIndex(where: { if case .turn = $0 { return true } else { return false } }),
          case .turn(var t) = items[i] else { return }
    f(&t)
    items[i] = .turn(t)
    streamTick &+= 1
  }

  private func scheduleFlush() {
    guard !flushScheduled else { return }
    flushScheduled = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
      self?.flushStreamDeltas()
    }
  }

  private func flushStreamDeltas() {
    flushScheduled = false
    let txt = pendingTextDelta
    let thk = pendingThinkingDelta
    guard !txt.isEmpty || !thk.isEmpty else { return }
    pendingTextDelta = ""
    pendingThinkingDelta = ""
    mutateTurn { t in
      if !thk.isEmpty, let i = t.steps.lastIndex(where: { $0.kind == "thought" }) {
        t.steps[i].detail += thk
      }
      if !txt.isEmpty {
        t.answer += txt
      }
    }
  }

  func handle(_ e: [String: Any]) {
    switch e["type"] as? String {
    case "message_update":
      if let u = e["usage"] as? [String: Any], let inp = u["input"] as? Int {
        let cr = u["cacheRead"] as? Int ?? 0
        if inp + cr > 0 && contextUsed != inp + cr { contextUsed = inp + cr }
      }
      guard let a = e["assistantMessageEvent"] as? [String: Any] else { return }
      let d = a["delta"] as? String ?? ""
      switch a["type"] as? String {
      case "thinking_start":
        flushStreamDeltas()
        mutateTurn { $0.steps.append(Step(id: UUID().uuidString, kind: "thought", title: "Thinking", running: true)) }
      case "thinking_delta":
        pendingThinkingDelta += d
        scheduleFlush()
      case "thinking_end":
        flushStreamDeltas()
        mutateTurn { t in if let i = t.steps.lastIndex(where: { $0.kind == "thought" }) { t.steps[i].running = false; t.steps[i].title = "Thought" } }
      case "text_delta":
        pendingTextDelta += d
        scheduleFlush()
      case "toolcall_start":
        flushStreamDeltas()
        mutateTurn { t in if !t.answer.isEmpty { t.steps.append(Step(id: UUID().uuidString, kind: "note", title: t.answer)); t.answer = "" } }
      default: break
      }
    case "tool_execution_start":
      flushStreamDeltas()
      let toolName = e["toolName"] as? String ?? "tool"
      let args = e["args"] as? [String: Any] ?? [:]
      let s = Store.toolStep(id: e["toolCallId"] as? String ?? UUID().uuidString, name: toolName, args: args)
      mutateTurn { t in var s2 = s; s2.running = true; t.steps.append(s2) }
      if toolName.lowercased().contains("browser") {
        let hint = (args["target"] as? String) ?? (args["url"] as? String) ?? ""
        NotificationCenter.default.post(name: .browserFocusTarget, object: nil, userInfo: ["hint": hint])
      }
    case "tool_execution_end":
      flushStreamDeltas()
      let id = e["toolCallId"] as? String ?? ""
      let res = Store.cap(Store.text(of: (e["result"] as? [String: Any]) ?? [:]), limit: 24_000)
      mutateTurn { t in
        if let i = t.steps.firstIndex(where: { $0.id == id }) {
          t.steps[i].running = false
          t.steps[i].detail = res
          t.steps[i].isError = e["isError"] as? Bool ?? false
        }
      }
    case "agent_settled":
      flushStreamDeltas()
      working = false
      mutateTurn { $0.working = false; $0.end = Date() }
      if let cur = current {
        cacheItems(items, for: cur.path, date: Date())
      }
      loadThreads()
      pi.send(["type": "get_state"]) { [weak self] r in
        if let d = r["data"] as? [String: Any], let f = d["sessionFile"] as? String, let self {
          if let found = self.threads.first(where: { $0.path == f }) {
            self.current = found
            self.cacheItems(self.items, for: found.path, date: found.date)
          }
        }
      }
      scheduleMemoryTrim()
    case "session_info_changed": loadThreads()
    case "thinking_level_changed": if let l = e["level"] as? String { thinking = l }
    default: break
    }
  }
}

// ---------- ressources du Mac (@Observable, hors thread principal) ----------
@Observable @MainActor final class SysStats {
  var cpu = 0.0
  var memUsed = 0.0
  var memTotal = 0.0
  var diskUsed = 0.0
  var diskTotal = 0.0

  @ObservationIgnored private let q = DispatchQueue(label: "local.q3code.sysstats", qos: .utility)
  @ObservationIgnored private var prev: (UInt64, UInt64)?

  init() {
    tick()
    Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.tick() }
    }
  }

  func tick() {
    let prevSnap = prev
    q.async { [weak self] in
      var nextCpu = 0.0
      var nextPrev = prevSnap
      var info = host_cpu_load_info()
      var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
      let r = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
      }
      if r == KERN_SUCCESS {
        let t = info.cpu_ticks
        let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3)
        let all = busy + UInt64(t.2)
        if let p = prevSnap, all > p.1 { nextCpu = Double(busy - p.0) / Double(all - p.1) }
        nextPrev = (busy, all)
      }

      var vm = vm_statistics64()
      var c2 = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
      let r2 = withUnsafeMutablePointer(to: &vm) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(c2)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &c2) }
      }
      let gib = 1_073_741_824.0
      let page = Double(vm_kernel_page_size)
      let mTotal = Double(ProcessInfo.processInfo.physicalMemory) / gib
      var mUsed = 0.0
      if r2 == KERN_SUCCESS {
        mUsed = (Double(vm.active_count) + Double(vm.wire_count) + Double(vm.compressor_page_count)) * page / gib
      }

      var dTotal = 0.0
      var dUsed = 0.0
      if let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
        dTotal = Double(v.volumeTotalCapacity ?? 0) / 1e9
        dUsed = dTotal - Double(v.volumeAvailableCapacityForImportantUsage ?? 0) / 1e9
      }

      DispatchQueue.main.async {
        guard let self else { return }
        self.prev = nextPrev
        if abs(self.cpu - nextCpu) >= 0.01 { self.cpu = nextCpu }
        if abs(self.memUsed - mUsed) >= 0.08 { self.memUsed = mUsed }
        if abs(self.memTotal - mTotal) >= 0.1 { self.memTotal = mTotal }
        if abs(self.diskUsed - dUsed) >= 0.5 { self.diskUsed = dUsed }
        if abs(self.diskTotal - dTotal) >= 0.5 { self.diskTotal = dTotal }
      }
    }
  }
}
