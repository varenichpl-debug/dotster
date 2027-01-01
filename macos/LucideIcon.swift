import AppKit
import SwiftUI

// SVGs from Lucide. See ThirdPartyLicenses.txt for Lucide and Feather notices.
enum LucideIcon: String, CaseIterable, View {
    case monitor, calendar, network, folder, hourglass, settings, x
    case history = "rotate-ccw-clock"
    case refresh = "refresh-cw"
    case chevronLeft = "chevron-left"
    case chevronRight = "chevron-right"
    case calendarRange = "calendar-range"
    case calendarMinus = "calendar-minus"
    case circleCheck = "circle-check"
    case circleX = "circle-x"

    // Load each bundled template once, even when many rows use the same icon.
    private static let templates: [Self: NSImage] = {
        var images: [Self: NSImage] = [:]
        for icon in allCases {
            guard let url = Bundle.main.url(forResource: icon.rawValue, withExtension: "svg", subdirectory: "Lucide"),
                  let image = NSImage(contentsOf: url), image.isValid else { continue }
            images[icon] = image
        }
        return images
    }()

    static func checkResources() throws {
        for icon in allCases where templates[icon] == nil {
            throw DotsterError(text: "Не удалось загрузить Lucide/\(icon.rawValue).svg")
        }
    }

    var body: some View {
        Group {
            if let image = Self.templates[self] {
                Image(nsImage: image).renderingMode(.template).resizable()
            } else {
                Image(systemName: "questionmark.square.dashed")
            }
        }
        .frame(width: 18, height: 18)
    }
}
