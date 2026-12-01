# Cookie-Banner Handling (Consent Phases) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let PageSleuth answer cookie banners (accept, reject, or reject-then-accept) during a page load, and report which trackers were active before the choice, after a refusal, and after acceptance, in manual inspections and batch runs.

**Architecture:** A page-world JS helper (`window.__vsv_consent(op)`), generated from consent rules on catalogue entities plus a button-text fallback, answers or probes the banner. A WebView-free `ConsentRunner` drives the phases through a small `ConsentPage` interface and records, per phase, the request URLs and cookie names seen; the result (`ConsentRun`) is stored on `PageInspection` via `InspectionStore.applyConsent`. A pure derive step runs the existing `detect()` per phase to produce the before / after-reject / after-accept tracker split used by the Privacy tab, findings, export and batch summary.

**Tech Stack:** Flutter, provider, flutter_inappwebview (`evaluateJavascript`, page content world), shared_preferences, flutter_test.

**Spec:** `docs/superpowers/specs/2026-12-01-consent-phases-design.md`

## Global Constraints

- Setting values and labels: *Leave alone* (default), *Accept all*, *Reject all*, *Compare (reject, then accept)*. Batch option default: *Compare*.
- Phase labels in UI: "Before you chose", "Loaded although you refused", "After you accepted".
- One page load per site; per-phase wait = network quiet, capped at **5 s**.
- *Leave alone* never calls `accept` or `reject`; it only probes (`present` / `isAnswered`).
- "Loaded although you refused" counts a tracker **active** after a **confirmed** reject (requests in that phase, or a tracking cookie present at the end of it), not only trackers first seen then.
- Manual loads with *Accept*/*Reject*/*Compare* clear the site's data first (same per-site clearing as batch, incl. hosts from `_urlsToClear`). *Leave alone* clears nothing.
- The consent step runs on user-started loads (`HtmlService.loadUrl` / `loadFromUrl`), never on link clicks, back/forward or in-page navigation, and never in the Fresh load measurement.
- Consent JS runs in the **page** content world (page globals such as `OneTrust`), unlike `__vsv_collect` which uses `collectorWorld(...)`.
- No `print()`; failures become `Failed`/`Unavailable` observations. No data logic in `lib/widgets` / `lib/screens` (enforced by `test/architecture/no_data_logic_in_ui_test.dart`).
- Changelog line under `## Unreleased` → `### New`. No version bump.

## Review Focus

1. **Site reloads itself after accept/reject (same URL).** Expected: the run continues across the new store generation; requests of the reloaded page count for the phase of the action that caused it; batch does not report "navigated away". Test: `ConsentRunner` "same-URL reload keeps phases" (Task 4) and HtmlService carry-over test (Task 6).
2. **A non-consent button with matching text** ("Accept" in a newsletter or sign-up dialog). Expected: not clicked — only exact phrases inside a consent-looking container. Test: `matchConsentButton` rejects substrings like "Accept terms and create account" (Task 3).
3. **Reject was attempted but not confirmed.** Expected: no "loaded although you refused" finding, no `trackersAfterReject` count; the run reports the reject as unconfirmed. Test: derive + summary tests with `confirmed: false` (Tasks 7, 8).
4. **Consent already given in this browser** (leftover cookies/localStorage, the info.gouv.fr case) under *Leave alone*. Expected: warning finding "Consent was already given earlier", tool named. Test: `ConsentRunner` leave-alone probe with `answered: true` (Task 4), finding test (Task 8).
5. **Banner never appears or the JS throws / the controller is gone mid-run.** Expected: run outcome `notHandled` or `Failed`, inspection still completes and exports, batch does not hang on the `consent` pending flag. Test: `ConsentRunner` page-throws test (Task 4), batch runner pending test (Task 6).

---

### Task 1: Consent mode setting

**Files:**
- Modify: `lib/models/settings.dart` (next to `cleanCookies`)
- Modify: `lib/screens/settings_screen.dart` (tile after "Always clean cookies", ~line 145)
- Test: `test/models/settings_test.dart`

