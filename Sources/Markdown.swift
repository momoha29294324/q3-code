import SwiftUI
import AppKit

// Rendu Markdown natif rapide avec cache (blocs de code colorés + copier, titres, listes, citations, tableaux).
enum MDBlock: Identifiable {
  case paragraph(Int, String)
  case heading(Int, Int, String)
  case code(Int, String, String)
  case bullet(Int, [(Int, String)])
  case ordered(Int, [(String, String)])
  case quote(Int, String)
  case table(Int, [String], [[String]])
  case rule(Int)

  var id: Int {
    switch self {
    case .paragraph(let i, _), .heading(let i, _, _), .code(let i, _, _),
         .bullet(let i, _), .ordered(let i, _), .quote(let i, _),
         .table(let i, _, _), .rule(let i):
      return i
    }
  }
}

final class MDCache {
  static let shared = MDCache()
  private var blocksCache: [String: [MDBlock]] = [:]
  private var inlineCache: [String: AttributedString] = [:]
  private var codeCache: [String: AttributedString] = [:]
  private var order: [String] = []

  func purge() {
    blocksCache.removeAll(keepingCapacity: false)
    inlineCache.removeAll(keepingCapacity: false)
    codeCache.removeAll(keepingCapacity: false)
    order.removeAll(keepingCapacity: false)
  }

  func blocks(for text: String, cache: Bool = true) -> [MDBlock] {
    if let hit = blocksCache[text] { return hit }
    let parsed = Self.parse(text)
    if cache && text.count < 40_000 {
      blocksCache[text] = parsed
      order.append(text)
      if order.count > 32 {
        let old = order.removeFirst()
        blocksCache.removeValue(forKey: old)
      }
    }
    return parsed
  }

  func inline(_ text: String, cache: Bool = true) -> AttributedString {
    if let hit = inlineCache[text] { return hit }
    var attr = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    for run in attr.runs {
      if run.inlinePresentationIntent?.contains(.code) == true {
        attr[run.range].font = .system(size: 14, design: .monospaced)
        attr[run.range].foregroundColor = Color(hex: 0xE2E2E8)
        attr[run.range].backgroundColor = Color(hex: 0x1E1E22)
      }
      if run.link != nil {
        attr[run.range].foregroundColor = T.link
      }
    }
    if cache && text.count < 8_000 {
      if inlineCache.count > 80 { inlineCache.removeAll(keepingCapacity: false) }
      inlineCache[text] = attr
    }
    return attr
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
    var bid = 0
    func nextId() -> Int { bid += 1; return bid }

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
        out.append(.code(nextId(), lang, codeLines.joined(separator: "\n")))
        continue
      }

      if trimmed == "---" || trimmed == "***" || trimmed == "___" {
        out.append(.rule(nextId()))
        i += 1
        continue
      }

