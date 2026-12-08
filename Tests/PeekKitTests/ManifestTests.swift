import XCTest
@testable import PeekKit

final class ManifestTests: XCTestCase {
    private let sample = """
    {
      "id": "com.example.brew",
      "name": "Brew",
      "version": "1.2.0",
      "summary": "Outdated Homebrew packages.",
      "icon": "mug",
      "category": "developer",
      "entry": "bin/Brew",
      "permissions": { "commands": ["brew"], "actions": ["upgrade"] },
      "widgets": [ { "id": "outdated", "title": "Outdated", "sizes": ["s", "m", "l"], "refresh": 600 } ],
      "tools": [
        { "name": "outdated", "description": "List outdated packages.", "inputSchema": { "type": "object", "properties": {} } },
        { "name": "upgrade", "description": "Upgrade one package.", "destructive": true,
          "inputSchema": { "type": "object", "properties": { "name": { "type": "string" } }, "required": ["name"] } }
      ]
    }
    """

    func testDecodesAndRoundTrips() throws {
        let manifest = try PeekManifest.decode(Data(sample.utf8))
        XCTAssertEqual(manifest.id, "com.example.brew")
        XCTAssertEqual(manifest.schema, PeekManifest.currentSchema)
        XCTAssertEqual(manifest.widgets.first?.sizes, [.s, .m, .l])
        XCTAssertEqual(manifest.widgets.first?.refreshInterval, 600)
        XCTAssertEqual(manifest.widgets.first?.defaultSize, .m)
        XCTAssertTrue(manifest.tools[1].destructive)
        XCTAssertFalse(manifest.tools[0].destructive)
        XCTAssertEqual(manifest.permissions.network, [])
        XCTAssertEqual(try PeekManifest.decode(manifest.encoded()), manifest)
        XCTAssertTrue(PeekValidator().validate(manifest).isEmpty, "\(PeekValidator().validate(manifest))")
    }

    func testValidatorCatchesMistakes() throws {
        var manifest = try PeekManifest.decode(Data(sample.utf8))
        manifest.id = "CPU Peek"
        manifest.version = "1"
        manifest.entry = "../escape"
        manifest.tools[1].destructive = true
        manifest.permissions.actions = []
        manifest.permissions.network = ["https://api.github.com/x"]
        manifest.widgets.append(.init(id: "outdated", title: "", sizes: []))
        let fields = Set(PeekValidator().validate(manifest).filter { $0.severity == .error }.map(\.field))
        XCTAssertTrue(fields.isSuperset(of: ["id", "version", "entry", "permissions.actions", "permissions.network",
                                             "widgets[1].id", "widgets[1].title", "widgets[1].sizes"]), "\(fields)")
    }

    func testBuiltinIDsAreReserved() throws {
        var manifest = try PeekManifest.decode(Data(sample.utf8))
        manifest.id = "portpeek"
        XCTAssertTrue(PeekValidator().validate(manifest).contains { $0.field == "id" })
    }

    func testBuiltinsAreValidAndToolNamesUnique() {
        let validator = PeekValidator()
        for manifest in BuiltinPeeks.all {
            XCTAssertTrue(manifest.isBuiltIn)
            XCTAssertEqual(validator.validate(manifest).filter { $0.severity == .error }, [], manifest.id)
        }
        let names = BuiltinPeeks.tools.map(\.tool.name)
        XCTAssertEqual(names.count, Set(names).count)
        XCTAssertTrue(names.contains("port_free"))
        XCTAssertEqual(BuiltinPeeks.manifest(for: "portpeek")?.permissions.actions, ["port_free"])
    }

    func testPermissionDiff() {
        let approved = PeekPermissions(commands: ["brew"], network: [])
        let newer = PeekPermissions(commands: ["brew", "git"], network: ["api.github.com"])
        XCTAssertEqual(approved.added(in: newer), PeekPermissions(commands: ["git"], network: ["api.github.com"]))
        XCTAssertFalse(approved.covers(newer))
        XCTAssertTrue(newer.covers(approved))
        XCTAssertEqual(PeekPermissions().descriptions, ["Nothing beyond drawing its widgets"])
    }

