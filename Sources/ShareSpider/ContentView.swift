import SwiftUI
import AppKit
import Charts
import UniformTypeIdentifiers

private enum AIVisibilityDateMode: String, CaseIterable, Identifiable {
    case single = "Один съём"
    case recent = "Последние съёмы"
    case compare = "Сравнить даты"
    case period = "Период"
    var id: String { rawValue }
}

private struct AIQueryFanOutRow: Identifiable {
    let sourcePrompt: String
    let phrase: String
    let similarity: Double
    let externalBrands: [String]
    var id: String { "\(sourcePrompt)\u{1F}|\(phrase)" }
}

/// Toolbar views can be recomputed many times while macOS restores a window.
/// Resolving a package resource from `body` made that restoration loop spend
/// every pass opening the bundle again, delaying the first interactive frame.
@MainActor
private enum BrandAssets {
    static let overviewLogo: NSImage? = {
        // SwiftPM's resource `Bundle` lookup can re-enter AppKit while its
        // initial `Window` is being created. Resolve the known installed path
        // directly instead, just like the Chrome helpers do.
        guard let resources = Bundle.main.resourceURL else { return nil }
        let url = resources
            .appendingPathComponent("SEOSpiderAgent_ShareSpider.bundle", isDirectory: true)
            .appendingPathComponent("overview-logo-cropped.png")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return NSImage(contentsOf: url)
    }()

    static let webdeloStudioLogo: NSImage? = {
        guard let resources = Bundle.main.resourceURL else { return nil }
        let url = resources
            .appendingPathComponent("SEOSpiderAgent_ShareSpider.bundle", isDirectory: true)
            .appendingPathComponent("webdelo-studio-logo.png")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return NSImage(contentsOf: url)
    }()
}

struct BrandLogo: View {
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        if let image = BrandAssets.overviewLogo {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: width, height: height)
                .accessibilityLabel("SEO Spider Agent")
        } else {
            Text("SEO Spider Agent")
                .font(.headline)
                .accessibilityLabel("SEO Spider Agent")
        }
    }
}

struct WebdeloStudioLogo: View {
    var body: some View {
        if let image = BrandAssets.webdeloStudioLogo {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: 104, height: 34)
                .accessibilityLabel("Webdelo Studio")
        }
    }
}

@MainActor
private enum AIProviderAssets {
    static let images: [String: NSImage] = {
        [
            ("alise", "png"), ("google", "png"), ("qwen", "png"), ("yandex", "png"),
            ("claude", "svg"), ("deepseek", "svg"), ("gemini", "svg"),
            ("google-ai-overview", "svg"), ("grok", "svg"), ("openai", "svg"), ("perplexity", "svg")
        ]
            .reduce(into: [:]) { images, resource in
                // SwiftPM flattens processed resource subfolders in the
                // generated bundle, hence no `ai-provider` subdirectory here.
                guard let url = Bundle.module.url(forResource: resource.0, withExtension: resource.1),
                      let image = NSImage(contentsOf: url) else { return }
                images[resource.0] = image
            }
    }()
}

/// A compact provider mark for system pickers.  The supplied SVGs are bundled
/// into the app; the fallback keeps other systems clear while their icon has
/// not yet been supplied.
struct AIProviderIcon: View {
    let engine: AISearchEngine
    var size: CGFloat = 18

    var body: some View {
        Group {
            if let name = engine.bundledIconName, let image = AIProviderAssets.images[name] {
                Image(nsImage: image)
                    .resizable().scaledToFit()
            } else {
                Image(systemName: engine == .google ? "magnifyingglass" : "sparkle")
                    .resizable().scaledToFit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(engine.shortTitle)
    }
}

struct URLActions: View {
    let url: URL
    var body: some View { HStack(spacing: 6) { Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.absoluteString, forType: .string) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.plain).help("Copy URL"); Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "arrow.up.forward.app") }.buttonStyle(.plain).help("Open in browser") } }
}

/// Shared clipboard and CSV actions for the two URL lists. Clipboard output is
/// deliberately one URL per line so it can be pasted straight into a sheet.
private enum URLListTransfer {
    @MainActor
    static func copy(_ urls: [String]) {
        let text = Array(Set(urls.filter { !$0.isEmpty })).sorted().joined(separator: "\n")
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @MainActor
    static func export(name: String, header: [String], rows: [[String]], site: String? = nil) {
        let panel = NSSavePanel()
        let report = name
            .replacingOccurrences(of: "SEOSpiderAgent-", with: "")
            .replacingOccurrences(of: ".csv", with: "", options: [.caseInsensitive])
        let inferredSite = site ?? rows.first?.first ?? ""
        panel.nameFieldStringValue = ReportFileNaming.csvFileName(report: report, site: inferredSite)
        panel.canCreateDirectories = true
        panel.directoryURL = ReportFileNaming.downloadsDirectory
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        func csv(_ value: String) -> String { "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\"" }
        let text = ([header] + rows).map { $0.map(csv).joined(separator: ",") }.joined(separator: "\n") + "\n"
        try? text.write(to: destination, atomically: true, encoding: .utf8)
    }
}

struct ScenariosView: View {
    @ObservedObject var model: CrawlViewModel
    @ObservedObject var store: ScenarioStore
    @Environment(\.dismiss) private var dismiss
    @State private var section = 0
    @State private var severity: TechnicalTaskPDFReport.Severity = .highMedium
    @State private var batchURLs = ""
    @State private var reportKind: ScenarioReportKind = .both
    @State private var scheduleName = "Weekly SEO monitoring"
    @State private var cadenceDays = 7
    @State private var firstRun = Date().addingTimeInterval(3600)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Label("Scenarios", systemImage: "rectangle.3.group").font(.title2.weight(.semibold)); Spacer(); Button("Done") { dismiss() } }
            Picker("Scenario", selection: $section) { Text("Technical task").tag(0); Text("Batch check").tag(1); Text("Schedule").tag(2) }.pickerStyle(.segmented)
            Divider()
            Group {
                if section == 0 { technicalTask }
                else if section == 1 { batchCheck }
                else { schedule }
            }
            Spacer(minLength: 0)
        }
        .padding(20).frame(width: 670, height: 560)
    }

    private var technicalTask: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Developer / optimizer technical task").font(.headline)
            Text("Creates a PDF from the current crawl. Each task contains the affected URL, the source page and anchor where available, redirect chains, and hreflang details.").foregroundStyle(.secondary)
            Picker("Include", selection: $severity) { ForEach(TechnicalTaskPDFReport.Severity.allCases) { Text($0.rawValue).tag($0) } }.frame(width: 260)
            Button("Export technical tasks PDF") { model.exportTechnicalTasks(severity: severity) }.buttonStyle(.borderedProminent).disabled(model.records.isEmpty)
            if model.records.isEmpty { Text("Run a crawl first to export a technical task.").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private var batchCheck: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("One-time batch check").font(.headline)
            Text("One domain per line. Sites are crawled sequentially and each one receives its own folder and PDF report.").foregroundStyle(.secondary)
            TextEditor(text: $batchURLs).font(.body.monospaced()).overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary)).frame(height: 145)
            HStack { Picker("Reports", selection: $reportKind) { ForEach(ScenarioReportKind.allCases) { Text($0.rawValue).tag($0) } }.frame(width: 210); Picker("Task priority", selection: $severity) { ForEach(TechnicalTaskPDFReport.Severity.allCases) { Text($0.rawValue).tag($0) } }.frame(width: 190) }
            Text("Reports save automatically to: \(ReportFileNaming.downloadsDirectory.path)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Button(model.batchRunning ? "Running…" : "Run batch check") { model.runBatch(urlStrings: parsedURLs, kind: reportKind, severity: severity, outputDirectory: ReportFileNaming.downloadsDirectory) }.buttonStyle(.borderedProminent).disabled(model.batchRunning || parsedURLs.isEmpty)
            if let progress = model.batchProgress {
                Text(progress.label).font(.caption).foregroundStyle(progress.error.isEmpty ? Color.secondary : Color.red)
                if !progress.summaryReportPath.isEmpty {
                    Text("Critical issues summary: \(progress.summaryReportPath)").font(.caption).foregroundStyle(.green).lineLimit(1)
                }
            }
        }
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Scheduled monitoring").font(.headline)
            Text("Schedules are stored locally. A due check runs when ShareSpider is open; the app does not install a background service.").foregroundStyle(.secondary)
            TextField("Project name", text: $scheduleName)
            TextEditor(text: $batchURLs).font(.body.monospaced()).overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary)).frame(height: 100)
            HStack { Stepper("Every \(cadenceDays) day(s)", value: $cadenceDays, in: 1...365); DatePicker("First run", selection: $firstRun) }
            HStack { Picker("Reports", selection: $reportKind) { ForEach(ScenarioReportKind.allCases) { Text($0.rawValue).tag($0) } }.frame(width: 210); Picker("Task priority", selection: $severity) { ForEach(TechnicalTaskPDFReport.Severity.allCases) { Text($0.rawValue).tag($0) } }.frame(width: 190) }
            Text("Reports save automatically to: \(ReportFileNaming.downloadsDirectory.path)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Button("Add schedule") { store.add(name: scheduleName.isEmpty ? "SEO monitoring" : scheduleName, urls: parsedURLs, cadenceDays: cadenceDays, reportKind: reportKind, severity: severity, outputDirectory: ReportFileNaming.downloadsDirectory.path, firstRun: firstRun) }.disabled(parsedURLs.isEmpty)
            Divider()
            ScrollView { VStack(alignment: .leading, spacing: 6) { ForEach(store.schedules) { item in HStack { VStack(alignment: .leading) { Text(item.name).fontWeight(.semibold); Text("\(item.urls.count) site(s) · next run \(item.nextRun.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary) }; Spacer(); Button("Run now") { model.runBatch(urlStrings: item.urls, kind: item.reportKind, severity: item.severity, outputDirectory: URL(fileURLWithPath: item.outputDirectory)); store.markStarted(item.id) }; Button(role: .destructive) { store.remove(item) } label: { Image(systemName: "trash") }.buttonStyle(.borderless) } } }.frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 105)
        }
    }

    private var parsedURLs: [String] { batchURLs.components(separatedBy: CharacterSet(charactersIn: "\n,; ")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
}

/// A deliberately lightweight replacement for a video backdrop in the three
/// module sidebars.  It uses two large, slow Core Animation-friendly gradient
/// blobs beneath Material; no video decoding, timers or Canvas redraw loop.
enum ModuleSidebarStyle {
    static let width: CGFloat = 300
}

struct ModuleSidebarBackdrop: View {
    @State private var shifted = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.78, green: 0.88, blue: 0.92), Color(red: 0.91, green: 0.84, blue: 0.88), Color(red: 0.89, green: 0.91, blue: 0.80)],
                startPoint: shifted ? .topTrailing : .bottomLeading,
                endPoint: shifted ? .bottomLeading : .topTrailing
            )
            Circle()
                .fill(Color.cyan.opacity(0.32))
                .frame(width: 310, height: 310)
                .offset(x: shifted ? 110 : -120, y: shifted ? -150 : 180)
                .blur(radius: 42)
            Circle()
                .fill(Color.purple.opacity(0.20))
                .frame(width: 300, height: 300)
                .offset(x: shifted ? -120 : 130, y: shifted ? 220 : -120)
                .blur(radius: 48)
            Rectangle().fill(.ultraThinMaterial)
            Rectangle().fill(Color.white.opacity(0.10))
        }
        .compositingGroup()
        .onAppear {
            withAnimation(.easeInOut(duration: 18).repeatForever(autoreverses: true)) {
                shifted = true
            }
        }
        .accessibilityHidden(true)
    }
}

/// The AI report header deliberately reuses the *exact* soft colour field of
/// the project sidebar. Keeping this as a separate semantic view makes the
/// table intent clear, while preventing the two areas from drifting apart.
struct AITableHeaderBackdrop: View {
    var body: some View {
        ModuleSidebarBackdrop()
    }
}

extension View {
    func moduleSidebarGlass(cornerRadius: CGFloat = 10) -> some View {
        background(ModuleSidebarBackdrop())
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).stroke(Color.white.opacity(0.28)))
    }
}

struct ProjectJournalView: View {
    @ObservedObject var model: CrawlViewModel
    @ObservedObject var journal: ProjectJournalStore
    @ObservedObject var aiProjects: AISearchProjectStore
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: UUID?
    @State private var name = ""
    @State private var url = "https://"
    @State private var kind: ProjectKind = .ongoing
    @State private var importText = ""
    @State private var importStatus = ""
    @State private var regularEnabled = false
    @State private var regularTime = Date()
    @State private var scheduleStatus = ""
    @State private var auditToken = ""
    @State private var auditTokenStatus = ""
    @State private var projectProxyCountry = "DIRECT"
    @State private var selectedJournalSection: String?
    @State private var projectAIPromptFolderID: UUID?
    @State private var projectAIPromptBatch = ""
    @State private var projectAIPromptImporting = false
    @State private var projectAINewFolderName = ""
    @State private var projectAISelectedQueryIDs: Set<UUID> = []
    @State private var projectAIMoveTargetFolderID: UUID?
    @State private var projectAIAliases = ""
    @State private var projectAIEngines: Set<AISearchEngine> = [.alice, .googleAI]
    @State private var projectAILanguage = "ru"
    @State private var projectAICountry = "RU"
    @State private var projectAIUULE = ""
    @State private var projectAIDevice: AISearchDevice = .desktop
    @State private var projectAIProxyCountry = "DIRECT"
    @State private var projectAIExtraParameters = ""
    @State private var projectWorkspaceTab = 0
    @State private var projectAIVisibilityMode = "all"
    @State private var projectAIVisibilityRunID: UUID?
    @State private var projectAIVisibilityDateMode: AIVisibilityDateMode = .single
    @State private var projectAIRecentRunCount = 2
    @State private var projectAIComparisonFirstDate = Date()
    @State private var projectAIComparisonLastDate = Date()
    @State private var projectAIShowLatestSnapshots = true
    @State private var projectAIShowHiddenMetrics = false
    @State private var projectAIShowPromptComments = false
    @State private var projectAIShowOnlyFound = false
    @State private var projectAIRunning = false
    @State private var projectAIStatus = ""
    @State private var selectedAIResult: AISearchResult?
    @State private var projectAIEventLog: [String] = []
    @State private var projectAIPartialResults: [AISearchResult] = []
    @State private var projectAIRunID: UUID?
    @State private var projectAIRunDate = Date()
    private var selected: SEOProject? { journal.projects.first { $0.id == selectedID } ?? journal.projects.first }

    @ViewBuilder var body: some View {
        if embedded {
            journalContent
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .onAppear { syncSchedule() }
                .onChange(of: selectedID) { _, _ in syncSchedule() }
                .sheet(item: $selectedAIResult) { aiResult in aiAnswerSheet(aiResult) }
                .fileImporter(isPresented: $projectAIPromptImporting, allowedContentTypes: [.plainText, .commaSeparatedText]) { importProjectAIPromptFile($0) }
        } else {
            journalContent
                .padding(20)
                .frame(width: 930, height: 720)
                .overlay(alignment: .topTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .buttonStyle(.bordered)
                        .padding(16)
                        .accessibilityLabel("Close projects")
                }
                .onAppear { syncSchedule() }
                .onChange(of: selectedID) { _, _ in syncSchedule() }
                .sheet(item: $selectedAIResult) { aiResult in aiAnswerSheet(aiResult) }
                .fileImporter(isPresented: $projectAIPromptImporting, allowedContentTypes: [.plainText, .commaSeparatedText]) { importProjectAIPromptFile($0) }
        }
    }