**Interfaces:**
- Produces: `enum ConsentMode { leaveAlone, acceptAll, rejectAll, compare }` in `lib/models/settings.dart` with `String get label` returning the Global Constraints labels; `ConsentMode get consentMode` / `set consentMode(ConsentMode)` on the settings class, persisted under key `'consentMode'` as `ConsentMode.name`, default `leaveAlone`, reset to `leaveAlone` by the existing reset path.

- [ ] **Step 1: Write failing tests** in `test/models/settings_test.dart`:
  - `consentMode defaults to leaveAlone` — fresh settings → `ConsentMode.leaveAlone`.
  - `consentMode persists` — set `compare`, reload from the same mock prefs → `compare`; prefs string `'compare'`.
  - `unknown stored consentMode falls back to leaveAlone` — prefs `'bogus'` → `leaveAlone`.
- [ ] **Step 2: Run** `flutter test test/models/settings_test.dart` — expect FAIL (no `consentMode`).
- [ ] **Step 3: Implement** the enum, getter/setter (notify + save like `cleanCookies`), load and reset.
- [ ] **Step 4: Add the settings tile**: icon `Icons.cookie_outlined`, title "Cookie banners", a `DropdownButton<ConsentMode>`; description: "Answer cookie banners after the page loads and compare what loads before and after. Accept, Reject and Compare clear the site's data first, which signs you out of that site in the in-app browser."
- [ ] **Step 5: Run** `flutter test test/models/settings_test.dart` and `flutter analyze lib/models/settings.dart lib/screens/settings_screen.dart` — PASS / no issues.
- [ ] **Step 6: Commit** `feat: add cookie banner (consent mode) setting`.

### Task 2: ConsentRun model and store

**Files:**
- Create: `lib/models/inspection/consent_run.dart`
- Modify: `lib/models/inspection/page_inspection.dart` (field + `copyWith`), `lib/services/inspection_store.dart` (`applyConsent`)
- Test: `test/models/consent_run_test.dart`, `test/services/inspection_store_test.dart`

**Interfaces:**
- Produces (all immutable, `toJson()` / `static fromJson(Map)`):
  - `enum ConsentPhase { before, afterReject, afterAccept }`
  - `enum ConsentAction { reject, accept }`
  - `enum ConsentMethod { api, button }`
  - `enum ConsentOutcome { handled, partial, notHandled, notNeeded }` — `notNeeded` = *Leave alone* probe or no banner found and nothing to do.
  - `class ConsentStep { final ConsentAction action; final ConsentMethod method; final bool confirmed; final DateTime at; }`
  - `class ConsentPhaseData { final List<String> requests; final List<String> cookies; }` — requests = URLs first seen during the phase; cookies = names present at the end of the phase.
  - `class ConsentRun { final ConsentMode mode; final String? tool; final bool alreadyAnswered; final List<ConsentStep> steps; final Map<ConsentPhase, ConsentPhaseData> phases; final ConsentOutcome outcome; final String? note; }` plus `bool get rejectConfirmed` (a reject step with `confirmed`).
  - `PageInspection.consent : Observed<ConsentRun>` (initial `Pending` for URL targets loaded in the browser, `Unavailable` otherwise).
  - `void InspectionStore.applyConsent(int gen, Observed<ConsentRun> run)` — ignored for stale generations, like `applyFreshLoad`.

- [ ] **Step 1: Write failing tests**: `ConsentRun json round trip` (all fields incl. phases map and steps); `rejectConfirmed is false for an unconfirmed reject`; store test `applyConsent ignores an older generation` and `applyConsent sets consent on the current inspection`.
- [ ] **Step 2: Run** `flutter test test/models/consent_run_test.dart test/services/inspection_store_test.dart` — FAIL.
- [ ] **Step 3: Implement** the model file, the `PageInspection` field and `applyConsent`.
- [ ] **Step 4: Run** the same tests plus `flutter test test/services` — PASS.
- [ ] **Step 5: Commit** `feat: add ConsentRun model and store slot`.

### Task 3: Consent rules on the catalogue and the button matcher

**Files:**
- Create: `lib/services/detection/consent_rules.dart`
- Modify: `lib/services/detection/catalog.dart` (new `consent` field on `Entity`; rules on consent entities; new entities `tarteaucitron`, `Axeptio`)
- Test: `test/services/consent_rules_test.dart`

