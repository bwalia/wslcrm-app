import XCTest
@testable import WSLCRM

/// The designer's page and compiler (Features/Invoices/Templates/TemplateBuilder.swift) against the web's own.
/// `Fixtures/template_builder_compile.json` is made by `scripts/gen-template-builder-fixtures.mjs`, which runs
/// opsapi-dashboard's builder/model.ts and compile.ts (opsapi main) in node and writes
/// `[{ name, doc, html, css, footer_html, margins, editor_html, align }]`: each ready-made design for invoices and orders,
/// pages that use every other setting, awkward numbers, the customer's VAT number on and off, grids lined up with the
/// items table, lines with an empty detail, and a page with every field, with what the TypeScript made of them. The
/// Swift output must match it character for character, so a template designed in the app prints and opens in the web's
/// designer exactly as one designed there.
final class TemplateBuilderTests: XCTestCase {
    struct Case: Decodable {
        let name: String
        let doc: JSONValue
        let html: String
        let css: String
        // swiftlint:disable:next identifier_name
        let footer_html: String
        let margins: [String: String]
        // swiftlint:disable:next identifier_name
        let editor_html: String
        /// What model.ts `alignToItems` says for each piece, in order (nil: nothing to line up with).
        let align: [Aligned?]
    }

    struct Aligned: Decodable, Equatable {
        let x: Double
        let w: Double
        let valueWidth: Double
    }

