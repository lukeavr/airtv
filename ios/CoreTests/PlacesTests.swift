import Testing
@testable import AirTVCore

struct PlacesTests {
    @Test func withoutSitesWatchingIsInTheBar() {
        let places = BarPlaces(youTube: false, twitch: false)
        #expect(places.bar == [.library, .explore, .continueWatching])
        #expect(places.more == [.recent, .folders, .settings])
        #expect(!places.contains(.youTube))
        #expect(!places.contains(.twitch))
    }

    @Test func sitesTakeThePlaceOfWatching() {
        let both = BarPlaces(youTube: true, twitch: true)
        #expect(both.bar == [.library, .explore, .youTube, .twitch])
        #expect(both.more == [.continueWatching, .recent, .folders, .settings])

        let one = BarPlaces(youTube: false, twitch: true)
        #expect(one.bar == [.library, .explore, .twitch])
        #expect(one.more == both.more)
        #expect(!one.contains(.youTube))
    }
}
