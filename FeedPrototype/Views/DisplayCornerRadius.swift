import UIKit

extension UIView {
    /// The display's corner radius, from UIKit's private `_displayCornerRadius` (Telegram's
    /// `DeviceMetrics.screenCornerRadius` is a fixed table that lags new devices); 55 out of a window.
    var displayCornerRadius: CGFloat {
        (window?.screen.value(forKey: "_displayCornerRadius") as? CGFloat) ?? 55
    }
}
