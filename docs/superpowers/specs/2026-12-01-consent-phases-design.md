# Cookie-banner handling: before / after reject / after accept

## Why

An inspection today shows whatever happened in the in-app browser, without
saying whether a cookie banner was answered. On info.gouv.fr this made
Facebook, X, Instagram and a Google Ads conversion pixel show up after the
user had clicked "Tout accepter" in an earlier test; nothing in the report
said so. Users (and especially batch runs over many sites) want to know:

1. what a site loads **before** anyone answers the banner,
2. whether it **respects a refusal** (trackers that still load after
   "reject all"),
3. what it loads **once the visitor accepts**.

All three in one visit, without making a batch run much slower.

## Goals

- A setting **Cookie banners**: *Leave alone* (default, today's behaviour),
  *Accept all*, *Reject all*, *Compare (reject, then accept)*.
- Batch mode gets the same choice as a batch option (default *Compare*).
- Every request, cookie and tracker detection is labelled with the phase in
  which it first appeared: **before choice**, **after reject**, **after
  accept**.
- The report, Privacy tab, export JSON and batch CSV/JSON/HTML show the
  split, and say plainly when the banner could not be handled.
- Cost: at most ~10 s extra per site in *Compare*, ~5 s in *Accept*/*Reject*.
  One page load per site.

## Non-goals

- A second page load per phase (sites that only load trackers on the next
  page view after consent are missed; the report says so).
- Legal verdicts ("this site violates GDPR"). We report facts.
- Decoding TCF consent strings or per-vendor/purpose choices.
- Bundling DuckDuckGo autoconsent or Consent-O-Matic (possible later behind
  the same setting).
- A manual "answer the banner now" button in the UI (later, if wanted).

## Anti-goals (failure even if it "works")

- Claiming a site "respects your refusal" when the reject was not confirmed.
- Mixing phases silently: a report must never show post-consent trackers as
  if they loaded without consent.
- Answering banners during normal browsing when the setting is *Leave alone*.
- Clicking things that are not consent buttons (ads, "accept" in a sign-up
  form, newsletter dialogs).

## Approaches considered

1. **Small built-in rule list (chosen).** Per consent tool, call its own JS
   API to accept/reject (e.g. `OneTrust.AllowAll()` /
   `OneTrust.RejectAll()`, `Didomi.setUserAgreeToAll()` /
   `Didomi.setUserDisagreeToAll()`, `tarteaucitron.userInterface.respondAll(true|false)`),
   with a fallback that clicks a visible button whose text matches
   "accept all" / "reject all" in common languages. Fits the existing
   detection catalogue, no messaging bridge, same behaviour on all
   platforms, and the API route allows reject → accept on the same page.
   Weakness: banners without a known API and without a recognisable reject
   button are reported as not handled.
2. **DuckDuckGo autoconsent.** Far wider coverage and better reject
   handling, but built for extensions: its messaging must be rebuilt in the
   WebView including iframes (fragile on Windows), it does not do reject
   then accept on one page, and the MPL licence needs checking. Kept as a
   later upgrade.
3. **Port Consent-O-Matic's engine (MIT).** Good rules, but reimplementing
   its rule engine is the most work for similar results.

The user picked 1.

## How it works

### Timeline of one visit

```
load ─ settle ─▶ [before] ─ reject ─ wait ─▶ [after reject] ─ accept ─ wait ─▶ [after accept] ─ linger ─ export
```

- *Accept all* / *Reject all* skip the other step.
- The existing "wait for pending analyses" runs first; consent starts once
  the browser has settled (`browserSettled`).
- "wait" = until the network is quiet (reuse `derive/network_quiet.dart`)
  capped at 5 s.
- Each action records a **consent marker** in the page:
  `performance.now()` at the moment of the action, the action
  (`reject`/`accept`), the method (`api`/`button`), the consent tool name,
  and whether it was confirmed (see below).

### Finding and answering the banner

- Consent rules live on the catalogue entities (one place per service, as
  today): an optional `consent` field with JS snippets `present`, `accept`,
  `reject`, `isAnswered`. Starting set: OneTrust, Cookiebot, Didomi,
  Usercentrics, CookieYes, Iubenda, Complianz, Consentmanager, TrustArc,
  Sourcepoint, Axeptio, and **tarteaucitron** (new catalogue entry,
  self-hosted, detected by its script/globals).
- Order: first a rule whose `present` check is true (API route); otherwise
  the button fallback.
- Button fallback: only visible, enabled `button`/`[role=button]`/`a`
  elements inside an element that looks like a consent dialog (fixed or
  sticky position, or id/class containing cookie/consent/gdpr/privacy/cmp),
  whose trimmed text matches a fixed phrase list. Accept: "accept all",
  "accept", "agree", "allow all", "tout accepter", "accepter", "alles
  accepteren", "accepteren", "akkoord", "alle akzeptieren", "akzeptieren",
  "aceptar todo", "accetta tutto". Reject: "reject all", "decline",
  "refuse", "tout refuser", "continuer sans accepter", "alles weigeren",
  "weigeren", "alle ablehnen", "ablehnen", "rechazar todo", "rifiuta tutto".
  Exact phrase match (case-insensitive), not substring, to avoid clicking
  unrelated buttons.
- Frames: the injected script runs in all frames where the platform allows
  (`forMainFrameOnly: false`); a frame-hosted banner (Sourcepoint, TrustArc)
  that cannot be reached is reported as not handled.
- **Confirmation**: after the action, `isAnswered` (API) or "the button's
  dialog is gone" (fallback). An unconfirmed action is recorded as
  `confirmed: false`, and the report never draws "respects your refusal"
  conclusions from it.
- **Compare with button fallback only**: after a reject click the banner is
  gone and there is no API to accept, so the visit records the reject phase
  and marks accept as "not possible (no API)". (Builder's call to revisit if
  a rule can reopen the banner.)
- **Already answered**: if a consent tool reports it was already answered
  before we did anything (e.g. a leftover `tarteaucitron` or `OptanonConsent`
  cookie because cookies were not cleared), record `alreadyAnswered` and
  show a warning: "Consent was already given earlier in this browser; the
  'before' column is not a first visit." This is exactly the info.gouv.fr
  case.
- **Under *Leave alone*** the script still runs a read-only check
  (`present` / `isAnswered`, never `accept`/`reject`), so the report can
  name the consent tool and warn when consent was already given earlier.
  `ConsentRun` is then present with action `none`. (Design call: this is
  the info.gouv.fr case, and reading state answers no banner.)
- **When the site reloads itself after our action** (OneTrust and
  tarteaucitron have reload-on-consent options): if it reloads the same
  URL within the wait window, the visit follows it and everything from
  the reloaded page counts as the phase of the action that caused it.
  The run's state is therefore kept in Dart, not in the page. Navigation to a
  different URL ends the run: phases gathered so far are kept, and the run
  is reported as *partial (site navigated away)*. In batch, a followed
  same-URL reload must not trip `stillOn()`. (Design call: it costs no
  extra time, and without it "after accept" would be empty on exactly the
  sites that apply consent by reloading.)

### Phase labelling

- **Requests**: at each phase boundary the run reads the page's resource
  URLs; a phase's requests are the URLs first seen during it. When a
  same-URL reload replaced the document, all its URLs count for the
  current phase. (Planning call: URL diffs survive reloads, where
  `performance.now()` markers do not.)
- **Cookies**: cookies are snapshots, so read them (CookieManager, as now)
  just before each action and at the end of each phase.
- **Detections**: a detection gets the **set of phases in which it was
  active** (sent a request, or had a cookie present in that phase's
  snapshot), plus its first phase. Detections with only page-source
  evidence get no phase and are listed as "in page source".
- **"Loaded although you refused"** means *active* after a confirmed
  reject, not *first appeared* after it: a tracker that loaded before the
  choice and keeps sending requests after the reject counts, and so does a
  tracking cookie that survives the reject. (Decided from the goal: "does
  the site respect a refusal". The Privacy tab still groups each tracker
  under its first phase, with a "kept running after you refused" tag.)
- Stored on `PageInspection` as `Observed<ConsentRun>` (steps, per-phase
  request URLs and cookie names, outcome, tool, alreadyAnswered), not on
  `BrowserSnapshot`, which is re-collected during a load. Under *Leave
  alone* it holds the read-only probe. Trackers per phase are derived.

### What the user sees

- **Privacy tab**: when a consent run happened, a "Cookie banner" card at
  the top: tool, what was done, confirmed or not. Tracker list grouped by
  phase: *Before you chose* · *Loaded although you refused* (red) · *After
  you accepted*. Without a run, the tab looks as today.
- **Findings** (key findings in the report): "N trackers load before any
  consent", "N trackers load although consent was refused" (high
  severity, only when the reject was confirmed), "Banner could not be
  answered", "Consent was already given earlier".
- **Export**: phase per detection, request and cookie in the JSON; the HTML
  report shows the same grouping.
- **Batch summary** facts (CSV columns, JSON, HTML): `consentAction`,
  `consentMethod`, `consentConfirmed`, `trackersBeforeConsent`,
  `trackersAfterReject`, `trackersAfterAccept`, plus name lists for each.
  `consentTool` already exists.

### Settings and batch

- New setting next to "Always clean cookies", stored in shared_preferences.
- Manual loads: the consent step runs on loads the user starts (URL bar,
  history, refresh, shared links), not on link clicks, back/forward or
  in-page navigation. (Design call: a link click is browsing, not a new
  inspection.)
- **Manual loads start clean** (user's decision): when the setting is
  *Accept*, *Reject* or *Compare*, the site's data is cleared before a
  user-started load, using the same per-site clearing as batch and the
  "clear site data" action (`_urlsToClear`, including consent-wall hosts
  the page went through). This signs the user out of that site in the
  in-app browser; the setting's description says so. *Leave alone* clears
  nothing.
- Batch option on the batch screen with the same four values, default
  *Compare*. Batch keeps clearing site data before each site (required for a
  real "before").
- Applies to page loads in the in-app browser only, not to the Fresh load
  measurement (that stays a cold, unanswered load).

## Constraints

- `flutter_inappwebview`: injected scripts and frame access differ per
  platform; keep the injected script small and self-contained, and degrade
  to "not handled" rather than failing the inspection.
- No `print()`; failures become `Failed`/`Unavailable` observations.
- Changelog entry under Unreleased → New.

## Testing

- Unit: phase assignment from markers + resource start times; cookie
  snapshot diffing; detection phase = earliest evidence; button-text
  matcher (accept/reject lists, no substring false positives); summary
  facts; batch runner with a fake `BatchTarget` covering compare, accept
  only, not handled, and already answered.
- Manual: info.gouv.fr (tarteaucitron), a OneTrust site, a Didomi site, a
  Cookiebot site, a Sourcepoint site (expect "not handled" if frames are
  unreachable).

## Left to the builder

- Exact JS for each tool's API (verify against the live tool, the names
  above are a starting point).
- Where the consent step sits in `HtmlService` vs. the batch runner, as
  long as manual loads and batch share it.
- The "dialog looks like a consent banner" heuristic details.
