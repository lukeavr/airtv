import Perception
import SwiftUI

// iOS 17 watches what a view reads, also in the parts it draws later. For iPadOS 16, `prepare.py` puts these in the place of Apple's own.

@MainActor
func TrackedForEach<Data: RandomAccessCollection, Content: View>(
    _ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content
) -> ForEach<Data, Data.Element.ID, WithPerceptionTracking<Content>> where Data.Element: Identifiable {
    ForEach(data) { one in WithPerceptionTracking { content(one) } }
}

@MainActor
func TrackedForEach<Data: RandomAccessCollection, ID: Hashable, Content: View>(
    _ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> Content
) -> ForEach<Data, ID, WithPerceptionTracking<Content>> {
    ForEach(data, id: id) { one in WithPerceptionTracking { content(one) } }
}

@MainActor
func TrackedGeometryReader<Content: View>(
    @ViewBuilder content: @escaping (GeometryProxy) -> Content
) -> GeometryReader<WithPerceptionTracking<Content>> {
    GeometryReader { space in WithPerceptionTracking { content(space) } }
}

@MainActor
func TrackedScrollViewReader<Content: View>(
    @ViewBuilder content: @escaping (ScrollViewProxy) -> Content
) -> ScrollViewReader<WithPerceptionTracking<Content>> {
    ScrollViewReader { scroll in WithPerceptionTracking { content(scroll) } }
}

@MainActor
func TrackedTimelineView<Schedule: TimelineSchedule, Content: View>(
    _ schedule: Schedule, @ViewBuilder content: @escaping (TimelineViewDefaultContext) -> Content
) -> TimelineView<Schedule, WithPerceptionTracking<Content>> {
    TimelineView(schedule) { time in WithPerceptionTracking { content(time) } }
}

extension View {
    func trackedSheet(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> some View) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) { WithPerceptionTracking { content() } }
    }

    func trackedSheet<Item: Identifiable>(
        item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> some View
    ) -> some View {
        sheet(item: item, onDismiss: onDismiss) { one in WithPerceptionTracking { content(one) } }
    }

    func trackedFullScreenCover<Item: Identifiable>(
        item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> some View
    ) -> some View {
        fullScreenCover(item: item, onDismiss: onDismiss) { one in WithPerceptionTracking { content(one) } }
    }

    func trackedPopover(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View) -> some View {
        popover(isPresented: isPresented) { WithPerceptionTracking { content() }.modifier(DarkPopover()) }
    }

    func trackedNavigationDestination<Value: Hashable>(for type: Value.Type, @ViewBuilder destination: @escaping (Value) -> some View) -> some View {
        navigationDestination(for: type) { value in WithPerceptionTracking { destination(value) } }
    }
}

/// The popovers of the player have white text, because the player is dark in light mode too. iPadOS 16 still draws the popover itself in the mode of
/// the device, which gave white text on white. So a dark popover brings its own background, up to the end of its arrow.
private struct DarkPopover: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color.primary)
            .background { Color(white: 0.15).ignoresSafeArea() }
            // Set here as well, so that the text and the background can never be of two modes.
            .environment(\.colorScheme, .dark)
    }
}

// MARK: Changes

extension View {
    func onChange<Value: Equatable>(of value: Value, initial: Bool = false, _ action: @escaping (_ old: Value, _ new: Value) -> Void) -> some View {
        modifier(ChangeReader(value: value, initial: initial, action: action))
    }

    func onChange<Value: Equatable>(of value: Value, initial: Bool = false, _ action: @escaping () -> Void) -> some View {
        modifier(ChangeReader(value: value, initial: initial) { _, _ in action() })
    }
}

/// iOS 17 gives the old value too, and runs the newest version of what has to be done. iPadOS 16 runs the one from before the change.
private struct ChangeReader<Value: Equatable>: ViewModifier {
    var value: Value
    var initial: Bool
    var action: (Value, Value) -> Void
    @State private var kept = Kept()

    private final class Kept {
        var old: Value?
        var action: ((Value, Value) -> Void)?
        var hasRunFirst = false
    }

    func body(content: Content) -> some View {
        kept.action = action
        if kept.old == nil { kept.old = value }
        return content
            .onAppear {
                guard initial, !kept.hasRunFirst else { return }
                kept.hasRunFirst = true
                kept.action?(value, value)
            }
            .onChange(of: value, perform: { new in
                let old = kept.old ?? new
                kept.old = new
                kept.action?(old, new)
            })
    }
}

extension Scene {
    /// The old value is not known here, so the new one is given twice.
    func onChange<Value: Equatable>(of value: Value, _ action: @escaping (_ old: Value, _ new: Value) -> Void) -> some Scene {
        onChange(of: value, perform: { action($0, $0) })
    }
}
