# CLAUDE.md

Snazzy Pro: a macOS 15+ presentation studio driven by an AI chat assistant
(Swift 6, SwiftUI). It plans a talk, builds HTML slides or prototypes, frames the
camera, records screen + camera inset + mic, and goes live: a room on the local
Wi-Fi or RTMP(S) to YouTube, Twitch and others. There are iPhone/iPad and Apple
Watch remotes. Models can be local (Ollama, Apple on-device FoundationModels) or
cloud (Anthropic).

The repo is open core (Apache-2.0) and **public on GitHub**. Pro features are
planned for a separate private package and don't exist yet (`docs/business/PRO.md`).

User-facing docs: `README.md`. Phase plan and what's done: `ROADMAP.md`. Known
gaps and bugs per feature: `docs/ANALYSIS.md` (local file, may be absent).

## Commands

```sh
xcodegen                                   # regenerate SnazzyPro.xcodeproj; run after editing project.yml or adding/removing files
xcodebuild -scheme SnazzyPro -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/SnazzyPro.app

swift test --package-path Packages/SnazzyKit                      # all package tests (~175, a few seconds)
swift test --package-path Packages/SnazzyKit --filter RemoteTests  # one suite

# Opt-in tests that touch real resources
SNAZZY_KEYCHAIN_TESTS=1 swift test --package-path Packages/SnazzyKit
SNAZZY_MCP_LIVE=1 swift test --package-path Packages/SnazzyKit --filter MCPLiveTests
SNAZZY_RTMP_TEST=... swift test --package-path Packages/SnazzyKit --filter BroadcastTests

# Headless self-tests (DEBUG builds only, App/Sources/SelfTest.swift)
APP=build/DerivedData/Build/Products/Debug/SnazzyPro.app/Contents/MacOS/SnazzyPro
$APP --self-test                                   # Keychain + Ollama + Anthropic
$APP --self-test --chat "…" [--provider anthropic --model claude-opus-5-5] [--dev-all]
$APP --self-test --devices | --record 6 | --composite | --builder-snapshot <proj> | --mcp-server
# more: --slides-record --broadcast-test --remote-pair --live-room --live-deck
#       --share-roundtrip --s3-test --zoom-test --preset-roundtrip --builder-errors
#       --relayout-test [--show-sheet]   (New Layout through the app on a made-up recording)
#       --store-test   (Pro purchases against a local App Store: StoreKitTest + App/Resources/SnazzyPro.storekit)
#       --title-slide-test               (bigger camera on title slides, live, with a sample deck)
#       --voice-test (Voice Mode: commands, wake word, mic muted while speaking) | --prompter-test
#       --decks-test [--deck-repo owner/repo/tree/branch/decks]   (search, categories/tags, open at a slide, add from GitHub)
#       --interview-test [--provider anthropic --model …] [--all-personas] [--print]   (Snazzy Interview with real models and simulated candidates; Ollama by default)
#       --interview-camera-test   (the candidate's camera: recorded only with consent, deleted when turned off or with the interview)
#       --manager-review-test [--print]   (hiring manager: level changes in the audit, decision, compare candidates per role, next-round brief)
#       --voice-notes-test --audio <speech.m4a> [--live]   (voice notes: audio → timed text on this Mac, search, edit, tools, delete; --live records the mic)
#       --prep-pack-test   (prep packs: .snazzyprep plain zips, shared, opened, removed; site packs: python3 Scripts/prep-packs.py)
#       --join-interview-test --opsapi <url> --token snz_…   (interviews by invite link, end to end against an OpsAPI, e.g. local Docker:
#                          encrypted pack uploaded to S3, bulk invites, candidate opens the snazzypro:// link and takes the interview)
#       --offline-interview-test --opsapi <url> [--token snz_…] [--memory-secrets]   (recruiter registers and signs in, invites offline; the candidate's
#                          app redeems the link once, runs the interview here, sends the results when back online; recruiter fetches them)
# Interview tours: -SnazzyPro.tour interview-recruiter | auto-interview
#   | interview-online -SnazzyPro.tourOpsAPI <url> (token in SNAZZY_TOUR_OPSAPI_TOKEN; bulk invite, then a candidate joins by link)
# Tours (films the app window): -SnazzyPro.tour <name>, e.g. voice-presenter, agent-classroom (Tours.all)
# App Store screenshots: -SnazzyPro.screenshots YES, then swift Scripts/frame-screenshots.swift (docs/launch/APP_STORE.md §5)
#   (only the deck library: add -SnazzyPro.screenshotScenes decks [-SnazzyPro.screenshotDeckRepo <repo link>])

Scripts/archive-appstore.sh [--upload]             # runs the tests, then archives a Release build for the Mac App Store
```