**Interfaces:**
- Produces:
  - `class ConsentApi { final String present; final String isAnswered; final String accept; final String reject; const ConsentApi({...}); }` — each a JS expression evaluated in the page world; `present`/`isAnswered` return truthy/falsy, `accept`/`reject` perform the action.
  - `Entity.consent : ConsentApi?` (const constructor param, default null).
  - `const consentAcceptPhrases`, `const consentRejectPhrases` (`List<String>`, lower-case) with exactly the phrases in the spec ("accept all", "accept", "agree", "allow all", "tout accepter", "accepter", "alles accepteren", "accepteren", "akkoord", "alle akzeptieren", "akzeptieren", "aceptar todo", "accetta tutto" / "reject all", "decline", "refuse", "tout refuser", "continuer sans accepter", "alles weigeren", "weigeren", "alle ablehnen", "ablehnen", "rechazar todo", "rifiuta tutto").
  - `ConsentAction? matchConsentButton(String text)` — normalises (trim, lower-case, collapse whitespace, strip trailing `.`/`!`/`→`) and requires an exact phrase match.
  - `Iterable<(Entity, ConsentApi)> get consentRules` — catalogue entities with a `consent` value, in catalogue order.
- Rules to add (starting set; verify against live sites during Task 10): OneTrust (`window.OneTrust`, `OneTrust.IsAlertBoxClosed()`, `OneTrust.AllowAll()`, `OneTrust.RejectAll()`), Cookiebot (`window.Cookiebot`, `Cookiebot.hasResponse`, `Cookiebot.submitCustomConsent(true,true,true)`, `Cookiebot.submitCustomConsent(false,false,false)`), Didomi (`window.Didomi`, `Didomi.shouldConsentBeCollected()===false`, `Didomi.setUserAgreeToAll()`, `Didomi.setUserDisagreeToAll()`), Usercentrics (`window.UC_UI`, `UC_UI.areAllConsentsAccepted()||…`, `UC_UI.acceptAllConsents()`, `UC_UI.denyAllConsents()`), tarteaucitron (`window.tarteaucitron&&tarteaucitron.userInterface`, `document.cookie.indexOf('tarteaucitron=')>=0`, `tarteaucitron.userInterface.respondAll(true)`, `…(false)`), plus CookieYes, Iubenda, Complianz, Consentmanager, Axeptio where an API exists; TrustArc and Sourcepoint get no API rule (button fallback / not handled).
- New entities: `Entity('tarteaucitron', _C.consent, patterns: [r'tarteaucitron(?:\.[0-9a-f]+)?\.js', r'\btarteaucitron\.init\('], origin: selfHosted, logo: 'tarteaucitron.io')`; `Entity('Axeptio', _C.consent, hosts: ['axept.io', 'axeptio.eu'], origin: 'FR')`.

- [ ] **Step 1: Write failing tests**:
  - `matchConsentButton accepts exact phrases`: `'Tout accepter'`→accept, `'  Alles weigeren '`→reject, `'Accept all!'`→accept.
  - `matchConsentButton rejects non-consent text`: `'Accept terms and create account'`, `'Accepteren en doorgaan naar betalen'`, `'Read more'` → null.
  - `every consent rule has four non-empty expressions`.
  - `tarteaucitron is detected from its script` — `detect(pageUrl: 'https://www.info.gouv.fr/', html: '<script src="/build/tarteaucitron.2777163b.js"></script>')` contains `'tarteaucitron'`.
- [ ] **Step 2: Run** `flutter test test/services/consent_rules_test.dart` — FAIL.
- [ ] **Step 3: Implement** `ConsentApi`, the `Entity.consent` field, rules, entities, phrase lists and matcher.
- [ ] **Step 4: Run** the test and `flutter test test/detection_engine_test.dart test/detection_scan_test.dart` — PASS (no regressions in detection).
- [ ] **Step 5: Commit** `feat: consent rules on catalogue entities and button matcher`.

### Task 4: ConsentRunner (phase orchestration)

**Files:**
- Create: `lib/services/consent_runner.dart`
- Test: `test/services/consent_runner_test.dart`

