import SwiftUI
import Speech
import AVFoundation
import UIKit

@main
struct LectureTranslatorApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

// MARK: - Data Models
struct MCQQuestion: Identifiable, Codable, Hashable {
    let id: UUID
    let question: String
    let options: [String]
    let correctAnswer: Int
    let explanation: String
    var difficulty: QuestionDifficulty
    var topic: String
    
    init(question: String, options: [String], correctAnswer: Int, explanation: String, difficulty: QuestionDifficulty = .medium, topic: String = "") {
        self.id = UUID()
        self.question = question
        self.options = options
        self.correctAnswer = correctAnswer
        self.explanation = explanation
        self.difficulty = difficulty
        self.topic = topic
    }
}

enum QuestionDifficulty: String, CaseIterable, Codable {
    case easy = "Easy"
    case medium = "Medium"
    case hard = "Hard"
}

struct StudySession: Identifiable, Codable {
    let id = UUID()
    let date = Date()
    let transcript: String
    let duration: TimeInterval
    let wordCount: Int
    let language: String
}

struct LearningAnalytics: Codable {
    var totalStudyTime: TimeInterval = 0
    var questionsAnswered: Int = 0
    var correctAnswers: Int = 0
    var averageScore: Double = 0
    var weakTopics: [String] = []
    var strongTopics: [String] = []
    var studySessions: [StudySession] = []
}

struct QuizResult {
    let totalQuestions: Int
    let correctAnswers: Int
    let score: Double
    let answers: [Int?]
    let timeSpent: TimeInterval
    let difficulty: QuestionDifficulty
}

struct ImpactMetrics: Codable {
    var studentsHelped: Int = 0
    var totalHoursTranscribed: Double = 0
    var accessibilityFeaturesUsed: Int = 0
    var totalWordsProcessed: Int = 0
    var notesShared: Int = 0
}

// MARK: - Localization
enum AppLanguage: String, CaseIterable, Codable {
    case english = "en-US"
    case spanish = "es-ES"
    case chinese = "zh-CN"
    case vietnamese = "vi-VN"
    case korean = "ko-KR"
    case french = "fr-FR"
    case german = "de-DE"
    case japanese = "ja-JP"
    case hindi = "hi-IN"
    case arabic = "ar-SA"
    
    var displayName: String {
        switch self {
        case .english: return "English"
        case .spanish: return "Español"
        case .chinese: return "中文"
        case .vietnamese: return "Tiếng Việt"
        case .korean: return "한국어"
        case .french: return "Français"
        case .german: return "Deutsch"
        case .japanese: return "日本語"
        case .hindi: return "हिन्दी"
        case .arabic: return "العربية"
        }
    }
    
    var locale: Locale { Locale(identifier: rawValue) }
    
    var translationName: String {
        switch self {
        case .english: return "English"
        case .spanish: return "Spanish"
        case .chinese: return "Chinese (Simplified)"
        case .vietnamese: return "Vietnamese"
        case .korean: return "Korean"
        case .french: return "French"
        case .german: return "German"
        case .japanese: return "Japanese"
        case .hindi: return "Hindi"
        case .arabic: return "Arabic"
        }
    }
}

enum AccessibilityMode: Codable {
    case standard
    case dyslexiaFriendly
    case highContrast
    case largeText
}

// MARK: - Speech Recognition Manager
@MainActor
class SpeechRecognitionManager: ObservableObject {
    @Published var transcript = ""
    @Published var isRecording = false
    @Published var errorMessage: String?
    @Published var currentLanguage: AppLanguage = .english
    
    private var recognitionTask: SFSpeechRecognitionTask?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var audioEngine = AVAudioEngine()
    private var speechRecognizer: SFSpeechRecognizer?
    
    init() {
        updateRecognizer(for: currentLanguage)
    }
    
    func updateRecognizer(for language: AppLanguage) {
        currentLanguage = language
        speechRecognizer = SFSpeechRecognizer(locale: language.locale)
    }
    
    nonisolated func startRecognition() {
        Task { @MainActor in await self.performStartRecognition() }
    }
    
    private func performStartRecognition() async {
        guard !isRecording else { return }
        do {
            guard await checkMicrophonePermissions() else {
                errorMessage = "Microphone permission denied"
                return
            }
            try await configureAudioSession()
            guard let recognizer = speechRecognizer, recognizer.isAvailable else {
                errorMessage = "Speech recognizer not available for \(currentLanguage.displayName)"
                return
            }
            
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if #available(iOS 16.0, *) { request.addsPunctuation = true }
            recognitionRequest = request
            
            let inputNode = audioEngine.inputNode
            let recordingFormat = inputNode.outputFormat(forBus: 0)
            
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
                self?.recognitionRequest?.append(buffer)
            }
            
            audioEngine.prepare()
            try audioEngine.start()
            
            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    if let result = result {
                        self?.transcript = result.bestTranscription.formattedString
                    }
                    if let error = error {
                        self?.errorMessage = error.localizedDescription
                    }
                }
            }
            isRecording = true
        } catch {
            errorMessage = "Failed to start recording: \(error.localizedDescription)"
        }
    }
    
    nonisolated func stopRecognition() {
        Task { @MainActor in await self.performStopRecognition() }
    }
    
    private func performStopRecognition() async {
        recognitionRequest?.endAudio()
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
        try? await Task.sleep(nanoseconds: 500_000_000)
        recognitionTask?.finish()
        recognitionTask = nil
        recognitionRequest = nil
        do {
            try AVAudioSession.sharedInstance().setActive(false)
        } catch {
            print("Error deactivating audio session: \(error)")
        }
        isRecording = false
    }
    
    private func checkMicrophonePermissions() async -> Bool {
        let audioSession = AVAudioSession.sharedInstance()
        switch audioSession.recordPermission {
        case .granted: return true
        case .denied: return false
        case .undetermined:
            return await withCheckedContinuation { cont in
                audioSession.requestRecordPermission { cont.resume(returning: $0) }
            }
        @unknown default: return false
        }
    }
    
    private func configureAudioSession() async throws {
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
        try audioSession.setActive(true)
    }
    
    func clearTranscript() {
        transcript = ""
        errorMessage = nil
    }
    
    deinit {
        recognitionTask?.cancel()
        recognitionRequest?.endAudio()
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
    }
}

// MARK: - DeepSeek API Manager
@MainActor
class DeepSeekAPIManager {
    private let apiKey: String
    private let session: URLSession
    
    enum APIError: LocalizedError {
        case invalidURL
        case networkError(Error)
        case timeout
        case invalidResponse
        case apiError(String)
        
        var errorDescription: String? {
            switch self {
            case .invalidURL: return "Invalid API URL"
            case .networkError(let e): return "Network error: \(e.localizedDescription)"
            case .timeout: return "Request timed out"
            case .invalidResponse: return "Invalid response from API"
            case .apiError(let msg): return "API error: \(msg)"
            }
        }
    }
    
