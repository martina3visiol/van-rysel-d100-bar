import AppKit

enum TrainerIcon {
    static let template: NSImage = {
        let image = NSImage(size: NSSize(width: 19, height: 19), flipped: true) { bounds in
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }

            let transform = AffineTransform(scaleByX: bounds.width / 24, byY: bounds.height / 24)
            (transform as NSAffineTransform).concat()
            NSColor.black.set()

            let support = NSBezierPath()
            support.lineWidth = 2.2
            support.lineCapStyle = .round
            support.move(to: NSPoint(x: 15.4, y: 12))
            support.line(to: NSPoint(x: 21.3, y: 20.8))
            support.stroke()

            let frame = NSBezierPath()
            frame.move(to: NSPoint(x: 9.5, y: 6.7))
            frame.line(to: NSPoint(x: 17.3, y: 12.5))
            frame.line(to: NSPoint(x: 10.1, y: 15.9))
            frame.line(to: NSPoint(x: 4.3, y: 21.6))
            frame.line(to: NSPoint(x: 2, y: 20.2))
            frame.line(to: NSPoint(x: 7.3, y: 13.8))
            frame.close()

            NSBezierPath(ovalIn: NSRect(x: 3.8, y: 9.5, width: 9, height: 9)).fill()
            if let context = NSGraphicsContext.current?.cgContext {
                context.saveGState()
                context.setBlendMode(.destinationOut)
                frame.lineWidth = 1.45
                frame.stroke()
                context.restoreGState()
            }
            frame.fill()

            let flywheel = NSBezierPath(ovalIn: NSRect(x: 8.5, y: 1.1, width: 12.5, height: 12.5))
            flywheel.windingRule = .evenOdd
            flywheel.appendOval(in: NSRect(x: 12.65, y: 5.25, width: 4.2, height: 4.2))
            flywheel.fill()

            NSBezierPath(ovalIn: NSRect(x: 0.9, y: 18.9, width: 4, height: 4)).fill()
            NSBezierPath(ovalIn: NSRect(x: 19.2, y: 18.9, width: 4, height: 4)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "D100 Bar"
        return image
    }()
}
