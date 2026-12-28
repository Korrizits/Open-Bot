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
        let session = LanguageModelSession(instructions: request.instructions)
        do {
            // Snapshots can revise their suffix as the response streams.
            for try await snapshot in session.streamResponse(to: request.prompt) {
                try emit(Event(text: snapshot.content))
            }
        } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
            try emit(Event(problem: "This conversation is too long for Apple Intelligence. Shorten the message or switch models."))
        } catch LanguageModelSession.GenerationError.guardrailViolation {
            try emit(Event(problem: "Apple Intelligence declined this request. Try rephrasing it."))
        } catch {
            try emit(Event(problem: "Apple Intelligence could not finish this request. Try again or select another model."))
        }
    }
}
