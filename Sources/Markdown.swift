import SwiftUI
import AppKit

// Rendu Markdown natif SwiftUI façon T3 Code :
// - Typographie éditoriale calme (corps #D4D4D8, gras & titres #FAFAFA, pilules code inline, chemins cliquables)
// - Sélection souris serrée autour du texte (zéro rendu « terminal » NSTextView) et fluide sur plusieurs paragraphes/listes
// - Blocs de code colorés + Copier, citations avec filet vertical, séparateurs propres et tableaux.
enum MDBlock {
  case paragraph(String)
  case heading(Int, String)
  case code(String, String)
  case bullet([(Int, String)])
  case ordered([(String, String, [(Int, String)])])
  case quote(String)
  case table([String], [[String]])
  case rule
}

enum MDChunk: Identifiable {
  case prose(Int, AttributedString)
  case code(Int, String, String)
  case quote(Int, AttributedString)
  case table(Int, [String], [[String]])
  case rule(Int)

  var id: Int {
    switch self {
    case .prose(let i, _), .code(let i, _, _), .quote(let i, _), .table(let i, _, _), .rule(let i):
      return i
    }
  }
}

final class MDCache {
  static let shared = MDCache()
  private var chunksCache: [String: [MDChunk]] = [:]
  private var inlineCache: [String: AttributedString] = [:]
  private var codeCache: [String: AttributedString] = [:]
  private var pieceCache: [String: [CodePiece]] = [:]
  private var pieceCacheChars = 0
  private var order: [String] = []

  // Morceau d'un bloc de code prêt à afficher (voir codePieces).
  enum CodePiece {
    case lines(AttributedString)      // plusieurs lignes normales, dans un seul Text
    case wide([AttributedString])     // UNE ligne très longue, en segments posés côte à côte
  }

  // Couleurs de T3 (.chat-markdown) : texte foreground à 90 %, titres et gras en foreground,
  // code inline sur foreground à 10 %, police à 85 %.
  static let bodyTextColor = Color(hex: 0xDCDCDC)
  static let strongTextColor = Color(hex: 0xF5F5F5)
  static let codePillBg = Color(hex: 0xF5F5F5).opacity(0.10)
  static let codePillFg = Color(hex: 0xF5F5F5)

  func purge() {
    chunksCache.removeAll(keepingCapacity: false)
    inlineCache.removeAll(keepingCapacity: false)
    codeCache.removeAll(keepingCapacity: false)
    pieceCache.removeAll(keepingCapacity: false)
    pieceCacheChars = 0
    order.removeAll(keepingCapacity: false)
  }