    init(apiKey: String) {
        self.apiKey = apiKey
        let config = URLSessionConfiguration.default
        // Extended timeouts to minimize client-side time constraints
        config.timeoutIntervalForRequest = 180   // 3 minutes
        config.timeoutIntervalForResource = 600  // 10 minutes
        config.waitsForConnectivity = true
        self.session = URLSession(configuration: config)
    }

    
    func generateMCQ(inputText: String, difficulty: String, language: AppLanguage, questionCount: Int) async -> Result<[MCQQuestion], APIError> {
        guard !inputText.isEmpty else { return .failure(.apiError("Input text is empty")) }
        let prompt = """
        Based on the following content, create exactly \(questionCount) multiple choice questions in JSON format with \(difficulty) difficulty.
        IMPORTANT: Generate ALL questions, options, explanations, and topics in \(language.translationName). The entire response must be in \(language.translationName).
        Return ONLY a JSON array with this structure:
        [{"question":"...","options":["A","B","C","D"],"correctAnswer":0,"explanation":"...","difficulty":"\(difficulty)","topic":"..."}]
        Content:
        \(inputText)
        """
        let result = await makeRequest(prompt: prompt, maxTokens: max(2000, questionCount * 600))

        switch result {
        case .success(let response):
            if let questions = parseMCQResponse(response) { return .success(questions) }
            else { return .failure(.invalidResponse) }
        case .failure(let e): return .failure(e)
        }
    }
    
    func generateNotes(inputText: String, language: AppLanguage) async -> Result<String, APIError> {
        guard !inputText.isEmpty else { return .failure(.apiError("Input text is empty")) }
        let prompt = """
        Create well-structured study notes from the following content in \(language.translationName):
        - Use clear headings and subheadings
        - Include key concepts and definitions
        - Highlight important points
        - Use bullet points for easy scanning
        IMPORTANT: Write the entire notes in \(language.translationName).
        Content:
        \(inputText)
        """
        return await makeRequest(prompt: prompt, maxTokens: 4000)
    }
    
    func translate(text: String, to: String) async -> Result<String, APIError> {
        guard !text.isEmpty else { return .failure(.apiError("Text is empty")) }
        let prompt = "Translate the following text to \(to). Return ONLY the translation:\n\n\(text)"
        return await makeRequest(prompt: prompt, maxTokens: 2000, temperature: 0.3)
    }
    
    func answerQuestion(question: String, context: String, language: AppLanguage) async -> Result<String, APIError> {
        guard !question.isEmpty else { return .failure(.apiError("Question is empty")) }
        let prompt = """
        Based on the following lecture transcript, answer this question in \(language.translationName):
        Question: \(question)
        Transcript:
        \(context)
        IMPORTANT: Provide your answer in \(language.translationName). The answer should be clear and concise, based only on the information in the transcript.
        """
        return await makeRequest(prompt: prompt, maxTokens: 1000)
    }
    
    private func makeRequest(prompt: String, maxTokens: Int, temperature: Double = 0.7) async -> Result<String, APIError> {
        guard let url = URL(string: "https://api.deepseek.com/v1/chat/completions") else { return .failure(.invalidURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 180  // per-request timeout

        let body: [String: Any] = [
            "model": "deepseek-chat",
            "messages": [["role": "user", "content": prompt]],
            "max_tokens": maxTokens,
            "temperature": temperature
        ]
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch { return .failure(.networkError(error)) }

        // Retry with exponential backoff for transient errors
        let maxRetries = 2
        var attempt = 0
        while attempt <= maxRetries {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { return .failure(.invalidResponse) }
                guard 200...299 ~= http.statusCode else {
                    let message: String
                    if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let err = (obj["error"] as? [String: Any])?["message"] as? String {
                        message = "HTTP \(http.statusCode): \(err)"
                    } else {
                        message = "HTTP \(http.statusCode)"
                    }
                    if [408, 429, 500, 502, 503, 504].contains(http.statusCode) && attempt < maxRetries {
                        attempt += 1
                        try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 * (attempt * 2)))
                        continue
                    }
                    return .failure(.apiError(message))
                }
                if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let choices = json["choices"] as? [[String: Any]],
                   let first = choices.first,
                   let message = first["message"] as? [String: Any],
                   let content = message["content"] as? String {
                    return .success(content)
                } else {
                    return .failure(.invalidResponse)
                }
            } catch let e as URLError where e.code == .timedOut {
                if attempt < maxRetries { attempt += 1; continue }
                return .failure(.timeout)
            } catch {
                if attempt < maxRetries { attempt += 1; continue }
                return .failure(.networkError(error))
            }
        }
        return .failure(.invalidResponse)
    }

    
    private func parseMCQResponse(_ response: String) -> [MCQQuestion]? {
        let cleanedJSON = extractJSON(from: response)
        guard let data = cleanedJSON.data(using: .utf8) else { return nil }
        do {
            let decoder = JSONDecoder()
            return try decoder.decode([MCQQuestion].self, from: data)
        } catch {
            return parseManually(from: cleanedJSON)
        }
    }
    
    private func extractJSON(from response: String) -> String {
        var cleaned = response.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(of: "```json", with: "")
        cleaned = cleaned.replacingOccurrences(of: "```", with: "")
        if let startIdx = cleaned.firstIndex(of: "["),
           let endIdx = cleaned.lastIndex(of: "]") {
            return String(cleaned[startIdx...endIdx])
        }
        return cleaned
    }
    
    private func parseManually(from json: String) -> [MCQQuestion]? {
        guard let data = json.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }
        var questions: [MCQQuestion] = []
        for item in array {
            guard let question = item["question"] as? String,
                  let options = item["options"] as? [String], options.count == 4,
                  let correctAnswer = item["correctAnswer"] as? Int,
                  (0..<4).contains(correctAnswer) else { continue }
            let explanation = item["explanation"] as? String ?? "No explanation"
            let difficultyStr = item["difficulty"] as? String ?? "Medium"
            let difficulty = QuestionDifficulty(rawValue: difficultyStr) ?? .medium
            let topic = item["topic"] as? String ?? ""
            let mcq = MCQQuestion(question: question, options: options, correctAnswer: correctAnswer, explanation: explanation, difficulty: difficulty, topic: topic)
            questions.append(mcq)
        }
        return questions.isEmpty ? nil : questions
    }
}

// MARK: - Learning Analytics Manager
@MainActor
class LearningAnalyticsManager: ObservableObject {
    @Published var analytics = LearningAnalytics()
    @Published var impactMetrics = ImpactMetrics()
    
    private let analyticsKey = "saved_analytics"
    private let metricsKey = "saved_metrics"
    private let defaults = UserDefaults.standard
    
    init() { loadData() }
    
    func saveData() {
        if let analyticsData = try? JSONEncoder().encode(analytics) {
            defaults.set(analyticsData, forKey: analyticsKey)
        }
        if let metricsData = try? JSONEncoder().encode(impactMetrics) {
            defaults.set(metricsData, forKey: metricsKey)
        }
        defaults.synchronize()
    }
    