    private var journalContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Projects and error journal", systemImage: "folder.badge.gearshape").font(.title2.weight(.semibold))
                Spacer()
                if embedded { Text("Select a project to review its history and findings.").font(.caption).foregroundStyle(.secondary) }
            }
            GeometryReader { proxy in
            let sidebarWidth = ModuleSidebarStyle.width
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Projects").font(.headline)
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(journal.projects) { project in
                                Button { select(project) } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(project.name).fontWeight(.semibold).lineLimit(1)
                                        Text(project.kind.rawValue).font(.caption).foregroundStyle(.secondary)
                                        Text(project.regularCheckTime.map { "Regular: \($0.formatted(date: .omitted, time: .shortened))" } ?? "Manual check").font(.caption).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, alignment: .leading).padding(7).background(selectedID == project.id ? Color.accentColor.opacity(0.16) : Color.clear).clipShape(RoundedRectangle(cornerRadius: 6))
                                }.buttonStyle(.plain)
                            }
                        }.padding(.trailing, 5)
                    }.frame(width: 245).frame(maxHeight: .infinity).overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                    Divider()
                    // Keep the controls compact while the sidebar itself stays
                    // the shared width used by Projects, AI Search and SEO TXT.
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Project name", text: $name)
                        TextField("Start URL", text: $url)
                        Picker("Type", selection: $kind) { ForEach(ProjectKind.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.menu)
                        Button("Add project") { let projectName = name.trimmingCharacters(in: .whitespacesAndNewlines); guard !projectName.isEmpty, URL(string: url) != nil else { return }; journal.add(name: projectName, startURL: url, kind: kind); selectedID = journal.projects.last?.id; name = ""; url = "https://" }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || url == "https://")
                        Divider()
                        Text("Bulk import").font(.headline)
                        Text("One project per line: Name https://example.com").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $importText).font(.caption.monospaced()).overlay(RoundedRectangle(cornerRadius: 5).stroke(.quaternary)).frame(height: 100)
                        Button("Import projects") {
                            let summary = journal.importProjects(from: importText, kind: kind)
                            importStatus = "Added: \(summary.added) · already present: \(summary.duplicates)" + (summary.invalidLines.isEmpty ? "" : " · skipped: \(summary.invalidLines.count)")
                            if selectedID == nil { selectedID = journal.projects.last?.id }
                        }
                        .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if !importStatus.isEmpty { Text(importStatus).font(.caption).foregroundStyle(.secondary) }
                    }
                    .padding(.horizontal, 10)
                    .frame(width: 245, alignment: .leading)
                }
                // Keep the project creation/import pane compact instead of
                // allowing its multiline importer to consume the workspace.
                .frame(width: sidebarWidth, alignment: .leading)
                .moduleSidebarGlass()
                Divider()
                ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    if let project = selected {
                        Picker("Раздел проекта", selection: $projectWorkspaceTab) {
                            Text("Технический аудит").tag(0)
                            Text("AI Settings").tag(1)
                            Text("AI Visibility").tag(2)
                        }.pickerStyle(.segmented)
                        if projectWorkspaceTab == 0 {
                        HStack { VStack(alignment: .leading) { Text(project.name).font(.title3.weight(.semibold)); Text(project.startURL).foregroundStyle(.secondary) }; Spacer(); Button("Run project") { run(project) }.buttonStyle(.borderedProminent); Button(role: .destructive) { journal.remove(project); selectedID = journal.projects.first?.id } label: { Image(systemName: "trash") }.buttonStyle(.borderless) }
                        Text("Latest check: \(project.latestRun?.date.formatted(date: .abbreviated, time: .shortened) ?? "not run yet") · \(project.latestRun?.urlCount ?? 0) URLs").font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Text("Proxy Country").font(.subheadline.weight(.semibold))
                            Picker("Proxy Country", selection: $projectProxyCountry) {
                                ForEach(DecodoProxyCountry.all) { country in Text(country.name).tag(country.code) }
                            }
                            .labelsHidden().frame(width: 220)
                            .onChange(of: projectProxyCountry) { _, value in journal.updateProxyCountry(projectID: project.id, countryCode: value) }
                            Text(projectProxyCountry == "DIRECT" ? "Direct connection" : "Decodo residential proxy").font(.caption).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text("X-BD-Audit token").font(.subheadline.weight(.semibold))
                            HStack(spacing: 8) {
                                SecureField("Enter token", text: $auditToken)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: auditToken) { _, _ in auditTokenStatus = "" }
                                    .onSubmit { saveAuditToken(for: project) }
                                Button("Save") { saveAuditToken(for: project) }
                            }
                            Text("Sent as the X-BD-Audit header only when this project is crawled.")
                                .font(.caption).foregroundStyle(.secondary)
                            if !auditTokenStatus.isEmpty {
                                Text(auditTokenStatus).font(.caption)
                                    .foregroundStyle(auditTokenStatus == "Saved" ? .green : .red)
                            }
                        }
                        Divider()
                        Text("Regularity").font(.headline)
                        Toggle("Run automatically every day", isOn: Binding(get: { regularEnabled }, set: { enabled in updateSchedule(project: project, enabled: enabled, time: regularTime) }))
                        if regularEnabled {
                            HStack {
                                DatePicker("Time", selection: $regularTime, displayedComponents: .hourAndMinute).labelsHidden()
                                    .onChange(of: regularTime) { _, newTime in updateSchedule(project: project, enabled: true, time: newTime) }
                                Text("The slot is reserved for 10 minutes.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if !scheduleStatus.isEmpty { Text(scheduleStatus).font(.caption).foregroundStyle(.red) }
                        Divider()
                        Text("Error journal").font(.headline)
                        if !project.runs.isEmpty {
                            errorHistoryTable(project)
                        } else { Text("No errors have been recorded yet. Run the project to create its first journal entry.").foregroundStyle(.secondary) }
                        } else if projectWorkspaceTab == 1 {
                            Text(project.name).font(.title3.weight(.semibold))
                            projectAIPrompts(project)
                        } else {
                            Text(project.name).font(.title3.weight(.semibold))
                            projectAIVisibility(project)
                        }
                    } else { ContentUnavailableView("Select or add a project", systemImage: "folder") }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8)
                }
                .frame(width: max(320, proxy.size.width - sidebarWidth - 22), alignment: .leading)
            }
            }
        }
    }

    private func select(_ project: SEOProject) { selectedID = project.id; selectedJournalSection = nil; syncSchedule(for: project) }
    private func run(_ project: SEOProject) { model.start(project: project); if !embedded { dismiss() } }
    private func syncSchedule(for project: SEOProject? = nil) {
        let value = project ?? selected
        regularEnabled = value?.regularCheckTime != nil
        regularTime = value?.regularCheckTime ?? Date()
        scheduleStatus = ""
        auditToken = value.map { ProjectAuditTokenStore.load(projectID: $0.id) } ?? ""
        projectProxyCountry = value?.proxyCountryCode ?? "DIRECT"
        let monitor = value.flatMap { aiProjects.project(forSiteURL: $0.startURL) }
        projectAIPromptFolderID = monitor?.folders.first?.id
        projectAISelectedQueryIDs.removeAll()
        projectAIMoveTargetFolderID = monitor?.folders.first?.id
        projectAIPromptBatch = ""
        projectAINewFolderName = ""
        projectAIAliases = monitor?.brandAliases.joined(separator: ", ") ?? value?.name ?? ""
        projectAIEngines = monitor?.engines ?? [.alice, .googleAI]
        projectAILanguage = monitor?.language ?? "ru"
        projectAICountry = monitor?.country ?? "RU"
        projectAIUULE = monitor?.uule ?? ""
        projectAIDevice = monitor?.device ?? .desktop
        projectAIProxyCountry = monitor?.proxyCountryCode ?? "DIRECT"
        projectAIExtraParameters = monitor?.extraGETParameters ?? ""
        if let monitor, let latest = aiProjects.runs[monitor.id]?.first {
            projectAIComparisonLastDate = latest.date
            projectAIComparisonFirstDate = aiProjects.runs[monitor.id]?.dropFirst().first?.date ?? latest.date
        }
        auditTokenStatus = ""
    }
    @ViewBuilder private func projectAIVisibility(_ project: SEOProject) -> some View {
        if let monitor = aiProjects.project(forSiteURL: project.startURL) {
            // Failed connection attempts stay in the log, but they have no
            // rows to render. A later empty run must not hide the last real
            // visibility snapshot in the results table.
            let allRuns = Array((aiProjects.runs[monitor.id] ?? []).prefix(30))
            let runs = allRuns.filter { !$0.results.isEmpty }
            let latestFailedRun = allRuns.first { $0.results.isEmpty && !$0.error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let fanOutRows = fanOutExportRows(for: monitor)
            let engines = monitor.engines.sorted { $0.shortTitle < $1.shortTitle }
            let chosenRun = runs.first(where: { $0.id == projectAIVisibilityRunID }) ?? runs.first
            let previousRun = chosenRun.flatMap { active in runs.drop { $0.id != active.id }.dropFirst().first }
            let firstComparedRun = run(on: projectAIComparisonFirstDate, from: runs)
            let lastComparedRun = run(on: projectAIComparisonLastDate, from: runs)
            let periodRuns = runs.filter { run in
                let start = Calendar.current.startOfDay(for: min(projectAIComparisonFirstDate, projectAIComparisonLastDate))
                let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: max(projectAIComparisonFirstDate, projectAIComparisonLastDate))) ?? Date.distantFuture
                return run.date >= start && run.date < end
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Позиции бренда по промтам").font(.headline)
                    Spacer()
                    Button(projectAIRunning ? "Start AI…" : "Start AI", systemImage: "play.fill") { startAI(monitor) }
                        .buttonStyle(.borderedProminent).disabled(projectAIRunning || monitor.queries.isEmpty)
                    Button("Export Fan-out CSV", systemImage: "square.and.arrow.down") {
                        URLListTransfer.export(
                            name: "ai-fan-out-statistics",
                            header: ["Fan-out phrase", "Occurrences", "Source prompts", "AI systems", "First seen", "Last seen", "Already tracked"],
                            rows: fanOutRows,
                            site: monitor.siteURL
                        )
                    }
                    .disabled(fanOutRows.isEmpty)
                }
                if !projectAIStatus.isEmpty { Text(projectAIStatus).font(.caption).foregroundStyle(.secondary) }
                if let latestFailedRun {
                    Label("Последняя попытка не дала данных: \(latestFailedRun.error)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                        .help(latestFailedRun.error)
                }
                if !fanOutRows.isEmpty {
                    Text("Fan-out: \(fanOutRows.count) уникальных фраз во всех сохранённых съёмах. CSV поможет выбрать фразы для добавления в мониторинг.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker("Режим", selection: $projectAIVisibilityMode) {
                    Text("Все AI").tag("all")
                    ForEach(engines) { engine in Text(engine.shortTitle).tag(engine.rawValue) }
                }.pickerStyle(.segmented)
                if projectAIVisibilityMode == "all" {
                    VStack(alignment: .leading, spacing: 7) {
                        Picker("Показать", selection: $projectAIVisibilityDateMode) {
                            ForEach(AIVisibilityDateMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                        }
                        .pickerStyle(.segmented)
                        if projectAIVisibilityDateMode == .single {
                            HStack {
                                Picker("Дата съёма", selection: $projectAIVisibilityRunID) {
                                    if let latest = runs.first { Text("Последняя · \(latest.date.formatted(date: .abbreviated, time: .shortened))").tag(Optional(latest.id)) }
                                    if runs.count > 1, let previous = runs.dropFirst().first { Text("Предпоследняя · \(previous.date.formatted(date: .abbreviated, time: .shortened))").tag(Optional(previous.id)) }
                                    if runs.count > 2 { Divider(); ForEach(runs.dropFirst(2)) { run in Text(run.date.formatted(date: .abbreviated, time: .shortened)).tag(Optional(run.id)) } }
                                }.frame(maxWidth: 310)
                                Toggle("Скрытые данные AI", isOn: $projectAIShowHiddenMetrics)
                                    .toggleStyle(.checkbox).font(.caption)
                                Toggle("Комментарий под фразой", isOn: $projectAIShowPromptComments)
                                    .toggleStyle(.checkbox).font(.caption)
                                Toggle("Только позиции или упоминания", isOn: $projectAIShowOnlyFound)
                                    .toggleStyle(.checkbox).font(.caption)
                            }
                        } else if projectAIVisibilityDateMode == .recent {
                            Stepper("Показать последних непустых съёмов: \(min(projectAIRecentRunCount, runs.count))", value: $projectAIRecentRunCount, in: 2...5)
                                .disabled(runs.count < 2)
                            Text("Слева — новые даты. Сначала отображается группа позиций, затем группа упоминаний.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            HStack(spacing: 14) {
                                DatePicker(projectAIVisibilityDateMode == .compare ? "Первая дата" : "Начало периода", selection: $projectAIComparisonFirstDate, displayedComponents: .date)
                                DatePicker(projectAIVisibilityDateMode == .compare ? "Вторая дата" : "Конец периода", selection: $projectAIComparisonLastDate, displayedComponents: .date)
                                Text("Доступно съёмов: \(projectAIVisibilityDateMode == .period ? periodRuns.count : runs.count)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text("В этом режиме показаны только позиции и цитирование бренда.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Toggle("Показывать текстовые снапшоты", isOn: $projectAIShowLatestSnapshots)
                    .font(.caption)
                if runs.isEmpty {
                    Text("Здесь появятся позиции и история после первого запуска AI-мониторинга.").foregroundStyle(.secondary)
                } else if projectAIVisibilityMode == "all", projectAIVisibilityDateMode == .compare,
                          let firstComparedRun, let lastComparedRun {
                    aiDateComparisonTable(monitor: monitor, engines: engines, older: firstComparedRun, newer: lastComparedRun, title: "Сравнение: \(firstComparedRun.date.formatted(date: .numeric, time: .omitted)) → \(lastComparedRun.date.formatted(date: .numeric, time: .omitted))")
                } else if projectAIVisibilityMode == "all", projectAIVisibilityDateMode == .period,
                          let older = periodRuns.last, let newer = periodRuns.first {
                    aiDateComparisonTable(monitor: monitor, engines: engines, older: older, newer: newer, title: "Период: \(older.date.formatted(date: .numeric, time: .omitted)) → \(newer.date.formatted(date: .numeric, time: .omitted))")
                } else if projectAIVisibilityMode == "all", projectAIVisibilityDateMode == .recent {
                    aiRecentRunsTable(monitor: monitor, engines: engines, runs: Array(runs.prefix(projectAIRecentRunCount)))
                } else if projectAIVisibilityMode == "all", let chosenRun {
                    allAIVisibilityTable(monitor: monitor, engines: engines, current: chosenRun, previous: previousRun, showHiddenMetrics: projectAIShowHiddenMetrics, showSnapshots: projectAIShowLatestSnapshots)
                } else if let engine = engines.first(where: { $0.rawValue == projectAIVisibilityMode }) {
                    singleAIHistoryTable(monitor: monitor, engine: engine, runs: runs, latestWithSnapshots: projectAIShowLatestSnapshots)
                }
                if projectAIVisibilityMode == "all", projectAIVisibilityDateMode == .single, let chosenRun {
                    let rows = fanOutAnalysisRows(in: chosenRun)
                    if !rows.isEmpty { aiFanOutAnalysisTable(rows: rows) }
                }
            }
        } else {
            ContentUnavailableView("AI-мониторинг не включён", systemImage: "sparkle.magnifyingglass", description: Text("Откройте AI Settings и включите мониторинг для этого сайта."))
        }
    }

    /// The screenshot filter deliberately follows the displayed run(s), not
    /// the all-time history: a row remains only if this view contains either
    /// a rankable project position or a textual brand mention.
    private func visibleAIQueries(in monitor: AISearchProject, engines: [AISearchEngine], runs: [AISearchRun]) -> [AISearchQuery] {
        guard projectAIShowOnlyFound else { return monitor.queries }
        let allowed = Set(engines)
        let foundIDs = Set(runs.flatMap(\.results).compactMap { result -> UUID? in
            guard allowed.contains(result.engine), result.positionInAnswer != nil || result.brandMention else { return nil }
            return result.queryID
        })
        return monitor.queries.filter { foundIDs.contains($0.id) }
    }

    private func allAIVisibilityTable(monitor: AISearchProject, engines: [AISearchEngine], current: AISearchRun, previous: AISearchRun?, showHiddenMetrics: Bool, showSnapshots: Bool) -> some View {
        // 3 cm is roughly 85 macOS points.  The expanded layout deliberately
        // reserves this space so every metric belongs to one continuous row.
        let expandedRowHeight: CGFloat = showHiddenMetrics ? 85 : 0
        // A report with one selected AI should fill the same work area as the
        // log below it.  With several AI systems the compact widths preserve
        // practical horizontal scrolling instead.
        let singleAI = engines.count == 1
        let promptWidth: CGFloat = singleAI ? 500 : 300
        let shareWidth: CGFloat = singleAI ? 125 : 72
        let stabilityWidth: CGFloat = singleAI ? 120 : 70
        let positionWidth: CGFloat = singleAI ? 140 : 88
        let mentionWidth: CGFloat = singleAI ? 130 : 82
        // The enclosing project view owns vertical scrolling.  Keep only a
        // horizontal rail here so the entire result table grows with queries.
        return ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    aiTableCell(width: promptWidth, header: true) { Text("Prompt") }
                    aiTableCell(width: shareWidth, header: true) { Text("Share of Voice") }
                    aiTableCell(width: stabilityWidth, header: true) { Text("Stability") }
                    ForEach(engines) { engine in
                        aiTableCell(width: positionWidth, header: true) { aiMetricHeader(engine, type: "Position") }
                        aiTableCell(width: mentionWidth, header: true) { aiMetricHeader(engine, type: "Mention") }
                        if showHiddenMetrics && supportsHiddenMetrics(engine) {
                            aiTableCell(width: 220, header: true) { Text("\(engine.shortTitle) · Fan-out") }
                            ForEach(hiddenMetricTitles, id: \.self) { title in aiTableCell(width: hiddenMetricWidth(title), header: true) { Text("\(engine.shortTitle) · \(title)") } }
                        }
                    }
                    if showSnapshots { aiTableCell(width: 340, header: true) { Text("Text snapshot") } }
                    aiTableCell(width: 260, header: true) { Text("Comment / translation") }
                }
                ForEach(visibleAIQueries(in: monitor, engines: engines, runs: [current])) { query in
                    let cluster = clusterMetrics(query: query, monitor: monitor, engines: engines, runs: Array((aiProjects.runs[monitor.id] ?? []).prefix(30)))
                    GridRow {
                        aiTableCell(width: promptWidth, minHeight: expandedRowHeight) { promptWithFolder(query, monitor: monitor, expanded: showHiddenMetrics) }
                        aiTableCell(width: shareWidth, minHeight: expandedRowHeight) { Text(cluster.shareOfVoice) }
                        aiTableCell(width: stabilityWidth, minHeight: expandedRowHeight) { Text(cluster.stability) }
                        ForEach(engines) { engine in
                            let currentResult = current.results.last { $0.queryID == query.id && $0.engine == engine }
                            let currentPosition = currentResult?.positionInAnswer
                            let previousPosition = previous?.results.last { $0.queryID == query.id && $0.engine == engine }?.positionInAnswer
                            aiTableCell(width: positionWidth, minHeight: expandedRowHeight) { resultCell(result: currentResult, current: currentPosition, previous: previousPosition, siteURL: monitor.siteURL) }
                            aiTableCell(width: mentionWidth, minHeight: expandedRowHeight) { mentionCell(result: currentResult) }
                            if showHiddenMetrics && supportsHiddenMetrics(engine) {
                                aiTableCell(width: 220, minHeight: expandedRowHeight) { hiddenMetricCell("Fan-out", result: currentResult) }
                                ForEach(hiddenMetricTitles, id: \.self) { title in aiTableCell(width: hiddenMetricWidth(title), minHeight: expandedRowHeight) { hiddenMetricCell(title, result: currentResult) } }
                            }
                        }
                        if showSnapshots {
                            let snapshot = engines.compactMap { engine in current.results.last { $0.queryID == query.id && $0.engine == engine } }.first
                            aiTableCell(width: 340, minHeight: expandedRowHeight) { snapshotPreview(snapshot) }
                        }
                        aiTableCell(width: 260, minHeight: expandedRowHeight) { queryCommentCell(query) }
                    }
                }
            }.font(.caption).background(Color.white).overlay(Rectangle().stroke(Color.gray.opacity(0.3), lineWidth: 0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fanOutAnalysisRows(in run: AISearchRun) -> [AIQueryFanOutRow] {
        var seen = Set<String>()
        var rows: [AIQueryFanOutRow] = []
        for result in run.results {
            for rawPhrase in result.hiddenMetrics.queryFanOut {
                let phrase = rawPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
                let identity = "\(result.query.lowercased())|\(phrase.lowercased())"
                guard !phrase.isEmpty, seen.insert(identity).inserted else { continue }
                rows.append(AIQueryFanOutRow(
                    sourcePrompt: result.query,
                    phrase: phrase,
                    similarity: lexicalSimilarity(result.query, phrase),
                    externalBrands: externalBrands(in: phrase)
                ))
            }
        }
        return rows.sorted { lhs, rhs in
            lhs.sourcePrompt == rhs.sourcePrompt
                ? lhs.phrase.localizedCaseInsensitiveCompare(rhs.phrase) == .orderedAscending
                : lhs.sourcePrompt.localizedCaseInsensitiveCompare(rhs.sourcePrompt) == .orderedAscending
        }
    }

    private func lexicalSimilarity(_ source: String, _ candidate: String) -> Double {
        let ignored: Set<String> = ["agentur", "deutschland", "website", "web", "und", "für", "mit", "eine", "einen", "der", "die", "das", "in", "von", "zu", "wie", "ist", "kann", "welche"]
        func tokens(_ value: String) -> Set<String> {
            Set(value.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count > 2 && !ignored.contains($0) })
        }
        let left = tokens(source), right = tokens(candidate)
        guard !left.isEmpty || !right.isEmpty else { return 0 }
        return Double(left.intersection(right).count) / Double(left.union(right).count)
    }

    private func externalBrands(in phrase: String) -> [String] {
        let names = ["Google", "ChatGPT", "Gemini", "HubSpot", "Salesforce", "Shopware", "Magento", "WordPress", "TYPO3", "React", "GROHE", "BWT", "Quooker", "SodaStream", "Aarke"]
        let lower = phrase.lowercased()
        return names.filter { brand in
            let normalized = brand.lowercased()
            return normalized != "webdelo" && lower.contains(normalized)
        }
    }

    private func aiFanOutAnalysisTable(rows: [AIQueryFanOutRow]) -> some View {
        GroupBox("Fan-out выбранного съёма · \(rows.count) фраз") {
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        aiTableCell(width: 350, header: true) { Text("Source prompt") }
                        aiTableCell(width: 570, header: true) { Text("Fan-out") }
                        aiTableCell(width: 220, header: true) { Text("Similarity / other brands") }
                    }
                    ForEach(rows) { row in
                        GridRow {
                            aiTableCell(width: 350) { Text(row.sourcePrompt).lineLimit(3) }
                            aiTableCell(width: 570) { Text(row.phrase).lineLimit(3) }
                            aiTableCell(width: 220) {
                                HStack(alignment: .top, spacing: 6) {
                                    Text("\(Int((row.similarity * 100).rounded()))%")
                                    if !row.externalBrands.isEmpty {
                                        Label(row.externalBrands.joined(separator: ", "), systemImage: "exclamationmark.triangle.fill")
                                            .foregroundStyle(.orange)
                                            .lineLimit(2)
                                            .help("Внешние бренды в Fan-out: \(row.externalBrands.joined(separator: ", "))")
                                    }
                                }
                            }
                        }
                    }
                }
                .font(.caption)
                .background(Color.white)
                .overlay(Rectangle().stroke(Color.gray.opacity(0.3), lineWidth: 0.5))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// History is deliberately grouped by metric rather than date: scanning
    /// adjacent position cells is how analysts compare rankings, while the
    /// following block keeps all mentions together. `runs` is newest-first.
    private func aiRecentRunsTable(monitor: AISearchProject, engines: [AISearchEngine], runs: [AISearchRun]) -> some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                aiRecentRunsHeader(engines: engines, runs: runs)
                ForEach(visibleAIQueries(in: monitor, engines: engines, runs: runs)) { query in
                    aiRecentRunsRow(query: query, monitor: monitor, engines: engines, runs: runs)
                }
            }
            .font(.caption)
            .background(Color.white)
            .overlay(Rectangle().stroke(Color.gray.opacity(0.3), lineWidth: 0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func aiRecentRunsHeader(engines: [AISearchEngine], runs: [AISearchRun]) -> some View {
        GridRow {
            aiTableCell(width: 300, header: true) { Text("Prompt") }
            aiTableCell(width: 72, header: true) { Text("Share of Voice") }
            aiTableCell(width: 70, header: true) { Text("Stability") }
            ForEach(engines) { engine in
                ForEach(runs) { run in
                    aiTableCell(width: 88, header: true) { aiMetricHeader(engine, type: "Position", detail: run.date.formatted(date: .numeric, time: .omitted)) }
                }
            }
            ForEach(engines) { engine in
                ForEach(runs) { run in
                    aiTableCell(width: 82, header: true) { aiMetricHeader(engine, type: "Mention", detail: run.date.formatted(date: .numeric, time: .omitted)) }
                }
            }
            aiTableCell(width: 260, header: true) { Text("Comment / translation") }
        }
    }

    @ViewBuilder private func aiRecentRunsRow(query: AISearchQuery, monitor: AISearchProject, engines: [AISearchEngine], runs: [AISearchRun]) -> some View {
        let cluster = clusterMetrics(query: query, monitor: monitor, engines: engines, runs: runs)
        GridRow {
            aiTableCell(width: 300) { promptWithFolder(query, monitor: monitor) }
            aiTableCell(width: 72) { Text(cluster.shareOfVoice) }
            aiTableCell(width: 70) { Text(cluster.stability) }
            ForEach(engines) { engine in
                ForEach(Array(runs.enumerated()), id: \.element.id) { index, run in
                    let result = run.results.last { $0.queryID == query.id && $0.engine == engine }
                    let previous = index + 1 < runs.count ? runs[index + 1].results.last { $0.queryID == query.id && $0.engine == engine }?.positionInAnswer : nil
                    aiTableCell(width: 88) { resultCell(result: result, current: result?.positionInAnswer, previous: previous, siteURL: monitor.siteURL) }
                }
            }
            ForEach(engines) { engine in
                ForEach(runs) { run in
                    let result = run.results.last { $0.queryID == query.id && $0.engine == engine }
                    aiTableCell(width: 82) { mentionCell(result: result) }
                }
            }
            aiTableCell(width: 260) { queryCommentCell(query) }
        }
    }


    /// Uses the last run on the selected calendar day.  This lets the date
    /// controls behave like a rank-tracker calendar even when a project was
    /// checked several times during one day.
    private func run(on date: Date, from runs: [AISearchRun]) -> AISearchRun? {
        let calendar = Calendar.current
        return runs.filter { calendar.isDate($0.date, inSameDayAs: date) }.max { $0.date < $1.date }
    }

    private func aiDateComparisonTable(monitor: AISearchProject, engines: [AISearchEngine], older: AISearchRun, newer: AISearchRun, title: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                    aiTableCell(width: 300, header: true) { Text("Prompt") }
                        ForEach(engines) { engine in
                            aiTableCell(width: 92, header: true) { aiMetricHeader(engine, type: "Position") }
                            aiTableCell(width: 84, header: true) { aiMetricHeader(engine, type: "Citation") }
                        }
                        aiTableCell(width: 260, header: true) { Text("Comment / translation") }
                    }
                    ForEach(visibleAIQueries(in: monitor, engines: engines, runs: [older, newer])) { query in
                        GridRow {
                            aiTableCell(width: 300) { promptWithFolder(query, monitor: monitor) }
                            ForEach(engines) { engine in
                                let oldResult = older.results.last { $0.queryID == query.id && $0.engine == engine }
                                let newResult = newer.results.last { $0.queryID == query.id && $0.engine == engine }
                                aiTableCell(width: 92) { resultCell(result: newResult, current: newResult?.positionInAnswer, previous: oldResult?.positionInAnswer, siteURL: monitor.siteURL) }
                                aiTableCell(width: 84) { citationCell(result: newResult) }
                            }
                            aiTableCell(width: 260) { queryCommentCell(query) }
                        }
                    }
                }
                .font(.caption)
                .background(Color.white)
                .overlay(Rectangle().stroke(Color.gray.opacity(0.3), lineWidth: 0.5))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func singleAIHistoryTable(monitor: AISearchProject, engine: AISearchEngine, runs: [AISearchRun], latestWithSnapshots: Bool) -> some View {
        if latestWithSnapshots, let latest = runs.first {
            let previous = runs.dropFirst().first
            return AnyView(singleAILatestSnapshotTable(monitor: monitor, engine: engine, latest: latest, previous: previous, runs: runs))
        }
        return AnyView(singleAIAllDatesTable(monitor: monitor, engine: engine, runs: runs))
    }
    private func singleAILatestSnapshotTable(monitor: AISearchProject, engine: AISearchEngine, latest: AISearchRun, previous: AISearchRun?, runs: [AISearchRun]) -> some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    aiTableCell(width: 290, header: true) { Text("Prompt") }
                    aiTableCell(width: 72, header: true) { Text("Share of Voice") }
                    aiTableCell(width: 70, header: true) { Text("Stability") }
                    aiTableCell(width: 88, header: true) { aiMetricHeader(engine, type: "Position") }
                    aiTableCell(width: 82, header: true) { aiMetricHeader(engine, type: "Mention") }
                    aiTableCell(width: 340, header: true) { Text("Text snapshot") }
                    aiTableCell(width: 260, header: true) { Text("Comment / translation") }
                }
                ForEach(visibleAIQueries(in: monitor, engines: [engine], runs: [latest])) { query in
                    let cluster = clusterMetrics(query: query, monitor: monitor, engines: [engine], runs: runs)
                    let result = latest.results.last { $0.queryID == query.id && $0.engine == engine }
                    let previousPosition = previous?.results.last { $0.queryID == query.id && $0.engine == engine }?.positionInAnswer
                    GridRow {
                        aiTableCell(width: 290) { promptWithFolder(query, monitor: monitor) }
                        aiTableCell(width: 72) { Text(cluster.shareOfVoice) }
                        aiTableCell(width: 70) { Text(cluster.stability) }
                        aiTableCell(width: 88) { resultCell(result: result, current: result?.positionInAnswer, previous: previousPosition, siteURL: monitor.siteURL) }
                        aiTableCell(width: 82) { mentionCell(result: result) }
                        aiTableCell(width: 340) { snapshotPreview(result) }
                        aiTableCell(width: 260) { queryCommentCell(query) }
                    }
                }
            }.font(.caption).background(Color.white).overlay(Rectangle().stroke(Color.gray.opacity(0.3), lineWidth: 0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func singleAIAllDatesTable(monitor: AISearchProject, engine: AISearchEngine, runs: [AISearchRun]) -> some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    aiTableCell(width: 300, header: true) { Text("Prompt") }
                    aiTableCell(width: 72, header: true) { Text("Share of Voice") }
                    aiTableCell(width: 70, header: true) { Text("Stability") }
                    ForEach(runs) { run in aiTableCell(width: 64, header: true) { aiMetricHeader(engine, type: "Position", detail: run.date.formatted(date: .numeric, time: .omitted)) } }
                    aiTableCell(width: 260, header: true) { Text("Comment / translation") }
                }
                ForEach(visibleAIQueries(in: monitor, engines: [engine], runs: runs)) { query in
                    let cluster = clusterMetrics(query: query, monitor: monitor, engines: [engine], runs: runs)
                    GridRow {
                        aiTableCell(width: 300) { promptWithFolder(query, monitor: monitor) }
                        aiTableCell(width: 72) { Text(cluster.shareOfVoice) }
                        aiTableCell(width: 70) { Text(cluster.stability) }
                        ForEach(runs) { run in
                            let result = run.results.last { $0.queryID == query.id && $0.engine == engine }
                            aiTableCell(width: 64) { resultCell(result: result, current: result?.positionInAnswer, previous: nil, siteURL: monitor.siteURL) }
                        }
                        aiTableCell(width: 260) { queryCommentCell(query) }
                    }
                }
            }.font(.caption).background(Color.white).overlay(Rectangle().stroke(Color.gray.opacity(0.3), lineWidth: 0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func aiTableCell<Content: View>(width: CGFloat, header: Bool = false, minHeight: CGFloat = 0, @ViewBuilder content: () -> Content) -> some View {
        // A fixed row rhythm makes the prompt column and the numeric-result
        // columns read as one table.  Without this, the folder badge made the
        // first column taller than the cells to its right.
        let cellHeight: CGFloat = header ? 40 : max(minHeight, 70)
        if header {
            content()
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .frame(width: width, height: cellHeight, alignment: .topLeading)
                .background(AITableHeaderBackdrop())
                .overlay(Rectangle().stroke(Color.black.opacity(0.14), lineWidth: 0.7))
                .clipped()
        } else {
            content()
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(7)
                .frame(width: width, height: cellHeight, alignment: .topLeading)
                .background(Color.white)
                .overlay(Rectangle().stroke(Color(red: 0.18, green: 0.50, blue: 0.62).opacity(0.34), lineWidth: 0.65))
                .clipped()
        }
    }

    @ViewBuilder private func promptWithFolder(_ query: AISearchQuery, monitor: AISearchProject, expanded: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(query.phrase)
                .lineLimit(expanded ? 3 : 2)
                .multilineTextAlignment(.leading)
                .help(query.phrase)
            if projectAIShowPromptComments,
               !query.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(query.comment)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(expanded ? 3 : 2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: expanded ? 5 : 0)
            let folderName = monitor.folders.first { $0.id == query.folderID }?.name ?? "Ungrouped"
            let folderTint = aiFolderTint(folderName)
            HStack(spacing: 4) {
                Image(systemName: "folder.fill")
                Text(folderName)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(folderTint)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(folderTint.opacity(0.13))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(folderTint.opacity(0.42), lineWidth: 0.7))
            .lineLimit(1)
        }
    }

    private func aiFolderTint(_ name: String) -> Color {
        let palette: [Color] = [.indigo, .teal, .orange, .purple, .pink, .blue, .green]
        let sum = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }

    @ViewBuilder private func queryCommentCell(_ query: AISearchQuery) -> some View {
        if query.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text("—").foregroundStyle(.secondary)
        } else {
            Text(query.comment)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
                .help(query.comment)
        }
    }

    private func sourceURLs(for queryID: UUID, in results: [AISearchResult], engines: [AISearchEngine]) -> [URL] {
        let allowed = Set(engines)
        let candidates = results
            .filter { $0.queryID == queryID && allowed.contains($0.engine) }
            .flatMap { $0.resultURLs + $0.rightSideSources }
        var seenHosts = Set<String>()
        return candidates.compactMap { raw -> URL? in
            let normalized = raw.hasPrefix("http://") || raw.hasPrefix("https://") ? raw : "https://\(raw)"
            guard let url = URL(string: normalized), let host = url.host?.lowercased(), !host.isEmpty else { return nil }
            return seenHosts.insert(host).inserted ? url : nil
        }
    }

    private func sourceURLs(in result: AISearchResult) -> [URL] {
        var seenHosts = Set<String>()
        return (result.resultURLs + result.rightSideSources).compactMap { raw -> URL? in
            let normalized = raw.hasPrefix("http://") || raw.hasPrefix("https://") ? raw : "https://\(raw)"
            guard let url = URL(string: normalized), let host = url.host?.lowercased(), !host.isEmpty else { return nil }
            return seenHosts.insert(host).inserted ? url : nil
        }
    }

    @ViewBuilder private func sourceChip(_ url: URL) -> some View {
        let host = url.host?.replacingOccurrences(of: "www.", with: "") ?? url.absoluteString
        Link(destination: url) {
            HStack(spacing: 4) {
                AsyncImage(url: URL(string: "https://www.google.com/s2/favicons?domain=\(host)&sz=32")) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFit()
                    } else {
                        Image(systemName: "globe").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 14, height: 14)
                Text(host).lineLimit(1)
            }
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(Color.gray.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help("Открыть источник: \(url.absoluteString)")
    }
    @ViewBuilder private func snapshotPreview(_ result: AISearchResult?) -> some View {
        if let result {
            VStack(alignment: .leading, spacing: 5) {
                Button { selectedAIResult = result } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.answerText.isEmpty ? (result.error.isEmpty ? "Пустая страница или ответ не распознан." : result.error) : result.answerText)
                            .lineLimit(3).multilineTextAlignment(.leading)
                        Text("Read more").font(.caption2.weight(.semibold)).foregroundStyle(.blue)
                    }.foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .help("Открыть полный сохранённый ответ")
                let sources = sourceURLs(in: result)
                if !sources.isEmpty {
                    AISearchFlowLayout(spacing: 4) {
                        ForEach(Array(sources.prefix(6)), id: \.absoluteString) { source in sourceChip(source) }
                    }
                }
            }
        } else {
            Text("Нет сохранённого результата").foregroundStyle(.secondary)
        }
    }
    private func clusterMetrics(query: AISearchQuery, monitor: AISearchProject, engines: [AISearchEngine], runs: [AISearchRun]) -> (shareOfVoice: String, stability: String) {
        let siblings = monitor.queries.filter { $0.folderID == query.folderID }
        let snapshots = runs.map { run in siblings.flatMap { item in engines.compactMap { engine in run.results.last { $0.queryID == item.id && $0.engine == engine } } } }.filter { !$0.isEmpty }
        let results = snapshots.flatMap { $0 }
        guard !results.isEmpty else { return ("—", "—") }
        let presence = results.filter { $0.brandMention || $0.brandLink }.count
        let sov = Double(presence) / Double(results.count) * 100
        let stableSnapshots = snapshots.filter { snapshot in snapshot.contains { $0.brandMention || $0.brandLink } }.count
        let stability = Double(stableSnapshots) / Double(snapshots.count) * 100
        return ("\(sov.formatted(.number.precision(.fractionLength(0...2))))%", "\(stability.formatted(.number.precision(.fractionLength(0...2))))%")
    }
    @ViewBuilder private func positionWithDelta(current: Int?, previous: Int?) -> some View {
        HStack(spacing: 3) {
            Text(current.map(String.init) ?? "—")
            if let current, let previous, current != previous {
                let change = previous - current
                Text("(\(change > 0 ? "+" : "")\(change))")
                    .foregroundStyle(change > 0 ? .green : .red)
            }
        }
    }
    @ViewBuilder private func resultCell(result: AISearchResult?, current: Int?, previous: Int?, siteURL: String) -> some View {
        if let result {
            HStack(spacing: 5) {
                Button { selectedAIResult = result } label: {
                    positionWithDelta(current: current, previous: previous).foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .help("Открыть сохранённый ответ AI")
                if let url = projectLink(in: result, forSiteURL: siteURL) {
                    Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                        .help("Открыть найденную ссылку")
                }
            }
        } else {
            Text("—").foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private func aiMetricHeader(_ engine: AISearchEngine, type: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            AIProviderIcon(engine: engine, size: 16)
            Text(detail.map { "\(type)\n\($0)" } ?? type)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .help("\(engine.shortTitle) · \(type)")
    }

    @ViewBuilder private func mentionCell(result: AISearchResult?) -> some View {
        if let result, result.brandMention {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityLabel("Найдено")
                .help("Открыть сохранённый ответ AI")
                .onTapGesture { selectedAIResult = result }
        } else {
            Text("—").foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private func citationCell(result: AISearchResult?) -> some View {
        if let result, result.brandLink {
            Label("Есть", systemImage: "link")
                .foregroundStyle(.green)
                .onTapGesture { selectedAIResult = result }
        } else {
            Text("—").foregroundStyle(.secondary)
        }
    }
    /// These columns are deliberately opt-in: the compact table retains its
    /// ordinary position/mention layout until the user enables hidden data.
    private var hiddenMetricTitles: [String] { ["Rewrite", "Competitors named", "Cited sources", "Model", "Maps", "Снэпшот"] }
    private func hiddenMetricWidth(_ title: String) -> CGFloat {
        switch title {
        case "Rewrite", "Fan-out": return 220
        case "Снэпшот": return 340
        default: return 150
        }
    }
    private func supportsHiddenMetrics(_ engine: AISearchEngine) -> Bool { engine == .chatGPT || engine == .alice }
    private func hiddenMetricValue(_ title: String, metrics: AISearchHiddenMetrics) -> String {
        switch title {
        case "Competitors named": return "\(metrics.linkedDomains.count) (\(metrics.linkedDomains.joined(separator: ", ")))"
        case "Cited sources": return "\(metrics.citedDomains.count) (\(metrics.citedDomains.joined(separator: ", ")))"
        case "Rewrite": return rewriteKeyPhrase(metrics.rewrittenQuery)
        case "Fan-out": return metrics.queryFanOut.isEmpty ? "—" : metrics.queryFanOut.joined(separator: "\n")
        case "Model": return metrics.modelSlugs.isEmpty ? "—" : metrics.modelSlugs.joined(separator: ", ")
        case "Снэпшот": return ""
        default: return metrics.mapSearchQueries.isEmpty ? "—" : metrics.mapSearchQueries.joined(separator: " | ")
        }
    }
    private func rewriteKeyPhrase(_ source: String) -> String {
        var value = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "—" }
        // The transport can include labels such as "Да: …" or an
        // "original → rewritten" pair.  A table cell needs only the actual
        // rewritten search phrase, not the explanation around it.
        if let arrowPart = value.split(separator: "→", maxSplits: 1).last, value.contains("→") {
            value = String(arrowPart).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let colon = value.firstIndex(of: ":") {
            let label = value[..<colon].lowercased()
            if label.contains("да") || label.contains("yes") || label.contains("rewrite") || label.contains("переформ") {
                value = String(value[value.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let firstLine = value.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return firstLine.isEmpty ? "—" : firstLine
    }
    @ViewBuilder private func hiddenMetricCell(_ title: String, result: AISearchResult?) -> some View {
        if title == "Снэпшот" {
            snapshotPreview(result)
        } else {
            let metrics = result?.hiddenMetrics ?? .init()
            let value = hiddenMetricValue(title, metrics: metrics)
            if let result {
                Button { selectedAIResult = result } label: {
                    Text(value.isEmpty ? "—" : value)
                        .lineLimit(title == "Fan-out" ? nil : 2)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.primary)
                }
                    .buttonStyle(.plain).help("Открыть полный сохранённый ответ и данные AI")
            } else { Text("—").foregroundStyle(.secondary) }
        }
    }
    private func projectLink(in result: AISearchResult, forSiteURL siteURL: String) -> URL? {
        let raw = siteURL.hasPrefix("http") ? siteURL : "https://\(siteURL)"
        guard let projectHost = URL(string: raw)?.host?.lowercased().replacingOccurrences(of: "www.", with: "") else { return nil }
        return result.resultURLs.compactMap(URL.init(string:)).first { candidate in
            guard let host = candidate.host?.lowercased().replacingOccurrences(of: "www.", with: "") else { return false }
            return host == projectHost || host.hasSuffix(".\(projectHost)")
        }
    }
    private func fanOutExportRows(for monitor: AISearchProject) -> [[String]] {
        struct Aggregate {
            var phrase: String
            var occurrences = 0
            var sourcePrompts = Set<String>()
            var engines = Set<String>()
            var firstSeen = Date.distantFuture
            var lastSeen = Date.distantPast
        }
        func normalized(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        }
        let tracked = Set(monitor.queries.map { normalized($0.phrase) })
        var aggregates: [String: Aggregate] = [:]
        for run in aiProjects.runs[monitor.id] ?? [] {
            for result in run.results {
                for rawPhrase in result.hiddenMetrics.queryFanOut {
                    let phrase = rawPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
                    let key = normalized(phrase)
                    guard !key.isEmpty else { continue }
                    var item = aggregates[key] ?? Aggregate(phrase: phrase)
                    item.occurrences += 1
                    item.sourcePrompts.insert(result.query)
                    item.engines.insert(result.engine.shortTitle)
                    item.firstSeen = min(item.firstSeen, run.date)
                    item.lastSeen = max(item.lastSeen, run.date)
                    aggregates[key] = item
                }
            }
        }
        return aggregates.values
            .sorted { lhs, rhs in
                lhs.occurrences == rhs.occurrences
                    ? lhs.phrase.localizedCaseInsensitiveCompare(rhs.phrase) == .orderedAscending
                    : lhs.occurrences > rhs.occurrences
            }
            .map { item in
                [
                    item.phrase,
                    String(item.occurrences),
                    item.sourcePrompts.sorted().joined(separator: " | "),
                    item.engines.sorted().joined(separator: ", "),
                    item.firstSeen.formatted(date: .numeric, time: .shortened),
                    item.lastSeen.formatted(date: .numeric, time: .shortened),
                    tracked.contains(normalized(item.phrase)) ? "Yes" : "No"
                ]
            }
    }
    private func aiAnswerSheet(_ result: AISearchResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ответ AI").font(.title3.weight(.semibold))
                    Text("\(result.engine.shortTitle) · \(result.capturedAt.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Закрыть") { selectedAIResult = nil }
            }
            GroupBox("Промт") { Text(result.query).textSelection(.enabled) }
            HStack(spacing: 14) {
                Text("Позиция: \(result.positionInAnswer.map(String.init) ?? "—")")
                Text(result.brandMention ? "Есть упоминание" : "Нет упоминания")
                Text(result.brandLink ? "Есть ссылка" : "Нет ссылки")
                if !result.screenshotPath.isEmpty { Button("Скриншот") { NSWorkspace.shared.open(URL(fileURLWithPath: result.screenshotPath)) }.buttonStyle(.link) }
            }.font(.caption)
            if !result.rightSideSources.isEmpty { GroupBox("Источники") { Text(result.rightSideSources.joined(separator: "\n")).font(.caption).textSelection(.enabled) } }
            if !result.hiddenMetrics.retrievedURLs.isEmpty || !result.hiddenMetrics.queryFanOut.isEmpty || !result.hiddenMetrics.prepareRequests.isEmpty {
                GroupBox("Скрытые данные AI") {
                    VStack(alignment: .leading, spacing: 4) {
                        if !result.hiddenMetrics.retrievedURLs.isEmpty { Text("Search Retrieval: \(result.hiddenMetrics.retrievedURLs.count) URL · \(result.hiddenMetrics.retrievedDomains.joined(separator: ", "))") }
                        if !result.hiddenMetrics.linkedDomains.isEmpty { Text("Brand Mentions: \(result.hiddenMetrics.linkedDomains.joined(separator: ", "))") }
                        if !result.hiddenMetrics.citedDomains.isEmpty { Text("Brand Cited: \(result.hiddenMetrics.citedDomains.joined(separator: ", "))") }
                        if !result.hiddenMetrics.rewrittenQuery.isEmpty { Text("Rewritten Query: \(result.hiddenMetrics.rewrittenQuery)") }
                        if !result.hiddenMetrics.queryFanOut.isEmpty { Text("Query Fan-Out: \(result.hiddenMetrics.queryFanOut.joined(separator: " | "))") }
                        if !result.hiddenMetrics.modelSlugs.isEmpty { Text("Model: \(result.hiddenMetrics.modelSlugs.joined(separator: ", "))") }
                        if !result.hiddenMetrics.mapSearchQueries.isEmpty { Text("Maps: \(result.hiddenMetrics.mapSearchQueries.joined(separator: " | "))") }
                        if !result.hiddenMetrics.prepareRequests.isEmpty {
                            Text("ChatGPT prepare POST: \(result.hiddenMetrics.prepareRequests.count) captured").fontWeight(.semibold)
                            DisclosureGroup("Показать сохранённые данные prepare") {
                                ScrollView {
                                    Text(result.hiddenMetrics.prepareRequests.joined(separator: "\n\n────────\n\n"))
                                        .font(.system(.caption, design: .monospaced))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                }
                                .frame(maxHeight: 180)
                            }
                        }
                    }.font(.caption).textSelection(.enabled)
                }
            }
            GroupBox("Сохранённый ответ") {
                ScrollView { Text(result.answerText.isEmpty ? "Ответ не был получен." : result.answerText).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
            }.frame(maxHeight: .infinity)
            if !result.error.isEmpty { Text(result.error).font(.caption).foregroundStyle(.red) }
        }
        .padding(20)
        .frame(minWidth: 620, idealWidth: 780, minHeight: 450, idealHeight: 650)
    }
    @ViewBuilder private func projectAIPrompts(_ project: SEOProject) -> some View {
        if let monitor = aiProjects.project(forSiteURL: project.startURL) {
            GroupBox("AI Settings · промты и кластеры") {
                VStack(alignment: .leading, spacing: 7) {
                    Grid(horizontalSpacing: 8, verticalSpacing: 6) {
                        GridRow { Text("Варианты бренда").frame(width: 120, alignment: .leading); TextField("Через запятую", text: $projectAIAliases) }
                        GridRow { Text("Язык / страна").frame(width: 120, alignment: .leading); TextField("ru", text: $projectAILanguage).frame(width: 70); TextField("RU", text: $projectAICountry).frame(width: 70); Text("Google hl / gl").font(.caption).foregroundStyle(.secondary) }
                        GridRow { Text("Google UULE").frame(width: 120, alignment: .leading); TextField("Необязательная локация", text: $projectAIUULE) }
                        GridRow { Text("Устройство").frame(width: 120, alignment: .leading); Picker("Устройство", selection: $projectAIDevice) { ForEach(AISearchDevice.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().frame(width: 120); Text("Прокси").frame(width: 55, alignment: .trailing); Picker("Прокси", selection: $projectAIProxyCountry) { ForEach(DecodoProxyCountry.all) { Text($0.name).tag($0.code) } }.labelsHidden().frame(width: 180) }
                        GridRow { Text("GET-параметры").frame(width: 120, alignment: .leading); TextField("safe=active&num=10", text: $projectAIExtraParameters) }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Системы мониторинга").font(.caption.weight(.semibold))
                        AISearchFlowLayout(spacing: 7) {
                            ForEach(AISearchEngine.neuroAnswerSystems) { projectAIEngineToggle($0) }
                            ForEach(AISearchEngine.chatBotSystems) { projectAIEngineToggle($0) }
                            projectAIEngineToggle(.google); projectAIEngineToggle(.yandex)
                        }
                    }
                    HStack {
                        Button("Сохранить настройки AI") { saveProjectAISettings(project: project, existing: monitor) }.buttonStyle(.bordered)
                        Button(projectAIRunning ? "Start AI…" : "Start AI", systemImage: "play.fill") { startAI(monitor) }
                            .buttonStyle(.borderedProminent).disabled(projectAIRunning || monitor.queries.isEmpty)
                        Text("Настройки, позиции, история и журнал доступны в этом проекте.").font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                    HStack {
                        Picker("Папка", selection: $projectAIPromptFolderID) {
                            Text("Без папки").tag(UUID?.none)
                            ForEach(monitor.folders) { folder in Text(folder.name).tag(Optional(folder.id)) }
                        }.frame(width: 210)
                        Text("\(monitor.queries.count) промтов").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text("Позиции и история — во вкладке AI Visibility").font(.caption).foregroundStyle(.secondary)
                    }
                    if let folderID = projectAIPromptFolderID,
                       let folder = monitor.folders.first(where: { $0.id == folderID }) {
                        HStack(spacing: 8) {
                            Text("Комментарий к группе").font(.caption.weight(.semibold))
                            TextField("Например: коммерческие запросы", text: folderCommentBinding(project: monitor, folderID: folder.id))
                        }
                    }
                    HStack {
                        TextField("Новая папка", text: $projectAINewFolderName).frame(width: 180)
                        Button("Добавить папку") { addProjectAIFolder(to: monitor) }.disabled(projectAINewFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if let folderID = projectAIPromptFolderID {
                            Button("Удалить папку", role: .destructive) { removeProjectAIFolder(folderID, from: monitor) }
                        }
                    }
                    HStack(alignment: .top, spacing: 8) {
                        TextEditor(text: $projectAIPromptBatch).font(.caption.monospaced())
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.quaternary)).frame(height: 62)
                        Button("Добавить") { addProjectAIPrompts(to: monitor) }
                            .disabled(projectAIPromptBatch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("Импорт CSV/TXT…", systemImage: "square.and.arrow.down") { projectAIPromptImporting = true }
                    }
                    Text("Вставьте или импортируйте список: один промт в строке; перевод/комментарий — после «;» или в следующей TSV/CSV-колонке.")
                        .font(.caption).foregroundStyle(.secondary)
                    Divider()
                    if !projectAISelectedQueryIDs.isEmpty {
                        HStack(spacing: 8) {
                            Text("Выбрано: \(projectAISelectedQueryIDs.count)").font(.caption.weight(.semibold))
                            Button("Удалить", role: .destructive) { removeSelectedAIPrompts(from: monitor) }
                            Picker("Перенести в группу", selection: $projectAIMoveTargetFolderID) {
                                Text("Без папки").tag(UUID?.none)
                                ForEach(monitor.folders) { folder in Text(folder.name).tag(Optional(folder.id)) }
                            }.frame(width: 210)
                            Button("Перенести") { moveSelectedAIPrompts(from: monitor) }
                            Spacer()
                            Button("Снять выделение") { projectAISelectedQueryIDs.removeAll() }.buttonStyle(.link)
                        }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                        GridRow {
                            Text("").frame(width: 20)
                            Text("Кластер").font(.caption.weight(.semibold)).frame(width: 180, alignment: .leading)
                            Text("Промт").font(.caption.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                            Text("Комментарий / перевод").font(.caption.weight(.semibold)).frame(width: 250, alignment: .leading)
                        }
                        ForEach(monitor.queries) { query in
                            GridRow {
                                Toggle("", isOn: Binding(get: { projectAISelectedQueryIDs.contains(query.id) }, set: { selected in
                                    if selected { projectAISelectedQueryIDs.insert(query.id) } else { projectAISelectedQueryIDs.remove(query.id) }
                                })).labelsHidden().toggleStyle(.checkbox).frame(width: 20)
                                Text(monitor.folders.first { $0.id == query.folderID }?.name ?? "Без папки").font(.caption).frame(width: 180, alignment: .leading)
                                Text(query.phrase).font(.caption).frame(maxWidth: .infinity, alignment: .leading).lineLimit(1).help(query.phrase)
                                TextField("Комментарий или перевод", text: queryCommentBinding(project: monitor, queryID: query.id)).frame(width: 250)
                            }
                        }
                    }
                    projectAIExecutionLog(monitor)
                }
            }
        } else {
            GroupBox("AI Settings · промты и кластеры") {
                HStack {
                    Text("Для сайта будут созданы 4 стартовые папки и отдельная история позиций.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Включить AI-мониторинг") {
                        let monitor = aiProjects.enableForSEOProject(name: project.name, siteURL: project.startURL)
                        projectAIPromptFolderID = monitor.folders.first?.id
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
    }

    @ViewBuilder private func projectAIExecutionLog(_ monitor: AISearchProject) -> some View {
        let logRun = aiProjects.runs[monitor.id]?.first
        let history = projectAIRunning ? projectAIEventLog : (logRun?.eventLog ?? [])
        if !history.isEmpty {
            Divider().padding(.top, 4)
            GroupBox("Журнал AI-мониторинга") {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        if projectAIRunning {
                            Label("Текущий запуск", systemImage: "record.circle.fill").foregroundStyle(.orange)
                        } else if let logRun {
                            Text("Запуск: \(logRun.date.formatted(date: .abbreviated, time: .shortened))")
                            let systems = logRun.engines.map(\.shortTitle).joined(separator: ", ")
                            if !systems.isEmpty { Text("· \(systems)").foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Spacer()
                        if let path = logRun?.logFilePath, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
                            Button("Открыть файл") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }.buttonStyle(.link)
                            Button("Показать") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }.buttonStyle(.link)
                        }
                    }.font(.caption)
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(history.enumerated()), id: \.offset) { _, entry in
                                Text(entry).font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 145)
                }
            }
        }
    }
    private func addProjectAIPrompts(to project: AISearchProject) {
        let additions = parseProjectAIPrompts(projectAIPromptBatch, folderID: projectAIPromptFolderID)
        guard !additions.isEmpty else { return }
        var updated = project; updated.queries.append(contentsOf: additions)
        aiProjects.update(updated)
        projectAIPromptBatch = ""
    }
    private func parseProjectAIPrompts(_ text: String, folderID: UUID?) -> [AISearchQuery] {
        text.components(separatedBy: .newlines).compactMap { line in
            // A tab is the safest spreadsheet format; semicolon is retained
            // for simple pasted lists and CSV exports used by the app already.
            let parts = line.split(separator: line.contains("\t") ? "\t" : ";", maxSplits: 1, omittingEmptySubsequences: false)
            let phrase = String(parts.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !phrase.isEmpty else { return nil }
            let comment = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            return AISearchQuery(phrase: phrase, comment: comment, folderID: folderID)
        }
    }
    private func importProjectAIPromptFile(_ result: Result<URL, Error>) {
        guard case let .success(url) = result else { return }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            projectAIStatus = "Не удалось прочитать файл с фразами."
            return
        }
        guard let project = selected.flatMap({ aiProjects.project(forSiteURL: $0.startURL) }) else {
            projectAIStatus = "Сначала включите AI Search для этого проекта."
            return
        }
        let additions = parseProjectAIPrompts(text, folderID: projectAIPromptFolderID)
        guard !additions.isEmpty else {
            projectAIStatus = "В файле не найдены фразы."
            return
        }
        var updated = project
        updated.queries.append(contentsOf: additions)
        aiProjects.update(updated)
        projectAIStatus = "Импортировано фраз: \(additions.count)."
    }
    private func queryCommentBinding(project: AISearchProject, queryID: UUID) -> Binding<String> {
        Binding(
            get: { project.queries.first(where: { $0.id == queryID })?.comment ?? "" },
            set: { value in
                var updated = project
                guard let index = updated.queries.firstIndex(where: { $0.id == queryID }) else { return }
                updated.queries[index].comment = value
                aiProjects.update(updated)
            }
        )
    }
    private func folderCommentBinding(project: AISearchProject, folderID: UUID) -> Binding<String> {
        Binding(get: { project.folders.first(where: { $0.id == folderID })?.comment ?? "" }, set: { value in
            var updated = project
            guard let index = updated.folders.firstIndex(where: { $0.id == folderID }) else { return }
            updated.folders[index].comment = value
            aiProjects.update(updated)
        })
    }
    private func removeSelectedAIPrompts(from project: AISearchProject) {
        var updated = project
        updated.queries.removeAll { projectAISelectedQueryIDs.contains($0.id) }
        aiProjects.update(updated)
        projectAISelectedQueryIDs.removeAll()
    }
    private func moveSelectedAIPrompts(from project: AISearchProject) {
        guard !projectAISelectedQueryIDs.isEmpty else { return }
        var updated = project
        for index in updated.queries.indices where projectAISelectedQueryIDs.contains(updated.queries[index].id) {
            updated.queries[index].folderID = projectAIMoveTargetFolderID
        }
        aiProjects.update(updated)
        projectAISelectedQueryIDs.removeAll()
    }
    @ViewBuilder private func projectAIEngineToggle(_ engine: AISearchEngine) -> some View {
        Toggle(isOn: Binding(get: { projectAIEngines.contains(engine) }, set: { enabled in
            if enabled { projectAIEngines.insert(engine) } else { projectAIEngines.remove(engine) }
        })) {
            HStack(spacing: 5) {
                AIProviderIcon(engine: engine)
                Text(engine.shortTitle)
            }
        }
        .toggleStyle(.checkbox)
    }
    private func saveProjectAISettings(project: SEOProject, existing: AISearchProject) {
        var updated = existing
        updated.name = project.name; updated.siteURL = project.startURL
        updated.brandAliases = projectAIAliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        updated.engines = projectAIEngines; updated.language = projectAILanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.country = projectAICountry.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.uule = projectAIUULE.trimmingCharacters(in: .whitespacesAndNewlines); updated.device = projectAIDevice
        updated.proxyCountryCode = projectAIProxyCountry; updated.extraGETParameters = projectAIExtraParameters.trimmingCharacters(in: .whitespacesAndNewlines)
        aiProjects.update(updated)
    }
    private func startAI(_ project: AISearchProject) {
        let partialRunID = UUID()
        let startedAt = Date()
        let logFilePath = AISearchRunLogFile.create(project: project, runID: partialRunID, startedAt: startedAt)?.path ?? ""
        let initialEvent = timedAIEvent("Запуск поставлен в очередь.")
        projectAIRunning = true
        projectAIStatus = "Открываем Chrome и запускаем мониторинг…"
        projectAIEventLog = [initialEvent]
        AISearchRunLogFile.append(initialEvent, to: logFilePath)
        projectAIPartialResults = []
        projectAIRunID = partialRunID
        projectAIRunDate = startedAt
        Task {
            var report = await AISearchPlaywrightRunner.run(project: project, onProgress: { message in
                let event = "[\(Date().formatted(date: .omitted, time: .standard))] \(message)"
                AISearchRunLogFile.append(event, to: logFilePath)
                await MainActor.run {
                    projectAIEventLog.append(event)
                    projectAIStatus = message
                }
            }, onResult: { result in
                let summary = "[\(Date().formatted(date: .omitted, time: .standard))] \(AISearchRunLogFile.resultSummary(result))"
                AISearchRunLogFile.append(summary, to: logFilePath)
                await MainActor.run {
                    projectAIPartialResults.append(result)
                    projectAIEventLog.append(summary)
                    // Persist only every four completed checks. This keeps the
                    // app responsive while preserving meaningful progress.
                    if projectAIPartialResults.count.isMultiple(of: 4) {
                        aiProjects.upsert(run: AISearchRun(id: partialRunID, date: startedAt, results: projectAIPartialResults, eventLog: projectAIEventLog, logFilePath: logFilePath, engines: project.engines.sorted { $0.shortTitle < $1.shortTitle }), projectID: project.id)
                    }
                }
            })
            await MainActor.run {
                report.id = partialRunID
                report.date = startedAt
                report.eventLog = projectAIEventLog
                report.logFilePath = logFilePath
                report.engines = project.engines.sorted { $0.shortTitle < $1.shortTitle }
                if !report.error.isEmpty {
                    let failure = timedAIEvent("Запуск остановлен: \(report.error)")
                    projectAIEventLog.append(failure)
                    AISearchRunLogFile.append(failure, to: logFilePath)
                    report.eventLog = projectAIEventLog
                }
                aiProjects.upsert(run: report, projectID: project.id)
                projectAIVisibilityRunID = partialRunID
                projectAIRunning = false
                projectAIStatus = report.error.isEmpty ? "AI мониторинг завершён" : report.error
            }
        }
    }
    private func timedAIEvent(_ event: String) -> String {
        "[\(Date().formatted(date: .omitted, time: .standard))] \(event)"
    }
    private func addProjectAIFolder(to project: AISearchProject) {
        let name = projectAINewFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var updated = project; let folder = AISearchQueryFolder(name: name); updated.folders.append(folder)
        aiProjects.update(updated); projectAIPromptFolderID = folder.id; projectAINewFolderName = ""
    }
    private func removeProjectAIFolder(_ folderID: UUID, from project: AISearchProject) {
        var updated = project; updated.folders.removeAll { $0.id == folderID }
        for index in updated.queries.indices where updated.queries[index].folderID == folderID { updated.queries[index].folderID = nil }
        aiProjects.update(updated); projectAIPromptFolderID = nil
    }
    private func saveAuditToken(for project: SEOProject) {
        do {
            try ProjectAuditTokenStore.save(auditToken, projectID: project.id)
            auditToken = ProjectAuditTokenStore.load(projectID: project.id)
            auditTokenStatus = "Saved"
        } catch {
            auditTokenStatus = "Could not save token: \(error.localizedDescription)"
        }
    }
    private func updateSchedule(project: SEOProject, enabled: Bool, time: Date) {
        let error = journal.setRegularSchedule(projectID: project.id, time: enabled ? time : nil)
        scheduleStatus = error ?? ""
        if error == nil { regularEnabled = enabled; regularTime = time }
        else { regularEnabled = project.regularCheckTime != nil; regularTime = project.regularCheckTime ?? time }
    }

    @ViewBuilder private func errorHistoryTable(_ project: SEOProject) -> some View {
        let runs = project.runs.sorted { $0.date > $1.date }
        let sections = journalSections(runs)
        let active = sections.first { $0.id == selectedJournalSection } ?? sections.first
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Journal sections").font(.subheadline.weight(.semibold))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(sections) { section in
                            Button { selectedJournalSection = section.id } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(section.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                    Text(section.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 9).padding(.vertical, 8)
                                .background((active?.id == section.id ? Color.accentColor.opacity(0.14) : Color.clear), in: RoundedRectangle(cornerRadius: 7))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(width: 220, alignment: .leading)
            .padding(9)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if let active {
                    Text(active.title).font(.headline)
                    Text(active.subtitle).font(.caption).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: true) {
                        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
                            GridRow {
                                Text("Metric").fontWeight(.semibold).frame(width: 310, alignment: .leading)
                                ForEach(runs) { run in
                                    Text(compactDate(run.date)).fontWeight(.semibold).frame(width: 108, alignment: .leading).lineLimit(1)
                                }
                            }
                            ForEach(Array(active.rows.enumerated()), id: \.element.label) { index, row in
                                GridRow {
                                    Text(row.label).frame(width: 310, alignment: .leading).lineLimit(2).truncationMode(.tail)
                                    ForEach(runs) { run in
                                        Text(row.value(run)).monospacedDigit().frame(width: 108, alignment: .leading)
                                    }
                                }
                                .padding(.vertical, 6)
                                .background(index.isMultiple(of: 2) ? Color.secondary.opacity(0.055) : Color.clear)
                            }
                        }.font(.body).padding(.bottom, 3)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        Text("Latest check is the first column; prior checks remain to the right for comparison.").font(.caption).foregroundStyle(.secondary)
    }

    private struct JournalRow {
        var label: String
        var value: (ProjectRun) -> String
    }
    private struct JournalSection: Identifiable {
        var id: String { title }
        var title: String
        var subtitle: String
        var rows: [JournalRow]
    }
    private func compactDate(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "dd.MM.yy"
        return formatter.string(from: date)
    }
    private func journalSections(_ runs: [ProjectRun]) -> [JournalSection] {
        // GSC Page Indexing values also exist as Issues for Overview/Issues.
        // The source-specific Chrome section below is the single journal copy.
        let technicalRows = Set(runs.flatMap { $0.errors.keys })
            .filter { !$0.hasPrefix("GSC:") }
            .sorted()
            .map { issue in JournalRow(label: issue) { $0.errors[issue].map(String.init) ?? "—" } }
        func pendingStatus(_ run: ProjectRun) -> String {
            // A stopped app cannot finish an in-flight network task. Show a
            // truthful state instead of a permanent spinner in old journal rows.
            guard run.id == runs.first?.id, Date().timeIntervalSince(run.date) < 90 else { return "Not checked" }
            return "Checking…"
        }
        var performanceRows: [JournalRow] = []
        func metric(_ label: String, _ strategy: String, _ value: @escaping (JournalPageSpeedMetric) -> String) {
            guard runs.contains(where: { $0.pageSpeed.contains { $0.strategy.lowercased() == strategy } }) else { return }
            performanceRows.append(JournalRow(label: "PageSpeed \(strategy.capitalized) · \(label)") { run in
                // The crawl entry is written first, then PageSpeed updates it.
                // Make that short interval explicit instead of showing a dash
                // which looks like the check was silently skipped.
                guard let result = run.pageSpeed.first(where: { $0.strategy.lowercased() == strategy }) else {
                    return pendingStatus(run)
                }
                guard !result.error.isEmpty else { return value(result) }
                if result.error.contains("429") { return "Quota 429" }
                if result.error.localizedCaseInsensitiveContains("not connected") { return "Not connected" }
                return "Unavailable"
            })
        }
        metric("Score", "mobile") { $0.score.map(String.init) ?? "—" }; metric("LCP", "mobile") { $0.lcp }; metric("CLS", "mobile") { $0.cls }
        metric("Score", "desktop") { $0.score.map(String.init) ?? "—" }; metric("LCP", "desktop") { $0.lcp }; metric("CLS", "desktop") { $0.cls }
        // Keep these rows present even before the first GSC inspection.  Do not
        // use an ambiguous dash for a missing authorization: it previously made
        // a failed/non-started GSC inspection indistinguishable from a zero
        // result in the project history.
        // The public Search Console API exposes URL Inspection, rather than
        // the aggregate Page indexing chart.  State the inspected-crawl scope
        // in every row so these values are never mistaken for property totals.
        let gscAPI: [(String, (JournalSearchConsoleSummary) -> Int)] = [
            ("Checked URLs", { $0.checkedURLs }), ("Indexed", { $0.indexedURLs }),
            ("Excluded", { max(0, $0.checkedURLs - $0.indexedURLs) }), ("Not Found (404)", { $0.notFoundURLs }),
            ("Redirects", { $0.redirectURLs }), ("Canonical exclusion", { $0.nonIndexedCanonicalURLs }),
            ("Server errors (5xx)", { $0.serverErrorURLs }), ("Indexing issues", { $0.indexingIssueURLs }),
            ("Blocked by robots.txt", { $0.robotsBlockedURLs ?? 0 }), ("Excluded by noindex", { $0.noindexURLs ?? 0 }),
            ("Mobile issues", { $0.mobileIssueURLs ?? 0 })
        ]
        var apiRows: [JournalRow] = []
        for (name, extract) in gscAPI {
            apiRows.append(JournalRow(label: name) { run in
                if let summary = run.searchConsole {
                    if let reason = summary.unavailableReason, !reason.isEmpty {
                        if reason == "Checking…" { return "Checking…" }
                        if reason.localizedCaseInsensitiveContains("superseded") { return "Superseded" }
                        if reason.localizedCaseInsensitiveContains("interrupted") { return "Interrupted" }
                        return reason.localizedCaseInsensitiveContains("do not own this site") ? "No property access" : "Unavailable"
                    }
                    return String(extract(summary))
                }
                return SearchConsoleAuth.shared.isConnected ? pendingStatus(run) : "Not connected"
            })
        }
        // Separate property-wide Page Indexing report, fetched from the GSC
        // interface through the dedicated local Chrome profile. It must never
        // be mistaken for the URL Inspection API rows above.
        let gscSite: [(String, String)] = [
            ("Indexed", "indexed"), ("Not indexed", "not-indexed"), ("Not Found (404)", "404"),
            ("Soft 404", "soft404"), ("Page with redirect", "redirect"), ("Redirect error", "redirect-error"),
            ("Server Error (5xx)", "5xx"), ("Crawled — currently not indexed", "crawled-not-indexed"),
            ("Discovered — currently not indexed", "discovered-not-indexed"), ("Canonical issue", "canonical"),
            ("Blocked by robots.txt", "robots"), ("Excluded by noindex", "noindex"), ("Mobile issues", "mobile")
        ]
        var liveChromeRows: [JournalRow] = []
        for (name, key) in gscSite {
            liveChromeRows.append(JournalRow(label: name) { run in
                guard let report = run.searchConsole?.siteReport else { return "—" }
                return String(report.count(key))
            })
        }
        liveChromeRows.append(JournalRow(label: "Core Web Vitals · mobile Poor") { run in
            String(run.searchConsole?.coreWebVitalsReport?.metrics.filter { $0.group == "Poor" }.reduce(0) { $0 + $1.count } ?? 0)
        })
        liveChromeRows.append(JournalRow(label: "Core Web Vitals · mobile Needs improvement") { run in
            String(run.searchConsole?.coreWebVitalsReport?.metrics.filter { $0.group == "Needs improvement" }.reduce(0) { $0 + $1.count } ?? 0)
        })
        let traffic: [(String, (JournalSearchConsoleTrafficSummary) -> String)] = [
            ("Top 10 URLs", { String($0.visibleURLs) }),
            ("URLs with clicks", { String($0.clickedURLs) }),
            ("URLs without clicks", { String($0.zeroClickURLs) }),
            ("Past Top 20", { String($0.noVisibilityURLs) }),
            ("No queries", { String($0.zeroQueryURLs) }),
            ("Top countries", { $0.topCountries.map { "\($0.code) \(Int(($0.share * 100).rounded()))%" }.joined(separator: " · ") })
        ]
        for (name, extract) in traffic {
            apiRows.append(JournalRow(label: name) { run in
                guard let summary = run.searchConsole else { return SearchConsoleAuth.shared.isConnected ? pendingStatus(run) : "Not connected" }
                return summary.traffic.map(extract) ?? "—"
            })
        }
        // A project journal is a historical summary, not a second Overview.
        // Keep only property-wide scalar figures here. Page, country and device
        // breakdowns can contain dozens of rows and belong exclusively in
        // Overview, where they are actionable and can be explored safely.
        let projectAggregateGroups: Set<String> = [
            "Crawl stats",
            "Performance insights · 28 days",
            "Search analytics · 28 days",
            "AI search · 28 days"
        ]
        let allPropertyMetrics = runs.flatMap {
            $0.searchConsole?.propertyReports?.isCurrent == true ? ($0.searchConsole?.propertyReports?.metrics ?? []) : []
        }
        let hasPropertyReports = !allPropertyMetrics.isEmpty
        let propertyMetrics = Array(Set(allPropertyMetrics
            .filter { projectAggregateGroups.contains($0.group) }))
            .sorted { ($0.group, $0.label) < ($1.group, $1.label) }
        var propertyRows = propertyMetrics.map { metric in
            JournalRow(label: "\(metric.group) · \(metric.label)") { run in
                guard run.searchConsole?.propertyReports?.isCurrent == true else { return "—" }
                return run.searchConsole?.propertyReports?.metrics.first { $0.group == metric.group && $0.label == metric.label }?.value ?? "—"
            }
        }
        if hasPropertyReports {
            // Counts are useful trend indicators in a project, without leaking a
            // long list of individual URLs into its journal.
            propertyRows.append(JournalRow(label: "AI search · pages with impressions") { run in
                guard run.searchConsole?.propertyReports?.isCurrent == true else { return "—" }
                return String(run.searchConsole?.propertyReports?.metrics.filter { $0.group == "AI search · page" }.count ?? 0)
            })
            propertyRows.append(JournalRow(label: "AI search · countries captured") { run in
                guard run.searchConsole?.propertyReports?.isCurrent == true else { return "—" }
                return String(run.searchConsole?.propertyReports?.metrics.filter {
                    $0.group == "AI search · country" && !$0.label.localizedCaseInsensitiveContains("http")
                }.count ?? 0)
            })
            propertyRows.append(JournalRow(label: "AI search · devices captured") { run in
                guard run.searchConsole?.propertyReports?.isCurrent == true else { return "—" }
                return String(run.searchConsole?.propertyReports?.metrics.filter {
                    $0.group == "AI search · device" && ["desktop", "mobile", "tablet", "десктоп", "мобильные", "планшеты"].contains($0.label.lowercased())
                }.count ?? 0)
            })
        }
        var backlinkRows: [JournalRow] = []
        if runs.contains(where: { $0.backlinks != nil }) {
            let backlinkMetrics: [(String, (JournalBacklinkSummary) -> String)] = [
                ("Backlinks · Domain Rank", { String($0.domainRank) }),
                ("Backlinks · total", { String($0.backlinks) }),
                ("Backlinks · referring domains", { String($0.referringDomains) }),
                ("Backlinks · broken", { String($0.brokenBacklinks) }),
                ("Backlinks · spam score", { String($0.spamScore) }),
                ("Backlinks · enriched URLs", { "\($0.enrichedURLs) / \($0.totalURLs)" })
            ]
            for (name, extract) in backlinkMetrics { backlinkRows.append(JournalRow(label: name) { run in run.backlinks.map(extract) ?? "—" }) }
            let providerMetrics: [(String, (JournalBacklinkSummary) -> Int?)] = [
                ("Google Search Console", { $0.googleSearchConsoleLinks }),
                ("Ubersuggest", { $0.ubersuggestLinks }),
                ("Ahrefs", { $0.ahrefsLinks }),
                ("DataForSEO", { $0.dataForSEOLinks })
            ]
            for (name, extract) in providerMetrics {
                backlinkRows.append(JournalRow(label: "Backlinks · \(name) links") { run in
                    run.backlinks.flatMap(extract).map(String.init) ?? "—"
                })
            }
            let hasDetails = runs.contains { ($0.backlinks?.detailedLinks ?? 0) > 0 }
            if hasDetails {
                let detailMetrics: [(String, (JournalBacklinkSummary) -> Int)] = [
                    ("Links to internal pages", { $0.internalPageLinks }),
                    ("Links to homepage", { $0.homepageLinks }),
                    ("Profiles", { $0.profileLinks }),
                    ("Forums / crowd", { $0.forumLinks }),
                    ("Articles", { $0.articleLinks }),
                    ("Not classified", { $0.unknownLinks }),
                    ("Hreflang links from related sites", { $0.hreflangLinks }),
                    ("Spam", { $0.spamLinks }),
                    ("Quality", { $0.qualityLinks }),
                    ("Active", { $0.activeLinks }),
                    ("Broken", { $0.brokenLinks }),
                    ("Lost", { $0.lostLinks })
                ]
                for (name, extract) in detailMetrics {
                    backlinkRows.append(JournalRow(label: "Backlinks · \(name)") { run in
                        guard let summary = run.backlinks, summary.detailedLinks > 0 else { return "—" }
                        return String(extract(summary))
                    })
                }
            }
        }
        var sections: [JournalSection] = []
        if !technicalRows.isEmpty { sections.append(JournalSection(title: "Technical crawl", subtitle: "Issues detected by the SEO crawl.", rows: technicalRows)) }
        if !performanceRows.isEmpty { sections.append(JournalSection(title: "PageSpeed", subtitle: "Google PageSpeed measurements.", rows: performanceRows)) }
        if !backlinkRows.isEmpty { sections.append(JournalSection(title: "Backlinks", subtitle: "Link profile changes and risk signals.", rows: backlinkRows)) }
        // The two console sources intentionally sit last. They have different
        // scopes, so this prevents duplicated Chrome-derived findings from
        // looking like separate errors.
        sections.append(JournalSection(title: "Google Search Console API", subtitle: "URL Inspection and Search Analytics API data.", rows: apiRows))
        sections.append(JournalSection(title: "Live Chrome Parsing GSC", subtitle: "Property-wide reports read from the signed-in Chrome profile.", rows: liveChromeRows))
        if !propertyRows.isEmpty {
            sections.append(JournalSection(title: "Live Chrome Parsing GSC · Aggregates", subtitle: "Only property-wide totals for crawl, performance and AI Search. Individual pages, countries and devices are shown in Overview.", rows: propertyRows))
        }
        if runs.contains(where: { $0.aiSearch != nil }) {
            let aiMetrics: [(String, (JournalAISearchMetrics) -> Int)] = [
                ("Pages assessed", { $0.assessedPages }),
                ("AI friendly", { $0.aiFriendlyPages }),
                ("Heavy for AI parsing", { $0.heavyPages }),
                ("Very heavy for AI parsing", { $0.veryHeavyPages }),
                ("Large HTML / code", { $0.largeHTMLPages }),
                ("Large DOM", { $0.largeDOMPages }),
                ("Low content / HTML ratio", { $0.lowContentRatioPages }),
                ("Large inline JS, CSS or JSON", { $0.largeInlineDataPages }),
                ("Median HTML (KB)", { $0.medianHTMLKB }),
                ("Median HTML tokens", { $0.medianTokens }),
                ("Median DOM nodes", { $0.medianDOMNodes })
            ]
            let aiRows = aiMetrics.map { name, extract in
                JournalRow(label: name) { run in run.aiSearch.map { String(extract($0)) } ?? "—" }
            }
            sections.append(JournalSection(title: "AI Search readiness", subtitle: "Local crawl measurements for AI and LLM parsing; not a GSC metric.", rows: aiRows))
        }
        return sections
    }
}

struct ContentView: View {
    @StateObject private var model = CrawlViewModel()
    @EnvironmentObject private var licence: LicenseManager
    @State private var tab = 0
    @State private var showSettings = false
    @State private var showScenarios = false
    @AppStorage("seo-text-analysis-enabled") private var seoTextAnalysisEnabled = false
    @StateObject private var scenarios = ScenarioStore()
    @StateObject private var projectJournal = ProjectJournalStore.shared
    @StateObject private var aiSearchProjects = AISearchProjectStore.shared
    @StateObject private var seoTextAnalyses = SEOTextAnalysisStore.shared
    var body: some View {
        VStack(spacing: 0) {
            controlBar
            Divider()
            TabView(selection: $tab) {
                OverviewView(model: model, showURLs: { tab = 2 }).tabItem { Label("Overview", systemImage: "chart.bar.xaxis") }.tag(0)
                IssuesView(model: model, switchToURLs: { tab = 2 }).tabItem { Label("Issues", systemImage: "exclamationmark.triangle") }.tag(1)
                URLsView(model: model).tabItem { Label("URLs", systemImage: "list.bullet.rectangle") }.tag(2)
                BacklinksView(model: model).tabItem { Label("Backlinks", systemImage: "link") }.tag(3)
                AuditView(model: model).tabItem { Label("Audit", systemImage: "checklist") }.tag(4)
                ProjectJournalView(model: model, journal: projectJournal, aiProjects: aiSearchProjects, embedded: true)
                    .tabItem { Label("Projects AI + Memory", systemImage: "folder.badge.gearshape") }.tag(5)
                if seoTextAnalysisEnabled {
                    SEOTextAnalysisView(store: seoTextAnalyses)
                        .tabItem { Label("SEO TXT", systemImage: "text.book.closed") }.tag(7)
                }
            }.padding(.horizontal, 12).padding(.top, 8)
            statusBar
        }
        .sheet(isPresented: $showSettings) { SettingsView(settings: $model.settings, localVision: $model.localVision) }
        .sheet(isPresented: $showScenarios) { ScenariosView(model: model, store: scenarios) }
        .task {
            model.licenseManager = licence
            if let pendingCommand = AutomationBridge.consumePendingCommand() {
                handleAutomationCommand(pendingCommand)
            }
            // macOS may suspend an app that is not running, therefore scheduled
            // checks start as soon as ShareSpider is opened. One batch at a time
            // prevents separate projects from competing for the crawler.
            if let due = scenarios.due().first {
                model.runBatch(urlStrings: due.urls, kind: due.reportKind, severity: due.severity, outputDirectory: URL(fileURLWithPath: due.outputDirectory))
                scenarios.markStarted(due.id)
            } else if let project = projectJournal.dueRegularProjects().first {
                model.start(project: project)
                projectJournal.markRegularRun(project.id)
            }
            // MCP commands are also kept in a local file queue. Polling it makes
            // cold-start delivery reliable even when macOS sends the URL before
            // SwiftUI has attached its onOpenURL handler.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if let pendingCommand = AutomationBridge.consumePendingCommand() {
                    handleAutomationCommand(pendingCommand)
                }
            }
        }
        .onOpenURL { url in
            if url.scheme == "sharespider", url.host == "projects", url.path == "/import", let payload = AutomationBridge.consumePendingProjectImport() {
                _ = projectJournal.importProjects(from: payload)
            } else {
                _ = AutomationBridge.consumePendingCommand()
                handleAutomationCommand(url)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 12) {
                    WebdeloStudioLogo()
                    Divider().frame(height: 30)
                    BrandLogo(width: 220, height: 42)
                }
            }
        }
    }

    /// Handles URL commands that are owned by locally persisted analysis
    /// stores. Crawl commands stay in CrawlViewModel; analysis commands can be
    /// queued even when their tab has not yet been opened.
    private func handleAutomationCommand(_ url: URL) {
        guard url.scheme == "sharespider" else { model.handleLaunchURL(url); return }
        switch url.host {
        case "seo-text":
            seoTextAnalysisEnabled = true
            tab = 7
            Task { await SEOTextAutomation.runPendingTask() }
        case "ai-monitor":
            AISearchModeSettings.enabled = true
            tab = 5
            Task { await AISearchAutomation.runPendingTask() }
        default:
            model.handleLaunchURL(url)
        }
    }

    private var controlBar: some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                Picker("Mode", selection: $model.mode) { ForEach(CrawlMode.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).frame(width: 160)
                if model.mode == .spider {
                    TextField("Start URL", text: $model.startText).textFieldStyle(.roundedBorder).frame(minWidth: 360)
                } else {
                    Text("List mode uses the URL list below.").foregroundStyle(.secondary)
                    Button("Import TXT / CSV") { model.importList() }
                }
                Button { model.start() } label: { Label(model.licenseCheckRunning ? "Checking licence…" : (model.state == .paused ? "Resume" : "Start"), systemImage: "play.fill") }.buttonStyle(.borderedProminent).disabled(model.state == .crawling || model.backlinkProfileAnalysisRunning || model.licenseCheckRunning)
                Button { model.pause() } label: { Label("Pause", systemImage: "pause.fill") }.disabled(model.state != .crawling)
                Button { model.stop() } label: { Label("Stop", systemImage: "stop.fill") }.disabled(model.state != .crawling && model.state != .paused)
                Button { model.clear() } label: { Label("Clear", systemImage: "trash") }
                Button { showScenarios = true } label: { Label("Scenarios", systemImage: "rectangle.3.group") }
                Menu { ForEach(ExportScope.allCases) { scope in Button(scope.rawValue) { model.export(scope) } } } label: { Label("Export", systemImage: "square.and.arrow.up") }
                Button { showSettings = true } label: { Image(systemName: "gearshape") }.help("Crawl settings")
            }
            if model.batchRunning, let batch = model.batchProgress {
                HStack(spacing: 9) {
                    ProgressView(value: Double(batch.completed), total: Double(max(1, batch.total))).progressViewStyle(.linear).frame(minWidth: 180, maxWidth: 260)
                    Text("Batch \(batch.completed + 1) of \(batch.total): \(batch.currentSite) · \(Int(batch.currentSiteProgress * 100))%").font(.caption.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    ScrollView(.horizontal, showsIndicators: true) {
                        HStack(spacing: 6) {
                            ForEach(batch.pendingSites, id: \.self) { site in
                                Text(site).font(.caption).lineLimit(1).padding(.horizontal, 8).padding(.vertical, 4).background(site == batch.currentSite ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.10)).clipShape(Capsule())
                            }
                        }
                    }.frame(maxWidth: .infinity)
                }
            } else if model.state == .crawling || model.state == .paused || model.state == .finished {
                HStack(spacing: 9) {
                    ProgressView(value: model.crawlProgress).progressViewStyle(.linear).frame(minWidth: 260, maxWidth: .infinity)
                    Text(model.crawlProgressLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            // Site-wide Chrome reports and URL Inspection are independent from
            if model.state == .crawling || model.state == .finished {
                HStack {
                    Text("HTTP: \(model.stageProgress.htmlCompleted) · queued \(model.queued) · \(model.stageProgress.htmlFinished ? "complete" : "running")")
                    Spacer()
                    Text("Page Weight: \(model.stageProgress.weightCompleted) / \(model.stageProgress.weightTotal) · active \(model.stageProgress.weightActive) · partial \(model.stageProgress.weightPartial)")
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                ProgressView(value: Double(model.stageProgress.weightCompleted), total: Double(max(1, model.stageProgress.weightTotal))).tint(.orange)
                if model.stageProgress.cdpQueued > 0 || model.stageProgress.cdpPrimary > 0 || model.stageProgress.crawlerThrottle > 0 || model.stageProgress.transportMode != "normal HTTP" {
                    HStack {
                        Text("Transport: \(model.stageProgress.transportMode) · Chrome fallback \(model.stageProgress.cdpCompleted) / \(model.stageProgress.cdpQueued) · verified \(model.stageProgress.cdpVerified) · CDP primary \(model.stageProgress.cdpPrimary)")
                        Spacer()
                        if model.stageProgress.crawlerThrottle > 0 { Text("temporary delay \(model.stageProgress.crawlerThrottle) ms") }
                    }.font(.caption.monospacedDigit()).foregroundStyle(.orange)
                }
            }
            // crawling. Keep each status below the crawl bar so a completed
            // crawl is never mistaken for a completed Google import.
            if model.gscChromeSyncRunning {
                HStack(spacing: 9) {
                    ProgressView(value: Double(model.gscChromeProgress), total: Double(max(1, model.gscChromeTotal)))
                        .progressViewStyle(.linear)
                        .tint(.blue)
                        .frame(minWidth: 260, maxWidth: .infinity)
                    Text(model.gscChromeStage)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if model.searchConsoleRunning {
                HStack(spacing: 9) {
                    ProgressView(value: Double(model.searchConsoleProgress), total: Double(max(1, model.searchConsoleTotal)))
                        .progressViewStyle(.linear)
                        .tint(.orange)
                        .frame(minWidth: 260, maxWidth: .infinity)
                    Text("Google Search Console · URL Inspection: \(model.searchConsoleProgress) / \(model.searchConsoleTotal) canonical HTML URLs")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if model.backlinkRunning {
                HStack(spacing: 9) {
                    ProgressView(value: Double(model.backlinkProgress), total: Double(max(1, model.backlinkTotal)))
                        .progressViewStyle(.linear)
                        .tint(.purple)
                        .frame(minWidth: 260, maxWidth: .infinity)
                    Text("Backlinks · \(model.backlinkProgress) / \(model.backlinkTotal) · \(model.backlinkMessage)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Button("Stop") { model.stopBacklinkAnalysis() }.controlSize(.small)
                }
            }
        }.padding(12)
    }
    private var statusBar: some View {
        VStack(spacing: 6) {
            Divider(); HStack { Label(model.state.label, systemImage: model.state == .crawling ? "antenna.radiowaves.left.and.right" : "circle").foregroundStyle(model.state == .crawling ? .green : .secondary); Spacer(); Text("Processed: \(model.records.count)"); Text("Queued: \(model.queued)"); Text(model.speed); Text("Errors: \(model.errors)").foregroundStyle(model.errors > 0 ? .red : .secondary); ProgressView(value: model.progress).frame(width: 150) }.font(.caption).padding(.horizontal, 14).padding(.bottom, 8)
        }
    }
}

struct OverviewView: View {
    @ObservedObject var model: CrawlViewModel
    var showURLs: () -> Void
    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                Group {
                    if let metric = model.overviewSelectionName {
                        AffectedURLsView(model: model, metric: metric, showURLs: showURLs)
                    } else {
                        ContentUnavailableView("Select a metric", systemImage: "cursorarrow.click", description: Text("Affected URLs will appear here."))
                    }
                }
                .frame(width: proxy.size.width * 0.6 - 1, alignment: .leading)
                .padding(.trailing, 10)
                Divider()
                overviewTree.frame(width: proxy.size.width * 0.4, alignment: .leading)
            }
        }
    }

    private var overviewTree: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Metric").fontWeight(.semibold)
                Spacer()
                Text("URLs").fontWeight(.semibold).frame(width: 80, alignment: .trailing)
                Text("% of Total").fontWeight(.semibold).frame(width: 100, alignment: .trailing)
            }
            .padding(.horizontal, 8).padding(.vertical, 8).background(.quaternary.opacity(0.45))
            List {
                ForEach(flatten(model.overview)) { entry in
                    let item = entry.item
                    HStack {
                        if entry.level > 0 { Color.clear.frame(width: CGFloat(entry.level * 12)) }
                        Image(systemName: item.children.isEmpty ? "circle.fill" : "chevron.down").font(.caption2).foregroundStyle(item.children.isEmpty ? .clear : .secondary)
                        Text(item.name)
                            .font(item.children.isEmpty ? .body : .body.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                        Text(item.valueText ?? "\(item.count)").monospacedDigit().frame(width: 80, alignment: .trailing)
                        Text(item.valueText == nil ? (item.denominator == 0 ? "0%" : String(format: "%.2f%%", Double(item.count) / Double(item.denominator) * 100)) : "").monospacedDigit().frame(width: 100, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { model.selectOverview(item, section: entry.section) }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }
    private struct Entry: Identifiable { let item: OverviewItem; let level: Int; let section: String?; var id: UUID { item.id } }
    private func flatten(_ items: [OverviewItem], level: Int = 0, section: String? = nil) -> [Entry] {
        items.flatMap { item in
            let currentSection = level == 0 ? item.name : section
            return [Entry(item: item, level: level, section: currentSection)] + flatten(item.children, level: level + 1, section: currentSection)
        }
    }
}

struct AffectedURLsView: View {
    @ObservedObject var model: CrawlViewModel
    let metric: String
    var showURLs: () -> Void
    private var records: [CrawlRecord] { model.records.filter { model.overviewSelectionIDs.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Affected URLs").font(.title3.weight(.semibold))
                    Text(metric).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { model.clearOverviewSelection() } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Close affected URLs")
            }
            if let kind = model.backlinkDrilldownKind {
                BacklinkDrilldownList(model: model, kind: kind)
            } else if !model.overviewSelectionImageItems.isEmpty {
                Text("\(model.overviewSelectionImageItems.count) image URL\(model.overviewSelectionImageItems.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                AffectedImageList(items: model.overviewSelectionImageItems, exportName: "\(metric.replacingOccurrences(of: "/", with: "-"))-Images", site: model.startText)
            } else if !model.overviewSelectionExternalURLs.isEmpty {
                Text("\(model.overviewSelectionExternalURLs.count) URL\(model.overviewSelectionExternalURLs.count == 1 ? "" : "s") supplied by the selected report")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                GSCReportedURLList(urls: model.overviewSelectionExternalURLs, crawled: model.records, exportName: "\(metric.replacingOccurrences(of: "/", with: "-"))-GSC-URLs", site: model.startText)
            } else {
                Text("\(records.count) URL\(records.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                if records.isEmpty && metric.hasPrefix("GSC") {
                    ContentUnavailableView(
                        "Google reported an aggregate count",
                        systemImage: "chart.bar",
                        description: Text("Google supplied the category total but did not provide individual URLs in this report. The existing crawl data is not replaced.")
                    )
                } else {
                    AffectedCrawlRecordList(records: records, allRecords: model.records, metric: metric, overviewSection: model.overviewSelectionSection, exportName: "\(metric.replacingOccurrences(of: "/", with: "-"))-URLs", site: model.startText)
                    Button("Open filtered table in URLs") { showURLs() }.buttonStyle(.borderedProminent).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .padding(.trailing, 8)
    }
}

/// Image diagnostics are grouped by the image address. The affected pages stay
/// available beneath each image without making a page URL look like the issue.
private struct AffectedImageList: View {
    let items: [OverviewImageItem]
    let exportName: String
    let site: String
    @State private var selection = Set<String>()
    @State private var expandedSources = Set<String>()

    private var selected: [OverviewImageItem] { items.filter { selection.contains($0.id) } }
    private var exportRows: [[String]] {
        items.map { [$0.imageURL, $0.pageURLs.map(\.absoluteString).joined(separator: " | ")] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Button("Select all") { selection = Set(items.map(\.id)) }.disabled(items.isEmpty)
                Button("Copy selected") { URLListTransfer.copy(selected.map(\.imageURL)) }.disabled(selected.isEmpty)
                Button("Copy all") { URLListTransfer.copy(items.map(\.imageURL)) }.disabled(items.isEmpty)
                Button("Export all") { URLListTransfer.export(name: exportName, header: ["Image URL", "Found on pages"], rows: exportRows, site: site) }.disabled(items.isEmpty)
                Spacer()
                Text("\(selected.count) selected").font(.caption).foregroundStyle(.secondary)
            }
            List(items, selection: $selection) { item in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(item.imageURL).textSelection(.enabled).lineLimit(1)
                        Spacer()
                        if let url = URL(string: item.imageURL) { URLActions(url: url) }
                        Button {
                            if expandedSources.contains(item.id) { expandedSources.remove(item.id) }
                            else { expandedSources.insert(item.id) }
                        } label: {
                            Image(systemName: expandedSources.contains(item.id) ? "minus.circle" : "plus.circle")
                        }
                        .buttonStyle(.plain)
                        .help(expandedSources.contains(item.id) ? "Hide pages where this image is used" : "Show pages where this image is used")
                    }
                    if expandedSources.contains(item.id) {
                        FoundOnLinks(urls: item.pageURLs)
                    }
                }
                .padding(.vertical, 4)
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }
}

/// A compact, selectable table for one Overview metric. It intentionally
/// shows only pages attached to that metric, never the rest of the audit.
private struct AffectedCrawlRecordList: View {
    let records: [CrawlRecord]
    let allRecords: [CrawlRecord]
    let metric: String
    let overviewSection: String?
    let exportName: String
    let site: String
    @State private var selection = Set<CrawlRecord.ID>()
    @State private var expandedSources = Set<CrawlRecord.ID>()

    private var isH1Report: Bool { overviewSection == "H1" }
    private var displayedRecords: [CrawlRecord] {
        isH1Report ? records.sorted { lhs, rhs in
            let comparison = lhs.h1.localizedCaseInsensitiveCompare(rhs.h1)
            return comparison == .orderedSame ? lhs.url.absoluteString < rhs.url.absoluteString : comparison == .orderedAscending
        } : records
    }
    private var selectedRecords: [CrawlRecord] { displayedRecords.filter { selection.contains($0.id) } }
    private var exportRows: [[String]] {
        displayedRecords.map { record in
            [displayURL(for: record).absoluteString, redirectStatusText(for: record), record.title, record.h1, record.displayPageType]
        }
    }

    /// Metadata and markup findings belong to the page shown in the first
    /// column. Resource and link findings are different: the target URL alone
    /// does not say where an editor needs to replace an image or hyperlink.
    private var showsReferenceSources: Bool {
        let name = metric.lowercased()
        if ["title", "description", "canonical", "hreflang", "h1", "h2", "meta", "directives", "url", "content", "schema"].contains(where: name.contains) {
            return false
        }
        return ["response", "error", "redirect", "redirection", "external", "broken image", "heavy image", "mixed content", "resource"].contains(where: name.contains)
    }

    private var isRedirectMetric: Bool {
        let name = metric.lowercased()
        return name.contains("redirect") || name.contains("redirection")
    }

    private var isWordPressTechnicalHeadMetric: Bool {
        metric.localizedCaseInsensitiveContains("technical head")
    }

    private var isDuplicateContentMetric: Bool {
        metric.localizedCaseInsensitiveContains("duplicate content")
    }

    private func displayURL(for record: CrawlRecord) -> URL {
        isRedirectMetric ? (record.redirectSources.first ?? record.url) : record.url
    }

    private func redirectStatusText(for record: CrawlRecord) -> String {
        guard isRedirectMetric else { return record.statusText }
        var steps = record.redirectStatusCodes
        if steps.isEmpty, record.hasRedirect || !record.redirectChain.isEmpty {
            // Older saved runs did not retain individual redirect responses.
            // Their URL chain still tells us how many hops occurred, so never
            // collapse a double redirect back to a misleading final 200.
            steps = Array(repeating: 301, count: max(1, record.redirectChain.count - 1))
        }
        if let final = record.statusCode { steps.append(final) }
        return steps.isEmpty ? record.statusText : steps.map(String.init).joined(separator: " → ")
    }

    private func redirectDestinationText(for record: CrawlRecord) -> String {
        let chain = record.redirectChain
        if chain.count > 2 { return "Redirects to: \(chain.dropFirst().map(\.absoluteString).joined(separator: " → "))" }
        return "Redirects to: \(record.url.absoluteString)"
    }

    private func startsH1Group(_ record: CrawlRecord) -> Bool {
        guard isH1Report, let index = displayedRecords.firstIndex(where: { $0.id == record.id }) else { return false }
        return index == 0 || displayedRecords[index - 1].h1 != record.h1
    }

    private func duplicatePages(for record: CrawlRecord) -> [URL] {
        guard !record.contentFingerprint.isEmpty else { return [] }
        return allRecords
            .filter { $0.id != record.id && $0.contentFingerprint == record.contentFingerprint }
            .map(\.url)
            .sorted { $0.absoluteString < $1.absoluteString }
    }

    private func sourcePages(for record: CrawlRecord) -> [URL] {
        let candidates = Set(record.foundOnURLs.filter { $0 != record.url })
        guard isRedirectMetric, !record.redirectSources.isEmpty else {
            return candidates.sorted { $0.absoluteString < $1.absoluteString }
        }

        // A final URL can also be linked correctly elsewhere. For a redirect
        // finding, disclose only pages whose parsed href is the redirecting
        // address, never every page that links to the final destination.
        let redirectedAddresses = Set(record.redirectSources.map(\.absoluteString))
        return allRecords
            .filter { candidates.contains($0.url) }
            .filter { page in page.outgoingLinks.contains { redirectedAddresses.contains($0.url) } }
            .map(\.url)
            .sorted { $0.absoluteString < $1.absoluteString }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Button("Select all") { selection = Set(displayedRecords.map(\.id)) }.disabled(displayedRecords.isEmpty)
                Button("Copy selected") { URLListTransfer.copy(selectedRecords.map { displayURL(for: $0).absoluteString }) }.disabled(selectedRecords.isEmpty)
                Button("Copy all") { URLListTransfer.copy(displayedRecords.map { displayURL(for: $0).absoluteString }) }.disabled(displayedRecords.isEmpty)
                Button("Export all") { URLListTransfer.export(name: exportName, header: ["URL", "Redirect / status", "Title", "H1", "Page type"], rows: exportRows, site: site) }.disabled(displayedRecords.isEmpty)
                Spacer()
                Text("\(selectedRecords.count) selected").font(.caption).foregroundStyle(.secondary)
            }
            if isH1Report {
                Text("Grouped by H1 — identical headings are adjacent.").font(.caption).foregroundStyle(.secondary)
            }
            Table(displayedRecords, selection: $selection) {
                TableColumn("URL") { record in
                    let sources = sourcePages(for: record)
                    VStack(alignment: .leading, spacing: 4) {
                        if startsH1Group(record) {
                            Text(record.h1.isEmpty ? "H1 is missing" : "H1 group: \(record.h1)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.blue)
                                .lineLimit(1)
                        }
                        HStack {
                            Text(displayURL(for: record).absoluteString).lineLimit(1)
                            Spacer()
                            URLActions(url: displayURL(for: record))
                            if showsReferenceSources && !sources.isEmpty {
                                Button {
                                    if expandedSources.contains(record.id) { expandedSources.remove(record.id) }
                                    else { expandedSources.insert(record.id) }
                                } label: {
                                    Image(systemName: expandedSources.contains(record.id) ? "minus.circle" : "plus.circle")
                                }
                                .buttonStyle(.plain)
                                .help(expandedSources.contains(record.id) ? "Hide pages where this URL is used" : "Show pages where this URL is used")
                            }
                        }
                        if isRedirectMetric, !record.redirectSources.isEmpty {
                            Text(redirectDestinationText(for: record))
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        }
                        if isWordPressTechnicalHeadMetric {
                            ForEach(record.wordPressHeadFindings, id: \.self) { finding in
                                Text(finding)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .lineLimit(3)
                                    .textSelection(.enabled)
                            }
                        }
                        if isDuplicateContentMetric {
                            let matches = duplicatePages(for: record)
                            if !matches.isEmpty {
                                Text("Same extracted main content as: \(matches.map(\.absoluteString).joined(separator: ", "))")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .lineLimit(3)
                                    .textSelection(.enabled)
                            }
                        }
                        if showsReferenceSources && expandedSources.contains(record.id) {
                            FoundOnLinks(urls: sources)
                        }
                    }
                }.width(min: 280, ideal: 500)
                TableColumn(isRedirectMetric ? "Redirect chain" : "Status") { Text(redirectStatusText(for: $0)) }.width(isRedirectMetric ? 115 : 60)
                TableColumn("Title") { Text($0.title).lineLimit(1) }.width(min: 120, ideal: 220)
                TableColumn("H1") { Text($0.h1.isEmpty ? "—" : $0.h1).lineLimit(2) }.width(min: 160, ideal: 250)
                TableColumn("Type") { Text($0.displayPageType).lineLimit(1) }.width(105)
            }
        }
    }
}

private struct BacklinkDrilldownList: View {
    @ObservedObject var model: CrawlViewModel
    let kind: BacklinkDrilldownKind
    /// DataForSEO can return a very large backlink profile.  Rendering every
    /// row in one SwiftUI lazy stack eventually exhausts AttributeGraph on
    /// macOS, even when most rows are off-screen. Keep this drilldown compact;
    /// the full dataset remains available in Backlinks and exports.
    private let displayLimit = 250
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.backlinkDrilldownRunning { ProgressView("Loading (kind.title.lowercased()) from DataForSEO…") }
            Text(kind == .referringDomains ? "Top 100 referring domains" : "Top 100 discovered backlinks")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if kind == .referringDomains {
                        ForEach(model.referringDomainDetails.prefix(displayLimit)) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(item.domain).font(.body.weight(.semibold)); Spacer(); Text("Rank (item.rank)").monospacedDigit(); Text("Spam (item.spamScore)").monospacedDigit().foregroundStyle(item.spamScore >= 50 ? .red : .secondary) }
                                Text("\(item.backlinks) backlinks · \(item.referringPages) referring pages · first seen \(item.firstSeen)").font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 7); Divider()
                        }
                    } else {
                        ForEach(model.backlinkSourceDetails.prefix(displayLimit)) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack { Text(item.sourceDomain.isEmpty ? item.sourceURL : item.sourceDomain).font(.body.weight(.semibold)).lineLimit(1); Spacer(); Text("Domain Rank (item.domainRank)").monospacedDigit() }
                                HStack { Text(item.sourceURL).font(.caption).lineLimit(1); if let url = URL(string: item.sourceURL) { URLActions(url: url) } }
                                Text("→ \(item.targetURL)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Text("\(item.dofollow ? "Dofollow" : "Nofollow") · page rank \(item.pageRank)\(item.anchor.isEmpty ? "" : " · anchor: \(item.anchor)")").font(.caption).foregroundStyle(item.broken ? .red : .secondary).lineLimit(2)
                            }.padding(.vertical, 7); Divider()
                        }
                    }
                }
            }
            if kind == .backlinks && model.backlinkSourceDetails.count > displayLimit {
                Text("Showing the first \(displayLimit) of \(model.backlinkSourceDetails.count) backlinks. Open Backlinks to browse them in pages.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !model.backlinkMessage.isEmpty { Text(model.backlinkMessage).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct IssuesView: View {
    @ObservedObject var model: CrawlViewModel
    var switchToURLs: () -> Void
    @State private var selectedIssueID: Issue.ID?
    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                Group {
                    if let issue = model.issueSelection { IssueURLsView(model: model, issue: issue) }
                    else { ContentUnavailableView("Select an issue", systemImage: "cursorarrow.click", description: Text("Affected URLs will appear here.")) }
                }
                .frame(width: proxy.size.width * 0.6 - 1, alignment: .leading)
                .padding(.trailing, 10)
                Divider()
                issueTable.frame(width: proxy.size.width * 0.4, alignment: .leading)
            }
        }
    }
    private var issueTable: some View {
        VStack(alignment: .leading) {
            Text("Issues").font(.title2.weight(.semibold))
            Table(model.issues, selection: $selectedIssueID) {
                TableColumn("Issue Name") { Text($0.name) }
                TableColumn("Type") { Text($0.type) }
                TableColumn("Priority") { Text($0.priority).foregroundStyle($0.priority == "High" ? .red : $0.priority == "Medium" ? .orange : .secondary) }
                TableColumn("URLs") { Text("\($0.count)") }.width(60)
                TableColumn("% of Total") { Text(model.records.isEmpty ? "0%" : String(format: "%.1f%%", Double($0.count) / Double(model.records.count) * 100)) }.width(100)
            }
            .onChange(of: selectedIssueID) { _, id in
                guard let id, let issue = model.issues.first(where: { $0.id == id }) else { return }
                model.selectIssue(issue)
            }
            .contextMenu(forSelectionType: Issue.ID.self) { _ in Button("Show affected URLs") { switchToURLs() } }
        }
    }
}

struct IssueURLsView: View {
    @ObservedObject var model: CrawlViewModel; let issue: Issue
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Affected URLs").font(.title3.weight(.semibold))
                    Text(issue.name).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button { model.clearIssueSelection() } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
            }
            if !issue.externalURLs.isEmpty {
                GSCReportedURLList(urls: issue.externalURLs, crawled: model.records, exportName: "\(issue.name.replacingOccurrences(of: "/", with: "-"))-GSC-URLs", site: model.startText)
            } else if issue.reportedCount != nil {
                ContentUnavailableView(
                    "Google reported \(issue.count) URL\(issue.count == 1 ? "" : "s"), without an address list",
                    systemImage: "list.bullet.clipboard",
                    description: Text("The imported Search Console category contains an aggregate count only. It cannot be matched to crawl URLs without Google’s affected-URL export."))
                Button(model.gscChromePageIndexingSyncRunning ? "Syncing GSC Page Indexing…" : "Retry GSC Page Indexing export") {
                    model.syncGSCPageIndexingThroughChrome()
                }
                .disabled(model.gscChromePageIndexingSyncRunning || model.state == .crawling || model.state == .paused)
            } else {
                ProblemExampleList(problemName: issue.name, records: model.records.filter { issue.urlIDs.contains($0.id) })
            }
        }
        .padding(.trailing, 8)
    }
}

/// URLs exported by the Page Indexing report can include URLs that this crawl
/// never discovered. Show them verbatim and add the current crawl state where
/// it is available, so a stale Google report (GSC 404 vs current 200) is clear.
struct GSCReportedURLList: View {
    let urls: [String]
    let crawled: [CrawlRecord]
    let exportName: String
    let site: String
    @State private var selection = Set<String>()
    private func record(_ value: String) -> CrawlRecord? { crawled.first { $0.url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == value.trimmingCharacters(in: CharacterSet(charactersIn: "/")) } }
    private var selectedURLs: [String] { urls.filter { selection.contains($0) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Button("Select all") { selection = Set(urls) }.disabled(urls.isEmpty)
                Button("Copy selected") { URLListTransfer.copy(selectedURLs) }.disabled(selectedURLs.isEmpty)
                Button("Copy all") { URLListTransfer.copy(urls) }.disabled(urls.isEmpty)
                Button("Export all") {
                    URLListTransfer.export(
                        name: exportName,
                        header: ["URL", "Current status", "Title", "Page type"],
                        rows: urls.map { value in
                            let current = record(value)
                            return [value, current?.statusText ?? "Not found in current crawl", current?.title ?? "", current?.displayPageType ?? ""]
                        },
                        site: site
                    )
                }.disabled(urls.isEmpty)
                Spacer()
                Text("\(selectedURLs.count) selected").font(.caption).foregroundStyle(.secondary)
            }
            List(selection: $selection) {
            ForEach(urls, id: \.self) { value in
                VStack(alignment: .leading, spacing: 3) {
                    HStack { Text(value).lineLimit(2).textSelection(.enabled); Spacer(); if let url = URL(string: value) { URLActions(url: url) } }
                    if let current = record(value) {
                        Text("ShareSpider now: \(current.statusText) · \(current.indexability) · source: \(current.transportLabel)\(current.canonical.isEmpty ? "" : " · canonical: \(current.canonical)")")
                            .font(.caption).foregroundStyle((current.statusCode ?? 0) / 100 == 2 ? .green : .orange).lineLimit(2)
                    } else { Text("Not found in the current crawl.").font(.caption).foregroundStyle(.secondary) }
                }
            }
            }
        }
    }
}

struct ProblemExampleList: View {
    let problemName: String
    let records: [CrawlRecord]
    /// Each affected URL can disclose the pages that point to it. Keeping this
    /// collapsed avoids an individual result consuming the whole left panel.
    @State private var expandedFoundOn = Set<UUID>()
    private var isTitleProblem: Bool { problemName.localizedCaseInsensitiveContains("title") }
    private var isImageAltProblem: Bool { problemName == "Images without alt text" || problemName == "Missing Alt Text" }
    private var isEmbeddedImageProblem: Bool { isImageAltProblem || problemName == "Images over 100 KB" || problemName == "Over 100 KB" }
    private var isImageResourceProblem: Bool { problemName == "Broken image resources" || problemName == "Heavy image resources" || problemName == "Broken Image Resources" || problemName == "Heavy Image Resources" }
    private var isRedirectProblem: Bool { problemName.localizedCaseInsensitiveContains("redirect") }
    private var isDuplicateContentProblem: Bool { problemName.localizedCaseInsensitiveContains("duplicate content") }
    private var isWordPressTechnicalHeadProblem: Bool { problemName.localizedCaseInsensitiveContains("technical head") }
    private var isPageMetricsProblem: Bool { problemName.localizedCaseInsensitiveContains("page weight") || problemName.localizedCaseInsensitiveContains("ai:") }
    private var isSchemaProblem: Bool { problemName.localizedCaseInsensitiveContains("schema") || problemName.localizedCaseInsensitiveContains("structured data") || ["Organization / Business", "BreadcrumbList", "Product", "Review", "FAQPage", "WebSite", "WebPage", "Service", "Person", "VideoObject", "Event", "JobPosting"].contains(problemName) }
    var body: some View {
        List {
            if isEmbeddedImageProblem {
                ForEach(Array(records.flatMap { page in page.images.filter { isImageAltProblem ? $0.alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : $0.size > 100_000 }.map { (page, $0) } }.prefix(10)), id: \.1.url) { page, image in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(page.url.absoluteString).font(.caption).foregroundStyle(.secondary).textSelection(.enabled); Spacer(); URLActions(url: page.url) }
                        HStack { Text(image.url).lineLimit(2).textSelection(.enabled); Spacer(); if let imageURL = URL(string: image.url) { URLActions(url: imageURL) } }
                        Text(isImageAltProblem ? "Image without alt attribute" : "Image size: \(ByteCountFormatter.string(fromByteCount: Int64(image.size), countStyle: .file))").font(.caption).foregroundStyle(.orange)
                    }.contextMenu { Button("Open image") { if let url = URL(string: image.url) { NSWorkspace.shared.open(url) } }; Button("Open page") { NSWorkspace.shared.open(page.url) } }
                }
            } else {
                ForEach(records) { record in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(record.url.absoluteString).lineLimit(2).textSelection(.enabled)
                            Spacer()
                            URLActions(url: record.url)
                            if !isWordPressTechnicalHeadProblem && !isDuplicateContentProblem && !record.foundOnURLs.isEmpty {
                                Button {
                                    if expandedFoundOn.contains(record.id) { expandedFoundOn.remove(record.id) }
                                    else { expandedFoundOn.insert(record.id) }
                                } label: {
                                    Image(systemName: expandedFoundOn.contains(record.id) ? "minus.circle" : "plus.circle")
                                }
                                .buttonStyle(.plain)
                                .help(expandedFoundOn.contains(record.id) ? "Hide pages where this URL was found" : "Show pages where this URL was found")
                            }
                        }
                        if isSchemaProblem { Text(record.schemaTypes.isEmpty ? "JSON-LD schema not found" : "JSON-LD: \(record.schemaTypes.joined(separator: ", "))").lineLimit(3).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                        else if isDuplicateContentProblem {
                            let matches = records.filter { $0.id != record.id && !$0.contentFingerprint.isEmpty && $0.contentFingerprint == record.contentFingerprint }.map(\.url.absoluteString).sorted()
                            Text(matches.isEmpty ? "No matching page retained in this issue." : "Same extracted main content as: \(matches.joined(separator: ", "))")
                                .lineLimit(4).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                        }
                        else if isWordPressTechnicalHeadProblem { Text(record.wordPressHeadFindings.joined(separator: " · ")).lineLimit(4).font(.caption).foregroundStyle(.orange).textSelection(.enabled) }
                        else if isRedirectProblem, let source = record.redirectSources.first { Text("Redirect: \(source.absoluteString) → \(record.url.absoluteString)").lineLimit(3).font(.caption).foregroundStyle(.orange).textSelection(.enabled) }
                        else if isTitleProblem { Text(record.title.isEmpty ? "Title is missing" : record.title).lineLimit(3).textSelection(.enabled); Text("Title length: \(record.title.count) characters").font(.caption).foregroundStyle(.secondary) }
                        else if isImageResourceProblem { HStack(spacing: 8) { Text(record.statusText); Text(record.transportLabel); Text(record.contentType); if record.size > 0 { Text(ByteCountFormatter.string(fromByteCount: Int64(record.size), countStyle: .file)) } }.font(.caption).foregroundStyle(record.statusCode.map { $0 >= 400 } == true ? .red : .secondary) }
                        else if isPageMetricsProblem { PageMetricsCompactLine(record: record) }
                        else { HStack(spacing: 8) { Text(record.statusText); Text(record.transportLabel).foregroundStyle(record.transportUsed == "cdp" ? .blue : .secondary); if !record.title.isEmpty { Text(record.title).lineLimit(1) } }.font(.caption).foregroundStyle(.secondary) }
                        if !isPageMetricsProblem && !isWordPressTechnicalHeadProblem && !isDuplicateContentProblem && expandedFoundOn.contains(record.id) { FoundOnLinks(urls: record.foundOnURLs) }
                    }.contextMenu { Button("Open in browser") { NSWorkspace.shared.open(record.url) }; Button("Copy URL") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(record.url.absoluteString, forType: .string) } }
                }
            }
        }
    }
}

private struct PageMetricsCompactLine: View {
    let record: CrawlRecord
    private func size(_ value: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file) }
    var body: some View {
        if record.aiParsability != "AI Friendly" && record.aiParsability != "Not assessed" {
            Text("HTML \(size(record.htmlSize)) · recommended ≤ 600 KB · \(record.estimatedHTMLTokens / 1_000)K tokens, DOM \(record.domNodeCount), inline JS \(size(record.inlineJavaScriptSize)), JSON \(size(record.embeddedJSONSize)), content ratio \(Int(record.contentToHTMLRatio * 100))%")
                .font(.caption).foregroundStyle(.orange).lineLimit(2).textSelection(.enabled)
        } else {
            let transfer = record.transferredSize > 0 ? "Transferred \(size(record.transferredSize))\(record.contentEncoding.isEmpty ? "" : " (\(record.contentEncoding))") · " : ""
            Text("\(transfer)decoded HTML \(size(record.htmlSize)) · Images \(size(record.imageResourceSize)), JS \(size(record.javascriptResourceSize)), CSS \(size(record.cssResourceSize))")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
        }
    }
}

/// References are stored while crawling, so a broken target is paired with the
/// HTML page where the optimiser should replace or correct that link.
struct FoundOnLinks: View {
    let urls: [URL]
    @State private var showAll = false
    var body: some View {
        let displayedURLs = showAll ? urls : Array(urls.prefix(1))
        VStack(alignment: .leading, spacing: 2) {
            Text("Found on:").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(displayedURLs, id: \.absoluteString) { url in
                HStack(spacing: 5) { Text(url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled); URLActions(url: url) }
            }
            if urls.count > 1 {
                Button(showAll ? "Hide source links" : "Show all \(urls.count) source links") { showAll.toggle() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }.padding(.leading, 2)
    }
}

struct BacklinksView: View {
    @ObservedObject var model: CrawlViewModel
    @State private var donorFilter = "All donors"
    @State private var anchorFilter = "All anchors"
    @State private var linkFilter = "All links"
    @State private var statusFilter = "Active"
    @State private var sourcePage = 0
    @State private var ahrefsBackupLimit = 500

    /// Large link profiles are stored in full, but only one page is handed to
    /// SwiftUI at a time.  This avoids the AttributeGraph memory crash caused
    /// by a single LazyVStack receiving tens of thousands of dynamic children.
    private let sourcePageSize = 250

    private var crawlIsActive: Bool { model.state == .crawling || model.state == .paused }

    private var statusScopedLinks: [BacklinkSourceDetail] {
        switch statusFilter {
        case "Lost": return model.backlinkSourceDetails.filter(\.isLost)
        case "All records": return model.backlinkSourceDetails
        default: return model.backlinkSourceDetails.filter { !$0.isLost }
        }
    }
    private var activeLinks: [BacklinkSourceDetail] { model.backlinkSourceDetails.filter { !$0.isLost } }
    private var lostLinks: [BacklinkSourceDetail] { model.backlinkSourceDetails.filter(\.isLost) }
    private var activeDataForSEORanks: [String: Int] {
        model.backlinkSourceDetails.filter { !$0.isLost }.reduce(into: [:]) { values, item in
            let domain = GSCBacklinkImportService.normalizedDomain(item.sourceDomain)
            guard !domain.isEmpty else { return }
            values[domain] = max(values[domain] ?? 0, item.domainRank)
        }
    }
    private var activeDataForSEOTypes: [String: String] {
        let priority: [BacklinkClassifier.DonorType] = [.spam, .pbn, .web20, .catalog, .profile, .crowd, .article, .homepage, .redirect, .internationalNetwork, .unknown]
        let grouped = Dictionary(grouping: activeLinks) { GSCBacklinkImportService.normalizedDomain($0.sourceDomain) }
        return grouped.reduce(into: [:]) { values, entry in
            guard !entry.key.isEmpty else { return }
            let types = Set(entry.value.map { BacklinkClassifier.donorType(for: $0) })
            values[entry.key] = (priority.first { types.contains($0) } ?? .unknown).rawValue
        }
    }
    private func normalizedDomains(_ values: [String]) -> Set<String> {
        Set(values.map(GSCBacklinkImportService.normalizedDomain).filter { !$0.isEmpty })
    }
    private var ahrefsDomains: Set<String> { normalizedDomains(model.ahrefsBacklinkImport?.domains ?? []) }
    private var ubersuggestDomains: Set<String> { normalizedDomains(model.ubersuggestBacklinkImport?.domains ?? []) }
    private var gscDomains: Set<String> { normalizedDomains(model.gscBacklinkImport?.donors.map(\.sourceDomain) ?? []) }
    private var bingLinks: [BacklinkSourceDetail] { model.bingBacklinkImport?.links ?? [] }
    private var bingDomains: Set<String> { normalizedDomains(bingLinks.map(\.sourceDomain)) }
    private var ahrefsSpamDomains: Set<String> { normalizedDomains(model.ahrefsBacklinkImport?.spamDomains ?? []) }
    private var ubersuggestSpamDomains: Set<String> { normalizedDomains(model.ubersuggestBacklinkImport?.spamDomains ?? []) }
    private var ahrefsRatings: [String: Double] {
        (model.ahrefsBacklinkImport?.domainRatings ?? [:]).reduce(into: [:]) { values, entry in
            let domain = GSCBacklinkImportService.normalizedDomain(entry.key)
            guard !domain.isEmpty else { return }
            values[domain] = max(values[domain] ?? 0, entry.value)
        }
    }
    private var dataForSEOStats: BacklinkSourceStats { model.dataForSEOSourceStats }
    private var ahrefsStats: BacklinkSourceStats {
        model.ahrefsSourceStats.donors > 0
            ? model.ahrefsSourceStats
            : BacklinkSourceStats.domains(model.ahrefsBacklinkImport?.domains ?? [], links: model.ahrefsBacklinkImport?.linkCount, knownSpam: Set(model.ahrefsBacklinkImport?.spamDomains ?? []))
    }
    private var ubersuggestStats: BacklinkSourceStats {
        model.ubersuggestSourceStats.donors > 0
            ? model.ubersuggestSourceStats
            : BacklinkSourceStats.domains(model.ubersuggestBacklinkImport?.domains ?? [], links: model.ubersuggestBacklinkImport?.linkCount, knownSpam: Set(model.ubersuggestBacklinkImport?.spamDomains ?? []))
    }
    private var gscStats: BacklinkSourceStats {
        let donors = model.gscBacklinkImport?.donors ?? []
        return model.gscSourceStats.donors > 0
            ? model.gscSourceStats
            : BacklinkSourceStats.domains(donors.map(\.sourceDomain), links: donors.reduce(0) { $0 + max(1, $1.links) })
    }
    private var bingStats: BacklinkSourceStats {
        let links = model.bingBacklinkImport?.links ?? []
        return BacklinkSourceStats.domains(links.map(\.sourceDomain), links: links.count)
    }

    private var sources: [BacklinkSourceDetail] {
        statusScopedLinks.filter { item in
            let donorMatches = donorFilter == "All donors" || BacklinkClassifier.donorType(for: item).rawValue == donorFilter
            let anchorMatches = anchorFilter == "All anchors" || BacklinkClassifier.anchorType(for: item, target: model.startText).rawValue == anchorFilter
            let linkMatches: Bool
            switch linkFilter {
            case "Dofollow": linkMatches = item.dofollow
            case "Nofollow": linkMatches = !item.dofollow
            case "Broken": linkMatches = item.broken
            default: linkMatches = true
            }
            return donorMatches && anchorMatches && linkMatches
        }
    }

    /// The export deliberately follows the exact view filters. DataForSEO is
    /// page-level, while the other providers currently expose donor-domain
    /// evidence only; keeping that distinction in the file avoids inventing
    /// anchors or URLs that those providers have not supplied.
    private var filteredBacklinkExportRows: [[String]] {
        let ahrefs = model.ahrefsBacklinkImport
        let ahrefsDomains = Set((ahrefs?.domains ?? []).map(GSCBacklinkImportService.normalizedDomain))
        let ahrefsSpamDomains = Set((ahrefs?.spamDomains ?? []).map(GSCBacklinkImportService.normalizedDomain))
        let ubersuggestDomains = Set((model.ubersuggestBacklinkImport?.domains ?? []).map(GSCBacklinkImportService.normalizedDomain))
        let ubersuggestSpamDomains = Set((model.ubersuggestBacklinkImport?.spamDomains ?? []).map(GSCBacklinkImportService.normalizedDomain))
        let gscDonors = model.gscBacklinkImport?.donors ?? []
        let gscDomains = Set(gscDonors.map { GSCBacklinkImportService.normalizedDomain($0.sourceDomain) })
        let gscLinksByDomain = gscDonors.reduce(into: [String: Int]()) { result, donor in
            let domain = GSCBacklinkImportService.normalizedDomain(donor.sourceDomain)
            guard !domain.isEmpty else { return }
            result[domain, default: 0] += donor.links
        }

        return sources.map { item in
            let domain = GSCBacklinkImportService.normalizedDomain(item.sourceDomain)
            let inAhrefs = ahrefsDomains.contains(domain)
            let inUbersuggest = ubersuggestDomains.contains(domain)
            let inGSC = gscDomains.contains(domain)
            var providers = ["DataForSEO"]
            if inAhrefs { providers.append("Ahrefs") }
            if inUbersuggest { providers.append("Ubersuggest") }
            if inGSC { providers.append("Google Search Console") }

            return [
                item.isLost ? "Lost" : "Active",
                BacklinkClassifier.donorType(for: item).rawValue,
                BacklinkClassifier.evidence(for: item),
                BacklinkClassifier.anchorType(for: item, target: model.startText).rawValue,
                providers.joined(separator: " | "),
                item.sourceURL,
                domain,
                item.sourceTitle,
                item.sourceStatusCode == 0 ? "" : String(item.sourceStatusCode),
                item.targetURL,
                item.anchor,
                item.dofollow ? "Dofollow" : "Nofollow",
                item.linkType,
                item.semanticLocation,
                item.domainRank == 0 ? "" : String(item.domainRank),
                item.pageRank == 0 ? "" : String(item.pageRank),
                item.spamScore == 0 ? "" : String(item.spamScore),
                item.firstSeen,
                item.previousSeen,
                item.lastSeen,
                item.broken ? "Yes" : "No",
                item.relatedDomainZone ? "Yes" : "No",
                item.hreflangLinksToTarget ? "Yes" : "No",
                item.platformTypes.joined(separator: " | "),
                inAhrefs ? "Yes" : "No",
                ahrefs?.domainRatings[domain].map { String(format: "%.1f", $0) } ?? "",
                ahrefsSpamDomains.contains(domain) ? "Yes" : "No",
                inUbersuggest ? "Yes" : "No",
                ubersuggestSpamDomains.contains(domain) ? "Yes" : "No",
                inGSC ? "Yes" : "No",
                gscLinksByDomain[domain].map(String.init) ?? ""
            ]
        }
    }

    private func exportFilteredBacklinks() {
        let reportStatus = statusFilter.replacingOccurrences(of: " ", with: "-")
        URLListTransfer.export(
            name: "Backlinks-\(reportStatus)-Links",
            header: [
                "Record status", "Donor type", "Classification evidence", "Anchor type", "Providers reporting donor",
                "Source URL", "Source domain", "Source title", "Source HTTP status", "Target URL", "Anchor", "Link attribute",
                "Provider link type", "Link location", "DataForSEO domain rank", "DataForSEO page rank", "DataForSEO spam score",
                "First seen", "Previous seen", "Last seen", "Broken target", "Related domain zone", "hreflang link to target", "Platform types",
                "Ahrefs reported", "Ahrefs DR", "Ahrefs spam signal", "Ubersuggest reported", "Ubersuggest spam signal",
                "Google Search Console reported", "Google Search Console link count"
            ],
            rows: filteredBacklinkExportRows,
            site: model.startText
        )
    }
    private var sourcePageCount: Int { max(1, Int(ceil(Double(sources.count) / Double(sourcePageSize)))) }
    private var clampedSourcePage: Int { min(max(0, sourcePage), sourcePageCount - 1) }
    private var visibleSources: [BacklinkSourceDetail] {
        let start = clampedSourcePage * sourcePageSize
        return Array(sources.dropFirst(start).prefix(sourcePageSize))
    }

    private var donorCounts: [(String, Int)] {
        BacklinkClassifier.DonorType.allCases.map { type in
            (type.rawValue, statusScopedLinks.filter { BacklinkClassifier.donorType(for: $0) == type }.count)
        }.filter { $0.1 > 0 }
    }

    private var anchorCounts: [(String, Int)] {
        BacklinkClassifier.AnchorType.allCases.map { type in
            (type.rawValue, statusScopedLinks.filter { BacklinkClassifier.anchorType(for: $0, target: model.startText) == type }.count)
        }.filter { $0.1 > 0 }
    }

    private var yearlyHistory: [BacklinkYearSummary] {
        let grouped = Dictionary(grouping: model.backlinkHistory) { String($0.date.prefix(4)) }
        return grouped.compactMap { year, points in
            guard year.count == 4 else { return nil }
            let sorted = points.sorted { $0.date < $1.date }
            return BacklinkYearSummary(year: year, activeAtYearEnd: sorted.last?.backlinks ?? 0, gained: points.reduce(0) { $0 + $1.newBacklinks }, lost: points.reduce(0) { $0 + $1.lostBacklinks }, domainsAtYearEnd: sorted.last?.referringDomains ?? 0)
        }.sorted { $0.year > $1.year }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Backlink Intelligence").font(.title2.weight(.semibold))
                    Text("Donor pages, anchors and practical donor-type classification.").foregroundStyle(.secondary)
                }
                Spacer()
                Button(model.backlinkProfileAnalysisRunning ? "Running backlink profile…" : "Run backlink profile analysis") {
                    model.runBacklinkProfileAnalysis()
                }
                .buttonStyle(.borderedProminent)
                .disabled(crawlIsActive || model.backlinkProfileAnalysisRunning || model.startText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button(model.backlinkDrilldownRunning ? "Loading DataForSEO…" : "Load DataForSEO data") {
                    model.loadBacklinkSourceAnalysis()
                }
                .buttonStyle(.bordered)
                .disabled(crawlIsActive || model.backlinkDrilldownRunning)
                Button("Import GSC links CSV") { model.importGSCBacklinkCSV() }
                    .disabled(crawlIsActive || model.backlinkDrilldownRunning || model.gscChromeLinkSyncRunning)
                Button(model.gscChromeLinkSyncRunning ? "Syncing GSC links…" : "Sync GSC links via Chrome") {
                    model.syncGSCBacklinksThroughChrome()
                }
                .disabled(crawlIsActive || model.backlinkDrilldownRunning || model.gscChromeLinkSyncRunning)
                .help("Exports the Google Search Console Links report through the local ShareSpider Chrome profile, then imports it as a separate comparison dataset.")
                Picker("Лимит ссылок Ahrefs", selection: $ahrefsBackupLimit) {
                    Text("500").tag(500); Text("1 000").tag(1_000); Text("5 000").tag(5_000); Text("10 000").tag(10_000)
                }
                .labelsHidden()
                .frame(width: 95)
                .help("Максимальное число отдельных ссылок Ahrefs для сохранения в этой копии.")
                Button(model.ahrefsComparisonRunning ? "Загружаем Ahrefs…" : "Сохранить ссылки Ahrefs") {
                    model.loadAhrefsReferringDomains(limit: ahrefsBackupLimit)
                }
                .buttonStyle(.bordered)
                .disabled(crawlIsActive || model.ahrefsComparisonRunning)
                Button(model.ubersuggestComparisonRunning ? "Loading Ubersuggest…" : "Load Ubersuggest data") {
                    model.loadUbersuggestReferringDomains()
                }
                .buttonStyle(.bordered)
                .disabled(crawlIsActive || model.ubersuggestComparisonRunning)
                Button(model.bingComparisonRunning ? "Loading Bing…" : "Load Bing Webmaster links") {
                    model.loadBingBacklinks()
                }
                .buttonStyle(.bordered)
                .disabled(crawlIsActive || model.bingComparisonRunning)
            }

            if crawlIsActive {
                Text("Backlink profile can be started after the crawl finishes, so provider checks do not slow the crawl down.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            AhrefsRawBackupPanel(report: model.ahrefsBacklinkImport, running: model.ahrefsComparisonRunning, limit: ahrefsBackupLimit) {
                model.loadAhrefsReferringDomains(limit: ahrefsBackupLimit)
            }

            GroupBox("Backlink-source progress") {
                VStack(alignment: .leading, spacing: 9) {
                    BacklinkSourceProgressRow(title: "DataForSEO", completed: model.backlinkProgress, total: model.backlinkTotal, message: model.dataForSEOProfileMessage, tint: .purple, isRunning: model.backlinkDrilldownRunning, stats: dataForSEOStats, history: model.backlinkHistory, isClassifying: model.dataForSEOProfileClassifying)
                    BacklinkSourceProgressRow(title: "Ahrefs", completed: model.ahrefsComparisonProgress, total: model.ahrefsComparisonTotal, message: model.ahrefsComparisonMessage, tint: .orange, isRunning: model.ahrefsComparisonRunning || model.ahrefsProfileClassifying, stats: ahrefsStats, isClassifying: model.ahrefsProfileClassifying, isDomainLevel: true)
                    BacklinkSourceProgressRow(title: "Ubersuggest", completed: model.ubersuggestComparisonProgress, total: model.ubersuggestComparisonTotal, message: model.ubersuggestComparisonMessage, tint: .green, isRunning: model.ubersuggestComparisonRunning || model.ubersuggestProfileClassifying, stats: ubersuggestStats, isClassifying: model.ubersuggestProfileClassifying, isDomainLevel: true)
                    BacklinkSourceProgressRow(title: "Google Search Console · Links", completed: model.gscBacklinkProgress, total: model.gscBacklinkTotal, message: model.gscBacklinkStage, tint: .blue, isRunning: model.gscChromeLinkSyncRunning || model.gscProfileClassifying, stats: gscStats, isClassifying: model.gscProfileClassifying, isDomainLevel: true)
                    BacklinkSourceProgressRow(title: "Bing Webmaster · Links", completed: model.bingComparisonProgress, total: model.bingComparisonTotal, message: model.bingComparisonMessage, tint: .teal, isRunning: model.bingComparisonRunning, stats: bingStats, isDomainLevel: false)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if model.backlinkSourceDetails.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    ContentUnavailableView(
                        "Load backlink sources",
                        systemImage: "link.badge.plus",
                        description: Text("The analysis separates active links from links explicitly marked as lost by DataForSEO, then adds annual acquisition/loss history. It also uses source URL, anchor, domain rank, follow attribute, spam score and source platform to classify donor pages."))
                    BacklinkComparisonDashboard(
                        dataForSEO: [],
                        dataForSEORanks: [:],
                        dataForSEOTypes: [:],
                        backlinkDetails: [],
                        ahrefs: ahrefsDomains,
                        ahrefsRatings: ahrefsRatings,
                        ahrefsSpamDomains: ahrefsSpamDomains,
                        ubersuggest: ubersuggestDomains,
                        ubersuggestSpamDomains: ubersuggestSpamDomains,
                        searchConsole: gscDomains,
                        searchConsoleDetails: model.gscBacklinkImport?.donors ?? [],
                        bingDetails: bingLinks,
                        site: model.startText,
                        loadDataForSEO: model.loadBacklinkSourceAnalysis,
                        loadAhrefs: { model.loadAhrefsReferringDomains() },
                        loadUbersuggest: model.loadUbersuggestReferringDomains,
                        loadSearchConsole: model.syncGSCBacklinksThroughChrome,
                        dataForSEORunning: model.backlinkDrilldownRunning,
                        ahrefsRunning: model.ahrefsComparisonRunning,
                        ubersuggestRunning: model.ubersuggestComparisonRunning,
                        searchConsoleRunning: model.gscChromeLinkSyncRunning
                    )
                }
            } else {
                loadedContent
            }
            if !model.backlinkMessage.isEmpty { Text(model.backlinkMessage).font(.caption).foregroundStyle(.secondary) }
        }
        .padding()
        .onAppear { model.loadBacklinkImportsForCurrentTarget() }
        .onChange(of: model.startText) { _, _ in model.loadBacklinkImportsForCurrentTarget() }
        }
    }

    private var loadedContent: some View {
        let all = model.backlinkSourceDetails
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                MetricPill(label: "Active links", value: "\(activeLinks.count)", accent: .green)
                MetricPill(label: "Lost links", value: "\(lostLinks.count)", accent: lostLinks.isEmpty ? .secondary : .red)
                MetricPill(label: "All-time records", value: "\(all.count)")
                MetricPill(label: "Active domains", value: "\(Set(activeLinks.map(\.sourceDomain)).count)")
                MetricPill(label: "Dofollow active", value: "\(activeLinks.filter(\.dofollow).count)")
                MetricPill(label: "Broken targets", value: "\(activeLinks.filter(\.broken).count)", accent: .red)
            }
            if let importReport = model.gscBacklinkImport {
                let comparison = GSCBacklinkImportService.comparison(gsc: importReport, dataForSEO: model.backlinkSourceDetails)
                GroupBox("Google Search Console comparison") {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Imported from Search Console: \(comparison.gscDomains) donor domains · \(importReport.importedAt.formatted(date: .abbreviated, time: .shortened))")
                        Text("Confirmed by active DataForSEO domains: \(comparison.confirmedDomains) of \(comparison.dataForSEOActiveDomains) (\(comparison.confirmationPercent)% of DataForSEO active donors).")
                            .fontWeight(.semibold)
                        Text("Google-only donor domains: \(comparison.gscOnlyDomains.count) · DataForSEO-only active donor domains: \(comparison.dataForSEOOnlyDomains.count)")
                            .foregroundStyle(.secondary)
                        if !comparison.gscOnlyDomains.isEmpty {
                            Text("GSC-only examples: \(comparison.gscOnlyDomains.prefix(10).joined(separator: ", "))")
                                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Text("Search Console confirms that Google has observed a link; it does not provide active/lost status. Active and lost status remains from DataForSEO.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                GroupBox("Google Search Console comparison") {
                    Text("Google does not provide the Links report through its public API. Export “Top linking sites” or “More sample links” in Search Console, then import the CSV here or through MCP. This supplements DataForSEO; it never replaces it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            BacklinkComparisonDashboard(
                dataForSEO: Set(activeLinks.map { GSCBacklinkImportService.normalizedDomain($0.sourceDomain) }.filter { !$0.isEmpty }),
                dataForSEORanks: activeDataForSEORanks,
                dataForSEOTypes: activeDataForSEOTypes,
                backlinkDetails: model.backlinkSourceDetails,
                ahrefs: ahrefsDomains,
                ahrefsRatings: ahrefsRatings,
                ahrefsSpamDomains: ahrefsSpamDomains,
                ubersuggest: ubersuggestDomains,
                ubersuggestSpamDomains: ubersuggestSpamDomains,
                searchConsole: gscDomains,
                searchConsoleDetails: model.gscBacklinkImport?.donors ?? [],
                bingDetails: bingLinks,
                site: model.startText,
                loadDataForSEO: model.loadBacklinkSourceAnalysis,
                loadAhrefs: { model.loadAhrefsReferringDomains() },
                loadUbersuggest: model.loadUbersuggestReferringDomains,
                loadSearchConsole: model.syncGSCBacklinksThroughChrome,
                dataForSEORunning: model.backlinkDrilldownRunning,
                ahrefsRunning: model.ahrefsComparisonRunning,
                ubersuggestRunning: model.ubersuggestComparisonRunning,
                searchConsoleRunning: model.gscChromeLinkSyncRunning
            )
            historyView
            GroupBox("Donor page type") {
                FlowLayout(spacing: 7) {
                    FilterChip(title: "All donors", count: statusScopedLinks.count, selected: donorFilter == "All donors") { donorFilter = "All donors" }
                    ForEach(donorCounts, id: \.0) { item in
                        FilterChip(title: item.0, count: item.1, selected: donorFilter == item.0) { donorFilter = item.0 }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 12) {
                GroupBox("Record status") {
                    HStack(spacing: 8) {
                        Picker("", selection: $statusFilter) {
                            Text("Active").tag("Active"); Text("Lost").tag("Lost"); Text("All records").tag("All records")
                        }.labelsHidden().frame(width: 140)
                        Button {
                            exportFilteredBacklinks()
                        } label: {
                            Label("Export", systemImage: "square.and.arrow.down")
                        }
                        .help("Export the links matching the current status, donor, anchor and link-attribute filters.")
                        .disabled(sources.isEmpty)
                    }
                }
                GroupBox("Anchor type") {
                    FlowLayout(spacing: 7) {
                        FilterChip(title: "All anchors", count: statusScopedLinks.count, selected: anchorFilter == "All anchors") { anchorFilter = "All anchors" }
                        ForEach(anchorCounts, id: \.0) { item in
                            FilterChip(title: item.0, count: item.1, selected: anchorFilter == item.0) { anchorFilter = item.0 }
                        }
                    }
                }
                GroupBox("Link attribute") {
                    Picker("", selection: $linkFilter) {
                        Text("All links").tag("All links"); Text("Dofollow").tag("Dofollow"); Text("Nofollow").tag("Nofollow"); Text("Broken").tag("Broken")
                    }.labelsHidden().frame(width: 150)
                }
            }
            HStack(spacing: 8) {
                Text("\(sources.count) \(statusFilter.lowercased()) source link\(sources.count == 1 ? "" : "s") · donor labels use editable JSON rules.")
                Spacer()
                if sources.count > sourcePageSize {
                    Button("Previous") { sourcePage = max(0, clampedSourcePage - 1) }
                        .disabled(clampedSourcePage == 0)
                    Text("\(clampedSourcePage + 1) / \(sourcePageCount)")
                        .monospacedDigit()
                    Button("Next") { sourcePage = min(sourcePageCount - 1, clampedSourcePage + 1) }
                        .disabled(clampedSourcePage + 1 >= sourcePageCount)
                }
            }
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(visibleSources) { item in BacklinkSourceRow(item: item, site: model.startText) }
                }
            }
        }
    }

    private var historyView: some View { BacklinkHistoryView(years: yearlyHistory) }
}

/// Provider datasets are intentionally compared as domain sets, not backlink
/// totals: a single provider can report many links from the same donor while
/// another reports only one. This keeps the diagram and the lists meaningful.
private struct DomainOverlapSegment: Identifiable {
    let label: String
    let domains: [String]
    var id: String { label }
}

private struct DomainOverlapPanel: View {
    let title: String
    let segments: [DomainOverlapSegment]

    var body: some View {
        GroupBox(title) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Comparison uses unique referring domains in the currently imported datasets. A domain may be absent because a provider has not yet discovered it or its report is sampled.")
                    .font(.caption).foregroundStyle(.secondary)
                Chart(segments.filter { !$0.domains.isEmpty }) { item in
                    SectorMark(angle: .value("Domains", item.domains.count), innerRadius: .ratio(0.55))
                        .foregroundStyle(by: .value("Set", item.label))
                }
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 190)
                Text("Domains by segment").font(.caption.weight(.semibold))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(segments.filter { !$0.domains.isEmpty }) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(item.label) · \(item.domains.count)").font(.caption.weight(.semibold))
                                Text(domainPreview(item.domains))
                                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 170)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func domainPreview(_ domains: [String]) -> String {
        let limit = 100
        let shown = domains.prefix(limit).joined(separator: ", ")
        return domains.count > limit ? "\(shown) … (showing \(limit) of \(domains.count))" : shown
    }
}

private struct BacklinkSourceProgressRow: View {
    let title: String
    let completed: Int
    let total: Int
    let message: String
    let tint: Color
    let isRunning: Bool
    let stats: BacklinkSourceStats
    /// Only sources with a real time-series (DataForSEO) pass history.
    /// Ahrefs and Ubersuggest currently expose a donor list, not a monthly
    /// referring-domain history, so they pass an empty array and render a
    /// neutral note instead of a fabricated chart.
    var history: [BacklinkHistoryPoint] = []
    var isClassifying = false
    var isDomainLevel = false
    @State private var pulsing = false

    private var safeTotal: Int { max(1, total) }
    private var safeCompleted: Int { min(max(0, completed), safeTotal) }
    private var showsIndeterminateProgress: Bool { isRunning && (total <= 0 || completed <= 0 || isClassifying) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(showsIndeterminateProgress ? "Preparing…" : "\(safeCompleted) / \(safeTotal)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if showsIndeterminateProgress {
                ProgressView().controlSize(.small).tint(tint)
            } else {
                ProgressView(value: Double(safeCompleted), total: Double(safeTotal))
                    .tint(tint)
                    .opacity(isClassifying && pulsing ? 0.45 : 1)
                    .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: pulsing)
            }
            Text(message.isEmpty ? (isRunning ? "Starting…" : "Ready") : message)
                .font(.caption)
                .foregroundStyle(isRunning ? .primary : .secondary)
                .lineLimit(2)
            Text("Links: \(stats.links) · donors: \(stats.donors) · profiles: \(stats.profiles) · catalogs: \(stats.catalogs) · articles: \(stats.articles) · hreflang: \(stats.hreflang) · spam: \(stats.spam) · other: \(stats.unclassified) · broken: \(stats.broken)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if isDomainLevel, stats.donors > 0 {
                Text("For GSC, Ahrefs and Ubersuggest, categories are donor-domain signals: these sources do not expose every exact linking page.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            sourceProfileChart
        }
        .onAppear { if isClassifying { pulsing = true } }
        .onChange(of: isClassifying) { _, active in pulsing = active }
    }

    @ViewBuilder private var sourceProfileChart: some View {
        if history.count >= 2 {
            SourceProfileHistoryChart(points: history, color: tint)
        } else if isRunning {
            ProgressView().controlSize(.small)
        } else if stats.donors > 0 {
            // A provider is loaded but exposes no monthly referring-domain
            // history (Ahrefs/Ubersuggest donor lists, unlike DataForSEO's
            // live history, are not a time series). Say so plainly rather
            // than drawing a fake chart.
            Text("Ссылочный профиль: месячная история от этого источника не предоставляется")
                .font(.caption).foregroundStyle(.tertiary)
        }
    }
}

/// Monthly referring-domain history for one backlink source. Rendered under the
/// source's own progress bar so "how the link profile changed over time" is
/// read next to the download that produced it.
private struct SourceProfileHistoryChart: View {
    let points: [BacklinkHistoryPoint]
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Ссылочный профиль (referring domains)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("\(points.count) months").font(.caption2).foregroundStyle(.tertiary)
            }
            Chart(points) { point in
                LineMark(x: .value("Month", monthLabel(point.date)), y: .value("Referring domains", point.referringDomains))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                AreaMark(x: .value("Month", monthLabel(point.date)), y: .value("Referring domains", point.referringDomains))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            }
            .chartYScale(domain: .automatic(includesZero: true))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { _ in AxisValueLabel().font(.caption2) }
            }
            .chartYAxis {
                AxisMarks { _ in AxisValueLabel().font(.caption2) }
            }
            .frame(height: 90)
        }
        .padding(.top, 4)
    }

    private func monthLabel(_ date: String) -> String {
        guard date.count >= 7 else { return date }
        let parts = date.prefix(7).split(separator: "-")
        guard parts.count == 2, let year = parts.first, let month = parts.last else { return String(date.prefix(7)) }
        return "\(year)-\(month)"
    }
}

