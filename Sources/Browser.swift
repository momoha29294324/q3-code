import SwiftUI
import AppKit
import ImageIO
import Observation

struct BrowserTab: Identifiable, Equatable {
  let id: String
  var title: String
  var url: String

  var shortLabel: String {
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if !t.isEmpty && t != "about:blank" { return t }
    if let u = URL(string: url), let h = u.host, !h.isEmpty {
      let path = u.path.isEmpty || u.path == "/" ? "" : u.path
      return h + path
    }
    return url.isEmpty ? "Nouvel onglet" : url
  }
}

// Vue en direct du Chrome distant (CDP 127.0.0.1:9333 via tunnel SSH).
// - Vue passive : ne change jamais la taille de l'onglet de l'agent ; l'image est ajustée au panneau
// - Sélecteur d'onglets + suivi automatique de l'onglet ouvert par les outils navigateur de Pi.
@Observable @MainActor final class RemoteBrowser {
  var frame: NSImage?
  var url = ""
  var status = "Connexion au navigateur distant…"
  var active = false
  var tabs: [BrowserTab] = []
  var activeTargetId: String? = nil

  @ObservationIgnored private var ws: URLSessionWebSocketTask?
  @ObservationIgnored private var n = 0
  @ObservationIgnored private var session: String?
  @ObservationIgnored private var callbacks: [Int: ([String: Any]) -> Void] = [:]
  @ObservationIgnored private var viewportSize: CGSize = CGSize(width: 720, height: 780)
  @ObservationIgnored private var lastAppliedViewport: CGSize = .zero
  @ObservationIgnored private var resizeWork: DispatchWorkItem?
  @ObservationIgnored private var piAutoSwitchUntil: Date = .distantPast
  @ObservationIgnored private var piHintTokens: [String] = []
  @ObservationIgnored private let decodeQueue = DispatchQueue(label: "local.q3code.cdp.decode", qos: .userInitiated)
  @ObservationIgnored private var decodeBusy = false
  @ObservationIgnored private var lastFrameAt: Date = .distantPast
  @ObservationIgnored private var pendingFrame: String? = nil
  @ObservationIgnored private var frameTimer: DispatchWorkItem?
  @ObservationIgnored private let urlSession: URLSession = {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.urlCache = nil
    return URLSession(configuration: cfg)
  }()

  private static let portMap: [String: String] = [
    "8765": "18765", "3000": "18730", "5173": "18751",
    "8080": "18780", "8000": "18781", "4321": "18743",
  ]

  func start() {
    guard !active else { return }
    active = true
    status = "Connexion au navigateur distant…"
    var req = URLRequest(url: URL(string: "http://127.0.0.1:9333/json/version")!)
    req.timeoutInterval = 2
    urlSession.dataTask(with: req) { [weak self] data, _, _ in
      DispatchQueue.main.async {
        guard let self else { return }
        guard let data,
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let s = j["webSocketDebuggerUrl"] as? String,
              let u = URL(string: s) else {
          self.status = "Navigateur CDP injoignable sur 127.0.0.1:9333"
          self.active = false
          return
        }
        self.ws = self.urlSession.webSocketTask(with: u)
        self.ws?.maximumMessageSize = 32 << 20
        self.ws?.resume()
        self.receive()
        self.status = "Connecté"
        self.send("Target.setDiscoverTargets", ["discover": true])
        self.refreshTargets(autoPick: true)
      }
    }.resume()
  }

