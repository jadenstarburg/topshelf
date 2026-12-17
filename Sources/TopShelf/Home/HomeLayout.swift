import Combine
import Foundation

/// Every widget the Home tab can show. To add a new one:
///   1. add a case here (title, symbol, sizes),
///   2. draw it in `WidgetHost.content` (Views/HomeView.swift).
/// It then appears in the "Add widget" menu automatically.
enum WidgetKind: String, Codable, CaseIterable, Identifiable {
    case music, calendar, agents, inbox, duet, reminders, timer, weather, shelf, clipboard, agenda

    var id: String { rawValue }

    var title: String {
        switch self {
        case .music: return "Now Playing"
        case .calendar: return "Calendar"
        case .agents: return "Agents"
        case .inbox: return "Inbox"
        case .reminders: return "Reminders"
        case .duet: return "Claude Duet"
        case .timer: return "Timer"
        case .weather: return "Weather"
        case .shelf: return "Shelf"
        case .clipboard: return "Clipboard"
        case .agenda: return "Calendar & Reminders"
        }
    }

    var symbol: String {
        switch self {
        case .music: return "music.note"
        case .calendar: return "calendar"
        case .agents: return "terminal.fill"
        case .inbox: return "tray.fill"
        case .reminders: return "checklist"
        case .duet: return "bubble.left.and.bubble.right.fill"
        case .timer: return "timer"
        case .weather: return "cloud.sun.fill"
        case .shelf: return "tray.full.fill"
        case .clipboard: return "doc.on.clipboard"
        case .agenda: return "calendar.badge.clock"
        }
    }

    /// Sizes this widget supports; the first is what you get when adding it.
    /// Every widget comes in every size; this is the one it starts at.
    var defaultSize: WidgetSize {
        switch self {
        case .music: return .medium
        case .calendar: return .large
        case .agenda: return .wide
        default: return .medium
        }
    }

    /// The default first, then smallest to largest.
    var sizes: [WidgetSize] {
        [defaultSize] + WidgetSize.allCases.filter { $0 != defaultSize }
    }
}

/// short = half height (two stack in one column), small = full height but
/// narrow, medium = full height, large = full height and wider, wide = most of
/// the island (room for a month grid beside a list, or artwork beside controls).
/// `short` keeps the raw value "small" it had before Small meant narrow, so
/// saved layouts keep their sizes.
enum WidgetSize: String, Codable, CaseIterable {
    case short = "small"
    case narrow
    case medium, large, wide

    var label: String {
        switch self {
        case .short: return "Short"
        case .narrow: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        case .wide: return "Wide"
        }
    }

    var detail: String {
        switch self {
        case .short: return "Half height; two stack"
        case .narrow: return "Full height, narrow"
        case .medium: return "Full height"
        case .large: return "Full height, wider"
        case .wide: return "Most of the island"
        }
    }

    /// Relative column width.
    var units: CGFloat {
        switch self {
        case .narrow: return 1.5
        case .short, .medium: return 2
        case .large: return 3
        case .wide: return 5
        }
    }
}

struct WidgetSlot: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: WidgetKind
    var size: WidgetSize
    /// How wide a half-height widget's column is. Only read when `size` is
    /// `.short`; nil means Medium, which is what every half-height widget was
    /// before other widths could stack, so older saved layouts read the same.
    /// Never `.short` itself.
    var stackWidth: WidgetSize? = nil
    /// Which Reminders lists this widget shows, as EventKit calendar
    /// identifiers. nil means every list. Only read by Reminders widgets, so
    /// each one on a page can show something different.
    var lists: [String]? = nil

    enum CodingKeys: String, CodingKey { case id, kind, size, stackWidth, lists }

    /// Whether this widget is half height (and so can stack with a partner).
    var isStacked: Bool { size == .short }

    /// The width class of the widget's column: its own size, or for a
    /// half-height widget the width it was given.
    var width: WidgetSize { isStacked ? (stackWidth ?? .medium) : size }

    /// How many units of the page's width this widget's column takes. The one
    /// place layout asks, so half-height widgets of any width add up right.
    var units: CGFloat { width.units }

    /// Half height on keeps the widget's width; off gives it back as a full-height size.
    mutating func setStacked(_ stacked: Bool) {
        if stacked, !isStacked {
            stackWidth = size == .medium ? nil : size
            size = .short
        } else if !stacked, isStacked {
            size = stackWidth ?? .medium
            stackWidth = nil
        }
    }

    /// Changes the width and leaves half height as it was. Asking for `.short`
    /// (as older code did) means "make it half height" at its current width.
    mutating func resize(to newSize: WidgetSize) {
        if newSize == .short {
            setStacked(true)
        } else if isStacked {
            stackWidth = newSize == .medium ? nil : newSize
        } else {
            size = newSize
        }
    }
}

struct HomePage: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var slots: [WidgetSlot]

    enum CodingKeys: String, CodingKey { case id, name, slots }
}

// Reading a saved layout is forgiving on purpose. Widgets and sizes get renamed
// or removed between versions, and one entry this build doesn't recognise used
// to make the whole layout unreadable, which put the default pages back and
// then saved them over yours. Now only that one entry is affected.

