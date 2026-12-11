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
    @MainActor
    static func render(items: [ReadoutItem], widest: [ReadoutItem], style: MenuBarStyle, remote: Bool,
                       appearance: NSAppearance?, height: CGFloat = NSStatusBar.system.thickness,
                       allowTemplate: Bool = true) -> Output {
        let template = allowTemplate && style.isMonochrome(items)
        let palette = Palette(appearance: appearance, template: template, tint: style.tint)
        let plan = Plan(items: items, widest: widest, style: style, remote: remote)
        let size = NSSize(width: max(1, ceil(plan.width)), height: height)
        let image = NSImage(size: size, flipped: false) { rect in
            plan.draw(in: rect, palette: palette)
            return true
        }
        image.isTemplate = template
        image.accessibilityDescription = "MacPeek"
        return Output(image: image, width: size.width)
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

        init(appearance: NSAppearance?, template: Bool, tint: MenuBarStyle.Tint) {
            if template {
                primary = .black
                secondary = NSColor.black.withAlphaComponent(0.62)
                tertiary = NSColor.black.withAlphaComponent(0.32)
                self.tint = .black
                good = .black
                warning = .black
                critical = .black
                return
            }
            var resolved: [NSColor] = []
            let resolve = {
                resolved = [NSColor.labelColor, NSColor.secondaryLabelColor, NSColor.tertiaryLabelColor, Self.color(for: tint),
                            NSColor.systemGreen, NSColor.systemOrange, NSColor.systemRed]
                    .map { $0.usingColorSpace(.sRGB) ?? $0 }
            }
            if let appearance { appearance.performAsCurrentDrawingAppearance(resolve) } else { resolve() }
            primary = resolved[0]
            secondary = resolved[1]
            tertiary = resolved[2]
            self.tint = resolved[3]
            good = resolved[4]
            warning = resolved[5]
            critical = resolved[6]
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

        init(items: [ReadoutItem], widest: [ReadoutItem], style: MenuBarStyle, remote: Bool) {
            self.items = items
            self.widest = widest.count == items.count ? widest : items
            self.style = style
            self.remote = remote
            let hasReadings = !items.isEmpty
            icon = style.showsIcon(hasReadings: hasReadings) ? style.effectiveIcon(hasReadings: hasReadings) : nil
            let stacked = style.layout == .stacked
            valueFont = MenuBarRenderer.valueFont(style, stacked: stacked)
            labelFont = MenuBarRenderer.labelFont(style, stacked: stacked)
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
            case .inline: return item.label
            case .valuesOnly: return nil
            case .stacked: return item.stackedLabel
            }
        }

        private func textWidth(_ text: String, _ font: NSFont) -> CGFloat {
            ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width)
        }

        private func value(_ item: ReadoutItem) -> String { item.value.trimmingCharacters(in: .whitespaces) }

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
            switch style.layout {
            case .stacked: return meter + max(labelWidth(index), valueSlot(index))
            case .inline: return meter + (labelWidth(index) > 0 ? labelWidth(index) + Self.labelGap : 0) + valueSlot(index)
            case .valuesOnly: return meter + valueSlot(index)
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
            var total = leadingWidth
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
            var x = startX
            let meter = meterWidth(item)
            if meter > 0 {
                drawMeter(item, at: x, midY: midY, color: color, palette: palette)
                x += meter
            }
            let valueText = NSAttributedString(string: value(item), attributes: [.font: valueFont, .foregroundColor: color])
            let valueSize = valueText.size()
            let slot = valueSlot(index)
            switch style.layout {
            case .stacked:
                let column = max(labelWidth(index), slot)
                let labelText = NSAttributedString(string: label(item) ?? "",
                                                   attributes: [.font: labelFont, .foregroundColor: palette.secondary])
                let labelSize = labelText.size()
                // Two lines that overlap by their leading, centred together.
                let overlap: CGFloat = 3
                let total = labelSize.height + valueSize.height - overlap
                let bottom = midY - total / 2
                valueText.draw(at: NSPoint(x: x + column - valueSize.width, y: bottom))
                labelText.draw(at: NSPoint(x: x + column - labelSize.width, y: bottom + valueSize.height - overlap))
            case .inline, .valuesOnly:
                if let text = label(item), showsLabels {
                    let labelText = NSAttributedString(string: text, attributes: [.font: labelFont, .foregroundColor: palette.secondary])
                    let labelSize = labelText.size()
                    // Small labels sit on the value's baseline, not centred, as in iStat-style readouts.
                    let valueBottom = midY - valueSize.height / 2
                    let baselineShift = valueFont.descender.magnitude - labelFont.descender.magnitude
                    labelText.draw(at: NSPoint(x: x, y: valueBottom + baselineShift + 0.5))
                    x += labelSize.width.rounded(.up) + Self.labelGap
                }
                valueText.draw(at: NSPoint(x: x + slot - valueSize.width, y: midY - valueSize.height / 2))
            }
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