  // Images du flux : une seule décodée à la fois, au plus ~8 par seconde, et toujours la plus récente.
  // Une image sautée n'est jamais perdue pour de bon : la dernière reçue est affichée dès que possible
  // (sinon, si la page s'arrête de bouger, le panneau resterait sur une image périmée).
  // Le JPEG est vraiment décodé en arrière-plan (NSImage(data:) ne décode qu'au dessin, sur le fil principal).
  private func scheduleFrame() {
    guard pendingFrame != nil, !decodeBusy, frameTimer == nil else { return }
    let wait = 0.12 - Date().timeIntervalSince(lastFrameAt)
    if wait > 0 {
      let w = DispatchWorkItem { [weak self] in
        guard let self else { return }
        self.frameTimer = nil
        self.scheduleFrame()
      }
      frameTimer = w
      DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: w)
      return
    }
    guard let b64 = pendingFrame else { return }
    pendingFrame = nil
    decodeBusy = true
    lastFrameAt = Date()
    decodeQueue.async { [weak self] in
      let img = RemoteBrowser.decodeFrame(b64)
      DispatchQueue.main.async {
        guard let self else { return }
        self.decodeBusy = false
        if self.active, let img { self.frame = img }
        self.scheduleFrame()
      }
    }
  }

  nonisolated static func decodeFrame(_ b64: String) -> NSImage? {
    guard let d = Data(base64Encoded: b64),
          let src = CGImageSourceCreateWithData(d as CFData, nil),
          let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
  }

  func stop() {
    resizeWork?.cancel()
    frameTimer?.cancel()
    frameTimer = nil
    pendingFrame = nil
    active = false
    ws?.cancel(with: .goingAway, reason: nil)
    ws = nil
    session = nil
    activeTargetId = nil
    lastAppliedViewport = .zero
    callbacks.removeAll()
  }

  func reconnect() {
    stop()
    start()
  }

  func updateViewport(_ size: CGSize) {
    let w = max(320, floor(size.width))
    let h = max(240, floor(size.height))
    guard abs(w - viewportSize.width) >= 4 || abs(h - viewportSize.height) >= 4 else { return }
    viewportSize = CGSize(width: w, height: h)
    resizeWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      self?.applyViewportToCurrentSession()
    }
    resizeWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
  }

  func navigate(_ s: String) {
    var u = s.trimmingCharacters(in: .whitespaces)
    guard !u.isEmpty else { return }
    if !u.contains("://") { u = "http://" + u }
    if let session { send("Page.navigate", ["url": u], session: session) }
  }

  func newTab() {
    send("Target.createTarget", ["url": "about:blank"]) { [weak self] r in
      if let id = (r["result"] as? [String: Any])?["targetId"] as? String {
        self?.attach(id, url: "about:blank")
      }
    }
  }

  func closeTab(_ id: String) {
    send("Target.closeTarget", ["targetId": id])
  }

  func selectTab(_ tab: BrowserTab) {
    piAutoSwitchUntil = .distantPast
    attach(tab.id, url: tab.url)
  }

  // Appelé quand un outil navigateur de Pi (browser_check / browser_eval / …) démarre dans le fil.
  func expectPiNavigation(hint: String) {
    piAutoSwitchUntil = Date().addingTimeInterval(20)
    piHintTokens = Self.tokens(from: hint)
    if active {
      refreshTargets(autoPick: false)
      if let match = tabs.last(where: { matchesPiHint($0.url) }) {
        attach(match.id, url: match.url)
      }
    }
  }

  private static func tokens(from hint: String) -> [String] {
    let trimmed = hint.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    var toks: [String] = []
    if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
      if let u = URL(string: trimmed) {
        if let host = u.host, !host.isEmpty { toks.append(host.lowercased()) }
        if let port = u.port {
          let p = String(port)
          toks.append(":\(p)")
          if let mapped = portMap[p] { toks.append(":\(mapped)") }
        }
        let path = u.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !path.isEmpty { toks.append(path.lowercased()) }
      }
    } else {
      let clean = trimmed.replacingOccurrences(of: "./", with: "").lowercased()
      toks.append(":18765")
      toks.append(":8765")
      if !clean.isEmpty { toks.append(clean) }
    }
    return toks
  }

  private func matchesPiHint(_ urlStr: String) -> Bool {
    guard !piHintTokens.isEmpty else { return false }
    let low = urlStr.lowercased()
    return piHintTokens.contains { low.contains($0) }
  }

  private func isLocalAgentURL(_ urlStr: String) -> Bool {
    let low = urlStr.lowercased()
    return low.contains("127.0.0.1:") || low.contains("localhost:")
      || low.contains(":18765") || low.contains(":18730") || low.contains(":18751")
  }

  private func isPageTarget(_ info: [String: Any]) -> Bool {
    guard info["type"] as? String == "page" else { return false }
    let u = (info["url"] as? String ?? "").lowercased()
    if u.hasPrefix("devtools://") || u.hasPrefix("chrome-extension://") { return false }
    return true
  }

  private func refreshTargets(autoPick: Bool) {
    send("Target.getTargets", [:]) { [weak self] r in
      guard let self else { return }
      let infos = ((r["result"] as? [String: Any])?["targetInfos"] as? [[String: Any]]) ?? []
      let pages = infos.filter { self.isPageTarget($0) }.compactMap { t -> BrowserTab? in
        guard let id = t["targetId"] as? String else { return nil }
        return BrowserTab(id: id, title: t["title"] as? String ?? "", url: t["url"] as? String ?? "")
      }
      self.tabs = pages
      if let match = pages.last(where: { self.matchesPiHint($0.url) }), Date() < self.piAutoSwitchUntil {
        self.attach(match.id, url: match.url)
        return
      }
      if autoPick || self.activeTargetId == nil || !pages.contains(where: { $0.id == self.activeTargetId }) {
        if let local = pages.last(where: { self.isLocalAgentURL($0.url) }) {
          self.attach(local.id, url: local.url)
        } else if let nonBlank = pages.first(where: { !$0.url.isEmpty && $0.url != "about:blank" }) {
          self.attach(nonBlank.id, url: nonBlank.url)
        } else if let first = pages.first {
          self.attach(first.id, url: first.url)
        } else {
          self.send("Target.createTarget", ["url": "about:blank"])
        }
      }
    }
  }

  private func attach(_ id: String, url: String) {
    guard id != activeTargetId else { return }
    if let s = session { send("Page.stopScreencast", [:], session: s) }
    activeTargetId = id
    self.url = url
    lastAppliedViewport = .zero
    send("Target.attachToTarget", ["targetId": id, "flatten": true]) { [weak self] r in
      guard let self, self.activeTargetId == id,
            let s = (r["result"] as? [String: Any])?["sessionId"] as? String else { return }
      self.session = s
      self.send("Page.enable", [:], session: s)
      self.applyViewportToCurrentSession(forceRestart: true)
    }
  }

  private func applyViewportToCurrentSession(forceRestart: Bool = false) {
    guard let s = session else { return }
    let w = max(320, Int(viewportSize.width.rounded()))
    let h = max(240, Int(viewportSize.height.rounded()))
    let next = CGSize(width: w, height: h)
    if !forceRestart && abs(next.width - lastAppliedViewport.width) < 4 && abs(next.height - lastAppliedViewport.height) < 4 {
      return
    }
    lastAppliedViewport = next
    let scale: Double = (w <= 960 && h <= 1100) ? 2.0 : 1.5
    let maxW = max(320, Int(Double(w) * scale))
    let maxH = max(240, Int(Double(h) * scale))

    // Vue PASSIVE : on ne change jamais la taille de l'onglet, c'est le navigateur de l'agent
    // (forcer la taille du panneau faussait les captures de Qwen : page en portrait étroit).
    // On efface une éventuelle ancienne surcharge laissée par une version précédente.
    send("Emulation.clearDeviceMetricsOverride", [:], session: s)
    send("Page.stopScreencast", [:], session: s)
    send("Page.startScreencast", [
      "format": "jpeg",
      "quality": 76,
      "maxWidth": maxW,
      "maxHeight": maxH,
      "everyNthFrame": 2,
    ], session: s)
  }

  private func send(_ method: String, _ params: [String: Any], session: String? = nil, _ cb: (([String: Any]) -> Void)? = nil) {
    n += 1
    var m: [String: Any] = ["id": n, "method": method, "params": params]
    if let session { m["sessionId"] = session }
    if let cb { callbacks[n] = cb }
    guard let d = try? JSONSerialization.data(withJSONObject: m), let s = String(data: d, encoding: .utf8) else { return }
    ws?.send(.string(s)) { _ in }
  }

  private func receive() {
    ws?.receive { [weak self] res in
      DispatchQueue.main.async {
        guard let self else { return }
        switch res {
        case .failure:
          self.status = "Connexion perdue"
          self.active = false
        case .success(let msg):
          var data: Data?
          if case .string(let s) = msg { data = s.data(using: .utf8) }
          else if case .data(let d) = msg { data = d }
          if let data, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { self.handle(j) }
          self.receive()
        }
      }
    }
  }

  private func handle(_ j: [String: Any]) {
    if let id = j["id"] as? Int, let cb = callbacks.removeValue(forKey: id) { cb(j); return }
    let p = j["params"] as? [String: Any] ?? [:]
    switch j["method"] as? String {
    case "Page.screencastFrame":
      if let sid = p["sessionId"] as? Int, let s = session {
        send("Page.screencastFrameAck", ["sessionId": sid], session: s)
      }
      if let b = p["data"] as? String {
        pendingFrame = b   // la plus récente remplace celle qui attendait
        scheduleFrame()
      }
    case "Page.frameNavigated":
      if let f = p["frame"] as? [String: Any], f["parentId"] == nil, let u = f["url"] as? String {
        url = u
        if let aid = activeTargetId, let idx = tabs.firstIndex(where: { $0.id == aid }) {
          tabs[idx].url = u
        }
      }
    case "Target.targetCreated", "Target.targetInfoChanged":
      guard let t = p["targetInfo"] as? [String: Any], isPageTarget(t), let id = t["targetId"] as? String else { return }
      let tab = BrowserTab(id: id, title: t["title"] as? String ?? "", url: t["url"] as? String ?? "")
      if let idx = tabs.firstIndex(where: { $0.id == id }) {
        tabs[idx] = tab
      } else {
        tabs.append(tab)
      }
      let isCreated = (j["method"] as? String == "Target.targetCreated")
      let piWatching = Date() < piAutoSwitchUntil
      if id == activeTargetId {
        url = tab.url
      } else if activeTargetId == nil {
        attach(id, url: tab.url)
      } else if piWatching && (isCreated || matchesPiHint(tab.url) || isLocalAgentURL(tab.url)) {
        attach(id, url: tab.url)
      }
    case "Target.targetDestroyed":
      if let deadId = p["targetId"] as? String {
        tabs.removeAll { $0.id == deadId }
        if deadId == activeTargetId {
          activeTargetId = nil; session = nil; frame = nil
          refreshTargets(autoPick: true)
        }
      }
    default: break
    }
  }
}

