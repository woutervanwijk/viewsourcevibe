# PageSleuth
*/peɪdʒ.sluːθ/*

*Versatile Web Page Explorer*

Renamed from View Source Vibe, because viewing the source of a webpage is sooooo early 2026!! Just use PageSleuth to easily see how a webpage is built, without looking at the source. Easily view the trackers of the page. The technologies used to built it. How sovereign it is (hosted in the own region or not). Security. Media. Metadata, page size, cookies. You name it! Also included: source code viewer and DOM Tree.


In a nice user interface you can easily view:
- Page Metadata like title, description, colors, thumbnail, icon, Open Graph
- (AD)Trackers and Privacy problems
- Sovereignty aspects (what is hosted where)
- Tech Stack
- Used (external) Services
- Page Weight
- Cookies
- Fonts & Images
- Timeline for loading
- Non-browser probe (curl)
- Http Headers
- Robots.txt
- Security Score
- Permissions (what the page may use, hands to frames and stores on your device)
- DOM Tree
- Plain Html

| iOS | Android |
|-----|---------|
| ![iOS Mobile](assets/store%20screenshots/ios-iphone-6.9/01-page.png) | ![Android Tablet](assets/store%20screenshots/android-pixel-tablet/06-sovereignty.png) |


This started as an experiment with Vibe coding (literally with Mistral Vibe). Vibe coding really suits me, because I mostly want the results of a good app, not the coding itself. I used Flutter because I know it already (we coded the Fiper.net app in it). I began with a simple View Source app, and gradually added more and more features, using Vibe and later also Gemini, Claude to help me with the implementation.

- Coded myself the minumum possible
- Kept the prompts broad, by purpose. To see how good it is. (It's good! in a lot of ways)
- Logs/prompts in the repo
- Tested a lot to make sure it really works well

Get it on the Play Store: 
https://play.google.com/store/apps/details?id=info.wouter.sourceviewer

Or the App Store:
https://apps.apple.com/us/app/view-source-vibe/id6759335719

Or download a macOS or Windows build from [GitHub Releases](https://github.com/woutervanwijk/pagesleuth/releases).

===

# This is what Vibe wrote itself: 

**Web Page Explorer — source, tech stack, trackers and hosting, on any device**

PageSleuth lets you explore any web page or local file: read its source, walk its DOM, and see what it's built with, who it talks to and where it's hosted. Built with Flutter, it brings a desktop-class inspection experience to your phone, tablet and desktop.

[![Flutter](https://img.shields.io/badge/Built%20with-Flutter-blue)](https://flutter.dev)
[![Platform](https://img.shields.io/badge/Platform-iOS%20%7C%20Android%20%7C%20macOS%20%7C%20Windows-green)](https://flutter.dev/multi-platform)
[![License](https://img.shields.io/badge/License-MIT-yellow)](LICENSE)

## ✨ Key features

Each page opens into a set of tabs:

- **📱 Read**
  - **Source:** HTML, CSS, JS, XML and JSON with syntax highlighting, search, word wrap and line numbers.
  - **Structure:** A wireframe of the rendered page, coloured by who owns each box (page, own frames, third parties, ads), with the heading outline.
  - **DOM Tree:** Navigate the document structure.
  - **Browser:** Built-in browser with tabs ("Surf & View Source"), plus Reader Mode and RSS/Atom feed support.

- **🔍 Understand**
  - **Metadata:** Meta tags and social share previews (OpenGraph, Twitter Cards).
  - **Services:** Detected CMS, frameworks, libraries and third-party services, with the evidence behind each detection (jumps to the source line).
  - **Media:** Images, videos and fonts (including Adobe Fonts) used by the page.

- **🛡️ Privacy & Sovereignty**
  - **Privacy:** Which trackers and other services see your visit.
  - **Sovereignty:** Where the page and its services are hosted and under which country's law they fall.
  - **Cookies:** Cookies set by the page.

> **Note on HTTP:** the app can open plain `http://` sites on purpose (inspecting non-HTTPS sources is core functionality). HTTPS connections are always strictly TLS-validated; an invalid certificate requires an explicit per-session confirmation from you. See [PRIVACY.md](PRIVACY.md).

- **📡 Network**
  - **Timeline:** The request timeline of the page load.
  - **Probe & Headers:** HTTP details and response headers.
  - **Security:** Security headers and TLS details.
  - **Permissions:** Permissions policy, access handed to embedded frames, denied permission requests and site storage.

- **🛠️ Everything else**
  - **Bundles:** Save and organize favorite sites and snippets.
  - **Share:** Open any URL, file or text from other apps.
  - **Free, open source, no account, no analytics.**

> [!NOTE]
> **Indication only:** Detection of services, tech stacks, trackers, cookies and hosting is based on heuristics and may be incomplete or wrong.

## 🎯 Usage

1. **Enter a URL** or pick a local file to start.
2. **Browse** the web comfortably in the built-in browser.
3. **Switch Tabs** to explore Source, DOM, Services, Privacy, Sovereignty, Media or Network details.
4. **Share** content from other apps to "PageSleuth" for instant analysis.

## 🖥️ Desktop Releases

Tagged releases build desktop artifacts through GitHub Actions:

- **macOS:** signed, notarized, and stapled DMG for distribution outside the Mac App Store.
- **Windows:** installer built from the Flutter Windows release output.

To create a release build, push a version tag:

```bash
git tag v2.0.0
git push origin v2.0.0
```

The macOS notarization workflow requires these GitHub Actions secrets:

- `APPLE_CERTIFICATE_P12` - base64-encoded Developer ID Application `.p12`
- `APPLE_CERTIFICATE_PASSWORD` - password for the `.p12`
- `APPLE_ID` - Apple ID used for notarization
- `APPLE_PASSWORD` - app-specific password for that Apple ID
- `APPLE_TEAM_ID` - Apple Developer Team ID

## 🛠️ Building from Source

```bash
# Clone the repository
git clone https://github.com/woutervanwijk/pagesleuth.git
cd pagesleuth

# Install dependencies
flutter pub get

# Run the app
flutter run
```

## 📝 License

© 2026 Wouter van Wijk & Mistral Vibe & Gemini & Claude

Released under the MIT License (see [LICENSE](LICENSE)). Third-party data and
packages are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The name "PageSleuth" and the app icon are not covered by the MIT
License: you may fork and modify the code, but please don't publish a copy
under the same name or icon, or in a way that suggests it is the original app.

*PageSleuth - Your pocket web page explorer.* 🚀
