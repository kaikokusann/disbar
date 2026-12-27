/// What Disbar does with the Protection Override Live Activity.
enum LiveActivityMode: String, CaseIterable, Sendable {
    /// Hidden for every app that uses Protection Override, including new ones.
    case allApps
    /// Hidden only for the apps switched on in the Selected Apps list (issue #15).
    case selectedApps
    /// Disbar leaves the Live Activity alone.
    case shown

    var hides: Bool { self != .shown }
}
