import SwiftUI
import UIKit

// iPads that stop at iPadOS 16 have two slow processor cores. This keeps work that can wait away from the moments when a page scrolls.

extension View {
    /// Does something for a view once no page scrolls any more. It is left out when the view has gone by then.
    func whenStill(_ action: @escaping @MainActor () -> Void) -> some View {
        task {
            await StillQueue.shared.turn()
            if !Task.isCancelled { action() }
        }
    }
}

/// Lets one view at a time go on, only while nothing scrolls. The one that came last goes first, because it is the likeliest to be on screen.
@MainActor
private final class StillQueue {
    static let shared = StillQueue()

    @MainActor
    private final class Ticket {
        var goOn: CheckedContinuation<Void, Never>?
        func use() {
            goOn?.resume()
            goOn = nil
        }
    }

    private var waiting: [Ticket] = []
    private var timer: Timer?

    func turn() async {
        let ticket = Ticket()
        await withTaskCancellationHandler {
            await withCheckedContinuation { next in
                ticket.goOn = next
                waiting.append(ticket)
                start()
            }
        } onCancel: {
            // Its view has scrolled away, so it must not take the turn of another one.
            Task { @MainActor in ticket.use() }
        }
    }

    private func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.03, repeats: true) { _ in MainActor.assumeIsolated { StillQueue.shared.next() } }
        // iOS leaves this mode while a finger or its swing moves a page.
        RunLoop.main.add(timer, forMode: .default)
        self.timer = timer
    }

    private func next() {
        while let ticket = waiting.popLast() {
            guard ticket.goOn != nil else { continue }
            return ticket.use()
        }
        timer?.invalidate()
        timer = nil
    }
}

/// Finds the card of a title without going through the whole library for every card on the screen.
@MainActor
enum CardIndex {
    /// Kept as well as its index, so that another library can never have the same place in memory.
    private static var cards: [TitleCard] = []
    private static var byID: [String: Int] = [:]
    private static var byTitle: [TitleID: Int] = [:]

    /// The same as `Catalogue.card`.
    static func card(_ id: String, in catalogue: Catalogue) -> TitleCard? {
        if id.hasPrefix("file:") { return catalogue.card(id) }
        read(catalogue)
        return byID[id].map { cards[$0] }
    }

    static func card(of title: TitleID, in catalogue: Catalogue) -> TitleCard? {
        read(catalogue)
        return byTitle[title].map { cards[$0] }
    }

    private static func read(_ catalogue: Catalogue) {
        let new = catalogue.cards
        let isSame = new.count == cards.count && new.withUnsafeBufferPointer { first in cards.withUnsafeBufferPointer { first.baseAddress == $0.baseAddress } }
        guard !isSame else { return }
        (cards, byID, byTitle) = (new, [:], [:])
        for (place, card) in new.enumerated() {
            for id in [card.id] + card.keys where byID[id] == nil { byID[id] = place }
            if let title = card.summary?.id, byTitle[title] == nil { byTitle[title] = place }
        }
    }
}

/// Prepares pictures for the screen one after another, behind everything else.
enum PictureDecoder {
    private static let queue = DispatchQueue(label: "app.airtv.pictures", qos: .utility)

    static func decode(_ data: Data) async -> UIImage? {
        await withCheckedContinuation { done in queue.async { done.resume(returning: UIImage(data: data)?.preparingForDisplay()) } }
    }
}

/// Notes in the problem report how evenly pages scroll. It only counts pictures that came late because the app was busy. When a page stutters
/// and nothing came late, or the app was hardly busy, drawing is what takes too long.
@MainActor
final class ScrollWatch: NSObject {
    static let shared = ScrollWatch()

    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var place = ""
    private var (seconds, late, longest) = (0.0, 0, 0.0)
    /// How long the main thread has computed, in all and since the last note. Many late pictures with little of this means that drawing is slow.
    private var (lastWork, work) = (0.0, 0.0)

    /// A longer time than this is a new scroll, not a late picture.
    private static let pause = 1.0
    private static let enough = 10.0

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        // This mode is only on while a page scrolls, so the rest of the time nothing runs.
        link.add(to: .main, forMode: .tracking)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let gap = link.timestamp - last
        last = link.timestamp
        let worked = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9
        let newWork = worked - lastWork
        lastWork = worked
        guard gap > 0, gap < Self.pause else { return }
        let now = SharedPlayer.shared.navigation?.section.map { "\($0)" } ?? "?"
        if now != place {
            note()
            place = now
        }
        seconds += gap
        work += newWork
        if gap > link.duration * 1.5 {
            late += Int((gap / link.duration).rounded()) - 1
            longest = max(longest, gap)
        }
        if seconds >= Self.enough { note() }
    }

    private func note() {
        if seconds >= 2 {
            EventLog.shared.add("Scrolling: \(place), \(Int(seconds)) s, \(late) pictures late, the longest wait \(Int(longest * 1000)) ms, app busy \(Int(work / seconds * 100))%")
        }
        (seconds, late, longest, work) = (0, 0, 0, 0)
    }
}
