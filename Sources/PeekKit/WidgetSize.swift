/// A Home widget's footprint on the 4-column grid.
public enum WidgetSize: String, Codable, CaseIterable, Sendable, Comparable {
    /// 1×1
    case s
    /// 2×1
    case m
    /// 2×2
    case l
    /// 4×1
    case w
    /// 4×2
    case xl

    public var columns: Int {
        switch self {
        case .s: return 1
        case .m, .l: return 2
        case .w, .xl: return 4
        }
    }

    public var rows: Int {
        switch self {
        case .s, .m, .w: return 1
        case .l, .xl: return 2
        }
    }

    public var title: String {
        switch self {
        case .s: return "Small"
        case .m: return "Medium"
        case .l: return "Large"
        case .w: return "Wide"
        case .xl: return "Extra large"
        }
    }

    public var label: String { "\(columns)×\(rows)" }

    public static func < (lhs: WidgetSize, rhs: WidgetSize) -> Bool {
        (lhs.columns * lhs.rows, lhs.columns) < (rhs.columns * rhs.rows, rhs.columns)
    }
}
