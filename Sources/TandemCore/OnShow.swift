/// What the model is told about its own drawings, which are not in the screen map.
public enum OnShow {
    private static let meant = " It is on the screen, in front of whatever app is there. When the user says to add, change, move or remove something, or says “it”, “that” or “the list”, they mean this drawing. Do not open or edit an app for it unless they name the app."

    public static func sketch(_ name: String) -> String {
        "ON SHOW: your sketch “\(name)”. Shapes written now without a sketch line are added to it, in the same 0 to 400 coordinates. To redraw it write sketch \(name) again; it stays in the same place, so do not clear first." + meant
    }

    public static func board(_ title: String, steps: [String] = [], notes: [String] = [], drawn: String = "") -> String {
        // A board with only points on it is a list.
        if steps.isEmpty, drawn.isEmpty, !notes.isEmpty { return list(title, notes, place: "right") }
        return "ON SHOW: your board “\(title)”."
            + (steps.isEmpty ? "" : " Its boxes: \(steps.joined(separator: " | ")).")
            + (drawn.isEmpty ? "" : " It was drawn with: \(drawn). To change it write that line again, changed, or another kind of chart with the same figures.")
            + (notes.isEmpty ? "" : " Its notes: \(notes.joined(separator: " | ")).")
            + " Written now without a board line: flow, cycle, tree, cells or any chart or figure replaces what is on it, card replaces its notes, and shapes are added to it in the same coordinates. Do not clear first." + meant
    }

    public static func list(_ title: String, _ points: [String], place: String) -> String {
        "ON SHOW: your list “\(title)”: \(points.joined(separator: " | ")). To change it write one line, card \(place) \(title) | then every point, old and new, with things for the same person or topic kept together in one point. “For everyone” means adding it to each person’s own point, as in Sam: a book, a card | Jo: a hat, a card. Do not clear first and do not add a board, tree or sketch to it." + meant
    }
}