      if trimmed.hasPrefix("#") {
        var lvl = 0
        for ch in trimmed { if ch == "#" { lvl += 1 } else { break } }
        if lvl >= 1 && lvl <= 6 {
          let rest = trimmed.dropFirst(lvl)
          if rest.first == " " || rest.isEmpty {
            out.append(.heading(nextId(), lvl, rest.trimmingCharacters(in: .whitespaces)))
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
        out.append(.quote(nextId(), qLines.joined(separator: "\n")))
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
        out.append(.table(nextId(), headers, rows))
        continue
      }

      if isBulletLine(line) != nil {
        var items: [(Int, String)] = []
        while i < lines.count, let b = isBulletLine(lines[i]) {
          items.append(b)
          i += 1
        }
        out.append(.bullet(nextId(), items))
        continue
      }

      if isOrderedLine(line) != nil {
        var items: [(String, String)] = []
        while i < lines.count, let o = isOrderedLine(lines[i]) {
          items.append(o)
          i += 1
        }
        out.append(.ordered(nextId(), items))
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
      out.append(.paragraph(nextId(), pLines.joined(separator: "\n")))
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
      .padding(.horizontal, 12).padding(.vertical, 7)
      .background(T.codeHeader)

      Rectangle().fill(T.border).frame(height: 1)

      ScrollView(.horizontal) {
        Text(MDCache.shared.highlight(code, lang: lang, cache: !streaming))
          .lineSpacing(4.5)
          .textSelection(.enabled)
          .padding(.horizontal, 14).padding(.vertical, 12)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .hideScrollbars()
    }
    .background(T.codeBg)
    .clipShape(RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(T.border, lineWidth: 1))
    .padding(.vertical, 4)
  }
}

struct MarkdownView: View, Equatable {
  let text: String
  var fontSize: CGFloat = 15.5
  var textColor: Color = T.text
  var streaming = false

  static func == (lhs: MarkdownView, rhs: MarkdownView) -> Bool {
    lhs.text == rhs.text && lhs.fontSize == rhs.fontSize && lhs.streaming == rhs.streaming
  }

  var body: some View {
    let cache = !streaming
    let blocks = MDCache.shared.blocks(for: text, cache: cache)
    VStack(alignment: .leading, spacing: 10) {
      ForEach(blocks) { block in
        switch block {
        case .paragraph(_, let p):
          Text(MDCache.shared.inline(p, cache: cache))
            .font(.system(size: fontSize))
            .foregroundColor(textColor)
            .lineSpacing(5)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)

        case .heading(_, let lvl, let h):
          let sz: CGFloat = lvl == 1 ? 21 : (lvl == 2 ? 18 : (lvl == 3 ? 16.5 : 15.5))
          Text(MDCache.shared.inline(h, cache: cache))
            .font(.system(size: sz, weight: .semibold))
            .foregroundColor(T.text)
            .padding(.top, lvl <= 2 ? 6 : 3)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)

        case .code(_, let lang, let code):
          CodeBlockView(lang: lang, code: code, streaming: streaming)

        case .bullet(_, let items):
          VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
              HStack(alignment: .top, spacing: 9) {
                Text(it.0 == 0 ? "•" : "◦")
                  .font(.system(size: fontSize, weight: .semibold))
                  .foregroundColor(T.muted)
                  .frame(width: 12, alignment: .center)
                Text(MDCache.shared.inline(it.1, cache: cache))
                  .font(.system(size: fontSize))
                  .foregroundColor(textColor)
                  .lineSpacing(4.5)
                  .textSelection(.enabled)
                  .fixedSize(horizontal: false, vertical: true)
              }
              .padding(.leading, CGFloat(it.0) * 16 + 4)
            }
          }

        case .ordered(_, let items):
          VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
              HStack(alignment: .top, spacing: 8) {
                Text(it.0)
                  .font(.system(size: fontSize - 0.5, weight: .medium).monospacedDigit())
                  .foregroundColor(T.muted)
                  .frame(minWidth: 22, alignment: .trailing)
                Text(MDCache.shared.inline(it.1, cache: cache))
                  .font(.system(size: fontSize))
                  .foregroundColor(textColor)
                  .lineSpacing(4.5)
                  .textSelection(.enabled)
                  .fixedSize(horizontal: false, vertical: true)
              }
              .padding(.leading, 2)
            }
          }

        case .quote(_, let q):
          HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 1).fill(T.borderStrong).frame(width: 2.5)
            Text(MDCache.shared.inline(q, cache: cache))
              .font(.system(size: fontSize - 0.5))
              .foregroundColor(T.textSecondary)
              .lineSpacing(4.5)
              .textSelection(.enabled)
              .fixedSize(horizontal: false, vertical: true)
          }
          .padding(.vertical, 2)

        case .table(_, let headers, let rows):
          ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
              HStack(spacing: 0) {
                ForEach(Array(headers.enumerated()), id: \.offset) { c, h in
                  Text(MDCache.shared.inline(h, cache: cache))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(T.text)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(minWidth: 110, alignment: .leading)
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
                      .foregroundColor(T.textSecondary)
                      .padding(.horizontal, 12).padding(.vertical, 7)
                      .frame(minWidth: 110, alignment: .leading)
                    if c < headers.count - 1 { Rectangle().fill(T.border).frame(width: 1) }
                  }
                }
                .background(r % 2 == 1 ? T.surface.opacity(0.6) : .clear)
              }
            }
            .background(T.codeBg)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(T.border, lineWidth: 1))
          }
          .hideScrollbars()
          .padding(.vertical, 4)

        case .rule:
          Rectangle().fill(T.border).frame(height: 1).padding(.vertical, 4)
        }
      }
    }
  }
}
