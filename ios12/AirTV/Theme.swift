import UIKit

/// The colours of the app. iOS 12 has no dark mode, so every screen asks here, and is made again when the choice changes.
enum Theme {
    static var isDark: Bool { Options.isDark }
    static var background: UIColor { isDark ? UIColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1) : UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1) }
    /// A wallpaper shows through.
    static var card: UIColor { Wallpaper.isOn ? solidCard.withAlphaComponent(0.55) : solidCard }
    static var solidCard: UIColor { isDark ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 1) : .white }
    static var chosen: UIColor { isDark ? UIColor(white: 0.26, alpha: 1) : UIColor(white: 0.86, alpha: 1) }
    static var line: UIColor { isDark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.12) }
    static var text: UIColor { isDark ? .white : UIColor(white: 0.08, alpha: 1) }
    static var faint: UIColor { isDark ? UIColor(white: 1, alpha: 0.6) : UIColor(white: 0, alpha: 0.55) }

    /// The main app's colours, by its names for them: for dark, and for light where the text in them must be darker.
    static let accents: [(name: String, dark: UIColor, light: UIColor)] = [
        ("amber", colour(1, 0.69, 0.125), colour(0.72, 0.43, 0)), ("teal", colour(0.2, 0.76, 0.7), colour(0, 0.5, 0.45)),
        ("blue", colour(0.25, 0.6, 1), colour(0, 0.42, 0.88)), ("indigo", colour(0.52, 0.5, 1), colour(0.3, 0.27, 0.85)),
        ("purple", colour(0.82, 0.4, 0.92), colour(0.62, 0.13, 0.7)), ("pink", colour(1, 0.35, 0.47), colour(0.85, 0.1, 0.25)),
        ("green", colour(0.25, 0.82, 0.4), colour(0.08, 0.5, 0.2)), ("graphite", colour(0.65, 0.65, 0.68), colour(0.4, 0.4, 0.43)),
    ]

    static var accent: UIColor {
        let found = accents.first { $0.name == Options.accent } ?? accents[0]
        return isDark ? found.dark : found.light
    }
    /// Text on the accent.
    static var onAccent: UIColor { isDark ? .black : .white }

    private static func colour(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }

    static func apply(to window: UIWindow?) {
        window?.tintColor = accent
        window?.backgroundColor = background
        let bar = UINavigationBar.appearance()
        bar.barStyle = isDark ? .black : .default
        bar.isTranslucent = true
        bar.titleTextAttributes = [.foregroundColor: text]
        bar.largeTitleTextAttributes = [.foregroundColor: text]
        UITabBar.appearance().barStyle = isDark ? .black : .default
        UITextField.appearance().keyboardAppearance = isDark ? .dark : .light
        UITableView.appearance().separatorColor = line
    }
}

extension UILabel {
    /// A label that follows the text size chosen in iOS.
    convenience init(_ style: UIFont.TextStyle, _ colour: UIColor = Theme.text, lines: Int = 1, bold: Bool = false) {
        self.init()
        let usual = UIFont.preferredFont(forTextStyle: style)
        font = bold ? usual.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? usual : usual
        textColor = colour
        numberOfLines = lines
        adjustsFontForContentSizeCategory = !bold
    }
}

extension UIView {
    func add(_ child: UIView) {
        child.translatesAutoresizingMaskIntoConstraints = false
        addSubview(child)
    }

    /// Fills this view, or its safe area.
    func fill(with child: UIView, inset: CGFloat = 0) {
        add(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: topAnchor, constant: inset), child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset), child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
        ])
    }

    func round(_ radius: CGFloat = 8) {
        layer.cornerRadius = radius
        clipsToBounds = true
    }
}

extension UIStackView {
    convenience init(_ axis: NSLayoutConstraint.Axis, _ spacing: CGFloat, _ views: [UIView] = [], align: UIStackView.Alignment = .fill) {
        self.init(arrangedSubviews: views)
        (self.axis, self.spacing, alignment) = (axis, spacing, align)
    }