  // Bloc de code découpé pour l'affichage, calculé une seule fois par bloc :
  // 1. coloré EN ENTIER (un commentaire ou une docstring sur plusieurs lignes reste juste) ;
  // 2. coupé ensuite aux fins de ligne, en paquets d'au plus `maxLines` lignes / `maxChars` caractères
  //    (un seul Text trop haut ne se dessine plus) ;
  // 3. une ligne de plus de `wideChars` caractères (code minifié) n'est PAS coupée en deux lignes :
  //    elle devient une rangée de segments posés côte à côte (police à chasse fixe = raccord invisible),
  //    sans calque trop large.
  func codePieces(_ code: String, lang: String, maxLines: Int = 120, maxChars: Int = 6_000, wideChars: Int = 800) -> [CodePiece] {
    let key = lang + "\0" + code
    if let hit = pieceCache[key] { return hit }
    let full = highlight(code, lang: lang, cache: false)
    let chars = full.characters

    // Lignes : plage (sans le retour à la ligne) + longueur en caractères.
    var lines: [(Range<AttributedString.Index>, Int)] = []
    var start = chars.startIndex
    var len = 0
    var i = chars.startIndex
    while i < chars.endIndex {
      if chars[i].isNewline {
        lines.append((start..<i, len))
        i = chars.index(after: i)
        start = i
        len = 0
      } else {
        len += 1
        i = chars.index(after: i)
      }
    }
    lines.append((start..<chars.endIndex, len))

    var out: [CodePiece] = []
    var gStart: AttributedString.Index? = nil
    var gEnd = chars.startIndex
    var gLines = 0
    var gChars = 0
    func flush() {
      if let s = gStart { out.append(.lines(AttributedString(full[s..<gEnd]))) }
      gStart = nil
      gLines = 0
      gChars = 0
    }
    for (r, n) in lines {
      if n > wideChars {
        flush()
        var segs: [AttributedString] = []
        var a = r.lowerBound
        while a < r.upperBound {
          let b = chars.index(a, offsetBy: wideChars, limitedBy: r.upperBound) ?? r.upperBound
          segs.append(AttributedString(full[a..<b]))
          a = b
        }
        out.append(.wide(segs))
        continue
      }
      if gStart != nil && (gLines >= maxLines || gChars + n > maxChars) { flush() }
      if gStart == nil { gStart = r.lowerBound }
      gEnd = r.upperBound
      gLines += 1
      gChars += n + 1
    }
    flush()

    // Cache borné en taille totale (un gros fichier ne doit pas tout garder en mémoire).
    if pieceCacheChars + code.count > 600_000 {
      pieceCache.removeAll(keepingCapacity: false)
      pieceCacheChars = 0
    }
    pieceCache[key] = out
    pieceCacheChars += code.count
    return out
  }

  func chunks(for text: String, fontSize: CGFloat, muted: Bool, cache: Bool = true) -> [MDChunk] {
    let key = "\(Int(fontSize * 10))|\(muted ? 1 : 0)|\(text)"
    if let hit = chunksCache[key] { return hit }
    let blocks = Self.parse(text)
    let built = Self.buildChunks(blocks, fontSize: fontSize, muted: muted)
    if cache && text.count < 40_000 {
      chunksCache[key] = built
      order.append(key)
      if order.count > 32 {
        let old = order.removeFirst()
        chunksCache.removeValue(forKey: old)
      }
    }
    return built
  }

  private static let localPathRegex = try? NSRegularExpression(
    pattern: "(?<![A-Za-z0-9_/:])(/Users/[^\\s`\"'()\\[\\],;]+)"
  )

  private static func autolinkLocalPaths(_ s: String) -> String {
    guard s.contains("/Users/"), !s.contains("](file://"), let rx = localPathRegex else { return s }
    let ns = s as NSString
    let matches = rx.matches(in: s, range: NSRange(location: 0, length: ns.length))
    guard !matches.isEmpty else { return s }
    var out = s
    for m in matches.reversed() {
      guard let range = Range(m.range(at: 1), in: out) else { continue }
      let before = out[..<range.lowerBound]
      if before.filter({ $0 == "`" }).count % 2 == 1 { continue }
      let path = String(out[range])
      let cleanPath = path.trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!?"))
      let name = (cleanPath as NSString).lastPathComponent
      let encoded = cleanPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanPath
      let suffix = String(path.dropFirst(cleanPath.count))
      out.replaceSubrange(range, with: "[\(name)](file://\(encoded))\(suffix)")
    }
    return out
  }

  func inline(_ text: String, fontSize: CGFloat = 15.5, baseColor: Color = MDCache.bodyTextColor, boldColor: Color = MDCache.strongTextColor, cache: Bool = true) -> AttributedString {
    let key = "\(Int(fontSize * 10))|\(text)"
    if cache, let hit = inlineCache[key] { return hit }
    let attr = Self.makeInline(text, fontSize: fontSize, weight: .regular, baseColor: baseColor, boldColor: boldColor)
    if cache && text.count < 8_000 {
      if inlineCache.count > 80 { inlineCache.removeAll(keepingCapacity: false) }
      inlineCache[key] = attr
    }
    return attr
  }