    func loadData() {
        if let analyticsData = defaults.data(forKey: analyticsKey),
           let decoded = try? JSONDecoder().decode(LearningAnalytics.self, from: analyticsData) {
            analytics = decoded
        }
        if let metricsData = defaults.data(forKey: metricsKey),
           let decoded = try? JSONDecoder().decode(ImpactMetrics.self, from: metricsData) {
            impactMetrics = decoded
        }
    }
    
    func clearAllData() {
        analytics = LearningAnalytics()
        impactMetrics = ImpactMetrics()
        defaults.removeObject(forKey: analyticsKey)
        defaults.removeObject(forKey: metricsKey)
        defaults.synchronize()
    }
    
    func recordStudySession(_ session: StudySession) {
        analytics.studySessions.append(session)
        analytics.totalStudyTime += session.duration
        impactMetrics.totalHoursTranscribed += session.duration / 3600
        impactMetrics.totalWordsProcessed += session.wordCount
        saveData()
    }
    
    func recordQuizResult(_ result: QuizResult, questions: [MCQQuestion]) {
        analytics.questionsAnswered += result.totalQuestions
        analytics.correctAnswers += result.correctAnswers
        if analytics.questionsAnswered > 0 {
            analytics.averageScore = Double(analytics.correctAnswers) / Double(analytics.questionsAnswered) * 100
        }
        for (idx, question) in questions.enumerated() {
            if let userAnswer = result.answers[idx] {
                updateTopicStrength(question.topic, isCorrect: userAnswer == question.correctAnswer)
            }
        }
        saveData()
    }
    
    private func updateTopicStrength(_ topic: String, isCorrect: Bool) {
        guard !topic.isEmpty else { return }
        if isCorrect {
            if !analytics.strongTopics.contains(topic) { analytics.strongTopics.append(topic) }
            analytics.weakTopics.removeAll { $0 == topic }
        } else {
            if !analytics.weakTopics.contains(topic) { analytics.weakTopics.append(topic) }
        }
    }
    
    func getPersonalizedDifficulty() -> QuestionDifficulty {
        if analytics.averageScore >= 80 { return .hard }
        if analytics.averageScore >= 60 { return .medium }
        return .easy
    }
}

// MARK: - Localization Manager
@MainActor
class LocalizationManager: ObservableObject {
    @Published var inputLanguage: AppLanguage = .english
    @Published var outputLanguage: AppLanguage = .spanish
    @Published var accessibilityMode: AccessibilityMode = .standard
}

// MARK: - Color Extensions
extension Color {
    static let darkBlue = Color(red: 0.1, green: 0.15, blue: 0.3)
    static let mediumBlue = Color(red: 0.15, green: 0.25, blue: 0.45)
    static let accentBlue = Color(red: 0.2, green: 0.4, blue: 0.8)
    static let accessibleGreen = Color(red: 0.2, green: 0.7, blue: 0.3)
    static let warningOrange = Color(red: 0.9, green: 0.6, blue: 0.2)
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

// MARK: - Button Styles
struct ModernButtonStyle: ButtonStyle {
    let color: Color
    let isDisabled: Bool
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(isDisabled ? Color.gray.opacity(0.5) : color)
            .clipShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.8 : 1.0)
            .shadow(color: .black.opacity(0.2), radius: 4, x: 0, y: 2)
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}

// MARK: - Main Content View
struct ContentView: View {
    @StateObject private var speechManager = SpeechRecognitionManager()
    // Inject your real key securely (e.g., from the Keychain or a config file)
    private let apiManager = DeepSeekAPIManager(apiKey: "Enter_API_Key")
    @StateObject private var analyticsManager = LearningAnalyticsManager()
    @StateObject private var localizationManager = LocalizationManager()
    
    @State private var translatedText = ""
    @State private var mcqQuestions: [MCQQuestion] = []
    @State private var summarizedNotes = ""
    
    @State private var isTranslating = false
    @State private var isGeneratingQuestions = false
    @State private var isGeneratingNotes = false
    
    @State private var showQuestionsView = false
    @State private var showNotesView = false
    @State private var showQAView = false
    @State private var selectedTab = 0
    @State private var showMCQCountPicker = false
    @State private var selectedMCQCount = 5
    
    // NEW: explicit error states to prevent flicker
    @State private var notesError: String? = nil
    @State private var mcqError: String? = nil
    
    @State private var selectedDifficulty: QuestionDifficulty = .medium

    
    var body: some View {
        TabView(selection: $selectedTab) {
            mainRecordingView
                .tabItem { Image(systemName: "mic.fill"); Text("Record") }
                .tag(0)
            analyticsView
                .tabItem { Image(systemName: "chart.bar.fill"); Text("Analytics") }
                .tag(1)
            accessibilityView
                .tabItem { Image(systemName: "accessibility"); Text("Settings") }
                .tag(2)
        }
        .accentColor(.accentBlue)
        .onAppear { requestSpeechAuthorization() }
    }
    