private struct AhrefsRawBackupPanel: View {
    let report: AhrefsBacklinkImport?
    let running: Bool
    let limit: Int
    let reload: () -> Void
    @State private var page = 0
    private let pageSize = 100

    private var links: [AhrefsRawBacklink] { report?.links ?? [] }
    private var pageCount: Int { max(1, Int(ceil(Double(links.count) / Double(pageSize)))) }
    private var currentPage: Int { min(max(0, page), pageCount - 1) }
    private var shownLinks: [AhrefsRawBacklink] { Array(links.dropFirst(currentPage * pageSize).prefix(pageSize)) }
    private var spamPercent: Double { guard !links.isEmpty else { return 0 }; return Double(report?.spamCount ?? 0) / Double(links.count) }
    private var dofollowPercent: Double { guard !links.isEmpty else { return 0 }; return Double(report?.dofollowCount ?? 0) / Double(links.count) }
    private func integer(_ value: Int) -> String { value.formatted(.number.grouping(.automatic)) }
    private func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(1))) }

    var body: some View {
        GroupBox("Резервная копия ссылок Ahrefs") {
            VStack(alignment: .leading, spacing: 14) {
                if let report, report.hasRawBackup {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 180), spacing: 12), count: 2), spacing: 12) {
                        backupMetric("Обратные ссылки", value: integer(report.links.count), subtitle: "сохранено отдельных ссылок")
                        backupMetric("Уникальные хосты-доноры", value: integer(report.domains.count), subtitle: "сгруппировано локально")
                        backupMetric("Спамные ссылки по Ahrefs", value: percent(spamPercent), subtitle: "\(integer(report.spamCount)) ссылок", accent: .red)
                        backupMetric("Медианный DR доноров", value: report.medianDomainRating.formatted(.number.precision(.fractionLength(1))), subtitle: "по сохранённым ссылкам")
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        Text("Распределение ссылок по качеству").font(.headline)
                        distribution(title: "Спам-сигнал Ahrefs", leading: "Спамные — \(integer(report.spamCount))", trailing: "Без отметки спама — \(integer(report.links.count - report.spamCount))", value: spamPercent, tint: .red, inverse: true)
                        Divider()
                        distribution(title: "Dofollow / Nofollow", leading: "Dofollow — \(integer(report.dofollowCount)) (\(percent(dofollowPercent)))", trailing: "Nofollow — \(integer(report.nofollowCount)) (\(percent(1 - dofollowPercent)))", value: dofollowPercent, tint: .blue)
                    }
                    .padding(14)
                    .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.quaternary))

                    HStack {
                        Text("Снимок: \(report.importedAt.formatted(date: .abbreviated, time: .shortened)) · лимит \(integer(report.limit))")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Обновить копию", systemImage: "arrow.clockwise", action: reload).disabled(running)
                        Button("Экспортировать CSV", systemImage: "square.and.arrow.down") { export(report.links) }
                    }

                    rawTable
                } else {
                    ContentUnavailableView("Резервная копия Ahrefs ещё не загружена", systemImage: "externaldrive.badge.plus", description: Text("Загрузите до \(integer(limit)) отдельных ссылок. Приложение затем само сгруппирует их по донорам."))
                    Button(running ? "Загружаем копию Ahrefs…" : "Загрузить ссылки Ahrefs", systemImage: "arrow.down.circle", action: reload)
                        .buttonStyle(.borderedProminent).disabled(running)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: links.count) { _, _ in page = 0 }
    }

    private func backupMetric(_ label: String, value: String, subtitle: String, accent: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.system(size: 32, weight: .semibold, design: .rounded)).foregroundStyle(accent)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.quaternary))
    }

    private func distribution(title: String, leading: String, trailing: String, value: Double, tint: Color, inverse: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            GeometryReader { geometry in
                let primary = max(0, min(1, inverse ? value : value))
                HStack(spacing: 5) {
                    Capsule().fill(tint.opacity(0.78)).frame(width: max(4, geometry.size.width * primary))
                    Capsule().fill((inverse ? Color.green : Color.gray).opacity(0.5)).frame(maxWidth: .infinity)
                }
            }
            .frame(height: 12)
            HStack { Text(leading); Spacer(); Text(trailing) }.font(.caption).foregroundStyle(.secondary)
        }
    }

    private var rawTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Saved raw links").font(.headline)
                Spacer()
                Text("\(currentPage * pageSize + 1)–\(min((currentPage + 1) * pageSize, links.count)) of \(links.count)").font(.caption).foregroundStyle(.secondary)
                Button { page = max(0, currentPage - 1) } label: { Image(systemName: "chevron.left") }.disabled(currentPage == 0)
                Button { page = min(pageCount - 1, currentPage + 1) } label: { Image(systemName: "chevron.right") }.disabled(currentPage + 1 >= pageCount)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
                GridRow {
                    Text("Source / anchor").font(.caption.weight(.semibold))
                    Text("Donor").font(.caption.weight(.semibold))
                    Text("Follow").font(.caption.weight(.semibold))
                    Text("DR / traffic").font(.caption.weight(.semibold))
                    Text("First seen").font(.caption.weight(.semibold))
                }
                Divider().gridCellColumns(5)
                ForEach(shownLinks) { link in
                    GridRow {
                        VStack(alignment: .leading, spacing: 2) { Text(link.sourceURL).lineLimit(1); if !link.anchor.isEmpty { Text(link.anchor).font(.caption).foregroundStyle(.secondary).lineLimit(1) } }
                        Text(link.sourceDomain).lineLimit(1)
                        Text(link.isDofollow ? "Dofollow" : "Nofollow").foregroundStyle(link.isDofollow ? .green : .secondary)
                        Text("\(link.domainRating.formatted(.number.precision(.fractionLength(1)))) / \(integer(link.traffic))")
                        Text(link.firstSeen.isEmpty ? "—" : link.firstSeen).lineLimit(1)
                    }
                    .font(.caption)
                    Divider().gridCellColumns(5)
                }
            }
        }
        .padding(.top, 4)
    }

    private func export(_ links: [AhrefsRawBacklink]) {
        URLListTransfer.export(name: "Ahrefs-Raw-Backlinks", header: ["Source URL", "Source domain", "Target URL", "Anchor", "Follow", "Ahrefs spam", "Domain DR", "URL rating", "Page traffic", "Domain traffic", "First seen", "Last seen", "HTTP", "Type", "Title", "Languages"], rows: links.map { link in [link.sourceURL, link.sourceDomain, link.targetURL, link.anchor, link.isDofollow ? "Dofollow" : "Nofollow", link.isSpam ? "Yes" : "No", String(link.domainRating), String(link.urlRating), String(link.traffic), String(link.trafficDomain), link.firstSeen, link.lastSeen, String(link.httpCode), link.linkType, link.title, link.languages.joined(separator: " | ")] }, site: report?.target ?? "")
    }
}

