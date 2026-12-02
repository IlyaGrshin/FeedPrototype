import UIKit

/// The first keyboard of the process costs 300–700 ms of main thread inside `becomeFirstResponder`
/// (measured on the News search: the transition froze on its first frame); later ones ~15 ms. The
/// catalog pays it once at launch with an offscreen field focused and dropped in the same turn, so
/// no keyboard shows.
@MainActor enum KeyboardPrewarm {
    private static var isDone = false

    static func run() {
        guard !isDone else { return }
        isDone = true
        // After the launch's first frames and pushes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            let window = UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                .first
            guard let window else { return }
            let field = UITextField(frame: CGRect(x: -1000, y: -1000, width: 10, height: 10))
            field.autocorrectionType = .no
            window.addSubview(field)
            field.becomeFirstResponder()
            field.resignFirstResponder()
            field.removeFromSuperview()
        }
    }
}