    private var mainRecordingView: some View {
        ZStack {
            backgroundGradient().ignoresSafeArea()
            ScrollView {
                VStack(spacing: 24) {
                    // Header
                    VStack(spacing: 8) {
                        HStack {
                            Text("Live Transcript").font(.title.bold()).foregroundColor(.white)
                            Spacer()
                            if speechManager.isRecording {
                                HStack(spacing: 6) {
                                    Circle().fill(Color.red).frame(width: 8, height: 8)
                                        .scaleEffect(speechManager.isRecording ? 1.2 : 1.0)
                                        .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: speechManager.isRecording)
                                    Text("Recording").font(.caption.weight(.medium)).foregroundColor(.red)
                                }
                            }
                        }
                    }
                    
                    // Language selectors
                    VStack(spacing: 12) {
                        HStack {
                            Text("Input Language:").foregroundColor(.white.opacity(0.8)).font(.caption)
                            Picker("Input Language", selection: $localizationManager.inputLanguage) {
                                ForEach(AppLanguage.allCases, id: \.self) { Text($0.displayName).tag($0) }
                            }
                            .pickerStyle(MenuPickerStyle())
                            .onChange(of: localizationManager.inputLanguage) { speechManager.updateRecognizer(for: $0) }
                            Spacer()
                        }
                        HStack {
                            Text("Translate To:").foregroundColor(.white.opacity(0.8)).font(.caption)
                            Picker("Output Language", selection: $localizationManager.outputLanguage) {
                                ForEach(AppLanguage.allCases, id: \.self) { Text($0.displayName).tag($0) }
                            }
                            .pickerStyle(MenuPickerStyle())
                            Spacer()
                        }
                    }.font(.caption)
                    
                    // Transcript
                    VStack(spacing: 12) {
                        HStack {
                            Text("Transcript").font(.headline.weight(.semibold)).foregroundColor(.white)
                            Spacer()
                            Button {
                                if speechManager.isRecording { speechManager.stopRecognition() }
                                else { speechManager.startRecognition() }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: speechManager.isRecording ? "stop.circle.fill" : "mic.circle.fill").font(.title2)
                                    Text(speechManager.isRecording ? "Stop" : "Start").font(.caption.weight(.medium))
                                }.foregroundColor(speechManager.isRecording ? .red : .accessibleGreen)
                            }
                            Text("\(wordCount(speechManager.transcript)) words")
                                .font(.caption).foregroundColor(.white.opacity(0.7))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color.white.opacity(0.1)).clipShape(Capsule())
                            if !speechManager.transcript.isEmpty {
                                Button("Clear") {
                                    speechManager.clearTranscript()
                                    translatedText = ""
                                    summarizedNotes = ""
                                    mcqQuestions = []
                                    notesError = nil
                                    mcqError = nil
                                }
                                .font(.caption.weight(.medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Color.red.opacity(0.8))
                                .clipShape(Capsule())
                            }
                        }
                        ScrollView {
                            Text(speechManager.transcript.isEmpty ? "Tap the microphone to start recording..." : speechManager.transcript)
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(cardBackground())
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .foregroundColor(textColor())
                                .font(accessibilityFont())
                        }
                        .frame(maxHeight: 300)
                    }
                    
                    // Translation
                    VStack(spacing: 12) {
                        HStack {
                            Text("Translation").font(.headline.weight(.semibold)).foregroundColor(.white)
                            Spacer()
                            if isTranslating { ProgressView().scaleEffect(0.8).progressViewStyle(CircularProgressViewStyle(tint: .white)) }
                        }
                        ScrollView {
                            Text(isTranslating ? "Translating..." : (translatedText.isEmpty ? "Translation will appear here..." : translatedText))
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(cardBackground())
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .foregroundColor(textColor())
                                .font(accessibilityFont())
                        }
                        .frame(maxHeight: 140)
                    }
                    
                    // Controls
                    VStack(spacing: 16) {
                        HStack(spacing: 16) {
                            Button("Translate") { startTranslation() }
                                .buttonStyle(ModernButtonStyle(color: .darkBlue, isDisabled: speechManager.transcript.isEmpty))
                                .disabled(speechManager.transcript.isEmpty)
                            Button("MCQ Quiz") { showMCQCountPicker = true }
                                .buttonStyle(ModernButtonStyle(color: .darkBlue, isDisabled: speechManager.transcript.isEmpty))
                                .disabled(speechManager.transcript.isEmpty)
                        }
                        HStack(spacing: 16) {
                            Button("Study Notes") { generateSummarizedNotes() }
                                .buttonStyle(ModernButtonStyle(color: .darkBlue, isDisabled: speechManager.transcript.isEmpty))
                                .disabled(speechManager.transcript.isEmpty)
                            Button("Ask Questions") { showQAView = true }
                                .buttonStyle(ModernButtonStyle(color: .purple, isDisabled: speechManager.transcript.isEmpty))
                                .disabled(speechManager.transcript.isEmpty)
                        }
                    }
                }
                .padding(20)
            }
        }
        .sheet(isPresented: $showQuestionsView) {
            MCQQuizView(
                questions: mcqQuestions,
                isGenerating: $isGeneratingQuestions,
                analytics: analyticsManager,
                difficulty: analyticsManager.getPersonalizedDifficulty(),
                error: $mcqError
            )
        }
        .sheet(isPresented: $showNotesView) {
            NotesView(notes: $summarizedNotes, isGenerating: $isGeneratingNotes, error: $notesError)
        }

        .sheet(isPresented: $showQAView) {
            QAView(transcript: speechManager.transcript, apiManager: apiManager, language: localizationManager.outputLanguage)
        }
        .sheet(isPresented: $showMCQCountPicker) {
            MCQCountPickerView(
                selectedCount: $selectedMCQCount,
                selectedDifficulty: $selectedDifficulty,
                onGenerate: {
                    showMCQCountPicker = false
                    generateMCQQuestions()
                }
            )
        }

    }
    
    private var analyticsView: some View { LearningAnalyticsView(analytics: analyticsManager) }
    private var accessibilityView: some View { AccessibilitySettingsView(localizationManager: localizationManager) }
    
    // MARK: - Helpers
    private func accessibilityFont() -> Font {
        switch localizationManager.accessibilityMode {
        case .largeText: return .title2
        case .dyslexiaFriendly: return .system(.body, design: .monospaced)
        default: return .body
        }
    }
    
    private func backgroundGradient() -> LinearGradient {
        if localizationManager.accessibilityMode == .highContrast {
            return LinearGradient(colors: [.black, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
        } else {
            return LinearGradient(colors: [.darkBlue, .mediumBlue], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
    private func cardBackground() -> Material { localizationManager.accessibilityMode == .highContrast ? .ultraThick : .thinMaterial }
    private func textColor() -> Color { localizationManager.accessibilityMode == .highContrast ? .white : .primary }
    private func wordCount(_ text: String) -> Int { text.split { $0.isWhitespace }.count }
    private func requestSpeechAuthorization() { SFSpeechRecognizer.requestAuthorization { _ in } }
    private func getTargetLanguage() -> String { localizationManager.outputLanguage.translationName }
    
    // MARK: - AI Actions
    private func startTranslation() {
        guard !speechManager.transcript.isEmpty else { return }
        isTranslating = true
        Task {
            let result = await apiManager.translate(text: speechManager.transcript, to: getTargetLanguage())
            await MainActor.run {
                switch result {
                case .success(let translation):
                    translatedText = translation
                    analyticsManager.impactMetrics.accessibilityFeaturesUsed += 1
                    analyticsManager.saveData()
                case .failure(let error):
                    translatedText = "Translation failed: \(error.localizedDescription)"
                }
                isTranslating = false
            }
        }
    }
    
    private func generateMCQQuestions() {
        guard !speechManager.transcript.isEmpty else { return }
        mcqError = nil
        isGeneratingQuestions = true
        showQuestionsView = true
        mcqQuestions = []
        let difficulty = selectedDifficulty

        Task {
            let result = await apiManager.generateMCQ(
                inputText: speechManager.transcript,
                difficulty: difficulty.rawValue,
                language: localizationManager.outputLanguage,
                questionCount: selectedMCQCount
            )
            await MainActor.run {
                switch result {
                case .success(let questions):
                    mcqQuestions = questions
                    mcqError = nil
                case .failure(let error):
                    mcqQuestions = []
                    mcqError = error.localizedDescription
                }
                isGeneratingQuestions = false
            }
        }
    }
    
    private func generateSummarizedNotes() {
        guard !speechManager.transcript.isEmpty else { return }
        notesError = nil
        isGeneratingNotes = true
        showNotesView = true
        summarizedNotes = ""
        Task {
            let result = await apiManager.generateNotes(inputText: speechManager.transcript, language: localizationManager.outputLanguage)
            await MainActor.run {
                switch result {
                case .success(let notes):
                    summarizedNotes = notes
                    notesError = nil
                    let session = StudySession(
                        transcript: speechManager.transcript,
                        duration: 60,
                        wordCount: wordCount(speechManager.transcript),
                        language: localizationManager.inputLanguage.rawValue
                    )
                    analyticsManager.recordStudySession(session)
                case .failure(let error):
                    summarizedNotes = ""
                    notesError = error.localizedDescription
                }
                isGeneratingNotes = false
            }
        }
    }
}

struct MCQCountPickerView: View {
    @Binding var selectedCount: Int
    @Binding var selectedDifficulty: QuestionDifficulty
    let onGenerate: () -> Void
    @Environment(\.dismiss) private var dismiss
    
    let questionCounts = Array(stride(from: 5, through: 20, by: 5))
    
    var body: some View {
        NavigationView {
            VStack(spacing: 24) {
                Text("Choose Difficulty")
                    .font(.headline)
                Picker("Difficulty", selection: $selectedDifficulty) {
                    ForEach(QuestionDifficulty.allCases, id: \.self) { diff in
                        Text(diff.rawValue).tag(diff)
                    }
                }
                .pickerStyle(SegmentedPickerStyle())
                .padding(.horizontal)
                
                Text("How many questions?")
                    .font(.headline)
                Picker("Question count", selection: $selectedCount) {
                    ForEach(questionCounts, id: \.self) { count in
                        Text("\(count)").tag(count)
                    }
                }
                .pickerStyle(SegmentedPickerStyle())
                .padding(.horizontal)
                
                Button("Generate Quiz", action: onGenerate)
                    .buttonStyle(ModernButtonStyle(color: .accentBlue, isDisabled: false))
                    .padding()
            }
            .navigationBarItems(trailing: Button("Cancel") { dismiss() })
        }
    }
}

// MARK: - Q&A View
struct QAView: View {
    let transcript: String
    let apiManager: DeepSeekAPIManager
    let language: AppLanguage
    @Environment(\.dismiss) private var dismiss
    
    @State private var question = ""
    @State private var conversationHistory: [(question: String, answer: String)] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    
    var body: some View {
        NavigationView {
            ZStack {
                LinearGradient(colors: [Color.darkBlue.opacity(0.3), Color.mediumBlue.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
                VStack(spacing: 0) {
                    VStack(spacing: 8) {
                        Image(systemName: "questionmark.bubble.fill").font(.system(size: 48)).foregroundColor(.accentBlue)
                        Text("Ask Questions").font(.title.bold())
                        Text("Ask anything about your lecture").font(.subheadline).foregroundColor(.secondary)
                    }.padding()
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 16) {
                                if conversationHistory.isEmpty {
                                    VStack(spacing: 16) {
                                        Image(systemName: "text.bubble").font(.system(size: 64)).foregroundColor(.secondary.opacity(0.5))
                                        Text("No questions yet").font(.headline).foregroundColor(.secondary)
                                        Text("Ask a question about your lecture transcript to get started").font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                                    }.padding(.top, 40)
                                } else {
                                    ForEach(Array(conversationHistory.enumerated()), id: \.offset) { index, item in
                                        VStack(alignment: .leading, spacing: 12) {
                                            HStack(alignment: .top, spacing: 12) {
                                                Image(systemName: "person.circle.fill").font(.title2).foregroundColor(.accentBlue)
                                                Text(item.question).font(.body).padding(12)
                                                    .background(Color.accentBlue.opacity(0.1))
                                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                            HStack(alignment: .top, spacing: 12) {
                                                Image(systemName: "brain.head.profile").font(.title2).foregroundColor(.accessibleGreen)
                                                Text(item.answer).font(.body).padding(12)
                                                    .background(Color.accessibleGreen.opacity(0.1))
                                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                        }
                                        .id(index)
                                    }
                                }
                            }.padding()
                        }
                        .onChange(of: conversationHistory.count) { _ in
                            if let last = conversationHistory.indices.last {
                                withAnimation { proxy.scrollTo(last, anchor: .bottom) }
                            }
                        }
                    }
                    if isLoading {
                        HStack(spacing: 12) { ProgressView().scaleEffect(0.8); Text("Thinking...").font(.subheadline).foregroundColor(.secondary) }.padding()
                    }
                    if let errorMessage { Text(errorMessage).font(.caption).foregroundColor(.red).padding(.horizontal) }
                    VStack(spacing: 12) {
                        Divider()
                        HStack(spacing: 12) {
                            TextField("Ask a question...", text: $question, axis: .vertical)
                                .textFieldStyle(RoundedBorderTextFieldStyle()).lineLimit(1...4).disabled(isLoading)
                            Button(action: submitQuestion) {
                                Image(systemName: "paperplane.fill").font(.title3).foregroundColor(.white)
                                    .frame(width: 44, height: 44).background(question.isEmpty || isLoading ? Color.gray : Color.accentBlue).clipShape(Circle())
                            }.disabled(question.isEmpty || isLoading)
                        }.padding()
                    }.background(.ultraThinMaterial)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Clear") { conversationHistory.removeAll(); errorMessage = nil }
                        .foregroundColor(.accentBlue).disabled(conversationHistory.isEmpty)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }.foregroundColor(.accentBlue)
                }
            }
        }
    }
    
    private func submitQuestion() {
        let current = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !current.isEmpty else { return }
        question = ""
        errorMessage = nil
        isLoading = true
        Task {
            let result = await apiManager.answerQuestion(question: current, context: transcript, language: language)
            await MainActor.run {
                switch result {
                case .success(let answer): conversationHistory.append((question: current, answer: answer))
                case .failure(let error): errorMessage = error.localizedDescription
                }
                isLoading = false
            }
        }
    }
}

// MARK: - Learning Analytics View
struct LearningAnalyticsView: View {
    @ObservedObject var analytics: LearningAnalyticsManager
    
    var body: some View {
        NavigationView {
            ZStack {
                LinearGradient(colors: [Color.darkBlue.opacity(0.3), Color.mediumBlue.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 24) {
                        VStack(spacing: 8) {
                            Image(systemName: "chart.bar.fill").font(.system(size: 48)).foregroundColor(.accentBlue)
                            Text("Learning Analytics").font(.title.bold())
                            Text("Track your progress").font(.subheadline).foregroundColor(.secondary)
                        }.padding(.top)
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Personal Progress").font(.title2.bold())
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                                StatCard(title: "Study Time", value: formatTime(analytics.analytics.totalStudyTime), icon: "clock.fill", color: .accentBlue)
                                StatCard(title: "Questions", value: "\(analytics.analytics.questionsAnswered)", icon: "questionmark.circle.fill", color: .orange)
                                StatCard(title: "Average Score", value: "\(Int(analytics.analytics.averageScore))%", icon: "chart.line.uptrend.xyaxis", color: .accessibleGreen)
                                StatCard(title: "Sessions", value: "\(analytics.analytics.studySessions.count)", icon: "book.fill", color: .purple)
                            }
                        }
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Usage Stats").font(.title2.bold())
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                                StatCard(title: "Hours Transcribed", value: String(format: "%.1f", analytics.impactMetrics.totalHoursTranscribed), icon: "waveform.circle.fill", color: .accentBlue)
                                StatCard(title: "Words Processed", value: formatLargeNumber(analytics.impactMetrics.totalWordsProcessed), icon: "textformat", color: .orange)
                                StatCard(title: "Accessibility Uses", value: "\(analytics.impactMetrics.accessibilityFeaturesUsed)", icon: "accessibility", color: .purple)
                                StatCard(title: "Notes Shared", value: "\(analytics.impactMetrics.notesShared)", icon: "square.and.arrow.up", color: .accessibleGreen)
                            }
                        }
                        if !analytics.analytics.weakTopics.isEmpty || !analytics.analytics.strongTopics.isEmpty {
                            VStack(alignment: .leading, spacing: 16) {
                                Text("Learning Insights").font(.title2.bold())
                                if !analytics.analytics.strongTopics.isEmpty {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("Strong Topics").font(.headline).foregroundColor(.accessibleGreen)
                                        FlowLayout(items: analytics.analytics.strongTopics, color: .accessibleGreen)
                                    }
                                }
                                if !analytics.analytics.weakTopics.isEmpty {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("Areas for Improvement").font(.headline).foregroundColor(.warningOrange)
                                        FlowLayout(items: analytics.analytics.weakTopics, color: .warningOrange)
                                    }
                                }
                            }
                        }
                        if !analytics.analytics.studySessions.isEmpty {
                            VStack(alignment: .leading, spacing: 16) {
                                Text("Recent Sessions").font(.title2.bold())
                                ForEach(analytics.analytics.studySessions.suffix(5).reversed(), id: \.id) { SessionCard(session: $0) }
                            }
                        }
                    }
                    .padding()
                }
            }
            .navigationBarHidden(true)
        }
    }
    
    private func formatTime(_ t: TimeInterval) -> String {
        let h = Int(t) / 3600
        let m = (Int(t) % 3600) / 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
    private func formatLargeNumber(_ n: Int) -> String {
        n >= 1000 ? String(format: "%.1fK", Double(n)/1000.0) : "\(n)"
    }
}

