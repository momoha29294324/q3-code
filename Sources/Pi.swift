import Foundation
import Darwin

// Pi en mode RPC : une ligne JSON par commande (stdin) / par événement (stdout).
// Lancement du processus, écriture stdin et parsing stdout tournent hors du thread UI (zéro lag, faible pic RAM).
final class PiProcess {
  private var proc: Process?
  private var inPipe = Pipe()
  private var outPipe: Pipe?
  private var errPipe: Pipe?
  private var buffer = Data()
  private var scanPos = 0
  private var generation = 0
  private let procQueue = DispatchQueue(label: "local.q3code.pi.proc", qos: .userInitiated)
  private let readQueue = DispatchQueue(label: "local.q3code.pi.read", qos: .userInitiated)
  private static let logQueue = DispatchQueue(label: "local.q3code.log", qos: .utility)

  var onEvent: (([String: Any]) -> Void)?
  var onExit: ((String) -> Void)?
  private var pending: [String: ([String: Any]) -> Void] = [:]
  private var n = 0
  private var stderrTail = ""

  func start(cwd: String, command: String = "exec pi --mode rpc") {
    generation += 1
    let gen = generation
    pending.removeAll()
    stderrTail = ""

    procQueue.async { [weak self] in
      guard let self else { return }
      self.stopLocked()

      let p = Process()
      let out = Pipe()
      let err = Pipe()
      let inp = Pipe()
      self.inPipe = inp
      self.outPipe = out
      self.errPipe = err

      self.readQueue.async { [weak self] in
        self?.buffer.removeAll(keepingCapacity: false)
        self?.scanPos = 0
      }

      let home = NSHomeDirectory()
      p.executableURL = URL(fileURLWithPath: "/bin/zsh")
      p.arguments = ["-lc", command]
      p.currentDirectoryURL = URL(fileURLWithPath: cwd)
      var env = ProcessInfo.processInfo.environment
      env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
      p.environment = env
      p.standardInput = inp
      p.standardOutput = out
      p.standardError = err

      out.fileHandleForReading.readabilityHandler = { [weak self] h in
        let d = h.availableData
        if d.isEmpty { h.readabilityHandler = nil; return }
        self?.readQueue.async { self?.feed(d, gen: gen) }
      }
      err.fileHandleForReading.readabilityHandler = { [weak self] h in
        let d = h.availableData
        if d.isEmpty { h.readabilityHandler = nil; return }
        let s = String(decoding: d, as: UTF8.self)
        if !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { Self.log("stderr: " + s) }
        DispatchQueue.main.async {
          guard let self, self.generation == gen else { return }
          self.stderrTail = String((self.stderrTail + s).suffix(2000))
        }
      }
      p.terminationHandler = { [weak self] pr in
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        Self.log("exit \(pr.terminationStatus) reason \(pr.terminationReason.rawValue)")
        DispatchQueue.main.async {
          guard let self, self.generation == gen else { return }
          self.onExit?(self.stderrTail)
        }
      }

      Self.log("start pi in \(cwd)")
      do {
        try p.run()
        self.proc = p
      } catch {
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        DispatchQueue.main.async {
          guard self.generation == gen else { return }
          self.onExit?("Pi n'a pas pu démarrer : \(error.localizedDescription)")
        }
      }
    }
  }

  static func log(_ s: String) {
    let line = "\(Date()) \(s)\n"
    logQueue.async {
      let path = NSHomeDirectory() + "/Library/Logs/Q3Code.log"
      let u = URL(fileURLWithPath: path)
      let fm = FileManager.default
      if let attrs = try? fm.attributesOfItem(atPath: path), let sz = attrs[.size] as? UInt64, sz > 512_000 {
        try? line.write(to: u, atomically: true, encoding: .utf8)
        return
      }
      if let h = try? FileHandle(forWritingTo: u) {
        h.seekToEndOfFile()
        if let d = line.data(using: .utf8) { try? h.write(contentsOf: d) }
        try? h.close()
      } else {
        try? line.write(to: u, atomically: true, encoding: .utf8)
      }
    }
  }

  func stop() {
    generation += 1
    pending.removeAll()
    procQueue.async { [weak self] in
      self?.stopLocked()
    }
  }

  private func stopLocked() {
    outPipe?.fileHandleForReading.readabilityHandler = nil
    errPipe?.fileHandleForReading.readabilityHandler = nil
    outPipe = nil
    errPipe = nil
    guard let p = proc else { return }
    proc = nil
    p.terminationHandler = nil
    try? inPipe.fileHandleForWriting.close()
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
      if p.isRunning { p.terminate() }
    }
  }

  // Exécuté sur readQueue uniquement : balaye uniquement les nouveaux octets en O(N), libère immédiatement les gros tampons.
  private func feed(_ d: Data, gen: Int) {
    let oldCount = buffer.count
    buffer.append(d)
    var searchStart = max(scanPos, oldCount)
    var lineStart = 0
    var parsed: [[String: Any]] = []
    var sawLarge = false

    buffer.withUnsafeBytes { raw in
      guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
      let total = raw.count
      var i = searchStart
      while i < total {
        if base[i] == 0x0A {
          var end = i
          if end > lineStart && base[end - 1] == 0x0D { end -= 1 }
          let len = end - lineStart
          if len > 0 {
            if len > 131_072 { sawLarge = true }
            autoreleasepool {
              let slice = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base + lineStart), count: len, deallocator: .none)
              if let j = try? JSONSerialization.jsonObject(with: slice) as? [String: Any] {
                parsed.append(j)
              }
            }
          }
          lineStart = i + 1
        }
        i += 1
      }
      searchStart = total
    }

    if lineStart > 0 {
      if lineStart >= buffer.count {
        buffer.removeAll(keepingCapacity: buffer.count < 32_768)
        scanPos = 0
      } else {
        buffer = Data(buffer[lineStart...])
        scanPos = buffer.count
      }
    } else {
      scanPos = searchStart
    }

    if sawLarge {
      malloc_zone_pressure_relief(nil, 0)
    }

    if !parsed.isEmpty {
      DispatchQueue.main.async { [weak self] in
        guard let self, self.generation == gen else { return }
        for j in parsed {
          if j["type"] as? String == "response", let id = j["id"] as? String, let cb = self.pending.removeValue(forKey: id) {
            cb(j)
            continue
          }
          self.onEvent?(j)
        }
      }
    }
  }

  func send(_ cmd: [String: Any], _ cb: (([String: Any]) -> Void)? = nil) {
    var c = cmd
    n += 1
    let id = "q\(n)"
    c["id"] = id
    if let cb { pending[id] = cb }
    guard var data = try? JSONSerialization.data(withJSONObject: c) else { return }
    data.append(0x0A)
    procQueue.async { [weak self] in
      guard let self, self.proc != nil else { return }
      try? self.inPipe.fileHandleForWriting.write(contentsOf: data)
    }
  }
}
