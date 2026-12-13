#if os(macOS)
import AppKit
import VitalsKit

/// Draws the menu-bar item (icon, readings, meters, separators) as one image, in a `MenuBarStyle`.
///
/// The item's width comes from the widest value each reading can show, never from the current one, so the item (and
/// the popover under it) does not move as digits change. When everything is drawn in the menu bar's own colour the
/// image is a template, which macOS tints for light and dark menu bars and for the highlighted state; otherwise its
/// colours are resolved for `appearance` and the image is drawn again when the menu bar's appearance changes.
enum MenuBarRenderer {
    struct Output {
        let image: NSImage
        /// The image's width: the status item's length is this plus a little padding.
        let width: CGFloat
    }

    /// The readings drawn, or none for the icon alone.
    /// `trend` is recent CPU use, oldest first, for the trend line; `accent` is the app's accent (the theme's when nil).
    @MainActor
    static func render(items: [ReadoutItem], widest: [ReadoutItem], style: MenuBarStyle, remote: Bool,
                       appearance: NSAppearance?, height: CGFloat = NSStatusBar.system.thickness,
                       allowTemplate: Bool = true, trend: [Double] = [], accent: ThemeAccent? = nil) -> Output {
        let template = allowTemplate && style.isMonochrome(items)
        let palette = Palette(appearance: appearance, template: template, style: style,
                              accent: accent ?? ThemeRuntime.shared.current.accent)
        let plan = Plan(items: items, widest: widest, style: style, remote: remote, trend: trend)
        let size = NSSize(width: max(1, ceil(plan.width)), height: height)
        let image = NSImage(size: size, flipped: false) { rect in
            plan.draw(in: rect, palette: palette)
            return true
        }
        image.isTemplate = template
        image.accessibilityDescription = "MacPeek"
        return Output(image: image, width: size.width)
    }

