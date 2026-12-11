import XCTest
@testable import VitalsKit

final class MenuBarStyleTests: XCTestCase {
    func testDefaultIsTheClassicLook() {
        XCTAssertEqual(MenuBarStyle.default, MenuBarPreset.classic.style)
        XCTAssertEqual(MenuBarPreset.matching(.default), .classic)
    }

    func testPresetsAreDistinct() {
        let styles = MenuBarPreset.allCases.map(\.style)
        for (index, style) in styles.enumerated() {
            XCTAssertEqual(MenuBarPreset.matching(style), MenuBarPreset.allCases[index])
        }
    }

    func testRoundTripsThroughJSON() throws {
        let style = MenuBarStyle(layout: .stacked, meter: .ring, colorMode: .accent, tint: .teal, textSize: .large,
                                 typeface: .rounded, weight: .bold, separator: .dot, spacing: .wide, icon: .gauge)
        let decoded = try JSONDecoder().decode(MenuBarStyle.self, from: JSONEncoder().encode(style))
        XCTAssertEqual(decoded, style)
    }

    func testMissingAndUnknownFieldsFallBackToDefaults() throws {
        let json = #"{"meter":"bar","tint":"chartreuse"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(MenuBarStyle.self, from: json)
        var expected = MenuBarStyle.default
        expected.meter = .bar
        XCTAssertEqual(decoded, expected)
    }

    func testHiddenIconFallsBackWithoutReadings() {
        var style = MenuBarStyle.default
        style.icon = .hidden
        XCTAssertFalse(style.showsIcon(hasReadings: true))
        XCTAssertTrue(style.showsIcon(hasReadings: false))
        XCTAssertEqual(style.effectiveIcon(hasReadings: false), .magnifier)
        XCTAssertEqual(style.effectiveIcon(hasReadings: true), .hidden)
    }

    func testValueColours() {
        var style = MenuBarStyle.default
        XCTAssertEqual(style.valueColor(for: .normal), .primary)
        XCTAssertEqual(style.valueColor(for: .critical), .critical)
        style.colorMode = .monochrome
        XCTAssertEqual(style.valueColor(for: .critical), .primary)
        style.colorMode = .load
        XCTAssertEqual(style.valueColor(for: .normal), .good)
        XCTAssertEqual(style.valueColor(for: .warning), .warning)
        style.colorMode = .accent
        style.tint = .pink
        XCTAssertEqual(style.valueColor(for: .normal), .tint(.pink))
        XCTAssertEqual(style.valueColor(for: .critical), .critical)
    }

    func testMonochromeOnlyWhileNothingIsColoured() {
        let calm = [ReadoutItem(metric: .cpu, label: "CPU", value: " 10%")]
        let busy = [ReadoutItem(metric: .cpu, label: "CPU", value: " 95%", level: .critical)]
        XCTAssertTrue(MenuBarStyle.default.isMonochrome(calm))
        XCTAssertFalse(MenuBarStyle.default.isMonochrome(busy))
        XCTAssertTrue(MenuBarPreset.minimal.style.isMonochrome(busy))
        XCTAssertFalse(MenuBarPreset.colorful.style.isMonochrome(calm))
    }

    func testReadoutFractionsForMeters() {
        let sample = VitalsSample(time: Date(), cpu: 0.42, memoryUsed: 1.4, networkIn: 1, networkOut: 1, gpu: nil, temperature: 65)
        let items = MenuBarReadout.items(for: [.cpu, .memory, .network, .gpu, .temperature], sample: sample)
        XCTAssertEqual(items[0].fraction ?? -1, 0.42, accuracy: 0.0001)
        XCTAssertEqual(items[1].fraction, 1, "clamped")
        XCTAssertNil(items[2].fraction)
        XCTAssertFalse(items[2].hasMeter)
        XCTAssertNil(items[3].fraction)
        XCTAssertEqual(items[4].fraction ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(items[2].stackedLabel, "NET")
        XCTAssertEqual(items[4].stackedLabel, "TEMP")
        XCTAssertEqual(items[0].stackedLabel, "CPU")
    }
}
