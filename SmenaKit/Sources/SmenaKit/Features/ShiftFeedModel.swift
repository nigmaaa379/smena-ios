import Foundation
import Observation

/// Лента открытых смен в городе с фильтром по категории и подгрузкой страниц.
@Observable @MainActor
public final class ShiftFeedModel {
    public static let pageSize = 20

    public private(set) var shifts: [Shift] = []
    public private(set) var hasMore = false
    public private(set) var isLoading = false
    public private(set) var isLoadingMore = false
    public private(set) var hasLoaded = false
    public private(set) var errorMessage: String?
    public private(set) var city: String
    public private(set) var category: String?

    private let api: any SmenaAPI
    private var generation = 0

    public init(api: any SmenaAPI, city: String, category: String? = nil) {
        self.api = api
        self.city = city
        self.category = category
    }

    public func refresh() async {
        generation += 1
        let current = generation
        isLoading = true
        errorMessage = nil
        let page = await attempt({
            try await api.shifts(city: city, category: category, limit: Self.pageSize, offset: 0)
        }, onError: { error in
            if current == generation { errorMessage = error.userMessage }
        })
        guard current == generation else { return }
        isLoading = false
        hasLoaded = true
        if let page {
            shifts = page.items
            hasMore = page.hasMore
        }
    }

    /// Подгружает следующую страницу, когда пользователь долистал до последних карточек.
    public func loadMoreIfNeeded(after shift: Shift) async {
        guard hasMore, !isLoading, !isLoadingMore,
              let index = shifts.firstIndex(where: { $0.id == shift.id }), index >= shifts.count - 3 else { return }
        let current = generation
        isLoadingMore = true
        defer { isLoadingMore = false }
        let page = await attempt({
            try await api.shifts(city: city, category: category, limit: Self.pageSize, offset: shifts.count)
        }, onError: { error in errorMessage = error.userMessage })
        guard current == generation, let page else { return }
        let known = Set(shifts.map(\.id))
        shifts.append(contentsOf: page.items.filter { !known.contains($0.id) })
        hasMore = page.hasMore
    }

    public func select(category: String?) async {
        guard category != self.category else { return }
        self.category = category
        await refresh()
    }

    public func select(city: String) async {
        guard city != self.city else { return }
        self.city = city
        await refresh()
    }

    /// Убрать смену, на которую пользователь записался или которая стала недоступна.
    public func replace(_ shift: Shift) {
        guard let index = shifts.firstIndex(where: { $0.id == shift.id }) else { return }
        shifts[index] = shift
    }
}
