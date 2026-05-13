import AppKit
import SwiftUI

struct ClickyTriangleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let size = min(rect.width, rect.height)
        let height = size * sqrt(3.0) / 2.0
        let center = CGPoint(x: rect.midX, y: rect.midY)

        path.move(to: CGPoint(x: center.x, y: center.y - height / 1.5))
        path.addLine(to: CGPoint(x: center.x - size / 2, y: center.y + height / 3))
        path.addLine(to: CGPoint(x: center.x + size / 2, y: center.y + height / 3))
        path.closeSubpath()
        return path
    }
}

struct ClickyGlyphView: View {
    var size: CGFloat = 16
    var glow: Bool = false
    var template: Bool = false

    var body: some View {
        ClickyTriangleShape()
            .fill(template ? Color.primary : ClickyBrand.blue)
            .frame(width: size, height: size)
            .rotationEffect(.degrees(-35))
            .shadow(color: glow && !template ? ClickyBrand.blue.opacity(0.55) : .clear, radius: size * 0.3)
            .accessibilityLabel("Clicky")
    }
}

enum ClickyBrand {
    static let blue = Color(red: 0.24, green: 0.58, blue: 1.0)
}

enum ClickyMenuBarIcon {
    static func makeTemplateImage(size iconSize: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: iconSize, height: iconSize))
        image.lockFocus()
        defer { image.unlockFocus() }

        let triangleSize = iconSize * 0.7
        let cx = iconSize * 0.50
        let cy = iconSize * 0.50
        let height = triangleSize * sqrt(3.0) / 2.0

        let top = CGPoint(x: cx, y: cy + height / 1.5)
        let bottomLeft = CGPoint(x: cx - triangleSize / 2, y: cy - height / 3)
        let bottomRight = CGPoint(x: cx + triangleSize / 2, y: cy - height / 3)

        let angle = 35.0 * .pi / 180.0
        func rotate(_ point: CGPoint) -> CGPoint {
            let dx = point.x - cx
            let dy = point.y - cy
            let cosA = CGFloat(cos(angle))
            let sinA = CGFloat(sin(angle))
            return CGPoint(x: cx + cosA * dx - sinA * dy, y: cy + sinA * dx + cosA * dy)
        }

        let path = NSBezierPath()
        path.move(to: rotate(top))
        path.line(to: rotate(bottomLeft))
        path.line(to: rotate(bottomRight))
        path.close()

        NSColor.black.setFill()
        path.fill()

        image.isTemplate = true
        return image
    }
}

struct ClickyMenuBarLabel: View {
    var body: some View {
        Image(nsImage: ClickyMenuBarIcon.makeTemplateImage())
            .accessibilityLabel("Clicky")
    }
}
