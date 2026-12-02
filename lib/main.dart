import 'package:view_source_vibe/services/batch_runner.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:view_source_vibe/models/inspection/file_snapshot.dart';
import 'package:view_source_vibe/services/collectors/file_loader.dart';
import 'package:view_source_vibe/screens/home_screen.dart';
import 'package:view_source_vibe/services/html_service.dart';
import 'package:view_source_vibe/services/reader_service.dart';
import 'package:view_source_vibe/services/inspection_store.dart';
import 'package:view_source_vibe/models/settings.dart';
import 'package:view_source_vibe/services/file_system_service.dart';
import 'package:view_source_vibe/services/app_state_service.dart';
import 'package:view_source_vibe/widgets/shared_content_wrapper.dart';
import 'package:view_source_vibe/widgets/url_input.dart';
import 'package:app_links/app_links.dart';
import 'package:view_source_vibe/services/url_history_service.dart';
import 'package:universal_io/io.dart';
import 'package:view_source_vibe/services/unified_sharing_service.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Sets up URL scheme handling for deep linking
Future<void> setupUrlHandling(
  HtmlService htmlService, {
  bool handleInitialLink = true,
}) async {
  try {
    // Initialize AppLinks
    final appLinks = AppLinks();

    if (handleInitialLink) {
      // Handle initial link when app is launched
      debugPrint('setupUrlHandling: Checking for initial app link...');
      final initialUri = await appLinks.getInitialLink();
      debugPrint('setupUrlHandling: Initial URI result: $initialUri');
      if (initialUri != null) {
        await handleDeepLink(initialUri, htmlService);
      } else {
        debugPrint('setupUrlHandling: No initial URI found');
      }
    }

    // Listen for link changes while app is running
    appLinks.uriLinkStream.listen((Uri? uri) {
      debugPrint('setupUrlHandling: Received URI from stream: $uri');
      if (uri != null) {
        handleDeepLink(uri, htmlService);
      }
    }, onError: (err) {
      debugPrint('Error in URI stream: $err');
    });

    // The subscription is kept alive by the appLinks object
  } catch (e) {
    debugPrint('Error setting up URL handling: $e');
  }
}