    func testVersionHelpers() {
        XCTAssertTrue(PeekValidator.isValidVersion("1.0.0-beta.1"))
        XCTAssertEqual(PeekValidator.compareVersions("1.10.0", "1.9.2"), .orderedDescending)
        XCTAssertEqual(PeekValidator.compareVersions("1.0", "1.0.0"), .orderedSame)
        XCTAssertTrue(PeekValidator.isValidHost("*.githubusercontent.com"))
        XCTAssertFalse(PeekValidator.isValidHost("*"))
    }

    func testWidgetSizes() {
        XCTAssertEqual(WidgetSize.xl.columns * WidgetSize.xl.rows, 8)
        XCTAssertEqual(WidgetSize.allCases.sorted(), [.s, .m, .l, .w, .xl])
    }
}

final class CardTests: XCTestCase {
    func testCardsRoundTripWithTypeField() throws {
        let cards: [PeekCard] = [
            .stat(.init(title: "CPU", value: "42", unit: "%", tone: .warn)),
            .gauge(.init(title: "Memory", value: 1.4)),
            .list(.init(title: "Ports", items: [.init(id: "3000", title: "node", trailing: ":3000", action: "free")])),
            .table(.init(columns: ["A", "B"], rows: [["1", "2"]])),
            .chart(.init(series: [.init(name: "cpu", values: [1, 2, 3])], style: .area)),
            .keyValue(.init(pairs: [.init(key: "IP", value: "10.0.0.2", copyable: true)])),
            .text(.init(text: "Hello", style: .mono)),
            .actions(.init(buttons: [.init(id: "flush", title: "Flush", arguments: ["all": true])])),
            .notice(.init(text: "Careful", tone: .bad)),
        ]
        let data = try JSONEncoder().encode(cards)
        let object = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
        XCTAssertEqual(object.map { $0["type"] as? String }, ["stat", "gauge", "list", "table", "chart", "keyValue", "text", "actions", "notice"])
        XCTAssertEqual(object[0]["value"] as? String, "42")
        XCTAssertEqual(try JSONDecoder().decode([PeekCard].self, from: data), cards)
        if case .gauge(let gauge) = cards[1] { XCTAssertEqual(gauge.clampedValue, 1) }
        XCTAssertEqual(cards[2].referencedTools, ["free"])
        XCTAssertEqual(cards[0].plainText, "CPU: 42 %")
    }

    func testUnknownCardTypeFails() {
        XCTAssertThrowsError(try JSONDecoder().decode(PeekCard.self, from: Data(#"{"type":"video"}"#.utf8)))
    }

    func testRPCMessages() throws {
        let request = RPCMessage(id: 7, method: "render", params: ["widget": "w", "size": "m", "surface": "home"])
        let parsed = try RPCMessage.parse(try request.line())
        XCTAssertEqual(parsed, request)
        XCTAssertEqual(try parsed.decodeParams(PeekProtocol.RenderParams.self).size, .m)
        let response = RPCMessage(id: 7, result: ["cards": []])
        XCTAssertEqual(try response.line(), #"{"id":7,"jsonrpc":"2.0","result":{"cards":[]}}"#)
        let failure = RPCMessage(id: 7, error: RPCError(code: RPCError.methodNotFound, message: "nope"))
        XCTAssertThrowsError(try failure.decodeResult(PeekProtocol.RenderResult.self)) { error in
            XCTAssertEqual((error as? RPCError)?.code, RPCError.methodNotFound)
        }
        XCTAssertTrue(RPCMessage(id: nil, method: "notifications/initialized").isNotification)
    }

    func testJSONValueHelpers() throws {
        let value: JSONValue = ["port": 3000, "force": "true", "name": "x", "ratio": 0.5]
        XCTAssertEqual(value["port"]?.intValue, 3000)
        XCTAssertEqual(value["force"]?.boolValue, true)
        XCTAssertEqual(value["ratio"]?.doubleValue, 0.5)
        XCTAssertEqual(value.jsonText, #"{"force":"true","name":"x","port":3000,"ratio":0.5}"#)
        struct Point: Codable, Equatable { var x: Int }
        XCTAssertEqual(try JSONValue.encode(Point(x: 3)).decode(Point.self), Point(x: 3))
    }
}