The other schemes are `SnazzyProiOS` and `SnazzyProWatch`. iOS signing needs
`DEVELOPMENT_TEAM` in `Config/Local.xcconfig`.

## Build gotchas

- **Never edit `SnazzyPro.xcodeproj`, `App/Info.plist`, `App/SnazzyPro.entitlements`, `iOS/Info.plist`
  or `watchOS/Info.plist` by hand.** They are generated from `project.yml`. The project is
  git-ignored; the Info.plists and entitlements are committed, so run `xcodegen` and commit
  them with every `project.yml` change.
- **Warnings are errors** (`SWIFT_TREAT_WARNINGS_AS_ERRORS`). Swift 6 language mode,
  strict concurrency.
- **Signing:** `Config/Local.xcconfig` (git-ignored) holds the signing identity and team.
  The default is ad-hoc signing, so macOS re-asks for camera, mic, screen-recording and
  Keychain access after each rebuild.
- **The Xcode scheme only runs SnazzyCoreTests and AssistantTests.** Use `swift test` to
  run everything.
- **There is no app-target test target.** Code in `App/`, `iOS/` and `watchOS/` is covered
  only by the self-tests.
- **CI** (`.github/workflows/ci.yml`, `macos-26`, Xcode 26.5) runs on every PR and push to
  main:
  - the package tests and the Mac app build;
  - an unsigned build of the iPhone app with the Watch app inside.

  The other workflows handle auto-tagging on main, GitHub Pages for `site/`, and
  Cloudflare DNS plus WSL Proxy for snazzy.pro.
- **The self-tests use the real user's UserDefaults and Keychain**, and some change settings.
- **The app is sandboxed.** It can't run `git` or other subprocesses. PR demos go through
  the GitHub API instead.
- **The only third-party dependency is HaishinKit, pinned to exactly 2.2.5** (RTMP, BSD-3).
  New dependencies need approval; record them in `THIRD_PARTY_NOTICES.md`.

## Layout

| Path | What |
|---|---|
| `project.yml` | XcodeGen spec: 3 targets (`SnazzyPro` macOS, `SnazzyProiOS`, `SnazzyProWatch` embedded in iOS), Info.plist keys, entitlements |
| `App/Sources` | Mac app. `@MainActor @Observable` controllers plus SwiftUI `Views/` |
| `iOS/Sources` | iPhone/iPad remote: pairing, controls, teleprompter, chat. `WatchRelay` relays watch commands to the Mac |
| `watchOS/Sources` | Watch remote (WatchConnectivity to the iPhone only) |
| `Packages/SnazzyKit` | Local SwiftPM package, one module per area (see below). UI-free and unit-tested |
| `integrations/claude-code/snazzy-pro` | Claude Code plugin (MCP config + skill). Marketplace file: `.claude-plugin/marketplace.json` |
| `site/` | Landing page, blog, privacy and support pages (static HTML, deployed to GitHub Pages) |
| `decks/` | Snazzy Pro's deck repo, listed in the app's Get Decks: one folder per deck plus `snazzy-decks.json` (titles, categories, tags). Format in `decks/README.md` |
| `docs/` | `brand/`, `launch/` (App Store), `business/PRO.md` (open-core plan) |

### SnazzyKit modules