/// Handles deep links from URL schemes
@visibleForTesting
Future<void> handleDeepLink(Uri uri, HtmlService htmlService) async {
  // Don't handle deep links while a share dialog is showing — prevents double loading
  if (UnifiedSharingService.isShowingShareDialog) {
    debugPrint('Skipping deep link while share dialog is visible: $uri');
    return;
  }
  debugPrint('Handling deep link: $uri');

  // Handle viewsourcevibe://open?url=... scheme
  if (uri.scheme == 'viewsourcevibe' && uri.host == 'open') {
    final url = uri.queryParameters['url'];
    if (url != null && url.isNotEmpty) {
      debugPrint('Opening URL from deep link: $url');
      try {
        await htmlService.loadFromUrl(url, switchToTab: HtmlService.browserTab);
      } catch (e) {
        debugPrint('Error loading URL from deep link: $e');
      }
    }
  }
  // Handle viewsourcevibe://text?content=... scheme
  else if (uri.scheme == 'viewsourcevibe' && uri.host == 'text') {
    final content = uri.queryParameters['content'];
    if (content != null && content.isNotEmpty) {
      // Text that is entirely one URL is a shared link, not content: open
      // it as a URL. The iOS share extension routes link-only shares (e.g.
      // from apps that provide the URL as plain text) through this scheme.
      final url = UnifiedSharingService.urlFromSharedText(content);
      if (url != null) {
        debugPrint('Opening URL from deep-linked text: $url');
        try {
          await htmlService.loadFromUrl(url,
              switchToTab: HtmlService.browserTab);
        } catch (e) {
          debugPrint('Error loading URL from deep link: $e');
        }
        return;
      }
      debugPrint('Opening text content from deep link: $content');
      try {
        final htmlFile =
            FileLoader.fromText(content, origin: FileOrigin.deepLink, name: '')
                .toHtmlFile();
        await htmlService.loadFile(htmlFile,
            switchToTab: HtmlService.viewerTab);
      } catch (e) {
        debugPrint('Error loading text from deep link: $e');
      }
    }
  }
  // Handle viewsourcevibe://file?path=... scheme
  else if (uri.scheme == 'viewsourcevibe' && uri.host == 'file') {
    if (_isDesktopPlatform) {
      debugPrint('Ignoring file deep link on desktop: $uri');
      return;
    }

    final filePath = uri.queryParameters['path'];
    if (filePath != null && filePath.isNotEmpty) {
      debugPrint('Opening file from deep link: $filePath');
      try {
        // Security: FileLoader enforces the app-directories sandbox (a deep
        // link is triggerable by any app or web page).
        // Refusals/missing files come back as a visible error file.
        final snapshot = await FileLoader.fromDeepLinkPath(filePath);
        await htmlService.loadFile(snapshot.toHtmlFile(),
            switchToTab: HtmlService.viewerTab, snapshot: snapshot);
      } catch (e) {
        debugPrint('Error loading file from deep link: $e');
      }
    }
  }
  // Handle content:// URIs (Android content provider)
  else if (uri.scheme == 'content') {
    debugPrint('Opening content URI: ${uri.toString()}');
    try {
      // Content URIs should be handled by the Android native code
      // This typically happens when files are shared from Google Docs, etc.
      // The Android code should have already processed this and provided file content
      // If we get here, it means the Android code didn't handle it properly
      debugPrint('Content URI not handled by Android: ${uri.toString()}');

      // Fallback: try to load it as a file if possible
      // This is a last resort and may not work for all content URIs
      final errorContent =
          uri.toString().contains('com.google.android.apps.docs')
              ? (uri.toString().contains('storage') ||
                      uri.toString().contains('enc%3Dencoded')
                  ? '''Google Drive File Could Not Be Loaded

This file was shared from Google Drive using a content URI:

${uri.toString()}

Google Drive uses security measures that may prevent direct file access. Here's how to share this file:

📱 Google Drive Sharing Guide:

1. Open Google Drive app
2. Find and open the file
3. Tap the three-dot menu (⋮) in the top-right corner
4. Select "Download" to save the file to your device
5. Then share the downloaded file from your file manager

Alternative methods:
- Use "Share link" to create a shareable web link
- Use "Send a copy" to email the file
- Use "Open with" and choose this app to open directly
- Use "Make available offline" then share the local copy

💡 Tip: Google Drive files shared directly may not be accessible due to Google's security policies. Download first, then share!

🔧 Advanced Option:
If you're sharing from Google Drive:
1. Long-press the file
2. Tap "Share"
3. Choose "Save to Files" or "Download"
4. Then share the downloaded file

If you continue to have issues, try using a different file manager app to share the file.'''
                  : '''Google Docs File Could Not Be Loaded

This file was shared from Google Docs using an encrypted content URI:

${uri.toString()}

Google Docs uses special security measures that prevent direct file access. Here's how to share this file:

📱 Google Docs Sharing Guide:

1. Open the file in Google Docs
2. Tap the three-dot menu (⋮) in the top-right corner
3. Select "Share & export"
4. Choose "Save as" to download the file to your device
5. Then share the downloaded file from your file manager

Alternative methods:
- Use "Copy to" to save to Google Drive, then share from Drive
- Use "Send a copy" to email the file to yourself
- Use "Print" and save as PDF, then share the PDF

💡 Tip: Google Docs files shared directly may not be accessible due to Google's security policies. Always save a copy first!''')
              : '''Content File Could Not Be Loaded

This file was shared from an Android app using a content URI:

${uri.toString()}

The Android sharing handler should have processed this file and extracted its content, but this failed. Possible reasons:

1. The file is protected by Android security restrictions
2. The sharing app doesn't provide proper file access permissions
3. The file format is not supported
4. The file is too large or corrupted

Try these solutions:
- Open the file in the original app and use "Share as text" instead
- Save the file to your device storage first, then share it
- Use a different app to share the file
- Contact the app developer for support''';

      final htmlFile = FileLoader.fromText(errorContent,
              origin: FileOrigin.deepLink,
              name: 'Content File Error',
              path: uri.toString(),
              isError: true)
          .toHtmlFile();
      await htmlService.loadFile(htmlFile, switchToTab: HtmlService.viewerTab);
    } catch (e) {
      debugPrint('Error loading content URI: $e');
    }
  }
  // Handle http/https URLs directly
  else if (uri.scheme == 'http' || uri.scheme == 'https') {
    debugPrint('Opening web URL: ${uri.toString()}');
    try {
      await htmlService.loadFromUrl(uri.toString(),
          switchToTab: HtmlService.browserTab);
    } catch (e) {
      debugPrint('Error loading web URL: $e');
    }
  }
}

bool get _isDesktopPlatform {
  if (kIsWeb) return false;
  return Platform.isMacOS || Platform.isWindows || Platform.isLinux;
}

