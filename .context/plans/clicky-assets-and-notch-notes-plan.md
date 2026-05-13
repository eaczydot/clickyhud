# DeepWiki-Aligned Clicky Assets, Runtime, And Notes Plan

## Summary
This plan is the active implementation plan for the Clicky Notch branch. The Clicky asset and local Notes work is already baseline on `restart-clicky-notch-v1`; the remaining alignment is to keep Clicky as the product and expose Buddi-derived notch/shelf mechanics only as implementation details behind Clicky's UI.

Clicky is the user-facing app, assistant/runtime/content layer, and visible product name. Buddi/Buddy names may remain only in private implementation symbols where renaming would create churn, and must not appear in user-facing copy, settings, accessibility labels, app support paths shown to users, or localization values.

## Baseline Already Landed
- App icon catalog uses the original Clicky blue triangle assets from `Vendor/clicky/leanring-buddy/Assets.xcassets/AppIcon.appiconset`.
- `ClickyGlyphView`, `ClickyMenuBarIcon`, and `ClickyMenuBarLabel` provide reusable blue-triangle identity for Clicky-facing tabs, headers, rows, and buttons.
- Clicky-facing surfaces use Clicky glyphs; shell controls such as settings, close, media, shelf, battery, HUDs, and permissions keep native macOS visuals without Buddi/Buddy copy.
- Local Notes are first-class app state under `buddi/Buddi/Notes/`, persisted to Application Support JSON.
- Notes are wired into the notch tab bar, `ContentView`, Clicky runtime save controls, agent/session row saves, voice-command capture, and settings count/storage/clear controls.

## Runtime Alignment
- Treat `CompanionManager` concepts from the vendored Clicky source as authoritative for UI state: voice state, selected model, worker base URL, screen/audio permissions, latest transcript/response, cursor overlay visibility, and `[POINT:x,y:label:screenN]` targeting.
- Keep `ClickySessionAdapter.shared` as the public UI-facing API used by `BuddyTabView`, settings, chat, and session rows.
- Replace placeholder agent responses with concrete runtime readiness output:
  - worker host or "Worker not configured"
  - `/chat`, `/tts`, and `/transcribe-token` endpoint summary
  - model, voice state, permissions, cursor overlay state, and pointer target state
  - no local API keys or direct secret storage
- Parse Clicky-style `[POINT:...]` response suffixes so future worker-backed responses can feed pointer target state without changing the UI contract.
- Keep voice-command note capture local and single-shot; note commands should save a note instead of also becoming normal agent messages.

## Interfaces
- Notes schema remains unchanged: `id`, `title`, `body`, `source`, `createdAt`, `updatedAt`, `pinned`, `linkedSessionId`, `linkedTranscript`, `linkedResponse`.
- Existing runtime properties remain available: `voiceState`, `activeAgentCount`, `selectedModel`, `workerBaseURL`, `workerStatusText`, `workerEndpointSummary`, `isClickyCursorEnabled`, `isCursorOverlayVisible`, `latestTranscript`, `latestResponse`, and `permissions`.
- Additional non-breaking runtime surface: `latestPointTarget`, `cursorOverlayStatusText`, and `cursorTargetStatusText`.

## Test Plan
- Build:
  `xcodebuild -project buddi.xcodeproj -scheme buddi -configuration Debug -derivedDataPath .derived-data CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build`
- Launch/verify:
  `./script/build_and_run.sh --verify`
- Regression checks:
  - latest debug `buddi`/Clicky process tree is the only running app instance
  - Dock/app icon and menu-bar icon use Clicky's blue triangle identity
  - Clicky, Notes, Dashboard, and Shelf open without overlap
  - runtime summary shows worker/readiness/permission/cursor state instead of Claude quota usage
  - explicit save, session save, manual note entry, and voice-command note capture each persist one note
  - notes survive relaunch and Clear Notes updates storage/UI
  - Clicky waiting sessions do not trigger the repeated notification sound loop

## Assumptions
- DeepWiki is supporting context; vendored `Vendor/clicky/leanring-buddy` source is the implementation source of truth.
- Internal Buddi/Buddy type names may remain only when they are not user-facing.
- No Apple Notes, iCloud, external folder sync, or new secrets/config files are added in this pass.
