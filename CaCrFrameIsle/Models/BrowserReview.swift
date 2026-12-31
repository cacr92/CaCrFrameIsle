import Foundation

extension BrowserModel {
    var minRating: Int {
        get { filter.minRating }
        set { filter.minRating = newValue }
    }

    var pickFilter: ReviewPick? {
        get { filter.pick }
        set { filter.pick = newValue }
    }

    var labelFilter: ReviewLabel? {
        get { filter.label }
        set { filter.label = newValue }
    }

    var hasMarkFilter: Bool { filter.hasMarks }

    var currentMark: ReviewMark {
        guard let selected else { return ReviewMark() }
        return review.mark(for: selected.url)
    }

    func setMark(_ mark: ReviewMark) {
        guard let selected else { return }
        review.set(mark, for: selected.url)
        reviewDidChange()
    }

    func undoMark() {
        guard review.undo() else { return }
        reviewDidChange()
    }

    func reviewDidChange() {
        if hasMarkFilter { refilter() }
    }
}
