import 'dart:typed_data';

import 'browser_snapshot.dart';
import 'consent_run.dart';
import 'file_snapshot.dart';
import 'observed.dart';
import 'page_layout.dart';
import 'permission_request.dart';
import 'server_snapshot.dart';
import 'technique_signals.dart';

/// [PageInspection.freshLoad] before the user asked for one.
const kFreshLoadNotMeasured = Unavailable<BrowserSnapshot>(
    UnavailableReason.notApplicable, 'not measured');

/// [PageInspection.consent] where no consent run happens (files, nothing
/// loaded) or none was set up.
const kConsentNotRun =
    Unavailable<ConsentRun>(UnavailableReason.notApplicable, 'not run');

/// No screenshot (yet) of a load.
const kNoScreenshot =
    Unavailable<Uint8List>(UnavailableReason.notApplicable, 'no screenshot');

/// [PageInspection.layout] before the browser measured it.
const kLayoutNotMeasured =
    Unavailable<PageLayout>(UnavailableReason.notApplicable, 'not measured yet');

/// What is being inspected.
sealed class InspectionTarget {
  const InspectionTarget();
}

class NoTarget extends InspectionTarget {
  const NoTarget();
}

class UrlTarget extends InspectionTarget {
  final Uri url;
  const UrlTarget(this.url);
}

class FileTarget extends InspectionTarget {
  final FileSnapshot file;
  const FileTarget(this.file);
}

/// Immutable state of the current inspection: three cores (server, browser,
/// file) plus the generation of the navigation they belong to.
///
/// [robots] is kept per generation, independent of the server result's
/// arrival order (robots.txt may return before the main fetch).
class PageInspection {
  final int generation;
  final InspectionTarget target;
  final Observed<ServerSnapshot> server;
  final Observed<BrowserSnapshot> browser;
  final Observed<FileSnapshot> file;
  final Observed<RobotsInfo> robots;

  /// The app's own size lookups for resources the browser could not size,
  /// keyed by absolute URL. Present = an estimate (our request, may differ
  /// from the browser's); Unavailable/Failed = the lookup gave no size.
  final Map<String, Observed<int>> resourceEstimates;

  /// Image URLs declared in the page's DOM (the media the Media tab lists).
  /// Lazy images the browser never fetched (no scroll in the embedded view)
  /// have no resource entry; the Page size tab lists them anyway, sized by
  /// the app's own lookup in [resourceEstimates] when possible.
  final List<String> declaredMedia;

  /// The user's choice for the Source tab; null = default rule.
  final DataSource? primaryDocumentPreference;

  /// The live load stopped requesting: no new resources for a while (or the
  /// time limit). Until then later resources may still be added.
  final bool browserSettled;

  /// A separate load like Lighthouse's (empty cache, private session, phone
  /// screen, wait for a quiet network), only when the user asks for it.
  final Observed<BrowserSnapshot> freshLoad;

  /// What the page called during the fresh load (fingerprinting and similar).
  /// Only the fresh load is instrumented, never the live browser.
  final Observed<TechniqueSignals> freshTechniques;

  /// The app's own size lookups for [freshLoad] (see [resourceEstimates]).
  final Map<String, Observed<int>> freshEstimates;

  /// Small JPEG screenshots of what each load showed (the live browser once
  /// it settled; the off-screen fresh load before it closed).
  final Observed<Uint8List> liveScreenshot;
  final Observed<Uint8List> freshScreenshot;

  /// The boxes of the live page (Structure tab).
  final Observed<PageLayout> layout;

  /// Native permission requests the page made (all denied), oldest first.
  final List<PermissionRequestEvent> permissionRequests;

  /// The cookie-banner run (before/after consent phases).
  final Observed<ConsentRun> consent;

  const PageInspection({
    required this.generation,
    required this.target,
    required this.server,
    required this.browser,
    required this.file,
    this.robots = const Pending(),
    this.resourceEstimates = const {},
    this.declaredMedia = const [],
    this.primaryDocumentPreference,
    this.browserSettled = false,
    this.freshLoad = kFreshLoadNotMeasured,
    this.freshTechniques = kTechniquesNotMeasured,
    this.freshEstimates = const {},
    this.liveScreenshot = kNoScreenshot,
    this.freshScreenshot = kNoScreenshot,
    this.layout = kLayoutNotMeasured,
    this.permissionRequests = const [],
    this.consent = kConsentNotRun,
  });

