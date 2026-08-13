import SwiftUI
import PhotosUI
import UIKit
import Combine

struct MFColor {
    static let navy = Color(red: 0.00, green: 0.12, blue: 0.36)      // Pantone 281C
    static let blue = Color(red: 0.00, green: 0.42, blue: 0.76)      // Pantone 660C
    static let charcoal = Color(red: 0.20, green: 0.25, blue: 0.28)  // Pantone 432C
    static let gray = Color(red: 0.64, green: 0.69, blue: 0.71)      // Pantone 7543C
    static let gold = Color(red: 1.00, green: 0.75, blue: 0.18)      // Pantone 123C
    static let background = Color(red: 0.95, green: 0.98, blue: 0.99)
}

struct RootView: View {
    @AppStorage("hasSeenOnboarding") private var hasSeenOnboarding = false
    @State private var showSplash = true

    var body: some View {
        ZStack {
            if hasSeenOnboarding {
                MainTabView()
            } else {
                OnboardingView {
                    hasSeenOnboarding = true
                }
            }

            if showSplash {
                SplashView()
                    .transition(.opacity)
                    .task {
                        try? await Task.sleep(nanoseconds: 900_000_000)
                        withAnimation(.easeOut(duration: 0.35)) { showSplash = false }
                    }
            }
        }
    }
}

struct SplashView: View {
    var body: some View {
        ZStack {
            MFColor.navy.ignoresSafeArea()
            VStack(spacing: 22) {
                AppLogo(size: 112)
                Text("MediFlow")
                    .font(.system(size: 36, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                Text("AI Care Copilot")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
    }
}

struct AppLogo: View {
    var size: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(MFColor.navy)
                .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
            CrossShape()
                .fill(MFColor.gold)
                .frame(width: size * 0.68, height: size * 0.68)
        }
        .frame(width: size, height: size)
    }
}

struct CrossShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let arm = w * 0.32
        let midX = rect.midX, midY = rect.midY
        var p = Path()
        p.addRect(CGRect(x: midX - arm/2, y: 0, width: arm, height: h))
        p.addRect(CGRect(x: 0, y: midY - arm/2, width: w, height: arm))
        return p
    }
}

struct OnboardingView: View {
    var complete: () -> Void
    var body: some View {
        ZStack {
            MFColor.background.ignoresSafeArea()
            VStack(spacing: 28) {
                Spacer()
                AppLogo(size: 96)
                Text("Stay on track after every visit.")
                    .font(.system(size: 32, weight: .black))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.black)
                Text("MediFlow turns medical documents into plain language and helps you manage medication, mood, sleep, and follow-up care.")
                    .font(.system(size: 17, weight: .medium))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 28)
                Spacer()
                Button(action: complete) {
                    Text("Get Started")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        .font(.system(size: 18, weight: .bold))
                        .background(MFColor.navy)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 32)
            }
        }
    }
}

@MainActor
final class MediFlowStore: ObservableObject {
    @Published var result: AnalysisResult? { didSet { saveState() } }
    @Published var shareCode: String? { didSet { saveState() } }
    @Published var loading = false
    @Published var progress = 0
    @Published var progressMessage = ""
    @Published var errorMessage: String?
    @Published var tasks: [CareTask] = MediFlowStore.defaultTasks { didSet { saveState() } }
    @Published var moods: [MoodEntry] = [] { didSet { saveState() } }

    private static let stateKey = "mediflow.localState"
    private static let defaultTasks = [
        CareTask(title: "Medication", subtitle: "Check whether you took medicine on schedule", icon: "pills.fill", done: false),
        CareTask(title: "Mood Log", subtitle: "Record today’s mood and anxiety level", icon: "face.smiling.fill", done: false),
        CareTask(title: "Sleep Log", subtitle: "Save bedtime and wake-up notes", icon: "moon.zzz.fill", done: false),
        CareTask(title: "Follow-up Prep", subtitle: "Write questions for your next appointment", icon: "calendar.badge.clock", done: false)
    ]

    init() {
        restoreState()
    }

    var completionRate: Int {
        guard !tasks.isEmpty else { return 0 }
        return Int(Double(tasks.filter { $0.done }.count) / Double(tasks.count) * 100)
    }