  private static func makeInline(
    _ text: String,
    fontSize: CGFloat,
    weight: Font.Weight = .regular,
    baseColor: Color,
    boldColor: Color
  ) -> AttributedString {
    let prepared = autolinkLocalPaths(text)
    var attr = (try? AttributedString(markdown: prepared, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    attr.font = .system(size: fontSize, weight: weight)
    attr.foregroundColor = baseColor

    var codeRanges: [Range<AttributedString.Index>] = []
    for run in attr.runs {
      if let intent = run.inlinePresentationIntent {
        if intent.contains(.code) {
          attr[run.range].font = .system(size: (fontSize * 0.85).rounded(), design: .monospaced)
          attr[run.range].foregroundColor = Self.codePillFg
          attr[run.range].backgroundColor = Self.codePillBg
          codeRanges.append(run.range)
        } else if intent.contains(.stronglyEmphasized) {
          attr[run.range].font = .system(size: fontSize, weight: .semibold)
          attr[run.range].foregroundColor = boldColor
        }
      }
      if run.link != nil {
        attr[run.range].foregroundColor = T.link
      }
    }

    for r in codeRanges.reversed() {
      var pad = AttributedString("\u{2009}")
      pad.font = .system(size: (fontSize * 0.85).rounded(), design: .monospaced)
      pad.backgroundColor = Self.codePillBg
      attr.insert(pad, at: r.upperBound)
      attr.insert(pad, at: r.lowerBound)
    }
    return attr
  }

  private static func buildChunks(_ blocks: [MDBlock], fontSize: CGFloat, muted: Bool) -> [MDChunk] {
    var out: [MDChunk] = []
    var cur = AttributedString()
    var cid = 0
    func nextId() -> Int { cid += 1; return cid }

    let baseColor = muted ? Color(hex: 0xA8A8B0) : Self.bodyTextColor
    let boldColor = muted ? Self.bodyTextColor : Self.strongTextColor

    func flushProse() {
      guard !cur.characters.isEmpty else { return }
      out.append(.prose(nextId(), cur))
      cur = AttributedString()
    }

    func sep(_ s: String) {
      if !cur.characters.isEmpty {
        var nl = AttributedString(s)
        nl.font = .system(size: 8)
        cur.append(nl)
      }
    }

    for b in blocks {
      switch b {
      case .code(let lang, let code):
        flushProse()
        out.append(.code(nextId(), lang, code))

      case .table(let headers, let rows):
        flushProse()
        out.append(.table(nextId(), headers, rows))

      case .quote(let q):
        flushProse()
        out.append(.quote(nextId(), makeInline(q, fontSize: fontSize, baseColor: baseColor, boldColor: boldColor)))

      case .rule:
        flushProse()
        out.append(.rule(nextId()))

      case .paragraph(let p):
        sep("\n\n")
        cur.append(makeInline(p, fontSize: fontSize, baseColor: baseColor, boldColor: boldColor))

      case .heading(let lvl, let h):
        let sz: CGFloat = lvl == 1 ? 20 : (lvl == 2 ? 18 : (lvl == 3 ? 16 : 14))
        sep("\n\n")
        cur.append(makeInline(h, fontSize: sz, weight: .semibold, baseColor: boldColor, boldColor: boldColor))

      case .bullet(let items):
        sep("\n\n")
        for (i, it) in items.enumerated() {
          if i > 0 { cur.append(AttributedString("\n")) }
          let pad = String(repeating: "    ", count: it.0)
          var bullet = AttributedString("\(pad)  \(it.0 == 0 ? "•" : "◦")  ")
          bullet.font = .system(size: fontSize - 1, weight: .bold)
          bullet.foregroundColor = baseColor
          cur.append(bullet)
          cur.append(makeInline(it.1, fontSize: fontSize, baseColor: baseColor, boldColor: boldColor))
        }

      case .ordered(let items):
        sep("\n\n")
        for (i, it) in items.enumerated() {
          if i > 0 {
            var nl = AttributedString("\n\n")
            nl.font = .system(size: 6)
            cur.append(nl)
          }
          var num = AttributedString("\(it.0)  ")
          num.font = .system(size: fontSize).monospacedDigit()
          num.foregroundColor = baseColor
          cur.append(num)
          cur.append(makeInline(it.1, fontSize: fontSize, baseColor: baseColor, boldColor: boldColor))
          for sub in it.2 {
            cur.append(AttributedString("\n"))
            let pad = String(repeating: "    ", count: sub.0)
            var bullet = AttributedString("     \(pad)•  ")
            bullet.font = .system(size: fontSize - 1, weight: .bold)
            bullet.foregroundColor = baseColor
            cur.append(bullet)
            cur.append(makeInline(sub.1, fontSize: fontSize, baseColor: baseColor, boldColor: boldColor))
          }
        }
      }
    }

    flushProse()
    return out
  }

  func highlight(_ code: String, lang: String, cache: Bool = true) -> AttributedString {
    let key = lang + "\0" + code
    if let hit = codeCache[key] { return hit }
    let attr = Self.syntaxHighlight(code)
    if cache && code.count < 16_000 {
      if codeCache.count > 120 { codeCache.removeAll(keepingCapacity: false) }
      codeCache[key] = attr
    }
    return attr
  }

  private static func parse(_ raw: String) -> [MDBlock] {
    let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    var out: [MDBlock] = []
    var i = 0

    while i < lines.count {
      let line = lines[i]
      let trimmed = line.trimmingCharacters(in: .whitespaces)

      if trimmed.isEmpty { i += 1; continue }

      if trimmed.hasPrefix("```") {
        let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        var codeLines: [String] = []
        i += 1
        while i < lines.count {
          if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") { i += 1; break }
          codeLines.append(lines[i])
          i += 1
        }
        out.append(.code(lang, codeLines.joined(separator: "\n")))
        continue
      }

      if trimmed == "---" || trimmed == "***" || trimmed == "___" {
        out.append(.rule)
        i += 1
        continue
      }

      if trimmed.hasPrefix("#") {
        var lvl = 0
        for ch in trimmed { if ch == "#" { lvl += 1 } else { break } }
        if lvl >= 1 && lvl <= 6 {
          let rest = trimmed.dropFirst(lvl)
          if rest.first == " " || rest.isEmpty {
            out.append(.heading(lvl, rest.trimmingCharacters(in: .whitespaces)))
            i += 1
            continue
          }
        }
      }

      if trimmed.hasPrefix(">") {
        var qLines: [String] = []
        while i < lines.count {
          let t = lines[i].trimmingCharacters(in: .whitespaces)
          guard t.hasPrefix(">") else { break }
          let dropped = t.dropFirst()
          qLines.append(dropped.first == " " ? String(dropped.dropFirst()) : String(dropped))
          i += 1
        }
        out.append(.quote(qLines.joined(separator: "\n")))
        continue
      }

      if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
        let headers = splitTableRow(trimmed)
        i += 2
        var rows: [[String]] = []
        while i < lines.count {
          let t = lines[i].trimmingCharacters(in: .whitespaces)
          guard !t.isEmpty && t.contains("|") else { break }
          rows.append(splitTableRow(t))
          i += 1
        }
        out.append(.table(headers, rows))
        continue
      }

      if isBulletLine(line) != nil {
        var items: [(Int, String)] = []
        while i < lines.count, let b = isBulletLine(lines[i]) {
          items.append(b)
          i += 1
        }
        out.append(.bullet(items))
        continue
      }

      if isOrderedLine(line) != nil {
        var items: [(String, String, [(Int, String)])] = []
        while i < lines.count {
          if let o = isOrderedLine(lines[i]) {
            var subs: [(Int, String)] = []
            i += 1
            while i < lines.count {
              if lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                if i + 1 < lines.count && (isBulletLine(lines[i + 1]) != nil || isOrderedLine(lines[i + 1]) != nil) {
                  i += 1
                  continue
                }
                break
              }
              if let sub = isBulletLine(lines[i]) {
                subs.append(sub)
                i += 1
              } else {
                break
              }
            }
            items.append((o.0, o.1, subs))
          } else {
            break
          }
        }
        out.append(.ordered(items))
        continue
      }

      var pLines: [String] = [line]
      i += 1
      while i < lines.count {
        let nl = lines[i]
        let nt = nl.trimmingCharacters(in: .whitespaces)
        if nt.isEmpty || nt.hasPrefix("```") || nt.hasPrefix("#") || nt.hasPrefix(">")
            || nt == "---" || nt == "***" || isBulletLine(nl) != nil || isOrderedLine(nl) != nil
            || (nt.contains("|") && i + 1 < lines.count && isTableSeparator(lines[i + 1])) {
          break
        }
        pLines.append(nl)
        i += 1
      }
      out.append(.paragraph(pLines.joined(separator: "\n")))
    }
    return out
  }

