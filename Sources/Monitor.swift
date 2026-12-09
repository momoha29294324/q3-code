import Foundation
import Observation

// Stats de Qwen (Splash) : GET /status (en direct) + dernier journal Splash (requêtes terminées).
// @Observable assure un suivi propriété par propriété : seules les vues qui lisent une métrique précise se mettent à jour.
struct Req: Equatable {
  var ctx = 0
  var cached = 0
  var out = 0
  var ttft = 0.0
  var tps = 0.0
  var tpc = 0.0
  var prefillTps = 0.0
}

private final class LogReader: @unchecked Sendable {
  private let logsDir = NSHomeDirectory() + "/llm-models/logs"
  private var logPath: String?
  private var logOffset: UInt64 = 0
  private var pending = ""
  private var prefillMs: [String: Double] = [:]
  private var model = "—"
  private var experts = "—"
  private var kvFormat = ""
  private var reqs: [Req] = []
  private var last: Req?

  struct Snapshot {
    let model: String
    let experts: String
    let kvFormat: String
    let reqs: [Req]
    let last: Req?
  }

  private func newestLog() -> String? {
    let fm = FileManager.default
    guard let names = try? fm.contentsOfDirectory(atPath: logsDir) else { return nil }
    func date(_ p: String) -> Date { (try? fm.attributesOfItem(atPath: p)[.modificationDate] as? Date) ?? .distantPast }
    return names.filter { $0.hasPrefix("qwen4-") && $0.hasSuffix("-splash.log") }.map { logsDir + "/" + $0 }.max { date($0) < date($1) }
  }

  private func num(_ s: Substring) -> Double { Double(s.replacingOccurrences(of: ",", with: "")) ?? 0 }

  func step() -> Snapshot? {
    autoreleasepool {
      guard let p = newestLog() else { return nil }
      var changed = false
      if p != logPath {
        logPath = p; logOffset = 0; pending = ""; reqs = []; last = nil; prefillMs = [:]; experts = "—"; model = "—"; kvFormat = ""
        changed = true
      }
      guard let h = FileHandle(forReadingAtPath: p) else { return nil }
      defer { try? h.close() }
      let size = (try? h.seekToEnd()) ?? 0
      if size < logOffset { logOffset = 0 }
      if size == logOffset { return changed ? Snapshot(model: model, experts: experts, kvFormat: kvFormat, reqs: reqs, last: last) : nil }
      try? h.seek(toOffset: logOffset)
      let data = h.readDataToEndOfFile()
      logOffset += UInt64(data.count)
      pending += String(decoding: data, as: UTF8.self)
      var lines = pending.components(separatedBy: "\n")
      pending = lines.removeLast()
      for l in lines { if parse(l) { changed = true } }
      if reqs.count > 200 { reqs.removeFirst(reqs.count - 200) }
      if prefillMs.count > 200 { prefillMs.removeAll(keepingCapacity: false) }
      return changed ? Snapshot(model: model, experts: experts, kvFormat: kvFormat, reqs: reqs, last: last) : nil
    }
  }

  private func parse(_ l: String) -> Bool {
    var changed = false
    if let r = l.range(of: "Loading · ") {
      let m = String(l[r.upperBound...]).replacingOccurrences(of: "local/", with: "")
      if m != model { model = m; changed = true }
    }
    if l.contains("Routed experts"), let a = l.range(of: "experts ("), let b = l[a.upperBound...].firstIndex(of: ")") {
      let e = String(l[a.upperBound..<b])
      if e != experts { experts = e; changed = true }
    }
    if let r = l.range(of: "KV cache ") {
      let tok = l[r.upperBound...].prefix { !$0.isWhitespace && $0 != "," && $0 != "(" }
      let fmt = String(tok).lowercased()
      if !fmt.isEmpty && fmt != kvFormat { kvFormat = fmt; changed = true }
    }
    if let r = l.range(of: "TTFT of request ") {
      let rest = l[r.upperBound...]
      let id = rest.prefix { $0.isNumber }
      if let o = rest.range(of: "own prefill ") {
        prefillMs[String(id)] = num(rest[o.upperBound...].prefix { $0.isNumber || $0 == "." })
      }
    }
    guard l.contains("Done · request ") else { return changed }
    var q = Req(); var id = ""
    for part in l.components(separatedBy: " · ") {
      let w = part.split(separator: " ")
      if part.hasPrefix("request "), w.count > 1 { id = String(w[1]) }
      else if part.hasPrefix("input "), w.count > 1 { q.ctx = Int(num(w[1])) }
      else if part.hasPrefix("cached "), w.count > 1 { q.cached = Int(num(w[1])) }
      else if part.hasPrefix("output "), w.count > 1 { q.out = Int(num(w[1])) }
      else if part.hasPrefix("TTFT "), w.count > 1 { q.ttft = num(w[1].dropLast()) }
      else if part.hasSuffix(" tok/s"), w.count == 2 { q.tps = num(w[0]) }
      else if part.hasSuffix(" tok/cycle"), w.count == 2 { q.tpc = num(w[0]) }
    }
    if let ms = prefillMs[id], ms > 0, q.ctx > q.cached { q.prefillTps = Double(q.ctx - q.cached) / (ms / 1000) }
    last = q; reqs.append(q)
    return true
  }
}

