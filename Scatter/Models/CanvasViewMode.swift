import Foundation

/// Right-pane projection of the open collection. Memory only — never written to `state.json`.
enum CanvasViewMode: Equatable {
    case grid
    case names
}

/// Grid work requested while the name list was showing. CanvasView runs it after the switch.
enum PendingGridAction: Equatable {
    case paste
    case add
}