void main() async {
  // Release builds log nothing.
  if (kReleaseMode) debugPrint = (String? message, {int? wrapWidth}) {};

  // Initialize Flutter binding before any async operations
  WidgetsFlutterBinding.ensureInitialized();

  // Third-party data shipped in the app: shown on the licenses page.
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle
        .loadString('assets/licenses/open-cookie-database-LICENSE.txt');
    yield LicenseEntryWithLineBreaks(
      ['Open Cookie Database'],
      'Cookie names, categories and platforms (lib/utils/cookie_db.g.dart) '
      'are derived from the Open Cookie Database by Jack Kwakman and '
      'contributors, https://github.com/jkwakman/Open-Cookie-Database. '
      'Changes: converted to Dart source, categories mapped to this '
      "app's categories, entries added and overridden.\n\n$text",
    );
  });

  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle
        .loadString('assets/licenses/public-suffix-list-LICENSE.txt');
    yield LicenseEntryWithLineBreaks(
      ['Public Suffix List'],
      'The same-site rules (lib/utils/public_suffix.g.dart) are derived from '
      'the Public Suffix List, https://publicsuffix.org/. Changes: converted '
      'to Dart source.\n\n$text',
    );
  });

  // Disable InAppWebView debug logging
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
    PlatformInAppWebViewController.debugLoggingSettings.enabled = false;
  }

  final inspectionStore = InspectionStore();
  final htmlService = HtmlService(store: inspectionStore);
  final readerService = ReaderService(htmlService);
  htmlService.setReaderService(readerService);
  final appSettings = AppSettings();
  final fileSystemService = FileSystemService();
  final appStateService = await AppStateService.create();
  final urlHistoryService = await UrlHistoryService.create();

  // Add app lifecycle observer to save state when app goes to background
  final appLifecycleObserver =
      AppLifecycleObserver(htmlService, appStateService);
  WidgetsBinding.instance.addObserver(appLifecycleObserver);

  // Link services for auto-save and history
  htmlService.setAppStateService(appStateService);
  htmlService.setAppSettings(appSettings);
  htmlService.setUrlHistoryService(urlHistoryService);

  // Initialize settings persistence
  await appSettings.initialize();

  // Initialize file system service
  try {
    await fileSystemService.initialize();
  } catch (e) {
    debugPrint('❌ Error initializing FileSystemService: $e');
    // Continue even if file system initialization fails
  }

  // Setup system dark mode listener
  final platformDispatcher = WidgetsBinding.instance.platformDispatcher;
  final systemBrightness = platformDispatcher.platformBrightness;

  // Set initial dark mode based on system (only if in system mode)
  if (appSettings.themeMode == ThemeModeOption.system) {
    debugPrint('Theme mode is system, setting initial dark mode');
    appSettings.darkMode = systemBrightness == Brightness.dark;
  } else {
    debugPrint(
        'Theme mode is ${appSettings.themeMode}, not setting initial dark mode');
  }

  // Listen for system brightness changes
  platformDispatcher.onPlatformBrightnessChanged = () {
    final newBrightness = platformDispatcher.platformBrightness;
    final newDarkMode = newBrightness == Brightness.dark;

    // debugPrint('System brightness changed to: $newBrightness');

    if (appSettings.darkMode != newDarkMode) {
      debugPrint('Updating app dark mode to: $newDarkMode');
      appSettings.darkMode = newDarkMode;
    }
  };

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: inspectionStore),
        ChangeNotifierProvider.value(value: htmlService),
        ChangeNotifierProvider<BatchRunner>(
            create: (_) => BatchRunner(HtmlServiceBatchTarget(htmlService))),
        ChangeNotifierProvider.value(value: readerService),
        ChangeNotifierProvider.value(value: appSettings),
        ChangeNotifierProvider.value(value: appStateService),
        ChangeNotifierProvider.value(value: urlHistoryService),
        Provider<FileSystemService>(create: (_) => fileSystemService),
      ],
      child: const MyApp(),
    ),
  );

  // Perform non-essential initialization after the app has started
  // This reduces the time the user spends on the splash screen
  // Delay until after the first frame to ensure services are initialized
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _performDelayedInitialization(
        htmlService, appStateService, urlHistoryService);
  });
}

