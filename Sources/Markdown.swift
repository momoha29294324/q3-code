import SwiftUI
import AppKit

// Rendu Markdown natif façon T3 Code avec sélection souris fluide multi-paragraphes (NSTextView sans scroll).
// Les blocs de prose consécutifs (titres, paragraphes, listes, citations) sont fusionnés en un seul NSTextView
// sélectionnable d'un seul geste de souris, tout en gardant les blocs de code et tableaux dédiés.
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
  case prose(Int, NSAttributedString)
  case code(Int, String, String)
  case table(Int, [String], [[String]])

  var id: Int {
    switch self {
    case .prose(let i, _), .code(let i, _, _), .table(let i, _, _): return i
    }
  }
}

final class MDCache {
  static let shared = MDCache()
  private var chunksCache: [String: [MDChunk]] = [:]
  private var codeCache: [String: AttributedString] = [:]
  private var inlineCache: [String: AttributedString] = [:]
  private var order: [String] = []

  // Couleurs éditoriales façon T3 Code
  static let bodyTextColor = Color(hex: 0xD4D4D8)
  static let strongTextColor = Color(hex: 0xFAFAFA)
  static let codePillBg = Color(hex: 0x1E1E22)
  static let codePillFg = Color(hex: 0xE6E6EB)

  private static let nsBody = NSColor(red: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1)
  private static let nsStrong = NSColor(red: 0xFA / 255.0, green: 0xFA / 255.0, blue: 0xFA / 255.0, alpha: 1)
  private static let nsMuted = NSColor(red: 0x86 / 255.0, green: 0x86 / 255.0, blue: 0x8B / 255.0, alpha: 1)
  private static let nsSideMuted = NSColor(red: 0x98 / 255.0, green: 0x98 / 255.0, blue: 0x9E / 255.0, alpha: 1)
  private static let nsLink = NSColor(red: 0x51 / 255.0, green: 0xA2 / 255.0, blue: 0xFF / 255.0, alpha: 1)
  private static let nsCodeBg = NSColor(red: 0x1E / 255.0, green: 0x1E / 255.0, blue: 0x22 / 255.0, alpha: 1)
  private static let nsCodeFg = NSColor(red: 0xE6 / 255.0, green: 0xE6 / 255.0, blue: 0xEB / 255.0, alpha: 1)
  private static let nsRule = NSColor(red: 0x26 / 255.0, green: 0x26 / 255.0, blue: 0x2A / 255.0, alpha: 1)