struct StatCard: View {
    let title: String
    let value: String
    let icon: String
    let color: Color
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 24)).foregroundColor(color)
            Text(value).font(.title2.bold())
            Text(title).font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.1), radius: 4, x: 0, y: 2)
    }
}

struct FlowLayout: View {
    let items: [String]
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(items.chunked(into: 2), id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(row, id: \.self) {
                        Text($0).font(.caption).foregroundColor(.white)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(color).clipShape(Capsule())
                    }
                    Spacer()
                }
            }
        }
    }
}

struct SessionCard: View {
    let session: StudySession
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.date.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                Text("\(session.wordCount) words • \(formatDuration(session.duration))").font(.caption).foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
    private func formatDuration(_ d: TimeInterval) -> String {
        let m = Int(d) / 60, s = Int(d) % 60
        return "\(m):\(String(format: "%02d", s))"
    }
}

// MARK: - Accessibility Settings View
struct AccessibilitySettingsView: View {
    @ObservedObject var localizationManager: LocalizationManager
    var body: some View {
        NavigationView {
            ZStack {
                LinearGradient(colors: [Color.darkBlue.opacity(0.3), Color.mediumBlue.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 24) {
                        VStack(spacing: 8) {
                            Image(systemName: "accessibility").font(.system(size: 48)).foregroundColor(.accentBlue)
                            Text("Settings").font(.title.bold())
                            Text("Customize your experience").font(.subheadline).foregroundColor(.secondary)
                        }.padding(.top)
                        
                        // Input language
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Input Language").font(.title2.bold())
                            Text("Select the language you'll speak. Output (notes/MCQs/answers) uses the Translation Language below.")
                                .font(.caption).foregroundColor(.secondary)

                                .font(.caption).foregroundColor(.secondary)
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                                ForEach(AppLanguage.allCases, id: \.self) { lang in
                                    Button {
                                        localizationManager.inputLanguage = lang
                                    } label: {
                                        Text(lang.displayName)
                                            .font(.body)
                                            .foregroundColor(localizationManager.inputLanguage == lang ? .white : .primary)
                                            .frame(maxWidth: .infinity).padding(12)
                                            .background(localizationManager.inputLanguage == lang ? Color.accentBlue : Color.clear)
                                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentBlue, lineWidth: 1))
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                        }
                        // Output language
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Translation Language").font(.title2.bold())
                            Text("Select the language for the Translate feature only")
                                .font(.caption).foregroundColor(.secondary)
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                                ForEach(AppLanguage.allCases, id: \.self) { lang in
                                    Button {
                                        localizationManager.outputLanguage = lang
                                    } label: {
                                        Text(lang.displayName)
                                            .font(.body)
                                            .foregroundColor(localizationManager.outputLanguage == lang ? .white : .primary)
                                            .frame(maxWidth: .infinity).padding(12)
                                            .background(localizationManager.outputLanguage == lang ? Color.accentBlue : Color.clear)
                                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentBlue, lineWidth: 1))
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                        }
                        // Accessibility modes
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Accessibility").font(.title2.bold())
                            VStack(spacing: 12) {
                                AccessibilityOptionCard(title: "Standard Mode", description: "Default interface and text size", icon: "textformat", isSelected: localizationManager.accessibilityMode == .standard) {
                                    localizationManager.accessibilityMode = .standard
                                }
                                AccessibilityOptionCard(title: "Large Text Mode", description: "Increased font size for better readability", icon: "textformat.size", isSelected: localizationManager.accessibilityMode == .largeText) {
                                    localizationManager.accessibilityMode = .largeText
                                }
                                AccessibilityOptionCard(title: "Dyslexia-Friendly Mode", description: "Optimized fonts and spacing", icon: "textformat.alt", isSelected: localizationManager.accessibilityMode == .dyslexiaFriendly) {
                                    localizationManager.accessibilityMode = .dyslexiaFriendly
                                }
                                AccessibilityOptionCard(title: "High Contrast Mode", description: "Enhanced contrast for better visibility", icon: "circle.lefthalf.filled", isSelected: localizationManager.accessibilityMode == .highContrast) {
                                    localizationManager.accessibilityMode = .highContrast
                                }
                            }
                        }
                    }
                    .padding()
                }
            }
            .navigationBarHidden(true)
        }
    }
}