  const PageInspection.empty()
      : generation = 0,
        target = const NoTarget(),
        server = const Unavailable(
            UnavailableReason.notApplicable, 'nothing loaded'),
        browser = const Unavailable(
            UnavailableReason.notApplicable, 'nothing loaded'),
        file = const Unavailable(
            UnavailableReason.notApplicable, 'nothing loaded'),
        robots = const Unavailable(
            UnavailableReason.notApplicable, 'nothing loaded'),
        resourceEstimates = const {},
        declaredMedia = const [],
        primaryDocumentPreference = null,
        browserSettled = false,
        freshLoad = kFreshLoadNotMeasured,
        freshTechniques = kTechniquesNotMeasured,
        freshEstimates = const {},
        liveScreenshot = kNoScreenshot,
        freshScreenshot = kNoScreenshot,
        layout = kLayoutNotMeasured,
        permissionRequests = const [],
        consent = kConsentNotRun;

  PageInspection copyWith({
    Observed<ServerSnapshot>? server,
    Observed<BrowserSnapshot>? browser,
    Observed<FileSnapshot>? file,
    Observed<RobotsInfo>? robots,
    Map<String, Observed<int>>? resourceEstimates,
    List<String>? declaredMedia,
    Object? primaryDocumentPreference = _keep,
    bool? browserSettled,
    Observed<BrowserSnapshot>? freshLoad,
    Observed<TechniqueSignals>? freshTechniques,
    Map<String, Observed<int>>? freshEstimates,
    Observed<Uint8List>? liveScreenshot,
    Observed<Uint8List>? freshScreenshot,
    Observed<PageLayout>? layout,
    List<PermissionRequestEvent>? permissionRequests,
    Observed<ConsentRun>? consent,
  }) =>
      PageInspection(
        generation: generation,
        target: target,
        server: server ?? this.server,
        browser: browser ?? this.browser,
        file: file ?? this.file,
        robots: robots ?? this.robots,
        resourceEstimates: resourceEstimates ?? this.resourceEstimates,
        declaredMedia: declaredMedia ?? this.declaredMedia,
        primaryDocumentPreference: identical(primaryDocumentPreference, _keep)
            ? this.primaryDocumentPreference
            : primaryDocumentPreference as DataSource?,
        browserSettled: browserSettled ?? this.browserSettled,
        freshLoad: freshLoad ?? this.freshLoad,
        freshTechniques: freshTechniques ?? this.freshTechniques,
        freshEstimates: freshEstimates ?? this.freshEstimates,
        liveScreenshot: liveScreenshot ?? this.liveScreenshot,
        freshScreenshot: freshScreenshot ?? this.freshScreenshot,
        layout: layout ?? this.layout,
        permissionRequests: permissionRequests ?? this.permissionRequests,
        consent: consent ?? this.consent,
      );

  bool _has(DataSource s) => switch (s) {
        DataSource.browser => switch (browser) {
            Present<BrowserSnapshot>(value: final b) =>
              b.renderedDom is Present<RenderedDom>,
            _ => false,
          },
        DataSource.server => switch (server) {
            Present<ServerSnapshot>(value: final s) =>
              s.body is Present<ServerBody>,
            _ => false,
          },
        DataSource.file => file is Present<FileSnapshot>,
      };

  /// The document the Source/DOM/Metadata views use: the explicit preference
  /// when that source has a document, else rendered DOM, else server body,
  /// else file. Null when there is no document at all.
  DataSource? get primaryDocument {
    final pref = primaryDocumentPreference;
    if (pref != null && _has(pref)) return pref;
    for (final s in const [
      DataSource.browser,
      DataSource.server,
      DataSource.file
    ]) {
      if (_has(s)) return s;
    }
    return null;
  }
}

const Object _keep = Object();