    func loadReport(code: String) async {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        loading = true
        errorMessage = nil
        progress = 12
        progressMessage = "Checking your share code..."
        defer { loading = false }
        do {
            let fetched = try await MediFlowAPI.shared.fetchReport(code: normalized)
            result = fetched
            tasks = makeTasks(from: fetched)
            shareCode = normalized
            progress = 100
            progressMessage = "Analysis result loaded."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func analyze(image: UIImage) async {
        loading = true
        errorMessage = nil
        progress = 0
        progressMessage = "Preparing your image..."
        defer { loading = false }
        do {
            let analyzed = try await MediFlowAPI.shared.analyzeImage(image) { [weak self] p, msg in
                Task { @MainActor in
                    self?.progress = p
                    self?.progressMessage = msg
                }
            }
            result = analyzed
            tasks = makeTasks(from: analyzed)
            shareCode = try? await MediFlowAPI.shared.saveReport(analyzed)
            progress = 100
            progressMessage = "Analysis complete."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func generateShareCode() async {
        guard let result else { return }
        loading = true
        errorMessage = nil
        defer { loading = false }
        do { shareCode = try await MediFlowAPI.shared.saveReport(result) }
        catch { errorMessage = error.localizedDescription }
    }

    func addMood(score: Int, note: String) {
        moods.insert(MoodEntry(score: score, note: note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Mood entry" : note), at: 0)
    }

    func resetToday() {
        tasks = tasks.map {
            CareTask(id: $0.id, title: $0.title, subtitle: $0.subtitle, icon: $0.icon, done: false)
        }
    }

    private func makeTasks(from result: AnalysisResult) -> [CareTask] {
        let aiTasks = result.rich_translation.action_items.prefix(4).map {
            CareTask(title: $0, subtitle: "Recommendation extracted from your document", icon: "checkmark.seal.fill", done: false)
        }
        return aiTasks.isEmpty ? Self.defaultTasks : aiTasks
    }

    private func restoreState() {
        guard
            let data = UserDefaults.standard.data(forKey: Self.stateKey),
            let state = try? JSONDecoder().decode(LocalState.self, from: data)
        else { return }

        result = state.result
        shareCode = state.shareCode
        tasks = state.tasks.isEmpty ? Self.defaultTasks : state.tasks
        moods = state.moods
    }

    private func saveState() {
        let state = LocalState(result: result, shareCode: shareCode, tasks: tasks, moods: moods)
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: Self.stateKey)
    }
}

struct LocalState: Codable {
    var result: AnalysisResult?
    var shareCode: String?
    var tasks: [CareTask]
    var moods: [MoodEntry]
}

struct CareTask: Identifiable, Equatable, Codable {
    var id = UUID()
    var title: String
    var subtitle: String
    var icon: String
    var done: Bool
}

struct MoodEntry: Identifiable, Equatable, Codable {
    var id = UUID()
    var score: Int
    var note: String
    var date: Date = Date()
}

struct MainTabView: View {
    @StateObject private var store = MediFlowStore()
    var body: some View {
        TabView {
            HomeView().environmentObject(store).tabItem { Label("Home", systemImage: "house.fill") }
            AnalyzeView().environmentObject(store).tabItem { Label("Analyze", systemImage: "doc.viewfinder.fill") }
            MoodView().environmentObject(store).tabItem { Label("Log", systemImage: "heart.text.square.fill") }
            ReportView().environmentObject(store).tabItem { Label("Report", systemImage: "chart.line.uptrend.xyaxis") }
        }
        .tint(MFColor.navy)
    }
}

struct HomeView: View {
    @EnvironmentObject var store: MediFlowStore
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    hero
                    SectionTitle(title: "Today’s Care Tasks", subtitle: "Completed tasks are reflected in your report")
                    HStack {
                        Text("\(store.tasks.filter { $0.done }.count)/\(store.tasks.count) done")
                            .font(.subheadline.bold())
                            .foregroundStyle(MFColor.charcoal)
                        Spacer()
                        Button("Reset") { store.resetToday() }
                            .font(.subheadline.bold())
                            .foregroundStyle(MFColor.blue)
                    }
                    ForEach(store.tasks.indices, id: \.self) { idx in
                        TaskRow(task: store.tasks[idx]) { store.tasks[idx].done.toggle() }
                    }
                    if let result = store.result {
                        SummaryCard(result: result)
                    }
                    Text("MediFlow does not replace medical diagnosis. It helps you understand medical documents and follow care instructions.")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                }
                .padding(22)
            }
            .background(MFColor.background.ignoresSafeArea())
        }
    }

    var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("MediFlow")
                    .font(.system(size: 40, weight: .black))
                Text("Manage the next steps after care")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            AppLogo(size: 56)
        }
    }

    var hero: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                Label("Today’s Care", systemImage: "cross.case.fill")
                    .font(.caption.bold())
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(MFColor.gold.opacity(0.18))
                    .clipShape(Capsule())
                    .foregroundStyle(MFColor.navy)
                Text("Stay on track after every visit.")
                    .font(.title2.bold())
                    .foregroundStyle(MFColor.navy)
                Text("Manage medication, mood, sleep, and follow-up prep from your document analysis.")
                    .foregroundStyle(.secondary)
                ProgressView(value: Double(store.completionRate), total: 100)
                    .tint(MFColor.gold)
                Text("Today’s completion \(store.completionRate)%")
                    .font(.caption.bold())
                    .foregroundStyle(MFColor.charcoal)
            }
        }
    }
}