@Observable @MainActor final class QwenMonitor {
  var serverUp = false
  var decoding = false
  var prefilling = false
  var live = 0.0
  var accept: Double? = nil
  var last: Req? = nil
  var reqs: [Req] = []
  var experts = "—"
  var model = "—"
  var kvFormat = ""
  var maxLen = 0
  var vision = false

  @ObservationIgnored private let ioQueue = DispatchQueue(label: "local.q3code.monitor", qos: .utility)
  @ObservationIgnored private let session: URLSession = {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.urlCache = nil
    cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
    return URLSession(configuration: cfg)
  }()
  @ObservationIgnored private let reader = LogReader()
  @ObservationIgnored private var lastOut: Double?
  @ObservationIgnored private var lastT = Date()
  @ObservationIgnored private var drafted: Double?
  @ObservationIgnored private var accepted: Double?
  @ObservationIgnored private var pollTick = 0
  @ObservationIgnored private var pollInFlight = false

  init() {
    readLogAsync()
    poll()
    Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        self.pollTick += 1
        if self.serverUp || self.pollTick % 3 == 0 { self.readLogAsync() }
        self.poll()
      }
    }
  }

  private func readLogAsync() {
    let r = reader
    ioQueue.async { [weak self] in
      guard let snap = r.step() else { return }
      DispatchQueue.main.async {
        guard let self else { return }
        if self.model != snap.model { self.model = snap.model }
        if self.experts != snap.experts { self.experts = snap.experts }
        if !snap.kvFormat.isEmpty && self.kvFormat != snap.kvFormat { self.kvFormat = snap.kvFormat }
        if self.last != snap.last { self.last = snap.last }
        if self.reqs.count != snap.reqs.count { self.reqs = snap.reqs }
      }
    }
  }

  private func dig(_ d: [String: Any], _ path: [String]) -> Double? {
    var cur: Any? = d
    for k in path { cur = (cur as? [String: Any])?[k] }
    return (cur as? NSNumber)?.doubleValue
  }

  func poll() {
    guard !pollInFlight else { return }
    pollInFlight = true
    var req = URLRequest(url: URL(string: "http://127.0.0.1:8002/status")!)
    req.timeoutInterval = 0.6
    session.dataTask(with: req) { [weak self] data, _, _ in
      let j = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      DispatchQueue.main.async {
        guard let self else { return }
        self.pollInFlight = false
        guard let j else {
          if self.serverUp { self.serverUp = false }
          if self.decoding { self.decoding = false }
          if self.prefilling { self.prefilling = false }
          if self.live != 0 { self.live = 0 }
          self.lastOut = nil
          return
        }
        if !self.serverUp {
          self.serverUp = true
          self.fetchModels()
        }
        let dec = (self.dig(j, ["scheduler", "decoding"]) ?? 0) > 0
        let pre = (self.dig(j, ["scheduler", "prefilling"]) ?? 0) > 0
        if self.decoding != dec { self.decoding = dec }
        if self.prefilling != pre { self.prefilling = pre }
        let now = Date()
        if let out = self.dig(j, ["metrics", "decode_output_tokens"]) {
          if let lo = self.lastOut, out > lo {
            let dt = max(0.05, now.timeIntervalSince(self.lastT))
            let inst = (out - lo) / dt
            let nextLive = self.live == 0 ? inst : 0.6 * self.live + 0.4 * inst
            if abs(nextLive - self.live) >= 0.4 { self.live = nextLive }
          }
          self.lastOut = out
          self.lastT = now
        }
        if let d = self.dig(j, ["metrics", "drafted_tokens"]), let a = self.dig(j, ["metrics", "accepted_draft_tokens"]) {
          if let d0 = self.drafted, let a0 = self.accepted, d > d0 {
            let nextAcc = (a - a0) / (d - d0)
            if self.accept == nil || abs(nextAcc - (self.accept ?? 0)) >= 0.005 { self.accept = nextAcc }
          }
          self.drafted = d
          self.accepted = a
        }
        if !dec && self.live != 0 { self.live = 0 }
      }
    }.resume()
  }

  func fetchModels() {
    var req = URLRequest(url: URL(string: "http://127.0.0.1:8002/v1/models")!)
    req.timeoutInterval = 1
    session.dataTask(with: req) { [weak self] data, _, _ in
      let m = (data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["data"] as? [[String: Any]])?.first
      DispatchQueue.main.async {
        guard let self else { return }
        let ml = m?["max_model_len"] as? Int ?? 0
        let vis = m?["vision"] as? Bool ?? false
        if self.maxLen != ml { self.maxLen = ml }
        if self.vision != vis { self.vision = vis }
        if let id = m?["id"] as? String, !id.isEmpty {
          let clean = id.replacingOccurrences(of: "local/", with: "")
          if self.model != clean { self.model = clean }
        }
        if let kv = m?["kv_format"] as? String, !kv.isEmpty {
          let cleanKv = kv.lowercased()
          if self.kvFormat != cleanKv { self.kvFormat = cleanKv }
        }
      }
    }.resume()
  }
}