  private static func isBulletLine(_ line: String) -> (Int, String)? {
    let leadingSpaces = line.prefix(while: { $0 == " " || $0 == "\t" }).count
    let rest = line.dropFirst(leadingSpaces)
    if rest.hasPrefix("- ") || rest.hasPrefix("* ") || rest.hasPrefix("• ") {
      return (min(2, leadingSpaces / 2), String(rest.dropFirst(2)))
    }
    return nil
  }

  private static func isOrderedLine(_ line: String) -> (String, String)? {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    let digits = trimmed.prefix(while: { $0.isNumber })
    guard !digits.isEmpty, digits.count <= 4 else { return nil }
    let after = trimmed.dropFirst(digits.count)
    guard after.hasPrefix(". ") || after.hasPrefix(") ") else { return nil }
    return (String(digits) + ".", String(after.dropFirst(2)))
  }

  private static func isTableSeparator(_ line: String) -> Bool {
    let t = line.trimmingCharacters(in: .whitespaces)
    guard t.contains("-") && t.contains("|") else { return false }
    let allowed = CharacterSet(charactersIn: "|-: ")
    return t.unicodeScalars.allSatisfy { allowed.contains($0) }
  }

  private static func splitTableRow(_ line: String) -> [String] {
    var s = line.trimmingCharacters(in: .whitespaces)
    if s.hasPrefix("|") { s.removeFirst() }
    if s.hasSuffix("|") { s.removeLast() }
    return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
  }

