// Output of the layout operation (spec/SPEC.md §7.5, spec/schemas/layout.schema.json).

import Foundation

struct Layout: Codable, Equatable {
    struct Item: Codable, Equatable {
        var artwork: String
        /// Trim top-left on the sheet, in mm.
        var x: Double
        var y: Double
        /// Trim size as placed on the sheet (already swapped when rotation is 90).
        var w: Double
        var h: Double
        var bleed: Double
        var rotation: Int
    }

    struct Sheet: Codable, Equatable {
        var items: [Item]
    }

    enum WarningCode: String, Codable {
        case bleedExceedsSize = "bleed_exceeds_size"
        case largerThanPrintable = "larger_than_printable"
        case lowDPI = "low_dpi"
        case loadFailed = "load_failed"
        case svgText = "svg_text"
        case svgContentRemoved = "svg_content_removed"
    }

    struct Warning: Codable, Equatable {
        var code: WarningCode
        var artwork: String?
    }

    var sheets: [Sheet]
    var warnings: [Warning]
}
