import SwiftUI
import UIKit

// A second app gives the real Share extension an independent host. This
// source is compiled for a disposable Simulator only. No network access.
#if targetEnvironment(simulator)
    @main struct OpenBotShareHost: App {
        var body: some Scene {
            WindowGroup {
                ShareFixture()
            }
        }
    }

    struct ShareFixture: View {
        enum Selection: String, Identifiable {
            case text = "Share trail note"
            case link = "Share example link"
            case photo = "Share blue swatch"
            var id: Self { self }

            var representation: Any {
                switch self {
                case .text:
                    return "The north trail is open until noon."
                case .link:
                    return URL(string: "https://example.org")!
                case .photo:
                    return UIGraphicsImageRenderer(size: CGSize(width: 60, height: 60)).image { context in
                        UIColor.systemBlue.setFill()
                        context.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
                    }
                }
            }
        }

        @State private var selection: Selection?
        @State private var finished = ""

        var body: some View {
            VStack(spacing: 24) {
                Text("Share test").font(.title)
                ForEach([Selection.text, .link, .photo]) { scenario in
                    Button(scenario.rawValue) {
                        finished = ""
                        selection = scenario
                    }.buttonStyle(.borderedProminent)
                }
                Text(finished)
            }
            .sheet(item: $selection) { scenario in
                ShareController(content: scenario.representation) { success in
                    finished = success ? "Shared" : "Canceled"
                    selection = nil
                }
            }
        }
    }

    struct ShareController: UIViewControllerRepresentable {
        let content: Any
        let completed: @MainActor (Bool) -> Void

        func makeUIViewController(context: Context) -> UIActivityViewController {
            let controller = UIActivityViewController(activityItems: [content], applicationActivities: nil)
            let handler = completed
            controller.completionWithItemsHandler = { _, done, _, _ in
                Task { @MainActor in handler(done) }
            }
            return controller
        }

        func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
    }
#endif
