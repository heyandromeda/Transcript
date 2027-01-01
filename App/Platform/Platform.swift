import SwiftUI

/// The few facts that differ between Mac and iPhone.
@MainActor enum Platform {
    #if os(macOS)
    static let deviceName = "Mac"
    static let timeColumn = 3.8
    /// The Mac uses activity assertions around the work itself.
    static func keepAwake(_ on: Bool) {}
    #else
    static let deviceName = UIDevice.current.localizedModel
    static let timeColumn = 2.7
    static func keepAwake(_ on: Bool) { UIApplication.shared.isIdleTimerDisabled = on }
    #endif
}

extension GeometryProxy {
    /// Where a partly folded iPhone Duo bends. Nothing when it's closed or fully open, and on every other device.
    var fold: CGRect? {
        #if os(iOS)
        if #available(iOS 27.1, *) { return reservedRegions(kind: .division).first?.frame }
        #endif
        return nil
    }
}
