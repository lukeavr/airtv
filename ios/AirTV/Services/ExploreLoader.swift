import SwiftUI

/// Fetches a list page by page.
@MainActor
@Observable
final class ExploreLoader {
    private(set) var titles: [TitleSummary] = []
    private(set) var problem: String?
    private(set) var hasMore = true
    @ObservationIgnored private var list: ExploreList?
    @ObservationIgnored private var page = 0
    @ObservationIgnored private var isLoading = false

    /// Shows a list from its start. Coming back to the same list keeps what is there.
    func show(_ list: ExploreList) async {
        guard list != self.list || titles.isEmpty else { return }
        if list != self.list { (self.list, titles, page, hasMore, isLoading) = (list, [], 0, true, false) }
        // The first page of a search can hold only people, which are left out.
        repeat { await more() } while titles.isEmpty && hasMore && problem == nil && page < 3 && !Task.isCancelled && list == self.list
    }

    func more() async {
        guard let list, hasMore, !isLoading else { return }
        isLoading = true
        problem = nil
        let result: Result<ExplorePage, Error>
        do { result = .success(try await TitleStore.shared.explore(list, page: page + 1)) } catch { result = .failure(error) }
        // Another list was asked for meanwhile.
        guard list == self.list else { return }
        isLoading = false
        switch result {
        case .success(let found):
            page += 1
            hasMore = found.hasMore
            // A title can move to the next page between two requests.
            let known = Set(titles.map(\.id))
            titles += found.titles.filter { !known.contains($0.id) }
        case .failure(let error):
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}
