import AppKit

/// Captures the main window to a PNG file, for comparing the app with the design mockups.
@MainActor
enum WindowSnapshot {
    static func captureAndQuit(_ window: NSWindow?, to path: String, after delay: Duration) {
        Task {
            try? await Task.sleep(for: delay)
            if !capture(window, to: path) {
                NSLog("Kovan: the window could not be captured to %@", path)
            }
            // Quit the normal way, so child processes end and pending changes are written. Scheduled on
            // the run loop, not called from this task: `terminate` waits in a nested run loop, and the
            // main queue this task runs on would not be served until it returned.
            RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        }
    }

    private static func capture(_ window: NSWindow?, to path: String) -> Bool {
        // The frame view includes the title bar buttons; the content view alone does not.
        guard let view = window?.contentView?.superview ?? window?.contentView, let layer = view.layer,
            let rendered = makeBitmap(view.bounds.size), let flattened = makeBitmap(view.bounds.size),
            let renderContext = NSGraphicsContext(bitmapImageRep: rendered),
            let flattenContext = NSGraphicsContext(bitmapImageRep: flattened)
        else { return false }

        // Rendering the layer tree keeps layer backgrounds, which `cacheDisplay` leaves out.
        layer.render(in: renderContext.cgContext)

        // A layer that clears its own backing store before drawing (the terminal's text layer does)
        // punches a transparent hole when it is rendered into a shared context. Flatten over the
        // window colour, which is what shows through on screen.
        let bounds = CGRect(origin: .zero, size: view.bounds.size)
        // A dynamic colour resolves in the current drawing appearance, not in the window's.
        var ground = NSColor.black.cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            ground = (window?.backgroundColor ?? .black).cgColor
        }
        flattenContext.cgContext.setFillColor(ground)
        flattenContext.cgContext.fill(bounds)
        if let image = rendered.cgImage {
            flattenContext.cgContext.draw(image, in: bounds)
        }
        guard let data = flattened.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }

    private static func makeBitmap(_ size: CGSize) -> NSBitmapImageRep? {
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    }
}
