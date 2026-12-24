import AppKit
import Builder
import Interview
import SnazzyCore
import SwiftUI

/// Entry point. `--self-test` runs headless checks (Keychain, providers)
/// inside the sandboxed app and exits; otherwise the normal UI starts.
@main
enum Main {
    static func main() {
        #if DEBUG
        if CommandLine.arguments.contains("--self-test") {
            setvbuf(stdout, nil, _IONBF, 0)
            print("Snazzy Pro self-test (\(Bundle.main.bundleIdentifier ?? "?"))")
            // Same AppKit main run loop as the real app (dispatchMain() leaves
            // main-actor work running off the main thread, which breaks AppKit).
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            Task { @MainActor in
                let ok = await SelfTest.run(arguments: CommandLine.arguments)
                exit(ok ? 0 : 1)
            }
            app.run()
            return
        }
        #endif
        SnazzyProApp.main()
    }
}

/// Receives .snazzy files opened from Finder, AirDrop or Mail, and finishes a
/// recording before the app quits.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var openHandler: (([URL]) -> Void)? {
        didSet { if let openHandler, !pending.isEmpty { openHandler(pending); pending = [] } }
    }
    @MainActor private static var pending: [URL] = []
    @MainActor static var capture: CaptureController?

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            if let handler = Self.openHandler { handler(urls) } else { Self.pending += urls }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let capture = Self.capture, capture.recorder.isActive else { return .terminateNow }
            Task { @MainActor in
                await capture.stopRecording()
                // A stop already in progress: wait for the movie to be saved.
                // (at most 10 s, so quitting can't hang on a recording that won't finish)
                for _ in 0..<100 where capture.recorder.isActive { try? await Task.sleep(for: .milliseconds(100)) }
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }
}

struct SnazzyProApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Snazzy Pro", id: "main") {
            MainView()
                .environment(model)
                .environment(model.capture)
                .frame(minWidth: 900, minHeight: 560)
                .onAppear {
                    let sharing = model.sharing!
                    AppDelegate.capture = model.capture
                    AppDelegate.openHandler = { urls in
                        for url in urls where url.pathExtension.lowercased() == SnazzyShare.fileExtension { sharing.open(url) }
                        for url in urls where url.pathExtension.lowercased() == InterviewFile.fileExtension {
                            do {
                                try model.interviews.importFile(url)
                            } catch {
                                model.interviews.message = error.localizedDescription
                            }
                            model.interviews.windowRequest += 1
                        }
                        for url in urls where url.scheme?.lowercased() == "snazzypro" {
                            if url.host() == "interview" {
                                model.interviews.join.windowRequest += 1
                                Task { await model.interviews.join.join(url.absoluteString) }
                            } else if url.host() == "connect" {
                                // WSL CRM: shown in Settings › WSL CRM to confirm, never connected by itself.
                                model.crm.open(url)
                            } else if url.host() == "prep", let link = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                                .queryItems?.first(where: { $0.name == "url" })?.value.flatMap(URL.init(string:)) {
                                Task {
                                    do { try await model.interviews.addPrepPack(from: link) } catch { model.interviews.message = error.localizedDescription }
                                    model.interviews.prepWindowRequest += 1
                                }
                            }
                        }
                        for url in urls where url.isFileURL && ["snazzyprep", "zip"].contains(url.pathExtension.lowercased()) {
                            do {
                                try model.interviews.addPrepPack(url)
                            } catch {
                                model.interviews.message = error.localizedDescription
                            }
                            model.interviews.prepWindowRequest += 1
                        }
                    }
                    #if DEBUG
                    if UserDefaults.standard.bool(forKey: "SnazzyPro.debugShareSheet") { sharing.beginExport() }
                    if UserDefaults.standard.bool(forKey: "SnazzyPro.screenshots") {
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(2))
                            await Screenshots.run(app: model)
                        }
                    }
                    if UserDefaults.standard.bool(forKey: "SnazzyPro.openVoiceNotes") {
                        model.voiceNotes.selection = model.voiceNotes.notes.first?.id
                        model.voiceNotes.windowRequest += 1
                    }
                    if let tour = UserDefaults.standard.string(forKey: "SnazzyPro.tour") {
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(2))
                            await Tours.run(tour, app: model)
                        }
                    }
                    if let topic = UserDefaults.standard.string(forKey: "SnazzyPro.debugStartLive") {
                        model.live.pendingTopic = topic
                        Task { await model.live.start() }
                    }
                    #endif
                }
        }
        .defaultSize(width: 1280, height: 800)
        .commands { AppCommands(model: model) }

        Window("For Developers", id: "developer-help") {
            DeveloperHelpView()
                .environment(model)
        }
        .defaultSize(width: 600, height: 640)

        Window("iPhone & iPad Remote", id: "remote") {
            RemoteWindow()
                .environment(model)
        }
        .defaultSize(width: 620, height: 560)

        Window("Interviews", id: "interviews") {
            InterviewsView()
                .environment(model)
        }
        .defaultSize(width: 1180, height: 780)

        Window("Interview Prep", id: "interview-prep") {
            PrepView()
                .environment(model)
        }
        .defaultSize(width: 1000, height: 720)

        Window("Join an Interview", id: "join-interview") {
            JoinInterviewView()
                .environment(model)
        }
        .defaultSize(width: 820, height: 680)

        Window("Interview", id: "candidate-interview") {
            CandidateInterviewView()
                .environment(model)
        }
        .defaultSize(width: 820, height: 680)

        Window("Voice Notes", id: "voice-notes") {
            VoiceNotesView()
                .environment(model)
        }
        .defaultSize(width: 980, height: 680)

        Window("Diagnostics", id: "diagnostics") {
            DiagnosticsView()
                .environment(model.capture)
        }
        .defaultSize(width: 760, height: 420)
        .keyboardShortcut("d", modifiers: [.command, .option])

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