**Interfaces:**
- Consumes: `ConsentMode` (Task 1), `ConsentRun` & co. (Task 2).
- Produces:
  - `abstract interface class ConsentPage { Future<Map<String, dynamic>?> consent(String op); Future<List<String>> resourceUrls(); Future<List<String>> cookieNames(); Future<void> waitQuiet(Duration cap); Uri? get currentUrl; }` — `op` ∈ `'probe' | 'accept' | 'reject' | 'check'`; the JS returns `{tool, method: 'api'|'button'|null, present, answered, ok}`.
  - `class ConsentRunner { ConsentRunner(this.page, {this.phaseWait = const Duration(seconds: 5), DateTime Function()? clock}); Future<ConsentRun> run(ConsentMode mode, Uri pageUrl); }`
- Algorithm (not determined by the signature):
  1. `probe`. `alreadyAnswered = present && answered`. Snapshot requests (set `seen`) and cookies → phase `before`.
  2. *Leave alone*: return `notNeeded` with `before` only. Never call `accept`/`reject`.
  3. For each action in the mode's order (`compare` = reject, accept): call `consent(action)`; `waitQuiet(phaseWait)`; `check` → `confirmed = answered && ok`; record a `ConsentStep`; new requests = `resourceUrls()` minus `seen` (if the list no longer contains the first `before` URL, the page reloaded: count all of them as new), cookies = `cookieNames()`; store as the action's phase.
  4. Accept after a reject done with `method: button` and no API: skip, set `outcome: partial`, `note: 'accept not possible (no API)'`.
  5. `currentUrl` changed to a different URL (ignoring fragment) after an action: stop, `outcome: partial`, `note: 'site navigated away'`, keep phases so far.
  6. No `present` and no matching button (`ok == false` on the first action): `outcome: notHandled`.
  7. Any exception from `page`: return `notHandled` with `note` = the error message; never throw.

- [ ] **Step 1: Write failing tests** with a `FakeConsentPage` (scripted responses, records ops):
  - `leave alone only probes` — ops == `['probe']`, outcome `notNeeded`, phases has only `before`.
  - `leave alone reports already answered` — probe `{present: true, answered: true, tool: 'tarteaucitron'}` → `alreadyAnswered` true, tool `'tarteaucitron'`.
  - `compare via api records three phases` — before URLs `[a]`, after reject `[a, b]`, after accept `[a, b, fb]` → `before.requests == [a]`, `afterReject.requests == [b]`, `afterAccept.requests == [fb]`, two confirmed steps, outcome `handled`.
  - `compare with button only rejects and marks accept impossible` — outcome `partial`, note `'accept not possible (no API)'`, no accept op sent.
  - `same-URL reload keeps phases` — after accept the URL list is `[x, fb]` (no `a`) → `afterAccept.requests == [x, fb]`, outcome `handled`.
  - `navigation away ends the run as partial` — `currentUrl` changes to another path after reject → outcome `partial`, note `'site navigated away'`, no accept op.
  - `no banner is not handled` — probe `present: false`, reject `ok: false` → `notHandled`.
  - `page errors become notHandled` — `resourceUrls` throws → outcome `notHandled`, `note` contains the message.
  - `unconfirmed reject is recorded` — check `answered: false` → step `confirmed == false`, `run.rejectConfirmed == false`.
- [ ] **Step 2: Run** `flutter test test/services/consent_runner_test.dart` — FAIL.
- [ ] **Step 3: Implement** `ConsentRunner`.
- [ ] **Step 4: Run** the test — PASS.
- [ ] **Step 5: Commit** `feat: ConsentRunner drives reject/accept phases`.

### Task 5: Page-world consent script

**Files:**
- Create: `lib/services/collectors/vsv_consent_js.dart`
- Test: `test/collectors/vsv_consent_js_test.dart`