  func purge() {
    chunksCache.removeAll(keepingCapacity: false)
    inlineCache.removeAll(keepingCapacity: false)
    codeCache.removeAll(keepingCapacity: false)
    order.removeAll(keepingCapacity: false)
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

  func inline(_ text: String, cache: Bool = true) -> AttributedString {
    if let hit = inlineCache[text] { return hit }
    let prepared = Self.autolinkLocalPaths(text)
    var attr = (try? AttributedString(markdown: prepared, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    for run in attr.runs {
      if let intent = run.inlinePresentationIntent {
        if intent.contains(.code) {
          attr[run.range].font = .system(size: 13.5, design: .monospaced)
          attr[run.range].foregroundColor = Self.codePillFg
          attr[run.range].backgroundColor = Self.codePillBg
        }
        if intent.contains(.stronglyEmphasized) {
          attr[run.range].foregroundColor = Self.strongTextColor
        }
      }
      if run.link != nil { attr[run.range].foregroundColor = T.link }
    }
    if cache && text.count < 8_000 {
      if inlineCache.count > 80 { inlineCache.removeAll(keepingCapacity: false) }
      inlineCache[text] = attr
    }
    return attr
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

  private static func buildChunks(_ blocks: [MDBlock], fontSize: CGFloat, muted: Bool) -> [MDChunk] {
    var out: [MDChunk] = []
    var cur = NSMutableAttributedString()
    var cid = 0
    func nextId() -> Int { cid += 1; return cid }

    func flushProse() {
      guard cur.length > 0 else { return }
      // Enlève le saut de ligne final excédentaire
      while cur.length > 0 && cur.string.hasSuffix("\n") {
        cur.deleteCharacters(in: NSRange(location: cur.length - 1, length: 1))
      }
      if cur.length > 0 {
        out.append(.prose(nextId(), NSAttributedString(attributedString: cur)))
      }
      cur = NSMutableAttributedString()
    }

    let baseColor = muted ? nsSideMuted : nsBody
    let boldColor = muted ? nsBody : nsStrong

    func appendLine(_ str: NSAttributedString, style: NSParagraphStyle) {
      let piece = NSMutableAttributedString(attributedString: str)
      piece.append(NSAttributedString(string: "\n"))
      piece.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: piece.length))
      cur.append(piece)
    }

    for (idx, b) in blocks.enumerated() {
      let isFirstInProse = (cur.length == 0)
      switch b {
      case .code(let lang, let code):
        flushProse()
        out.append(.code(nextId(), lang, code))

      case .table(let headers, let rows):
        flushProse()
        out.append(.table(nextId(), headers, rows))

      case .paragraph(let p):
        let st = NSMutableParagraphStyle()
        st.lineSpacing = 6.5
        st.paragraphSpacing = 12
        appendLine(inlineNS(p, fontSize: fontSize, baseColor: baseColor, boldColor: boldColor), style: st)

      case .heading(let lvl, let h):
        let sz: CGFloat = lvl == 1 ? 21 : (lvl == 2 ? 18 : (lvl == 3 ? 16.5 : 15.5))
        let st = NSMutableParagraphStyle()
        st.lineSpacing = 4
        st.paragraphSpacingBefore = isFirstInProse ? 0 : (lvl <= 2 ? 10 : 6)
        st.paragraphSpacing = 8
        appendLine(inlineNS(h, fontSize: sz, weight: .semibold, baseColor: boldColor, boldColor: boldColor), style: st)

      case .bullet(let items):
        for (i, it) in items.enumerated() {
          let isLast = (i == items.count - 1)
          let indent = CGFloat(it.0) * 18
          let st = NSMutableParagraphStyle()
          st.lineSpacing = 6
          st.firstLineHeadIndent = 6 + indent
          st.headIndent = 22 + indent
          st.paragraphSpacing = isLast ? 12 : 7
          let line = NSMutableAttributedString(
            string: (it.0 == 0 ? "•  " : "◦  "),
            attributes: [.font: NSFont.systemFont(ofSize: fontSize - 1, weight: .bold), .foregroundColor: nsMuted]
          )
          line.append(inlineNS(it.1, fontSize: fontSize, baseColor: baseColor, boldColor: boldColor))
          appendLine(line, style: st)
        }

      case .ordered(let items):
        for (i, it) in items.enumerated() {
          let isLastItem = (i == items.count - 1)
          let st = NSMutableParagraphStyle()
          st.lineSpacing = 6
          st.firstLineHeadIndent = 4
          st.headIndent = 28
          st.paragraphSpacing = it.2.isEmpty ? (isLastItem ? 12 : 9) : 6
          let numFont = NSFont.monospacedDigitSystemFont(ofSize: fontSize - 0.5, weight: .medium)
          let line = NSMutableAttributedString(
            string: "\(it.0)  ",
            attributes: [.font: numFont, .foregroundColor: nsSideMuted]
          )
          line.append(inlineNS(it.1, fontSize: fontSize, baseColor: baseColor, boldColor: boldColor))
          appendLine(line, style: st)

          for (j, sub) in it.2.enumerated() {
            let isLastSub = (j == it.2.count - 1)
            let subIndent = CGFloat(sub.0) * 16
            let sst = NSMutableParagraphStyle()
            sst.lineSpacing = 6
            sst.firstLineHeadIndent = 30 + subIndent
            sst.headIndent = 46 + subIndent
            sst.paragraphSpacing = isLastSub ? (isLastItem ? 12 : 10) : 6
            let sline = NSMutableAttributedString(
              string: "•  ",
              attributes: [.font: NSFont.systemFont(ofSize: fontSize - 1, weight: .bold), .foregroundColor: nsMuted]
            )
            sline.append(inlineNS(sub.1, fontSize: fontSize, baseColor: baseColor, boldColor: boldColor))
            appendLine(sline, style: sst)
          }
        }

      case .quote(let q):
        let st = NSMutableParagraphStyle()
        st.lineSpacing = 6
        st.firstLineHeadIndent = 14
        st.headIndent = 14
        st.paragraphSpacing = 12
        let line = NSMutableAttributedString(
          string: "│ ",
          attributes: [.font: NSFont.systemFont(ofSize: fontSize, weight: .bold), .foregroundColor: nsRule]
        )
        line.append(inlineNS(q, fontSize: fontSize - 0.5, baseColor: nsSideMuted, boldColor: nsBody))
        appendLine(line, style: st)

      case .rule:
        let st = NSMutableParagraphStyle()
        st.paragraphSpacingBefore = idx == 0 ? 0 : 4
        st.paragraphSpacing = 12
        let line = NSAttributedString(
          string: "────────────────────────",
          attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: nsRule]
        )
        appendLine(line, style: st)
      }
    }

    flushProse()
    return out
  }

  private static func fontWithTraits(size: CGFloat, weight: NSFont.Weight, italic: Bool) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    if !italic { return base }
    let desc = base.fontDescriptor.withSymbolicTraits(.italic)
    return NSFont(descriptor: desc, size: size) ?? base
  }