private struct BacklinkComparisonDashboard: View {
    let dataForSEO: Set<String>
    let dataForSEORanks: [String: Int]
    let dataForSEOTypes: [String: String]
    let backlinkDetails: [BacklinkSourceDetail]
    let ahrefs: Set<String>
    let ahrefsRatings: [String: Double]
    let ahrefsSpamDomains: Set<String>
    let ubersuggest: Set<String>
    let ubersuggestSpamDomains: Set<String>
    let searchConsole: Set<String>
    let searchConsoleDetails: [GSCBacklinkDonor]
    let bingDetails: [BacklinkSourceDetail]
    let site: String
    let loadDataForSEO: () -> Void
    let loadAhrefs: () -> Void
    let loadUbersuggest: () -> Void
    let loadSearchConsole: () -> Void
    let dataForSEORunning: Bool
    let ahrefsRunning: Bool
    let ubersuggestRunning: Bool
    let searchConsoleRunning: Bool

    var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Referring-domain source comparison").font(.headline)
                // Only render a comparison when both datasets are present. Datasets
                // that are not yet loaded are deliberately omitted instead of shown
                // as empty "load this source" placeholder panels.
                if !dataForSEO.isEmpty && !ahrefs.isEmpty {
                    DomainOverlapPanel(title: "DataForSEO × Ahrefs", segments: pair(left: dataForSEO, leftName: "DataForSEO only", right: ahrefs, rightName: "Ahrefs only", sharedName: "In both sources"))
                }
                if !ubersuggest.isEmpty && !ahrefs.isEmpty {
                    DomainOverlapPanel(title: "Ubersuggest × Ahrefs", segments: pair(left: ubersuggest, leftName: "Ubersuggest only", right: ahrefs, rightName: "Ahrefs only", sharedName: "In both sources"))
                }
                if !ubersuggest.isEmpty && !dataForSEO.isEmpty {
                    DomainOverlapPanel(title: "Ubersuggest × DataForSEO", segments: pair(left: ubersuggest, leftName: "Ubersuggest only", right: dataForSEO, rightName: "DataForSEO only", sharedName: "In both sources"))
                }
                if !dataForSEO.isEmpty && !ubersuggest.isEmpty && !searchConsole.isEmpty {
                    DomainOverlapPanel(title: "DataForSEO × Ubersuggest × Search Console", segments: triple())
                }
                if !dataForSEO.isEmpty || !ahrefs.isEmpty || !ubersuggest.isEmpty || !searchConsole.isEmpty || !bingDetails.isEmpty {
                    ReferringDomainSourceTable(
                        dataForSEO: dataForSEO,
                        dataForSEORanks: dataForSEORanks,
                        dataForSEOTypes: dataForSEOTypes,
                        backlinkDetails: backlinkDetails,
                        ahrefs: ahrefs,
                        ahrefsRatings: ahrefsRatings,
                        ahrefsSpamDomains: ahrefsSpamDomains,
                        ubersuggest: ubersuggest,
                        ubersuggestSpamDomains: ubersuggestSpamDomains,
                        searchConsole: searchConsole,
                        searchConsoleDetails: searchConsoleDetails,
                        bingDetails: bingDetails,
                        site: site
                    )
                }
            }
        }

        private func pair(left: Set<String>, leftName: String, right: Set<String>, rightName: String, sharedName: String) -> [DomainOverlapSegment] {
        [
            .init(label: sharedName, domains: left.intersection(right).sorted()),
            .init(label: leftName, domains: left.subtracting(right).sorted()),
            .init(label: rightName, domains: right.subtracting(left).sorted())
        ]
    }
    private func triple() -> [DomainOverlapSegment] {
        let all = dataForSEO.intersection(ubersuggest).intersection(searchConsole)
        let dataUber = dataForSEO.intersection(ubersuggest).subtracting(searchConsole)
        let dataGSC = dataForSEO.intersection(searchConsole).subtracting(ubersuggest)
        let uberGSC = ubersuggest.intersection(searchConsole).subtracting(dataForSEO)
        return [
            .init(label: "All three sources", domains: all.sorted()),
            .init(label: "DataForSEO + Ubersuggest", domains: dataUber.sorted()),
            .init(label: "DataForSEO + Search Console", domains: dataGSC.sorted()),
            .init(label: "Ubersuggest + Search Console", domains: uberGSC.sorted()),
            .init(label: "DataForSEO only", domains: dataForSEO.subtracting(ubersuggest).subtracting(searchConsole).sorted()),
            .init(label: "Ubersuggest only", domains: ubersuggest.subtracting(dataForSEO).subtracting(searchConsole).sorted()),
            .init(label: "Search Console only", domains: searchConsole.subtracting(dataForSEO).subtracting(ubersuggest).sorted())
        ]
    }
}