**Interfaces:**
- Consumes: `consentRules`, `consentAcceptPhrases`, `consentRejectPhrases` (Task 3).
- Produces: `String buildConsentScript()` — defines `window.__vsv_consent = function(op) {...}` returning the map shape from Task 4; `String consentCall(String op)` → `'window.__vsv_consent && window.__vsv_consent(${jsonEncode(op)})'`.
- Behaviour: rules tried in catalogue order (each expression wrapped in try/catch); button fallback only for `accept`/`reject`/`probe`, searching visible, enabled `button`, `[role=button]`, `a` inside an ancestor that is `position: fixed|sticky` or whose id/class matches `/cookie|consent|gdpr|privacy|cmp/i`, comparing text with the same normalisation as `matchConsentButton`; `check` with the button method = the clicked element's container is gone or hidden. Phrase lists are embedded with `jsonEncode`, not hand-copied.

- [ ] **Step 1: Write failing tests**: the script contains every rule's `accept` expression and `jsonEncode(consentAcceptPhrases)`; `consentCall('reject')` is exactly `"window.__vsv_consent && window.__vsv_consent(\"reject\")"`; the script has no `print`/`console.log`.
- [ ] **Step 2: Run** `flutter test test/collectors/vsv_consent_js_test.dart` — FAIL.
- [ ] **Step 3: Implement** the builder.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat: page-world consent helper script`.

### Task 6: Wire into HtmlService and the batch runner

**Files:**
- Modify: `lib/services/html_service.dart` (`loadUrl` ~2029, browser-settled handling, browser-reported navigation ~4925, `measureFreshLoad` untouched)
- Modify: `lib/services/batch_runner.dart` (`BatchOptions`, `pendingAnalyses`, `HtmlServiceBatchTarget`, `stillOn`)
- Test: `test/services/batch_runner_test.dart`, `test/support/fake_batch_target.dart`, `test/services/html_service_consent_test.dart` (new)

**Interfaces:**
- Consumes: Tasks 1–5.
- Produces:
  - `HtmlService.loadFromUrl(String url, {int? switchToTab, ConsentMode? consentMode})` and same optional param on `loadUrl`; null = use the setting.
  - `class WebViewConsentPage implements ConsentPage` (in `html_service.dart` or `lib/services/collectors/consent_page.dart`): `consent` → `controller.evaluateJavascript(source: consentCall(op), contentWorld: ContentWorld.PAGE)`, injecting `buildConsentScript()` first if `window.__vsv_consent` is undefined; `resourceUrls` → from the latest `__vsv_collect({dom: false})` result; `cookieNames` → `_nativeCookiesFromManager`; `waitQuiet` → existing network-quiet helper, capped.
  - `bool HtmlService.consentRunning` and `pendingAnalyses` adds `'consent'` while it is true.
  - `BatchOptions.consentMode` (default `ConsentMode.compare`); `HtmlServiceBatchTarget.open` passes it.
- Behaviour:
  - In `loadUrl`, when the effective mode ≠ `leaveAlone`, clear site data for `_urlsToClear(uri)` (reuse `_clearSiteData`) before starting the inspection.
  - When the store marks the browser settled for a URL target loaded via `loadUrl`, run `ConsentRunner(WebViewConsentPage(...)).run(mode, url)` once per user-started load (also for `leaveAlone`, which only probes), then `store.applyConsent(gen, Present(run))`, then trigger the existing late collection (`onBrowserResourcesChanged`).
  - A browser-reported navigation to the **same URL** (fragment ignored) while `consentRunning` keeps the consent run alive: copy the (eventual) `ConsentRun` into the new generation and do not start a new consent run. A different URL cancels the run (runner returns `partial`).
  - Link clicks / back / forward never start a run; the new generation gets `consent = Unavailable(...)`.
  - `stillOn(url)` in `HtmlServiceBatchTarget` treats a same-URL reload as still on.

- [ ] **Step 1: Write failing tests**:
  - batch: `waits while consent is pending` — `FakeBatchTarget` reports `['consent']` for 2 polls, then exports; row state `done`.
  - batch: `passes the consent mode to open` — `BatchOptions(consentMode: ConsentMode.acceptAll)` → fake records `acceptAll`.
  - batch: `BatchOptions defaults to compare`.
  - `pendingAnalyses lists consent while running` (HtmlService with `consentRunning` forced via a `@visibleForTesting` setter).
  - html_service_consent_test: `user-started load with acceptAll clears site data first` (inject a fake clearer and assert call order: clear → load), `leaveAlone does not clear`.
- [ ] **Step 2: Run** `flutter test test/services/batch_runner_test.dart test/services/html_service_consent_test.dart` — FAIL.
- [ ] **Step 3: Implement** the wiring and `FakeBatchTarget` support for consent mode and the `consent` pending flag.
- [ ] **Step 4: Run** `flutter test test/services` — PASS.
- [ ] **Step 5: Commit** `feat: run consent step on user-started loads and in batch`.

### Task 7: Per-phase tracker derivation

**Files:**
- Create: `lib/services/derive/consent_phases.dart`
- Test: `test/derive/consent_phases_test.dart`

**Interfaces:**
- Consumes: `ConsentRun` (Task 2), `detect()` (`lib/services/detection/engine.dart`), `cookieInfoToMap` / cookie classification as used in `deriveDetections`.
- Produces:
  - `class PhasedTracker { final Detection detection; final ConsentPhase firstPhase; final Set<ConsentPhase> activeIn; bool get continuedAfterReject; }`
  - `class ConsentPhasesView { final ConsentRun run; final List<PhasedTracker> trackers; List<PhasedTracker> inPhase(ConsentPhase p); List<String> namesActiveIn(ConsentPhase p); List<String> get despiteReject; }` — `despiteReject` = names active in `afterReject`, empty unless `run.rejectConfirmed`.
  - `ConsentPhasesView? deriveConsentPhases(PageInspection p)` — null when `p.consent` is not `Present` or has only the `before` phase and no steps.
- Rule: for each phase run `detect(pageUrl, requests: phase.requests, cookies: phase cookies as maps)`; keep tracking categories only; a tracker is active in a phase if it has request or cookie evidence there; `firstPhase` = earliest active phase.

- [ ] **Step 1: Write failing tests** using the info.gouv.fr export as data (copy the relevant URLs into the test):
  - `before has no trackers, after accept has Facebook, X, Instagram and Google Ads` — before: tarteaucitron + zhsv URLs; afterAccept: `connect.facebook.net/en_US/sdk.js`, `platform.twitter.com/widgets.js`, `www.instagram.com/embed.js`, `adservice.google.com/ddm/fls/z/src=14722832;…`; cookie `_gcl_au` in afterAccept.
  - `a tracker active before and after a confirmed reject is listed in despiteReject` — Google Analytics collect URL in before and afterReject.
  - `a tracking cookie surviving a confirmed reject counts` — `_ga` present in before and afterReject cookies, no requests.
  - `despiteReject is empty when the reject was not confirmed`.
  - `returns null without a consent run`.
- [ ] **Step 2: Run** `flutter test test/derive/consent_phases_test.dart` — FAIL.
- [ ] **Step 3: Implement**; expose it via a cached getter `HtmlService.consentPhasesView` like `detectionsView`.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** `feat: derive trackers per consent phase`.

### Task 8: Findings, summary facts and batch columns

**Files:**
- Modify: `lib/services/derive/inspection_summary.dart` (`SummaryInputs` gets `ConsentPhasesView? consent`; `summaryFactKeys`; findings)
- Modify: `lib/services/batch_summary.dart` only if columns are not driven by `summaryFactKeys` alone
- Test: `test/derive/inspection_summary_test.dart`, `test/services/batch_summary_test.dart`

**Interfaces:**
- Consumes: `ConsentPhasesView` (Task 7).
- Produces: fact keys appended to `summaryFactKeys` after `'consentTool'`: `'consentAction'` (`none|reject|accept|compare`), `'consentMethod'` (`api|button|null`), `'consentConfirmed'` (bool or null), `'consentOutcome'`, `'trackersBeforeConsent'`, `'trackersBeforeConsentNames'`, `'trackersAfterReject'`, `'trackersAfterRejectNames'`, `'trackersAfterAccept'`, `'trackersAfterAcceptNames'` (names joined with `', '` like `trackerNames`). Null when there was no run. `'consentTool'` falls back to `run.tool` when the detections did not name one.
- Findings (id, severity, title, tab `privacy`):
  - `trackers-before-consent`, medium, "N trackers load before any consent" (N > 0, run present).
  - `trackers-despite-reject`, high, "N trackers stay active although consent was refused" (only `despiteReject.isNotEmpty`).
  - `consent-not-handled`, low, "The cookie banner could not be answered" (outcome `notHandled`, mode ≠ leaveAlone).
  - `consent-already-given`, medium, "Consent was already given earlier in this browser" (`alreadyAnswered`).

- [ ] **Step 1: Write failing tests**: one per finding (present / absent cases, incl. unconfirmed reject → no `trackers-despite-reject`); facts for a compare run; facts all null without a run; batch CSV header contains `trackersAfterReject`.
- [ ] **Step 2: Run** `flutter test test/derive/inspection_summary_test.dart test/services/batch_summary_test.dart` — FAIL.
- [ ] **Step 3: Implement**; pass the view into `SummaryInputs` where it is built.
- [ ] **Step 4: Run** `flutter test test/derive test/services` — PASS.
- [ ] **Step 5: Commit** `feat: consent findings and batch summary columns`.

### Task 9: Privacy tab, export and batch screen

**Files:**
- Modify: `lib/widgets/privacy_view.dart`, `lib/services/inspection_export_service.dart`, `lib/screens/batch_screen.dart`, `CHANGELOG.md`
- Create (if the report HTML is built separately): consent section in the HTML report builder used by `inspection_export_service.dart`
- Test: `test/widgets/privacy_view_consent_test.dart` (new), `test/inspection_export_service_test.dart`, `test/widgets/batch_screen_test.dart`

**Interfaces:**
- Consumes: `HtmlService.consentPhasesView` (Task 7), `ConsentRun` (Task 2), `BatchOptions.consentMode` (Task 6).
- Produces:
  - Privacy tab: when the view is non-null, a "Cookie banner" card at the top (tool, action, method, "confirmed"/"not confirmed", note) and tracker groups "Before you chose" / "Loaded although you refused" (red, only from `despiteReject`) / "After you accepted", each tile tagged "kept running after you refused" when `continuedAfterReject`. All grouping comes from the view (no logic in the widget). Without a view the tab is unchanged.
  - Export: `analysis/consent.json` = `{run: run.toJson(), phases: {before: [names], afterReject: [...], afterAccept: [...]}, despiteReject: [...]}`; omitted when there is no run. The HTML report gets the same three groups.
  - Batch screen: a `DropdownButton<ConsentMode>` labelled "Cookie banners", default `compare`, passed into `BatchOptions`.
  - Changelog under `### New`: "**Cookie banners**: PageSleuth can accept, reject, or reject then accept cookie banners after a page loads, and shows which trackers load before you choose, despite a refusal, and after accepting — also per site in batch mode."

