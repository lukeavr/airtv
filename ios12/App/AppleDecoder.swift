import AVFoundation
import UIKit

/// Tries Apple's own decoder on a piece of an MKV file, as fast as it can go. VLC never uses that decoder for HEVC on this iPad.
final class AppleDecoder: UIViewController {
    private static let pieceSize = 40_000_000

    private let link: URL
    private let size: Int64
    private let hint: String
    private let label = UILabel()
    private let screen = AVSampleBufferDisplayLayer()
    private var isClosed = false
    private let speed = DecoderSpeed()

    init(link: URL, size: Int64, hint: String) {
        (self.link, self.size, self.hint) = (link, size, hint)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        screen.videoGravity = .resizeAspect
        view.layer.addSublayer(screen)
        label.numberOfLines = 0
        label.textColor = .white
        label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        label.backgroundColor = UIColor(white: 0, alpha: 0.6)
        let button = UIButton(type: .system)
        button.setTitle("Close", for: .normal)
        button.setTitleColor(.white, for: .normal)
        button.backgroundColor = UIColor(white: 0.2, alpha: 0.8)
        button.layer.cornerRadius = 8
        button.addTarget(self, action: #selector(close), for: .touchUpInside)
        for item in [label, button] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            label.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -12),
            button.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            button.widthAnchor.constraint(equalToConstant: 200),
            button.heightAnchor.constraint(equalToConstant: 44),
            button.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
        ])
        UIApplication.shared.isIdleTimerDisabled = true
        begin()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        screen.frame = view.bounds
    }

    @objc private func close() {
        isClosed = true
        speed.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        dismiss(animated: true)
    }

    private func begin() {
        label.text = " Reading about 40 MB of the video "
        Fetch.part(of: link, from: 0, count: 2_000_000) { [weak self] result in
            guard let self = self, !self.isClosed else { return }
            switch result {
            case .failure(let error): self.finish(error.text)
            case .success(let head):
                guard let track = Matroska.track(in: head) else { return self.finish("this test only reads MKV files") }
                guard track.isHEVC || track.isH264 else { return self.finish("this test only reads HEVC and H.264, not \(track.codec)") }
                // A quarter of the way in is past the calm opening.
                Fetch.part(of: self.link, from: self.size / 4, count: Self.pieceSize) { [weak self] result in
                    guard let self = self, !self.isClosed else { return }
                    switch result {
                    case .failure(let error): self.finish(error.text)
                    case .success(let piece):
                        self.label.text = " Decoding as fast as it can. The picture will jump. "
                        self.speed.show = { [weak self] image in DispatchQueue.main.async { self?.show(image) } }
                        DispatchQueue.global(qos: .userInitiated).async {
                            let words = self.speed.run(piece, track)
                            self.finish("\(words), memory \(Report.memory) MB, \(Report.heat)")
                        }
                    }
                }
            }
        }
    }

    private func finish(_ words: String) {
        DispatchQueue.main.async {
            guard !self.isClosed else { return }
            self.label.text = " Result: \(words) \n In the report "
            UIApplication.shared.isIdleTimerDisabled = false
            Report.add("Apple's decoder: \(words), \(self.hint)")
        }
    }

    /// Shows a picture now and then, as proof that it is not black.
    private func show(_ image: CVImageBuffer) {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format)
        guard let picture = format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: image, formatDescription: picture, sampleTiming: &timing, sampleBufferOut: &sample
        )
        guard let ready = sample else { return }
        if let list = CMSampleBufferGetSampleAttachmentsArray(ready, createIfNecessary: true) as? [NSMutableDictionary] {
            list.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        if screen.status == .failed { screen.flush() }
        screen.enqueue(ready)
    }
}
