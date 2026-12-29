import SwiftUI

/// A comparison is horizontally scrollable. With large text, show one
/// complete citation at a time. The Saved source reader remains offline.
struct SourceCards: View {
    let sources: [WebSource]
    let select: (WebSource) -> Void
    @Environment(Workshop.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if sources.count == 1, let first = sources.first {
            button(first, index: 0, expanded: app.thumbnails.available.contains(first.id))
                .frame(maxWidth: 310, alignment: .leading)
        } else if !sources.isEmpty {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(sources.enumerated()), id: \.element.id) { index, item in
                        button(item, index: index, expanded: true)
                            .containerRelativeFrame(
                                .horizontal, count: typeSize > .xLarge ? 1 : 2,
                                span: 1, spacing: 10)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("web.citations")
        }
    }

    private func button(_ item: WebSource, index: Int, expanded: Bool) -> some View {
        Button {
            select(item)
        } label: {
            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    SourceArtwork(id: item.id)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: item.title).font(.subheadline.weight(.semibold))
                            .lineLimit(2, reservesSpace: sources.count > 1)
                        Text(verbatim: String(item.excerpt.prefix(220)))
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(3, reservesSpace: sources.count > 1)
                        HStack(spacing: 5) {
                            Image(systemName: "globe").font(.caption2).foregroundStyle(.secondary)
                            Text(verbatim: item.url.host ?? "Web").font(.caption2).lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                            Text("[\(index + 1)]").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .padding(.top, 2)
                    }
                    .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .background(Color(uiColor: .secondarySystemBackground))
                .clipShape(.rect(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.quaternary, lineWidth: 0.5) }
                .contentShape(.rect(cornerRadius: 15))
            } else {
                SourceCard(source: item, index: index + 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Source \(index + 1), \(item.title), \(item.url.host ?? "Web")")
        .accessibilityHint("Read the saved excerpt")
        .accessibilityIdentifier("web.saved.\(index)")
    }
}

struct SourceArtwork: View {
    let id: UUID
    @Environment(Workshop.self) private var app
    @State private var photo: UIImage?

    var body: some View {
        if app.thumbnails.available.contains(id) {
            Color.clear.aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay {
                    if let photo {
                        Image(uiImage: photo).resizable().scaledToFill().accessibilityHidden(true)
                    }
                }
                .clipped()
                .task(id: id) {
                    photo = app.thumbnails.image(for: id).flatMap { UIImage(data: $0) }
                }
        }
    }
}