private struct ReferringDomainSourceRow: Identifiable {
    let domain: String
    let detailURLs: [String]
    let ahrefsDR: Double?
    let dataForSEORank: Int?
    let donorType: String
    let anchors: String
    let inAhrefs: Bool
    let inDataForSEO: Bool
    let inUbersuggest: Bool
    let inSearchConsole: Bool
    let inBing: Bool
    var id: String { domain }

    var providers: String {
        var values: [String] = []
        if inAhrefs { values.append("Ahrefs") }
        if inUbersuggest { values.append("Ubersuggest") }
        if inDataForSEO { values.append("DataForSEO") }
        if inSearchConsole { values.append("Search Console") }
        if inBing { values.append("Bing Webmaster") }
        return values.joined(separator: ", ")
    }
}

/// One auditable row per unique donor. The provider marks show discovery, not
/// a claim that the link is currently live in every index.
private struct ReferringDomainSourceTable: View {
    let dataForSEO: Set<String>
    let dataForSEORanks: [String: Int]
    let dataForSEOTypes: [String: String]
    let backlinkDetails: [BacklinkSourceDetail]
    let ahrefs: Set<String>
    let ahrefsRatings: [String: Double]
    let ahrefsSpamDomains: Set<String>
    let ubersuggest: Set<String>
    let ubersuggestSpamDomains: Set<String>
    let searchConsole: Set<String>
    let searchConsoleDetails: [GSCBacklinkDonor]
    let bingDetails: [BacklinkSourceDetail]
    let site: String

    private var detailsByDomain: [String: [BacklinkSourceDetail]] {
        Dictionary(grouping: backlinkDetails) {
            GSCBacklinkImportService.normalizedDomain($0.sourceDomain)
        }
    }

    private var normalizedAhrefsSpamDomains: Set<String> {
        Set(ahrefsSpamDomains.map(GSCBacklinkImportService.normalizedDomain))
    }

    private var normalizedUbersuggestSpamDomains: Set<String> {
        Set(ubersuggestSpamDomains.map(GSCBacklinkImportService.normalizedDomain))
    }

    private var searchConsoleDetailsByDomain: [String: [GSCBacklinkDonor]] {
        Dictionary(grouping: searchConsoleDetails) {
            GSCBacklinkImportService.normalizedDomain($0.sourceDomain)
        }
    }
    private var bingDetailsByDomain: [String: [BacklinkSourceDetail]] {
        Dictionary(grouping: bingDetails) { GSCBacklinkImportService.normalizedDomain($0.sourceDomain) }
    }
    private var bingDomains: Set<String> { Set(bingDetailsByDomain.keys) }

    private func anchorSummary(for domain: String) -> String {
        let anchors = (detailsByDomain[domain, default: []] + bingDetailsByDomain[domain, default: []])
            .map { $0.anchor.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = anchors.filter { seen.insert($0.lowercased()).inserted }
        guard !unique.isEmpty else { return "—" }
        return unique.joined(separator: " | ")
    }

    private func detailURLs(for domain: String) -> [String] {
        var seen = Set<String>()
        let dataForSEOURLs = detailsByDomain[domain, default: []].map(\.sourceURL)
        let searchConsoleURLs = searchConsoleDetailsByDomain[domain, default: []].map(\.sourceURL)
        let bingURLs = bingDetailsByDomain[domain, default: []].map(\.sourceURL)
        return (dataForSEOURLs + searchConsoleURLs + bingURLs)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .sorted()
    }

    private func donorType(for domain: String) -> String {
        // Ahrefs/Ubersuggest send domain-level spam flags. Treat those as the
        // same Spam entity as DataForSEO's score and give the explicit provider
        // signal precedence over page-title/URL/list heuristics.
        if normalizedAhrefsSpamDomains.contains(domain) || normalizedUbersuggestSpamDomains.contains(domain) {
            return BacklinkClassifier.DonorType.spam.rawValue
        }
        if let known = dataForSEOTypes[domain] { return known }
        let priority: [BacklinkClassifier.DonorType] = [.spam, .pbn, .web20, .catalog, .profile, .crowd, .article, .homepage, .redirect, .internationalNetwork, .unknown]
        let types = Set(detailsByDomain[domain, default: []].map { BacklinkClassifier.donorType(for: $0) })
        return (priority.first { types.contains($0) } ?? .unknown).rawValue
    }

    private var rows: [ReferringDomainSourceRow] {
        let all = dataForSEO.union(ahrefs).union(ubersuggest).union(searchConsole).union(bingDomains)
        return all.map { domain in
            ReferringDomainSourceRow(
                domain: domain,
                detailURLs: detailURLs(for: domain),
                ahrefsDR: ahrefsRatings[domain],
                dataForSEORank: dataForSEORanks[domain],
                donorType: donorType(for: domain),
                anchors: anchorSummary(for: domain),
                inAhrefs: ahrefs.contains(domain),
                inDataForSEO: dataForSEO.contains(domain),
                inUbersuggest: ubersuggest.contains(domain),
                inSearchConsole: searchConsole.contains(domain),
                inBing: bingDomains.contains(domain)
            )
        }
        .sorted {
            let lhs = $0.ahrefsDR ?? -1
            let rhs = $1.ahrefsDR ?? -1
            return lhs == rhs ? $0.domain < $1.domain : lhs > rhs
        }
    }

    private var anchorRows: [(anchor: String, count: Int, percent: Double)] {
        let grouped = Dictionary(grouping: backlinkDetails) { item -> String in
            let value = item.anchor.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? "(без анкора)" : value
        }
        let total = max(1, backlinkDetails.count)
        let values: [(anchor: String, count: Int, percent: Double)] = grouped.map { key, value in
            (anchor: key, count: value.count, percent: Double(value.count) * 100 / Double(total))
        }
        let sorted = values.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.anchor.localizedCaseInsensitiveCompare(rhs.anchor) == .orderedAscending
        }
        return Array(sorted.prefix(20))
    }

    private var summary: (total: Int, spam: Int, quality: Int, drAboveTen: Int, active: Int, broken: Int, lost: Int) {
        let allDomains = Set(rows.map(\.domain))
        let spam = allDomains.filter { domain in
            normalizedAhrefsSpamDomains.contains(domain)
                || normalizedUbersuggestSpamDomains.contains(domain)
                || detailsByDomain[domain, default: []].contains { BacklinkClassifier.donorType(for: $0) == .spam }
        }
        let active = Set(backlinkDetails.filter { !$0.isLost }.map { GSCBacklinkImportService.normalizedDomain($0.sourceDomain) })
        let lost = Set(backlinkDetails.filter(\.isLost).map { GSCBacklinkImportService.normalizedDomain($0.sourceDomain) })
        let broken = Set(backlinkDetails.filter { $0.broken || $0.sourceStatusCode >= 400 }.map { GSCBacklinkImportService.normalizedDomain($0.sourceDomain) })
        let drAboveTen = allDomains.filter { domain in
            max(ahrefsRatings[domain] ?? 0, Double(dataForSEORanks[domain] ?? 0)) > 10
        }
        let quality = drAboveTen.subtracting(spam).subtracting(broken).subtracting(lost)
        return (allDomains.count, spam.count, quality.count, drAboveTen.count, active.count, broken.count, lost.count)
    }

    private var exportRows: [[String]] {
        rows.map { row in
            let details = detailsByDomain[row.domain, default: []]
            let statuses = [details.contains(where: { !$0.isLost }) ? "Active" : nil, details.contains(where: \.isLost) ? "Lost" : nil].compactMap { $0 }.joined(separator: " | ")
            let isBroken = details.contains { $0.broken || $0.sourceStatusCode >= 400 }
            return [
                row.providers,
                row.domain,
                row.detailURLs.isEmpty ? "Not provided (domain-level data)" : row.detailURLs.joined(separator: " | "),
                row.ahrefsDR.map { String(format: "%.1f", $0) } ?? "",
                row.dataForSEORank.map(String.init) ?? "",
                row.anchors == "—" ? "" : row.anchors,
                row.donorType,
                statuses,
                isBroken ? "Yes" : "No",
                row.inAhrefs ? "Yes" : "No",
                row.inDataForSEO ? "Yes" : "No",
                row.inUbersuggest ? "Yes" : "No",
                row.inSearchConsole ? "Yes" : "No",
                row.inBing ? "Yes" : "No"
            ]
        }
    }

    private func exportComparison() {
        URLListTransfer.export(
            name: "Referring-Domain-Comparison",
            header: ["Data providers", "Domain", "Detailed source URLs", "Ahrefs DR", "DataForSEO DR", "Anchors", "Page type", "Known status", "Broken", "Ahrefs", "DataForSEO", "Ubersuggest", "Search Console", "Bing Webmaster"],
            rows: exportRows,
            site: site
        )
    }

    var body: some View {
        GroupBox("Referring-domain comparison") {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(rows.count) unique domains · sorted by Ahrefs DR (highest first). A checkmark means the provider reported this donor in its imported dataset.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        exportComparison()
                    } label: {
                        Label("Export table", systemImage: "square.and.arrow.down")
                    }
                    .disabled(rows.isEmpty)
                }
                Text("Exact source-page URLs appear only when a provider returns page-level records. Ahrefs refdomains, Ubersuggest domain imports and GSC Top linking sites are domain-level datasets; their detailed URL is marked as unavailable instead of being guessed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Table(rows) {
                    TableColumn("Data provider") { row in
                        Text(row.providers).lineLimit(2).help(row.providers)
                    }.width(min: 130, ideal: 180)
                    TableColumn("Domain") { row in
                        HStack(spacing: 7) {
                            Text(row.domain).lineLimit(1).textSelection(.enabled)
                            if let value = row.detailURLs.first, let url = URL(string: value) {
                                URLActions(url: url)
                            }
                            if row.detailURLs.count > 1 {
                                Text("+\(row.detailURLs.count - 1)")
                                    .font(.caption2).foregroundStyle(.secondary)
                                    .help(row.detailURLs.joined(separator: "\n"))
                            }
                        }
                    }.width(min: 270, ideal: 380)
                    TableColumn("Ahrefs DR") { row in Text(row.ahrefsDR.map { String(format: "%.1f", $0) } ?? "—").monospacedDigit() }.width(85)
                    TableColumn("DataForSEO DR") { row in
                        Text(row.dataForSEORank.map(String.init) ?? "—").monospacedDigit()
                    }.width(105)
                    TableColumn("Anchor") { row in
                        Text(row.anchors).lineLimit(2).help(row.anchors)
                    }.width(min: 160, ideal: 240)
                    TableColumn("Page type") { row in
                        Text(row.donorType).lineLimit(1)
                    }.width(min: 115, ideal: 150)
                    TableColumn("Ahrefs") { sourceMark($0.inAhrefs) }.width(68)
                    TableColumn("DataForSEO") { sourceMark($0.inDataForSEO) }.width(100)
                    TableColumn("Ubersuggest") { sourceMark($0.inUbersuggest) }.width(100)
                    TableColumn("Search Console") { sourceMark($0.inSearchConsole) }.width(115)
                }
                .frame(height: max(92, CGFloat(rows.count) * 28 + 38))

                if !anchorRows.isEmpty {
                    Divider().padding(.vertical, 4)
                    Text("Top 20 anchors").font(.headline)
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                        GridRow {
                            Text("Anchor").fontWeight(.semibold)
                            Text("Links").fontWeight(.semibold)
                            Text("Share").fontWeight(.semibold)
                        }
                        Divider().gridCellUnsizedAxes(.horizontal)
                        ForEach(Array(anchorRows.enumerated()), id: \.offset) { _, item in
                            GridRow {
                                Text(item.anchor).lineLimit(2).textSelection(.enabled)
                                Text("\(item.count)").monospacedDigit()
                                Text(String(format: "%.1f%%", item.percent)).monospacedDigit()
                            }
                        }
                    }
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Divider().padding(.vertical, 4)
                Text("Donor summary").font(.headline)
                let values = summary
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                    summaryRow("Всего доноров", values.total)
                    summaryRow("Спамные", values.spam)
                    summaryRow("Качественные", values.quality)
                    summaryRow("С DR выше 10", values.drAboveTen)
                    summaryRow("Активные", values.active)
                    summaryRow("Сломанные", values.broken)
                    summaryRow("Потерянные", values.lost)
                }
                Text("Качественные: DR выше 10, без признаков спама, поломки или потери. Active/Lost/Broken считаются только там, где источник передал статус ссылки.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func summaryRow(_ title: String, _ value: Int) -> some View {
        GridRow {
            Text(title)
            Text("\(value)").monospacedDigit().fontWeight(.semibold)
        }
    }

    @ViewBuilder private func sourceMark(_ present: Bool) -> some View {
        if present { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Found") }
        else { Text("—").foregroundStyle(.secondary) }
    }
}

private struct BacklinkSourceRow: View {
    let item: BacklinkSourceDetail
    let site: String
    var body: some View {
        let donorType = BacklinkClassifier.donorType(for: item)
        let anchorType = BacklinkClassifier.anchorType(for: item, target: site)
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(item.sourceDomain.isEmpty ? item.sourceURL : item.sourceDomain).font(.headline).lineLimit(1)
                Spacer()
                Text("DR \(item.domainRank)").monospacedDigit().foregroundStyle(.secondary)
                if item.spamScore > 0 { Text("Spam \(item.spamScore)").monospacedDigit().foregroundStyle(item.spamScore >= 50 ? .red : .secondary) }
            }
            HStack(spacing: 6) {
                Text(item.sourceURL).lineLimit(1).font(.caption)
                if let url = URL(string: item.sourceURL) { URLActions(url: url) }
            }
            if !item.sourceTitle.isEmpty { Text(item.sourceTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            HStack(spacing: 6) {
                Text(donorType.rawValue).font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(.blue.opacity(0.12), in: Capsule())
                Text(anchorType.rawValue).font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(.purple.opacity(0.12), in: Capsule())
                Text(item.isLost ? "Lost" : "Active").font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3).background((item.isLost ? Color.red : Color.green).opacity(0.14), in: Capsule()).foregroundStyle(item.isLost ? .red : .green)
                Text(item.dofollow ? "Dofollow" : "Nofollow").font(.caption).foregroundStyle(item.dofollow ? .green : .secondary)
                if !item.semanticLocation.isEmpty { Text(item.semanticLocation).font(.caption).foregroundStyle(.secondary) }
                if !item.platformTypes.isEmpty { Text(item.platformTypes.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
            }
            Text(item.anchor.isEmpty ? "Anchor: —" : "Anchor: \(item.anchor)").font(.caption).lineLimit(2)
            if !item.firstSeen.isEmpty || !item.lastSeen.isEmpty {
                Text("First seen: \(item.firstSeen.isEmpty ? "—" : item.firstSeen) · Last seen: \(item.lastSeen.isEmpty ? "—" : item.lastSeen)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text("Target: \(item.targetURL.isEmpty ? site : item.targetURL) · \(BacklinkClassifier.evidence(for: item))").font(.caption).foregroundStyle(item.broken || item.isLost ? .red : .secondary).lineLimit(1)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
    }
}

private struct BacklinkYearSummary: Identifiable {
    var year: String
    var activeAtYearEnd: Int
    var gained: Int
    var lost: Int
    var domainsAtYearEnd: Int
    var id: String { year }
}

private struct BacklinkHistoryView: View {
    let years: [BacklinkYearSummary]
    var body: some View {
        if !years.isEmpty {
            GroupBox("Backlink history") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Year-end active links plus links first seen and explicitly lost during each year. A link remains active regardless of its last-seen date; it moves to Lost only when DataForSEO marks it as removed.")
                        .font(.caption).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: true) {
                        HStack(spacing: 8) {
                            ForEach(years) { year in BacklinkYearCard(year: year) }
                        }
                    }
                }
            }
        }
    }
}

private struct BacklinkYearCard: View {
    let year: BacklinkYearSummary
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(year.year).font(.headline)
            Text("Active: \(year.activeAtYearEnd)").font(.caption)
            Text("+\(year.gained) acquired").font(.caption).foregroundStyle(.green)
            if year.lost == 0 {
                Text("−0 lost").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("−\(year.lost) lost").font(.caption).foregroundStyle(.red)
            }
            Text("Domains: \(year.domainsAtYearEnd)").font(.caption).foregroundStyle(.secondary)
        }
        .padding(9).frame(width: 145, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct MetricPill: View {
    let label: String; let value: String; var accent: Color = .primary
    var body: some View { VStack(alignment: .leading, spacing: 2) { Text(value).font(.title3.weight(.semibold)).foregroundStyle(accent); Text(label).font(.caption).foregroundStyle(.secondary) }.padding(9).frame(minWidth: 96, alignment: .leading).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8)) }
}

private struct FilterChip: View {
    let title: String; let count: Int; let selected: Bool; let action: () -> Void
    var body: some View { Button(action: action) { Text("\(title) \(count)").font(.caption.weight(selected ? .semibold : .regular)) }.buttonStyle(.borderedProminent).tint(selected ? .accentColor : .gray.opacity(0.55)).controlSize(.small) }
}

/// Small wrapping layout for compact donor and anchor filters.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 800
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews { let size = view.sizeThatFits(.unspecified); if x > 0 && x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }; x += size.width + spacing; rowHeight = max(rowHeight, size.height) }
        return CGSize(width: width, height: y + rowHeight)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews { let size = view.sizeThatFits(.unspecified); if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }; view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size)); x += size.width + spacing; rowHeight = max(rowHeight, size.height) }
    }
}

private enum AIAuditScenario: String, CaseIterable, Identifiable {
    case rankingDrop, newClient, quickWins, developerPlan, developerBrief, contentPlan, indexationRisk
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rankingDrop: "Это аудит сайта, так как недавно упали позиции"
        case .newClient: "Это аудит сайта для нового клиента"
        case .quickWins: "Нужно найти быстрые точки роста"
        case .developerPlan: "Нужно подготовить приоритеты для разработчика"
        case .developerBrief: "Проверить ошибки и подготовить короткий текст для разработчика"
        case .contentPlan: "Нужно подготовить приоритеты для контент-команды"
        case .indexationRisk: "Нужно оценить риски индексации и видимости"
        }
    }
}

private struct ImportedPositionsFile {
    var name: String
    var content: String
}

struct AuditView: View {
    @ObservedObject var model: CrawlViewModel
    @State private var enlargedScreenshot: VisualAuditResult?
    @State private var aiContextExpanded = false
    @State private var selectedAIScenarios = Set<String>()
    @State private var customAIQuestion = ""
    @State private var importedPositionsFile: ImportedPositionsFile?
    var body: some View {
        ZStack {
            Color.white
            AnyView(auditContent)
        }
        // Audit intentionally uses the premium light presentation requested
        // for reports. Pin both the background and semantic text colours to the
        // light scheme so a system-wide dark appearance cannot produce white
        // text on this white canvas.
        .environment(\.colorScheme, .light)
        .foregroundStyle(Color.black)
        .textSelection(.enabled)
    }