extension WidgetSlot {
    /// A size this build doesn't know becomes the widget's usual size. A kind it
    /// doesn't know fails here, and the page below leaves that one widget out.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? values.decode(UUID.self, forKey: .id)) ?? UUID()
        kind = try values.decode(WidgetKind.self, forKey: .kind)
        size = (try? values.decode(WidgetSize.self, forKey: .size)) ?? kind.defaultSize
        // Missing (older layouts) or unrecognised reads as Medium width.
        // `.short` isn't a width, so it's treated the same way.
        let width: WidgetSize? = try? values.decodeIfPresent(WidgetSize.self, forKey: .stackWidth)
        stackWidth = width == .short ? nil : width
        // Missing or malformed reads as "all lists"; never loses the slot.
        let chosen: [String]? = try? values.decodeIfPresent([String].self, forKey: .lists)
        lists = (chosen?.isEmpty ?? true) ? nil : chosen
    }
}

extension HomePage {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? values.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? values.decode(String.self, forKey: .name)) ?? "Page"
        slots = try values.decode([ReadIfPossible<WidgetSlot>].self, forKey: .slots).compactMap(\.value)
    }
}

/// Wraps one item of a saved list so a bad item reads as "nothing" instead of
/// failing the whole list.
private struct ReadIfPossible<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// One vertical strip of the page: a single widget, or two small ones stacked.
struct WidgetColumn: Identifiable {
    let id: UUID
    var slots: [WidgetSlot]
    var units: CGFloat
}

/// Which widgets are on which Home page, in what order and size. Saved automatically.
final class HomeLayout: ObservableObject {
    @Published var pages: [HomePage] {
        didSet { save() }
    }
    @Published var pageIndex = 0
    @Published var editing = false

    /// Smoke tests turn this off so their sample pages never replace your layout.
    var persists = true

    /// How much fits on one page (sum of column units).
    static let maxUnits: CGFloat = 9
    private static let key = "homeLayout.v1"