struct BrowserPanel: View {
  @State private var b = RemoteBrowser()
  @State private var field = ""

  var body: some View {
    VStack(spacing: 0) {
      // Barre d'adresse
      HStack(spacing: 8) {
        Image(systemName: "globe").font(.system(size: 13.5)).foregroundColor(T.muted)
        TextField("Adresse", text: $field, onCommit: { b.navigate(field) })
          .textFieldStyle(.plain).font(.system(size: 13.5)).foregroundColor(T.text)
          .padding(.horizontal, 10).padding(.vertical, 6)
          .background(RoundedRectangle(cornerRadius: 8).fill(T.surface))
          .overlay(RoundedRectangle(cornerRadius: 8).stroke(T.border, lineWidth: 1))
        IconButton(name: "arrow.clockwise", help: "Reconnecter") { b.reconnect() }
        IconButton(name: "plus", help: "Nouvel onglet") { b.newTab() }
      }
      .padding(.horizontal, 12).padding(.vertical, 8)
      .background(T.canvas)

      // Sélecteur d'onglets compact
      if !b.tabs.isEmpty {
        Rectangle().fill(T.border).frame(height: 1)
        ScrollView(.horizontal) {
          HStack(spacing: 4) {
            ForEach(b.tabs) { tab in
              let selected = (tab.id == b.activeTargetId)
              HStack(spacing: 6) {
                Circle()
                  .fill(selected ? T.accent : T.muted.opacity(0.4))
                  .frame(width: 6, height: 6)
                Text(tab.shortLabel)
                  .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                  .foregroundColor(selected ? T.text : T.sideMuted)
                  .lineLimit(1)
                  .frame(maxWidth: 160, alignment: .leading)
                if b.tabs.count > 1 {
                  Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(T.muted)
                    .padding(3)
                    .contentShape(Rectangle())
                    .onTapGesture { b.closeTab(tab.id) }
                }
              }
              .padding(.horizontal, 9).padding(.vertical, 5)
              .background(RoundedRectangle(cornerRadius: 7).fill(selected ? T.rowActive : T.surface.opacity(0.6)))
              .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? T.borderStrong : T.border.opacity(0.6), lineWidth: 0.75))
              .contentShape(Rectangle())
              .pointerStyle(.link)
              .onTapGesture { b.selectTab(tab) }
            }
          }
          .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .scrollIndicators(.never)
        .background(T.canvas)
      }

      Rectangle().fill(T.border).frame(height: 1)

      // Vue de la page : taille exacte du panneau, aspect fit collée en haut
      GeometryReader { geo in
        ZStack(alignment: .top) {
          T.canvas
          if let f = b.frame {
            Image(nsImage: f)
              .resizable()
              .aspectRatio(contentMode: .fit)
              .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
          } else {
            VStack(spacing: 10) {
              Spacer()
              Image(systemName: "globe").font(.system(size: 25)).foregroundColor(T.muted.opacity(0.6))
              Text(b.status).font(.system(size: 14)).foregroundColor(T.muted).multilineTextAlignment(.center).padding(.horizontal, 24)
              if !b.active {
                Text("Réessayer").font(.system(size: 13.5, weight: .medium)).foregroundColor(T.text)
                  .padding(.horizontal, 12).padding(.vertical, 6)
                  .background(RoundedRectangle(cornerRadius: 8).fill(T.surfaceRaised))
                  .overlay(RoundedRectangle(cornerRadius: 8).stroke(T.borderStrong, lineWidth: 1))
                  .clickable(8, fill: false)
                  .onTapGesture { b.reconnect() }
              }
              Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }
        .onAppear { b.updateViewport(geo.size) }
        .onChange(of: geo.size) { _, sz in b.updateViewport(sz) }
      }
    }
    .onAppear { b.start() }
    .onDisappear { b.stop() }
    .onChange(of: b.url) { _, u in field = u }
    .onReceive(NotificationCenter.default.publisher(for: .browserFocusTarget)) { n in
      let hint = (n.userInfo?["hint"] as? String) ?? ""
      b.expectPiNavigation(hint: hint)
    }
  }
}