    private var auditContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                auditHeader
                if model.auditReport != nil { aiAuditContextControls }
                aiAuditResults
                if let report = model.auditReport {
                    GroupBox("Domain profile") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Primary server IP: \(report.siteProfile.ipAddresses.first ?? "could not be resolved")")
                            Divider()
                            if let rating = report.siteProfile.domainRating {
                                HStack { Text("Ahrefs Domain Rating").fontWeight(.semibold); Spacer(); Text(String(format: "%.1f", rating)) }
                                Divider()
                            } else if AhrefsKeychain.isConfigured && !report.siteProfile.domainRatingError.isEmpty {
                                Text("Ahrefs: \(report.siteProfile.domainRatingError)")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                Divider()
                            }
                            HStack { Text("CMS").fontWeight(.semibold); Spacer(); Text(report.siteProfile.cmsName) }
                            if report.siteProfile.cmsName == "Unknown" { Text("No CMS signature matched. Add or adjust signatures in cms-detection-rules.json.").font(.caption).foregroundStyle(.secondary) }
                            else { Text("Confidence \(Int(report.siteProfile.cmsConfidence * 100))% · \(report.siteProfile.cmsEvidence.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    GroupBox("External Link Profile · DataForSEO") {
                        if let backlinks = model.backlinkReport {
                            let profile = backlinks.domain
                            let eligible = model.records.filter { $0.isGSCEligible }
                            let linked = eligible.filter { $0.backlinkChecked && $0.backlinks > 0 }
                            let unlinked = eligible.filter { $0.backlinkChecked && $0.backlinks == 0 }
                            let lostEquity = model.records.filter { $0.backlinks > 0 && (($0.statusCode ?? 0) / 100 >= 3 || $0.indexability == "Noindex") }
                            VStack(alignment: .leading, spacing: 6) {
                                HStack { Text("Domain Rank \(profile.rank)"); Divider().frame(height: 16); Text("\(profile.backlinks) backlinks"); Divider().frame(height: 16); Text("\(profile.referringDomains) referring domains"); Divider().frame(height: 16); Text("Spam score \(profile.spamScore)") }
                                Text("Dofollow \(profile.dofollowBacklinks) · Nofollow \(profile.nofollowBacklinks) · Broken backlinks \(profile.brokenBacklinks) · Referring IPs \(profile.referringIPs) · Subnets \(profile.referringSubnets)").foregroundStyle(.secondary)
                                Divider()
                                Text("\(unlinked.count) of \(eligible.count) indexable self-canonical pages have no detected external backlinks (\(eligible.isEmpty ? 0 : Int(Double(unlinked.count) / Double(eligible.count) * 100))%).").fontWeight(.semibold)
                                if !lostEquity.isEmpty { Text("Lost link equity: \(lostEquity.count) non-preferred / unavailable URLs still receive \(lostEquity.reduce(0) { $0 + $1.backlinks }) backlinks.").foregroundStyle(.orange) }
                                let byType = Dictionary(grouping: eligible, by: \.displayPageType).map { (type: $0.key, pages: $0.value.count, backlinks: $0.value.reduce(0) { $0 + $1.backlinks }, without: $0.value.filter { $0.backlinkChecked && $0.backlinks == 0 }.count) }.sorted { $0.backlinks > $1.backlinks }
                                if !byType.isEmpty { Text("Distribution by page type").font(.caption.weight(.semibold)); ForEach(byType, id: \.type) { item in Text("\(item.type): \(item.backlinks) backlinks · \(item.pages) pages · \(item.without) without links").font(.caption).foregroundStyle(.secondary) } }
                                let examples = unlinked.prefix(10)
                                if !examples.isEmpty { Divider(); Text("Examples without backlinks (up to 10)").font(.caption.weight(.semibold)); ForEach(Array(examples), id: \.id) { record in HStack { Text(record.url.absoluteString).lineLimit(1); URLActions(url: record.url) } } }
                                Text("Updated \(backlinks.fetchedAt.formatted(date: .abbreviated, time: .shortened)) · \(backlinks.apiRequests) API request(s) · cached for 7 days").font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) { Text("Backlink data has not been loaded for this crawl.").foregroundStyle(.secondary); Button(model.backlinkRunning ? "Loading Backlinks…" : "Refresh Backlink Data") { model.refreshBacklinkData() }.disabled(model.backlinkRunning || model.records.isEmpty); Text(model.backlinkMessage).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    SitemapAuditView(sitemap: report.sitemap)
                    HreflangAuditView(results: report.hreflang)
                    GroupBox("Domain mirrors and redirects") {
                        VStack(alignment: .leading) {
                            ForEach(report.mirrors) { result in
                                HStack { Text(result.source.absoluteString); URLActions(url: result.source); Spacer(); Text(mirrorCode(result)); Text("→ \(result.finalURL?.absoluteString ?? result.error)").foregroundStyle(.secondary).lineLimit(1); if let final = result.finalURL { URLActions(url: final) } }
                            }
                            ForEach(report.findings.filter { $0.title.localizedCaseInsensitiveContains("redirect") }) { finding in
                                Divider()
                                Text("\(finding.severity) · \(finding.title): \(finding.detail)").foregroundStyle(finding.severity == "High" ? .red : .orange)
                            }
                        }
                    }
                    GroupBox("robots.txt") {
                        let robots = report.robots
                        VStack(alignment: .leading, spacing: 5) {
                            if !robots.available { Text("robots.txt is unavailable or could not be read: \(robots.error)").foregroundStyle(.red) }
                            else {
                                Text("Sections for crawlers: \(robots.sections) · effective directives: \(robots.effectiveRules)")
                                Text("Google: \(robots.googleRules) rules (\(robots.googleRuleSource))")
                                Text("Bing: \(robots.bingRules) rules (\(robots.bingRuleSource)) · Yandex: \(robots.yandexRules) rules (\(robots.yandexRuleSource))")
                                Text("Blocked discovered URLs: \(robots.blockedURLCount)")
                                ForEach(robots.blockingRules) { rule in
                                    Text("\(rule.rule) — \(rule.urlCount) URL\(rule.urlCount == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                                }
                                if robots.blocksSite { Text("CRITICAL: robots.txt contains Disallow: / for at least one selected crawler. Check the Google, Bing and Yandex rule sources above.").foregroundStyle(.red) }
                                else if robots.isIneffective { Text("robots.txt is not optimised: it contains only allow-all directives (Allow: /) and/or empty Disallow directives. Sitemap links do not count as indexing rules. Add meaningful Allow/Disallow rules for technical areas.").foregroundStyle(.red) }
                                else { Text("robots.txt contains effective crawler directives.").foregroundStyle(.green) }
                                if robots.commentLines > 0 { Text("Maintenance note: \(robots.commentLines) comment line(s) (#) found. Remove outdated comments and duplicate allow-all sections to keep robots.txt concise and easy to maintain.").foregroundStyle(.orange) }
                            }
                        }
                    }
                    GroupBox("Google Search Console URL inspection") {
                        let inspected = model.records.filter { $0.searchConsoleIndexStatus != "Not checked" && $0.searchConsoleIndexStatus != "Unavailable" }
                        let robotsBlocked = inspected.filter { $0.searchConsoleRobotsStatus == "Blocked" }
                        let noindex = inspected.filter { $0.searchConsoleNoindexStatus.hasPrefix("noindex") }
                        let mobileIssues = inspected.filter { !$0.searchConsoleMobileIssues.isEmpty }
                        VStack(alignment: .leading, spacing: 6) {
                            if inspected.isEmpty {
                                Text("No URL Inspection data yet. Open URLs and choose Fetch Search Console after the crawl.").foregroundStyle(.secondary)
                            } else {
                                Text("Inspected crawl URLs: \(inspected.count) · Indexed: \(inspected.filter { $0.searchConsoleIndexStatus == "Indexed" }.count) · Excluded: \(inspected.filter { $0.searchConsoleIndexStatus == "Not indexed" }.count)")
                                Text("Blocked by Google robots.txt: \(robotsBlocked.count) · Google noindex: \(noindex.count) · Google mobile-usability issues: \(mobileIssues.count)")
                                gscExamples("Blocked by Google robots.txt", robotsBlocked) { $0.searchConsoleRobotsStatus }
                                gscExamples("noindex detected by Google", noindex) { $0.searchConsoleNoindexStatus }
                                gscExamples("Google mobile-usability issues", mobileIssues) { $0.searchConsoleMobileIssues.joined(separator: "; ") }
                            }
                        }
                    }
                    GroupBox("Google Search Console · site-wide Page indexing") {
                        VStack(alignment: .leading, spacing: 6) {
                            if let site = model.gscSiteReport {
                                Text("Last successful Google update: \(site.importedAt.formatted(date: .abbreviated, time: .shortened)) · \(site.total) URLs reported by Google.")
                                ForEach(site.metrics) { metric in
                                    HStack { Text(metric.label); Spacer(); Text("\(metric.count)").fontWeight(.semibold) }
                                }
                                Text("This is Google’s view of the property as a whole, including URLs the crawl never discovered. For matching URLs, the Issues panel also shows the current ShareSpider response so stale Google findings are clear.").font(.caption).foregroundStyle(.secondary)
                            } else { Text("No Page Indexing report received yet. Use Sync GSC Page Indexing in URLs; ShareSpider opens its dedicated signed-in Chrome profile and automatically imports the report.").foregroundStyle(.secondary) }
                        }
                    }
                    GroupBox("Google Search Console · mobile Core Web Vitals") {
                        VStack(alignment: .leading, spacing: 6) {
                            if let report = model.gscCoreWebVitalsReport {
                                Text("Last successful Google update: \(report.importedAt.formatted(date: .abbreviated, time: .shortened))")
                                ForEach(["Poor", "Needs improvement"], id: \.self) { group in
                                    let metrics = report.metrics.filter { $0.group == group }
                                    if !metrics.isEmpty {
                                        Text(group).font(.headline).foregroundStyle(group == "Poor" ? .red : .orange)
                                        ForEach(metrics) { metric in HStack { Text(metric.label); Spacer(); Text("\(metric.count)").fontWeight(.semibold) } }
                                    }
                                }
                                Text("Mobile field-data groups are imported from Google Search Console; click the matching Overview metric to inspect any URL samples Google provides.").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("No mobile Core Web Vitals report received yet. Use Sync GSC Core Web Vitals in URLs.").foregroundStyle(.secondary)
                            }
                        }
                    }
                    GroupBox("Google Search Console · organic visibility (last 7 complete days)") {
                        let performance = model.records.filter { $0.isGSCEligible && $0.searchConsolePerformanceChecked }
                        VStack(alignment: .leading, spacing: 6) {
                            if performance.isEmpty {
                                Text("No Search Analytics data yet. Fetch Search Console in URLs; only canonical HTML pages are sent to Google.").foregroundStyle(.secondary)
                            } else {
                                Text("Visible in Top 10: \(performance.filter { $0.searchConsoleQueriesTop10 > 0 }.count) · With clicks: \(performance.filter { $0.searchConsoleClicks7d > 0 }.count) · Without clicks: \(performance.filter { $0.searchConsoleClicks7d == 0 }.count)")
                                Text("Without Top 20 visibility: \(performance.filter { $0.searchConsoleQueryCount > 0 && $0.searchConsoleQueriesTop20 == 0 }.count) · Without search queries: \(performance.filter { $0.searchConsoleQueryCount == 0 }.count)").foregroundStyle(.secondary)
                                let types = Dictionary(grouping: performance, by: \.displayPageType).map { (type: $0.key, clicks: $0.value.reduce(0) { $0 + $1.searchConsoleClicks7d }) }.sorted { $0.clicks > $1.clicks }
                                if !types.isEmpty { Text("Traffic by page type: " + types.map { "\($0.type) \($0.clicks) clicks" }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                                let top = performance.filter { $0.searchConsoleClicks7d > 0 }.sorted { $0.searchConsoleClicks7d > $1.searchConsoleClicks7d }.prefix(10)
                                if !top.isEmpty {
                                    Divider(); Text("Top clicked pages").font(.caption.weight(.semibold))
                                    ForEach(Array(top), id: \.id) { record in HStack { Text(record.url.absoluteString).lineLimit(1); URLActions(url: record.url); Spacer(); Text("\(record.searchConsoleClicks7d) clicks · \(record.searchConsoleQueriesTop10) Top 10 queries").foregroundStyle(.secondary) } }
                                }
                                gscExamples("Pages without clicks", performance.filter { $0.searchConsoleClicks7d == 0 }) { "\($0.searchConsoleQueryCount) query / queries" }
                                gscExamples("Pages without Top 20 visibility", performance.filter { $0.searchConsoleQueryCount > 0 && $0.searchConsoleQueriesTop20 == 0 }) { _ in "best position is past Top 20" }
                                gscExamples("Pages without search queries", performance.filter { $0.searchConsoleQueryCount == 0 }) { _ in "no Search Analytics query in the last 7 complete days" }
                            }
                        }
                    }
                    GroupBox("Analytics") { VStack(alignment: .leading, spacing: 4) { Text("Analytics code detected on \(report.analyticsPages) of \(report.totalHTMLPages) HTML pages."); Text("Detected IDs: \(report.analyticsIDs.isEmpty ? "not found" : report.analyticsIDs.sorted().joined(separator: ", ")).").foregroundStyle(.secondary); Text("Detection is based on the page HTML (gtag, dataLayer and Google tag scripts); it does not confirm that analytics events are successfully sent.").font(.caption).foregroundStyle(.secondary) } }
                    GroupBox("Technical findings") {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(report.findings.filter { !$0.title.localizedCaseInsensitiveContains("redirect") }) { finding in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(finding.severity) · \(finding.title)").fontWeight(.semibold).foregroundStyle(finding.severity == "High" ? .red : finding.severity == "Medium" ? .orange : .secondary)
                                    Text(finding.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 3)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !model.issues.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Crawl issues").font(.title3.weight(.semibold))
                            Text("Problems found during crawling, written for a client report. Each item includes representative affected pages.").foregroundStyle(.secondary)
                            ForEach(model.issues) { issue in
                                AuditIssueCard(issue: issue, records: model.records)
                            }
                        }
                        AuditIssueSegmentation(records: model.records, issues: model.issues)
                    }
                    GroupBox("Site setup and system duplicates") { Text(clientSummary(report)) }
                    GroupBox("PageSpeed Insights") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Checks only the homepage and one representative internal page. Requests run sequentially, wait between calls and are cached.").foregroundStyle(.secondary)
                            Button(model.pageSpeedRunning ? "Checking…" : "Run PageSpeed Insights") { model.runPageSpeed() }.disabled(model.pageSpeedRunning)
                            ForEach(model.pageSpeedResults) { item in HStack { Text(item.strategy.capitalized).font(.caption.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 3).background(.quaternary).clipShape(Capsule()); Text(item.url).lineLimit(1); if let url = URL(string: item.url) { URLActions(url: url) }; Spacer(); if let score = item.score { Text("Performance \(score)"); Text("LCP \(item.lcp) · CLS \(item.cls)").foregroundStyle(.secondary) } else { Text(item.error).foregroundStyle(.orange) } } }
                        }
                    }
                    GroupBox("Visual Audit · Safari / WebKit Compatibility") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("By default one URL is inspected. Its Desktop 1440×900 and Mobile 390×844 renders are divided into viewport blocks; every block receives a Local AI verdict. Review and tick only confirmed defects; those selections are prepared for the future PDF audit.").foregroundStyle(.secondary)
                            Button(model.visualAuditRunning ? "Rendering…" : "Run Visual Audit") { model.runVisualAudit() }.disabled(model.visualAuditRunning || model.records.isEmpty)
                            if model.visualAuditRunning {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(model.visualAuditProgress?.description ?? "Preparing visual audit…").font(.caption.weight(.semibold))
                                        if let progress = model.visualAuditProgress {
                                            Text(progress.url.absoluteString).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                }
                                .padding(9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            if !model.visualAuditResults.isEmpty {
                                let total = model.visualAuditResults.reduce(0) { $0 + $1.blocks.count }
                                Text("\(total) visual blocks analysed · \(model.approvedVisualIssueIDs.count) confirmed for future PDF").font(.caption).foregroundStyle(.secondary)
                                LazyVStack(alignment: .leading, spacing: 12) {
                                    ForEach(model.visualAuditResults) { result in
                                        if !result.comparisonSummary.isEmpty { Text("Desktop ↔ Mobile: \(result.comparisonSummary)").font(.caption).padding(10).background(.quaternary).clipShape(RoundedRectangle(cornerRadius: 8)) }
                                        ForEach(result.blocks) { block in
                                            VisualBlockCard(result: result, block: block, approvedIDs: model.approvedVisualIssueIDs) { id, value in model.setVisualIssueApproved(id, value) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                } else {
                    ContentUnavailableView("Run technical audit", systemImage: "checklist", description: Text("First crawl the site, then press Run Audit."))
                }
            }
            .padding()
        }
    }
    private var auditHeader: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("Audit").font(.title2.weight(.semibold))
                Text("Technical audit and AI-assisted analysis of crawl, backlink and Search Console data.").foregroundStyle(.secondary)
            }
            Spacer()
            Button(model.auditRunning ? "Auditing…" : "Run Audit") { model.runAudit() }.buttonStyle(.borderedProminent).disabled(model.auditRunning || model.records.isEmpty)
            Button("Export Audit PDF") { exportAuditPDF() }.buttonStyle(.borderedProminent).disabled(model.auditReport == nil || model.auditRunning)
            Button(model.aiAuditRunning ? "Running AI Audit…" : "AI Helper") { aiContextExpanded = true }.disabled(model.aiAuditRunning || model.auditReport == nil)
            Button("Export AI Audit PDF") { model.exportAIAuditPDF() }.disabled(model.aiAuditReport == nil || model.aiAuditRunning)
            Button("Reset results", role: .destructive) { model.resetAuditAndCrawl() }
                .disabled(model.auditRunning || model.aiAuditRunning || model.visualAuditRunning || model.pageSpeedRunning)
            if model.auditReport != nil {
                Button("Export developer report") { model.exportTechnicalTasks() }
                    .help("Saves one developer report with High and Medium priority findings.")
                    .disabled(model.auditRunning || model.records.isEmpty)
            }
        }
    }
    private var aiAuditContextControls: some View {
        DisclosureGroup("AI Helper · контекст задачи", isExpanded: $aiContextExpanded) {
            VStack(alignment: .leading, spacing: 12) {
                Text("AI получает весь результат аудита, а затем сам формулирует и проверяет уточняющие вопросы. Выберите только нужный контекст — он влияет на расстановку приоритетов.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(AIAuditScenario.allCases) { scenario in
                    Toggle(scenario.title, isOn: Binding(
                        get: { selectedAIScenarios.contains(scenario.rawValue) },
                        set: { enabled in
                            if enabled { selectedAIScenarios.insert(scenario.rawValue) }
                            else { selectedAIScenarios.remove(scenario.rawValue) }
                        }
                    ))
                    .toggleStyle(.checkbox)
                }
                HStack(spacing: 10) {
                    Button("Прикрепить файл позиций и ключей…") { importPositionsFile() }
                    if let file = importedPositionsFile {
                        Text(file.name).lineLimit(1).foregroundStyle(.secondary)
                        Button("Удалить", role: .destructive) { importedPositionsFile = nil }.controlSize(.small)
                    } else {
                        Text("CSV, TSV или TXT; адреса, ключи и позиции.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("Ваш вопрос для AI").font(.subheadline.weight(.medium))
                    TextEditor(text: $customAIQuestion)
                        .font(.body)
                        .frame(minHeight: 82)
                        .padding(6)
                        .background(.background, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                    Text("Например: «Почему могли снизиться позиции по услугам и с чего начать исправления?»").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button(model.aiAuditRunning ? "AI анализирует…" : "Запустить AI-анализ") {
                        model.runAIAudit(userBrief: AIAuditBrief(
                            scenarios: AIAuditScenario.allCases.filter { selectedAIScenarios.contains($0.rawValue) }.map(\.title),
                            customQuestion: customAIQuestion,
                            positionsFileName: importedPositionsFile?.name ?? "",
                            positionsFileContent: importedPositionsFile?.content ?? ""
                        ))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.aiAuditRunning)
                }
            }
            .padding(.top, 8)
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
    }
    private func exportAuditPDF() {
        guard let report = model.auditReport else { return }
        if let url = ClientPDFReport.export(report: report, records: model.records, issues: model.issues, approvedVisualIDs: model.approvedVisualIssueIDs, startURL: model.startText) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
    private func importPositionsFile() {
        let panel = NSOpenPanel()
        panel.title = "Прикрепить файл позиций и ключей"
        panel.message = "Можно прикрепить CSV, TSV или TXT с адресами, ключами и позициями."
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText, .utf8PlainText, .text]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let limit = 250_000
        let clipped = String(text.prefix(limit))
        importedPositionsFile = .init(name: url.lastPathComponent, content: clipped)
    }
    @ViewBuilder
    private var aiAuditResults: some View {
        if model.aiAuditRunning {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { ProgressView(); Text(stageLabel(model.aiAuditStage)).foregroundStyle(.secondary) }
                stageRow("Link Profile Analysis", stage: .linkAnalysis)
                stageRow("Technical SEO Analysis", stage: .technicalAnalysis)
                stageRow("GSC Analysis", stage: .gscAnalysis)
                stageRow("Agent Deep Analysis", stage: .agentAnalysis)
                stageRow("Verification", stage: .verification)
                stageRow("Executive Summary", stage: .executiveSummary)
            }.padding()
        }
        if let report = model.aiAuditReport {
            GroupBox("Executive summary") { Text(report.executiveSummary).fontWeight(.bold).frame(maxWidth: .infinity, alignment: .leading) }
            if !report.holisticOpinion.isEmpty {
                GroupBox("Цельное мнение о сайте") { Text(report.holisticOpinion).frame(maxWidth: .infinity, alignment: .leading) }
            }
            if !report.developerBrief.isEmpty {
                GroupBox("Коротко для разработчика") { Text(report.developerBrief).frame(maxWidth: .infinity, alignment: .leading) }
            }
            HStack(spacing: 10) {
                AIAuditSummaryCard(title: "Crawl", detail: "\(report.crawlSummary.totalURLs) URLs · \(report.crawlSummary.errorCount) errors\n\(report.crawlSummary.successfulTitledPages) HTML 200 pages with title\nSitemap: \(report.crawlSummary.sitemapAvailable ? "\(report.crawlSummary.sitemapURLs) URLs" : "not found")")
                AIAuditSummaryCard(title: "Backlinks", detail: "\(report.backlinkSummary.totalBacklinks) active links\n\(report.backlinkSummary.referringDomains) referring domains")
                AIAuditSummaryCard(title: "Search Console", detail: report.searchConsoleSummary.available ? "\(report.searchConsoleSummary.indexedPages) indexed · \(report.searchConsoleSummary.notIndexedPages) not indexed\n\(report.searchConsoleSummary.clicks7d) clicks · \(report.searchConsoleSummary.impressions7d) impressions" : "Unavailable\n\(report.searchConsoleSummary.unavailableReason)")
            }
            GroupBox("Анализ ссылочного профиля") { Text(report.backlinkAnalysis).frame(maxWidth: .infinity, alignment: .leading) }
            GroupBox("Технические ошибки") { Text(report.technicalAnalysis).frame(maxWidth: .infinity, alignment: .leading) }
            GroupBox("Ошибки Search Console") { Text(report.searchConsoleAnalysis).frame(maxWidth: .infinity, alignment: .leading) }
            GroupBox("Page Weight · ShareSpider recommendations") {
                let metrics = report.technicalIssuesDetail.pageMetrics
                VStack(alignment: .leading, spacing: 5) {
                    Text("Median page weight: \(ByteCountFormatter.string(fromByteCount: Int64(metrics.medianWeight), countStyle: .file)) · Heavy: \(metrics.heavyPages) · Abnormally heavy: \(metrics.abnormalPages)")
                    if !metrics.typeMedians.isEmpty { Text(metrics.typeMedians.map { "\($0.type): \(ByteCountFormatter.string(fromByteCount: Int64($0.count), countStyle: .file))" }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                    ForEach(metrics.examples, id: \.self) { Text($0).font(.caption).lineLimit(1) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox("AI Parsability · ShareSpider assessment") {
                let metrics = report.technicalIssuesDetail.pageMetrics
                VStack(alignment: .leading, spacing: 5) {
                    Text("AI friendly: \(metrics.aiFriendly) · Heavy: \(metrics.aiHeavy) · Very heavy: \(metrics.aiVeryHeavy)")
                    Text("Median HTML: \(ByteCountFormatter.string(fromByteCount: Int64(metrics.medianHTML), countStyle: .file)) · median HTML context: \(metrics.medianTokens) tokens · median DOM: \(metrics.medianDOM) nodes").font(.caption).foregroundStyle(.secondary)
                    Text("Potential parsing obstacles — large DOM: \(metrics.largeDOM), low content/HTML: \(metrics.lowContentRatio), large inline data: \(metrics.largeInlineData). This is a ShareSpider assessment, not an official limit for every AI system.").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if !report.findings.isEmpty { Text("Findings").font(.title3.weight(.semibold)) }
            ForEach(report.findings) { finding in
                GroupBox {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(finding.severity) · \(finding.category)").font(.caption.weight(.bold)).foregroundStyle(finding.severity == "High" ? .red : finding.severity == "Medium" ? .orange : .secondary)
                        Text(finding.title).font(.headline); Text(finding.summary).foregroundStyle(.secondary)
                        ForEach(finding.affectedURLs.prefix(5), id: \.self) { text in if let url = URL(string: text) { Link(text, destination: url).font(.caption).lineLimit(1) } }
                        Text("Recommendation: \(finding.recommendation)").font(.subheadline.weight(.medium))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text("\(AIProviderSettings.load().agent.title) Deep Analysis · \(report.customAnalyses.count) custom analyses").font(.title3.weight(.semibold))
            if report.customAnalyses.isEmpty {
                Text("No custom analyses were generated. The audit data did not reveal anomalies requiring deeper investigation.").foregroundStyle(.secondary)
            }
            ForEach(report.confirmedFindings) { analysis in
                GroupBox {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(analysis.status).font(.caption.weight(.bold)).foregroundStyle(analysis.status == "Confirmed" ? .green : .orange)
                        Text(analysis.question).font(.headline)
                        Text(analysis.finalConclusion).frame(maxWidth: .infinity, alignment: .leading)
                        Text("Confidence: \(analysis.confidence) · Model: \(analysis.modelUsed)").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if !report.probableFindings.isEmpty {
                Text("Probable findings — require review").font(.headline)
                ForEach(report.probableFindings) { analysis in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Probable · \(analysis.confidence) confidence").font(.caption.weight(.bold)).foregroundStyle(.orange)
                            Text(analysis.question).font(.headline)
                            Text(analysis.finalConclusion).frame(maxWidth: .infinity, alignment: .leading)
                            Text("Evidence: \(analysis.codexVerification)").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if !report.rejectedFindings.isEmpty {
                Text("Rejected findings").font(.headline)
                ForEach(report.rejectedFindings) { analysis in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(analysis.question).font(.headline)
                            Text(analysis.codexVerification).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if !report.verifiedSummary.isEmpty { GroupBox("Verified Summary") { Text(report.verifiedSummary).fontWeight(.bold).frame(maxWidth: .infinity, alignment: .leading) } }
        } else if !model.aiAuditRunning { ContentUnavailableView("Use AI Helper", systemImage: "sparkles", description: Text("First crawl the site, then run the AI audit. It remains useful without an API key using its built-in fallback.")) }
    }
    @ViewBuilder
    private func stageRow(_ title: String, stage: AIAuditStage) -> some View {
        let current = model.aiAuditStage == stage
        let done = stageOrderIndex(model.aiAuditStage) > stageOrderIndex(stage)
        HStack(spacing: 8) {
            if done { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            else if current { ProgressView().controlSize(.small) }
            else { Image(systemName: "circle").foregroundStyle(.tertiary) }
            Text(title).foregroundStyle(current ? .primary : .secondary)
        }
    }
    private func stageOrderIndex(_ stage: AIAuditStage) -> Int {
        switch stage { case .notStarted, .collectingData: 0; case .linkAnalysis: 1; case .technicalAnalysis: 2; case .gscAnalysis: 3; case .agentAnalysis: 4; case .verification: 5; case .executiveSummary: 6; case .complete: 7 }
    }
    private func stageLabel(_ stage: AIAuditStage) -> String {
        switch stage { case .collectingData: "Collecting audit data…"; case .linkAnalysis: "Analyzing link profile…"; case .technicalAnalysis: "Analyzing technical SEO…"; case .gscAnalysis: "Analyzing Search Console…"; case .agentAnalysis: "Running \(AIProviderSettings.load().agent.title) deep analysis…"; case .verification: "Verifying findings…"; case .executiveSummary: "Writing executive summary…"; case .complete: "AI audit complete"; default: "Preparing AI audit…" }
    }
    @ViewBuilder
    private func gscExamples(_ title: String, _ records: [CrawlRecord], detail: @escaping (CrawlRecord) -> String) -> some View {
        if !records.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(title) · \(records.count)").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                ForEach(records.prefix(10)) { record in
                    HStack(spacing: 5) {
                        Text(record.url.absoluteString).font(.caption).lineLimit(1)
                        URLActions(url: record.url)
                        Text(detail(record)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
    }
    private func clientSummary(_ report: AuditReport) -> String { let mirror = report.findings.contains { $0.title.contains("mirror") } ? "Mirror configuration needs attention." : "The primary site mirror is configured consistently."; let duplicates = report.findings.contains { $0.title.contains("duplicate") } ? " Indexable technical URLs were found; configure redirects and remove them from internal links and sitemaps." : " No indexable technical duplicates were detected in crawled URLs."; return mirror + duplicates }
    private func mirrorCode(_ result: MirrorResult) -> String { guard !result.redirectStatuses.isEmpty else { return result.status.map(String.init) ?? "No response" }; return result.redirectStatuses.map(String.init).joined(separator: " → ") + " → " + (result.status.map(String.init) ?? "?") }
}

private struct AIAuditSummaryCard: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased()).font(.caption.weight(.bold)).foregroundStyle(.secondary)
            Text(detail).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10).frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct SitemapAuditView: View {
    let sitemap: SitemapAudit
    var body: some View {
        GroupBox("XML sitemap analysis") {
            VStack(alignment: .leading, spacing: 6) {
                if !sitemap.error.isEmpty { Text(sitemap.error).foregroundStyle(.red) }
                else {
                    Text("Found \(sitemap.roots.count) root sitemap\(sitemap.roots.count == 1 ? "" : "s") · \(sitemap.documents.count) XML file\(sitemap.documents.count == 1 ? "" : "s") · \(sitemap.urls.count) page URL\(sitemap.urls.count == 1 ? "" : "s")")
                    if sitemap.nestedCount > 0 { Text("Multi-level structure: \(sitemap.nestedCount) sitemap index file\(sitemap.nestedCount == 1 ? "" : "s") was expanded recursively.").foregroundStyle(.secondary) }
                    ForEach(sitemap.documents) { SitemapDocumentRow(document: $0) }
                    let multiple = sitemap.urlSources.filter { $0.value.count > 1 }
                    if !multiple.isEmpty { Text("Warning: \(multiple.count) URL(s) occur in more than one sitemap.").foregroundStyle(.orange) }
                    if sitemap.documents.contains(where: { $0.urlCount > 50_000 }) { Text("Warning: an XML sitemap has more than 50,000 URLs.").foregroundStyle(.orange) }
                    if sitemap.documents.contains(where: { $0.byteSize > 50 * 1_024 * 1_024 }) { Text("Warning: an XML sitemap is larger than 50 MB.").foregroundStyle(.orange) }
                    Divider()
                    SitemapSummaryView(summary: sitemap.summary)
                    if !sitemap.notCrawled.isEmpty {
                        Text("URLs in sitemap but not found in crawl: \(sitemap.notCrawled.count)").foregroundStyle(.orange)
                        ForEach(Array(sitemap.notCrawled.prefix(10)), id: \.self) { value in Text("• \(value)").font(.caption).lineLimit(1) }
                    }
                    let broken = sitemap.checks.filter { !$0.error.isEmpty || (($0.status ?? 0) / 100 != 2) }
                    if !broken.isEmpty {
                        Text("Broken sitemap URLs (direct check): \(broken.count)").foregroundStyle(.red)
                        ForEach(broken.prefix(10)) { item in HStack { Text("• \(item.url.absoluteString)").font(.caption).lineLimit(1); URLActions(url: item.url); Spacer(); Text(item.status.map(String.init) ?? item.error).font(.caption).foregroundStyle(.red) } }
                    }
                }
            }
        }
    }
}

private struct SitemapSummaryView: View {
    let summary: SitemapSummary
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Sitemap summary").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                metric("Non-canonical", summary.nonCanonical, color: .orange)
                metric("Broken", summary.broken, color: .red)
                metric("Redirects", summary.redirects, color: .orange)
                metric("Missing from sitemap", summary.missingFromSitemap, color: .orange)
                metric("Isolated in sitemap", summary.isolated, color: .orange)
            }
        }
    }
    private func metric(_ title: String, _ value: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text("\(value)").font(.title3.weight(.bold)).foregroundStyle(value == 0 ? .green : color); Text(title).font(.caption2).foregroundStyle(.secondary) }
    }
}

private struct SitemapDocumentRow: View {
    let document: SitemapDocument
    var body: some View {
        HStack(alignment: .top) {
            Text(document.type == "sitemapindex" ? "Index" : "URL set").font(.caption.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 3).background(.quaternary).clipShape(Capsule())
            Text(document.url.absoluteString).lineLimit(1); URLActions(url: document.url); Spacer()
            if document.error.isEmpty {
                Text("\(document.urlCount) URLs · \(ByteCountFormatter.string(fromByteCount: Int64(document.byteSize), countStyle: .file))").font(.caption).foregroundStyle(.secondary)
            } else {
                Text(document.error).font(.caption).foregroundStyle(.red)
            }
        }
    }
}

private struct HreflangAuditView: View {
    let results: [HreflangResult]
    var body: some View {
        GroupBox("hreflang validation") {
            if results.isEmpty { Text("No hreflang alternate links were found on crawled HTML pages.").foregroundStyle(.secondary) }
            else {
                VStack(alignment: .leading, spacing: 6) {
                    let problems = results.filter { isProblem($0) }
                    HStack(spacing: 14) {
                        Text("Checked: \(results.count)")
                        Text("Problems: \(problems.count)").foregroundStyle(problems.isEmpty ? .green : .orange)
                        Text("Final 200: \(results.count - results.filter { ($0.status ?? 0) / 100 != 2 || !$0.resolvesToDeclaredTarget }.count)").foregroundStyle(.secondary)
                        Text("Missing return links: \(results.filter { $0.returnLinkCheckable && !$0.reciprocal }.count)").foregroundStyle(.secondary)
                    }.font(.caption)
                    if problems.isEmpty { Text("All checked hreflang targets are final 200 URLs and have valid return links.").foregroundStyle(.green) }
                    else {
                        Text("Problem examples (up to 10)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(problems.prefix(10)) { result in HreflangResultRow(result: result) }
                        if problems.count > 10 { Text("and \(problems.count - 10) more problem(s)").font(.caption).foregroundStyle(.secondary) }
                    }
                    Text("Correct hreflang links are verified but not listed here, so the audit remains focused on items that need attention.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
    private func isProblem(_ result: HreflangResult) -> Bool { (result.status ?? 0) / 100 != 2 || !result.resolvesToDeclaredTarget || (result.returnLinkCheckable && !result.reciprocal) || !result.validCode || !result.selfReference || result.targetNoindex || result.duplicateCode || result.conflict || !result.languageMatches }
}

private struct HreflangResultRow: View {
    let result: HreflangResult
    private var problem: Bool { (result.status ?? 0) / 100 != 2 || !result.resolvesToDeclaredTarget || (result.returnLinkCheckable && !result.reciprocal) || !result.validCode || !result.selfReference || result.targetNoindex || result.duplicateCode || result.conflict || !result.languageMatches }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(result.code).font(.caption.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 3).background(.quaternary).clipShape(Capsule()); Text(result.target.absoluteString).lineLimit(1); URLActions(url: result.target); Spacer(); Text(result.status.map(String.init) ?? "Error").foregroundStyle(problem ? .red : .green) }
            Text("Source: \(result.source.absoluteString) · \(result.returnLinkCheckable ? (result.reciprocal ? "return link found" : "return link missing") : "return link not verified")\(result.selfReference ? " · self-reference found" : " · self-reference missing")\(!result.validCode ? " · invalid language/region code" : "")\(result.duplicateCode ? " · duplicate code" : "")\(result.conflict ? " · conflicting target" : "")\(result.targetNoindex ? " · target noindex" : "")\(!result.languageMatches ? " · html lang \(result.targetLanguage) differs from hreflang" : "")\(!result.resolvesToDeclaredTarget ? " · redirects to \(result.finalURL?.absoluteString ?? result.error)" : "")").font(.caption).foregroundStyle(problem ? .orange : .secondary).lineLimit(2)
        }
    }
}

struct VisualFindingCard: View {
    let result: VisualAuditResult
    let issue: VisualIssue
    let approved: Bool
    let setApproved: (Bool) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Group {
                if let image = NSImage(contentsOfFile: issue.evidencePath.isEmpty ? result.previewPath : issue.evidencePath) {
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 280, height: 190).background(Color.black.opacity(0.04))
                } else {
                    ContentUnavailableView("Screenshot unavailable", systemImage: "photo")
                        .frame(width: 280, height: 190)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 7) {
                HStack { Text(issue.type).font(.headline).foregroundStyle(issue.source == "Local model" ? .red : .orange); Spacer(); Toggle("Include in PDF", isOn: Binding(get: { approved }, set: setApproved)).toggleStyle(.checkbox).controlSize(.small) }
                Text(issue.detail).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) { Text(viewportLabel).font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(.quaternary).clipShape(Capsule()); Text(issue.source).font(.caption).foregroundStyle(.secondary) }
                HStack(alignment: .firstTextBaseline) { Text(result.url.absoluteString).font(.caption).lineLimit(2).textSelection(.enabled); URLActions(url: result.url) }
                if !issue.evidencePath.isEmpty { Button("Open block screenshot") { let url = URL(fileURLWithPath: issue.evidencePath); if !NSWorkspace.shared.open(url) { NSWorkspace.shared.activateFileViewerSelecting([url]) } }.controlSize(.small) }
            }
        }
        .padding(12)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(approved ? Color.accentColor : Color.gray.opacity(0.25), lineWidth: approved ? 2 : 1))
    }
    private var viewportLabel: String { result.viewport == "Mobile" ? "Mobile · 390 × 844" : "Desktop · 1440 × 900" }
}

struct VisualBlockCard: View {
    let result: VisualAuditResult
    let block: VisualBlock
    let approvedIDs: Set<UUID>
    let setApproved: (UUID, Bool) -> Void
    private var needsReview: Bool { block.verdict == "Needs review" }
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if let image = NSImage(contentsOfFile: block.screenshotPath) {
                Image(nsImage: image).resizable().scaledToFit().frame(width: 300, height: 220).background(Color.black.opacity(0.04)).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack { Text("Block \(block.index) · \(block.verdict)").font(.headline).foregroundStyle(block.verdict == "All good" ? .green : needsReview ? .orange : .secondary); Spacer(); if needsReview { ForEach(block.issues) { issue in Toggle("Include in PDF", isOn: Binding(get: { approvedIDs.contains(issue.id) }, set: { setApproved(issue.id, $0) })).toggleStyle(.checkbox).controlSize(.small) } } }
                Text(block.detail).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) { Text(result.viewport == "Mobile" ? "Mobile · 390 × 844" : "Desktop · 1440 × 900").font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(.quaternary).clipShape(Capsule()); Text(block.source).font(.caption).foregroundStyle(.secondary) }
                HStack { Text(result.url.absoluteString).font(.caption).lineLimit(1).textSelection(.enabled); URLActions(url: result.url) }
            }
        }
        .padding(12).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(needsReview ? Color.orange.opacity(0.5) : Color.gray.opacity(0.2)))
    }
}

struct VisualScreenshotTile: View {
    let result: VisualAuditResult
    let open: () -> Void
    var body: some View { Button(action: open) { VStack(alignment: .leading, spacing: 6) { Group { if !result.previewPath.isEmpty, let image = NSImage(contentsOfFile: result.previewPath) { Image(nsImage: image).resizable().scaledToFill() } else if !result.screenshotPath.isEmpty { AnnotatedVisualScreenshot(result: result, contentMode: .fill) } else { ZStack { Color.gray.opacity(0.15); Image(systemName: "exclamationmark.triangle").font(.title).foregroundStyle(.orange) } } }.frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 8)); Text("\(result.viewport) · \(result.url.host ?? result.url.absoluteString)").lineLimit(1).font(.caption.weight(.semibold)); Text(result.error.isEmpty ? "\(result.issues.count) visual issue\(result.issues.count == 1 ? "" : "s")" : result.error).lineLimit(2).font(.caption).foregroundStyle(result.error.isEmpty ? Color.secondary : Color.red); Text(result.usedLocalModel ? "Local AI" : "WebKit fallback · AI unavailable").lineLimit(1).font(.caption2).foregroundStyle(result.usedLocalModel ? .green : .orange) }.padding(8).background(.background).clipShape(RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary)) }.buttonStyle(.plain) }
}

struct VisualScreenshotDetail: View {
    let result: VisualAuditResult
    @Environment(\.dismiss) private var dismiss
    var body: some View { VStack(alignment: .leading, spacing: 10) { HStack { VStack(alignment: .leading) { Text("\(result.viewport) · \(result.url.absoluteString)").font(.headline); Text("\(result.issues.count) visual issues · numbered markers match the list below · full-page capture").font(.caption).foregroundStyle(.secondary) }; Spacer(); Button("Open file") { openScreenshotFile() }; Button("Done") { dismiss() } }; Text(result.aiStatus).font(.caption).foregroundStyle(result.usedLocalModel ? .green : .orange).textSelection(.enabled); if !result.usedLocalModel { Text("The items below are WebKit fallback checks, not AI findings. Configure and start the local Ollama model to receive AI conclusions.").font(.caption).foregroundStyle(.secondary) }; if !result.screenshotPath.isEmpty { ScrollView([.horizontal, .vertical]) { AnnotatedVisualScreenshot(result: result, contentMode: .fit).frame(width: displayWidth, height: displayHeight) } } else { ContentUnavailableView("Screenshot unavailable", systemImage: "photo") }; Divider(); ScrollView { ForEach(Array(result.issues.enumerated()), id: \.element.id) { index, issue in VStack(alignment: .leading, spacing: 2) { Text("\(index + 1). \(issue.type)").font(.caption.weight(.semibold)).foregroundStyle(issue.source == "Local model" ? .red : .orange); Text(issue.detail).font(.caption); Text("Source: \(issue.source) · area: \(issue.selector)").font(.caption2).foregroundStyle(.secondary) }.padding(.vertical, 3) } } }.padding().frame(minWidth: 760, minHeight: 600) }
    private var displayWidth: CGFloat { result.viewport == "Mobile" ? 700 : 1_100 }
    private var displayHeight: CGFloat { let width = max(result.screenshotWidth, 1); return displayWidth * CGFloat(result.screenshotHeight / width) }
    private func openScreenshotFile() { let path = FileManager.default.fileExists(atPath: result.screenshotPath) ? result.screenshotPath : result.previewPath; guard !path.isEmpty else { return }; let url = URL(fileURLWithPath: path); if !NSWorkspace.shared.open(url) { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
}

/// Renders the captured page with numbered rectangles for every visual finding.
/// The labels deliberately use the same order as the list in `VisualScreenshotDetail`.
struct AnnotatedVisualScreenshot: View {
    let result: VisualAuditResult
    let contentMode: ContentMode

    private var screenshotSize: CGSize {
        if result.screenshotWidth > 0, result.screenshotHeight > 0 {
            return CGSize(width: result.screenshotWidth, height: result.screenshotHeight)
        }
        return result.viewport == "Mobile" ? CGSize(width: 390, height: 844) : CGSize(width: 1440, height: 900)
    }

    var body: some View {
        GeometryReader { proxy in
            if let image = NSImage(contentsOfFile: result.screenshotPath) {
                ZStack(alignment: .topLeading) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                    ForEach(Array(result.issues.enumerated()), id: \.element.id) { index, issue in
                        marker(number: index + 1, issue: issue, in: proxy.size)
                    }
                }
                .clipped()
            }
        }
    }

    @ViewBuilder
    private func marker(number: Int, issue: VisualIssue, in size: CGSize) -> some View {
        let left = max(0, min(issue.x, Double(screenshotSize.width - 1))) / screenshotSize.width * size.width
        let top = max(0, min(issue.y, Double(screenshotSize.height - 1))) / screenshotSize.height * size.height
        let width = max(28, min(issue.width > 0 ? issue.width : 90, Double(screenshotSize.width))) / screenshotSize.width * size.width
        let height = max(24, min(issue.height > 0 ? issue.height : 36, Double(screenshotSize.height))) / screenshotSize.height * size.height
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3).stroke(.red, lineWidth: 2).frame(width: width, height: height)
            Text("\(number)").font(.caption2.bold()).foregroundStyle(.white).padding(4).background(.red).clipShape(Circle())
        }
        .offset(x: left, y: top)
    }
}

struct AuditIssueCard: View {
    let issue: Issue
    let records: [CrawlRecord]
    private var examples: [CrawlRecord] { Array(records.filter { issue.urlIDs.contains($0.id) }.prefix(10)) }
    private var externalExamples: [String] { Array(issue.externalURLs.prefix(10)) }
    private var isTitleProblem: Bool { issue.name.localizedCaseInsensitiveContains("title") }
    private var isImageAltProblem: Bool { issue.name == "Images without alt text" }
    private var isEmbeddedImageProblem: Bool { isImageAltProblem || issue.name == "Images over 100 KB" }
    private var isImageResourceProblem: Bool { issue.name == "Broken image resources" || issue.name == "Heavy image resources" }
    private var isRedirectProblem: Bool { issue.name.localizedCaseInsensitiveContains("redirect") }
    private var isMetadataProblem: Bool {
        issue.name.localizedCaseInsensitiveContains("title") || issue.name.localizedCaseInsensitiveContains("meta description")
    }
    private var isSchemaProblem: Bool { issue.name.localizedCaseInsensitiveContains("schema") || issue.name.localizedCaseInsensitiveContains("structured data") }
    private var isPageWeightIssue: Bool { issue.name.localizedCaseInsensitiveContains("page weight") }
    private var isAIParsabilityIssue: Bool { issue.name.localizedCaseInsensitiveContains("ai:") }
    private var isMetricsIssue: Bool { isPageWeightIssue || isAIParsabilityIssue }
    private var pageWeightMedians: [String: Int] { PageMetricsAnalyzer.typeMedians(records) }
    private var description: String {
        switch issue.name {
        case "Internal server/client errors": return "These pages return an error or could not be loaded. Search engines and visitors may be unable to access their content."
        case "Broken image resources": return "Image files could not be loaded or return an HTTP error. Replace broken source URLs or restore the missing files."
        case "Heavy image resources": return "These image files exceed 100 KB. Compress, resize or serve modern formats to reduce page weight and loading time."
        case "Missing page title": return "Pages have no title tag. Add a unique, descriptive title in the HTML head for each affected page."
        case "Missing meta description": return "Pages have no meta description. Add concise unique descriptions to improve how pages are presented in search results."
        case "Missing H1": return "Pages do not contain a primary H1 heading. Add one clear page-level heading that matches the page topic."
        case "Missing canonical": return "Pages do not declare a canonical URL. Add a canonical tag to help consolidate duplicate signals."
        case "Title too long": return "Titles exceed the recommended length and may be truncated in search results. Shorten them while retaining the primary topic."
        case "Title too short": return "Titles are too short to communicate the page topic clearly. Expand them with a unique descriptive phrase."
        case "Low content": return "Pages contain little visible text. Review whether more useful, original content is needed or whether the page should be excluded from indexing."
        case "HTTP URL": return "Pages are available via unencrypted HTTP. Redirect them permanently to the preferred HTTPS version."
        case "URL with parameters": return "Parameterized URLs were found. Check canonical tags, internal links and indexability to avoid duplicate pages."
        case "Images without alt text": return "Images have no alternative text. Add useful alt attributes for accessibility and image search context."
        case "Missing security headers": return "One or more recommended HTTPS security headers are missing. Configure them at the web server or CDN level."
        case "Internal redirects (3xx)": return "Internal links point to URLs that redirect before loading the final page. Update internal links to use the final URL directly, avoiding unnecessary crawl and page-load hops."
        case "WordPress technical head links": return "The WordPress template exposes service and duplicate-link tags in the HTML head. Remove unused RSS/comments feeds, RSD/XML-RPC discovery, shortlinks and WordPress version generator tags from the public code."
        case "Pages without JSON-LD structured data": return "These pages do not contain JSON-LD schema markup. Add relevant schema.org markup to help search engines understand page entities and content."
        case "Missing Organization / Business schema": return "No Organization or LocalBusiness structured data was found on the crawled site. Add it, normally on the home page or site-wide template, with name, URL, logo and contact details."
        case "Missing BreadcrumbList schema": return "No BreadcrumbList structured data was found. Add breadcrumb schema to eligible navigational pages so search engines can understand page hierarchy."
        case "Page Weight: Heavy Pages": return "These HTML pages exceed the ShareSpider page-weight recommendation. The resource breakdown below identifies what contributes most."
        case "Page Weight: Abnormally Heavy Pages": return "These pages are materially heavier than the median for their Page Type. Compare the breakdown with the template median before optimising."
        case "AI: Heavy for AI Parsing": return "These pages exceed ShareSpider Easy Parsing recommendations for HTML size, token estimate, DOM size, inline data or content ratio."
        case "AI: Very Heavy for AI Parsing": return "These pages exceed the critical ShareSpider Easy Parsing recommendation and may be inefficient for external AI/LLM parsers."
        default: return "This issue requires review. Inspect the affected URLs and apply a consistent technical SEO fix."
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(issue.name).font(.headline); Spacer(); Text(issue.priority.uppercased()).font(.caption.weight(.bold)).foregroundStyle(issue.priority == "High" ? .red : issue.priority == "Medium" ? .orange : .secondary); Text("\(issue.count) URLs").font(.caption).foregroundStyle(.secondary) }
            Text(description).foregroundStyle(.secondary)
            if !examples.isEmpty || !externalExamples.isEmpty {
                Divider()
                Text("Examples (up to 10)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if !externalExamples.isEmpty {
                    ForEach(externalExamples, id: \.self) { value in
                        HStack { Text("•").foregroundStyle(.secondary); Text(value).font(.caption).textSelection(.enabled); if let url = URL(string: value) { URLActions(url: url) } }
                    }
                } else if isEmbeddedImageProblem {
                    ForEach(Array(examples.flatMap { page in page.images.filter { isImageAltProblem ? $0.alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : $0.size > 100_000 }.map { "\(page.url.absoluteString)\nImage: \($0.url)\(isImageAltProblem ? "" : " (\(ByteCountFormatter.string(fromByteCount: Int64($0.size), countStyle: .file)))")" } }.prefix(10)), id: \.self) { example in
                        Text("• \(example)").font(.caption).textSelection(.enabled)
                    }
                } else {
                    ForEach(examples) { record in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline) { Text("•").foregroundStyle(.secondary); Text(record.url.absoluteString).font(.caption).textSelection(.enabled); URLActions(url: record.url); Spacer(minLength: 8); Text(record.transportLabel).font(.caption).foregroundStyle(record.transportUsed == "cdp" ? .blue : .secondary); Text(record.statusText).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                            if isSchemaProblem { Text(record.schemaTypes.isEmpty ? "JSON-LD schema not found" : "JSON-LD: \(record.schemaTypes.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary).padding(.leading, 14).textSelection(.enabled) }
                            else if issue.name == "WordPress technical head links" { Text(record.wordPressHeadFindings.joined(separator: " · ")).font(.caption).foregroundStyle(.orange).padding(.leading, 14).textSelection(.enabled) }
                            else if isRedirectProblem, let source = record.redirectSources.first { Text("Redirect: \(source.absoluteString) → \(record.url.absoluteString)").font(.caption).foregroundStyle(.orange).padding(.leading, 14).textSelection(.enabled) }
                            else if isTitleProblem { Text("Title (\(record.title.count)): \(record.title.isEmpty ? "missing" : record.title)").font(.caption).foregroundStyle(.secondary).padding(.leading, 14).textSelection(.enabled) }
                            else if isImageResourceProblem { Text("\(record.contentType) · \(record.size > 0 ? ByteCountFormatter.string(fromByteCount: Int64(record.size), countStyle: .file) : "size unavailable")").font(.caption).foregroundStyle(record.statusCode.map { $0 >= 400 } == true ? .red : .secondary).padding(.leading, 14) }
                            else if isMetricsIssue { PageMetricsAuditDetail(record: record, median: pageWeightMedians[record.pageType], showAI: isAIParsabilityIssue).padding(.leading, 14) }
                            // A title/description problem belongs to the page
                            // itself; referrer URLs are noise in these audit
                            // cards. Keep link sources for link/directive and
                            // response-code problems, where they are actionable.
                            if !isMetadataProblem && !isMetricsIssue && !record.foundOnURLs.isEmpty { FoundOnLinks(urls: record.foundOnURLs).padding(.leading, 14) }
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary, lineWidth: 1))
    }
}

private struct PageMetricsAuditDetail: View {
    let record: CrawlRecord
    let median: Int?
    let showAI: Bool
    @State private var expanded = false
    private func size(_ value: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file) }
    private var multiplier: String {
        guard let median, median > 0 else { return "" }
        return String(format: " · %.1f× median", Double(record.pageWeight) / Double(median))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if showAI {
                Text("HTML \(size(record.htmlSize)) · recommended ≤ 600 KB · \(record.estimatedHTMLTokens / 1_000)K tokens, DOM \(record.domNodeCount), inline JS \(size(record.inlineJavaScriptSize)), embedded JSON \(size(record.embeddedJSONSize)), content ratio \(Int(record.contentToHTMLRatio * 100))%")
                    .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            } else {
                Text("\(size(record.pageWeight)) · median \(median.map(size) ?? "—")\(multiplier) · primary cause: \(record.primaryWeightCause)")
                    .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                Text("Images \(size(record.imageResourceSize)), JS \(size(record.javascriptResourceSize)), HTML \(size(record.htmlSize)), CSS \(size(record.cssResourceSize)), Fonts \(size(record.fontResourceSize))")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Button(expanded ? "Read less" : "Read more") { expanded.toggle() }.buttonStyle(.link).font(.caption)
            if expanded {
                Text("Requests \(record.resourceRequestCount) · third-party \(size(record.thirdPartyResourceSize)) · inline CSS \(size(record.inlineCSSSize)) · JSON-LD \(size(record.embeddedJSONSize)) · extracted text \(size(record.extractedTextSize))")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                ForEach(Array(record.pageResources.prefix(10)), id: \.url) { resource in
                    Text("\(resource.kind) · \(size(resource.size))\(resource.thirdParty ? " · third-party" : "") · \(resource.url)")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled)
                }
            }
        }
    }
}

/// Shows which kinds of page carry each problem without duplicating the full
/// example cards. This helps a client see whether a fix belongs to services,
/// articles, categories, or another template.
private struct AuditIssueSegmentation: View {
    private struct Segment: Identifiable {
        let type: String
        let issues: [Issue]
        var id: String { type }
    }

    let records: [CrawlRecord]
    let issues: [Issue]

    private var segments: [Segment] {
        let pages = records.filter { $0.isSEOPage }
        let types = Set(pages.map(\.displayPageType)).sorted()
        return types.compactMap { type in
            let ids = Set(pages.filter { $0.displayPageType == type }.map(\.id))
            let matching = issues.compactMap { issue -> Issue? in
                let affected = issue.urlIDs.filter { ids.contains($0) }
                guard !affected.isEmpty else { return nil }
                return Issue(name: issue.name, type: issue.type, priority: issue.priority, urlIDs: affected)
            }
            return matching.isEmpty ? nil : Segment(type: type, issues: matching.sorted { $0.count > $1.count })
        }
    }

    var body: some View {
        GroupBox("Issue segmentation by page type") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Shows which page templates are affected; this does not run another crawl.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(segments) { segment in
                    DisclosureGroup("\(segment.type) · \(segment.issues.reduce(0) { $0 + $1.count }) affected issue occurrences") {
                        ForEach(segment.issues) { issue in
                            HStack {
                                Text(issue.name)
                                Spacer()
                                Text("\(issue.count)")
                                    .monospacedDigit()
                                    .foregroundStyle(issue.priority == "High" ? .red : issue.priority == "Medium" ? .orange : .secondary)
                            }
                            .font(.caption)
                        }
                    }
                }
            }
        }
    }
}

struct URLsView: View {
    @ObservedObject var model: CrawlViewModel
    @State private var query = ""; @State private var selection = Set<UUID>(); @State private var filter = "All"
    private var visible: [CrawlRecord] { model.records.filter { record in
        !record.isImageCandidate && !record.isPDFResource &&
        (model.overviewSelectionName == nil || model.overviewSelectionIDs.contains(record.id)) &&
        (filter == "All" || (filter == "Errors" && (!record.error.isEmpty || (record.statusCode ?? 0) >= 400)) || (filter == "HTML" && record.isHTML)) &&
        (query.isEmpty || record.url.absoluteString.localizedCaseInsensitiveContains(query) || record.title.localizedCaseInsensitiveContains(query))
    } }
    private var selectedVisible: [CrawlRecord] { visible.filter { selection.contains($0.id) } }
    private var visibleCSVRows: [[String]] {
        visible.map { record in
            [
                record.url.absoluteString, record.statusText, record.transportLabel,
                record.contentType, record.indexability, record.title,
                record.displayPageType,
                record.pageWeight > 0 ? ByteCountFormatter.string(fromByteCount: Int64(record.pageWeight), countStyle: .file) : "",
                record.transferredSize > 0 ? ByteCountFormatter.string(fromByteCount: Int64(record.transferredSize), countStyle: .file) : "",
                record.htmlSize > 0 ? ByteCountFormatter.string(fromByteCount: Int64(record.htmlSize), countStyle: .file) : ""
            ]
        }
    }
    var body: some View {
        VStack(spacing: 8) {
        HStack {
            VStack(alignment: .leading) {
                Text("URLs").font(.title2.weight(.semibold))
                if let metric = model.overviewSelectionName { Text("Overview filter: \(metric) (\(model.overviewSelectionIDs.count))").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if model.overviewSelectionName != nil { Button("Clear overview filter") { model.clearOverviewSelection() }.controlSize(.small) }
            Button("Select all") { selection = Set(visible.map(\.id)) }.disabled(visible.isEmpty)
            Button("Copy selected") { URLListTransfer.copy(selectedVisible.map { $0.url.absoluteString }) }.disabled(selectedVisible.isEmpty)
            Button("Copy all") { URLListTransfer.copy(visible.map { $0.url.absoluteString }) }.disabled(visible.isEmpty)
            Button("Export all") { URLListTransfer.export(name: "SEOSpiderAgent-URLs.csv", header: ["URL", "Status", "Source", "Content type", "Indexability", "Title", "Page type", "Page weight", "Transferred", "Decoded HTML"], rows: visibleCSVRows) }.disabled(visible.isEmpty)
            Button(model.searchConsoleRunning ? "Checking Search Console…" : "Fetch Search Console") { model.inspectSearchConsole(urlIDs: Set(visible.map(\.id))) }.disabled(model.searchConsoleRunning || visible.isEmpty).help("Checks only URLs currently shown in the table")
            Button(model.gscChromePageIndexingSyncRunning ? "Syncing Page Indexing…" : "Sync GSC Page Indexing") { model.syncGSCPageIndexingThroughChrome() }.disabled(model.gscChromePageIndexingSyncRunning).help("Uses Chrome for the Page Indexing report.")
            Button(model.gscChromeCoreWebVitalsSyncRunning ? "Syncing Core Web Vitals…" : "Sync GSC Core Web Vitals") { model.syncGSCCoreWebVitalsThroughChrome() }.disabled(model.gscChromeCoreWebVitalsSyncRunning).help("Imports mobile Poor / Needs improvement groups from Chrome.")
            Button(model.backlinkRunning ? "Loading Backlinks…" : "Refresh Backlink Data") { model.refreshBacklinkData() }.disabled(model.backlinkRunning || model.records.isEmpty).help("Loads the DataForSEO domain summary and page metrics; results are cached for 7 days.")
            Picker("Filter", selection: $filter) { Text("All").tag("All"); Text("Errors").tag("Errors"); Text("HTML").tag("HTML") }.frame(width: 130)
            TextField("Search URLs or titles", text: $query).textFieldStyle(.roundedBorder).frame(width: 250)
        }
            if !model.searchConsoleMessage.isEmpty {
                HStack(spacing: 8) { if model.searchConsoleRunning { ProgressView().controlSize(.small) }; Text(model.searchConsoleMessage).font(.caption).foregroundStyle(.secondary); Spacer() }.frame(maxWidth: .infinity, alignment: .leading)
            }
            urlsTable.contextMenu(forSelectionType: CrawlRecord.ID.self) { ids in
                if let record = model.records.first(where: { ids.contains($0.id) }) { Button("Copy URL") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(record.url.absoluteString, forType: .string) }; Button("Open in browser") { NSWorkspace.shared.open(record.url) } }
            } primaryAction: { ids in if let record = model.records.first(where: { ids.contains($0.id) }) { NSWorkspace.shared.open(record.url) } }
            /*Table(visible, selection: $selection) {
                Group {
                    TableColumn("URL") { record in HStack { Text(record.url.absoluteString).lineLimit(1); Spacer(); URLActions(url: record.url) } }.width(min: 250, ideal: 370)
                    TableColumn("Status") { Text($0.statusText).foregroundStyle(($0.statusCode ?? 200) >= 400 ? .red : .primary) }.width(65)
                    TableColumn("Content Type") { Text($0.contentType).lineLimit(1) }.width(115)
                    TableColumn("Indexability") { Text($0.indexability) }.width(90)
                    TableColumn("GSC indexed") { record in Text(record.searchConsoleIndexStatus).lineLimit(1).foregroundStyle(record.searchConsoleIndexStatus == "Not indexed" ? Color.orange : (record.searchConsoleIndexStatus == "Indexed" ? Color.green : Color.secondary)) }.width(105)
                    TableColumn("GSC fetch / error") { record in Text(record.searchConsoleFetchStatus).lineLimit(1).foregroundStyle(record.searchConsoleFetchStatus == "No error" || record.searchConsoleFetchStatus == "—" ? Color.secondary : Color.orange) }.width(min: 120, ideal: 160)
                    TableColumn("GSC indexing issue") { record in Text(record.searchConsoleCoverage.isEmpty ? "—" : record.searchConsoleCoverage).lineLimit(1).foregroundStyle(record.searchConsoleCoverage.isEmpty ? Color.secondary : Color.orange) }.width(min: 160, ideal: 240)
                    TableColumn("Google canonical") { record in Text(record.searchConsoleGoogleCanonical.isEmpty ? "—" : record.searchConsoleGoogleCanonical).lineLimit(1) }.width(min: 150, ideal: 250)
                    TableColumn("GSC last crawl") { record in Text(record.searchConsoleLastCrawl.isEmpty ? "—" : record.searchConsoleLastCrawl).lineLimit(1) }.width(min: 130, ideal: 175)
                    TableColumn("GSC robots") { record in Text(record.searchConsoleRobotsStatus.isEmpty ? "—" : record.searchConsoleRobotsStatus).lineLimit(1).foregroundStyle(record.searchConsoleRobotsStatus == "Blocked" ? Color.orange : Color.secondary) }.width(105)
                }
                Group {
                    TableColumn("GSC noindex") { record in Text(record.searchConsoleNoindexStatus.isEmpty ? "—" : record.searchConsoleNoindexStatus).lineLimit(1).foregroundStyle(record.searchConsoleNoindexStatus.hasPrefix("noindex") ? Color.orange : Color.secondary) }.width(min: 110, ideal: 155)
                    TableColumn("GSC sitemap") { record in Text(record.searchConsoleSitemaps.isEmpty ? "—" : record.searchConsoleSitemaps.joined(separator: ", ")).lineLimit(1) }.width(min: 150, ideal: 240)
                    TableColumn("GSC Rich Results errors") { record in Text(record.searchConsoleRichResultErrors.isEmpty ? "—" : record.searchConsoleRichResultErrors.joined(separator: "; ")).lineLimit(1).foregroundStyle(record.searchConsoleRichResultErrors.isEmpty ? Color.secondary : Color.orange) }.width(min: 160, ideal: 250)
                    TableColumn("GSC mobile issues") { record in Text(record.searchConsoleMobileIssues.isEmpty ? "—" : record.searchConsoleMobileIssues.joined(separator: "; ")).lineLimit(1).foregroundStyle(record.searchConsoleMobileIssues.isEmpty ? Color.secondary : Color.orange) }.width(min: 160, ideal: 250)
                    TableColumn("Title") { Text($0.title).lineLimit(1) }.width(min: 150, ideal: 260)
                    TableColumn("Page Type") { Text($0.displayPageType) }.width(100)
                    TableColumn("Depth") { Text("\($0.depth)") }.width(50)
                }
                Group {
                    TableColumn("GSC clicks · 7d") { record in Text(record.searchConsolePerformanceChecked ? "\(record.searchConsoleClicks7d)" : "—") }.width(90)
                    TableColumn("GSC impressions · 7d") { record in Text(record.searchConsolePerformanceChecked ? "\(record.searchConsoleImpressions7d)" : "—") }.width(115)
                    TableColumn("GSC queries · Top 10") { record in Text(record.searchConsolePerformanceChecked ? "\(record.searchConsoleQueriesTop10)" : "—") }.width(125)
                    TableColumn("GSC queries · Top 20") { record in Text(record.searchConsolePerformanceChecked ? "\(record.searchConsoleQueriesTop20)" : "—") }.width(125)
                    TableColumn("GSC queries · total") { record in Text(record.searchConsolePerformanceChecked ? "\(record.searchConsoleQueryCount)" : "—") }.width(115)
                }
            }.contextMenu(forSelectionType: CrawlRecord.ID.self) { ids in
                if let record = model.records.first(where: { ids.contains($0.id) }) { Button("Copy URL") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(record.url.absoluteString, forType: .string) }; Button("Open in browser") { NSWorkspace.shared.open(record.url) } }
            } primaryAction: { ids in if let record = model.records.first(where: { ids.contains($0.id) }) { NSWorkspace.shared.open(record.url) } }*/
            if model.mode == .list && model.records.isEmpty { TextEditor(text: $model.listText).font(.body.monospaced()).overlay(alignment: .topLeading) { if model.listText.isEmpty { Text("Paste one URL per line…").foregroundStyle(.tertiary).padding(8).allowsHitTesting(false) } }.frame(height: 130).border(.quaternary) }
        }
    }
    private var urlsTable: some View {
        Table(visible, selection: $selection) { basicColumns; pageMetricsColumns; inspectionColumns; performanceColumns; backlinkColumns; backlinkNetworkColumns }
    }
    @TableColumnBuilder<CrawlRecord, Never> private var basicColumns: some TableColumnContent<CrawlRecord, Never> {
        TableColumn("URL") { record in HStack { Text(record.url.absoluteString).lineLimit(1); Spacer(); URLActions(url: record.url) } }.width(min: 250, ideal: 370)
        TableColumn("Status") { Text($0.statusText).foregroundStyle(($0.statusCode ?? 200) >= 400 ? .red : .primary) }.width(65)
        TableColumn("Source") { record in
            Text(record.transportLabel).foregroundStyle(record.transportUsed == "cdp" ? .blue : .secondary)
        }.width(105)
        TableColumn("Content Type") { Text($0.contentType).lineLimit(1) }.width(115)
        TableColumn("Indexability") { Text($0.indexability) }.width(90)
        TableColumn("Title") { Text($0.title).lineLimit(1) }.width(min: 150, ideal: 260)
        TableColumn("Page Type") { Text($0.displayPageType) }.width(100)
    }
    @TableColumnBuilder<CrawlRecord, Never> private var inspectionColumns: some TableColumnContent<CrawlRecord, Never> {
        TableColumn("GSC indexed") { Text($0.searchConsoleIndexStatus).lineLimit(1) }.width(105)
        TableColumn("GSC fetch / error") { Text($0.searchConsoleFetchStatus).lineLimit(1) }.width(min: 120, ideal: 160)
        TableColumn("GSC indexing issue") { Text($0.searchConsoleCoverage.isEmpty ? "—" : $0.searchConsoleCoverage).lineLimit(1) }.width(min: 160, ideal: 240)
        TableColumn("Google canonical") { Text($0.searchConsoleGoogleCanonical.isEmpty ? "—" : $0.searchConsoleGoogleCanonical).lineLimit(1) }.width(min: 150, ideal: 250)
        TableColumn("GSC last crawl") { Text($0.searchConsoleLastCrawl.isEmpty ? "—" : $0.searchConsoleLastCrawl).lineLimit(1) }.width(min: 130, ideal: 175)
        TableColumn("GSC robots") { Text($0.searchConsoleRobotsStatus.isEmpty ? "—" : $0.searchConsoleRobotsStatus).lineLimit(1) }.width(105)
        TableColumn("GSC noindex") { Text($0.searchConsoleNoindexStatus.isEmpty ? "—" : $0.searchConsoleNoindexStatus).lineLimit(1) }.width(min: 110, ideal: 155)
        TableColumn("GSC sitemap") { Text($0.searchConsoleSitemaps.isEmpty ? "—" : $0.searchConsoleSitemaps.joined(separator: ", ")).lineLimit(1) }.width(min: 150, ideal: 240)
        TableColumn("GSC Rich Results errors") { Text($0.searchConsoleRichResultErrors.isEmpty ? "—" : $0.searchConsoleRichResultErrors.joined(separator: "; ")).lineLimit(1) }.width(min: 160, ideal: 250)
        TableColumn("GSC mobile issues") { Text($0.searchConsoleMobileIssues.isEmpty ? "—" : $0.searchConsoleMobileIssues.joined(separator: "; ")).lineLimit(1) }.width(min: 160, ideal: 250)
    }
    @TableColumnBuilder<CrawlRecord, Never> private var pageMetricsColumns: some TableColumnContent<CrawlRecord, Never> {
        TableColumn("Page Weight") { Text($0.pageWeight > 0 ? ByteCountFormatter.string(fromByteCount: Int64($0.pageWeight), countStyle: .file) : "—") }.width(105)
        TableColumn("Transferred") { Text($0.transferredSize > 0 ? ByteCountFormatter.string(fromByteCount: Int64($0.transferredSize), countStyle: .file) : "—") }.width(95)
        TableColumn("Decoded HTML") { Text($0.htmlSize > 0 ? ByteCountFormatter.string(fromByteCount: Int64($0.htmlSize), countStyle: .file) : "—") }.width(105)
        TableColumn("Images") { Text($0.imageResourceSize > 0 ? ByteCountFormatter.string(fromByteCount: Int64($0.imageResourceSize), countStyle: .file) : "—") }.width(95)
        TableColumn("JS") { Text($0.javascriptResourceSize > 0 ? ByteCountFormatter.string(fromByteCount: Int64($0.javascriptResourceSize), countStyle: .file) : "—") }.width(85)
        TableColumn("CSS") { Text($0.cssResourceSize > 0 ? ByteCountFormatter.string(fromByteCount: Int64($0.cssResourceSize), countStyle: .file) : "—") }.width(85)
        TableColumn("Requests") { Text($0.resourceRequestCount > 0 ? "\($0.resourceRequestCount)" : "—") }.width(75)
        TableColumn("AI Parsability") { Text($0.aiParsability).lineLimit(1) }.width(155)
        TableColumn("HTML Tokens") { Text($0.estimatedHTMLTokens > 0 ? "\($0.estimatedHTMLTokens)" : "—") }.width(105)
        TableColumn("DOM Nodes") { Text($0.domNodeCount > 0 ? "\($0.domNodeCount)" : "—") }.width(90)
    }
    @TableColumnBuilder<CrawlRecord, Never> private var performanceColumns: some TableColumnContent<CrawlRecord, Never> {
        TableColumn("GSC clicks · 7d") { Text($0.searchConsolePerformanceChecked ? "\($0.searchConsoleClicks7d)" : "—") }.width(90)
        TableColumn("GSC impressions · 7d") { Text($0.searchConsolePerformanceChecked ? "\($0.searchConsoleImpressions7d)" : "—") }.width(115)
        TableColumn("GSC queries · Top 10") { Text($0.searchConsolePerformanceChecked ? "\($0.searchConsoleQueriesTop10)" : "—") }.width(125)
        TableColumn("GSC queries · Top 20") { Text($0.searchConsolePerformanceChecked ? "\($0.searchConsoleQueriesTop20)" : "—") }.width(125)
        TableColumn("GSC queries · total") { Text($0.searchConsolePerformanceChecked ? "\($0.searchConsoleQueryCount)" : "—") }.width(115)
    }
    @TableColumnBuilder<CrawlRecord, Never> private var backlinkColumns: some TableColumnContent<CrawlRecord, Never> {
        TableColumn("Backlinks") { Text($0.backlinkChecked ? "\($0.backlinks)" : "—") }.width(82)
        TableColumn("Referring Domains") { Text($0.backlinkChecked ? "\($0.referringDomains)" : "—") }.width(125)
        TableColumn("Referring Main Domains") { Text($0.backlinkChecked ? "\($0.referringMainDomains)" : "—") }.width(155)
        TableColumn("Referring Pages") { Text($0.backlinkChecked ? "\($0.referringPages)" : "—") }.width(115)
        TableColumn("Page Rank") { Text($0.backlinkChecked ? "\($0.backlinkPageRank)" : "—") }.width(85)
        TableColumn("Spam Score") { Text($0.backlinkChecked ? "\($0.backlinkSpamScore)" : "—") }.width(90)
        TableColumn("Broken Backlinks") { Text($0.backlinkChecked ? "\($0.brokenBacklinks)" : "—") }.width(125)
        TableColumn("Dofollow") { Text($0.backlinkChecked ? "\($0.dofollowBacklinks)" : "—") }.width(80)
        TableColumn("Nofollow") { Text($0.backlinkChecked ? "\($0.nofollowBacklinks)" : "—") }.width(80)
    }
    @TableColumnBuilder<CrawlRecord, Never> private var backlinkNetworkColumns: some TableColumnContent<CrawlRecord, Never> {
        TableColumn("Referring IPs") { Text($0.backlinkChecked ? "\($0.referringIPs)" : "—") }.width(105)
        TableColumn("Referring Subnets") { Text($0.backlinkChecked ? "\($0.referringSubnets)" : "—") }.width(125)
    }
}

struct AISearchProjectsView: View {
    @ObservedObject var store: AISearchProjectStore
    @State private var selectedID: UUID?
    @State private var name = ""
    @State private var siteURL = "https://"
    @State private var aliases = ""
    @State private var folders: [AISearchQueryFolder] = []
    @State private var queries: [AISearchQuery] = []
    @State private var selectedFolderID: UUID?
    @State private var newFolderName = ""
    @State private var bulkQueries = ""
    @State private var engines: Set<AISearchEngine> = [.alice, .googleAI]
    @State private var language = "ru"
    @State private var country = "RU"
    @State private var uule = ""
    @State private var device: AISearchDevice = .desktop
    @State private var proxyCountryCode = "DIRECT"
    @State private var extraParameters = ""
    @State private var importingPositions = false
    @State private var status = ""
    @State private var running = false
    @State private var eventLog: [String] = []
    @State private var positionEngineFilter: AISearchEngine?

    private var selected: AISearchProject? { store.projects.first { $0.id == selectedID } ?? store.projects.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("AI Search projects", systemImage: "sparkle.magnifyingglass").font(.title2.weight(.semibold))
                Spacer()
                Text("Brand visibility in AI and search answers").font(.caption).foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                HStack(alignment: .top, spacing: 14) {
                    projectList
                        .frame(width: ModuleSidebarStyle.width, alignment: .leading)
                        .moduleSidebarGlass()
                    Divider()
                    editor
                        .frame(width: max(320, proxy.size.width - ModuleSidebarStyle.width - 22), alignment: .leading)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { if selectedID == nil, let first = store.projects.first { load(first) } }
        .onChange(of: selectedID) { _, _ in if let selected { load(selected) } }
        .fileImporter(isPresented: $importingPositions, allowedContentTypes: [.plainText, .commaSeparatedText]) { result in
            guard case let .success(url) = result else { return }
            let granted = url.startAccessingSecurityScopedResource(); defer { if granted { url.stopAccessingSecurityScopedResource() } }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { status = "Could not read the positions file."; return }
            let imported = parsePositions(text).map { query in
                var grouped = query; grouped.folderID = selectedFolderID; return grouped
            }
            guard !imported.isEmpty else { status = "No search queries found in the file."; return }
            queries = imported; status = "Imported (imported.count) queries. Review the comment column and save the project."
        }
    }

    private var projectList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Projects").font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(store.projects) { project in
                        Button { selectedID = project.id } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.name).fontWeight(.semibold).lineLimit(1)
                                Text(project.siteURL).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Text("\(project.queries.count) queries · \(project.engines.count) sources").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                            .background(selectedID == project.id ? Color.accentColor.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            Text("Настройки, промты и папки редактируются во вкладке Projects.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selected?.name.isEmpty == false ? selected!.name : "New AI project").font(.title3.weight(.semibold))
                        Text("These projects do not crawl the website. They open selected search and AI services through CDP/Chrome.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let selected {
                        Button(running ? "Monitoring…" : "Run monitoring") { run(selected) }
                            .buttonStyle(.borderedProminent).disabled(running || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || queries.isEmpty)
                        Button(role: .destructive) { store.remove(selected); selectedID = store.projects.first?.id; if let first = store.projects.first { load(first) } else { newProject() } } label: { Image(systemName: "trash") }
                    }
                }
                if false {
                GroupBox("Brand") {
                    Grid(horizontalSpacing: 10, verticalSpacing: 8) {
                        GridRow { Text("Project name").frame(width: 130, alignment: .leading); TextField("Brand monitoring", text: $name) }
                        GridRow { Text("Website").frame(width: 130, alignment: .leading); TextField("https://example.com", text: $siteURL) }
                        GridRow { Text("Brand aliases").frame(width: 130, alignment: .leading); TextField("One name per comma", text: $aliases) }
                    }
                    Text("Aliases include spelling variants, product names and transliterations. They are checked in visible answer text; a brand link is checked separately by your website domain.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                GroupBox("Systems to monitor") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Нейроответы в поиске").font(.subheadline.weight(.semibold))
                        AISearchFlowLayout(spacing: 9) {
                            ForEach(AISearchEngine.neuroAnswerSystems) { engine in
                                engineToggle(engine)
                            }
                        }
                        Divider()
                        HStack(spacing: 10) {
                            Text("Нейросети (чат-боты)").font(.subheadline.weight(.semibold))
                            Toggle("Все", isOn: Binding(
                                get: { Set(AISearchEngine.chatBotSystems).isSubset(of: engines) },
                                set: { enabled in
                                    if enabled { engines.formUnion(AISearchEngine.chatBotSystems) }
                                    else { engines.subtract(AISearchEngine.chatBotSystems) }
                                }
                            )).toggleStyle(.checkbox)
                        }
                        AISearchFlowLayout(spacing: 9) {
                            ForEach(AISearchEngine.chatBotSystems) { engine in
                                engineToggle(engine)
                            }
                        }
                        if engines.contains(.google) || engines.contains(.yandex) {
                            Divider()
                            Text("Дополнительные поисковые системы").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            AISearchFlowLayout(spacing: 9) {
                                engineToggle(.google)
                                engineToggle(.yandex)
                            }
                        }
                    }
                    Text("Google AI Overview сохраняет текст ответа отдельно от источников справа. Для чат-ботов войдите в аккаунты один раз в отдельном профиле Chrome; результаты каждого сервиса сохраняются раздельно.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                GroupBox("Regional and request settings") {
                    Grid(horizontalSpacing: 10, verticalSpacing: 8) {
                        GridRow { Text("Language").frame(width: 130, alignment: .leading); TextField("ru", text: $language).frame(width: 100); Text("Google hl / Yandex language").font(.caption).foregroundStyle(.secondary) }
                        GridRow { Text("Country").frame(width: 130, alignment: .leading); TextField("RU", text: $country).frame(width: 100); Text("Google gl; Yandex region may need lr in extra parameters").font(.caption).foregroundStyle(.secondary) }
                        GridRow { Text("Google UULE").frame(width: 130, alignment: .leading); TextField("Optional encoded location", text: $uule) }
                        GridRow { Text("Device").frame(width: 130, alignment: .leading); Picker("Device", selection: $device) { ForEach(AISearchDevice.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().frame(width: 120) }
                        GridRow { Text("Proxy country").frame(width: 130, alignment: .leading); Picker("Proxy country", selection: $proxyCountryCode) { ForEach(DecodoProxyCountry.all) { Text($0.name).tag($0.code) } }.labelsHidden().frame(width: 240) }
                        GridRow { Text("Extra GET parameters").frame(width: 130, alignment: .leading); TextField("safe=active&num=10", text: $extraParameters) }
                    }
                    Text("Recommended additional controls: city/region (`uule` for Google, `lr` for Yandex), language, desktop/mobile, SafeSearch, number of results and a separate run schedule. Parameters are saved per project and are visible in the request URL.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                promptClustersEditor
                HStack {
                    Button("Save project") { save() }.buttonStyle(.borderedProminent).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || siteURL == "https://")
                    if !status.isEmpty { Text(status).font(.caption).foregroundStyle(status.localizedCaseInsensitiveContains("could not") || status.localizedCaseInsensitiveContains("error") ? .red : .secondary) }
                }
                }
                if let selected {
                    authorizationOverview(for: selected)
                    visibilityChart(for: selected)
                    positionsTable(for: selected)
                    let savedLog = store.latestRun(for: selected.id)?.eventLog ?? []
                    eventLogView(running ? eventLog : savedLog)
                    if let run = store.latestRun(for: selected.id) { latestResults(run) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8)
        }
    }

    private var promptClustersEditor: some View {
        GroupBox("Промты и папки") {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text("Папка").font(.caption.weight(.semibold))
                    Picker("Папка", selection: $selectedFolderID) {
                        Text("Все папки").tag(UUID?.none)
                        ForEach(folders) { folder in Text(folder.name).tag(Optional(folder.id)) }
                    }.labelsHidden().frame(width: 190)
                    TextField("Новая папка", text: $newFolderName).frame(width: 150)
                    Button("Добавить") { addFolder() }.disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let folderID = selectedFolderID {
                        Button(role: .destructive) { removeFolder(folderID) } label: { Image(systemName: "trash") }
                            .help("Удалить выбранную папку; промты останутся без папки")
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Добавить списком").font(.caption.weight(.semibold))
                        TextEditor(text: $bulkQueries).font(.caption.monospaced())
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary)).frame(height: 72)
                        HStack {
                            Button("Добавить промты") { addBulkQueries() }.disabled(bulkQueries.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Button("Импорт CSV/TXT…", systemImage: "square.and.arrow.down") { importingPositions = true }
                        }
                        Text("По одному промту в строке. Можно: промт;комментарий.").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Кластеры").font(.caption.weight(.semibold))
                        ForEach(folders) { folder in
                            let count = queries.filter { $0.folderID == folder.id }.count
                            HStack(spacing: 5) { Circle().fill(.green).frame(width: 7, height: 7); Text("\(folder.name) (\(count))") }
                                .font(.caption)
                        }
                    }.frame(width: 180, alignment: .leading)
                }
                HStack { Text("Промт").font(.caption.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading); Text("Папка").font(.caption.weight(.semibold)).frame(width: 150, alignment: .leading); Text("Комментарий").font(.caption.weight(.semibold)).frame(width: 150, alignment: .leading); Text("").frame(width: 22) }
                ForEach($queries) { $query in
                    if selectedFolderID == nil || query.folderID == selectedFolderID {
                        HStack(spacing: 8) {
                            TextField("Поисковый запрос или AI-промт", text: $query.phrase)
                            Picker("Папка", selection: $query.folderID) {
                                Text("Без папки").tag(UUID?.none)
                                ForEach(folders) { folder in Text(folder.name).tag(Optional(folder.id)) }
                            }.labelsHidden().frame(width: 150)
                            TextField("Позиция или заметка", text: $query.comment).frame(width: 150)
                            Button { queries.removeAll { $0.id == query.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                        }
                    }
                }
                Button("Добавить один промт", systemImage: "plus") { queries.append(AISearchQuery(folderID: selectedFolderID)) }
            }
        }
    }
    private func defaultQueryFolders() -> [AISearchQueryFolder] {
        ["Новая группа 1", "Новая группа 2", "Новая группа 3", "Новая группа 4"].map { AISearchQueryFolder(name: $0) }
    }
    private func addFolder() {
        let title = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let folder = AISearchQueryFolder(name: title)
        folders.append(folder); selectedFolderID = folder.id; newFolderName = ""
    }
    private func removeFolder(_ id: UUID) {
        folders.removeAll { $0.id == id }
        for index in queries.indices where queries[index].folderID == id { queries[index].folderID = nil }
        selectedFolderID = nil
    }
    private func addBulkQueries() {
        let lines = bulkQueries.components(separatedBy: .newlines)
        let added = lines.compactMap { line -> AISearchQuery? in
            let parts = line.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            let phrase = String(parts.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !phrase.isEmpty else { return nil }
            let comment = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            return AISearchQuery(phrase: phrase, comment: comment, folderID: selectedFolderID)
        }
        queries.append(contentsOf: added); bulkQueries = ""
        status = "Добавлено промтов: \(added.count)"
    }

    private func newProject() {
        selectedID = nil; name = ""; siteURL = "https://"; aliases = ""; folders = defaultQueryFolders(); queries = []; selectedFolderID = folders.first?.id; bulkQueries = ""; engines = [.alice, .googleAI]; language = "ru"; country = "RU"; uule = ""; device = .desktop; proxyCountryCode = "DIRECT"; extraParameters = ""; status = ""
    }
    private func load(_ project: AISearchProject) {
        selectedID = project.id; name = project.name; siteURL = project.siteURL; aliases = project.brandAliases.joined(separator: ", "); folders = project.folders.isEmpty ? defaultQueryFolders() : project.folders; queries = project.queries; selectedFolderID = folders.first?.id; bulkQueries = ""; engines = project.engines; language = project.language; country = project.country; uule = project.uule; device = project.device; proxyCountryCode = project.proxyCountryCode; extraParameters = project.extraGETParameters; status = ""
    }
    @ViewBuilder private func engineToggle(_ engine: AISearchEngine) -> some View {
        Toggle(isOn: Binding(
            get: { engines.contains(engine) },
            set: { enabled in
                if enabled { engines.insert(engine) }
                else { engines.remove(engine) }
            }
        )) {
            HStack(spacing: 5) {
                AIProviderIcon(engine: engine)
                Text(engine.shortTitle)
            }
        }
        .toggleStyle(.checkbox)
    }
    private func authorizationOverview(for project: AISearchProject) -> some View {
        let latest = store.latestRun(for: project.id)
        return GroupBox("Статус систем") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(project.engines.sorted { $0.shortTitle < $1.shortTitle }) { engine in
                    let result = latest?.results.last { $0.engine == engine }
                    HStack {
                        Text(engine.shortTitle)
                        Spacer()
                        Text(result?.authorizationStatus.displayName ?? "Ещё не проверялось")
                            .foregroundStyle(authorizationColor(result?.authorizationStatus))
                        if result?.captchaDetected == true { Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.orange) }
                    }.font(.caption)
                }
            }
            Text("Статус определяется при запуске. Для чат-ботов «Нужно войти» означает, что следует авторизоваться в отдельном окне AI Search Chrome.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private func visibilityChart(for project: AISearchProject) -> some View {
        let points = visibilityPoints(for: project)
        return GroupBox("Видимость бренда") {
            if points.isEmpty {
                Text("График появится после первого завершённого запуска.").font(.caption).foregroundStyle(.secondary)
            } else {
                Chart(points) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Share", point.mentionPercent))
                        .foregroundStyle(.blue).symbol(.circle)
                        .interpolationMethod(.catmullRom)
                    LineMark(x: .value("Date", point.date), y: .value("Share", point.linkPercent))
                        .foregroundStyle(.green).symbol(.square)
                        .interpolationMethod(.catmullRom)
                }
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(position: .leading) { value in AxisGridLine(); AxisValueLabel { if let number = value.as(Double.self) { Text("\(Int(number))%") } } } }
                .chartLegend(position: .bottom) {
                    HStack(spacing: 18) {
                        Label("Упоминание", systemImage: "circle.fill").foregroundStyle(.blue)
                        Label("Ссылка", systemImage: "square.fill").foregroundStyle(.green)
                    }.font(.caption)
                }
                .frame(height: 180)
                if let last = points.last { Text("Последний запуск: упоминание \(last.mentionPercent, specifier: "%.0f")% · ссылка \(last.linkPercent, specifier: "%.0f")%.").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
    private func positionsTable(for project: AISearchProject) -> some View {
        let allEngines = project.engines.sorted { $0.shortTitle < $1.shortTitle }
        let displayedEngines = positionEngineFilter.map { [$0] } ?? allEngines
        let visibleQueries = project.queries.filter { selectedFolderID == nil || $0.folderID == selectedFolderID }
        let hasPositions = visibleQueries.contains { query in
            allEngines.contains { latestPosition(for: query.id, engine: $0, projectID: project.id).current != nil }
        }
        return GroupBox("Позиции по промтам") {
            VStack(alignment: .leading, spacing: 9) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        positionTab(title: "Все", engine: nil, hasPosition: hasPositions)
                        ForEach(allEngines) { engine in
                            let marked = visibleQueries.contains {
                                latestPosition(for: $0.id, engine: engine, projectID: project.id).current != nil
                            }
                            positionTab(title: engine.shortTitle, engine: engine, hasPosition: marked)
                        }
                    }
                }
                Text("Позиция — место бренда в нумерованном ответе AI или среди ссылок выдачи. В скобках — изменение к предыдущему запуску: ↑ лучше, ↓ хуже.")
                    .font(.caption).foregroundStyle(.secondary)
                if displayedEngines.isEmpty || visibleQueries.isEmpty {
                    Text("Добавьте промты и выберите системы для мониторинга.").font(.caption).foregroundStyle(.secondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: true) {
                        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                            GridRow {
                                Text("Промт").font(.caption.weight(.semibold)).frame(width: 310, alignment: .leading)
                                ForEach(displayedEngines) { engine in
                                    Text(engine.shortTitle).font(.caption.weight(.semibold)).frame(width: 135, alignment: .leading)
                                }
                                Text("Комментарий / перевод").font(.caption.weight(.semibold)).frame(width: 250, alignment: .leading)
                            }
                            Divider()
                            ForEach(visibleQueries) { query in
                                GridRow {
                                    Text(query.phrase).font(.caption).lineLimit(2).frame(width: 310, alignment: .leading)
                                    ForEach(displayedEngines) { engine in
                                        positionCell(latestPosition(for: query.id, engine: engine, projectID: project.id))
                                            .frame(width: 135, alignment: .leading)
                                    }
                                    Text(query.comment.isEmpty ? "—" : query.comment).font(.caption).lineLimit(2).frame(width: 250, alignment: .leading)
                                }
                            }
                        }.padding(.vertical, 2)
                    }.frame(maxHeight: 240)
                }
                DisclosureGroup("История позиций") {
                    positionHistoryTable(project: project, queries: visibleQueries, engines: displayedEngines)
                }.font(.caption)
            }
        }
    }
    @ViewBuilder private func positionHistoryTable(project: AISearchProject, queries: [AISearchQuery], engines: [AISearchEngine]) -> some View {
        let runs = Array((store.runs[project.id] ?? []).prefix(12))
        if runs.isEmpty {
            Text("История появится после первого запуска мониторинга.").foregroundStyle(.secondary)
        } else {
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    GridRow {
                        Text("Промт · система").fontWeight(.semibold).frame(width: 300, alignment: .leading)
                        ForEach(runs) { run in Text(run.date.formatted(date: .numeric, time: .omitted)).frame(width: 92, alignment: .leading) }
                        Text("Комментарий / перевод").fontWeight(.semibold).frame(width: 250, alignment: .leading)
                    }
                    ForEach(queries) { query in
                        ForEach(engines) { engine in
                            GridRow {
                                Text("\(query.phrase) · \(engine.shortTitle)").lineLimit(1).frame(width: 300, alignment: .leading)
                                ForEach(runs) { run in
                                    Text(run.results.last { $0.queryID == query.id && $0.engine == engine }?.positionInAnswer.map(String.init) ?? "—")
                                        .monospacedDigit().frame(width: 92, alignment: .leading)
                                }
                                Text(query.comment.isEmpty ? "—" : query.comment).lineLimit(2).frame(width: 250, alignment: .leading)
                            }
                        }
                    }
                }.padding(.vertical, 5)
            }.frame(maxHeight: 280)
            Text("Слева — последний запуск, далее предыдущие. История хранится локально вместе с проектом.").foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private func positionTab(title: String, engine: AISearchEngine?, hasPosition: Bool) -> some View {
        Button {
            positionEngineFilter = engine
        } label: {
            HStack(spacing: 5) {
                Circle().fill(hasPosition ? Color.green : Color.clear).frame(width: 7, height: 7)
                Text(title)
            }
            .font(.caption.weight(positionEngineFilter == engine ? .semibold : .regular))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(positionEngineFilter == engine ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.08), in: Capsule())
        }.buttonStyle(.plain)
    }
    private func latestPosition(for queryID: UUID, engine: AISearchEngine, projectID: UUID) -> (current: Int?, previous: Int?) {
        let runs = store.runs[projectID] ?? []
        guard let currentRun = runs.first else { return (nil, nil) }
        let current = currentRun.results.last {
            $0.queryID == queryID && $0.engine == engine
        }?.positionInAnswer
        guard current != nil else { return (nil, nil) }
        let previous = runs.dropFirst().compactMap { run in
            run.results.last { $0.queryID == queryID && $0.engine == engine }?.positionInAnswer
        }.first
        return (current, previous)
    }
    @ViewBuilder private func positionCell(_ position: (current: Int?, previous: Int?)) -> some View {
        if let current = position.current {
            HStack(spacing: 4) {
                Text("\(current)").font(.caption.weight(.semibold))
                if let previous = position.previous, previous != current {
                    let improved = current < previous
                    Text("(\(improved ? "↑" : "↓")\(abs(current - previous)))")
                        .font(.caption)
                        .foregroundStyle(improved ? .green : .red)
                }
            }
        } else {
            Text("—").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func latestResults(_ run: AISearchRun) -> some View {
        GroupBox("Полученные результаты") {
            VStack(alignment: .leading, spacing: 7) {
                Text("\(run.date.formatted(date: .abbreviated, time: .shortened)) · сохранено: \(run.results.count)").font(.caption).foregroundStyle(.secondary)
                if !run.error.isEmpty { Text(run.error).font(.caption).foregroundStyle(.red) }
                ForEach(run.results) { result in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(result.answerText.isEmpty ? "Ответ не получен." : result.answerText).font(.caption).textSelection(.enabled)
                            if !result.rightSideSources.isEmpty { Text("Источники: \(result.rightSideSources.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                            HStack(spacing: 10) {
                                Text("Позиция в ответе: \(result.positionInAnswer.map(String.init) ?? "—")")
                                Text("Дата: \(result.capturedAt.formatted(date: .numeric, time: .shortened))")
                                Text("Прокси: \(result.proxyCountryCode == "DIRECT" ? "Direct" : result.proxyCountryCode)")
                                if !result.screenshotPath.isEmpty { Button("Скриншот") { openAIScreenshot(result.screenshotPath) }.buttonStyle(.link) }
                            }.font(.caption).foregroundStyle(.secondary)
                            if !result.error.isEmpty { Text(result.error).font(.caption).foregroundStyle(.red) }
                        }.padding(.vertical, 3)
                    } label: {
                        HStack {
                            Text("\(result.engine.shortTitle) · \(result.query)").lineLimit(1)
                            Spacer()
                            Label(result.brandMention ? "Упоминание" : "Нет упоминания", systemImage: result.brandMention ? "text.bubble.fill" : "text.bubble")
                            Label(result.brandLink ? "Ссылка" : "Нет ссылки", systemImage: result.brandLink ? "link" : "link.badge.minus")
                            Label(result.positionInAnswer.map { "Позиция \($0)" } ?? "Позиция —", systemImage: "list.number")
                            if result.captchaDetected { Label("CAPTCHA", systemImage: "exclamationmark.shield").foregroundStyle(.orange) }
                        }.font(.caption)
                    }
                }
            }
        }
    }
    @ViewBuilder private func eventLogView(_ events: [String]) -> some View {
        if !events.isEmpty {
            GroupBox("Журнал событий") {
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(events.enumerated()), id: \.offset) { _, event in
                            Text(event).font(.caption.monospaced()).lineLimit(1).textSelection(.enabled)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 112)
            }
        }
    }
    private func authorizationColor(_ status: AISearchAuthorizationStatus?) -> Color {
        switch status {
        case .ready?, .signedIn?: .green
        case .captcha?: .orange
        case .signInRequired?: .red
        default: .secondary
        }
    }
    private struct AIVisibilityPoint: Identifiable {
        let id = UUID(); let date: Date; let mentionPercent: Double; let linkPercent: Double
    }
    private func visibilityPoints(for project: AISearchProject) -> [AIVisibilityPoint] {
        (store.runs[project.id] ?? []).prefix(30).reversed().compactMap { run in
            let completed = run.results.filter { !$0.captchaDetected && $0.authorizationStatus != .signInRequired && $0.error.isEmpty }
            guard !completed.isEmpty else { return nil }
            let total = Double(completed.count)
            return AIVisibilityPoint(date: run.date, mentionPercent: Double(completed.filter(\.brandMention).count) / total * 100, linkPercent: Double(completed.filter(\.brandLink).count) / total * 100)
        }
    }
    private func openAIScreenshot(_ path: String) {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else { status = "Screenshot file is no longer available."; return }
        if !NSWorkspace.shared.open(url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
    private func assembledProject(id: UUID = UUID(), createdAt: Date = Date()) -> AISearchProject {
        AISearchProject(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), siteURL: siteURL.trimmingCharacters(in: .whitespacesAndNewlines), brandAliases: aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }, folders: folders, queries: queries.filter { !$0.phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }, engines: engines, language: language.trimmingCharacters(in: .whitespacesAndNewlines), country: country.trimmingCharacters(in: .whitespacesAndNewlines), uule: uule.trimmingCharacters(in: .whitespacesAndNewlines), device: device, proxyCountryCode: proxyCountryCode, extraGETParameters: extraParameters.trimmingCharacters(in: .whitespacesAndNewlines), createdAt: createdAt)
    }
    private func save() {
        if let existing = selected { store.update(assembledProject(id: existing.id, createdAt: existing.createdAt)); selectedID = existing.id }
        else { let project = assembledProject(); store.add(project); selectedID = project.id }
        status = "Saved"
    }
    private func run(_ project: AISearchProject) {
        save()
        let toRun = selected ?? project
        eventLog = ["Run queued. Opening the dedicated AI Search Chrome profile…"]
        running = true; status = "Opening the dedicated AI Search Chrome profile…"
        Task {
            let report = await AISearchPlaywrightRunner.run(project: toRun) { message in
                await MainActor.run { eventLog.append(message) }
            }
            await MainActor.run { store.append(run: report, projectID: toRun.id); running = false; status = report.error.isEmpty ? "Monitoring completed" : report.error }
        }
    }
    private func parsePositions(_ text: String) -> [AISearchQuery] {
        text.components(separatedBy: .newlines).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines); guard !trimmed.isEmpty else { return nil }
            let fields = trimmed.components(separatedBy: CharacterSet(charactersIn: ";,\t"))
            let phrase = (fields.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !phrase.isEmpty else { return nil }
            return AISearchQuery(phrase: phrase, comment: fields.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

/// Compact wrapping layout for the source checkboxes.
private struct AISearchFlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 500; var x: CGFloat = 0; var y: CGFloat = 0; var row: CGFloat = 0
        for view in subviews { let size = view.sizeThatFits(.unspecified); if x + size.width > width, x > 0 { x = 0; y += row + spacing; row = 0 }; x += size.width + spacing; row = max(row, size.height) }
        return CGSize(width: width, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var point = bounds.origin; var row: CGFloat = 0
        for view in subviews { let size = view.sizeThatFits(.unspecified); if point.x + size.width > bounds.maxX, point.x > bounds.minX { point.x = bounds.minX; point.y += row + spacing; row = 0 }; view.place(at: point, proposal: ProposedViewSize(size)); point.x += size.width + spacing; row = max(row, size.height) }
    }
}

struct SettingsView: View {
    @Binding var settings: CrawlSettings
    @Binding var localVision: LocalVisionSettings
    @Environment(\.dismiss) private var dismiss
    @State private var pageSpeedKey = PSIKeychain.load()
    @State private var openRouterKey = OpenRouterKeychain.load()
    @State private var googleCloudNLPKey = GoogleCloudNLPKeychain.load()
    @State private var ruCaptchaKey = RuCaptchaKeyStore.load()
    @AppStorage("ai-search-mode-enabled") private var aiSearchMode = false
    @AppStorage("seo-text-analysis-enabled") private var seoTextAnalysisMode = false
    @State private var ahrefsKey = AhrefsKeychain.load()
    @State private var aiProviderSettings = AIProviderSettings.load()
    @State private var decodoProxySettings = DecodoProxySettingsStore.load()
    @State private var decodoProxyPort = String(DecodoProxySettingsStore.load().port)
    @State private var decodoProxyUsername = DecodoProxyCredentials.load().username
    @State private var decodoProxyPassword = DecodoProxyCredentials.load().password
    @State private var decodoProxyTestStatus = ""
    @State private var decodoProxyTesting = false
    @State private var aiChromeProfileStatus = ""
    @State private var dataForSEOLogin = DataForSEOCredentials.load().login
    @State private var dataForSEOPassword = DataForSEOCredentials.load().password
    @StateObject private var searchConsole = SearchConsoleAuth.shared
    @StateObject private var ubersuggest = UbersuggestMCPAuth.shared
    @State private var searchConsoleClientID = SearchConsoleAuth.shared.clientID
    @State private var searchConsoleClientSecret = SearchConsoleAuth.shared.clientSecret
    @State private var hermesSettings = HermesSettings.load()
    @State private var hermesStatus = HermesConnectionStatus.notChecked
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Crawl Settings").font(.title2.weight(.semibold))
            ScrollView(.vertical, showsIndicators: true) {
                Form {
                TextField("User-Agent", text: $settings.userAgent)
                Picker("Concurrent requests", selection: $settings.concurrency) {
                    ForEach([1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 24, 32], id: \.self) { count in
                        Text("\(count) threads").tag(count)
                    }
                }
                .pickerStyle(.menu)
                Text("5 threads is the recommended setting for a cautious site crawl.")
                    .font(.caption).foregroundStyle(.secondary)
                Stepper("Timeout: \(Int(settings.timeout)) seconds", value: $settings.timeout, in: 5...120, step: 5)
                Stepper("Maximum depth: \(settings.maxDepth)", value: $settings.maxDepth, in: 0...30)
                Stepper("Maximum URLs: \(settings.maxURLs)", value: $settings.maxURLs, in: 10...100_000, step: 100)
                Stepper("Visual audit pages: \(settings.visualAuditPageLimit)", value: $settings.visualAuditPageLimit, in: 1...8)
                Picker("robots.txt crawl mode", selection: $settings.respectRobots) {
                    Text("Crawl pages even when blocked (default)").tag(false)
                    Text("Do not crawl URLs blocked by robots.txt").tag(true)
                }
                Toggle("Follow links marked nofollow", isOn: $settings.followNofollowLinks)
                Toggle("Crawl subdomains", isOn: $settings.crawlSubdomains)
                Toggle("Crawl URLs with parameters", isOn: $settings.crawlParameters)

                GroupBox("Proxy Settings") {
                    LabeledContent("Proxy Provider") { Text("Decodo") }
                    LabeledContent("Proxy Host") {
                        TextField("gate.decodo.com", text: $decodoProxySettings.host)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 310)
                    }
                    LabeledContent("Proxy Port") {
                        TextField("7000", text: $decodoProxyPort)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 120)
                    }
                    LabeledContent("Username") {
                        TextField("Enter username", text: $decodoProxyUsername)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 310)
                    }
                    LabeledContent("Password") {
                        SecureField("Enter password", text: $decodoProxyPassword)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 310)
                    }
                    HStack {
                        Button(decodoProxyTesting ? "Testing…" : "Test Connection") {
                            guard saveDecodoProxySettings() else { return }
                            decodoProxyTesting = true; decodoProxyTestStatus = ""
                            Task {
                                let result = await DecodoProxy.test(countryCode: "US")
                                await MainActor.run {
                                    decodoProxyTesting = false
                                    switch result {
                                    case .success(let value): decodoProxyTestStatus = "Connected · IP \(value.ip) · country \(value.country)"
                                    case .failure(let error): decodoProxyTestStatus = error.message
                                    }
                                }
                            }
                        }.disabled(decodoProxyTesting)
                        if !decodoProxyTestStatus.isEmpty {
                            Text(decodoProxyTestStatus).font(.caption)
                                .foregroundStyle(decodoProxyTestStatus.hasPrefix("Connected") ? Color.green : Color.red)
                        }
                    }
                    Text("Project-level Proxy Country selects a Decodo residential country through gateway authentication. Direct keeps the previous connection behaviour. A proxy failure is reported as an error; the app does not silently retry without the proxy.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                GroupBox("Automatic integrations") {
                    Toggle("Check crawled URLs through Google Search Console API", isOn: $settings.enableGSCURLInspection)
                    Text("Off by default. Uses the URL Inspection API quota after the crawl has collected eligible canonical pages.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Import GSC site reports via Chrome / Playwright", isOn: $settings.enableGSCChromeReports)
                    Toggle("Load per-page DataForSEO metrics after crawl", isOn: $settings.enableDataForSEO)
                    Text("Page Indexing can begin alongside the crawl. Per-page DataForSEO metrics begin after the canonical URL list is ready.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("The donor-link profile (DataForSEO, Ahrefs, Ubersuggest and GSC Links) starts only from Backlinks after the crawl finishes. It never runs alongside the crawl.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                GroupBox("AI checks") {
                    Picker("Deep-analysis agent", selection: $aiProviderSettings.agent) {
                        ForEach(AuditAgent.allCases) { agent in
                            Text(agent.title).tag(agent)
                        }
                    }
                    Text(aiProviderSettings.agent.help).font(.caption).foregroundStyle(.secondary)
                    Picker("Provider for standard AI checks", selection: $aiProviderSettings.provider) {
                        ForEach(AIProvider.allCases, id: \.rawValue) { provider in
                            Text(provider.title).tag(provider)
                        }
                    }
                    Text(aiProviderSettings.provider.help).font(.caption).foregroundStyle(.secondary)
                }
                GroupBox("AI Search monitoring") {
                    Toggle("AI Mode", isOn: $aiSearchMode)
                    Text("Adds a separate AI Search section next to Projects. It monitors brand presence in Google, Google AI Mode, Yandex, Alice and ChatGPT through a dedicated local Chrome profile.")
                        .font(.caption).foregroundStyle(.secondary)
                    Divider()
                    LabeledContent("AI Chrome Profile") {
                        Text("ShareSpider AI · separate profile")
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 10) {
                        Button("Open AI Chrome Profile") {
                            do {
                                try AIChromeProfile.open()
                                aiChromeProfileStatus = "Chrome opened. Sign in to ChatGPT or another selected service in this separate window."
                            } catch {
                                aiChromeProfileStatus = error.localizedDescription
                            }
                        }
                        Button("Show in Finder") { AIChromeProfile.revealInFinder() }
                    }
                    Text(AIChromeProfile.isCreated ? "Profile is ready. Its logins remain only on this Mac." : "A clean profile will be created on first open. Sign in once here before starting AI monitoring.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(AIChromeProfile.locationDescription)
                        .font(.caption2).foregroundStyle(.tertiary).textSelection(.enabled)
                    if !aiChromeProfileStatus.isEmpty {
                        Text(aiChromeProfileStatus).font(.caption)
                            .foregroundStyle(aiChromeProfileStatus.hasPrefix("Chrome opened") ? .green : .red)
                    }
                    PremiumCredentialField("RuCaptcha API key", text: $ruCaptchaKey)
                    Text(ruCaptchaKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "No RuCaptcha key configured." : "RuCaptcha key configured locally.")
                        .font(.caption).foregroundStyle(ruCaptchaKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.secondary : Color.green)
                    Text("The key is stored only on this Mac. The current parser detects a CAPTCHA and stops with a clear status; it never silently sends a CAPTCHA to a third-party service.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                GroupBox("SEO TXT · Text Analysis") {
                    Toggle("SEO TXT", isOn: $seoTextAnalysisMode)
                    Text("Adds a separate module next to AI Search: analysis history, up to 20 competitor URLs, an optional own page, extraction of text and headings, plus basic n-gram statistics.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Source HTML and cleaned text are stored only on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                GroupBox("Google Cloud Natural Language") {
                    PremiumCredentialField("Google Cloud NLP API key", text: $googleCloudNLPKey)
                    Text(googleCloudNLPKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Not configured. Semantic Triples requires this key." : "Configured locally. Semantic Triples uses Google entities and syntax; raw responses stay only on this Mac for export.")
                        .font(.caption).foregroundStyle(googleCloudNLPKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.secondary : Color.green)
                }
                if aiProviderSettings.agent == .hermes {
                    GroupBox("Hermes") {
                        TextField("Hermes Endpoint", text: $hermesSettings.endpoint)
                        PremiumCredentialField("Hermes API key", text: $hermesSettings.apiKey)
                        HStack {
                            Text("Status: \(hermesStatus.message)")
                                .foregroundStyle(hermesStatus.connected ? .green : .secondary)
                            Spacer()
                            Button("Test Connection") {
                                Task { hermesStatus = await HermesConnector.shared.testConnection(settings: hermesSettings) }
                            }
                        }
                        Text("Hermes uses one persistent local session for agent-led audit research. ShareSpider exposes only read-only project data through MCP.")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("The Desktop dashboard is not the Agent API. The usual local Agent API endpoint is http://127.0.0.1:8642 and requires its API key.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                GroupBox("OpenRouter") {
                    PremiumCredentialField("OpenRouter API key", text: $openRouterKey)
                    if openRouterKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("API key is not configured.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("API key configured.").font(.caption).foregroundStyle(.green)
                    }
                    Text("Used only when OpenRouter is selected above. Stored locally in ShareSpider's Application Support folder; no Keychain password is requested.")
                        .font(.caption).foregroundStyle(.secondary)
                    Link("Open OpenRouter keys", destination: URL(string: "https://openrouter.ai/keys")!)
                }
                GroupBox("Integrations · DataForSEO Backlinks") {
                    PremiumCredentialField("API login", text: $dataForSEOLogin, secure: false)
                    PremiumCredentialField("API password", text: $dataForSEOPassword)
                }
                GroupBox("Integrations · Ahrefs") {
                    PremiumCredentialField("Ahrefs API key", text: $ahrefsKey)
                    if ahrefsKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Optional. Configure a key to add Ahrefs Domain Rating to each audit.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("API key configured. Domain Rating is retrieved once per audit.")
                            .font(.caption).foregroundStyle(.green)
                    }
                }
                GroupBox("Integrations · Ubersuggest MCP") {
                    Text("Endpoint: ubersuggest-mcp.neilpatelapi.com")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(ubersuggest.status)
                        .font(.caption)
                        .foregroundStyle(ubersuggest.isConnected ? .green : .secondary)
                    HStack {
                        Button(ubersuggest.isAuthorizing ? "Waiting for Ubersuggest…" : (ubersuggest.isConnected ? "Reconnect Ubersuggest" : "Connect Ubersuggest")) {
                            Task { await ubersuggest.authorize() }
                        }
                        .disabled(ubersuggest.isAuthorizing)
                        if ubersuggest.isConnected {
                            Button("Test connection") { Task { await ubersuggest.testConnection() } }
                            Button("Disconnect", role: .destructive) { ubersuggest.disconnect() }
                        }
                    }
                    Text("Ubersuggest opens its own authorization page. ShareSpider requests only the backlink scope and stores the local refresh token securely for later comparisons.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                GroupBox("Integrations · PageSpeed Insights") {
                    PremiumCredentialField("Optional Google API Key", text: $pageSpeedKey)
                    Text("Stored locally in ShareSpider's Application Support folder. Leave blank to use the unauthenticated API quota.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                GroupBox("Integrations · Google Search Console") {
                    PremiumCredentialField("OAuth desktop client ID", text: $searchConsoleClientID, secure: false)
                    PremiumCredentialField("OAuth client secret (optional)", text: $searchConsoleClientSecret)
                    Text(searchConsole.status).font(.caption).foregroundStyle(searchConsole.isConnected ? .green : .secondary)
                    HStack {
                        Button(searchConsole.isAuthorizing ? "Waiting for Google…" : (searchConsole.isConnected ? "Reconnect" : "Connect Google Search Console")) {
                            searchConsole.saveClient(clientID: searchConsoleClientID, clientSecret: searchConsoleClientSecret)
                            Task { await searchConsole.authorize() }
                        }
                        .disabled(searchConsole.isAuthorizing)
                        if searchConsole.isConnected {
                            Button("Disconnect", role: .destructive) { searchConsole.disconnect() }
                        }
                    }
                }
                GroupBox("Integrations · Local Ollama") {
                    Toggle("Use local Ollama vision model", isOn: $localVision.enabled)
                    TextField("Ollama endpoint", text: $localVision.endpoint)
                    TextField("Ollama model", text: $localVision.model)
                    Text("Selected for local AI checks and visual analysis. Images remain on this Mac. Recommended starting model: qwen2.5vl:7b.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                }
                .formStyle(.grouped)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            HStack {
                Spacer()
                Button("Save") {
                    PSIKeychain.save(pageSpeedKey)
                    OpenRouterKeychain.save(openRouterKey)
                    GoogleCloudNLPKeychain.save(googleCloudNLPKey)
                    RuCaptchaKeyStore.save(ruCaptchaKey)
                    AISearchModeSettings.enabled = aiSearchMode
                    AhrefsKeychain.save(ahrefsKey)
                    guard saveDecodoProxySettings() else { return }
                    aiProviderSettings.save()
                    hermesSettings.save()
                    DataForSEOCredentials.save(login: dataForSEOLogin, password: dataForSEOPassword)
                    CrawlSettingsStore.save(settings)
                    searchConsole.saveClient(clientID: searchConsoleClientID, clientSecret: searchConsoleClientSecret)
                    localVision.save()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .background(LinearGradient(colors: [.white, Color(nsColor: .windowBackgroundColor)], startPoint: .top, endPoint: .bottom))
        .frame(width: 680, height: 680)
        .onAppear {
            RuCaptchaKeyStore.importDownloadsFileIfPresent()
            if ruCaptchaKey.isEmpty { ruCaptchaKey = RuCaptchaKeyStore.load() }
            DecodoProxyCredentials.importDownloadsFileIfPresent()
            let decodo = DecodoProxyCredentials.load()
            decodoProxyPort = String(decodoProxySettings.port)
            if decodoProxyUsername.isEmpty { decodoProxyUsername = decodo.username }
            if decodoProxyPassword.isEmpty { decodoProxyPassword = decodo.password }
        }
    }
    private func saveDecodoProxySettings() -> Bool {
        let host = decodoProxySettings.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { decodoProxyTestStatus = "Enter a proxy host."; return false }
        guard let port = Int(decodoProxyPort.trimmingCharacters(in: .whitespacesAndNewlines)), (1...65_535).contains(port) else {
            decodoProxyTestStatus = "Proxy Port must be a number from 1 to 65535."; return false
        }
        decodoProxySettings.host = host
        decodoProxySettings.port = port
        DecodoProxySettingsStore.save(decodoProxySettings)
        DecodoProxyCredentials.save(username: decodoProxyUsername, password: decodoProxyPassword)
        return true
    }
}

/// Deliberately card-like credential inputs make the places that require a
/// key or password obvious without changing how credentials are stored.
private struct PremiumCredentialField: View {
    let title: String
    @Binding var text: String
    var secure = true

    init(_ title: String, text: Binding<String>, secure: Bool = true) {
        self.title = title
        _text = text
        self.secure = secure
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Group {
                if secure { SecureField("Enter \(title.lowercased())", text: $text) }
                else { TextField("Enter \(title.lowercased())", text: $text) }
            }
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor.opacity(0.32), lineWidth: 1))
        }
        .padding(10)
        .background(Color.white.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
