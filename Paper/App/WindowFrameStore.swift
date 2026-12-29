import AppKit

/// A document window's last frame. By default one frame for the app;
/// `window.remember = file` keeps one per file instead. The Markdown
/// file stays the only document state; this lives in `UserDefaults`
/// beside zoom, so a relaunch can put the window back.
enum WindowFrameStore {
    static let defaultsKey = "paper.documentWindowFrames"
    static let appDefaultsKey = "paper.documentWindowFrame"
    static let minimumSize = CGSize(width: 640, height: 520)

    /// One screen's identity and visible area, enough to clamp without
    /// talking to `NSScreen` in tests.
    struct Screen: Equatable, Sendable {
        var id: String
        var visible: CGRect
    }

    struct Record: Equatable, Sendable {
        var frame: CGRect
        var screenID: String?
    }

    /// Standardized path: two URLs for the same file share a frame, and a
    /// rename is a different file, which is the conservative choice.
    static func key(for url: URL) -> String {
        url.standardizedFileURL.path
    }

    static func load(for url: URL, defaults: UserDefaults = .standard) -> Record? {
        guard let all = defaults.dictionary(forKey: defaultsKey),
              let raw = all[key(for: url)] as? [String: Any] else { return nil }
        return record(from: raw)
    }

    static func save(
        _ frame: CGRect, screenID: String?, for url: URL, defaults: UserDefaults = .standard
    ) {
        var all = defaults.dictionary(forKey: defaultsKey) ?? [:]
        all[key(for: url)] = dictionary(from: Record(frame: frame, screenID: screenID))
        defaults.set(all, forKey: defaultsKey)
    }

    static func loadApp(defaults: UserDefaults = .standard) -> Record? {
        guard let raw = defaults.dictionary(forKey: appDefaultsKey) else { return nil }
        return record(from: raw)
    }

    static func saveApp(
        _ frame: CGRect, screenID: String?, defaults: UserDefaults = .standard
    ) {
        defaults.set(dictionary(from: Record(frame: frame, screenID: screenID)), forKey: appDefaultsKey)
    }

    /// Fits `frame` onto a still-connected screen. Prefers the screen it
    /// was saved on; otherwise the screen it still intersects; otherwise
    /// `fallback`. Size shrinks to the visible area and never below the
    /// document minimum unless the screen itself is smaller.
    static func clamped(
        _ frame: CGRect,
        screens: [Screen],
        preferredScreenID: String?,
        fallback: CGRect,
        minimumSize: CGSize = minimumSize
    ) -> CGRect {
        let visible = targetVisible(
            frame: frame, screens: screens, preferredScreenID: preferredScreenID, fallback: fallback
        )
        let minWidth = min(minimumSize.width, visible.width)
        let minHeight = min(minimumSize.height, visible.height)
        let width = min(max(frame.width, minWidth), visible.width)
        let height = min(max(frame.height, minHeight), visible.height)
        let x = min(max(frame.minX, visible.minX), visible.maxX - width)
        let y = min(max(frame.minY, visible.minY), visible.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func screenID(of screen: NSScreen?) -> String? {
        guard let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return nil }
        return number.stringValue
    }

    static func screensFromAppKit() -> [Screen] {
        NSScreen.screens.compactMap { screen in
            guard let id = screenID(of: screen) else { return nil }
            return Screen(id: id, visible: screen.visibleFrame)
        }
    }

    private static func targetVisible(
        frame: CGRect, screens: [Screen], preferredScreenID: String?, fallback: CGRect
    ) -> CGRect {
        if let preferredScreenID, let match = screens.first(where: { $0.id == preferredScreenID }) {
            return match.visible
        }
        if let hit = screens.first(where: { $0.visible.intersects(frame) }) {
            return hit.visible
        }
        return fallback
    }

    private static func dictionary(from record: Record) -> [String: Any] {
        var raw: [String: Any] = [
            "x": record.frame.origin.x,
            "y": record.frame.origin.y,
            "width": record.frame.size.width,
            "height": record.frame.size.height,
        ]
        if let screenID = record.screenID { raw["screen"] = screenID }
        return raw
    }

    private static func record(from raw: [String: Any]) -> Record? {
        guard let x = double(raw["x"]), let y = double(raw["y"]),
              let width = double(raw["width"]), let height = double(raw["height"]),
              width > 0, height > 0 else { return nil }
        return Record(
            frame: CGRect(x: x, y: y, width: width, height: height),
            screenID: raw["screen"] as? String
        )
    }

    private static func double(_ value: Any?) -> Double? {
        if let number = value as? Double { return number }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }
}
