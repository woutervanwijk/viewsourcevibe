# Changelog

All notable, user-facing changes to PageSleuth (formerly View Source Vibe) are documented here.

## Unreleased

## 2.1.0

### New
- **Renamed to PageSleuth** (formerly View Source Vibe). Bundle IDs and the `viewsourcevibe://` URL scheme are unchanged, so existing installs update in place.
- **Structure** tab (web pages in the browser): a wireframe of the rendered page in page proportions, coloured by owner (page, own frame, third party, advertising, social) or by element kind, with the heading outline, drawn over a full-page screenshot. Tap a box for its size, owner, source line and DOM subtree.
- **Permissions** tab: features the page declares (`Permissions-Policy`), delegates to embedded frames, and requests (camera, microphone, location; always denied and recorded), plus what it stores (IndexedDB, Cache Storage, service workers, quota).
- **Privacy** tab: suspicious techniques — fingerprinting calls (measured in the fresh load only), identifiers shared with other parties, CNAME cloaking and third-party scripts without SRI.
- **Key findings** summary at the top of the exported report.
- **Batch mode**: paste a list of sites to inspect them one by one and get one zip with an HTML, CSV and JSON summary.
- **Cookie banners**: PageSleuth can accept, reject, or reject then accept cookie banners after a page loads, and shows which trackers load before you choose, despite a refusal, and after accepting — also per site in batch mode.

### Improved
- **Privacy** tab: the Social & Widgets section explains that embedded posts, videos and share buttons track you too, even when you never click them.
- More accurate page weight and resource types (document size from the browser, no cross-host size guesses, fonts and media in their own buckets), "same site" based on the Public Suffix List, and detection confidence shown as High/Medium/Low.
- Settings → Behavior: **Scroll page once** (replaces "Load lazy content", now on by default) runs only while the Size or Structure tab is open and also captures the full-page screenshot.
- Hardened page instrumentation (isolated script world on iOS/macOS, scripts blocked in the Reader view); PRIVACY.md lists every third party the app contacts.

### Fixed
- Redirect loop on cookie walls (e.g. nu.nl, ad.nl).
- Source view in dark mode: plain text and tag brackets were drawn near-black and hard to read.
- Settings: the Cookie banners dropdown now sits below its description, so its long labels no longer squeeze the text.

## 2.0.0

### New
- **Redesigned UI, icon**
- **Central data point**: one reactive store per page load holding the browser, server and file results (with a generation, so stale results are dropped).
- **Reader** tab (HTML pages): renders the page as a clean article using Readability.js, extracted from the live browser view when available. Links in the article open in the Browser tab.
- **Size** tab: "Fresh load" measurement — reloads the page with an empty cache on a phone-sized viewport and shows both loads side by side, each with its own verdict. Third-party iframes are labelled.
- Settings → Behavior: **Load lazy content** (off by default) scrolls the page once after it loads — and back to the top — so lazy images and embeds are actually fetched and measured; a banner above the Browser tab shows while this happens. Plus **Disable browser cache** and **Always clean cookies**.
- Settings → Behavior: **Low resource mode** (off by default) for older devices. The Browser and Reader tabs each run their own WebView, and both stay alive at once; in this mode the WebView of a hidden tab is paused (and its media stopped) until its tab is selected again, media in the Browser tab only plays after a tap, Android marks hidden pages as waived renderer priority so the system can reclaim their memory, and both WebViews are suspended while the app is in the background.

### Improved
- **Size** tab: download size first (Lighthouse-style total byte weight), cache hits counted, and resources that load late (lazy content, ads after scrolling) included. While "Load lazy content" is off, a note explains that totals may be underestimated because lazy resources were never fetched.
- Keyboard shortcuts (Cmd/Ctrl+L focuses the location bar, Cmd/Ctrl+arrow keys switch tabs) and mouse-wheel tab switching on desktop.
- About screen: the Key Features list matches the app.

### Fixed
- Request Timeline no longer crashes ("Invalid argument(s)") on pages whose last requests start at the very end of the timeline.
- UI jank while loading and rendering pages.
- Startup: ink-splash errors in the URL history list.
- SVG icons missing their viewport.

## 1.2.0

### New
- **Sovereignty** tab: weighted digital sovereignty score — which country the site and its services are hosted in, and who sees your visit.
- **Privacy** tab: which trackers and services see your visit, now also trackers only present in the page source.
- **Size** tab: page weight per asset (images, scripts, stylesheets, …) with file-type filters, thumbnails and service logos.
- **Media** tab: separate multi-column overviews of fonts (including Adobe Fonts) and inline images.
- Logos of detected trackers and services are now shown throughout the app.
- A notice under the analysis tabs that the results are an indication only.

### Improved
- URL history now deduplicates entries like a browser does.
- Settings: cleaner tiles and a compact theme mode picker.
- DOM Tree is hidden for non-HTML files; the file type is detected from the file extension.
- Better detection of structured data (schema.org) in Metadata.
- Android: sharing files from shared storage (/sdcard) now works.

### Fixed
- The Browser tab now only loads when first selected if "Always use Browser" is off.
- iOS: correct asset sizes in the Size tab for images resized via URL parameters.

### Security
- Strict TLS by default; for a deviating certificate you are asked per session whether to trust it.
- Deep links can no longer read local files.
- Several further security fixes (including XSS in the RSS view).