  private static let kwRegex = try? NSRegularExpression(pattern: "\\b(func|let|var|const|if|else|for|while|return|switch|case|break|continue|struct|class|enum|import|from|export|default|async|await|try|catch|throw|public|private|static|guard|def|in|not|and|or|true|false|nil|null|None|True|False|self|this|new|typeof|interface|type|extends|implements|mut|fn|pub|use|match)\\b")
  private static let strRegex = try? NSRegularExpression(pattern: "(\"([^\"\\\\]|\\\\.)*\"|'([^'\\\\]|\\\\.)*'|`([^`\\\\]|\\\\.)*`)")
  private static let cmtRegex = try? NSRegularExpression(pattern: "(//[^\\n]*|#[^\\n]*|/\\*[\\s\\S]*?\\*/)")
  private static let numRegex = try? NSRegularExpression(pattern: "\\b\\d+(\\.\\d+)?\\b")

  private static func syntaxHighlight(_ code: String) -> AttributedString {
    let ns = NSMutableAttributedString(string: code, attributes: [
      .foregroundColor: NSColor(red: 0.88, green: 0.88, blue: 0.91, alpha: 1),
      .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    ])
    let full = NSRange(location: 0, length: ns.length)
    func colorize(_ rx: NSRegularExpression?, _ color: NSColor) {
      guard let rx else { return }
      for m in rx.matches(in: code, range: full) {
        ns.addAttribute(.foregroundColor, value: color, range: m.range)
      }
    }
    colorize(numRegex, NSColor(red: 0.99, green: 0.73, blue: 0.45, alpha: 1))
    colorize(kwRegex, NSColor(red: 0.78, green: 0.56, blue: 0.99, alpha: 1))
    colorize(strRegex, NSColor(red: 0.53, green: 0.92, blue: 0.67, alpha: 1))
    colorize(cmtRegex, NSColor(red: 0.46, green: 0.46, blue: 0.50, alpha: 1))
    return AttributedString(ns)
  }
}

