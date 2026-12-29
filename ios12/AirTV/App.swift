import AVFoundation
import UIKit

@UIApplicationMain
final class App: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var listener: Listener?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        EventLog.shared.add("Opened \(Device.version)")
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let window = UIWindow(frame: UIScreen.main.bounds)
        self.window = window
        Theme.apply(to: window)
        window.rootViewController = Root()
        window.makeKeyAndVisible()
        // A new look needs new screens.
        listener = Listener([.look]) { [weak self] in
            guard let window = self?.window, let old = window.rootViewController as? Root else { return }
            Theme.apply(to: window)
            let root = Root()
            root.selectedIndex = old.selectedIndex
            window.rootViewController = root
        }
        Titles.shared.start {
            Model.shared.start()
            TraktAccount.shared.returned()
            TV.shared.check()
            #if DEBUG
            // The tests cannot send a file by AirDrop.
            if let file = ProcessInfo.processInfo.environment["AIRTV_IMPORT"], !file.isEmpty, let root = window.rootViewController { ImportPage.open(URL(fileURLWithPath: file), on: root) }
            #endif
        }
        return true
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        Model.shared.refreshIfOld()
        TV.shared.returned()
        TraktAccount.shared.returned()
    }

    func applicationDidReceiveMemoryWarning(_ application: UIApplication) { EventLog.shared.add("Memory warning at \(Device.memory) MB") }

    /// A file with settings that was opened in AirTV, such as one that came by AirDrop.
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        guard url.isFileURL, let root = window?.rootViewController else { return false }
        ImportPage.open(url, on: root)
        return true
    }
}

final class Navigation: UINavigationController {
    override var childForStatusBarStyle: UIViewController? { nil }
    override var preferredStatusBarStyle: UIStatusBarStyle { Theme.isDark ? .lightContent : .default }
}

/// The four places of the app, with a bar above the tabs while the TV plays something.
final class Root: UITabBarController {
    private let bar = TVBar()
    private var listener: Listener?

    override func viewDidLoad() {
        super.viewDidLoad()
        viewControllers = [("Library", LibraryPage() as UIViewController, Icon.grid), ("Explore", ExploreScreen(), Icon.compass), ("Folders", FolderPage(nil), Icon.folder), ("Settings", SettingsPage(), Icon.gear)].map { title, page, icon in
            page.title = title
            let navigation = Navigation(rootViewController: page)
            navigation.navigationBar.prefersLargeTitles = true
            navigation.tabBarItem = UITabBarItem(title: title, image: icon, selectedImage: nil)
            return navigation
        }
        view.addSubview(bar)
        bar.open = { [weak self] in self?.show(RemotePage()) }
        listener = Listener([.tv]) { [weak self] in self?.update() }
        update()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // On an iPad with iOS 18 the tabs are at the top, outside of this view.
        let isBelow = tabBar.isDescendant(of: view) && tabBar.frame.minY > view.bounds.midY
        let end = isBelow ? tabBar.convert(tabBar.bounds, to: view).minY : view.bounds.maxY - view.safeAreaInsets.bottom
        bar.frame = CGRect(x: 0, y: end - TVBar.height, width: view.bounds.width, height: TVBar.height)
        view.bringSubviewToFront(bar)
    }

    private func update() {
        bar.update()
        let space = bar.isHidden ? 0 : TVBar.height
        for page in viewControllers ?? [] where page.additionalSafeAreaInsets.bottom != space { page.additionalSafeAreaInsets.bottom = space }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { Theme.isDark ? .lightContent : .default }
}

/// What the TV is playing. A touch opens the remote.
final class TVBar: UIView {
    static let height: CGFloat = 58
    var open: () -> Void = {}
    private let title = UILabel(.subheadline, bold: true)
    private let detail = UILabel(.caption1, Theme.faint)
    private let line = ProgressLine()
    private let button = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.chosen
        button.addTarget(self, action: #selector(toggle), for: .touchUpInside)
        button.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let row = UIStackView(.horizontal, 12, [UIStackView(.vertical, 2, [title, detail]), button], align: .center)
        add(row)
        add(line)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 18), row.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor), line.trailingAnchor.constraint(equalTo: trailingAnchor), line.topAnchor.constraint(equalTo: topAnchor),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func update() {
        let tv = TV.shared
        isHidden = !tv.isPlaying
        guard let state = tv.state, tv.isPlaying else { return }
        title.text = state.title ?? ""
        detail.text = "On \(tv.name)"
        line.share = state.duration > 0 ? tv.livePosition / state.duration : 0
        button.setImage(state.status == "paused" ? Icon.play : Icon.pause, for: .normal)
    }

    @objc private func tapped() { open() }
    @objc private func toggle() { TV.shared.control(TV.shared.state?.status == "paused" ? "play" : "pause") }
}

/// iOS 12 has no symbols of its own, so the few that are needed are drawn here.
enum Icon {
    static let grid = draw { path in
        for x in [2.0, 14.0] { for y in [2.0, 14.0] { path.append(UIBezierPath(roundedRect: CGRect(x: x, y: y, width: 9, height: 9), cornerRadius: 2)) } }
    }
    static let compass = draw { path in
        path.usesEvenOddFillRule = true
        path.append(UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 23, height: 23)))
        path.append(UIBezierPath(ovalIn: CGRect(x: 3, y: 3, width: 19, height: 19)))
        path.move(to: CGPoint(x: 18, y: 7))
        path.addLine(to: CGPoint(x: 14.5, y: 14.5))
        path.addLine(to: CGPoint(x: 7, y: 18))
        path.addLine(to: CGPoint(x: 10.5, y: 10.5))
        path.close()
    }
    static let folder = draw { path in
        path.append(UIBezierPath(roundedRect: CGRect(x: 1, y: 4, width: 10, height: 6), cornerRadius: 2))
        path.append(UIBezierPath(roundedRect: CGRect(x: 1, y: 7, width: 23, height: 15), cornerRadius: 2.5))
    }
    static let gear = draw { path in
        for y in [4.0, 12.0, 20.0] { path.append(UIBezierPath(roundedRect: CGRect(x: 1, y: y, width: 23, height: 2), cornerRadius: 1)) }
        for (x, y) in [(15.0, 1.5), (4.0, 9.5), (12.0, 17.5)] { path.append(UIBezierPath(ovalIn: CGRect(x: x, y: y, width: 7, height: 7))) }
    }
    static let play = draw { path in
        path.move(to: CGPoint(x: 6, y: 3))
        path.addLine(to: CGPoint(x: 22, y: 12.5))
        path.addLine(to: CGPoint(x: 6, y: 22))
        path.close()
    }
    static let pause = draw { path in
        for x in [5.0, 14.5] { path.append(UIBezierPath(roundedRect: CGRect(x: x, y: 3, width: 5.5, height: 19), cornerRadius: 1.5)) }
    }

    private static func draw(_ shape: (UIBezierPath) -> Void) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 25, height: 25)).image { _ in
            let path = UIBezierPath()
            shape(path)
            UIColor.black.setFill()
            path.fill()
        }.withRenderingMode(.alwaysTemplate)
    }
}
