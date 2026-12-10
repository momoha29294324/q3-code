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
  var kv: String = Store.storedKv()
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

  // ---------- Un seul Pi ; le fil où il travaille peut être différent du fil affiché ----------
  // Ouvrir un fil ne touche JAMAIS à Pi : c'est une simple lecture du fichier de session.
  // Pi ne change de fil (switch_session, new_session ou relance dans un autre dossier) qu'au moment
  // d'envoyer un message, quand il est libre. Ainsi, naviguer pendant que Qwen travaille ne coupe rien.
  var livePath: String? = nil   // fichier de session du fil où Pi travaille (nil tant que Pi ne l'a pas créé)
  var liveTitle = ""            // titre de ce fil, pour le bandeau « Qwen travaille sur… »
  var liveShown = true          // true = le fil affiché est celui où Pi travaille (ses événements vont dans items)
  var viewID = 0                // change à chaque changement de fil affiché
  private struct Parked {
    var items: [Item] = []
    var context = 0
    var cwd = ""
  }
  // Le fil en cours, mis de côté pendant qu'on en lit un autre ; Pi continue d'y écrire.
  @ObservationIgnored private var parked = Parked()
  @ObservationIgnored private var liveThinking = "high"
  @ObservationIgnored private var piCwd = NSHomeDirectory() + "/Documents"
  @ObservationIgnored private var piSession: String? = nil   // fil chargé dans Pi (nil = session neuve ou inconnue)
  @ObservationIgnored private var piFresh = true              // Pi est sur une session neuve et vide
  @ObservationIgnored private var piModelProvider: String? = nil  // fournisseur Pi actuel (nil = inconnu, à redemander)
  @ObservationIgnored private var piAlive = false             // false après un arrêt de Pi : relancé au prochain envoi
  @ObservationIgnored private var compacting = false          // Pi compacte le fil en cours (working est vrai aussi)
  // Run dont le message n'est pas encore parti vers Pi (Qwen démarre, ou Pi se prépare) : « Arrêter » l'annule.
  @ObservationIgnored private var runSeq = 0
  @ObservationIgnored private var pendingRun: Int? = nil
  @ObservationIgnored private var serverWaiters: [(Bool) -> Void] = []

  let monitor = QwenMonitor()
  @ObservationIgnored let autoSettleDays = 3.0
  @ObservationIgnored let vmPi = "limactl list --format '{{.Status}}' qwen-sandbox 2>/dev/null | grep -q Running || limactl start qwen-sandbox --tty=false >/dev/null 2>&1; exec limactl shell qwen-sandbox -- sudo -u agent -H bash -lc 'cd ~/projets && exec ~/.local/bin/pi --mode rpc'"
  @ObservationIgnored var turnStart = Date()
  @ObservationIgnored let pi = PiProcess()
  @ObservationIgnored private let ioQueue = DispatchQueue(label: "local.q3code.threads", qos: .userInitiated)
  @ObservationIgnored private var toastWork: DispatchWorkItem?
  @ObservationIgnored private var itemsCache: [String: (date: Date, session: LoadedSession)] = [:]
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
      guard let self else { return }
      if self.working && !self.compacting {
        self.flushStreamDeltas()
        self.mutateTurn { $0.working = false; $0.end = Date() }
      }
      self.endRun()
      self.piSession = nil
      self.piFresh = false
      self.piAlive = false
      self.piError = err.isEmpty ? "Pi s'est arrêté." : err
    }
    loadThreads()
    startPi(cwd: cwd, readThinking: true)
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
    if startFreshThread { showDraft(cwd: target) }
  }

  func startThreadInProject(_ p: String) {
    if isAbli { newThread(); return }
    let isNoProject = p.isEmpty
    let target = isNoProject ? NSHomeDirectory() + "/Documents" : p
    if !isNoProject { addProject(target) }
    showDraft(cwd: target)
  }

  // Affiche un fil neuf (brouillon) sans toucher à Pi : il sera préparé au premier envoi.
  private func showDraft(cwd target: String) {
    parkLiveIfShown()
    current = nil
    loadingThread = false
    items = []
    contextUsed = 0
    if !isAbli { cwd = target }
    viewID &+= 1
  }

  func isSettled(_ t: ThreadInfo) -> Bool {
    if working && livePath == t.path { return false }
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
        if self.livePath == t.path { self.liveTitle = name }
        self.showToast("Fil renommé")
      }
    }
    // Le fil est déjà chargé dans Pi (y compris le fil en cours) : on renomme directement.
    if t.path == piSession { apply(); return }
    // Sinon il faudrait faire changer Pi de fil, ce qui couperait son travail.
    if working { showToast("Qwen travaille : renomme ce fil quand il aura fini"); return }
    preparePi(for: t, cwd: t.cwd, thinking: nil, syncModel: false) { [weak self] ok, err in
      if ok { apply() } else { self?.showToast(err) }
    }
  }

  // ---------- modèle / serveur Qwen ----------
  func setMode(_ m: String) {
    guard m != mode else { return }
    // Changer de modèle relance Pi : interdit pendant qu'il travaille.
    if working { showToast("Qwen travaille — arrête-le avant de changer de modèle"); return }
    mode = m
    current = nil; loadingThread = false; items = []; threads = []; contextUsed = 0
    livePath = nil
    viewID &+= 1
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
    // Un démarrage est déjà en cours : on l'attend. Jamais deux chargements de Qwen en même temps (RAM).
    if starting { serverWaiters.append(done); return }
    starting = true
    serverError = nil
    var env = "QWEN4_VISION=\(vision ? 1 : 0) QWEN4_CTX=\(ctx) QWEN4_KV=\(kv)"
    if isAbli {
      env += " QWEN4_MODEL_DIR=$HOME/llm-models/splash-1.8.0/model-abli-heretic-gsq QWEN4_MODEL_NAME=local/qwen4-splash-abli-heretic-gsq"
    }
    Store.shell("services-pause >/dev/null 2>&1; \(env) $HOME/llm-models/qwen4-serve.sh 128k") { [weak self] code, out in
      guard let self else { return }
      self.starting = false
      let waiters = self.serverWaiters
      self.serverWaiters.removeAll()
      if code == 0 {
        self.monitor.fetchModels()
        done(true)
        // Ceux qui attendaient revérifient (la config a pu changer entre-temps) : au pire un 2e démarrage, à la suite.
        for w in waiters { self.ensureServer(w) }
      } else {
        self.serverError = String(out.suffix(800))
        done(false)
        for w in waiters { w(false) }
      }
    }
  }

  func stopServer() {
    Store.shell("qwen4-stop; services-reprise >/dev/null 2>&1") { [weak self] _, _ in
      self?.showToast("Serveur Qwen arrêté")
    }
  }

  // ---------- fils (sessions Pi) ----------
  func loadThreads(then: (() -> Void)? = nil) {
    if isAbli { loadVMThreads(then: then); return }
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
        then?()
      }
    }
  }

  func loadVMThreads(then: (() -> Void)? = nil) {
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
      then?()
    }
  }

  // Comme shell(), mais ne garde que la sortie standard (les avertissements de limactl vont ailleurs).
  static func shellData(_ cmd: String, done: @escaping (Int32, Data) -> Void) {
    let p = Process()
    let out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-lc", "export PATH=$HOME/.local/bin:/opt/homebrew/bin:$PATH; " + cmd]
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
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
      let d = buf.get()
      DispatchQueue.main.async { done(pr.terminationStatus, d) }
    }
    do { try p.run() } catch {
      out.fileHandleForReading.readabilityHandler = nil
      done(-1, Data())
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
    case assistant(thoughts: [String], texts: [String], calls: [Step], ts: Date, ctx: Int)
    case toolResult(id: String, detail: String, isError: Bool)
  }

  // Un fil lu sur le disque : ses éléments et le contexte utilisé au dernier appel.
  struct LoadedSession {
    var items: [Item]
    var context: Int
  }

  // Lecture mappée + streaming ligne par ligne : zéro pic Malloc Large, autoreleasepool sur chaque ligne.
  nonisolated static func loadLocalSession(at path: String) -> LoadedSession? {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return nil }
    return parseSession(data)
  }

  // Lecture seule du fichier JSONL d'une session Pi (Pi peut être en train d'y ajouter des lignes :
  // une dernière ligne incomplète est simplement ignorée).
  nonisolated static func parseSession(_ data: Data) -> LoadedSession? {
    defer { malloc_zone_pressure_relief(nil, 0) }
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
                      // Réflexion complète (pas de coupe à 32 000 caractères) : l'affichage la découpe déjà par morceaux.
                      if let s = b["thinking"] as? String, !s.isEmpty { thoughts.append(s) }
                    case "text":
                      if let s = b["text"] as? String, !s.isEmpty { texts.append(s) }
                    case "toolCall":
                      let cid = b["id"] as? String ?? UUID().uuidString
                      calls.append(Store.toolStep(id: cid, name: b["name"] as? String ?? "tool", args: b["arguments"] as? [String: Any] ?? [:], time: ts))
                    default: break
                    }
                  }
                  let u = m["usage"] as? [String: Any]
                  let ctx = (u?["input"] as? Int ?? 0) + (u?["cacheRead"] as? Int ?? 0)
                  compact = .assistant(thoughts: thoughts, texts: texts, calls: calls, ts: ts, ctx: ctx)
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
    var context = 0
    func flush() { if var t = turn { t.working = false; items.append(.turn(t)); turn = nil } }
    for m in active {
      switch m {
      case .user(let txt, let imgs, let ts):
        flush()
        items.append(.user(UUID(), txt, imgs, ts))
      case .assistant(let thoughts, let texts, let calls, let ts, let ctx):
        if ctx > 0 { context = ctx }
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
    return LoadedSession(items: items, context: context)
  }

  private func cacheSession(_ built: LoadedSession, for path: String, date: Date) {
    // Ne garde pas en cache les très gros fils (> 60 messages) : leur lecture disque mappée ne prend que ~3 ms.
    guard built.items.count <= 60 else {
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

  // Cache KV par défaut : nvfp4 (4 bits). Migration unique : l'ancien défaut int8 enregistré est remplacé une fois.
  static func storedKv() -> String {
    let d = UserDefaults.standard
    if !d.bool(forKey: "kvDefaultNvfp4") {
      d.set("nvfp4", forKey: "kv")
      d.set(true, forKey: "kvDefaultNvfp4")
    }
    return d.string(forKey: "kv") ?? "nvfp4"
  }

  // Fournisseur Pi (models.json) selon le contexte choisi : 256K, 128K, sinon 64K (32K n'a pas de fournisseur propre).
  static func piProvider(forCtx c: Int) -> String {
    c >= 262144 ? "qwen4-256k" : (c >= 131072 ? "qwen4-128k" : "qwen4-64k")
  }

  // Pi garde son modèle par processus et par fil : on le met sur le fournisseur du contexte choisi.
  // ATTENTION : Pi traite ses commandes RPC EN PARALLÈLE (il n'attend pas la fin de l'une pour lire la suivante),
  // et juste après son lancement sa liste de modèles est encore vide (« Model not found »). On attend donc
  // la réponse avant de continuer (then), et on réessaie quelques fois pendant le démarrage de Pi.
  // Sans ça, le message partait sur le profil 128K et Pi compactait vers 115K tokens même en 256K.
  private func syncPiModel(attempt: Int = 0, then: @escaping () -> Void) {
    let wanted = Store.piProvider(forCtx: ctx)
    guard !isAbli, piModelProvider != wanted else { then(); return }
    pi.send(["type": "set_model", "provider": wanted, "modelId": "qwen4"]) { [weak self] r in
      guard let self else { return }
      if r["success"] as? Bool == true {
        self.piModelProvider = wanted
        self.refreshState()
        then()
      } else if attempt < 8 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
          self?.syncPiModel(attempt: attempt + 1, then: then)
        }
      } else {
        self.showToast("Pi n'a pas pu passer sur \(wanted) : \(r["error"] as? String ?? "erreur")")
        then()
      }
    }
  }

  // (Re)lance l'unique Pi dans un dossier. Ne change pas le fil affiché.
  // readThinking : reprendre le niveau de réflexion par défaut de Pi (seulement au lancement de l'appli).
  func startPi(cwd: String, readThinking: Bool = false) {
    piCwd = cwd
    piSession = nil
    piFresh = true
    piAlive = true
    piModelProvider = nil
    piError = nil
    pi.start(cwd: cwd, command: isAbli ? vmPi : "exec pi --mode rpc")
    refreshState(readThinking: readThinking)
  }

  func refreshState(readThinking: Bool = false) {
    pi.send(["type": "get_state"]) { [weak self] r in
      guard let self, let d = r["data"] as? [String: Any] else { return }
      if let m = d["model"] as? [String: Any] {
        self.modelName = (m["name"] as? String) ?? (m["id"] as? String) ?? "Qwen4"
        if let cw = m["contextWindow"] as? Int { self.contextMax = cw }
        if let p = m["provider"] as? String { self.piModelProvider = p }
      }
      if readThinking, let t = d["thinkingLevel"] as? String { self.thinking = t }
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

  // `thinking` = le choix de l'utilisateur (le sélecteur). Il n'est jamais changé par la navigation et c'est
  // toujours lui qui est appliqué : au prochain envoi (preparePi), ou au run en cours quand on le regarde.
  // Ainsi l'effort affiché est l'effort réel (important pour les benchs).
  func setThinking(_ l: String) {
    thinking = l
    if working && liveShown { applyThinkingToLiveRun() }
  }

  // Applique le choix du sélecteur au run en cours (appelé quand on le regarde).
  private func applyThinkingToLiveRun() {
    guard working, !compacting, thinking != liveThinking else { return }
    liveThinking = thinking
    // Message pas encore parti : preparePi appliquera liveThinking juste avant l'envoi
    // (Pi est peut-être encore sur un autre fil, on ne lui envoie rien maintenant).
    if pendingRun == nil { pi.send(["type": "set_thinking_level", "level": thinking]) }
  }

  func newThread(cwd newCwd: String? = nil) {
    showDraft(cwd: newCwd ?? cwd)
  }

  // Ouvrir un fil = LECTURE SEULE de son fichier de session. Ne touche jamais à Pi.
  func open(_ t: ThreadInfo) {
    // Retour au fil où Qwen travaille : on reprend l'affichage en direct.
    if working, let lp = livePath, t.path == lp {
      if liveShown { if current?.path != t.path { current = t }; return }
      unparkLive(t)
      return
    }
    guard current?.path != t.path || (items.isEmpty && !loadingThread) else { return }
    parkLiveIfShown()
    flushStreamDeltas()
    MDCache.shared.purge()
    current = t
    if !isAbli && !t.cwd.isEmpty { cwd = t.cwd }
    viewID &+= 1
    loadReadOnly(t)
  }

  private func loadReadOnly(_ t: ThreadInfo) {
    let targetPath = t.path
    // Cache mémoire borné (0 ms)
    if let cached = itemsCache[targetPath], cached.date == t.date {
      items = cached.session.items
      contextUsed = cached.session.context
      loadingThread = false
      scheduleMemoryTrim()
      return
    }
    items = []
    contextUsed = 0
    loadingThread = true
    let finish: (LoadedSession?) -> Void = { [weak self] built in
      guard let self, self.current?.path == targetPath else { return }
      self.loadingThread = false
      if let built {
        self.cacheSession(built, for: targetPath, date: t.date)
        self.items = built.items
        self.contextUsed = built.context
      }
      self.scheduleMemoryTrim()
    }
    if isAbli {
      // Le fichier est dans la VM : simple lecture (cat), le chemin passe en base64 pour éviter tout souci de guillemets.
      let b64 = Data(targetPath.utf8).base64EncodedString()
      Store.shellData("limactl shell qwen-sandbox -- sudo -u agent -H bash -c 'cat \"$(echo \(b64) | base64 -d)\"'") { [weak self] code, data in
        guard let self else { return }
        self.ioQueue.async {
          let built = code == 0 ? Store.parseSession(data) : nil
          DispatchQueue.main.async { finish(built) }
        }
      }
    } else {
      ioQueue.async {
        let built = Store.loadLocalSession(at: targetPath)
        DispatchQueue.main.async { finish(built) }
      }
    }
  }

  // Avant d'afficher un autre fil : si Pi travaille, on met de côté le fil en cours (Pi continue d'y écrire).
  // Dans tous les cas, le fil affiché ne reçoit plus les événements de Pi jusqu'au prochain envoi.
  private func parkLiveIfShown() {
    guard liveShown else { return }
    if working {
      flushStreamDeltas()
      parked = Parked(items: items, context: contextUsed, cwd: cwd)
    }
    liveShown = false
  }

  private func unparkLive(_ t: ThreadInfo?) {
    current = t
    items = parked.items
    contextUsed = parked.context
    if !isAbli { cwd = parked.cwd }
    parked = Parked()
    liveShown = true
    loadingThread = false
    viewID &+= 1
    streamTick &+= 1
    // Le sélecteur garde le choix de l'utilisateur ; s'il l'a changé ailleurs, on l'applique au run maintenant.
    applyThinkingToLiveRun()
  }

  // Bouton « Voir » du bandeau : revenir au fil où Qwen travaille.
  func showLiveThread() {
    guard working, !liveShown else { return }
    unparkLive(livePath.flatMap { p in threads.first { $0.path == p } })
  }

  // Fin du run (normal, échec ou Pi arrêté). Le fil mis de côté est abandonné : le fichier de session fait foi.
  private func endRun() {
    working = false
    compacting = false
    pendingRun = nil
    parked = Parked()
  }

  // Prépare l'unique Pi pour envoyer dans `target` (nil = nouveau fil dans `targetCwd`).
  // À n'appeler que quand Pi est libre : switch_session / new_session coupent un travail en cours.
  // syncModel : false pour un simple renommage (inutile de changer le modèle du fil pour ça).
  private func preparePi(for target: ThreadInfo?, cwd targetCwd: String, thinking level: String?, syncModel: Bool = true, _ done: @escaping (Bool, String) -> Void) {
    // Pi s'est arrêté (plantage…) : on le relance d'abord, sinon les commandes partiraient dans le vide
    // et le fil resterait bloqué en « Working ».
    if !piAlive {
      startPi(cwd: target.flatMap { $0.cwd.isEmpty ? nil : $0.cwd } ?? targetCwd)
    }
    // Modèle puis niveau de réflexion, chacun confirmé par Pi AVANT d'envoyer le message
    // (Pi exécute ses commandes en parallèle : sans attente, le message peut partir avant).
    let finish: (Bool, String) -> Void = { [weak self] ok, err in
      guard ok, let self else { done(ok, err); return }
      let applyThinking = { [weak self] in
        guard let self, let level else { done(true, ""); return }
        self.pi.send(["type": "set_thinking_level", "level": level]) { _ in done(true, "") }
      }
      if syncModel { self.syncPiModel(then: applyThinking) } else { applyThinking() }
    }
    let replyOK: ([String: Any]) -> (Bool, String) = { r in
      if r["success"] as? Bool == false { return (false, r["error"] as? String ?? "Pi a refusé la commande") }
      if (r["data"] as? [String: Any])?["cancelled"] as? Bool == true { return (false, "Changement de fil annulé par une extension de Pi") }
      return (true, "")
    }
    if let t = target {
      if piSession == t.path { finish(true, ""); return }
      if !isAbli && !t.cwd.isEmpty && t.cwd != piCwd { startPi(cwd: t.cwd) }
      pi.send(["type": "switch_session", "sessionPath": t.path]) { [weak self] r in
        let (ok, err) = replyOK(r)
        if ok, let self { self.piSession = t.path; self.piFresh = false; self.piModelProvider = nil }
        finish(ok, err)
      }
    } else {
      if !isAbli && targetCwd != piCwd { startPi(cwd: targetCwd); finish(true, ""); return }
      if piFresh { finish(true, ""); return }
      pi.send(["type": "new_session"]) { [weak self] r in
        let (ok, err) = replyOK(r)
        if ok, let self { self.piSession = nil; self.piFresh = true }
        finish(ok, err)
      }
    }
  }

  // Après le départ d'un run : apprend le fichier de session (indispensable pour un fil neuf) et l'affiche dans la liste.
  private func learnLiveSession(attempt: Int = 0) {
    pi.send(["type": "get_state"]) { [weak self] r in
      guard let self, self.working, let d = r["data"] as? [String: Any], let f = d["sessionFile"] as? String else { return }
      self.piSession = f
      if self.livePath == nil { self.livePath = f }
      self.loadThreads { [weak self] in
        guard let self else { return }
        if let found = self.threads.first(where: { $0.path == f }) {
          if self.working && self.liveShown && self.current == nil { self.current = found }
          if self.liveTitle.isEmpty || self.current?.path == f { self.liveTitle = found.title }
        } else if attempt < 3 && self.working {
          // Pi n'a peut-être pas encore écrit le fichier : on réessaie un peu plus tard.
          DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 + Double(attempt)) { [weak self] in
            self?.learnLiveSession(attempt: attempt + 1)
          }
        }
      }
    }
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
  // Renvoie false si le message n'est pas parti (la zone de saisie garde alors le texte).
  @discardableResult
  func send(_ text: String, attachments: [Attachment] = []) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty || !attachments.isEmpty else { return false }

    // Un seul Pi : tant qu'il travaille sur un autre fil, rien ne part d'ici — ni message, ni commande « / »
    // (/stop arrêterait Qwen en plein travail). Seul /new reste permis : il ouvre juste un fil neuf.
    if working && !liveShown && !(attachments.isEmpty && trimmed == "/new") {
      showToast("Qwen travaille sur un autre fil — attends ou arrête-le")
      return false
    }
    // Pendant /compact, Pi est occupé : rien ne part, pas même dans ce fil.
    if compacting && !(attachments.isEmpty && trimmed == "/new") {
      showToast("Compactage en cours — attends la fin ou arrête-le")
      return false
    }

    if attachments.isEmpty {
      if trimmed == "/new" { openNewThreadModal(); return true }
      if trimmed == "/stop" { stopServer(); return true }
      if trimmed == "/vision" { setVision(!vision); showToast(vision ? "Vision activée" : "Vision désactivée"); return true }
      if trimmed == "/compact" { compactCurrent(); return true }
      if trimmed.hasPrefix("/rename ") {
        let newTitle = String(trimmed.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
        if let cur = current, !newTitle.isEmpty { rename(cur, to: newTitle) }
        else { showToast("Ouvre un fil avant de le renommer") }
        return true
      }
    }

    if loadingThread {
      showToast("Le fil est encore en cours de chargement")
      return false
    }
    // Le premier message n'est pas encore parti (Qwen démarre) : Pi ne peut rien recevoir de plus pour l'instant.
    // On refuse plutôt que de perdre le message ; le texte reste dans la zone de saisie.
    if pendingRun != nil {
      showToast("Qwen démarre — envoie ce message quand il aura commencé à répondre")
      return false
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
      // Fil en cours affiché : le message est glissé à Qwen (steer), comme avant.
      cmd["streamingBehavior"] = "steer"
      pi.send(cmd) { [weak self] r in
        if r["success"] as? Bool == false {
          self?.showToast("Message non transmis à Qwen : " + (r["error"] as? String ?? "erreur"))
        }
      }
      return true
    }

    // Le fil visé est figé maintenant : même si l'on change de fil pendant le démarrage de Qwen,
    // c'est bien dans CE fil que Pi enverra le message.
    let target = current
    let targetCwd = cwd
    livePath = target?.path
    liveTitle = target?.title ?? String(fullMessage.prefix(80)).replacingOccurrences(of: "\n", with: " ")
    liveThinking = thinking
    liveShown = true
    parked = Parked()
    items.append(.turn(Turn()))
    working = true
    turnStart = Date()
    runSeq &+= 1
    let run = runSeq
    pendingRun = run

    let go = { [weak self] in
      // Annulé par « Arrêter » pendant le démarrage de Qwen : on n'envoie rien.
      guard let self, self.pendingRun == run else { return }
      self.preparePi(for: target, cwd: targetCwd, thinking: self.liveThinking) { [weak self] ok, err in
        // Annulé pendant que Pi se préparait.
        guard let self, self.pendingRun == run else { return }
        guard ok else {
          self.mutateTurn { $0.working = false; $0.end = Date(); $0.answer = "⚠️ " + err }
          self.endRun()
          return
        }
        // Le message part maintenant : à partir d'ici, « Arrêter » passe par abort.
        self.pendingRun = nil
        self.piFresh = false
        self.pi.send(cmd) { [weak self] r in
          guard let self else { return }
          if r["success"] as? Bool == false {
            self.mutateTurn { $0.working = false; $0.answer = "⚠️ " + (r["error"] as? String ?? "erreur") }
            self.endRun()
          } else if let d = r["data"] as? [String: Any], d["disposition"] as? String == "handled" {
            self.mutateTurn { $0.working = false; $0.end = Date() }
            self.endRun()
          } else {
            self.learnLiveSession()
          }
        }
      }
    }

    if serverMatches { go(); return true }
    let label = (isAbli ? "Qwen4 abliterated" : "Qwen4") + " · " + configLabel
    mutateTurn { $0.steps.append(Step(id: "server", kind: "server", verb: "Starting", title: "\(label)…", running: true)) }
    let t0 = Date()
    ensureServer { [weak self] ok in
      // Annulé pendant le démarrage : le tour a déjà été clos par stop(), on n'y touche plus.
      guard let self, self.pendingRun == run else { return }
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
      else { self.mutateTurn { $0.working = false; $0.end = Date() }; self.endRun() }
    }
    return true
  }

  private func compactCurrent() {
    if working { showToast("Qwen travaille — compacte quand il aura fini"); return }
    if loadingThread { showToast("Le fil est encore en cours de chargement"); return }
    guard let t = current else { showToast("Ouvre un fil avant de le compacter"); return }
    // Pi est occupé pendant toute la compaction : mêmes règles que pendant un run
    // (navigation libre, rien d'autre ne part, « Arrêter » l'interrompt).
    livePath = t.path
    liveTitle = t.title
    liveShown = true
    parked = Parked()
    compacting = true
    working = true
    showToast("Compactage en cours…")
    let finish: (Bool, String) -> Void = { [weak self] ok, msg in
      guard let self, self.compacting else { return }
      let shown = self.liveShown && self.current?.path == t.path
      self.endRun()
      self.showToast(msg)
      // Relit le fil depuis le disque s'il est affiché (le résumé de compaction y a été ajouté).
      if ok && shown {
        self.itemsCache.removeValue(forKey: t.path)
        self.loadReadOnly(t)
      }
    }
    preparePi(for: t, cwd: t.cwd, thinking: nil) { [weak self] ok, err in
      guard let self else { return }
      guard ok else { finish(false, err); return }
      self.pi.send(["type": "compact"]) { r in
        if r["success"] as? Bool == false {
          finish(false, "Compactage non fait : " + (r["error"] as? String ?? "erreur"))
        } else {
          finish(true, "Contexte compacté")
        }
      }
    }
  }

  // Arrête le travail en cours, quel que soit le fil affiché.
  func stop() {
    if pendingRun != nil {
      // Le message n'est pas encore parti (Qwen démarre ou Pi se prépare) : on annule l'envoi.
      // Le chargement de Qwen continue : le serveur sera prêt pour le prochain message.
      pendingRun = nil
      mutateTurn { t in
        if let i = t.steps.firstIndex(where: { $0.id == "server" && $0.running }) {
          t.steps[i].running = false
          t.steps[i].verb = "Cancelled"
          t.steps[i].title = "Envoi annulé — Qwen finit de démarrer en arrière-plan"
        }
        t.working = false
        t.end = Date()
        if t.answer.isEmpty { t.answer = "Arrêté avant l'envoi : ce message n'a pas été transmis à Qwen." }
      }
      endRun()
      showToast("Envoi annulé")
      return
    }
    pi.send(["type": "clear_queue"]) { [weak self] _ in
      self?.pi.send(["type": "abort"])
    }
  }

  // Modifie le dernier tour du fil en cours : celui affiché, ou celui mis de côté si l'on regarde un autre fil.
  func mutateTurn(_ f: (inout Turn) -> Void) {
    if liveShown {
      if Store.mutateLastTurn(&items, f) { streamTick &+= 1 }
    } else {
      _ = Store.mutateLastTurn(&parked.items, f)
    }
  }

  private static func mutateLastTurn(_ arr: inout [Item], _ f: (inout Turn) -> Void) -> Bool {
    guard let i = arr.lastIndex(where: { if case .turn = $0 { return true } else { return false } }),
          case .turn(var t) = arr[i] else { return false }
    f(&t)
    arr[i] = .turn(t)
    return true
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
        if inp + cr > 0 {
          if liveShown { if contextUsed != inp + cr { contextUsed = inp + cr } }
          else { parked.context = inp + cr }
        }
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
      // Une compaction n'est pas un run : sa fin arrive par la réponse à « compact », pas ici.
      if compacting { return }
      flushStreamDeltas()
      if working { mutateTurn { $0.working = false; $0.end = Date() } }
      let shownAtEnd = working && liveShown
      let vid = viewID
      endRun()
      // Pi reste sur ce fil : on note son fichier, et si on le regarde encore (fil neuf), on lui donne son titre.
      pi.send(["type": "get_state"]) { [weak self] r in
        guard let self, let d = r["data"] as? [String: Any], let f = d["sessionFile"] as? String else { self?.loadThreads(); return }
        self.piSession = f
        if self.livePath == nil { self.livePath = f }
        self.loadThreads { [weak self] in
          guard let self, shownAtEnd, self.viewID == vid, self.current == nil,
                let found = self.threads.first(where: { $0.path == f }) else { return }
          self.current = found
        }
      }
      scheduleMemoryTrim()
    case "session_info_changed": loadThreads()
    case "thinking_level_changed":
      // Niveau réellement appliqué par Pi au run (il peut ramener un niveau non supporté au plus proche).
      // Hors run, on l'ignore : le sélecteur garde le choix de l'utilisateur, appliqué au prochain envoi.
      if let l = e["level"] as? String, working {
        liveThinking = l
        if liveShown { thinking = l }
      }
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
