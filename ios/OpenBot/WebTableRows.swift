import SwiftUI
import UniformTypeIdentifiers

private struct TableCSV: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let data: Data

    init(_ csv: String) { data = Data(csv.utf8) }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct WebTableLinks: View {
    let tables: [WebTable]
    let use: (String) -> Void

    var body: some View {
        Section {
            ForEach(tables.indices, id: \.self) { index in
                let table = tables[index]
                let title = table.title.isEmpty ? "Table \(index + 1)" : table.title
                NavigationLink {
                    WebTableRows(table: table, title: title, use: use)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: title).font(.body.weight(.medium)).lineLimit(2)
                            Text("\(table.rows.count) rows · \(table.columns.count) columns")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "tablecells")
                    }
                }
                .accessibilityIdentifier("web.table.\(index)")
            }
        } header: {
            Text("Tables on this page")
        } footer: {
            Text("Choose rows for your excerpt or save them as a CSV file.")
        }
    }
}

private struct WebTableRows: View {
    let table: WebTable
    let title: String
    let use: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selection = Set<Int>()
    @State private var filter = ""
    @State private var export: TableCSV?
    @State private var problem: String?
    @State private var showReport = false
    @State private var report: String?

    var body: some View {
        let visible = table.matching(filter)
        let hidden = selection.subtracting(visible).count
        let excerpt = table.text(for: selection, limit: WebSource.excerptLimit + 1)
        let tooLong = excerpt.count > WebSource.excerptLimit
        let canExport = !selection.isEmpty && hidden == 0
        let canUse = canExport && !tooLong && !excerpt.isEmpty
        List {
            Section {
                HStack {
                    Button(filter.trimmed.isEmpty ? "Select all" : "Select matches") {
                        selection.formUnion(visible)
                    }
                    .disabled(visible.allSatisfy(selection.contains))
                    .accessibilityIdentifier("web.table.all")
                    Spacer()
                    Button("Clear") { selection.removeAll() }.disabled(selection.isEmpty)
                }
                .buttonStyle(.borderless)
                Button {
                    guard canExport else { return }
                    export = TableCSV(table.csv(for: selection))
                } label: {
                    Label("Save selected rows as CSV", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderless).disabled(!canExport).accessibilityIdentifier("web.table.csv")
                Button {
                    guard !visible.isEmpty, hidden == 0 else { return }
                    showReport = true
                } label: {
                    Label(
                        selection.isEmpty ? "Analyze visible rows" : "Analyze selected rows",
                        systemImage: "chart.bar")
                }
                .buttonStyle(.borderless)
                .disabled(visible.isEmpty || hidden > 0)
                .accessibilityIdentifier("web.table.analyze")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(selection.count) selected · \(visible.count) shown")
                        .accessibilityIdentifier("web.table.count")
                    if hidden > 0 {
                        Text(
                            "\(hidden) selected outside this filter. Clear the filter to see all selected rows."
                        )
                    }
                    if table.shortened {
                        Text("This table was shortened. Check the original page for the complete data.")
                    }
                    if tooLong {
                        Text("Select fewer rows to fit the excerpt or save all selected rows as CSV.")
                            .foregroundStyle(.orange)
                    } else if !selection.isEmpty {
                        Text("Use rows replaces the current excerpt. You can edit it before attaching.")
                    }
                }
            }
            Section {
                if visible.isEmpty {
                    ContentUnavailableView.search(text: filter)
                }
                ForEach(visible, id: \.self) { index in
                    row(at: index)
                }
            }
        }
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always), prompt: "Filter rows")
        .autocorrectionDisabled().scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Use rows") {
                    guard canUse else { return }
                    use(excerpt)
                    dismiss()
                }
                .disabled(!canUse)
                .accessibilityIdentifier("web.table.use")
            }
        }
        .sheet(
            isPresented: $showReport,
            onDismiss: {
                if let report {
                    use(report)
                    dismiss()
                }
            }
        ) {
            WebTableInspector(table: table, rows: selection.isEmpty ? Set(visible) : selection) { report = $0 }
        }
        .fileExporter(
            isPresented: .hasValue($export), document: export, contentType: .commaSeparatedText,
            defaultFilename: "Website table"
        ) { result in
            if case .failure = result { problem = "Couldn’t save this CSV. Choose another location." }
        }
        .problem($problem)
    }

    private func row(at index: Int) -> some View {
        let checked = selection.contains(index)
        return Button {
            if checked { selection.remove(index) } else { selection.insert(index) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(checked ? Color.accentColor : .secondary)
                    .font(.title3).accessibilityHidden(true)
                VStack(spacing: 7) {
                    ForEach(table.columns.indices, id: \.self) { i in
                        let value = table.rows[index][i]
                        if !value.isEmpty {
                            LabeledContent {
                                Text(verbatim: value).foregroundStyle(.primary)
                                    .multilineTextAlignment(.trailing)
                            } label: {
                                Text(verbatim: table.columns[i]).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(table.line(index))
        .accessibilityAddTraits(checked ? .isSelected : [])
        .accessibilityIdentifier("web.table.row.\(index)")
    }
}