struct AccessibilityOptionCard: View {
    let title: String
    let description: String
    let icon: String
    let isSelected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.title2).foregroundColor(isSelected ? .white : .accentBlue).frame(width: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundColor(isSelected ? .white : .primary)
                    Text(description).font(.caption).foregroundColor(isSelected ? .white.opacity(0.8) : .secondary)
                }
                Spacer()
                if isSelected { Image(systemName: "checkmark.circle.fill").foregroundColor(.white).font(.title2) }
            }
            .padding(16)
            .background(isSelected ? Color.accentBlue : Color.clear)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.accentBlue, lineWidth: isSelected ? 0 : 2))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(PlainButtonStyle())
    }
}

struct MCQQuizView: View {
    let questions: [MCQQuestion]
    @Binding var isGenerating: Bool
    @ObservedObject var analytics: LearningAnalyticsManager
    let difficulty: QuestionDifficulty
    @Binding var error: String?
    @Environment(\.dismiss) private var dismiss

    
    @State private var userAnswers: [Int?] = []
    @State private var showResults = false
    @State private var quizResult: QuizResult?
    @State private var startTime = Date()
    
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.darkBlue.opacity(0.3), Color.mediumBlue.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            NavigationView {
                VStack(spacing: 20) {
                    if isGenerating {
                        VStack(spacing: 16) {
                            Image(systemName: "gearshape.2.fill").font(.system(size: 64)).foregroundColor(.accentBlue)
                            Text("Generating MCQ Questions").font(.title.bold()).padding(.top)
                            ProgressView().scaleEffect(1.2).padding()
                            Text("Creating personalized questions...").font(.subheadline).foregroundColor(.secondary)
                            Spacer()
                        }.padding(.top, 40)
                    } else if let error {
                        VStack(spacing: 16) {
                            Image(systemName: "exclamationmark.triangle").font(.system(size: 64)).foregroundColor(.warningOrange)
                            Text("Generation Failed").font(.title.bold())
                            Text(error).foregroundColor(.secondary).multilineTextAlignment(.center).padding()
                            Spacer()
                        }
                    } else if questions.isEmpty {
                        VStack(spacing: 16) {
                            Image(systemName: "questionmark.circle").font(.system(size: 64)).foregroundColor(.secondary)
                            Text("No questions yet").font(.title3.weight(.semibold))
                            Text("Generate an MCQ quiz from your transcript to get started.").font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                            Spacer()
                        }
                    } else if showResults, let result = quizResult {
                        QuizResultsView(result: result, questions: questions)
                    } else {
                        QuizQuestionsView(questions: questions, userAnswers: $userAnswers, difficulty: difficulty) { answers in
                            calculateResults(answers: answers)
                        }
                    }
                }
                .padding()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        if showResults {
                            Button("Retake") { resetQuiz() }.foregroundColor(.accentBlue)
                        }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { dismiss() }.foregroundColor(.accentBlue)
                    }
                }
            }
        }
        .onAppear {
            initializeAnswers()
            startTime = Date()
        }
    }
    
    private func initializeAnswers() { userAnswers = Array(repeating: nil, count: questions.count) }
    private func calculateResults(answers: [Int?]) {
        let timeSpent = Date().timeIntervalSince(startTime)
        let correct = zip(answers, questions).reduce(0) { $0 + (($1.0 == $1.1.correctAnswer) ? 1 : 0) }
        let score = questions.isEmpty ? 0 : Double(correct) / Double(questions.count) * 100
        let result = QuizResult(totalQuestions: questions.count, correctAnswers: correct, score: score, answers: answers, timeSpent: timeSpent, difficulty: difficulty)
        quizResult = result
        analytics.recordQuizResult(result, questions: questions)
        showResults = true
    }
    private func resetQuiz() {
        userAnswers = Array(repeating: nil, count: questions.count)
        showResults = false
        quizResult = nil
        startTime = Date()
    }
}