struct AppCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Conversation") { model.chat.clear() }
                .keyboardShortcut("n")
                .disabled(model.chat.isRunning)
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Share…") { model.sharing.beginExport() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            Button("Import Shared File…") { model.sharing.chooseFileToImport() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button("Find in Slides…") { model.findInSlides() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Get Decks from GitHub…") {
                model.sidePanelTab = .slides
                model.slidesMode = .github
            }
        }
        CommandMenu("Tools") {
            Button("Voice Notes…") { openWindow(id: "voice-notes") }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Button(model.voiceNotes.isRecording ? "Stop Voice Note" : "Record Voice Note") {
                openWindow(id: "voice-notes")
                Task { await model.voiceNotes.toggle() }
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(model.voiceNotes.phase == .saving || model.interviews.interviewMode)
            Button("Mark an Idea") { model.voiceNotes.mark() }
                .keyboardShortcut("m", modifiers: [.command, .option])
                .disabled(!model.voiceNotes.isRecording)
            Divider()
            Button("Transcribe Audio…") { model.developer.chooseAudioToTranscribe() }
                .disabled(!model.developer.settings.captionsEnabled || model.developer.busy != nil)
        }
        CommandMenu("Devices") {
            Button("Open Inset Preview") { try? model.capture.openPreview() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(model.capture.setup.insetDevice == nil)
            Button("Open Recording Preview") { model.capture.openCompositePreview() }
                .keyboardShortcut("p", modifiers: [.command, .option])
            Button("Close Previews") {
                model.capture.closePreview()
                model.capture.closeCompositePreview()
            }
                .disabled(model.capture.openPreviewIDs.isEmpty && !model.capture.compositePreviewOpen)
            Divider()
            Button("Refresh Devices") { Task { await model.capture.catalog.refresh() } }
            Divider()
            Button("iPhone & iPad Remote…") { openWindow(id: "remote") }
        }
        CommandGroup(after: .help) {
            Button("Snazzy Pro for Developers") { openWindow(id: "developer-help") }
            Button("Terms of Use") { NSWorkspace.shared.open(Legal.termsURL) }
            Button("Privacy Policy") { NSWorkspace.shared.open(Legal.privacyURL) }
            Button("Acknowledgements") {
                if let url = Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt") { NSWorkspace.shared.open(url) }
            }
        }
        CommandMenu("Presets") {
            Button("Save Current Settings…") { model.presets.promptAndSave() }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Divider()
            if model.presets.presets.isEmpty {
                Text("No presets yet")
            }
            ForEach(model.presets.presets) { preset in
                Button((preset.name == model.presets.activeName ? "✓ " : "") + preset.name) {
                    _ = try? model.presets.load(preset.name)
                }
            }
            Divider()
            Menu("Delete Preset") {
                ForEach(model.presets.presets) { preset in
                    Button(preset.name) {
                        let alert = NSAlert()
                        alert.messageText = "Delete preset “\(preset.name)”?"
                        alert.addButton(withTitle: "Delete")
                        alert.addButton(withTitle: "Cancel")
                        if alert.runModal() == .alertFirstButtonReturn { try? model.presets.delete(preset.name) }
                    }
                }
            }
            .disabled(model.presets.presets.isEmpty)
            Button("Show Presets Folder") { model.presets.revealFolder() }
        }
        CommandMenu("Record") {
            let recorder = model.capture.recorder
            if recorder.isActive {
                Button("Stop Recording") { Task { await model.capture.stopRecording() } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            } else {
                Button("Start Recording") { Task { try? await model.capture.startRecording() } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
            Button(recorder.state == .paused ? "Resume Recording" : "Pause Recording") {
                if recorder.state == .paused { model.capture.resumeRecording() } else { model.capture.pauseRecording() }
            }
            .keyboardShortcut("p", modifiers: [.command, .control])
            .disabled(recorder.state != .recording && recorder.state != .paused)
            Divider()
            Button("Next Slide") { model.builder.nextSlide() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!model.builder.isDeckOpen)
            Button("Previous Slide") { model.builder.previousSlide() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!model.builder.isDeckOpen)
            Button("Open Present Window") { model.builder.openPopOut() }
                .disabled(!model.builder.isDeckOpen)
            Divider()
            Button(model.prompter.isShown ? "Hide Camera Prompter" : "Show Camera Prompter") { model.prompter.toggle() }
                .keyboardShortcut("t", modifiers: [.command, .option])
            Button(model.prompter.isScrolling ? "Pause Prompter" : "Start Prompter") { model.prompter.toggleScrolling() }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(!model.prompter.isShown)
            Divider()
            Button("Reset Zoom") { model.capture.animateZoom(to: nil) }
                .keyboardShortcut("0", modifiers: [.command, .option])
                .disabled(model.capture.screenZoom == nil)
        }
        CommandMenu("Interviews") {
            Button("Interviews…") { openWindow(id: "interviews") }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Button("Interview Prep (Free)…") { openWindow(id: "interview-prep") }
            Button("Join an Interview with a Link…") { openWindow(id: "join-interview") }
            Button("Candidate Window") { openWindow(id: "candidate-interview") }
                .disabled(model.interviews.auto.sessionID == nil)
        }
        CommandMenu("Assistant") {
            Button("Explain Front Window") { model.chat.send("Explain what's in my front window.") }
                .keyboardShortcut("e", modifiers: [.command, .option])
                .disabled(!model.developer.settings.screenReadingEnabled || model.chat.isRunning)
            Divider()
            Button("Stop Generating") { model.chat.stop() }
                .keyboardShortcut(".")
                .disabled(!model.chat.isRunning)
            Divider()
            Button(model.voice.isOn ? "Turn Off Voice Mode" : "Voice Mode") { model.voice.toggle() }
                .keyboardShortcut("v", modifiers: [.command, .option])
            Button("Stop Talking") { model.voice.stopTalking() }
                .disabled(model.voice.state != .speaking)
            Divider()
            Button("Larger Chat Text") { model.settings.chatTextSize = min(AppSettings.chatTextSizes.upperBound, model.settings.chatTextSize + 1) }
                .keyboardShortcut("+", modifiers: .command)
            Button("Smaller Chat Text") { model.settings.chatTextSize = max(AppSettings.chatTextSizes.lowerBound, model.settings.chatTextSize - 1) }
                .keyboardShortcut("-", modifiers: .command)
            Button("Actual Size Chat Text") { model.settings.chatTextSize = AppSettings.default.chatTextSize }
                .keyboardShortcut("0", modifiers: .command)
            Divider()
            ForEach(Array(AssistantTask.allCases.enumerated()), id: \.element) { index, task in
                Button("Use \(task.displayName) Model") { model.settings.activeTask = task }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
            }
        }
    }
}