    /// Draws a drawing-handler image once into a bitmap. AppKit re-runs a handler on every redraw of the status item
    /// (and its menu-bar replicants), which re-measured and re-shaped all the text each time and held the CPU high.
    @MainActor
    static func baked(_ image: NSImage) -> NSImage {
        let size = image.size
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        guard size.width > 0, size.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                                         pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return image }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let result = NSImage(size: size)
        result.addRepresentation(rep)
        result.isTemplate = image.isTemplate
        result.accessibilityDescription = image.accessibilityDescription
        return result
    }

    // MARK: - Colours

    /// Concrete colours for one appearance. A template draws only black at different strengths.
    struct Palette {
        let primary: NSColor
        let secondary: NSColor
        let tertiary: NSColor
        let tint: NSColor
        let good: NSColor
        let warning: NSColor
        let critical: NSColor
        /// The glow's second colour and the accent look's chart colour.
        let tintSecond: NSColor
        let isDark: Bool

        init(appearance: NSAppearance?, template: Bool, style: MenuBarStyle, accent: ThemeAccent) {
            let tintChoice = style.tint
            isDark = appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if template {
                primary = .black
                secondary = NSColor.black.withAlphaComponent(0.62)
                tertiary = NSColor.black.withAlphaComponent(0.32)
                self.tint = .black
                tintSecond = .black
                good = .black
                warning = .black
                critical = .black
                return
            }
            var resolved: [NSColor] = []
            let resolve = {
                resolved = [NSColor.labelColor, NSColor.secondaryLabelColor, NSColor.tertiaryLabelColor, Self.color(for: tintChoice),
                            NSColor.systemGreen, NSColor.systemOrange, NSColor.systemRed]
                    .map { $0.usingColorSpace(.sRGB) ?? $0 }
            }
            if let appearance { appearance.performAsCurrentDrawingAppearance(resolve) } else { resolve() }
            primary = resolved[0]
            secondary = resolved[1]
            tertiary = resolved[2]
            good = resolved[4]
            warning = resolved[5]
            critical = resolved[6]
            if style.followsAppAccent {
                // The accent's light variant on a light menu bar, darkened if it is too pale to read there.
                var main = isDark ? accent.dark : accent.light
                if !isDark && main.luminance > 0.45 { main = main.mixed(with: 0x000000, 0.35) }
                let second = accent.second ?? main.mixed(with: isDark ? 0xFFFFFF : 0x000000, 0.35)
                self.tint = main.nsColor
                tintSecond = second.nsColor
            } else {
                self.tint = resolved[3]
                tintSecond = resolved[3].blended(withFraction: 0.35, of: isDark ? .white : .black) ?? resolved[3]
            }
        }

        /// The soft chip behind a reading in the Capsule look, and its text colour.
        func chip(for item: ReadoutItem) -> (fill: NSColor, text: NSColor) {
            let pair: (UInt32, UInt32)
            switch item.level {
            case .critical: pair = (0xFFD3D0, 0xB42318)
            case .warning: pair = (0xFFE7B8, 0x8A4B00)
            case .normal:
                switch item.metric {
                case .cpu: pair = (0xD9E4FF, 0x2A44A8)
                case .memory: pair = (0xFDE3C8, 0x9A3412)
                case .temperature: pair = (0xD6F0E2, 0x166534)
                case .gpu: pair = (0xE9DEFC, 0x5B21B6)
                case .network: pair = (0xFBECB8, 0x854D0E)
                }
            }
            return (pair.0.nsColor, pair.1.nsColor)
        }

        static func color(for tint: MenuBarStyle.Tint) -> NSColor {
            switch tint {
            case .blue: return .systemBlue
            case .purple: return .systemPurple
            case .pink: return .systemPink
            case .red: return .systemRed
            case .orange: return .systemOrange
            case .yellow: return .systemYellow
            case .green: return .systemGreen
            case .teal: return .systemTeal
            case .graphite: return .systemGray
            }
        }

        func color(_ value: MenuBarStyle.ValueColor) -> NSColor {
            switch value {
            case .primary: return primary
            case .tint: return tint
            case .good: return good
            case .warning: return warning
            case .critical: return critical
            }
        }
    }

    // MARK: - Fonts

    static func valueFont(_ style: MenuBarStyle, stacked: Bool = false) -> NSFont {
        let size = CGFloat(style.textSize.points) - (stacked ? 1.5 : 0)
        let weight: NSFont.Weight
        switch style.weight {
        case .regular: weight = .regular
        case .medium: weight = .medium
        case .bold: weight = .semibold
        }
        switch style.typeface {
        case .system:
            return .monospacedDigitSystemFont(ofSize: size, weight: weight)
        case .monospaced:
            return .monospacedSystemFont(ofSize: size - 0.5, weight: weight)
        case .rounded:
            let base = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            guard let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
            return NSFont(descriptor: descriptor, size: size) ?? base
        }
    }

    static let badgeFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold)

    static func labelFont(_ style: MenuBarStyle, stacked: Bool = false) -> NSFont {
        let size = stacked ? 7.5 : max(8.5, CGFloat(style.textSize.points) - 3)
        return .systemFont(ofSize: size, weight: stacked ? .bold : .semibold)
    }

    // MARK: - Layout

    /// The item laid out once, measured from the widest readings, then drawn with the current ones.
    struct Plan {
        let items: [ReadoutItem]
        let widest: [ReadoutItem]
        let style: MenuBarStyle
        let remote: Bool
        let icon: MenuBarStyle.Icon?
        let valueFont: NSFont
        let labelFont: NSFont
        let separatorFont: NSFont

        static let iconSize: CGFloat = 18
        static let meterGap: CGFloat = 3
        static let labelGap: CGFloat = 3

        let trend: [Double]
        let look: MenuBarStyle.Look
        /// The Quiet look's count of readings that need attention.
        let attention: Int
        let attentionIsCritical: Bool

        static let trendWidth: CGFloat = 26
        static let trendGap: CGFloat = 4
        static let chipPadding: CGFloat = 6

        init(items: [ReadoutItem], widest: [ReadoutItem], style original: MenuBarStyle, remote: Bool, trend: [Double] = []) {
            look = original.look
            // Capsule and Terminal draw their own way: labels beside values, no meters, their own spacing.
            var style = original
            switch look {
            case .terminal:
                style.layout = .inline
                style.meter = .none
                style.typeface = .monospaced
                style.separator = .dot
                style.spacing = .tight
            case .capsule:
                style.layout = .inline
                style.meter = .none
                style.separator = .space
                style.spacing = .tight
            case .native, .accent, .glow, .traffic, .quiet:
                break
            }
            self.style = style
            self.remote = remote
            self.trend = trend
            attention = MenuBarStyle.attentionCount(items)
            attentionIsCritical = items.contains { $0.level == .critical }
            if look == .quiet {
                // The icon alone, with a count beside it when something needs attention.
                self.items = []
                self.widest = []
                icon = style.icon == .hidden ? .magnifier : style.icon
            } else {
                self.items = items
                self.widest = widest.count == items.count ? widest : items
                let hasReadings = !items.isEmpty
                icon = style.showsIcon(hasReadings: hasReadings) ? style.effectiveIcon(hasReadings: hasReadings) : nil
            }
            let stacked = style.layout == .stacked
            valueFont = MenuBarRenderer.valueFont(style, stacked: stacked)
            labelFont = look == .terminal ? valueFont : MenuBarRenderer.labelFont(style, stacked: stacked)
            separatorFont = .systemFont(ofSize: CGFloat(style.textSize.points), weight: .light)
        }

        private var showsLabels: Bool { style.layout != .valuesOnly }
        private var meterDiameter: CGFloat { CGFloat(style.textSize.points) - 0.5 }

        private func meterWidth(_ item: ReadoutItem) -> CGFloat {
            guard item.hasMeter else { return 0 }
            switch style.meter {
            case .none: return 0
            case .bar: return 4.5 + Self.meterGap
            case .ring: return meterDiameter + Self.meterGap
            }
        }

        private func label(_ item: ReadoutItem) -> String? {
            switch style.layout {
            case .inline: return look == .terminal ? item.label?.lowercased() : item.label
            case .valuesOnly: return nil
            case .stacked: return item.stackedLabel
            }
        }

        private func hasTrend(_ item: ReadoutItem) -> Bool {
            style.trendLine && look.drawsTrend && item.metric == .cpu
        }

        private var badgeText: String { "\(attention)" }

        private var badgeWidth: CGFloat {
            guard look == .quiet, attention > 0 else { return 0 }
            return max(14, textWidth(badgeText, MenuBarRenderer.badgeFont) + 8)
        }

        private func textWidth(_ text: String, _ font: NSFont) -> CGFloat {
            ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width)
        }

        private func value(_ item: ReadoutItem) -> String {
            let text = item.value.trimmingCharacters(in: .whitespaces)
            return look == .terminal && item.label != nil ? text.replacingOccurrences(of: "%", with: "") : text
        }

        /// The width the value of reading `index` gets: that of the widest value it can show.
        private func valueSlot(_ index: Int) -> CGFloat {
            max(textWidth(value(widest[index]), valueFont), textWidth(value(items[index]), valueFont))
        }

        private func labelWidth(_ index: Int) -> CGFloat {
            guard let text = label(items[index]) else { return 0 }
            return textWidth(text, labelFont)
        }

        /// The width of reading `index` without its separator.
        private func itemWidth(_ index: Int) -> CGFloat {
            let meter = meterWidth(items[index])
            let trend = hasTrend(items[index]) ? Self.trendGap + Self.trendWidth : 0
            let chip = look == .capsule ? Self.chipPadding * 2 : 0
            let labelGap = look == .terminal ? textWidth(" ", valueFont) : Self.labelGap
            switch style.layout {
            case .stacked: return meter + max(labelWidth(index), valueSlot(index)) + trend + chip
            case .inline: return meter + (labelWidth(index) > 0 ? labelWidth(index) + labelGap : 0) + valueSlot(index) + trend + chip
            case .valuesOnly: return meter + valueSlot(index) + trend + chip
            }
        }

        private var separatorWidth: CGFloat {
            let gap = CGFloat(style.spacing.gap)
            guard let glyph = style.separator.glyph else { return gap * 1.5 }
            return gap * 2 + textWidth(glyph, separatorFont)
        }

        private var leadingWidth: CGFloat {
            if icon != nil { return Self.iconSize + (items.isEmpty ? 0 : CGFloat(style.spacing.gap) + 1) }
            return remote && !items.isEmpty ? 8 : 0
        }

        var width: CGFloat {
            var total = leadingWidth + (badgeWidth > 0 ? badgeWidth + 3 : 0)
            for index in items.indices {
                if index > 0 { total += separatorWidth }
                total += itemWidth(index)
            }
            return total
        }

        // MARK: Drawing

        func draw(in rect: NSRect, palette: Palette) {
            var x: CGFloat = 0
            let midY = rect.midY
            if let icon {
                drawIcon(icon, at: NSPoint(x: x, y: midY - Self.iconSize / 2), palette: palette)
                x += leadingWidth
            } else if remote && !items.isEmpty {
                palette.primary.setFill()
                NSBezierPath(ovalIn: NSRect(x: 0.5, y: midY - 2.5, width: 5, height: 5)).fill()
                x += leadingWidth
            }
            if badgeWidth > 0 {
                drawBadge(at: x + 3, midY: midY, palette: palette)
            }
            for index in items.indices {
                if index > 0 {
                    drawSeparator(at: x, midY: midY, palette: palette)
                    x += separatorWidth
                }
                drawItem(index, at: x, midY: midY, palette: palette)
                x += itemWidth(index)
            }
        }

        private func drawSeparator(at x: CGFloat, midY: CGFloat, palette: Palette) {
            guard let glyph = style.separator.glyph else { return }
            let text = NSAttributedString(string: glyph, attributes: [.font: separatorFont, .foregroundColor: palette.tertiary])
            let size = text.size()
            text.draw(at: NSPoint(x: x + CGFloat(style.spacing.gap), y: midY - size.height / 2))
        }

        private func drawItem(_ index: Int, at startX: CGFloat, midY: CGFloat, palette: Palette) {
            let item = items[index]
            let color = palette.color(style.valueColor(for: item.level))
            var labelColor = look == .terminal ? color.withAlphaComponent(color.alphaComponent * 0.8) : palette.secondary
            var valueColor = color
            var x = startX
            if look == .accent && item.metric == .network && item.level == .normal { valueColor = palette.tint }
            if look == .capsule {
                let chip = palette.chip(for: item)
                let height = CGFloat(style.textSize.points) + 6
                let frame = NSRect(x: x, y: midY - height / 2, width: itemWidth(index), height: height)
                chip.fill.setFill()
                NSBezierPath(roundedRect: frame, xRadius: height / 2, yRadius: height / 2).fill()
                labelColor = chip.text.withAlphaComponent(0.75)
                valueColor = chip.text
                x += Self.chipPadding
            }
            let meter = meterWidth(item)
            if meter > 0 {
                let meterColor = look == .accent && item.level == .normal ? palette.tint
                    : look == .glow && item.level == .normal ? palette.tintSecond : color
                drawMeter(item, at: x, midY: midY, color: meterColor, palette: palette)
                x += meter
            }
            let glow = look == .glow && item.level == .normal
            let valueText = NSAttributedString(string: value(item), attributes: [.font: valueFont, .foregroundColor: valueColor])
            let valueSize = valueText.size()
            let slot = valueSlot(index)
            switch style.layout {
            case .stacked:
                let column = max(labelWidth(index), slot)
                let labelText = NSAttributedString(string: label(item) ?? "",
                                                   attributes: [.font: labelFont, .foregroundColor: labelColor])
                let labelSize = labelText.size()
                // Two lines that overlap by their leading, centred together.
                let overlap: CGFloat = 3
                let total = labelSize.height + valueSize.height - overlap
                let bottom = midY - total / 2
                draw(valueText, at: NSPoint(x: x + column - valueSize.width, y: bottom), glow: glow, palette: palette)
                draw(labelText, at: NSPoint(x: x + column - labelSize.width, y: bottom + valueSize.height - overlap), glow: glow, palette: palette)
                x += column
            case .inline, .valuesOnly:
                if let text = label(item), showsLabels {
                    let labelText = NSAttributedString(string: text, attributes: [.font: labelFont, .foregroundColor: labelColor])
                    let labelSize = labelText.size()
                    // Small labels sit on the value's baseline, not centred, as in iStat-style readouts.
                    let valueBottom = midY - valueSize.height / 2
                    let baselineShift = valueFont.descender.magnitude - labelFont.descender.magnitude
                    draw(labelText, at: NSPoint(x: x, y: valueBottom + baselineShift + (look == .terminal ? 0 : 0.5)), glow: glow, palette: palette)
                    x += labelSize.width.rounded(.up) + (look == .terminal ? textWidth(" ", valueFont) : Self.labelGap)
                }
                // Values sit at the right of their slot so digits line up; Terminal's sit at the left, like typed text.
                let valueX = look == .terminal ? x : x + slot - valueSize.width
                draw(valueText, at: NSPoint(x: valueX, y: midY - valueSize.height / 2), glow: glow, palette: palette)
                x += slot
            }
            if hasTrend(item) {
                let trendColor: NSColor
                switch look {
                case .accent: trendColor = item.level == .normal ? palette.tint : color
                case .glow: trendColor = item.level == .normal ? palette.tintSecond : color
                default: trendColor = color
                }
                drawTrend(item, at: x + Self.trendGap, midY: midY, color: trendColor)
            }
        }

        /// Draws text, or for the Glow look text filled with the accent's gradient and a soft glow of it.
        private func draw(_ text: NSAttributedString, at point: NSPoint, glow: Bool, palette: Palette) {
            guard glow else {
                text.draw(at: point)
                return
            }
            let size = text.size()
            guard size.width > 0, size.height > 0 else { return }
            let gradient = NSGradient(starting: palette.tint, ending: palette.tintSecond)
            let filled = NSImage(size: size, flipped: false) { rect in
                text.draw(at: .zero)
                NSGraphicsContext.current?.compositingOperation = .sourceIn
                gradient?.draw(in: rect, angle: 0)
                return true
            }
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            // A strong glow reads on a dark menu bar; on a light one it only blurs, so it stays faint there.
            shadow.shadowBlurRadius = palette.isDark ? 3.5 : 1.5
            shadow.shadowOffset = .zero
            shadow.shadowColor = palette.tint.withAlphaComponent(palette.isDark ? 0.75 : 0.25)
            shadow.set()
            filled.draw(at: point, from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        }

        /// A small line of recent CPU use, the newest value at the right.
        private func drawTrend(_ item: ReadoutItem, at x: CGFloat, midY: CGFloat, color: NSColor) {
            var values = Array(trend.suffix(24))
            if values.count < 2 { values = [item.fraction ?? 0, item.fraction ?? 0] }
            let height = CGFloat(style.textSize.points) - 1
            let bottom = midY - height / 2
            let step = Self.trendWidth / CGFloat(values.count - 1)
            let path = NSBezierPath()
            for (i, value) in values.enumerated() {
                let clamped = CGFloat(min(max(value.isFinite ? value : 0, 0), 1))
                let point = NSPoint(x: x + CGFloat(i) * step, y: bottom + 1 + clamped * (height - 2))
                if i == 0 { path.move(to: point) } else { path.line(to: point) }
            }
            path.lineWidth = 1.5
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()
        }

        /// The Quiet look's count of readings that need attention.
        private func drawBadge(at x: CGFloat, midY: CGFloat, palette: Palette) {
            let height: CGFloat = 14
            let frame = NSRect(x: x, y: midY - height / 2, width: badgeWidth, height: height)
            (attentionIsCritical ? palette.critical : palette.warning).setFill()
            NSBezierPath(roundedRect: frame, xRadius: height / 2, yRadius: height / 2).fill()
            let text = NSAttributedString(string: badgeText, attributes: [.font: MenuBarRenderer.badgeFont,
                                                                          .foregroundColor: attentionIsCritical ? NSColor.white : NSColor.black.withAlphaComponent(0.85)])
            let size = text.size()
            text.draw(at: NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
        }

        private func drawMeter(_ item: ReadoutItem, at x: CGFloat, midY: CGFloat, color: NSColor, palette: Palette) {
            let fraction = CGFloat(item.fraction ?? 0)
            let track = color.withAlphaComponent(color.alphaComponent * 0.28)
            switch style.meter {
            case .none: return
            case .bar:
                let height = CGFloat(style.textSize.points) + 1
                let frame = NSRect(x: x, y: midY - height / 2, width: 4.5, height: height)
                track.setFill()
                NSBezierPath(roundedRect: frame, xRadius: 1.5, yRadius: 1.5).fill()
                guard fraction > 0 else { return }
                color.setFill()
                let filled = NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: max(1.5, frame.height * fraction))
                NSBezierPath(roundedRect: filled, xRadius: 1.5, yRadius: 1.5).fill()
            case .ring:
                let diameter = meterDiameter
                let line: CGFloat = 2.2
                let frame = NSRect(x: x + line / 2, y: midY - diameter / 2 + line / 2,
                                   width: diameter - line, height: diameter - line)
                let trackPath = NSBezierPath(ovalIn: frame)
                trackPath.lineWidth = line
                track.setStroke()
                trackPath.stroke()
                guard fraction > 0 else { return }
                let arc = NSBezierPath()
                let center = NSPoint(x: frame.midX, y: frame.midY)
                arc.appendArc(withCenter: center, radius: frame.width / 2, startAngle: 90, endAngle: 90 - 360 * fraction, clockwise: true)
                arc.lineWidth = line
                arc.lineCapStyle = .round
                color.setStroke()
                arc.stroke()
            }
        }

        private func drawIcon(_ icon: MenuBarStyle.Icon, at origin: NSPoint, palette: Palette) {
            let frame = NSRect(origin: origin, size: NSSize(width: Self.iconSize, height: Self.iconSize))
            if icon == .magnifier || icon == .hidden {
                MenuBarController.drawMagnifier(in: frame, color: palette.primary, remote: remote)
                return
            }
            guard let name = icon.symbolName,
                  let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 13, weight: .medium)) else { return }
            let size = symbol.size
            let symbolFrame = NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
            let tinted = NSImage(size: size, flipped: false) { rect in
                symbol.draw(in: rect)
                palette.primary.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: symbolFrame)
            if remote {
                palette.primary.setFill()
                NSBezierPath(ovalIn: NSRect(x: frame.maxX - 5, y: frame.maxY - 5.5, width: 4.5, height: 4.5)).fill()
            }
        }
    }
}
#endif
