import AppKit
import Foundation

@MainActor
enum MenuBarIcon {
    static let onImage = makeImage(isOn: true)
    static let offImage = makeImage(isOn: false)

    static func image(isOn: Bool) -> NSImage {
        isOn ? onImage : offImage
    }

    private static func makeImage(isOn: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let isDark = NSAppearance.currentDrawing()
                .bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight])
                .map { $0 == .darkAqua || $0 == .vibrantDark } ?? false
            let foreground: NSColor = isOn ? (isDark ? .white : .black) : .black

            let keyRect = rect.insetBy(dx: 1.25, dy: 1.25)
            let outline = NSBezierPath(roundedRect: keyRect, xRadius: 3.5, yRadius: 3.5)
            outline.lineWidth = 1.35
            foreground.setStroke()
            outline.stroke()

            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 9.0, weight: .semibold)
                .applying(.init(paletteColors: [foreground]))
            if let fnSymbol = NSImage(systemSymbolName: "fn", accessibilityDescription: nil)?
                .withSymbolConfiguration(symbolConfig)
            {
                let s = fnSymbol.size
                let fnRect = NSRect(
                    x: keyRect.maxX - s.width - 1.8,
                    y: keyRect.minY + 1.6,
                    width: s.width,
                    height: s.height
                )
                fnSymbol.draw(in: fnRect)
            }

            if isOn {
                let dotSize: CGFloat = 3.5
                let dotRect = NSRect(
                    x: keyRect.minX + 2.1,
                    y: keyRect.maxY - dotSize - 2.0,
                    width: dotSize,
                    height: dotSize
                )
                NSColor.systemGreen.setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }

            return true
        }
        image.isTemplate = !isOn
        image.accessibilityDescription = isOn ? "Fn Lock On" : "Fn Lock Off"
        return image
    }
}