struct CodeBlockView: View {
  let lang: String
  let code: String
  var streaming = false
  @State private var copied = false
  @State private var copyHover = false

  // T3 MarkdownCodeBlock : rayon 8, fond --input à 32 %, sans bordure en sombre, interligne serré (1,375) ;
  // en-tête pt 6 / pr 6 / pl 12 : langage en monospace 11 px (foreground à 72 %), bouton copier (icône 12 px).
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text(lang.isEmpty ? "text" : lang.lowercased())
          .font(.system(size: 11, design: .monospaced))
          .foregroundColor(T.text.opacity(0.72))
        Spacer()
        Image(systemName: copied ? "checkmark" : "doc.on.doc")
          .font(.system(size: 10.5))
          .foregroundColor(copied ? T.success : (copyHover ? T.text : T.muted))
          .frame(width: 20, height: 20)
          .background(RoundedRectangle(cornerRadius: R.sm).fill(copyHover ? T.accentFill : .clear))
          .contentShape(Rectangle())
          .onHover { copyHover = $0 }
          .pointerStyle(.link)
          .help(copied ? "Copié" : "Copier")
          .onTapGesture {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(code, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
          }
      }
      .padding(.leading, 12).padding(.trailing, 6).padding(.top, 6)

      ScrollView(.horizontal) {
        // Coloré en entier puis découpé aux fins de ligne (voir MDCache.codePieces).
        let pieces = MDCache.shared.codePieces(code, lang: lang)
        VStack(alignment: .leading, spacing: 2.5) {
          ForEach(pieces.indices, id: \.self) { i in
            switch pieces[i] {
            case .lines(let attr):
              Text(attr)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
            case .wide(let segs):
              HStack(alignment: .firstTextBaseline, spacing: 0) {
                ForEach(segs.indices, id: \.self) { j in Text(segs[j]).fixedSize() }
              }
            }
          }
        }
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollIndicators(.never)
    }
    .background(T.codeBg)
    .clipShape(RoundedRectangle(cornerRadius: R.lg))
  }
}

struct StaticMarkdownView: View, Equatable {
  let text: String
  let fontSize: CGFloat
  let isMuted: Bool

  static func == (lhs: StaticMarkdownView, rhs: StaticMarkdownView) -> Bool {
    lhs.text == rhs.text && lhs.fontSize == rhs.fontSize && lhs.isMuted == rhs.isMuted
  }