struct AnalyzeView: View {
    @EnvironmentObject var store: MediFlowStore
    @State private var code = ""
    @State private var selectedItem: PhotosPickerItem?
    @State private var selectedImage: UIImage?
    @State private var showCamera = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Document Analysis")
                        .font(.system(size: 38, weight: .black))
                        .padding(.top, 20)

                    Card {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Load With Share Code")
                                .font(.title3.bold()).foregroundStyle(MFColor.navy)
                            Text("Enter a code shared by your clinic or caregiver.")
                                .foregroundStyle(.secondary)
                            TextField("MF-XXXXXX", text: $code)
                                .textInputAutocapitalization(.characters)
                                .font(.system(size: 20, weight: .bold, design: .monospaced))
                                .padding()
                                .background(MFColor.background)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                            Button {
                                Task { await store.loadReport(code: code) }
                            } label: {
                                PrimaryButtonLabel(title: "Load Result", icon: "square.and.arrow.down.fill")
                            }
                            .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    .sheet(isPresented: $showCamera) {
                        CameraPicker(image: $selectedImage)
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Analyze My Document")
                                .font(.title3.bold()).foregroundStyle(MFColor.navy)
                            Text("Choose or capture a medical document image for AI analysis.")
                                .foregroundStyle(.secondary)
                            HStack(spacing: 12) {
                                PhotosPicker(selection: $selectedItem, matching: .images) {
                                    PickerButtonLabel(title: selectedImage == nil ? "Choose Photo" : "Change Photo", icon: "photo.on.rectangle.angled")
                                }
                                Button {
                                    showCamera = true
                                } label: {
                                    PickerButtonLabel(title: "Camera", icon: "camera.fill")
                                }
                            }
                            .onChange(of: selectedItem) { _, newItem in
                                Task {
                                    if let data = try? await newItem?.loadTransferable(type: Data.self), let ui = UIImage(data: data) {
                                        selectedImage = ui
                                    }
                                }
                            }
                            if let selectedImage {
                                Image(uiImage: selectedImage)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 220)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 18))
                            } else {
                                VStack(spacing: 12) {
                                    Image(systemName: "doc.text.viewfinder")
                                        .font(.system(size: 42, weight: .semibold))
                                        .foregroundStyle(MFColor.blue)
                                    Text("Add a document photo to preview it here.")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                                .background(MFColor.background)
                                .clipShape(RoundedRectangle(cornerRadius: 18))
                            }
                            Button {
                                if let selectedImage { Task { await store.analyze(image: selectedImage) } }
                            } label: {
                                PrimaryButtonLabel(title: "Start AI Analysis", icon: "sparkles")
                            }
                            .disabled(selectedImage == nil || store.loading)
                        }
                    }

                    if store.loading {
                        Card {
                            VStack(alignment: .leading, spacing: 12) {
                                ProgressView(value: Double(store.progress), total: 100)
                                    .tint(MFColor.gold)
                                Text(store.progressMessage.isEmpty ? "Processing..." : store.progressMessage)
                                    .font(.headline)
                            }
                        }
                    }
                    if let error = store.errorMessage {
                        Text(error)
                            .foregroundStyle(.red)
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.red.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                    if let result = store.result {
                        AnalysisDetailView(result: result, shareCode: store.shareCode) {
                            Task { await store.generateShareCode() }
                        }
                    }
                }
                .padding(22)
            }
            .background(MFColor.background.ignoresSafeArea())
        }
    }
}