| Module | Contents |
|---|---|
| `SnazzyCore` | `AppSettings`, `KeychainStore`/`SecretStore`, `JSONValue`, `Log`, `CaptureSetup`/`InsetGeometry`/`DeviceProfile`, `PresetStore`, `HTTPMessage` (hand-rolled HTTP/1.1 parser shared by the Live and MCP servers), `SigV4`, `SecretRedactor`, `Zip` (small zip reader/writer; the sandbox can't run `zip`), `VoiceNote`/`VoiceNoteStore` (voice notes, shared with iOS and Windows/Linux: `docs/specs/voice-notes.md`; Mac side `VoiceNotesController` + `Views/VoiceNotesView.swift`, Tools › Voice Notes ⌥⌘N, record ⌥⌘R, mark an idea ⌥⌘M; live words from `SpeechInput`, then the saved audio is transcribed again with `RecordingTranscriber` for timed text) |
| `Assistant` | `ModelProvider` protocol with `AnthropicProvider` (SSE), `OllamaProvider` (NDJSON), `AppleOnDeviceProvider` (FoundationModels). Also `ConversationRunner` (agent loop), `ToolRegistry`, `SchemaValidator`, `ConversationStore` |
| `CaptureEngine` | `DeviceCatalog`, `CameraFeed`/`FeedManager`/`FrameReceiver`, `ScreenFeed` (ScreenCaptureKit), `FrameTransform`, `Compositor`, `Recorder`, `BackgroundEffect` (Vision segmentation), `LiveEncoder` (fMP4/HLS), `RecordingEditor` (trim), `Transcription`/`Captions`/`Chapters`, `ScreenReader` (OCR) |
| `Builder` | `Workspace` (project folders with path confinement; `BuilderProject` has optional `category`, `tags`, `origin`), `Templates` (starter `deck.js`), `PartialJSON`, `SampleDecks` (12 sectors), `SnazzyShare` (`.snazzy` file format), `DeckSearch` (slides from deck.json or index.html, search over titles/text/notes/tags), `DeckRepo`/`DeckRepoCatalogue` (GitHub deck repos: parse what people paste, find deck folders in a tree listing, file limits) |
| `Slides` | **Empty placeholder.** Slide logic lives in `App/Sources/BuilderController.swift` and `Views/PresentView.swift` |
| `MCP` | `MCPClient`, `MCPProtocol`, `MCPServerCore`, `MCPHTTPServer` (dual-era: modern stateless 2026-07-28 and legacy `initialize`/session) |
| `Live` | `LiveServer` (NWListener HTTP: viewer page, fMP4 segments, SSE), `LiveSegments`, `LiveViewerPage` (inline HTML/JS), `BrainstormBoard` |
| `Broadcast` | `Broadcaster`: one HaishinKit RTMP pipeline per destination |
| `Remote` | `RemoteHost`/`RemoteClient`/`RemoteLink`, `RemoteProtocol` (length-prefixed JSON), `RemoteSecurity` (TLS 1.2 PSK), `WatchLink`. No SnazzyCore dependency; it builds for iOS and watchOS |
| `Interview` | Snazzy Interview (paid module, `docs/plans/PROMPT_INTERVIEW.md`): `RoleKit` (format shared with OpsAPI, fixture `docs/specs/fixtures/interview-kit.json`), `KitValidator`/`BannedTopics`, `InterviewEngine` (fixed question order; the model only words follow-ups, as JSON; `Guard` checks its words and that answers to candidates come from the company facts), `Evaluator` (redaction, two runs, `QuoteCheck`), `InterviewPrompts` (prompt files in `Resources/prompts`, also copied by OpsAPI), `Fairness`, `InterviewStore`, `InterviewLinkServer` + `CandidatePage`, `InterviewFile` (`.snazzy_interview`), `OpsAPILink`, `PrepKit`/`PrepPack` (free prep packs: `.snazzyprep`, a plain zip with no passcode, made with `SnazzyCore.Zip`), and interviews by invite link: `InterviewPack`/`PackCrypto` (the kit plus an optional intro deck, zipped and encrypted on the recruiter's Mac with chunked AES-256-GCM, uploaded once to S3 through OpsAPI's signed link; OpsAPI gives the key only to a valid invite, and the first device keeps it) and `InviteClient`/`InviteLink`/`CandidateView` (the candidate's side: OpsAPI runs the interview, the app shows the deck and speaks/listens; app side `JoinInterview` + `JoinInterviewView`, recruiter side `InterviewController.inviteInBulk` + `BulkInviteSheet`; links `snazzypro://interview?link=…`). **Offline interviews** (`OfflineInvite`, `OfflineStart`): an invite with `delivery: offline` is redeemed once (`InviteClient.offline`, first device keeps it) for the kit without rating anchors (`RoleKit.forCandidate`; packs carry the same) and OpsAPI's notice; this Mac runs it with `InterviewController`/`AutoInterview` and a model that runs here or none (`offlineInterviewer`), never evaluates it, and sends the transcript once (`InviteClient.submit`, retried until `upload_by`; the invite token is in the Keychain, `OfflineInvite.keychainAccount`); sent ones are removed at launch. Recruiters: `RecruiterAccount.register`/`signIn` (a Hiring workspace and a `snz_` token, password never kept) and `OpsAPILink.interviews`/`interview(_:)` (`InterviewController.fetchResultsFromOpsAPI`). The app side is `InterviewController`, `AutoInterview` and the Interviews window. **A person makes every decision: never add a path that declines a candidate automatically, and never analyse faces, voices or emotions.** |
| `CRMLink` | WSL CRM (an OpsAPI workspace): `CRMConnectLink` (`snazzypro://connect?server=…&code=K7QM-4XPA` or a typed code + server; https except localhost), `CRMClient` (redeem the one-time code for an `opsk_` app key, then only its own requests with `X-Namespace-Id`: the person's meetings, `PUT …/notes` as source `snazzy`, read a note, and `DELETE /api/v2/me/app-link` to disconnect itself; errors in plain words, never a status code), `CRMConnectionStore` (one Keychain item via `SecretStore`; `disconnect` stops the key in WSL CRM, then forgets it here even if WSL CRM can't be reached), `MeetingNotes` (prompt, reading the model's reply, caps in characters as the server counts them, Unicode scalars: summary 4,000, next step 500, transcript 200,000). App side: `CRMController`, `Views/WSLCRMViews.swift` (Settings › WSL CRM, the Send sheet from Voice Notes and recordings), tools `list_wsl_crm_meetings` and `send_notes_to_wsl_crm` (asks first). A connect link opened from outside only fills in Settings; the person clicks Connect. API contract: OpsAPI's `docs/MEETINGS.md` |
| `Entitlements` | Pro features and purchases (the app side is `App/Sources/PurchaseController.swift`, StoreKit 2, and `Views/ProView.swift`; both stay inactive while `PurchaseController.policy` is `.freeBeta`, and `-SnazzyPro.enforcePro YES` tries them in a debug build): `ProCatalogue` (Pro features with release dates and the App Store product ids, as data in `pro-features.json`), `Entitlements.isUnlocked`/`limit` (policy `freeBeta` unlocks everything and is the default), `Licence.verify` (offline check of OpsAPI licence files, format v1 in OpsAPI's `docs/LICENCE_FORMAT.md`, tested against OpsAPI's published vectors; callers save `highWater` between checks), `MachineFingerprint` |

## Architecture essentials

- **The chat loop starts at `ChatSession.send`** (App/Sources/ChatSession.swift), which hands
  the work to `ConversationRunner.run`:
  1. The provider streams deltas and ends with a single `.completed(message)`.
  2. If the message has tool calls, each one is validated against its JSON schema.
  3. Tools marked `requiresConfirmation` show an NSAlert first.
  4. The tools execute and their results go back to the model.
  5. This repeats for at most 12 rounds. Two invalid rounds in a row stop and ask the user.

  History is append-only, and Anthropic thinking blocks are stored opaquely and echoed back.
  **Never edit or trim the history sent to Anthropic on the client.** On Opus 5.5 and Sonnet 5.5
  that invalidates thinking blocks, and newer accounts get a 400. Long-context relief is
  server-side instead (`context_management`, `clear_tool_uses_20250919` in
  `AnthropicMapping.requestBody`), and prompt caching is the top-level `cache_control`.
  Cache hits are logged as "Anthropic usage" in the `provider` log category. Ollama, which has
  no thinking binding, trims old tool payloads in `OllamaMapping.messages`.
  A new `ToolRegistry` is built for every send by `AppModel.makeToolRegistry(for: provider)`.
  `offMac` names who receives the results: the cloud provider, an MCP agent, or nil
  for a local model. Screen text and code are redacted and reviewed based on it.
  Tools with `external:` set get their result wrapped in `<external_data>`
  (`ToolRegistry.untrusted`).
- **Tools are registered in three places only:**
  - `App/Sources/AssistantTools.swift`: capture, recording, builder, live, broadcast, settings, presets, models.
  - `App/Sources/DeveloperTools.swift`: each tool is gated by its Settings › Developer toggle.
  - `App/Sources/MCPManager.swift`: `mcp__<server>__<tool>` plus `mcp_list_servers` and `mcp_read_resource`.

  Every built-in tool is **automatically exposed by Snazzy's own MCP server** too
  (127.0.0.1:47823, bearer token).
- **Model per task:** Planning, Writing, Building and Quick commands each have a model,
  stored in `AppSettings`. Defaults are `claude-opus-5-5` (`claude-sonnet-5-5` for quick
  commands); on first launch every task uses `apple-on-device` if Apple Intelligence is
  available. The on-device model only gets the tools listed in `AppleToolPolicy.priority`.
- **Capture is a pull model.** Receivers (`FrameReceiver`, `ScreenReceiver`) hold the
  latest frame, because iOS devices and SCStream only send frames when something changes.
  - Consumers composite at their own fixed rate: `latestImage` → `FrameTransform`
    (rotate, then crop) → `Compositor` (1920×1080).
  - Previews, the recorder, the live encoder and the broadcaster all use this same path,
    so the preview always matches the output.
  - There is one `CameraFeed` per device (reference-counted by `FeedManager`).
  - **Never add outputs to a running `AVCaptureSession`.** Subscribe with
    `receiver.addConsumer` instead.
- **Recording output.** All files go under `~/Movies/Snazzy Pro/Recordings/`:
  - `presentation-yyyyMMdd-HHmmss.mov`: the composite, H.264 + AAC.
  - The `… raw/` folder next to it, holding `screen.mov`, `camera.mov` (HEVC, unprocessed),
    `mic.mov` (PCM) and `timeline.json`.
  - `.chapters.vtt`, written from the slide markers.

  Session logs go to `~/Movies/Snazzy Pro/Sessions/`.

  **New Layout** (`CaptureEngine/Relayout.swift`, also vertical clips via `CompositeSpec.arrangement
  = .stacked` and parts via `Options.range`) re-renders a recording from `raw/` and
  `timeline.json`. Anything a re-layout needs has to be saved in `timeline.json`
  (`Recorder.writeTimeline`): layout, profile, background, `camera_latency_ms`, markers.
  The output is written under a hidden `.partial` name and moved into place at the end.
  The sound is pumped with `requestMediaDataWhenReady`, because feeding it from the frame
  loop deadlocks.

  Stamp composited video with `CompositeSpec.syncedVideoTime(_:hasCamera:)`, which applies
  the camera's lip-sync delay (`DeviceProfile.videoDelayMs`, positive = picture behind sound).
  Clap calibration is in `CaptureEngine/SyncCalibration.swift`.

  Create recording writers with `AVAssetWriter.crashSafeMovie(_:)` (fragmented `.mov`),
  never a plain `AVAssetWriter`. The required-reason APIs used (disk space, boot time,
  UserDefaults, file timestamps) must be declared in `App/Resources/PrivacyInfo.xcprivacy`,
  and in `iOS/Resources/PrivacyInfo.xcprivacy` for anything the iPhone app links.
- **Deck contract.** `deck.js` must keep:
  - `window.snazzyDeck = {show, count, current}`
  - `<section class="slide">` elements
  - `<aside class="notes">` for speaker notes

  The Present window, slide capture, remote, chapters and `check_preview` all depend on
  these. Projects are served over `snazzy-project://<slug>/` by `ProjectSchemeHandler`.
  - Projects imported from `.snazzy` files have `BuilderProject.shared == true`. They're served
    with a CSP that allows only their own files, so there's no internet access until the user
    clicks "Allow Internet".
  - `NavigationGuard` keeps every page on its project. External links open in the browser.
- **Voice Mode** (`App/Sources/VoiceMode.swift`): hands-free conversation. Short commands
  (`SnazzyCore/VoiceCommands.swift`) run without the AI; everything else goes to the chat with a
  hidden context part (current slide, notes, recording/live state). Replies are spoken with
  `AVSpeechSynthesizer`; while it speaks `CaptureEngine.MicMute` turns the mic into silence in
  the recorder, live encoder and broadcaster. While recording/live, only wake-word lines count.
- **Decks library** (Slides tab: Present · My Decks · Samples · Get Decks). `DeckLibraryView` groups decks by
  category and filters by tag; search runs `DeckSearch` over every project and unopened sample, and a result
  opens with `BuilderController.open(_:slide:)`. `DeckRepoController` lists decks in GitHub repos (unauthenticated
  API: 60 requests an hour) and adds one through `Workspace.importProject`, so it's `shared` (no internet until
  allowed), with `origin` set to `github:owner/repo/folder`. Tools: `search_slides`, `list_decks`, `open_deck`,
  `set_deck_details`, `list_github_decks`, `add_github_deck` (asks first).
- **Human in the loop:** irreversible or public actions go through `Confirm.ask` (a sheet on the
  main window; Voice Mode announces it). Used by tool confirmations, MCP agent calls, the live
  room and streams.
- **Debug builds are "Snazzy Pro Dev" (`com.snazzy.pro.dev`).** macOS ties Screen Recording,
  camera, mic and Local Network permission to the app ID and signature; sharing an ID with the
  Developer ID download made the download's permission go to the debug build.
- **Remote:**
  - Discovery is Bonjour `_snazzyremote._tcp`, over TLS 1.2 PSK.
  - Pairing is a QR code holding a one-time 256-bit secret. Each device then gets its own key.
  - The TLS handshake only proves the device holds *some* accepted key. So every `hello`
    carries `RemoteSecurity.proof`: an HMAC of the device ID, keyed with the pairing secret
    or that device's own key. The host verifies it.
  - The Mac polls `status()` every 250 ms and pushes it when it changes.
  - The watch talks only to the iPhone app, which relays to the Mac.

## Storage

| Where | What |
|---|---|
| Keychain service `com.snazzy.pro.api-keys` | `anthropic`, `mcp.server.token`, `mcp.<uuid>.<header>`, `broadcast.<platform>`, `share.s3.access-key`, `share.s3.secret-key`, `github.token`, `wslcrm.connection` (WSL CRM server, workspace and app key, JSON), remote device keys |
| UserDefaults, keys prefixed `SnazzyPro.` | `settings.v1` (AppSettings JSON), `captureSetup.v1`, `developer.v1`, `mcpServers.v1`, `mcpServerEnabled`, `mcpServerPort`, `activePreset`, `sidePanelTab` |
| `~/Movies/Snazzy Pro/Voice Notes/<id>/` | Voice notes: `note.json` + `audio.m4a` |
| `~/Library/Application Support/Snazzy Pro/` (sandbox container) | `Conversations/<uuid>.json`, `Presets/<slug>.json`, `Projects/<slug>/` (with `.snazzy-project.json`), background images |
| Ports | Live room 8787–8790 (all interfaces); MCP server 47823 (loopback only); remote host uses a random port, advertised over Bonjour |

## Conventions

- **App controllers** are `@MainActor @Observable final class`.
- **Real-time and network types in the package** are `final class … @unchecked Sendable`.
  Each has its own serial `DispatchQueue` labelled `com.snazzy.pro.*` and/or an `NSLock`
  used with `withLock`, and exposes `@Sendable` callbacks. Get back to the main actor with
  `Task { @MainActor in … }`. AVFoundation, ScreenCaptureKit and Vision are imported with
  `@preconcurrency`.
- **Persisted structs decode tolerantly** (`decodeIfPresent … ?? default`). Every new
  field needs a default.
- **Speech becomes text only on this Mac.** `SpeechInput` requires on-device recognition and
  fails with a message rather than using Apple's servers. Voice Mode (`VoiceMode.swift`) sends
  something to the assistant, or starts a recording, only when it begins with the wake word;
  while it speaks, `MicMute` silences every mic path, the recognizer included.
- **Secrets go only through `SecretStore`/Keychain.** Never put them in UserDefaults, files,
  logs, tool results or chat. Log with `Log.<category>` (os.Logger, subsystem `com.snazzy.pro`).
- **Ask before anything leaves the Mac.** Decide whether something leaves with
  `AppSettings.runsOnThisMac(kind)`, never `ProviderKind.isLocal`: Ollama can run on another
  computer. The checks are:
  - cloud-provider consent (`ChatSession`);
  - `CloudReview.confirm` for text sent to a cloud model, with `SecretRedactor` applied
    to screen text first;
  - an NSAlert before each stream, live room or upload.
- **Never modify the user's originals.** Edits write siblings
  (`RecordingEditor.sibling(of:suffix:ext:)`).
- **One code path for UI and assistant.** A UI button and the assistant tool call the same
  controller method. Tool handlers return state as `JSONValue` and throw
  `CaptureActionError`/`WorkspaceError` with a user-readable message. `ToolRegistry`
  converts errors into results the model can see.
- **Tests use swift-testing** (`@Suite`, `@Test`, `#expect`). Keep pure logic
  (mapping/parsing/geometry) in the package so it can be tested. Integration tests are
  gated behind environment variables.
- **Commits are DCO signed-off** (`git commit -s`). Never commit keys, personal paths
  or signing identities.

### Checklists

- **New assistant tool:**
  1. Add a `RegisteredTool` in `AssistantTools` (or `DeveloperTools`) using
     `AssistantTools.object(...)` or `emptySchema`, which set `additionalProperties:false`.
  2. Set `requiresConfirmation` for anything irreversible. If the result carries text from
     outside the app (audience, web page, files from others, GitHub, the screen), set
     `external:` too. Anything sensitive that could leave the Mac goes through `offMac`.
  3. If the on-device model needs it, add it to `AppleToolPolicy.priority`.
  4. Remember that it is also published over MCP, and that names starting with
     `get_`/`list_`/`check_`/`read_`/`search_` are advertised as read-only.
- **New provider:**
  1. Add a `ProviderKind` case (`displayName`, `isLocal`, `keychainAccount`, `suggestedModels`).
  2. Write pure mapping and parser types and unit-test them.
  3. Implement `ModelProvider`.
  4. Wire it into `AppModel.makeProvider` and `unavailableReason`.
- **New remote command:**
  1. Add it to `RemoteCommand` and bump `RemoteProtocol.version`, because an unknown enum
     case kills the link on older peers. New `RemoteStatus` fields must be optional.
  2. Handle it in `RemoteController.run` (exhaustive switch).
  3. Add the iOS UI in `RemoteView`.
  4. Decide in `WatchLink.allows` whether the watch may send it.
  5. Keep the recording-state strings in step across the Mac, iOS and watch.
- **New project kind:** `ProjectKind`, `Templates.files`, the `create_project` enum, the
  BuilderPanel menu, the share sheet labels. **New sample deck:** add it to `SampleDeck.all`
  with notes on every slide. `BuilderTests` enforces the rules.
- **`.snazzy` format change:** bump `version` in `SnazzyShare`. API keys, conversations and
  recordings must never go into share files.
- **New capture source:** a camera type only needs discovery in
  `DeviceCatalog.refreshAVDevices`. A screen-like source also needs:
  - a `ScreenFeed.Source` case and `makeFilter`;
  - `CaptureSourceSelection`;
  - `CaptureController.screenSource`;
  - `SourcesPanel`;
  - `PresetController.summary`.
