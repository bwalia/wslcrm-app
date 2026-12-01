import XCTest
@testable import WSLCRM

/// "Update template" (opsapi #1074): `TemplateCompiler.isOutdated`, check for check with the web's
/// opsapi-dashboard/scripts/check-template-outdated.mjs, plus the web's own saved pages and the banner's words.
final class TemplateOutdatedTests: XCTestCase {
    private let vatLine = "{% if customer.vat_number %}<div>VAT number: {{ customer.vat_number }}</div>{% endif %}"

    /// A template as the API returns it: the page saved in config (through JSON), and what was written from it.
    private func saved(_ type: String, _ doc: BuilderDoc, _ written: TemplateCompiler.Compiled? = nil) throws -> Record {
        let c = written ?? TemplateCompiler.compile(doc)
        let config = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(JSONValue.object(["builder": doc.json])))
        return Record(["uuid": .string("t"), "type": .string(type), "config": config, "template_html": .string(c.html),
                       "template_css": .string(c.css), "footer_html": .string(c.footerHTML)])
    }

    private func outdated(_ r: Record) -> Bool { DocTemplate(r).isOutdated }

    func testSavedByTodaysDesignerIsUpToDate() throws {
        for preset in BuilderPresets.all {
            for kind in [BuilderKind.invoice, .order] {
                let t = try saved(kind.rawValue, preset.make(kind))
                XCTAssertFalse(outdated(t), "\(preset.key) \(kind) saved now")
                // Line endings and space at the ends aren't changes.
                let crlf = t.setting("template_html", .string((t.string("template_html") ?? "").replacingOccurrences(of: "\n", with: "\r\n") + "\n"))
                    .setting("footer_html", .string(" " + (t["footer_html"]?.stringValue ?? "")))
                XCTAssertFalse(outdated(crlf), "\(preset.key) \(kind) with CRLF")
            }
        }
    }

    /// Saved before the customer's VAT number was printed (prod's Boxed invoice, 27 Nov): its page has no "vat" switch on
    /// the customer piece and its HTML no VAT line. Outdated, and today's HTML has the line.
    func testSavedBeforeTheVATLineIsOutdatedUntilUpdated() throws {
        var old = BuilderPresets.make("boxed", .invoice)
        let i = try XCTUnwrap(old.pieces.firstIndex { $0.type == .customer })
        old.pieces[i].show?["vat"] = nil
        let now = TemplateCompiler.compile(old)
        XCTAssertTrue(now.html.contains(vatLine), "today the customer box prints the VAT number")
        let before = try saved("invoice", old).setting("template_html", .string(now.html.replacingOccurrences(of: vatLine, with: "")))
        XCTAssertTrue(outdated(before), "saved without the VAT line")
        XCTAssertFalse(outdated(before.setting("template_html", .string(now.html))), "after the update")

        // What Update template saves: today's HTML, CSS and footer, the page kept in config.builder.
        let fields = TemplateCompiler.templateFields(old, config: DocTemplate(before).record.objectMap("config"))
        XCTAssertEqual(fields["template_html"]?.stringValue, now.html)
        XCTAssertEqual(fields["footer_html"]?.stringValue, now.footerHTML)
        XCTAssertEqual(fields["config"]?["builder"], old.json)
    }

    /// The server writes an empty JSON object back as `[]` (live test 1 Dec 2026: every web-made design has a logo piece
    /// with `"style": {}`, which came back as `"style": []`). The app read none of them as designs: "Made with HTML and
    /// CSS", Edit opened the HTML editor and Update template never showed.
    func testADesignWhoseEmptyPartsCameBackAsListsIsStillADesign() throws {
        func asServerReturnsIt(_ v: JSONValue) -> JSONValue {
            switch v {
            case .object(let o) where o.isEmpty: return .array([])
            case .object(let o): return .object(o.mapValues(asServerReturnsIt))
            case .array(let a): return .array(a.map(asServerReturnsIt))
            default: return v
            }
        }
        var old = BuilderPresets.make("boxed", .invoice)
        let i = try XCTUnwrap(old.pieces.firstIndex { $0.type == .customer })
        old.pieces[i].show?["vat"] = nil
        old.pieces[0].style = PieceStyle()
        old.pieces[0].names = [:]
        let now = TemplateCompiler.compile(old)
        let stored = try saved("invoice", old).setting("template_html", .string(now.html.replacingOccurrences(of: vatLine, with: "")))
        let config = asServerReturnsIt(.object(stored.objectMap("config")))
        guard case .array(let pieces)? = config["builder"]?["pieces"] else { return XCTFail("no pieces") }
        XCTAssertEqual(pieces[0]["style"], .array([]), "the server's shape")
        let t = DocTemplate(stored.setting("config", config))
        XCTAssertTrue(t.isDesigned, "still a design")
        XCTAssertEqual(t.builder?.pieces[0].style, PieceStyle())
        XCTAssertEqual(t.builder?.pieces[0].names, [:])
        XCTAssertTrue(t.isOutdated, "and Update template shows for it")
        XCTAssertNil(BuilderDoc.read(["builder": .object(["v": .number(1), "pieces": .array([.object(["style": .string("x")])])])]),
                     "anything else that's wrong still isn't read")
    }

    func testTheVATLineTurnedOffIsNotOutdated() throws {
        var off = BuilderPresets.make("boxed", .invoice)
        let i = try XCTUnwrap(off.pieces.firstIndex { $0.type == .customer })
        off.pieces[i].show?["vat"] = false
        XCTAssertFalse(TemplateCompiler.compile(off).html.contains(vatLine))
        XCTAssertFalse(outdated(try saved("invoice", off)), "VAT line turned off")
    }

    func testAChangeInTheCSSOrFooterCounts() throws {
        let t = try saved("order", BuilderPresets.make("classic", .order))
        XCTAssertTrue(outdated(t.setting("template_css", .string((t["template_css"]?.stringValue ?? "") + "\n.vb-new{color:red}"))),
                      "CSS changed")
        XCTAssertTrue(outdated(t.setting("footer_html", .string(""))), "no footer saved")
    }

    /// The browser wrote 8.123456789012345pt; the server hands the page back with 14 significant digits.
    func testFloatNoiseIsNotAChange() throws {
        var written = BuilderPresets.make("modern", .invoice)
        written.pieces[0].style.size = 8.123456789012345
        var returned = written
        returned.pieces[0].style.size = 8.1234567890123
        let t = try saved("invoice", returned, TemplateCompiler.compile(written))
        XCTAssertNotEqual(TemplateCompiler.compile(returned).html, t["template_html"]?.stringValue)
        XCTAssertFalse(outdated(t), "float noise")
    }

    func testNoPageATimesheetOrAPageThisAppCantReadIsNeverOutdated() throws {
        func template(_ type: String, _ config: JSONValue, html: String = "") -> Record {
            Record(["uuid": .string("t"), "type": .string(type), "config": config, "template_html": .string(html)])
        }
        XCTAssertFalse(outdated(template("invoice", .object([:]), html: "<p>{{ invoice.number }}</p>")))
        XCTAssertFalse(outdated(template("invoice", .null)))
        XCTAssertFalse(outdated(template("invoice", .array([]))))
        XCTAssertFalse(outdated(try saved("invoice", BuilderPresets.make("classic", .invoice)).setting("type", .string("timesheet"))
            .setting("template_html", .string(""))))
        XCTAssertFalse(outdated(template("invoice", .object(["builder": .object(["v": .number(2), "pieces": .array([])])]))))
        XCTAssertFalse(outdated(template("invoice", .object(["builder": .object([
            "v": .number(1), "pieces": .array([.object([:])]), "items": .object([:]), "page": .object([:])])]))))
        // A list row has no page or HTML.
        XCTAssertFalse(outdated(Record(["uuid": .string("t"), "type": .string("invoice")])))
    }

    /// Every page the web's own designer saved (the compiler fixtures) reads as up to date here: the app never offers to
    /// rewrite a template the web just saved.
    func testTheWebsOwnSavedPagesAreUpToDate() throws {
        struct Case: Decodable {
            let name: String
            let doc: JSONValue
            let html: String
            let css: String
            // swiftlint:disable:next identifier_name
            let footer_html: String
        }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "template_builder_compile", withExtension: "json"))
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        XCTAssertEqual(cases.count, 19)
        for c in cases {
            let type = c.doc["kind"]?.stringValue ?? "invoice"
            let t = Record(["uuid": .string("t"), "type": .string(type), "config": .object(["builder": c.doc]),
                            "template_html": .string(c.html), "template_css": .string(c.css), "footer_html": .string(c.footer_html)])
            XCTAssertFalse(outdated(t), c.name)
            XCTAssertTrue(outdated(t.setting("template_html", .string(c.html + "<p>old</p>"))), "\(c.name) changed")
        }
    }

    /// A page with fields this app's designer doesn't know was saved by a newer web designer: rewriting it here would undo
    /// what that designer does, so it's left alone even when the HTML differs.
    func testAPageANewerWebDesignerSavedIsLeftAlone() throws {
        let doc = BuilderPresets.make("classic", .invoice)
        guard case .object(var page) = doc.json else { return XCTFail("not an object") }
        page["watermark"] = .object(["text": .string("DRAFT")])
        let t = Record(["uuid": .string("t"), "type": .string("invoice"), "config": .object(["builder": .object(page)]),
                        "template_html": .string("<p>made by a newer designer</p>")])
        XCTAssertFalse(outdated(t))
        XCTAssertTrue(outdated(t.setting("config", .object(["builder": doc.json]))), "the same without the new field")
    }

    func testTidyIgnoresOnlyNoise() {
        XCTAssertEqual(TemplateCompiler.tidy(" a\r\nb\rc 1.12345678 2.5 3.1234567890 0.99999999 \n"), "a\nb\nc 1.123457 2.5 3.123457 1")
        XCTAssertEqual(TemplateCompiler.tidy("12.123456"), "12.123456", "6 decimals are a real number")
        XCTAssertEqual(TemplateCompiler.tidy(nil), "")
        XCTAssertNotEqual(TemplateCompiler.tidy("color:red"), TemplateCompiler.tidy("color:blue"))
    }

    func testTheBannerSaysWhatToDoAndWhoCanDoIt() {
        XCTAssertEqual(TemplateUpdateBanner.message(canUpdate: true),
                       "This template was made with an older version of the designer. Update it to get the latest improvements, "
                       + "like showing the customer’s VAT number. The version you have now stays in Earlier versions.")
        XCTAssertEqual(TemplateUpdateBanner.message(canUpdate: false),
                       "This template was made with an older version of the designer. Someone who can change templates can "
                       + "update it to get the latest improvements, like showing the customer’s VAT number.")
        XCTAssertEqual(TemplateUpdateBanner.done, "Template updated. The version before is kept in Earlier versions.")
        // Update template is a save: the same permission as the PUT (templates.update).
        XCTAssertTrue(TemplateAccess.update(PermissionSet(isAdmin: false, isOwner: false, grants: ["templates": ["update"]], menuKeys: [])))
        XCTAssertFalse(TemplateAccess.update(PermissionSet(isAdmin: false, isOwner: false, grants: ["templates": ["read"]], menuKeys: [])))
    }
}
