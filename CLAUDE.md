# CLAUDE.md

Guidance for anyone (people and AI agents) changing the wslcrm iOS app.

## The rule that matters most: native only

Every screen is SwiftUI. The app contains **no web views** — no `WKWebView`, no
`SFSafariViewController`, no web dashboard page shown inside the app, no "open on the web" link
and no "do this on the web dashboard" wording. This is the owner's firm decision.

- A page the app doesn't have yet is **built natively**, never linked to the web dashboard.
- `scripts/check-native-only.sh` fails CI if WebKit, SafariServices or a web-page route appears.
- `NativeModulesTests.testEveryServerModuleIsNative` fails if the server's menu has a module with no
  native screen. A new OpsAPI module means a new native screen, in the same PR as the server change
  or the next one.
- Allowed, because they are not our pages: HMRC's own sign-in in Apple's sign-in sheet
  (`Features/Tax/HMRCSignIn.swift`, that one step only), Microsoft's and Google's own sign-in for
  connecting a mailbox (`SystemSignInSheet` in `MailSettingsViews.swift`, that one step only), and
  links to other sites (a customer's website, YouTube, maps, phone, email) opening in their own apps.
- Payments for our own plans are never taken in the app ("like Netflix"): say they're managed on
  our website, with no button or link (App Store rules).

## How a page reaches the app

Read `docs/NATIVE_MODULES.md` before adding a screen. In short:

- The server's menu (`GET /api/v2/user/menu`, `menu_items.key`) decides what a person may open.
  `NativeModules.destination(forKey:)` maps each key to a native screen.
- Each area of the app is a **module group** in its own file,
  `WSLCRM/ModuleKit/Catalog/ModuleGroup+<Area>.swift`, listed once in `ModuleCatalog.groups`.
- Prefer the **module kit**: a `ResourceDescriptor` (API paths, paging, list row, detail sections,
  form fields, actions, filters, permissions) is drawn by the shared list / detail / form / picker /
  report screens. Hand-build a screen only when a description can't express it (chat, a till,
  charts, a wizard, a map), and build it from the shared components.
- Plugin pages with a server description (`sdk.crud`) are drawn generically by `PluginPageScreen`.

## Getting the API right

The server is the truth. Read OpsAPI's route (`lapis/routes/*.lua`, `projects/<plugin>/api/`),
queries, and the dashboard's service and types for field names and permissions. Never guess a field
name; test descriptors and request bodies against real response shapes.

## The AI assistant

The assistant draws the same conversation as the website (OpsAPI `docs/ai-actions/conversation.md`): a reply's
`action` (open a page or record, or 2–4 choices), its `done` items (what it created or changed, each opening the
record), `quick_replies`, and the card waiting for an OK (`pending`, with numbered `steps`; one OK runs them all).
Models in `Features/Chat/ChatAgentShape.swift`; every place opens natively through `ChatAgentRouting` (the menu key
the server names, then `RecordSearchTarget`), never a web page, and only if the person's menu has it.
`AIConversationContractTests` reads copies of OpsAPI's `docs/ai-actions/v1.live.json` and `v1.examples.json`:
refresh them with `scripts/sync-ai-contract.sh <opsapi checkout>` when OpsAPI changes the shape.
`AssistantDoesItUITests` walks it as a person would (`-UITestAssistant`, `Support/UITestAssistantStub.swift`).

## Conventions

- Swift 6 strict concurrency; XcodeGen — run `xcodegen generate` after adding or removing files
  (`project.yml` is the source of truth; never hand-edit `project.pbxproj`).
- Plain UK English a beginner understands; say what happened after every action; no dead ends.
- Respect RBAC exactly as the server checks it (`module.action`; owners and admins pass).
- Never put `.sheet` / `.alert` / `.confirmationDialog` / `.task` / `.fullScreenCover` on a
  `Section` inside a `List` — SwiftUI copies them onto every row and they clash. Put them on the
  List or a header view. Likewise a List row that shows nothing never appears, so it can't load
  its own data with `.task`: load from the screen.
- A screen's `.accessibilityIdentifier` goes on the `List` itself, before `.overlay` / `.safeAreaInset`:
  placed after them it replaces the ids of everything in the insets (the Smart Inbox undo bar's
  button became unfindable that way).
- A sheet's Cancel / Close uses `ToolbarItem(placement: .wsCancel)`, never `.cancellationAction`: on the Mac that slot
  cuts the word to "C…" (`DesignSystem/MacChrome.swift`).
- Shared helpers live in the core (`Core/Networking`, `ModuleKit`, `DesignSystem`). Before adding
  an extension on a shared type (`String`, `JSONValue`, `Record`, `APIError`), check one doesn't
  already exist — duplicates from different areas break the build.
- Speaking instead of typing goes through `Dictation` (`Core/Speech`) and `DictationStatus`, never a copy of them. Speech
  is recognised on the device only: no server, ours or Apple's. It takes any English the device has, downloads one on
  iOS 26 when there is none, and the microphone never comes on by itself after that wait. Apple calls back on its own
  threads, so nothing in `DeviceSpeech` may belong to the main actor. Simulators can't hear: `-UITestSpeech` stands in,
  and a change to `DeviceSpeech` needs a try on a real iPhone.
- Personalisation: Home (`HomeDigest`, "Edit Home"), the tab bar (Settings › Tab bar: Home, the AI and Apps
  fixed, a pin each side of the AI) and Appearance (`ThemeStore`) are per person; don't hard-code a module first.
- The AI is the large button in the middle of the tab bar (`Features/Home/AssistantTab.swift`), for everyone whose
  menu has `chat`; without it there are three pins. `TabBarLayout.slots` keeps the same number of shortcuts on each
  side. A screen that hides the tab bar uses `.hidesBottomBar()`, never `.toolbar(.hidden, for: .tabBar)`, which
  would leave the button floating on its own.
  From iOS 26 a tab is as wide as its name, so the names beside the AI go through `TabName` (evened out, cut with "…"
  before they reach the button or Home's highlight); VoiceOver and UI tests still see the full name. The numbers in it
  were measured on iOS 26.5: look at the bar on a small iPhone after changing them.

## Build and test

```bash
xcodegen generate
scripts/check-native-only.sh
xcodebuild test -project WSLCRM.xcodeproj -scheme WSLCRM-Int \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' -only-testing:WSLCRMTests CODE_SIGNING_ALLOWED=NO
```

The same app runs on the Mac through Mac Catalyst (docs/DESKTOP.md). A framework that isn't on the
Mac (VisionKit's live scanner, for one) gets a `#if targetEnvironment(macCatalyst)` fallback, never
a removed feature; `.github/workflows/ios.yml` (`mac-build`) builds for Catalyst on every change.

Local OpsAPI testing (scheme `WSLCRM-Local`, `Config/Local.xcconfig`) and test credentials are in the
README. A merge to `main` uploads a TestFlight build (`.github/workflows/ios_release.yml`).