    func clear() { arrangedSubviews.forEach { $0.removeFromSuperview() } }
}

/// A button that runs a piece of code.
final class ActionButton: UIButton {
    enum Style { case filled, soft, plain, overVideo }

    var action: (ActionButton) -> Void = { _ in }

    convenience init(_ title: String, _ style: Style = .soft, _ action: @escaping (ActionButton) -> Void) {
        self.init(type: .system)
        setTitle(title, for: .normal)
        titleLabel?.font = .preferredFont(forTextStyle: style == .filled ? .headline : .body)
        titleLabel?.adjustsFontForContentSizeCategory = true
        self.action = action
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        guard style != .plain else { return }
        contentEdgeInsets = UIEdgeInsets(top: 11, left: 18, bottom: 11, right: 18)
        layer.cornerRadius = 10
        switch style {
        case .filled:
            backgroundColor = Theme.accent
            setTitleColor(Theme.onAccent, for: .normal)
        case .overVideo:
            backgroundColor = UIColor(white: 0.2, alpha: 0.85)
            setTitleColor(.white, for: .normal)
        default: backgroundColor = Theme.chosen
        }
    }

    @objc private func tapped() { action(self) }
}

/// How far something has been watched.
final class ProgressLine: UIView {
    var share = 0.0 {
        didSet {
            isHidden = share <= 0
            setNeedsLayout()
        }
    }
    private let fillLayer = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0.5, alpha: 0.5)
        fillLayer.backgroundColor = Theme.accent.cgColor
        layer.addSublayer(fillLayer)
        round(2)
        isHidden = true
        heightAnchor.constraint(equalToConstant: 4).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        fillLayer.frame = CGRect(x: 0, y: 0, width: bounds.width * CGFloat(min(1, max(0, share))), height: bounds.height)
    }
}

extension UIViewController {
    func tell(_ title: String, _ message: String? = nil) {
        guard !title.isEmpty else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        show(alert)
    }

    /// Presents it above whatever is already there.
    func show(_ page: UIViewController) {
        var top: UIViewController = self
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        top.present(page, animated: true)
    }

    struct Choice {
        var title: String
        var isChosen = false
        var isDestructive = false
        var action: () -> Void
    }

    /// A list to choose from. The iPad shows it beside `source`.
    func choose(_ title: String?, _ message: String? = nil, from source: UIView?, _ choices: [Choice]) {
        let sheet = UIAlertController(title: title, message: message, preferredStyle: .actionSheet)
        for choice in choices {
            sheet.addAction(UIAlertAction(title: (choice.isChosen ? "✓ " : "") + choice.title, style: choice.isDestructive ? .destructive : .default) { _ in choice.action() })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        let place: UIView = source ?? view
        sheet.popoverPresentationController?.sourceView = place
        sheet.popoverPresentationController?.sourceRect = source == nil ? CGRect(x: place.bounds.midX, y: place.bounds.midY, width: 1, height: 1) : place.bounds
        if source == nil { sheet.popoverPresentationController?.permittedArrowDirections = [] }
        show(sheet)
    }

    /// Asks for one line of text.
    func ask(_ title: String, _ message: String?, placeholder: String, text: String = "", isNumber: Bool = false, button: String, done: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addTextField { field in
            (field.placeholder, field.text) = (placeholder, text)
            (field.autocorrectionType, field.autocapitalizationType, field.clearButtonMode) = (.no, .none, .whileEditing)
            if isNumber { field.keyboardType = .numberPad }
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: button, style: .default) { [weak alert] _ in done(alert?.textFields?.first?.text ?? "") })
        show(alert)
    }
}

/// Such as 1:02:03 or 4:05.
func clock(_ time: Double) -> String {
    let whole = Int(max(0, time.isFinite ? time : 0))
    let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
    return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
}

/// Such as "1 h 5 min left".
func timeLeft(_ time: Double) -> String {
    let minutes = max(1, Int((time / 60).rounded()))
    return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min left" : "\(minutes) min left"
}