/// Performs non-essential asynchronous operations after app startup
Future<void> _performDelayedInitialization(
    HtmlService htmlService,
    AppStateService appStateService,
    UrlHistoryService urlHistoryService) async {
  // Determine if we should restore state or handle a deep link
  // Deep link should always take precedence over session restoration
  Uri? initialUri;
  try {
    final appLinks = AppLinks();
    // Removed timeout to ensure deep links always work
    debugPrint(
        '_performDelayedInitialization: Checking for initial app link...');
    initialUri = await appLinks.getInitialLink();
    if (initialUri != null) {
      debugPrint('🚀 App started with deep link: $initialUri');
    } else {
      debugPrint('_performDelayedInitialization: No initial URI found');
    }
  } catch (e) {
    debugPrint('⚠️ Error checking initial app link: $e');
  }

  // Restore session if no deep link
  if (initialUri != null) {
    await handleDeepLink(initialUri, htmlService);
    // After deep link, also setup the stream for future links
    setupUrlHandling(htmlService, handleInitialLink: false);
  } else {
    // Check for pending shared content (Android/iOS Share Sheet)
    bool hasSharedContent = false;
    try {
      hasSharedContent = await UnifiedSharingService.hasPendingSharedContent(
          htmlService: htmlService);
      if (hasSharedContent) {
        debugPrint(
            '🚀 Pending shared content detected, handling directly from cold start');
      }
    } catch (e) {
      debugPrint('⚠️ Error checking for shared content: $e');
    }

    // If there's shared content, handle it directly here (doesn't rely on
    // SharedContentWrapper timing, which can race with this function on cold start)
    if (hasSharedContent) {
      try {
        final handled =
            await UnifiedSharingService.handlePendingSharedContent(htmlService);
        debugPrint(handled
            ? '✅ Cold start shared content handled successfully'
            : '⚠️ Cold start shared content not handled (empty or context unavailable)');
      } catch (e) {
        debugPrint('⚠️ Error handling shared content on cold start: $e');
      }
    }

    // No deep link and no shared content, restore previous session
    if (!hasSharedContent) {
      try {
        final savedState = appStateService.loadAppState();
        if (savedState != null) {
          debugPrint('🔄 Restoring app state from previous session');

          // Restore the file/URL if available

          // Priority 1: Restore pending URL if one was loading when app closed
          if (savedState.pendingUrl != null &&
              savedState.pendingUrl!.isNotEmpty) {
            try {
              htmlService
                  .loadFromUrl(savedState.pendingUrl!,
                      switchToTab: HtmlService.browserTab,
                      // A restored session is not a new inspection.
                      consentMode: ConsentMode.leaveAlone)
                  .catchError((e) {
                debugPrint('❌ Failed to restore pending URL async: $e');
              });
            } catch (e) {
              debugPrint('❌ Failed to restore pending URL: $e');
            }
          }
          // Priority 2: Restore previous file/URL
          else if (savedState.filePath != null &&
              savedState.filePath!.isNotEmpty) {
            if (savedState.isUrl == true) {
              // It's a URL
              try {
                debugPrint('🌐 Restoring URL: ${savedState.filePath}');
                htmlService
                    .loadFromUrl(savedState.filePath!,
                        switchToTab: HtmlService.browserTab,
                        // A restored session is not a new inspection.
                        consentMode: ConsentMode.leaveAlone)
                    .catchError((e) {
                  debugPrint('❌ Failed to restore URL async: $e');
                });
              } catch (e) {
                debugPrint('❌ Failed to restore URL: $e');
              }
            } else {
              // It's a local file
              try {
                final file = File(savedState.filePath!);
                if (await file.exists()) {
                  debugPrint('📁 Restoring file: ${savedState.filePath}');
                  // Own saved state: trusted, so no sandbox check.
                  final snapshot = await FileLoader.fromPath(
                      savedState.filePath!,
                      origin: FileOrigin.restore,
                      enforceSandbox: false);
                  final htmlFile = snapshot
                      .toHtmlFile()
                      .copyWith(name: savedState.fileName ?? snapshot.name);
                  await htmlService.loadFile(htmlFile,
                      switchToTab: HtmlService.viewerTab, snapshot: snapshot);
                } else {
                  debugPrint(
                      '❌ Restored file no longer exists: ${savedState.filePath}');
                }
              } catch (e) {
                debugPrint('❌ Failed to restore file: $e');
              }
            }
          }

          // Restore input text if available (overrides URL bar but doesn't trigger load)
          if (savedState.inputText != null) {
            htmlService.currentInputText = savedState.inputText;
            debugPrint('✏️ Restored input text: ${savedState.inputText}');
          }

          // Restore content type if available (must be done after loadFile/loadFromUrl)
          if (savedState.contentType != null &&
              savedState.contentType!.isNotEmpty) {
            htmlService.selectedContentType = savedState.contentType;
            debugPrint('🎨 Restored content type: ${savedState.contentType}');
          }

          // Restore scroll positions
          if (savedState.scrollPosition != null ||
              savedState.horizontalScrollPosition != null) {
            // Need to wait for next frame since scroll controllers need to be attached
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (savedState.scrollPosition != null) {
                htmlService.restoreScrollPosition(savedState.scrollPosition);
              }
              if (savedState.horizontalScrollPosition != null) {
                htmlService.restoreHorizontalScrollPosition(
                    savedState.horizontalScrollPosition);
              }
              debugPrint('📜 Restored scroll positions');
            });
          }
        } else {
          debugPrint('ℹ️ No saved state found to restore');
        }
      } catch (e) {
        debugPrint('❌ Error during session restoration: $e');
      }
    }

    // Still setup URL handling for future links even if no initial link was found
    setupUrlHandling(htmlService, handleInitialLink: false);
  }
}