    static var defaultPages: [HomePage] {
        [
            HomePage(name: "Now", slots: [
                WidgetSlot(kind: .music, size: .medium),
                WidgetSlot(kind: .agenda, size: .wide),
                WidgetSlot(kind: .agents, size: .medium),
            ]),
            HomePage(name: "Tools", slots: [
                WidgetSlot(kind: .reminders, size: .medium),
                WidgetSlot(kind: .timer, size: .medium),
                WidgetSlot(kind: .weather, size: .medium),
                WidgetSlot(kind: .shelf, size: .large),
            ]),
        ]
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: HomeLayout.key),
           let saved = try? JSONDecoder().decode([HomePage].self, from: data),
           !saved.isEmpty {
            pages = saved
        } else {
            pages = HomeLayout.defaultPages
        }
        introduce(.reminders)
        introduce(.clipboard)
        introduce(.agenda)
    }

    /// Places a widget that didn't exist when your layout was saved, once.
    /// After that it's yours to move or remove like any other.
    private func introduce(_ kind: WidgetKind) {
        let flag = "homeLayout.introduced.\(kind.rawValue)"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        UserDefaults.standard.set(true, forKey: flag)
        guard !pages.contains(where: { page in page.slots.contains(where: { $0.kind == kind }) }) else { return }
        let slot = WidgetSlot(kind: kind, size: kind.sizes[0])
        for index in pages.indices {
            var trial = pages[index]
            trial.slots.append(slot)
            if units(of: trial) <= HomeLayout.maxUnits {
                pages[index] = trial
                save()
                return
            }
        }
        pages.append(HomePage(name: kind.title, slots: [slot]))
        save()
    }

    private func save() {
        guard persists else { return }
        if let data = try? JSONEncoder().encode(pages) {
            UserDefaults.standard.set(data, forKey: HomeLayout.key)
        }
    }

    var currentPage: HomePage? {
        pages.indices.contains(pageIndex) ? pages[pageIndex] : pages.first
    }

    private var currentIndex: Int? {
        if pages.indices.contains(pageIndex) { return pageIndex }
        return pages.isEmpty ? nil : 0
    }

    // MARK: - Pages

    func select(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        pageIndex = index
    }

    /// Next (+1) or previous (-1) page; stops at the ends.
    func go(by delta: Int) {
        select(min(max(pageIndex + delta, 0), pages.count - 1))
    }

    func addPage() {
        pages.append(HomePage(name: "Page \(pages.count + 1)", slots: []))
        pageIndex = pages.count - 1
    }

    func deleteCurrentPage() {
        guard pages.count > 1, let index = currentIndex else { return }
        pages.remove(at: index)
        pageIndex = min(index, pages.count - 1)
    }

    func renameCurrentPage(_ name: String) {
        guard let index = currentIndex else { return }
        pages[index].name = String(name.prefix(14))
    }

    func resetToDefaults() {
        pages = HomeLayout.defaultPages
        pageIndex = 0
    }

    // MARK: - Widgets

    func units(of page: HomePage) -> CGFloat {
        columns(for: page).reduce(0) { $0 + $1.units }
    }

    func canAdd(_ kind: WidgetKind) -> Bool {
        guard let page = currentPage else { return false }
        if page.slots.contains(where: { $0.kind == kind }) { return false }
        var trial = page
        trial.slots.append(WidgetSlot(kind: kind, size: smallestSize(of: kind)))
        return units(of: trial) <= HomeLayout.maxUnits
    }

    private func smallestSize(of kind: WidgetKind) -> WidgetSize {
        // Two shorts share a column, so that's the least room a widget can take.
        .short
    }

    func add(_ kind: WidgetKind) {
        guard let index = currentIndex, canAdd(kind) else { return }
        // Prefer the widget's default size; shrink if the page is nearly full.
        for size in kind.sizes {
            var trial = pages[index]
            trial.slots.append(WidgetSlot(kind: kind, size: size))
            if units(of: trial) <= HomeLayout.maxUnits {
                pages[index] = trial
                return
            }
        }
    }

    func remove(_ slotID: UUID) {
        guard let index = currentIndex else { return }
        pages[index].slots.removeAll { $0.id == slotID }
    }

    func move(_ slotID: UUID, by delta: Int) {
        guard let index = currentIndex,
              let from = pages[index].slots.firstIndex(where: { $0.id == slotID }) else { return }
        let to = from + delta
        guard pages[index].slots.indices.contains(to) else { return }
        pages[index].slots.swapAt(from, to)
    }

    /// Whether the widget could take `size` without overflowing its page. For a
    /// half-height widget `size` is its new width and it stays half height.
    func fits(_ slotID: UUID, as size: WidgetSize) -> Bool {
        trial(slotID) { $0.resize(to: size) }
    }

    func setSize(_ slotID: UUID, to size: WidgetSize) {
        guard fits(slotID, as: size) else { return }
        change(slotID) { $0.resize(to: size) }
    }

    /// Whether turning half height on or off still fits the page. Halving can
    /// cost room as well as save it: a widget that stops sharing a column, or
    /// starts one of its own, changes how many columns the page needs.
    func fitsStacked(_ slotID: UUID, _ stacked: Bool) -> Bool {
        trial(slotID) { $0.setStacked(stacked) }
    }

    func setStacked(_ slotID: UUID, _ stacked: Bool) {
        guard fitsStacked(slotID, stacked) else { return }
        change(slotID) { $0.setStacked(stacked) }
    }

    /// Chooses which Reminders lists a Reminders widget shows. nil or an empty
    /// list both mean all lists, stored as nil.
    func setLists(_ slotID: UUID, _ lists: [String]?) {
        let value = (lists?.isEmpty ?? true) ? nil : lists
        change(slotID) { $0.lists = value }
    }

    /// Tries a change on a copy of the current page and says whether it fits.
    private func trial(_ slotID: UUID, _ edit: (inout WidgetSlot) -> Void) -> Bool {
        guard let index = currentIndex,
              let position = pages[index].slots.firstIndex(where: { $0.id == slotID }) else { return false }
        var trial = pages[index]
        edit(&trial.slots[position])
        return units(of: trial) <= HomeLayout.maxUnits
    }

    private func change(_ slotID: UUID, _ edit: (inout WidgetSlot) -> Void) {
        guard let index = currentIndex,
              let position = pages[index].slots.firstIndex(where: { $0.id == slotID }) else { return }
        edit(&pages[index].slots[position])
    }

    /// Shows the page that has `kind`, adding the widget somewhere if no page has it yet.
    func reveal(_ kind: WidgetKind) {
        if let index = pages.firstIndex(where: { page in page.slots.contains(where: { $0.kind == kind }) }) {
            pageIndex = index
            return
        }
        for index in pages.indices {
            pageIndex = index
            if canAdd(kind) {
                add(kind)
                return
            }
        }
        pages.append(HomePage(name: kind.title, slots: [WidgetSlot(kind: kind, size: kind.sizes[0])]))
        pageIndex = pages.count - 1
    }

    /// Packs a page into columns: consecutive half-height widgets of the same
    /// width pair up and stack (a half-height Wide over a half-height Medium
    /// would leave a ragged gap, so those each get their own column).
    /// With "Fit the island to each Home page" on, a page of nothing but
    /// half-height widgets that fit in one row lays them side by side instead,
    /// under a half-height island.
    func columns(for page: HomePage) -> [WidgetColumn] {
        var columns: [WidgetColumn] = []
        let sideBySide = Prefs.shared.fitIslandToPage
            && page.slots.allSatisfy(\.isStacked)
            && page.slots.reduce(0) { $0 + $1.units } <= HomeLayout.maxUnits
        for slot in page.slots {
            if slot.isStacked, !sideBySide,
               let last = columns.last,
               last.slots.count == 1,
               last.slots[0].isStacked,
               last.slots[0].units == slot.units {
                columns[columns.count - 1].slots.append(slot)
            } else {
                columns.append(WidgetColumn(id: slot.id, slots: [slot], units: slot.units))
            }
        }
        return columns
    }
}