struct QuizQuestionsView: View {
    let questions: [MCQQuestion]
    @Binding var userAnswers: [Int?]
    let difficulty: QuestionDifficulty
    let onComplete: ([Int?]) -> Void
    
    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Text("MCQ Quiz").font(.title.bold())
                Spacer()
                DifficultyBadge(difficulty: difficulty)
            }.padding(.top)
            HStack {
                Text("\(questions.count) Questions").font(.subheadline).foregroundColor(.secondary)
                Spacer()
                Text("Progress: \(answeredCount)/\(questions.count)").font(.caption).foregroundColor(.secondary)
            }
            ProgressView(value: Double(answeredCount), total: Double(questions.count))
                .progressViewStyle(LinearProgressViewStyle(tint: .accentBlue)).scaleEffect(x: 1, y: 2, anchor: .center)
            ScrollView {
                LazyVStack(spacing: 24) {
                    ForEach(Array(questions.enumerated()), id: \.element.id) { index, q in
                        QuestionCardView(question: q, questionNumber: index + 1, selectedAnswer: index < userAnswers.count ? userAnswers[index] : nil) { answer in
                            while userAnswers.count <= index { userAnswers.append(nil) }
                            userAnswers[index] = answer
                        }
                    }
                }.padding()
            }
            Button("Submit Quiz") { onComplete(userAnswers) }
                .buttonStyle(ModernButtonStyle(color: allQuestionsAnswered ? .accentBlue : .gray, isDisabled: !allQuestionsAnswered))
                .disabled(!allQuestionsAnswered)
        }
    }
    private var allQuestionsAnswered: Bool { userAnswers.count == questions.count && userAnswers.allSatisfy { $0 != nil } }
    private var answeredCount: Int { userAnswers.compactMap { $0 }.count }
}

struct DifficultyBadge: View {
    let difficulty: QuestionDifficulty
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: difficultyIcon).font(.caption)
            Text(difficulty.rawValue).font(.caption.weight(.medium))
        }
        .foregroundColor(.white)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(difficultyColor)
        .clipShape(Capsule())
    }
    private var difficultyIcon: String {
        switch difficulty { case .easy: return "1.circle.fill"; case .medium: return "2.circle.fill"; case .hard: return "3.circle.fill" }
    }
    private var difficultyColor: Color {
        switch difficulty { case .easy: return .accessibleGreen; case .medium: return .warningOrange; case .hard: return .red }
    }
}

struct QuestionCardView: View {
    let question: MCQQuestion
    let questionNumber: Int
    let selectedAnswer: Int?
    let onAnswerSelected: (Int) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Question \(questionNumber)").font(.caption.weight(.medium)).foregroundColor(.secondary)
                Spacer()
                if !question.topic.isEmpty {
                    Text(question.topic).font(.caption).foregroundColor(.white)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Color.accentBlue.opacity(0.8)).clipShape(Capsule())
                }
            }
            Text(question.question).font(.headline).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 12) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { idx, option in
                    OptionButton(text: option, isSelected: selectedAnswer == idx, optionLetter: String(Character(UnicodeScalar(65 + idx)!))) {
                        onAnswerSelected(idx)
                    }
                }
            }
        }
        .padding(20)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.1), radius: 8, x: 0, y: 4)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(selectedAnswer != nil ? Color.accentBlue : Color.clear, lineWidth: 2))
    }
}

