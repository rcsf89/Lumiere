import LumiereCore

/// Admission uses the calling thread's actual DPI context, not a prior
/// request to set a process default and not the target application's DPI.
/// The OS compares handles (including flags), never raw pointer bit patterns.
enum WindowsCaptureDpiPolicy {
    enum Mode: Equatable, Sendable { case perMonitor, perMonitorV2 }

    /// Never change a worker's DPI context to make an old observation fit.
    /// Both accepted modes use physical pixels, but a protected render must
    /// retain the mode under which its original observation was admitted.
    static func mode<Context>(_ current: Context?, isPerMonitor: (Context) -> Bool,
                              isPerMonitorV2: (Context) -> Bool) -> Mode? {
        guard let current else { return nil }
        if isPerMonitorV2(current) { return .perMonitorV2 }
        if isPerMonitor(current) { return .perMonitor }
        return nil
    }

    static func permits<Context>(_ current: Context?, isPerMonitor: (Context) -> Bool,
                                 isPerMonitorV2: (Context) -> Bool) -> Bool {
        guard let current else { return false }
        return isPerMonitor(current) || isPerMonitorV2(current)
    }
}

/// RECT edges are individually valid signed LONGs, but their difference
/// need not fit a LONG. Widen *before* subtraction, and do not fabricate an
/// alternative display when a native enumeration has impossible extents.
enum WindowsNativeGeometry {
    static func monitorExtent(from lower: Int32, to upper: Int32) -> Int32? {
        let extent = Int64(upper) - Int64(lower)
        guard extent > 0 else { return nil }
        return Int32(exactly: extent)
    }

    static func windowRect(left: Int32, top: Int32, right: Int32, bottom: Int32) -> Rect? {
        let width = Int64(right) - Int64(left), height = Int64(bottom) - Int64(top)
        guard width >= 0, height >= 0 else { return nil }
        return Rect(x: Double(left), y: Double(top), width: Double(width), height: Double(height))
    }
}
