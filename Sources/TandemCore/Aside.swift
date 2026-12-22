import Foundation

/// Things people say to Tandem about Tandem itself. The model cannot do these, and used to go looking for them on the screen.
public enum Aside: Equatable, Sendable {
    /// Change the model, to this one if it was named.
    case model(String?)
    /// Get out of the way.
    case hide
    /// Stop showing how and do it. Only means anything while teaching.
    case takeOver
    /// Open the chat window.
    case chat

    public static func parse(_ text: String, asked: Bool = false) -> Aside? {
        let t = words(Instant.plain(text))
        if ["close yourself", "hide yourself", "go away", "hide tandem", "close tandem", "close the bar", "hide the bar", "close the panel",
            "hide the panel", "close your bar", "get out of the way", "quit yourself"].contains(t) { return .hide }
        if ["open chat", "open the chat", "open chat mode", "chat mode", "open the chat window", "open chat window", "open tandem chat",
            "open your chat"].contains(t) { return .chat }
        if ["do it for me", "just do it", "just do it for me", "you do it", "do it yourself", "do it for me instead", "stop teaching me", "stop showing me",
            "do it"].contains(t) { return .takeOver }
        if ["switch model", "change model", "switch models", "change models", "switch the model", "change the model", "switch your model",
            "change your model", "use a different model"].contains(t) { return .model(nil) }
        for lead in ["switch model to ", "change model to ", "switch the model to ", "change the model to ", "switch your model to ",
                     "change your model to ", "set the model to ", "set your model to "] where t.hasPrefix(lead) {
            return .model(String(t.dropFirst(lead.count)))
        }
        // A bare name counts right after being asked which one. Otherwise it has to be a model for certain.
        for lead in ["switch to ", "change to ", "use ", asked ? "" : nil].compactMap({ $0 }) where t.hasPrefix(lead) {
            let name = String(t.dropFirst(lead.count))
            if ["haiku", "sonnet", "opus"].contains(name) { return .model(name) }
        }
        // “Haiku” comes through as “Hi Chris” or “high coo”. Straight after the question there is little else it could be.
        if asked, t.split(separator: " ").count <= 2 {
            for (name, sounds) in [("haiku", ["hi ", "high", "hai", "hey c", "hey k", "hike", "hyc"]), ("sonnet", ["son", "sun"]), ("opus", ["opu", "opa", "open us", "oppo"])]
                where sounds.contains(where: { (t + " ").hasPrefix($0) }) { return .model(name) }
        }
        return nil
    }

    /// Whether an answer to “may I?” is a yes, a no, or about something else.
    /// `lenient` accepts one that ends in a clear yes after other talk. Never use it for anything that is hard to undo.
    public static func consent(_ text: String, lenient: Bool = false) -> Bool? {
        let parts = text.lowercased().replacingOccurrences(of: "’", with: "'").split { ",.!?;".contains($0) }.map { words(String($0)) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        let yes: Set = ["yes", "yeah", "yep", "yeh", "yup", "sure", "ok", "okay", "approve", "approved", "go ahead", "do it", "confirm", "please", "yes please",
                        "yeah go ahead", "yes go ahead", "ok go ahead", "okay go ahead", "yes do it", "yeah do it", "go for it"]
        let no: Set = ["no", "nope", "don't", "deny", "no thanks", "don't do it", "no don't", "cancel"]
        if parts.allSatisfy(yes.contains), parts != ["please"] { return true }
        if parts.contains(where: no.contains) { return parts.allSatisfy { no.contains($0) || yes.contains($0) } ? false : nil }
        return lenient && yes.contains(parts.last!) && parts.last! != "please" ? true : nil
    }

    private static func words(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .,!?\n")).split(separator: " ").joined(separator: " ")
    }
}
