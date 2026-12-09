import SwiftUI
import AppKit
import Observation

// Vue en direct du Chrome distant (CDP 127.0.0.1:9333 via tunnel SSH).
@Observable @MainActor final class RemoteBrowser {
  var frame: NSImage?
  var url = ""
  var status = "Connexion au navigateur distant…"
  var active = false

  @ObservationIgnored private var ws: URLSessionWebSocketTask?
  @ObservationIgnored private var n = 0
  @ObservationIgnored private var session: String?
  @ObservationIgnored private var target: String?
  @ObservationIgnored private var callbacks: [Int: ([String: Any]) -> Void] = [:]

  func start() {
    guard !active else { return }
    active = true
    status = "Connexion au navigateur distant…"
    var req = URLRequest(url: URL(string: "http://127.0.0.1:9333/json/version")!)
    req.timeoutInterval = 2
    URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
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
        self.ws = URLSession.shared.webSocketTask(with: u)
        self.ws?.maximumMessageSize = 32 << 20
        self.ws?.resume()
        self.receive()
        self.status = "Connecté"
        self.send("Target.setDiscoverTargets", ["discover": true])
        self.send("Target.getTargets", [:]) { r in
          let infos = ((r["result"] as? [String: Any])?["targetInfos"] as? [[String: Any]]) ?? []
          if let p = infos.last(where: { $0["type"] as? String == "page" }), let id = p["targetId"] as? String {
            self.attach(id, url: p["url"] as? String ?? "")
          } else {
            self.send("Target.createTarget", ["url": "about:blank"])
          }
        }
      }
    }.resume()
  }

  func stop() {
    active = false
    ws?.cancel(with: .goingAway, reason: nil)
    ws = nil
    session = nil
    target = nil
    callbacks.removeAll()
  }

  func reconnect() {
    stop()
    start()
  }

  func navigate(_ s: String) {
    var u = s.trimmingCharacters(in: .whitespaces)
    guard !u.isEmpty else { return }
    if !u.contains("://") { u = "http://" + u }
    if let session { send("Page.navigate", ["url": u], session: session) }
  }

  private func attach(_ id: String, url: String) {
    guard id != target else { return }
    if let s = session { send("Page.stopScreencast", [:], session: s) }
    target = id
    self.url = url
    send("Target.attachToTarget", ["targetId": id, "flatten": true]) { r in
      guard let s = (r["result"] as? [String: Any])?["sessionId"] as? String else { return }
      self.session = s
      self.send("Page.enable", [:], session: s)
      self.send("Page.startScreencast", ["format": "jpeg", "quality": 70, "maxWidth": 1400, "maxHeight": 1000, "everyNthFrame": 1], session: s)
    }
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
      if let b = p["data"] as? String, let d = Data(base64Encoded: b) { frame = NSImage(data: d) }
      if let sid = p["sessionId"] as? Int, let s = session { send("Page.screencastFrameAck", ["sessionId": sid], session: s) }
    case "Page.frameNavigated":
      if let f = p["frame"] as? [String: Any], f["parentId"] == nil, let u = f["url"] as? String { url = u }
    case "Target.targetCreated", "Target.targetInfoChanged":
      if let t = p["targetInfo"] as? [String: Any], t["type"] as? String == "page", let id = t["targetId"] as? String {
        if j["method"] as? String == "Target.targetCreated" { attach(id, url: t["url"] as? String ?? "") }
        else if id == target { url = t["url"] as? String ?? url }
      }
    case "Target.targetDestroyed":
      if p["targetId"] as? String == target {
        target = nil; session = nil; frame = nil
        send("Target.getTargets", [:]) { r in
          let infos = ((r["result"] as? [String: Any])?["targetInfos"] as? [[String: Any]]) ?? []
          if let pg = infos.last(where: { $0["type"] as? String == "page" }), let id = pg["targetId"] as? String {
            self.attach(id, url: pg["url"] as? String ?? "")
          }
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
      HStack(spacing: 8) {
        Image(systemName: "globe").font(.system(size: 13.5)).foregroundColor(T.muted)
        TextField("Adresse", text: $field, onCommit: { b.navigate(field) })
          .textFieldStyle(.plain).font(.system(size: 13.5)).foregroundColor(T.text)
          .padding(.horizontal, 10).padding(.vertical, 6)
          .background(RoundedRectangle(cornerRadius: 8).fill(T.surface))
          .overlay(RoundedRectangle(cornerRadius: 8).stroke(T.border, lineWidth: 1))
        IconButton(name: "arrow.clockwise", help: "Reconnecter") { b.reconnect() }
        Text("CDP").font(.system(size: 12.5, weight: .medium)).foregroundColor(T.muted)
      }
      .padding(.horizontal, 12).padding(.vertical, 8)
      .background(T.canvas)
      Rectangle().fill(T.border).frame(height: 1)
      ZStack {
        T.canvas
        if let f = b.frame {
          Image(nsImage: f).resizable().aspectRatio(contentMode: .fit)
        } else {
          VStack(spacing: 10) {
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
          }
        }
      }
    }
    .onAppear { b.start() }
    .onDisappear { b.stop() }
    .onChange(of: b.url) { _, u in field = u }
  }
}
