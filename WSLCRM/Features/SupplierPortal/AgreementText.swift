import Foundation
import SwiftUI

/// An agreement's text as native paragraphs. It is a legal document, so no words are ever left out: a tag this
/// doesn't know only loses its look, never its text.
enum AgreementText {
    struct Block: Identifiable, Equatable {
        enum Kind: Equatable { case heading(Int), paragraph, rule }

        let id: Int
        var kind: Kind
        var text: AttributedString
        /// "1." or "•" for a list item.
        var marker: String?
        var indent = 0
        var centred = false

        var plain: String { String(text.characters) }
    }

    private static let blockTags: Set<String> = ["p", "div", "section", "article", "header", "footer", "blockquote", "pre",
                                                 "ul", "ol", "li", "table", "thead", "tbody", "tfoot", "tr", "dl", "dt", "dd",
                                                 "h1", "h2", "h3", "h4", "h5", "h6", "figure", "figcaption"]

    static func blocks(_ html: String) -> [Block] {
        var builder = Builder()
        for token in RichHTMLParser.tokenize(html) {
            switch token {
            case .text(let text): builder.append(text)
            case .open(let name, let attributes, let selfClosing): builder.open(name, attributes, selfClosing: selfClosing)
            case .close(let name): builder.close(name)
            }
        }
        builder.flush()
        return builder.blocks
    }

    private struct Builder {
        var blocks: [Block] = []
        private var text = AttributedString()
        private var bold = 0, italic = 0, underline = 0
        private var lists: [(ordered: Bool, count: Int)] = []
        private var marker: String?
        private var heading: Int?
        private var centred = false

        mutating func append(_ raw: String) {
            var run = raw.replacingOccurrences(of: #"[ \t\r\n]+"#, with: " ", options: .regularExpression)
            let last = text.characters.last
            if last == nil || last == " " || last == "\n", run.first == " " { run.removeFirst() }
            add(run)
        }

        private mutating func add(_ run: String) {
            guard !run.isEmpty else { return }
            var piece = AttributedString(run)
            var intent: InlinePresentationIntent = []
            if bold > 0 { intent.insert(.stronglyEmphasized) }
            if italic > 0 { intent.insert(.emphasized) }
            if !intent.isEmpty { piece.inlinePresentationIntent = intent }
            if underline > 0 { piece.underlineStyle = .single }
            text += piece
        }

        mutating func open(_ name: String, _ attributes: [String: String], selfClosing: Bool) {
            if AgreementText.blockTags.contains(name) {
                flush()
                centred = RichHTMLParser.style(attributes)["text-align"] == "center" || attributes["align"] == "center"
                if name.count == 2, name.first == "h", let level = name.last?.wholeNumberValue { heading = level }
            }
            switch name {
            case "br": add("\n")
            case "hr":
                flush()
                blocks.append(Block(id: blocks.count, kind: .rule, text: AttributedString()))
            case "td", "th": if !text.characters.isEmpty { add("  |  ") }
            case "img": if let alt = attributes["alt"]?.trimmedOrNil { add(alt) }
            case "ul", "ol": lists.append((name == "ol", (attributes["start"].flatMap(Int.init) ?? 1) - 1))
            case "li":
                guard let last = lists.indices.last else { marker = "•"; break }
                lists[last].count += 1
                marker = lists[last].ordered ? "\(lists[last].count)." : "•"
            default: break
            }
            if !selfClosing { count(name, 1) }
        }

        mutating func close(_ name: String) {
            if AgreementText.blockTags.contains(name) {
                flush()
                heading = nil
                centred = false
                if name == "ul" || name == "ol", !lists.isEmpty { lists.removeLast() }
                if name == "li" { marker = nil }
            }
            count(name, -1)
        }

        private mutating func count(_ name: String, _ by: Int) {
            switch name {
            case "strong", "b", "th": bold = max(0, bold + by)
            case "em", "i": italic = max(0, italic + by)
            case "u": underline = max(0, underline + by)
            default: break
            }
        }

        /// Ends the paragraph being read, if it has any words.
        mutating func flush() {
            while let last = text.characters.last, last.isWhitespace { text.characters.removeLast() }
            guard !text.characters.isEmpty else { return }
            blocks.append(Block(id: blocks.count, kind: heading.map(Block.Kind.heading) ?? .paragraph, text: text,
                                marker: marker, indent: lists.count, centred: centred))
            marker = nil
            text = AttributedString()
        }
    }
}

/// The agreement on white paper, dark ink, whatever the app's appearance: it's the document they sign.
struct AgreementDocumentView: View {
    private let blocks: [AgreementText.Block]

    init(html: String) { blocks = AgreementText.blocks(html) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks) { block in
                switch block.kind {
                case .rule: Divider()
                case .heading(let level):
                    words(block)
                        .font(level == 1 ? .wsTitle3.bold() : .wsHeadline)
                        .padding(.top, level == 1 ? 0 : 6)
                        .accessibilityAddTraits(.isHeader)
                case .paragraph:
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let marker = block.marker { Text(marker).font(.wsSubheadline) }
                        words(block).font(.wsSubheadline)
                    }
                    .padding(.leading, CGFloat(max(0, block.indent - (block.marker == nil ? 0 : 1))) * 18)
                }
            }
        }
        .foregroundStyle(Color.black)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.gray.opacity(0.35)))
        .environment(\.colorScheme, .light)
        .textSelection(.enabled)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agreement.document")
    }

    private func words(_ block: AgreementText.Block) -> some View {
        Text(block.text)
            .multilineTextAlignment(block.centred ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: block.centred ? .center : .leading)
    }
}