- [ ] **Step 1: Write failing tests**: privacy view shows the three headings and the card for a compare run; shows "Loaded although you refused" only when `despiteReject` is non-empty; export zip contains `analysis/consent.json` with `despiteReject`; batch screen dropdown defaults to "Compare (reject, then accept)" and passes the chosen mode.
- [ ] **Step 2: Run** the three test files — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `flutter test` (whole suite, includes the architecture test) and `flutter analyze` — PASS / no issues.
- [ ] **Step 5: Commit** `feat: show consent phases in Privacy tab, export and batch`.

### Task 10: Manual verification on real sites

**Files:** none (fix-ups go back into the owning task's files with tests).

- [ ] **Step 1:** Run the macOS app (`flutter run -d macos`). Setting *Compare*. Load `https://www.info.gouv.fr/` → card shows tarteaucitron, reject and accept confirmed via API; Facebook, X, Instagram, Google Ads under "After you accepted"; nothing under "Loaded although you refused" unless a request appears.
- [ ] **Step 2:** Same on one OneTrust, one Didomi, one Cookiebot site and one Sourcepoint site (expect "could not be answered" or button-only partial for Sourcepoint). Fix any wrong API expression in `catalog.dart` and adjust the rule test.
- [ ] **Step 3:** Setting *Leave alone*, accept the banner by hand, reload → "Consent was already given earlier" finding.
- [ ] **Step 4:** Batch with those five URLs, default *Compare* → CSV has the consent columns filled; no row stuck in `consent`; time per site increased by ≤ ~10 s versus *Leave alone*.
- [ ] **Step 5: Commit** any rule fixes `fix: correct consent API rules after live checks`.