struct OptionButton: View {
    let text: String
    let isSelected: Bool
    let optionLetter: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text("\(optionLetter).").font(.headline.weight(.semibold)).foregroundColor(isSelected ? .white : .primary).frame(width: 24)
                Text(text).foregroundColor(isSelected ? .white : .primary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if isSelected { Image(systemName: "checkmark.circle.fill").foregroundColor(.white).font(.title3) }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12).fill(isSelected ? Color.accentBlue : Color.white.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(isSelected ? Color.clear : Color.accentBlue.opacity(0.3), lineWidth: 1))
        }.buttonStyle(PlainButtonStyle())
    }
}

// MARK: - Quiz Results View
struct QuizResultsView: View {
    let result: QuizResult
    let questions: [MCQQuestion]
    var body: some View {
        VStack(spacing: 24) {
            Text("Quiz Results").font(.title.bold()).padding(.top)
            VStack(spacing: 16) {
                Text("\(Int(result.score))%").font(.system(size: 64, weight: .bold)).foregroundColor(scoreColor)
                HStack(spacing: 16) {
                    VStack { Text("\(result.correctAnswers)").font(.title2.bold()).foregroundColor(.accessibleGreen); Text("Correct").font(.caption).foregroundColor(.secondary) }
                    VStack { Text("\(result.totalQuestions - result.correctAnswers)").font(.title2.bold()).foregroundColor(.red); Text("Incorrect").font(.caption).foregroundColor(.secondary) }
                    VStack { Text(formatTime(result.timeSpent)).font(.title2.bold()).foregroundColor(.accentBlue); Text("Time").font(.caption).foregroundColor(.secondary) }
                }
                HStack { DifficultyBadge(difficulty: result.difficulty); Text(scoreMessage).font(.subheadline).foregroundColor(scoreColor) }
            }
            .padding(24)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(Array(questions.enumerated()), id: \.element.id) { index, question in
                        ResultCardView(question: question, questionNumber: index + 1, userAnswer: index < result.answers.count ? result.answers[index] : nil, isCorrect: (index < result.answers.count ? result.answers[index] : nil) == question.correctAnswer)
                    }
                }.padding()
            }
        }
    }
    private var scoreColor: Color { result.score >= 80 ? .accessibleGreen : (result.score >= 60 ? .warningOrange : .red) }
    private var scoreMessage: String {
        switch result.score {
        case 90...: return "Excellent! 🎉"
        case 80..<90: return "Great job! 👏"
        case 70..<80: return "Good! 👍"
        case 60..<70: return "Keep practicing! 📚"
        default: return "Review and try again! 💪"
        }
    }
    private func formatTime(_ t: TimeInterval) -> String {
        let m = Int(t) / 60, s = Int(t) % 60
        return "\(m):\(String(format: "%02d", s))"
    }
}

struct ResultCardView: View {
    let question: MCQQuestion
    let questionNumber: Int
    let userAnswer: Int?
    let isCorrect: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Question \(questionNumber)").font(.caption.weight(.medium)).foregroundColor(.secondary)
                Spacer()
                HStack(spacing: 8) {
                    if !question.topic.isEmpty {
                        Text(question.topic).font(.caption).foregroundColor(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.accentBlue.opacity(0.8)).clipShape(Capsule())
                    }
                    Image(systemName: isCorrect ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundColor(isCorrect ? .accessibleGreen : .red).font(.title3)
                }
            }
            Text(question.question).font(.headline).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { idx, option in
                    HStack(spacing: 12) {
                        Text("\(String(Character(UnicodeScalar(65 + idx)!))).").font(.headline.weight(.semibold)).frame(width: 24)
                        Text(option).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if idx == question.correctAnswer {
                            Image(systemName: "checkmark.circle.fill").foregroundColor(.accessibleGreen)
                        } else if idx == userAnswer && !isCorrect {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.red)
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(optionBackgroundColor(for: idx)))
                }
            }
            if !question.explanation.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Explanation:").font(.subheadline.weight(.semibold))
                    Text(question.explanation).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .background(.thinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(20)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.1), radius: 8, x: 0, y: 4)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(isCorrect ? Color.accessibleGreen : Color.red, lineWidth: 1))
    }
    private func optionBackgroundColor(for index: Int) -> Color {
        if index == question.correctAnswer { return .accessibleGreen.opacity(0.2) }
        if index == userAnswer && !isCorrect { return .red.opacity(0.2) }
        return .clear
    }
}

// MARK: - Notes View (uses explicit error)
struct NotesView: View {
    @Binding var notes: String
    @Binding var isGenerating: Bool
    @Binding var error: String?
    @Environment(\.dismiss) private var dismiss

    
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.darkBlue.opacity(0.3), Color.mediumBlue.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            NavigationView {
                VStack(spacing: 20) {
                    if isGenerating {
                        VStack(spacing: 16) {
                            Image(systemName: "gearshape.2.fill").font(.system(size: 64)).foregroundColor(.accentBlue)
                            Text("Generating Study Notes").font(.title.bold()).padding(.top)
                            ProgressView().scaleEffect(1.2).padding()
                            Text("Creating structured notes...").font(.subheadline).foregroundColor(.secondary)
                            Spacer()
                        }.padding(.top, 40)
                    } else if let error {
                        VStack(spacing: 16) {
                            Image(systemName: "exclamationmark.triangle").font(.system(size: 64)).foregroundColor(.warningOrange)
                            Text("Notes Generation Failed").font(.title.bold()).padding(.top)
                            Text(error).foregroundColor(.secondary).multilineTextAlignment(.center).padding()
                            Spacer()
                        }
                    } else if notes.isEmpty {
                        VStack(spacing: 16) {
                            Image(systemName: "doc.text.magnifyingglass").font(.system(size: 64)).foregroundColor(.secondary)
                            Text("No notes yet").font(.title3.weight(.semibold))
                            Text("Generate notes from a transcript to see them here.").font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                            Spacer()
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 20) {
                            HStack {
                                Text("Study Notes").font(.title.bold())
                                Spacer()
                                Button(action: copyNotesToClipboard) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "doc.on.doc").font(.system(size: 14, weight: .medium))
                                        Text("Copy").font(.system(size: 14, weight: .medium))
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 16).padding(.vertical, 8)
                                    .background(Color.accentBlue).clipShape(Capsule())
                                }
                            }
                            .padding(.horizontal)
                            ScrollView {
                                Text(notes)
                                    .font(.body)
                                    .padding(20)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.ultraThinMaterial)
                                    .clipShape(RoundedRectangle(cornerRadius: 16))
                                    .shadow(color: .black.opacity(0.1), radius: 8, x: 0, y: 4)
                            }
                            .padding(.horizontal)
                        }
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { dismiss() }.foregroundColor(.accentBlue)
                    }
                }
            }
        }
    }
    private func copyNotesToClipboard() { UIPasteboard.general.string = notes }
}

