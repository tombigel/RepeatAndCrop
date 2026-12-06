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
        /// Bleed on the left and right edges as placed.
        var bleed: Double
        /// Bleed on the top and bottom as placed, when it differs from `bleed` (§7.5).
        var bleedY: Double? = nil
        var rotation: Int
        /// True when the artwork is turned to match its box (§6 *Effective turn*, step 2); absent otherwise.
        var autoTurned: Bool? = nil

        init(artwork: String, x: Double, y: Double, w: Double, h: Double, bleed: Double, bleedY: Double? = nil, rotation: Int,
             autoTurned: Bool? = nil) {
            (self.artwork, self.x, self.y, self.w, self.h, self.bleed, self.bleedY, self.rotation) = (artwork, x, y, w, h, bleed, bleedY, rotation)
            self.autoTurned = autoTurned
        }

        /// Top and bottom bleed (absent `bleedY` = `bleed`).
        var bleedV: Double { bleedY ?? bleed }
    }

    struct Sheet: Codable, Equatable {
        /// Index of the sheet's page group (§7.6), only with page groups.
        var group: Int? = nil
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