    private func cases() throws -> [Case] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "template_builder_compile", withExtension: "json"))
        return try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
    }

    private func doc(_ json: JSONValue) throws -> BuilderDoc {
        try JSONDecoder().decode(BuilderDoc.self, from: JSONEncoder().encode(json))
    }

    func testTheCompilerMatchesTheWebCharacterForCharacter() throws {
        let all = try cases()
        XCTAssertEqual(all.count, 19)
        for c in all {
            let d = try doc(c.doc)
            let out = TemplateCompiler.compile(d)
            XCTAssertEqual(out.html, c.html, "\(c.name): html")
            XCTAssertEqual(out.css, c.css, "\(c.name): css")
            XCTAssertEqual(out.footerHTML, c.footer_html, "\(c.name): footer")
            XCTAssertEqual(out.marginTB, c.margins["tb"], "\(c.name): margins")
            XCTAssertEqual(out.marginLR, c.margins["lr"], "\(c.name): margins")
            XCTAssertEqual(TemplateCompiler.compile(d, editor: true).html, c.editor_html, "\(c.name): editor html")
            if out.html != c.html { firstDifference(out.html, c.html, c.name) }
        }
    }

    func testLiningUpWithTheItemsTableMatchesTheWeb() throws {
        for c in try cases() {
            let d = try doc(c.doc)
            XCTAssertEqual(d.pieces.count, c.align.count, c.name)
            for (p, web) in zip(d.pieces, c.align) {
                let mine = d.alignToItems(p).map { Aligned(x: $0.x, w: $0.w, valueWidth: $0.valueWidth) }
                XCTAssertEqual(mine, web, "\(c.name): \(p.id)")
            }
        }
        // The Boxed design's grids start on a column line: Unit price + Amount for invoices, Qty + Unit price + Amount for orders.
        let boxed = BuilderPresets.make("boxed", .invoice)
        let totals = try XCTUnwrap(boxed.pieces.first { $0.type == .totals })
        XCTAssertEqual([totals.x, totals.w, totals.style.valueWidth], [118.8, 61.2, 27])
        XCTAssertEqual(BuilderPresets.make("boxed", .order).pieces.first { $0.type == .details }?.x, 109.8)
    }

    func testTheCustomersVATNumberPrintsUnderBillToUnlessSwitchedOff() throws {
        let line = "{% if customer.vat_number %}<div>VAT number: {{ customer.vat_number }}</div>{% endif %}"
        var d = BuilderPresets.make("boxed", .invoice)
        let i = try XCTUnwrap(d.pieces.firstIndex { $0.type == .customer })
        XCTAssertEqual(d.pieces[i].show?["vat"], true, "on for a new customer box")
        XCTAssertTrue(TemplateCompiler.compile(d).html.contains(line))
        d.pieces[i].show?["vat"] = nil
        XCTAssertTrue(TemplateCompiler.compile(d).html.contains(line), "a box saved before the line existed prints it, as on the web")
        d.pieces[i].show?["vat"] = false
        XCTAssertFalse(TemplateCompiler.compile(d).html.contains("customer.vat_number"))
        XCTAssertEqual(BuilderCatalog.info(.customer).lines?(.invoice).last?.1, "VAT number", "the designer can switch it off")
    }

    func testSavingKeepsWhatANewerWebDesignerWroteThatTheAppDoesntKnow() throws {
        let web = try XCTUnwrap(cases().first { $0.name == "every-field-invoice" }).doc
        // The web saved fields this app has never heard of, at every level.
        guard case .object(var page) = web else { return XCTFail("not an object") }
        func add(_ value: JSONValue, _ key: String, _ extra: JSONValue) -> JSONValue {
            guard case .object(var o) = value else { return value }
            o[key] = extra
            return .object(o)
        }
        func edit(_ key: String, _ change: (JSONValue) -> JSONValue) { page[key] = change(page[key] ?? .null) }
        page["watermark"] = .object(["text": .string("DRAFT")])
        page["dropped"] = .null
        edit("page") { add($0, "bleed", .number(3)) }
        edit("footer") { add($0, "align", .string("right")) }
        edit("items") { add($0, "totalsRow", .bool(true)) }
        edit("items") { items in
            guard case .array(let cols)? = items["columns"] else { return items }
            return add(items, "columns", .array(cols.map { $0["key"] == .string("unit") ? add($0, "format", .string("0.00")) : $0 }))
        }
        edit("pieces") { pieces in
            guard case .array(let all) = pieces else { return pieces }
            return .array(all.map { p in
                guard p["id"] == .string("all") else { return p }
                return add(add(p, "rotate", .number(90)), "style", add(p["style"] ?? .null, "shadow", .string("soft")))
            })
        }
        let original = JSONValue.object(page)
        var d = try XCTUnwrap(BuilderDoc.read(["builder": original]), "an unknown field doesn't stop the app reading the page")

        // Edits in the app: move the piece, clear one of its settings, delete another piece, add one, put the last first.
        let i = try XCTUnwrap(d.pieces.firstIndex { $0.id == "all" })
        d.pieces[i].x = 9
        d.pieces[i].style.valueWidth = nil
        d.pieces.removeAll { $0.type == .logo }
        d.pieces.append(BuilderCatalog.makePiece(.text, kind: .invoice, band: .after, x: 0, y: 0))
        let added = d.pieces.removeLast()
        d.pieces.insert(added, at: 0)

        let fields = TemplateCompiler.templateFields(d, config: ["builder": original, "primary_color": .string("#123456")])
        let saved = try XCTUnwrap(fields["config"]?["builder"])
        XCTAssertEqual(fields["config"]?["primary_color"], .string("#123456"))
        XCTAssertEqual(saved["watermark"], .object(["text": .string("DRAFT")]))
        XCTAssertNil(saved["dropped"], "a null isn't written back")
        XCTAssertEqual(saved["page"]?["bleed"], .number(3))
        XCTAssertEqual(saved["footer"]?["align"], .string("right"))
        XCTAssertEqual(saved["items"]?["totalsRow"], .bool(true))
        guard case .array(let cols)? = saved["items"]?["columns"], case .array(let pieces)? = saved["pieces"] else {
            return XCTFail("no columns or pieces")
        }
        XCTAssertEqual(cols.first { $0["key"] == .string("unit") }?["format"], .string("0.00"))
        let all = try XCTUnwrap(pieces.first { $0["id"] == .string("all") })
        XCTAssertEqual(all["rotate"], .number(90))
        XCTAssertEqual(all["style"]?["shadow"], .string("soft"))
        XCTAssertEqual(all["x"], .number(9), "the app's edit wins")
        XCTAssertNil(all["style"]?["valueWidth"], "a setting cleared in the app stays cleared")
        XCTAssertFalse(pieces.contains { $0["type"] == .string("logo") }, "a piece deleted in the app stays deleted")
        XCTAssertEqual(pieces.count, d.pieces.count)
        XCTAssertEqual(try doc(saved), d, "the app reads back what it saved")

        // Nothing to keep: as before.
        XCTAssertEqual(d.json(keeping: nil), d.json)
        XCTAssertEqual(d.json(keeping: .object(["v": .number(2)])), d.json, "an unreadable page keeps nothing")
    }

    func testTheReadyMadeDesignsAreTheWebsOwn() throws {
        let all = try cases()
        for kind in [BuilderKind.invoice, .order] {
            for preset in BuilderPresets.all {
                let web = try XCTUnwrap(all.first { $0.name == "\(preset.key)-\(kind.rawValue)" }, "\(preset.key) \(kind)")
                var mine = preset.make(kind)
                for i in mine.pieces.indices { mine.pieces[i].id = "p\(i + 1)" }
                XCTAssertEqual(mine.json, web.doc, "\(preset.key) for \(kind.rawValue)")
            }
        }
        XCTAssertEqual(BuilderPresets.all.map(\.key), ["classic", "modern", "bold", "boxed"])
    }

    func testAPageRoundTripsThroughConfigBuilderWithoutLosingAnything() throws {
        for c in try cases() {
            let d = try doc(c.doc)
            XCTAssertEqual(d.json, c.doc, "\(c.name) comes back the same")
            XCTAssertEqual(BuilderDoc.read(["builder": c.doc, "other": .string("kept")]), d)
        }
        XCTAssertNil(BuilderDoc.read([:]))
        XCTAssertNil(BuilderDoc.read(["builder": .object(["v": .number(2)])]), "an unknown version opens in the code editor")
    }

    func testSavingADesignWritesTheTemplatesPartsAndKeepsTheRestOfItsConfig() throws {
        let d = BuilderPresets.make("modern", .order)
        let fields = TemplateCompiler.templateFields(d, config: ["primary_color": .string("#123456")])
        let c = TemplateCompiler.compile(d)
        XCTAssertEqual(fields["template_html"], .string(c.html))
        XCTAssertEqual(fields["template_css"], .string(c.css))
        XCTAssertEqual(fields["footer_html"], .string(c.footerHTML))
        XCTAssertEqual(fields["margin_top"], .string("16mm"))
        XCTAssertEqual(fields["margin_left"], .string("15mm"))
        XCTAssertEqual(fields["page_size"], .string("A4"))
        XCTAssertEqual(fields["config"]?["primary_color"], .string("#123456"))
        XCTAssertEqual(fields["config"]?["builder"], d.json)
        XCTAssertFalse(c.css.contains("{{"), "the server doesn't fill CSS in")
    }

    func testNumbersPrintAsJavaScriptPrintsThem() {
        XCTAssertEqual(TemplateCompiler.js(45), "45")
        XCTAssertEqual(TemplateCompiler.js(8.5), "8.5")
        XCTAssertEqual(TemplateCompiler.js(0.04), "0.04")
        XCTAssertEqual(TemplateCompiler.js(85.0 / 100), "0.85")
        XCTAssertEqual(TemplateCompiler.n(81.333), "81.33")
        XCTAssertEqual(TemplateCompiler.n(0.125), "0.13", "Math.round rounds halves up")
        XCTAssertEqual(TemplateCompiler.mathRound(2.5), 3)
        XCTAssertEqual(TemplateCompiler.mathRound(-2.5), -2, "halves go up, not away from zero")
        XCTAssertEqual(TemplateCompiler.mathRound(0.49999999999999994), 0, "not floor(x + 0.5)")
        XCTAssertEqual(TemplateCompiler.words("a & <b>\n{% x %}"), "a &amp; &lt;b&gt;<br>{ % x %}")
        XCTAssertEqual(TemplateCompiler.whenFilled("VAT {{ company.vat_number }} {{ a.b | upper }} {{ company.vat_number }}", "X"),
                       "{% if company.vat_number %}{% if a.b %}X{% endif %}{% endif %}")
    }

    func testPiecesStayInsideTheirBandAndThePage() {
        var d = BuilderPresets.make("classic", .invoice)
        d.pieces[0].x = -20
        d.pieces[0].w = 400
        d.pieces[1].y = 500
        let c = d.clamped()
        XCTAssertEqual(c.pieces[0].x, 0)
        XCTAssertEqual(c.pieces[0].w, d.contentWidth)
        XCTAssertEqual(c.pieces[1].y, d.header.h - c.pieces[1].h)
        XCTAssertEqual(d.contentWidth, 180)
    }

    func testTheCatalogueOffersEachKindItsOwnPieces() {
        XCTAssertFalse(BuilderCatalog.pieces(for: .invoice).contains(.delivery))
        XCTAssertTrue(BuilderCatalog.pieces(for: .order).contains(.delivery))
        XCTAssertFalse(BuilderCatalog.pieces(for: .order).contains(.notes))
        XCTAssertEqual(BuilderCatalog.pieces.count, PieceType.allCases.count, "every piece has its settings")
        let text = BuilderCatalog.makePiece(.text, kind: .invoice, band: .header, x: 1, y: 2)
        XCTAssertEqual(text.text, "Your words here")
        XCTAssertEqual(BuilderCatalog.name(text), "Your words here")
        var number = text
        number.text = "Invoice {{ invoice.number }}"
        XCTAssertEqual(BuilderCatalog.name(number), "Invoice invoice.number")
        XCTAssertEqual(BuilderCatalog.makePiece(.customer, kind: .order, band: .header, x: 0, y: 0).label, "Customer")
        XCTAssertTrue(BuilderCatalog.placeholders(.order).contains { $0.1 == "{{ order.number }}" })
    }

    /// Prints where two long strings first differ (a failing comparison of 8 KB of HTML says little by itself).
    private func firstDifference(_ a: String, _ b: String, _ name: String) {
        let x = Array(a), y = Array(b)
        let i = zip(x, y).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(x.count, y.count)
        let lo = max(0, i - 60)
        print("[\(name)] first difference at \(i):\n  swift: …\(String(x[lo..<min(x.count, i + 60)]))\n  web:   …\(String(y[lo..<min(y.count, i + 60)]))")
    }
}
