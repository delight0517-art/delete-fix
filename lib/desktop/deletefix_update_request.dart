import 'deploy_track_store.dart';

/// A narrowly scoped iPhone update request delivered by Only Chat.
class DeleteFixUpdateRequest {
  DeleteFixUpdateRequest._(this.appNames);

  static const int maxLength = 300;
  static const int maxApps = 8;

  final List<String> appNames;

  static DeleteFixUpdateRequest? parse(String raw) {
    final String value = raw.trim();
    if (value.isEmpty || value.length > maxLength) return null;

    final List<String> names = value
        .split(RegExp(r'[,;|\n]+'))
        .map((String name) => name.trim())
        .where((String name) => name.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (names.isEmpty || names.length > maxApps) return null;
    if (names.any((String name) => name.length > 80 || name.contains('\r'))) {
      return null;
    }
    return DeleteFixUpdateRequest._(names);
  }
}

/// Exact-match resolution for Only Chat requests. It never expands an app name
/// into a fuzzy search or into the whole update backlog.
class DeleteFixUpdateSelection {
  DeleteFixUpdateSelection({
    required this.entries,
    required this.notFound,
    required this.ambiguous,
    required this.blocked,
  });

  final List<DeployBacklogEntry> entries;
  final List<String> notFound;
  final List<String> ambiguous;
  final List<String> blocked;

  factory DeleteFixUpdateSelection.resolve({
    required DeleteFixUpdateRequest request,
    required Iterable<DeployBacklogEntry> candidates,
    Set<String> protectedProjectRoots = const <String>{},
  }) {
    final List<DeployBacklogEntry> iphoneEntries = candidates
        .where(
          (DeployBacklogEntry entry) => entry.platform == DeployPlatform.iphone,
        )
        .toList(growable: false);
    final List<DeployBacklogEntry> selected = <DeployBacklogEntry>[];
    final List<String> notFound = <String>[];
    final List<String> ambiguous = <String>[];
    final List<String> blocked = <String>[];
    final Set<String> selectedKeys = <String>{};

    for (final String requestedName in request.appNames) {
      final String key = _normalize(requestedName);
      final List<DeployBacklogEntry> matches = iphoneEntries
          .where((DeployBacklogEntry entry) => _labels(entry).contains(key))
          .toList(growable: false);
      if (matches.isEmpty) {
        notFound.add(requestedName);
        continue;
      }
      if (matches.length != 1) {
        ambiguous.add(requestedName);
        continue;
      }

      final DeployBacklogEntry entry = matches.single;
      if (entry.excluded ||
          !entry.shouldAutoUpdateInstalledIphone ||
          protectedProjectRoots.contains(entry.projectRoot)) {
        blocked.add(requestedName);
        continue;
      }

      final String entryKey = '${entry.projectRoot}\n${entry.bundleId ?? ''}';
      if (selectedKeys.add(entryKey)) selected.add(_selectedCopy(entry));
    }

    return DeleteFixUpdateSelection(
      entries: selected,
      notFound: notFound,
      ambiguous: ambiguous,
      blocked: blocked,
    );
  }

  static Set<String> _labels(DeployBacklogEntry entry) => <String>{
    _normalize(entry.folderName),
    _normalize(entry.productName),
    if (entry.bundleId?.trim().isNotEmpty ?? false) _normalize(entry.bundleId!),
  };

  static String _normalize(String value) => value.trim().toLowerCase();

  static DeployBacklogEntry _selectedCopy(DeployBacklogEntry entry) =>
      DeployBacklogEntry(
        projectRoot: entry.projectRoot,
        folderName: entry.folderName,
        productName: entry.productName,
        platform: entry.platform,
        localVersion: entry.localVersion,
        reasons: entry.reasons,
        deviceVersion: entry.deviceVersion,
        lastDeployAt: entry.lastDeployAt,
        lastDeployedVersion: entry.lastDeployedVersion,
        lastSourceModified: entry.lastSourceModified,
        bundleId: entry.bundleId,
        excluded: entry.excluded,
        installAsSeparateApp: entry.installAsSeparateApp,
        siblingBundleSuffix: entry.siblingBundleSuffix,
        selected: true,
        upToDate: entry.upToDate,
        macBuiltAppPath: entry.macBuiltAppPath,
      );
}
