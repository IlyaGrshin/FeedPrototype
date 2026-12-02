import UIKit

/// A view backed by a `CABackdropLayer`, which samples whatever is composited behind it and runs
/// its `filters` on that.
class BackdropView: UIView {
    override class var layerClass: AnyClass { NSClassFromString("CABackdropLayer") ?? CALayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        // Full resolution (backdrops can sample at a fraction, which smudges small radii).
        layer.setValue(1.0, forKey: "scale")
    }

    required init?(coder: NSCoder) { fatalError() }
}
