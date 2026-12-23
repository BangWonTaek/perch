import Foundation

/// 마크다운을 화면에 그릴 덩어리로 나눈 것. 해석은 Foundation에 맡긴다.
struct MarkdownBlock: Equatable {
    enum Kind: Equatable {
        case paragraph, heading(Int), code, rule
        /// 첫 줄이 머리글이다.
        case table([[AttributedString]])
    }
    var kind: Kind
    var text = AttributedString()
    /// 목록 깊이. 목록 밖이면 0
    var depth = 0
    /// 목록 항목의 첫 덩어리에만 있다.
    var marker: String?
    var quoted = false

    static func parse(_ source: String) -> [MarkdownBlock] {
        guard let parsed = try? AttributedString(markdown: source, options: .init(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)) else {
            return [MarkdownBlock(kind: .paragraph, text: AttributedString(source))]
        }
        var blocks: [MarkdownBlock] = []
        var seenItems = Set<Int>()
        var lastTable: Int?

        for (intent, range) in parsed.runs[\.presentationIntent] {
            var block = MarkdownBlock(kind: .paragraph)
            var item: (id: Int, ordinal: Int)?
            var ordered: Bool?
            var table: (id: Int, columns: Int)?
            var row = 0, column = 0

            // 안쪽 요소부터 나온다.
            for part in intent?.components ?? [] {
                switch part.kind {
                case .header(let level): block.kind = .heading(level)
                case .codeBlock: block.kind = .code
                case .thematicBreak: block.kind = .rule
                case .blockQuote: block.quoted = true
                case .listItem(let ordinal): if item == nil { item = (part.identity, ordinal) }
                case .orderedList: block.depth += 1; ordered = ordered ?? true
                case .unorderedList: block.depth += 1; ordered = ordered ?? false
                case .table(let columns): table = (part.identity, columns.count)
                case .tableRow(let index): row = index
                case .tableCell(let index): column = index
                default: break
                }
            }

            block.text = block.kind == .code ? trimmed(parsed[range]) : styled(AttributedString(parsed[range]))
            if let item, seenItems.insert(item.id).inserted {
                block.marker = ordered == true ? "\(item.ordinal)." : "•"
                for (box, mark) in [("[ ] ", "☐"), ("[x] ", "☑"), ("[X] ", "☑")] where String(block.text.characters).hasPrefix(box) {
                    block.text.characters.removeFirst(box.count)
                    block.marker = mark
                }
            }

            guard let table, column < table.columns else {
                lastTable = nil
                blocks.append(block)
                continue
            }
            // 빈 칸은 해석 결과에 나오지 않으므로 줄과 칸 번호로 자리를 찾는다.
            var rows: [[AttributedString]] = []
            if lastTable == table.id, case .table(let earlier)? = blocks.last?.kind {
                rows = earlier
                blocks.removeLast()
            }
            while rows.count <= row { rows.append(Array(repeating: AttributedString(), count: table.columns)) }
            rows[row][column] = block.text
            block.kind = .table(rows)
            block.text = AttributedString()
            blocks.append(block)
            lastTable = table.id
        }
        return blocks
    }

    private static func trimmed(_ code: AttributedSubstring) -> AttributedString {
        var text = String(code.characters)
        while text.hasSuffix("\n") { text.removeLast() }
        return AttributedString(text)
    }

    private static func styled(_ source: AttributedString) -> AttributedString {
        var text = source
        while text.characters.last == "\n" { text.characters.removeLast() }
        // 표준에서는 줄바꿈 하나가 공백이 되지만, Claude Code처럼 그대로 줄을 바꾼다.
        while let run = text.runs.first(where: { $0.inlinePresentationIntent?.contains(.softBreak) == true }) {
            var newline = AttributedString("\n")
            newline.inlinePresentationIntent = .lineBreak
            text.replaceSubrange(run.range, with: newline)
        }
        // `**이것(예시)**은`처럼 기호 뒤에 조사가 붙으면 표준 규칙으로는 굵게 되지 않아 직접 처리한다.
        var start = text.startIndex
        while let found = text[start...].range(of: #"\*\*[^\s*](?:[^*\n]*[^\s*])?\*\*"#, options: .regularExpression) {
            // 별표 자체가 코드 안에 있으면 그대로 둔다.
            let isCode = [text[found].runs.first, text[found].runs.last].contains { $0?.inlinePresentationIntent?.contains(.code) == true }
            if isCode { start = found.upperBound; continue }
            var inner = AttributedString(text[text.index(found.lowerBound, offsetByCharacters: 2)..<text.index(found.upperBound, offsetByCharacters: -2)])
            for run in inner.runs {
                inner[run.range].inlinePresentationIntent = (run.inlinePresentationIntent ?? []).union(.stronglyEmphasized)
            }
            let offset = text.characters.distance(from: text.startIndex, to: found.lowerBound) + inner.characters.count
            text.replaceSubrange(found, with: inner)
            start = text.index(text.startIndex, offsetByCharacters: offset)
        }
        return text
    }
}
