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
                ("Choose a video", "Play it here or on the TV, or test Apple's decoder", { [unowned self] _ in self.chooseVideo() }),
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
        add("Play here") { self.play(video, isApple: true) }
        add("Play here, VLC's own decoder") { self.play(video, isApple: false) }
        add("Test Apple's decoder") {
            self.link(video) { self.top.present(AppleDecoder(link: $0, size: video.size, hint: video.hint), animated: true) }
        }
        if tv.isConnected { add("Play on the TV") { self.playOnTV(video) } }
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

    private func play(_ video: Video, isApple: Bool) {
        link(video) { link in
            // The file itself knows more than its name.
            self.navigationItem.prompt = "Checking the video"
            Fetch.part(of: link, from: 0, count: 1_000_000) { result in
                self.navigationItem.prompt = nil
                let track = (try? result.get()).flatMap { Matroska.track(in: $0) }
                // Only MKV files tell. For the others, a name with HDR in it means the usual kind.
                let transfer = track.map { $0.transfer ?? 0 } ?? (video.name.lowercased().contains("hdr") ? 16 : 0)
                let start = {
                    self.top.present(EnginePlayer(link: link, hint: video.hint, isApple: isApple, transfer: transfer), animated: true)
                }
                guard let reason = track.map({ $0.problem }) ?? video.problem else { return start() }
                self.warn(video, reason, from: track == nil ? "name" : "file", tryAnyway: start)
            }
        }
    }

    private func warn(_ video: Video, _ reason: String, from source: String, tryAnyway: @escaping () -> Void) {
        Report.add("Warning shown: \(reason), known from the \(source)")
        let words = "It is \(reason), which is too much for this iPad." + (tv.isConnected ? "" : " Connect to the TV to play it there.")
        let alert = UIAlertController(title: "This video probably won't play well here", message: words, preferredStyle: .alert)
        if tv.isConnected { alert.addAction(UIAlertAction(title: "Play on the TV", style: .default) { _ in self.playOnTV(video) }) }
        alert.addAction(UIAlertAction(title: "Try it here", style: .default) { _ in tryAnyway() })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        top.present(alert, animated: true)
    }

    private func playOnTV(_ video: Video) {
        link(video) {
            self.navigationController?.popViewController(animated: true)
            self.tv.play($0)
        }
    }

    private func fail(_ error: Failure) {
        Report.add(error.text)
        Ask.tell("That did not work", error.text, on: top)
    }
}
