import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:view_source_vibe/models/html_file.dart';

import 'package:provider/provider.dart';
import 'package:view_source_vibe/models/settings.dart';
import 'package:view_source_vibe/services/collectors/collector_world.dart';
import 'package:view_source_vibe/services/collectors/frame_relay.dart';
import 'package:view_source_vibe/services/html_service.dart';
import 'package:view_source_vibe/services/navigation_policy.dart';
import 'package:view_source_vibe/services/permission_resources.dart';
import 'package:view_source_vibe/services/rss_template_service.dart';
import 'package:view_source_vibe/utils/low_resource_webview.dart';
import 'package:view_source_vibe/widgets/scroll_through_banner.dart';
import 'dart:io';
import 'dart:collection';

/// Whether a Content-Type names an RSS or Atom feed.
bool isFeedContentType(String? contentType) {
  final t = (contentType ?? '').toLowerCase();
  return t.contains('application/rss+xml') ||
      t.contains('application/atom+xml');
}

class BrowserView extends StatefulWidget {
  final HtmlFile? file;
  final Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers;

  const BrowserView({
    super.key,
    this.file,
    this.gestureRecognizers,
  });

  @override
  State<BrowserView> createState() => _BrowserViewState();
}

class _BrowserViewState extends State<BrowserView> {
  InAppWebViewController? _controller;
  String? _currentRssUrl;
  HtmlService? _htmlService; // cached to use safely in dispose()
  AppSettings? _appSettings;
  String? _lastSyncedUrl; // track last early-synced URL to avoid duplicates

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Cache the reference now while the element is still active.
    _htmlService = Provider.of<HtmlService>(context, listen: false);
    final s = Provider.of<AppSettings>(context, listen: false);
    if (!identical(_appSettings, s)) {
      _appSettings?.removeListener(_applyWebViewSettings);
      _appSettings = s;
      _appSettings?.addListener(_applyWebViewSettings);
    }
    _applyWebViewSettings();
  }

  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    // Use the cached reference — Provider.of is NOT safe here
    // because the widget's element is already deactivated.
    _appSettings?.removeListener(_applyWebViewSettings);
    _htmlService?.clearWebViewController();
    super.dispose();
  }

  /// Applies the live-adjustable WebView settings ("Disable browser cache",
  /// low-resource media/renderer policy) to the running WebView.
  void _applyWebViewSettings() {
    final s = _appSettings;
    final c = _controller;
    if (s == null || c == null) return;
    c
        .setSettings(
            settings: InAppWebViewSettings(
          cacheEnabled: !s.disableBrowserCache,
          cacheMode: s.disableBrowserCache
              ? CacheMode.LOAD_NO_CACHE
              : CacheMode.LOAD_DEFAULT,
          mediaPlaybackRequiresUserGesture: s.lowResourceMode,
          rendererPriorityPolicy: lowResourceRendererPriorityPolicy(s),
        ))
        .ignore();
  }

  @override
  void didUpdateWidget(BrowserView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file?.path != widget.file?.path ||
        oldWidget.file?.content != widget.file?.content) {
      if (_controller != null && widget.file?.path != null) {
        _controller!.getUrl().then((currentUrlUri) async {
          if (!mounted) return;
          final url = currentUrlUri.toString();

          final isRss = await RssTemplateService.isRssFeed(
              widget.file?.name ?? '', widget.file?.content ?? '');

          if (!mounted) return;

          final htmlService = Provider.of<HtmlService>(context, listen: false);
          if (!isRss &&
              browserAlreadyHas(
                  targetUrl: widget.file!.path,
                  issuedUrl: htmlService.browserLoadIssuedUrl,
                  currentUrl: url,
                  same: htmlService.areUrlsEqual)) {
            debugPrint(
                'didUpdateWidget: Skipping reload, WebView already on $url');
            return;
          }

          debugPrint(
              'didUpdateWidget: Reloading from $url to ${widget.file!.path}');
          _loadContentIfVisible();
        }).catchError((e) {
          debugPrint('didUpdateWidget: controller error (likely disposed): $e');
        });
      } else {
        _loadContentIfVisible();
      }
    }
  }

  void _loadContentIfVisible() {
    if (!mounted) return;
    final htmlService = Provider.of<HtmlService>(context, listen: false);
    // Load when the Browser tab is selected. A background load during
    // isWebViewLoading only applies to browser-first mode; with "Always use
    // Browser" off the browser must stay idle until its tab is selected.
    if (htmlService.activeTabIndex == htmlService.browserTabIndex ||
        (htmlService.isWebViewLoading && htmlService.useBrowserByDefault)) {
      _loadContent();
    }
  }

  Future<void> _loadContent() async {
    if (_controller == null || !mounted) return;

    final htmlService = Provider.of<HtmlService>(context, listen: false);
    String targetUrl = widget.file?.path ??
        htmlService.webViewLoadingUrl ??
        htmlService.currentInputText ??
        '';

    if (htmlService.webViewLoadingUrl != null) {
      targetUrl = htmlService.webViewLoadingUrl!;
      // The service already issued this load to the WebView controller; a
      // rebuild (file placeholder, tab switch) must not restart it, or the
      // page and its redirect chain are loaded again.
      final issued = htmlService.browserLoadIssuedUrl;
      if (issued != null && htmlService.areUrlsEqual(issued, targetUrl)) {
        return;
      }
    } else if (_currentRssUrl != null &&
        targetUrl == _currentRssUrl &&
        targetUrl.isNotEmpty) {
      return;
    }

    final currentUrlUri = await _controller!.getUrl();
    final currentUrl = currentUrlUri.toString();

    var isRssOrXml = await RssTemplateService.isRssFeed(
        widget.file?.name ?? '', widget.file?.content ?? '');

    // Robust check: if content inspection failed, use the server's
    // Content-Type from the store.
    if (!isRssOrXml && isFeedContentType(htmlService.serverContentType)) {
      debugPrint(
          'BrowserView: Detected RSS/Atom via Content-Type header: ${htmlService.serverContentType}');
      isRssOrXml = true;
    }

    if (isRssOrXml && (widget.file?.content.isNotEmpty ?? false)) {
      try {
        final html = await RssTemplateService.convertRssToHtml(
            widget.file!.content, targetUrl);
        if (html.isNotEmpty) {
          _controller!.loadData(data: html, baseUrl: WebUri(targetUrl));
        }
        _currentRssUrl = targetUrl;
      } catch (e, stackTrace) {
        debugPrint(
            'BrowserView: RSS conversion/loading failed: $e\n$stackTrace');
        // Fallback to loading raw content if RSS processing fails
        _currentRssUrl = null;
        if (widget.file?.content.isNotEmpty ?? false) {
          _controller!
              .loadData(data: widget.file!.content, baseUrl: WebUri(targetUrl));
        }
      }
    } else {
      _currentRssUrl = null;
      if (browserAlreadyHas(
          targetUrl: targetUrl,
          issuedUrl: htmlService.browserLoadIssuedUrl,
          currentUrl: currentUrl,
          same: htmlService.areUrlsEqual)) {
        return;
      }

      if (targetUrl.startsWith('http') && !targetUrl.contains('about:blank')) {
        await _controller!
            .loadUrl(urlRequest: URLRequest(url: WebUri(targetUrl)));
      } else if (widget.file?.content.isNotEmpty ?? false) {
        await _controller!.loadData(
            data: widget.file!.content,
            baseUrl: widget.file!.path.isNotEmpty
                ? WebUri(widget.file!.path)
                : null);
      } else {
        await _controller!.loadData(
            data: '<html><body></body></html>', baseUrl: WebUri(targetUrl));
      }
    }
  }

  int _loadStartSeq() =>
      Provider.of<HtmlService>(context, listen: false).loadStartSeq;

  /// Records a (denied) permission request for the page showing now. Never
  /// throws: the caller must always answer DENY.
  Future<void> _recordPermission(InAppWebViewController controller,
      int loadSeq, String origin, List<String> resources) async {
    try {
      final mainFrame = await controller.getUrl();
      if (!mounted) return;
      Provider.of<HtmlService>(context, listen: false)
          .onBrowserPermissionRequest(origin, resources,
              mainFrame == null ? null : Uri.tryParse(mainFrame.toString()),
              loadSeq: loadSeq);
    } catch (_) {
      // Recording is best effort.
    }
  }

  @override
  Widget build(BuildContext context) {
    final appSettings = context.watch<AppSettings>();
    final disableCache = appSettings.disableBrowserCache;
    final lowResource = appSettings.lowResourceMode;
    final webView = InAppWebView(
      gestureRecognizers: widget.gestureRecognizers,
      onWebContentProcessDidTerminate: (controller) {
        final htmlService = Provider.of<HtmlService>(context, listen: false);
        // Recovering a crashed view is not a new inspection.
        htmlService.reloadCurrentFile(consentMode: ConsentMode.leaveAlone);
        setState(() {});
      },
      initialSettings: InAppWebViewSettings(
        isInspectable: kDebugMode,
        preferredContentMode: UserPreferredContentMode.RECOMMENDED,
        // Low-resource mode: no autoplay — media only plays after a tap, so
        // hidden tabs don't burn CPU on video decoding.
        mediaPlaybackRequiresUserGesture: lowResource,
        allowFileAccess: false,
        allowFileAccessFromFileURLs: false,
        allowContentAccess: false,
        allowsInlineMediaPlayback: true,
        iframeAllowFullscreen: false,
        useHybridComposition: _shouldUseHybridComposition(),
        cacheEnabled: !disableCache,
        cacheMode:
            disableCache ? CacheMode.LOAD_NO_CACHE : CacheMode.LOAD_DEFAULT,
        rendererPriorityPolicy: lowResourceRendererPriorityPolicy(appSettings),
      ),
      initialUserScripts: UnmodifiableListView<UserScript>([
        // Resource observer, and the one-shot collector (__vsv_collect) that
        // HtmlService calls on every sync. Isolated world on iOS/macOS.
        collectorUserScript(defaultTargetPlatform),
      ]),
      onWebViewCreated: (controller) {
        _controller = controller;
        final htmlService = Provider.of<HtmlService>(context, listen: false);
        htmlService.activeWebViewController = controller;
        // The page reports resources that arrive later (lazy images, ads
        // after scrolling); the service collects them again.
        controller.addJavaScriptHandler(
            handlerName: 'vsvResources',
            callback: (_) => htmlService.onBrowserResourcesChanged());
        // The automatic scroll-through finished (page is back at the top).
        controller.addJavaScriptHandler(
            handlerName: 'vsvScrollThroughDone',
            callback: (_) => htmlService.onScrollThroughDone());
        // An iframe's resources, relayed into the top frame's collector.
        controller.addJavaScriptHandler(
            handlerName: 'vsvFrame',
            callback: (args) => relayFrameReport(controller, args));

        // Fix macOS background color crash
        if (!Platform.isMacOS) {
          // setBackgroundColor is not available/needed in the same way, usually handled by CSS or initial settings
          // InAppWebViewSettings has transparentBackground option if needed.
        }

        if (htmlService.activeTabIndex == htmlService.browserTabIndex ||
            (htmlService.isWebViewLoading && htmlService.useBrowserByDefault)) {
          _loadContent();
        }
      },
      // The app never grants a permission: deny, and record who asked.
      onPermissionRequest: (controller, request) async {
        // Answer at once; recording must not delay the page (or the answer).
        unawaited(_recordPermission(controller, _loadStartSeq(),
            request.origin.toString(),
            permissionResourceNames(request.resources)));
        return PermissionResponse(
            resources: request.resources,
            action: PermissionResponseAction.DENY);
      },
      onGeolocationPermissionsShowPrompt: (controller, origin) async {
        unawaited(_recordPermission(
            controller, _loadStartSeq(), origin, const ['geolocation']));
        return GeolocationPermissionShowPromptResponse(
            origin: origin, allow: false, retain: false);
      },
      onLoadStart: (controller, url) {
        _lastSyncedUrl = null;
        Provider.of<HtmlService>(context, listen: false).onBrowserLoadStart(
            url == null ? null : Uri.tryParse(url.toString()));
      },
      onLoadStop: (controller, url) async {
        if (mounted && url != null) {
          final urlString = url.toString();
          // Block data: and blob: URLs
          if (urlString.startsWith('data:') || urlString.startsWith('blob:')) {
            return;
          }

          final htmlService = Provider.of<HtmlService>(context, listen: false);
          if ((await controller.getUrl()).toString() != urlString) return;

          if (_currentRssUrl != null && urlString == _currentRssUrl) {
            if (htmlService.currentFile?.path != urlString) {
              htmlService.loadFromUrl(urlString,
                  consentMode: ConsentMode.leaveAlone);
            }
            return;
          }

          htmlService.syncWebViewState(urlString, isPartial: false);
          _lastSyncedUrl = urlString;
          htmlService.updateWebViewLoadingProgress(1.0);
        }
      },
      onUpdateVisitedHistory: (controller, url, isReload) {
        // SPA route changes (pushState) never reload the page: HtmlService
        // decides whether this is a new document.
        if (!mounted || url == null) return;
        Provider.of<HtmlService>(context, listen: false)
            .handleBrowserUrlChange(url.toString())
            .ignore();
      },
      onProgressChanged: (controller, progress) async {
        final htmlService = Provider.of<HtmlService>(context, listen: false);
        htmlService.updateWebViewLoadingProgress(progress / 100.0);

        // Early sync: trigger state update at 98% done to fill tabs faster
        // while the last bits of slow resources (analytics trackers etc) might still be loading.
        if (progress >= 98 && progress < 100 && _lastSyncedUrl == null) {
          final url = await controller.getUrl();
          final urlString = url?.toString();
          if (urlString != null && _lastSyncedUrl != urlString) {
            _lastSyncedUrl = urlString;
            htmlService.syncWebViewState(urlString, isPartial: true);
          }
        }
      },
      onReceivedError: (controller, request, error) {
        if (request.isForMainFrame ?? true) {
          final htmlService = Provider.of<HtmlService>(context, listen: false);
          htmlService.handleWebViewError(error.description);
        }
      },
      onReceivedHttpError: (controller, request, errorResponse) {
        if (request.isForMainFrame ?? true) {
          final htmlService = Provider.of<HtmlService>(context, listen: false);
          final status = errorResponse.statusCode;
          if (status != null) htmlService.onBrowserMainFrameHttpError(status);
          // Http errors mean we got a response like 404, we don't necessarily want to kill the view completely
          // but we should mark loading as done.
          htmlService.updateWebViewLoadingProgress(1.0);
        }
      },
      shouldOverrideUrlLoading: (controller, navigationAction) async {
        final uri = navigationAction.request.url!;
        final url = uri.toString();
        final htmlService = Provider.of<HtmlService>(context, listen: false);

        // webViewLoadingUrl is set while a load the app started is pending
        // and cleared once it completes.
        final isPendingLoad = htmlService.webViewLoadingUrl != null &&
            htmlService.areUrlsEqual(url, htmlService.webViewLoadingUrl!);
        final isCurrentFile = htmlService.currentFile != null &&
            htmlService.areUrlsEqual(url, htmlService.currentFile!.path);

        final decision = decideMainFrameNavigation(
          uri: uri,
          isMainFrame: navigationAction.isForMainFrame,
          isPendingLoad: isPendingLoad,
          isCurrentFile: isCurrentFile,
        );
        switch (decision) {
          case NavigationDecision.allow:
            return NavigationActionPolicy.ALLOW;
          case NavigationDecision.cancel:
            return NavigationActionPolicy.CANCEL;
          case NavigationDecision.allowAndNotify:
            // The browser makes this request itself (redirects, cookies and
            // POST bodies stay intact); the app only records it.
            htmlService.beginBrowserNavigation(url);
            return NavigationActionPolicy.ALLOW;
        }
      },
    );
    return Column(
      children: [
        const ScrollThroughBanner(),
        Expanded(child: webView),
      ],
    );
  }

  bool _shouldUseHybridComposition() {
    if (!Platform.isAndroid) return true;

    try {
      final osVersion = Platform.operatingSystemVersion.toLowerCase();

      // Prioritize API level check if present (e.g., "API 29")
      // Android 10 is API level 29
      final apiMatch = RegExp(r'api\s+(\d+)').firstMatch(osVersion);
      if (apiMatch != null) {
        final apiLevel = int.parse(apiMatch.group(1)!);
        return apiLevel >= 29;
      }

      // Fallback to version number (e.g., "Android 10", "11 (REL)")
      final versionMatch =
          RegExp(r'(?:android\s+)?(\d+)').firstMatch(osVersion);
      if (versionMatch != null) {
        final version = int.parse(versionMatch.group(1)!);
        // If the number is clearly a version (1-15), check it.
        // If it's larger and we haven't hit the API check yet, it's ambiguous,
        // but most modern Android strings include "Android X" or "API Y".
        return version >= 10;
      }
    } catch (e) {
      debugPrint('BrowserView: Error parsing Android version: $e');
    }

    return true; // Default to true if parsing fails
  }
}