struct PickerButtonLabel: View {
    let title: String
    let icon: String
    var body: some View {
        HStack {
            Image(systemName: icon)
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .font(.headline)
        .foregroundStyle(MFColor.navy)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 15)
        .background(.white)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

struct AnalysisDetailView: View {
    let result: AnalysisResult
    let shareCode: String?
    var generate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SummaryCard(result: result)
            if let shareCode {
                Card {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Patient App Share Code").font(.caption.bold()).foregroundStyle(.secondary)
                            Text(shareCode).font(.system(size: 28, weight: .black, design: .monospaced)).foregroundStyle(MFColor.blue)
                            Text("Enter this code in MediFlow on another device to view the same result.").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Copy") { UIPasteboard.general.string = shareCode }
                            .font(.headline)
                    }
                }
            } else {
                Button(action: generate) { PrimaryButtonLabel(title: "Create Share Code", icon: "qrcode") }
            }
            ForEach(result.risk_assessments) { risk in
                RiskCard(risk: risk)
            }
            if !result.rich_translation.medications.isEmpty {
                SectionTitle(title: "Medications", subtitle: "Always follow your clinician’s instructions first")
                ForEach(result.rich_translation.medications) { med in MedicationCard(med: med) }
            }
            if !result.rich_translation.test_results.isEmpty {
                SectionTitle(title: "Test Results", subtitle: "Plain-language explanation compared with normal ranges")
                ForEach(result.rich_translation.test_results) { TestResultCard(result: $0) }
            }
        }
    }
}

struct MoodView: View {
    @EnvironmentObject var store: MediFlowStore
    @State private var score = 3
    @State private var note = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Mood Log").font(.system(size: 38, weight: .black)).padding(.top, 20)
                    Card {
                        VStack(alignment: .leading, spacing: 18) {
                            Text("How are you feeling today?").font(.title2.bold()).foregroundStyle(MFColor.navy)
                            HStack {
                                ForEach(1...5, id: \.self) { n in
                                    Button { score = n } label: {
                                        VStack {
                                            Image(systemName: n <= score ? "sun.max.fill" : "cloud.fill")
                                            Text("\(n)")
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 14)
                                        .background(n == score ? MFColor.gold.opacity(0.22) : MFColor.background)
                                        .clipShape(RoundedRectangle(cornerRadius: 18))
                                    }
                                    .foregroundStyle(n == score ? MFColor.navy : .gray)
                                }
                            }
                            TextField("Write a short note about today", text: $note, axis: .vertical)
                                .lineLimit(3, reservesSpace: true)
                                .padding()
                                .background(MFColor.background)
                                .clipShape(RoundedRectangle(cornerRadius: 18))
                            Button {
                                store.addMood(score: score, note: note)
                                note = ""
                            } label: { PrimaryButtonLabel(title: "Save Entry", icon: "checkmark") }
                        }
                    }
                    SectionTitle(title: "Recent Entries", subtitle: nil)
                    if store.moods.isEmpty {
                        EmptyStateCard(icon: "heart.text.square", title: "No mood entries yet", message: "Your first entry will appear in the report.")
                    } else {
                        ForEach(store.moods) { entry in
                            Card {
                                HStack {
                                    Text("\(entry.score)").font(.title.bold()).foregroundStyle(MFColor.gold)
                                    VStack(alignment: .leading) {
                                        Text(entry.date, style: .date).font(.headline)
                                        Text(entry.note).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }.padding(22)
            }.background(MFColor.background.ignoresSafeArea())
        }
    }
}

struct ReportView: View {
    @EnvironmentObject var store: MediFlowStore
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Report").font(.system(size: 38, weight: .black)).padding(.top, 20)
                    Card {
                        Text("This Week’s Care Report").font(.title2.bold()).foregroundStyle(MFColor.navy)
                        HStack(spacing: 16) {
                            StatBox(title: "Completion", value: "\(store.completionRate)%", icon: "checkmark.circle.fill")
                            StatBox(title: "Mood Logs", value: "\(store.moods.count)", icon: "heart.fill")
                        }
                        ProgressView(value: Double(store.completionRate), total: 100).tint(MFColor.gold)
                    }
                    if let result = store.result {
                        Card {
                            Text("Summary for Your Clinician").font(.title3.bold()).foregroundStyle(MFColor.navy)
                            Text(result.rich_translation.summary).foregroundStyle(MFColor.charcoal).padding(.top, 4)
                            Text("Completed tasks: \(completedTaskText)")
                                .font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
                        }
                    } else {
                        EmptyStateCard(icon: "chart.line.uptrend.xyaxis", title: "Waiting for analysis", message: "Analyze a document or load a share code to fill your weekly report.")
                    }
                    Card {
                        Label("This report is a care support record. Always confirm diagnosis, medication changes, or emergency decisions with a clinician.", systemImage: "shield.lefthalf.filled")
                            .foregroundStyle(MFColor.gold)
                    }
                }.padding(22)
            }.background(MFColor.background.ignoresSafeArea())
        }
    }

    var completedTaskText: String {
        let titles = store.tasks.filter { $0.done }.map(\.title)
        return titles.isEmpty ? "None yet" : titles.joined(separator: ", ")
    }
}

