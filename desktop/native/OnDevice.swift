// A single request per process keeps cancellation and conversation state isolated.
import Foundation
import FoundationModels

struct Request: Decodable {
    let instructions: String
    let prompt: String
}

struct Event: Encodable {
    var text: String?
    var problem: String?
    var available: Bool?
}

func emit(_ event: Event) throws {
    var data = try JSONEncoder().encode(event)
    data.append(10)
    FileHandle.standardOutput.write(data)
}

// Under memory pressure a ready on-device model can briefly lose its
// resources. Keep service diagnostics and user prompts out of error messages.
func hasModelServiceError(_ error: NSError, depth: Int = 0) -> Bool {
    guard depth < 8 else { return false }
    if error.domain == "ModelManagerServices.ModelManagerError" { return true }
    if let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError,
       hasModelServiceError(cause, depth: depth + 1) { return true }
    let causes = error.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError] ?? []
    return causes.contains { hasModelServiceError($0, depth: depth + 1) }
}

@main
struct OnDevice {
    static func main() async throws {
        let available = SystemLanguageModel.default.availability == .available
        if CommandLine.arguments.dropFirst().first == "--check" {
            try emit(Event(available: available))
            return
        }
        guard available else {
            try emit(Event(problem: "Enable Apple Intelligence in System Settings and wait for the model to download, or select another model."))
            return
        }
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let request = try JSONDecoder().decode(Request.self, from: data)
        for attempt in 0...1 {
            let session = LanguageModelSession(instructions: request.instructions)
            var producedText = false
            do {
                // Snapshots can revise their suffix as the response streams.
                for try await snapshot in session.streamResponse(to: request.prompt) {
                    if !snapshot.content.isEmpty { producedText = true }
                    try emit(Event(text: snapshot.content))
                }
            } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
                try emit(Event(problem: "This conversation is too long for Apple Intelligence. Shorten the message or switch models."))
            } catch LanguageModelSession.GenerationError.guardrailViolation,
                    LanguageModelSession.GenerationError.refusal {
                try emit(Event(problem: "Apple Intelligence declined this request."))
            } catch LanguageModelSession.GenerationError.unsupportedLanguageOrLocale {
                try emit(Event(problem: "This language is unavailable for Apple Intelligence. Select another model."))
            } catch LanguageModelSession.GenerationError.rateLimited,
                    LanguageModelSession.GenerationError.concurrentRequests {
                try emit(Event(problem: "Apple Intelligence is busy. Wait for the current request to finish and try again."))
            } catch LanguageModelSession.GenerationError.assetsUnavailable {
                try emit(Event(problem: "The Mac’s on-device model is unavailable. Check Apple Intelligence in System Settings."))
            } catch {
                if hasModelServiceError(error as NSError) {
                    if attempt == 0 && !producedText {
                        try await Task.sleep(for: .seconds(2))
                        continue
                    }
                    try emit(Event(problem: "The Mac couldn’t load the local model. Close memory-intensive apps and try again."))
                } else {
                    try emit(Event(problem: "Apple Intelligence could not finish this request. Try again or select another model."))
                }
            }
            return
        }
    }
}
