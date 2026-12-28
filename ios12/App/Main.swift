import UIKit

@UIApplicationMain
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UINavigationController(rootViewController: MainScreen())
        window.makeKeyAndVisible()
        self.window = window
        if Report.lines.isEmpty { Report.add("Opened") }
        return true
    }
}

final class MainScreen: UITableViewController {
    private lazy var tv: TVTest = {
        let tv = TVTest(screen: self)
        tv.status = { [weak self] in self?.navigationItem.prompt = $0 }
        return tv
    }()

    init() { super.init(style: .grouped) }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "AirTV Test"
        Report.changed = { [weak self] in self?.tableView.reloadData() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    private var rows: [[(title: String, detail: String, action: (UIView) -> Void)]] {
        [
            [
                ("Check secure connections", "Whether this iPad still trusts the services AirTV uses", { [unowned self] _ in self.checkServices() }),
            ],
            [
                ("TorBox key", Store.secret("torbox") == nil ? "Not set" : "Saved on this iPad", { [unowned self] _ in self.askKey() }),
                ("Choose a video", "Play it here, as TorBox's stream, or on the TV", { [unowned self] _ in self.chooseVideo() }),
            ],
            [
                ("Connect to the TV", "Open AirTV on the TV first", { [unowned self] _ in self.tv.find() }),
                ("Wake the TV", "Sends the signal from this app, without MagicPacket", { [unowned self] _ in self.tv.wake() }),
            ],
            [
                ("Share the report", "It holds no titles, links, keys or addresses", { [unowned self] in self.share($0) }),
                ("Clear the report", "", { _ in Report.clear() }),
            ],
        ]
    }

    override func numberOfSections(in tableView: UITableView) -> Int { rows.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows[section].count }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        ["1. Services", "2. Playing", "3. TV", "4. Report"][section]
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 3 ? Report.lines.reversed().joined(separator: "\n\n") : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "row") ?? UITableViewCell(style: .subtitle, reuseIdentifier: "row")
        let row = rows[indexPath.section][indexPath.row]
        cell.textLabel?.text = row.title
        cell.detailTextLabel?.text = row.detail
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        rows[indexPath.section][indexPath.row].action(tableView.cellForRow(at: indexPath) ?? tableView)
    }

    private func checkServices() {
        navigationItem.prompt = "Checking"
        ServiceCheck.run { self.navigationItem.prompt = nil }
    }

    private func askKey() {
        Ask.text("TorBox key", message: "It stays in this iPad's Keychain.", old: nil, isSecret: true, on: self) {
            Store.set($0, for: "torbox")
            self.tableView.reloadData()
        }
    }

    private func chooseVideo() {
        guard let key = Store.secret("torbox") else { return askKey() }
        navigationItem.prompt = "Loading your library"
        TorBox(key: key).videos { result in
            self.navigationItem.prompt = nil
            switch result {
            case .failure(let error):
                Report.add("Library: \(error.text)")
                Ask.tell("Could not load your library", error.text, on: self)
            case .success(let videos):
                Report.add("Library: \(videos.count) videos, \(videos.filter { $0.isHEVC }.count) named as HEVC, \(videos.filter { $0.isH264 }.count) as H.264")
                self.navigationController?.pushViewController(VideoList(videos, torBox: TorBox(key: key), tv: self.tv), animated: true)
            }
        }
    }

    private func share(_ source: UIView) {
        let sheet = UIActivityViewController(activityItems: [Report.text], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = source
        sheet.popoverPresentationController?.sourceRect = source.bounds
        present(sheet, animated: true)
    }
}

final class VideoList: UITableViewController, UISearchResultsUpdating {
    private let all: [Video]
    private var shown: [Video]
    private let torBox: TorBox
    private let tv: TVTest
    private let kinds = UISegmentedControl(items: ["All", "H.264", "HEVC", "HEVC 10-bit"])
    private let search = UISearchController(searchResultsController: nil)

    init(_ videos: [Video], torBox: TorBox, tv: TVTest) {
        (all, shown, self.torBox, self.tv) = (videos, videos, torBox, tv)
        super.init(style: .plain)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        kinds.selectedSegmentIndex = 0
        kinds.addTarget(self, action: #selector(filter), for: .valueChanged)
        navigationItem.titleView = kinds
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
    }

    func updateSearchResults(for searchController: UISearchController) { filter() }

    @objc private func filter() {
        let words = search.searchBar.text ?? ""
        shown = all.filter { video in
            let fits: Bool
            switch kinds.selectedSegmentIndex {
            case 1: fits = video.isH264
            case 2: fits = video.isHEVC && !video.isTenBit
            case 3: fits = video.isHEVC && video.isTenBit
            default: fits = true
            }
            return fits && (words.isEmpty || video.name.localizedCaseInsensitiveContains(words))
        }
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { shown.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "video") ?? UITableViewCell(style: .subtitle, reuseIdentifier: "video")
        cell.textLabel?.text = shown[indexPath.row].name
        cell.detailTextLabel?.text = shown[indexPath.row].hint
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let video = shown[indexPath.row]
        let sheet = UIAlertController(title: video.name, message: video.hint, preferredStyle: .actionSheet)
        func add(_ title: String, _ action: @escaping () -> Void) { sheet.addAction(UIAlertAction(title: title, style: .default) { _ in action() }) }
        add("Play here") { self.play(video, isFast: false) }
        add("Play here, faster decoding") { self.play(video, isFast: true) }
        add("TorBox's stream, original size") { self.stream(video, height: nil) }
        add("TorBox's stream, 1080p") { self.stream(video, height: 1080) }
        add("TorBox's stream, 720p") { self.stream(video, height: 720) }
        if tv.isConnected {
            add("Play on the TV") {
                self.link(video) {
                    self.navigationController?.popViewController(animated: true)
                    self.tv.play($0)
                }
            }
        }
        let cell = tableView.cellForRow(at: indexPath) ?? tableView
        sheet.popoverPresentationController?.sourceView = cell
        sheet.popoverPresentationController?.sourceRect = cell.bounds
        // An open search is itself a presented screen.
        (presentedViewController ?? self).present(sheet, animated: true)
    }

    private var top: UIViewController { presentedViewController ?? self }

    private func link(_ video: Video, done: @escaping (URL) -> Void) {
        navigationItem.prompt = "Asking TorBox"
        torBox.link(video) { result in
            self.navigationItem.prompt = nil
            switch result {
            case .success(let link): done(link)
            case .failure(let error): self.fail(error)
            }
        }
    }

    private func play(_ video: Video, isFast: Bool) {
        link(video) { self.top.present(EnginePlayer(link: $0, hint: video.hint, isFast: isFast), animated: true) }
    }

    private func stream(_ video: Video, height: Int?) {
        navigationItem.prompt = "Asking TorBox for its stream"
        let name = "TorBox's stream, \(height.map { "\($0)p" } ?? "original size")"
        torBox.stream(video, height: height) { result in
            self.navigationItem.prompt = nil
            switch result {
            case .success(let found):
                Report.add("\(name): \(found.about)")
                StreamPlayer.play(found.link, name: name, over: self.top)
            case .failure(let error): self.fail(error)
            }
        }
    }

    private func fail(_ error: Failure) {
        Report.add(error.text)
        Ask.tell("That did not work", error.text, on: top)
    }
}