class _ThemeState {
  final ThemeModeOption themeMode;
  final bool darkMode;

  _ThemeState({required this.themeMode, required this.darkMode});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _ThemeState &&
          themeMode == other.themeMode &&
          darkMode == other.darkMode;

  @override
  int get hashCode => themeMode.hashCode ^ darkMode.hashCode;
}

class MyApp extends StatefulWidget {
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  const MyApp({super.key});

  @override
  State<MyApp> createState() => MyAppState();
}

class MyAppState extends State<MyApp> {
  @override
  void initState() {
    super.initState();
    // Browser-style shortcuts, handled before any focused field (the
    // location bar, the find panel, the editor) can consume the keys.
    FocusManager.instance.addEarlyKeyEventHandler(_handleShortcut);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleShortcut);
    super.dispose();
  }

  /// Cmd+L (macOS) / Ctrl+L (Windows, Linux) focuses the location bar;
  /// Cmd/Ctrl+ArrowLeft/ArrowRight move through the tabs.
  KeyEventResult _handleShortcut(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    final cmdOrCtrl = pressed.contains(LogicalKeyboardKey.metaLeft) ||
        pressed.contains(LogicalKeyboardKey.metaRight) ||
        pressed.contains(LogicalKeyboardKey.controlLeft) ||
        pressed.contains(LogicalKeyboardKey.controlRight);
    if (!cmdOrCtrl) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.keyL:
        urlInputKey.currentState?.focusLocationBar();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
        homeScreenKey.currentState?.switchTab(-1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        homeScreenKey.currentState?.switchTab(1);
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Only rebuild MaterialApp when theme-relevant settings change
    return Selector<AppSettings, _ThemeState>(
      selector: (context, settings) => _ThemeState(
        themeMode: settings.themeMode,
        darkMode: settings.darkMode,
      ),
      builder: (context, themeState, child) {
        // Determine the effective theme mode
        final bool isDark = themeState.themeMode == ThemeModeOption.system
            ? themeState.darkMode
            : themeState.themeMode == ThemeModeOption.dark;

        return MaterialApp(
          navigatorKey: MyApp.navigatorKey,
          title: 'PageSleuth',
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.blue,
              brightness: Brightness.light,
            ),
            useMaterial3: true,
            appBarTheme: const AppBarTheme(
              centerTitle: true,
              elevation: 0,
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.white,
            ),
          ),
          darkTheme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.blue,
              brightness: Brightness.dark,
            ),
            useMaterial3: true,
            appBarTheme: const AppBarTheme(
              centerTitle: true,
              elevation: 0,
              backgroundColor: Color(0xFF1E1E1E),
              surfaceTintColor: Color(0xFF1E1E1E),
            ),
          ),
          themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
          // Use the child parameter to preserve the inner tree across theme changes
          home: child,
          debugShowCheckedModeBanner: false,
        );
      },
      // This child is created once and reused even when MaterialApp rebuilds
      child: SharedContentWrapper(child: HomeScreen(key: homeScreenKey)),
    );
  }
}

class AppLifecycleObserver with WidgetsBindingObserver {
  final HtmlService htmlService;
  final AppStateService appStateService;

  AppLifecycleObserver(this.htmlService, this.appStateService);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      // App is going to background or being closed - save state
      debugPrint('📱 App going to background, saving state...');
      htmlService.saveCurrentState(appStateService);
      // Low-resource mode: suspend both WebViews while backgrounded.
      htmlService.suspendWebViewsForBackground();
    } else if (state == AppLifecycleState.resumed) {
      htmlService.resumeWebViews();
    }
  }
}