  var body: some View {
    let chunks = MDCache.shared.chunks(for: text, fontSize: fontSize, muted: isMuted, cache: true)
    // T3 : blocs séparés de 0,65rem (≈ 10 px), interligne leading-relaxed (≈ 6 px de plus à 14 px).
    VStack(alignment: .leading, spacing: 10) {
      ForEach(chunks) { chunk in
        switch chunk {
        case .prose(_, let attr):
          Text(attr)
            .lineSpacing(6)
            .fixedSize(horizontal: false, vertical: true)

        case .code(_, let lang, let code):
          CodeBlockView(lang: lang, code: code, streaming: false)

        case .quote(_, let q):
          // T3 : filet de 2 px (couleur du texte à 35 %), retrait de 0,8rem, texte de la même couleur.
          HStack(alignment: .top, spacing: 12.8) {
            Rectangle().fill(MDCache.bodyTextColor.opacity(0.35)).frame(width: 2)
            Text(q)
              .lineSpacing(6)
              .fixedSize(horizontal: false, vertical: true)
          }

        case .table(_, let headers, let rows):
          ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
              HStack(spacing: 0) {
                ForEach(Array(headers.enumerated()), id: \.offset) { c, h in
                  Text(MDCache.shared.inline(h, fontSize: 14, baseColor: MDCache.strongTextColor, cache: true))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(MDCache.strongTextColor)
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    .frame(minWidth: 115, alignment: .leading)
                  if c < headers.count - 1 { Rectangle().fill(T.border).frame(width: 1) }
                }
              }
              .background(T.surfaceRaised)
              ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                Rectangle().fill(T.border).frame(height: 1)
                HStack(spacing: 0) {
                  ForEach(0..<headers.count, id: \.self) { c in
                    Text(MDCache.shared.inline(c < row.count ? row[c] : "", fontSize: 14, baseColor: MDCache.bodyTextColor, cache: true))
                      .font(.system(size: 14))
                      .foregroundColor(MDCache.bodyTextColor)
                      .padding(.horizontal, 13).padding(.vertical, 8)
                      .frame(minWidth: 115, alignment: .leading)
                    if c < headers.count - 1 { Rectangle().fill(T.border).frame(width: 1) }
                  }
                }
                .background(r % 2 == 1 ? T.surface.opacity(0.6) : .clear)
              }
            }
            .background(T.codeBg)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(T.border, lineWidth: 1))
          }
          .scrollIndicators(.never)
          .padding(.vertical, 4)

        case .rule:
          Rectangle().fill(T.border).frame(height: 1).padding(.vertical, 6)
        }
      }
    }
    .textSelection(.enabled)
  }
}

struct MarkdownView: View, Equatable {
  let text: String
  var fontSize: CGFloat = 15.5
  var textColor: Color = MDCache.bodyTextColor
  var streaming = false

  private var isMuted: Bool { textColor != MDCache.bodyTextColor }

  static func == (lhs: MarkdownView, rhs: MarkdownView) -> Bool {
    lhs.text == rhs.text && lhs.fontSize == rhs.fontSize && lhs.streaming == rhs.streaming
  }

  // En streaming : sépare les paragraphes déjà terminés (mis en cache O(1), jamais recalculés)
  // de la fin en cours d'écriture (affichée en texte brut instantané sans regex ni parser Markdown).
  private func splitStreaming(_ s: String) -> (stable: String, tail: String) {
    guard let r = s.range(of: "\n\n", options: .backwards) else { return ("", s) }
    let prefix = String(s[..<r.lowerBound])
    let fenceCount = prefix.components(separatedBy: "```").count - 1
    if fenceCount % 2 == 1 {
      // Bloc de code ouvert : coupe avant la dernière ouverture ```
      if let openFence = prefix.range(of: "```", options: .backwards),
         let before = prefix[..<openFence.lowerBound].range(of: "\n\n", options: .backwards) {
        return (String(s[..<before.lowerBound]), String(s[before.upperBound...]))
      }
      return ("", s)
    }
    return (prefix, String(s[r.upperBound...]))
  }

  var body: some View {
    if streaming {
      let (stable, tail) = splitStreaming(text)
      VStack(alignment: .leading, spacing: 10) {
        if !stable.isEmpty {
          StaticMarkdownView(text: stable, fontSize: fontSize, isMuted: isMuted).equatable()
        }
        if !tail.isEmpty {
          // La fin en cours peut être un bloc de code entier (des milliers de lignes) : découpée en morceaux.
          LongText(text: tail, size: fontSize, color: textColor, lineSpacing: 6)
        }
      }
    } else {
      StaticMarkdownView(text: text, fontSize: fontSize, isMuted: isMuted).equatable()
    }
  }
}