  private static func inlineNS(
    _ text: String,
    fontSize: CGFloat,
    weight: NSFont.Weight = .regular,
    baseColor: NSColor,
    boldColor: NSColor
  ) -> NSAttributedString {
    let prepared = autolinkLocalPaths(text)
    guard let parsed = try? AttributedString(markdown: prepared, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
      return NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: fontSize, weight: weight), .foregroundColor: baseColor])
    }

    let out = NSMutableAttributedString()
    for run in parsed.runs {
      let chunk = String(parsed[run.range].characters)
      let intent = run.inlinePresentationIntent ?? []
      let isCode = intent.contains(.code)
      let isBold = intent.contains(.stronglyEmphasized) || weight == .semibold
      let isItalic = intent.contains(.emphasized)
      let isStrike = intent.contains(.strikethrough)

      var attrs: [NSAttributedString.Key: Any] = [:]
      if isCode {
        attrs[.font] = NSFont.monospacedSystemFont(ofSize: max(12.5, fontSize - 2), weight: .regular)
        attrs[.foregroundColor] = nsCodeFg
        attrs[.backgroundColor] = nsCodeBg
      } else {
        attrs[.font] = fontWithTraits(size: fontSize, weight: isBold ? .semibold : weight, italic: isItalic)
        attrs[.foregroundColor] = isBold ? boldColor : baseColor
      }
      if isStrike {
        attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
      }
      if let link = run.link {
        attrs[.link] = link
        attrs[.foregroundColor] = nsLink
      }

      if isCode {
        out.append(NSAttributedString(string: "\u{2009}\(chunk)\u{2009}", attributes: attrs))
      } else {
        out.append(NSAttributedString(string: chunk, attributes: attrs))
      }
    }
    return out
  }

  func highlight(_ code: String, lang: String, cache: Bool = true) -> AttributedString {
    let key = lang + "\0" + code
    if let hit = codeCache[key] { return hit }
    let attr = Self.syntaxHighlight(code)
    if cache && code.count < 16_000 {
      if codeCache.count > 28 { codeCache.removeAll(keepingCapacity: false) }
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
      .font: NSFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)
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

// NSTextView léger en lecture seule : permet le cliquer-glisser fluide sur toute une réponse multi-paragraphes
// sans jamais déplacer la fenêtre, et gère les liens nativement (⌘C / clic droit Copier).
final class ProseTextView: NSTextView {
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct SelectableProseView: NSViewRepresentable {
  let attributed: NSAttributedString

  func makeNSView(context: Context) -> ProseTextView {
    let tv = ProseTextView()
    tv.isEditable = false
    tv.isSelectable = true
    tv.drawsBackground = false
    tv.isRichText = true
    tv.importsGraphics = false
    tv.textContainerInset = .zero
    tv.textContainer?.lineFragmentPadding = 0
    tv.textContainer?.widthTracksTextView = false
    tv.isHorizontallyResizable = false
    tv.isVerticallyResizable = false
    tv.linkTextAttributes = [
      .foregroundColor: NSColor(red: 0x51 / 255.0, green: 0xA2 / 255.0, blue: 0xFF / 255.0, alpha: 1),
      .cursor: NSCursor.pointingHand
    ]
    tv.selectedTextAttributes = [
      .backgroundColor: NSColor(red: 0x34 / 255.0, green: 0x6B / 255.0, blue: 0xF1 / 255.0, alpha: 0.42),
      .foregroundColor: NSColor.white
    ]
    tv.textStorage?.setAttributedString(attributed)
    return tv
  }

  func updateNSView(_ tv: ProseTextView, context: Context) {
    if tv.attributedString() != attributed {
      tv.textStorage?.setAttributedString(attributed)
    }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: ProseTextView, context: Context) -> CGSize? {
    let w = max(120, proposal.width ?? 680)
    guard let tc = tv.textContainer, let lm = tv.layoutManager else { return CGSize(width: w, height: 20) }
    if abs(tc.containerSize.width - w) > 0.5 {
      tc.containerSize = NSSize(width: w, height: .greatestFiniteMagnitude)
    }
    lm.ensureLayout(for: tc)
    let h = ceil(lm.usedRect(for: tc).height)
    return CGSize(width: w, height: max(18, h + 2))
  }
}

struct CodeBlockView: View {
  let lang: String
  let code: String
  var streaming = false
  @State private var copied = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text(lang.isEmpty ? "code" : lang.lowercased())
          .font(.system(size: 12.5, weight: .medium, design: .monospaced))
          .foregroundColor(T.muted)
        Spacer()
        HStack(spacing: 5) {
          Image(systemName: copied ? "checkmark" : "doc.on.doc")
            .font(.system(size: 12))
            .foregroundColor(copied ? T.success : T.muted)
          Text(copied ? "Copié" : "Copier")
            .font(.system(size: 12.5, weight: .medium))
            .foregroundColor(copied ? T.success : T.muted)
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .clickable(6)
        .onTapGesture {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(code, forType: .string)
          copied = true
          DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        }
      }
      .padding(.horizontal, 13).padding(.vertical, 8)
      .background(T.codeHeader)

      Rectangle().fill(T.border).frame(height: 1)

      ScrollView(.horizontal) {
        Text(MDCache.shared.highlight(code, lang: lang, cache: !streaming))
          .lineSpacing(5)
          .textSelection(.enabled)
          .padding(.horizontal, 15).padding(.vertical, 13)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollIndicators(.never)
    }
    .background(T.codeBg)
    .clipShape(RoundedRectangle(cornerRadius: 11))
    .overlay(RoundedRectangle(cornerRadius: 11).stroke(T.border, lineWidth: 1))
    .padding(.vertical, 4)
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

  var body: some View {
    let cache = !streaming
    let chunks = MDCache.shared.chunks(for: text, fontSize: fontSize, muted: isMuted, cache: cache)
    VStack(alignment: .leading, spacing: 10) {
      ForEach(chunks) { chunk in
        switch chunk {
        case .prose(_, let attr):
          SelectableProseView(attributed: attr)

        case .code(_, let lang, let code):
          CodeBlockView(lang: lang, code: code, streaming: streaming)

        case .table(_, let headers, let rows):
          ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
              HStack(spacing: 0) {
                ForEach(Array(headers.enumerated()), id: \.offset) { c, h in
                  Text(MDCache.shared.inline(h, cache: cache))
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
                    Text(MDCache.shared.inline(c < row.count ? row[c] : "", cache: cache))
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
          .textSelection(.enabled)
          .padding(.vertical, 4)
        }
      }
    }
  }
}
