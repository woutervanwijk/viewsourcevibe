import 'package:archive/archive.dart';
import 'package:view_source_vibe/models/settings.dart';
import 'package:view_source_vibe/services/batch_runner.dart';
import 'package:view_source_vibe/services/derive/inspection_summary.dart';

class FakeBatchTarget implements BatchTarget {
  final calls = <String>[];

  /// Host -> polls it stays pending; -1 = forever.
  final pendingFor = <String, int>{};

  /// Host -> what it reports as pending (default: sovereignty).
  final pendingAs = <String, List<String>>{};

  /// The consent mode of each [open], in order.
  final consentModes = <ConsentMode>[];
  final failOpen = <String>{};

  /// Hosts whose page did not load (server and browser both failed).
  final notLoaded = <String>{};

  /// Host -> why the app's own request failed.
  final loadFailures = <String, String>{};

  /// Hosts the browser leaves (the user navigated) before the export.
  final navigatedAway = <String>{};
  void Function(Uri url)? onOpen;
  void Function()? onCollectLate;
  void Function()? onPackage;

  /// Shown as the 'finalUrl' fact of the summary.
  String? note;
  Uri? _current;
  final _polls = <String, int>{};

  @override
  Future<void> open(Uri url,
      {ConsentMode consentMode = ConsentMode.compare}) async {
    calls.add('open $url');
    consentModes.add(consentMode);
    if (failOpen.contains(url.host)) {
      throw StateError('cannot open ${url.host}');
    }
    _current = url;
    onOpen?.call(url);
  }

  @override
  List<String> pending() {
    final host = _current!.host;
    final limit = pendingFor[host] ?? 0;
    final n = _polls[host] = (_polls[host] ?? 0) + 1;
    return limit == -1 || n <= limit
        ? (pendingAs[host] ?? const ['sovereignty'])
        : [];
  }

  @override
  void collectLate() {
    calls.add('collectLate');
    onCollectLate?.call();
  }

  @override
  Future<void> clearSiteData(Uri url) async => calls.add('clear $url');

  @override
  Future<void> measureFreshLoad() async => calls.add('fresh');

  @override
  void watchSovereignty(bool watching) =>
      calls.add('watchSovereignty $watching');

  @override
  bool loaded() => !notLoaded.contains(_current!.host);

  @override
  String? loadFailure() => loadFailures[_current!.host];

  @override
  bool stillOn(Uri url) => _current == url && !navigatedAway.contains(url.host);

  @override
  InspectionSummary summary() => InspectionSummary(
        [],
        {for (final k in summaryFactKeys) k: null}
          ..['url'] = _current.toString()
          ..['finalUrl'] = note,
      );

  @override
  List<int> package() {
    calls.add('package $_current');
    onPackage?.call();
    return ZipEncoder()
        .encode(Archive()..addFile(ArchiveFile.string('a', 'b')));
  }
}