struct SummaryCard: View {
    let result: AnalysisResult
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("Latest Analysis Summary").font(.title3.bold()).foregroundStyle(MFColor.navy)
                Text(result.rich_translation.summary).font(.body).foregroundStyle(MFColor.charcoal)
            }
        }
    }
}

struct RiskCard: View {
    let risk: RiskAssessment
    var color: Color { risk.level == "high" ? .red : risk.level == "medium" ? .orange : .green }
    var body: some View {
        Card {
            HStack(alignment: .top) {
                Circle().fill(color).frame(width: 12, height: 12).padding(.top, 6)
                VStack(alignment: .leading, spacing: 5) {
                    Text(risk.diagnosis).font(.headline).foregroundStyle(MFColor.navy)
                    Text(risk.level.uppercased()).font(.caption.bold()).foregroundStyle(color)
                    Text(risk.reason).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct MedicationCard: View {
    let med: Medication
    var body: some View {
        Card {
            Label(med.name, systemImage: "pills.fill").font(.headline).foregroundStyle(MFColor.navy)
            if let dose = med.dosage_instruction { Text(dose).font(.subheadline).foregroundStyle(.secondary).padding(.top, 3) }
            Text(med.purpose).font(.body).padding(.top, 6)
        }
    }
}

struct TestResultCard: View {
    let result: TestResult
    var color: Color { result.status == "high" ? .red : result.status == "low" ? .blue : .green }
    var body: some View {
        Card {
            HStack {
                VStack(alignment: .leading) {
                    Text(result.name).font(.headline).foregroundStyle(MFColor.navy)
                    if let term = result.original_term { Text(term).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Text("\(result.value) \(result.unit)").font(.headline)
            }
            Text(result.status == "normal" ? "Normal" : result.status == "high" ? "High" : "Low")
                .font(.caption.bold()).foregroundStyle(color).padding(.top, 4)
            Text(result.plain_explanation).font(.subheadline).foregroundStyle(.secondary).padding(.top, 4)
        }
    }
}

struct TaskRow: View {
    let task: CareTask
    var toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 16) {
                Image(systemName: task.icon)
                    .font(.title2)
                    .foregroundStyle(MFColor.blue)
                    .frame(width: 52, height: 52)
                    .background(MFColor.blue.opacity(0.12))
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title).font(.headline).foregroundStyle(.black)
                    Text(task.subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                    .font(.title)
                    .foregroundStyle(task.done ? MFColor.gold : MFColor.gray)
            }
            .padding(18)
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.04), radius: 12, y: 6)
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 18, y: 8)
    }
}

struct EmptyStateCard: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(MFColor.blue)
                Text(title)
                    .font(.headline)
                    .foregroundStyle(MFColor.navy)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct SectionTitle: View {
    let title: String
    let subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title2.bold()).foregroundStyle(MFColor.navy)
            if let subtitle { Text(subtitle).foregroundStyle(.secondary) }
        }
    }
}

struct PrimaryButtonLabel: View {
    let title: String
    let icon: String
    var body: some View {
        HStack { Image(systemName: icon); Text(title) }
            .font(.headline.bold())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(MFColor.navy)
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct StatBox: View {
    let title: String
    let value: String
    let icon: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).foregroundStyle(MFColor.blue)
            Text(value).font(.title.bold()).foregroundStyle(MFColor.navy)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MFColor.background)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}
struct CameraPicker: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        picker.allowsEditing = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker

        init(_ parent: CameraPicker) {
            self.parent = parent
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]
        ) {
            if let uiImage = info[.originalImage] as? UIImage {
                parent.image = uiImage
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
