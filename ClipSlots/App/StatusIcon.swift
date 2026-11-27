import AppKit

/// The menu bar icon, drawn in code as a template image so macOS tints it for light/dark
/// menu bars: a clipboard with either a 2×2 grid of "slots" or a slot number on it.
enum StatusIcon {
    enum Content: Hashable {
        /// The default icon.
        case grid
        /// A slot number (1…10; slot 10 shows 0).
        case slot(Int)
    }

    static let size = NSSize(width: 18, height: 18)

    private static var cache: [Content: NSImage] = [:]

    static func image(_ content: Content) -> NSImage {
        if let cached = cache[content] { return cached }
        let image = draw(content)
        cache[content] = image
        return image
    }

    static func draw(_ content: Content) -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            // Board.
            let board = NSBezierPath(roundedRect: NSRect(x: 3.5, y: 1.5, width: 11, height: 13.5),
                                     xRadius: 2, yRadius: 2)
            board.lineWidth = 1.4
            board.stroke()

            // Clip at the top.
            NSBezierPath(roundedRect: NSRect(x: 6.25, y: 13.25, width: 5.5, height: 3.25),
                         xRadius: 1.1, yRadius: 1.1).fill()

            switch content {
            case .grid:
                for origin in [NSPoint(x: 5.75, y: 7.75), NSPoint(x: 9.25, y: 7.75),
                               NSPoint(x: 5.75, y: 4.25), NSPoint(x: 9.25, y: 4.25)] {
                    NSBezierPath(roundedRect: NSRect(origin: origin, size: NSSize(width: 3, height: 3)),
                                 xRadius: 0.6, yRadius: 0.6).fill()
                }
            case .slot(let slot):
                let digit = slot == 10 ? "0" : "\(slot)"
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold),
                    .foregroundColor: NSColor.black,
                ]
                let text = NSAttributedString(string: digit, attributes: attributes)
                let textSize = text.size()
                // Centered in the board, below the clip.
                text.draw(at: NSPoint(x: 9 - textSize.width / 2, y: 7.6 - textSize.height / 2))
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "ClipSlots"
        return image
    }
}
