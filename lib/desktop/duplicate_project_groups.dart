import 'models.dart';

/// A project folder that Delete Fix believes is a **stale copy** of another
/// scanned project. [primary] is the one Delete Fix judged as the one to
/// show by default; [duplicates] are the others, hidden from the main list
/// but never touched automatically — deleting real source is always a
/// user-confirmed action, never a background one.
class DuplicateProjectGroup {
  const DuplicateProjectGroup({required this.primary, required this.duplicates});

  final FlutterProject primary;
  final List<FlutterProject> duplicates;
}

/// Segment suffixes that mark a folder as a probable copy of its sibling —
/// same allowlist-style thinking as `kRegeneratableCacheBasenames` in
/// `mac_storage_hogs.dart`: named once, matched everywhere, easy to extend.
final RegExp _kCopySuffixPattern = RegExp(
  r'(\s*\(\d+\)|\s+copy(\s+\d+)?|[\s_-]+\d+|[\s_-]+(backup|bak|old))$',
  caseSensitive: false,
);

/// Strips a trailing copy-style suffix from one path segment. Pure string
/// normalization — no filesystem access, safe to run on every scan.
String normalizePathSegmentForDuplicateGrouping(String segment) {
  final String stripped = segment.replaceAll(_kCopySuffixPattern, '');
  return stripped.trim().isEmpty ? segment : stripped.trim();
}

/// Normalizes every path segment so two copies of the same project
/// (differing only by a suffix on one ancestor folder, e.g. `Foo` vs
/// `Foo 2`) collapse to the same grouping key, while genuinely different
/// apps that happen to share a `pubspec.yaml` `name:` (cloned from the same
/// template) do **not** collide — the rest of their path differs.
String duplicateGroupKey(FlutterProject project) {
  final List<String> segments = project.rootPath
      .split('/')
      .where((String s) => s.isNotEmpty)
      .map(normalizePathSegmentForDuplicateGrouping)
      .toList();
  return segments.join('/').toLowerCase();
}

/// A project's non-empty iOS/macOS bundle identifiers. Two projects that
/// ship the **same bundle id** are — regardless of how differently their
/// folders are named — the same app on the device: only one of them is
/// "real" at any given moment (a whole-folder rename-by-copy leaves the old
/// folder behind with an identical bundle id, and *that* case has no shared
/// path segment for [duplicateGroupKey] to catch).
Set<String> _bundleIdsOf(FlutterProject p) => <String>{
      ...p.iosBundleIds,
      ...p.macosBundleIds,
    }..removeWhere((String id) => id.trim().isEmpty);

/// Union-find (disjoint set) over project indices — two projects merge into
/// one component if they share a [duplicateGroupKey] **or** at least one
/// bundle id. Components transitively chain: if A~B by path and B~C by
/// bundle id, A/B/C end up in the same group.
class _UnionFind {
  _UnionFind(int n) : parent = List<int>.generate(n, (int i) => i);
  final List<int> parent;

  int find(int x) => parent[x] == x ? x : (parent[x] = find(parent[x]));

  void union(int a, int b) {
    final int ra = find(a);
    final int rb = find(b);
    if (ra != rb) parent[ra] = rb;
  }
}

/// Groups [projects] that are almost certainly the same app living in more
/// than one place on disk — either a `Foo`/`Foo 2` sibling-folder copy
/// ([duplicateGroupKey]), or a full project fork under an unrelated folder
/// name that still ships the same bundle id ([_bundleIdsOf]). Within a
/// group, the most recently modified project (by `pubspec.yaml` mtime — the
/// same recency signal `ProjectScanner` already sorts by) is picked as
/// [DuplicateProjectGroup.primary].
List<DuplicateProjectGroup> groupDuplicateProjects(
  List<FlutterProject> projects,
) {
  final int n = projects.length;
  final _UnionFind uf = _UnionFind(n);

  final Map<String, int> firstIndexByPathKey = <String, int>{};
  final Map<String, int> firstIndexByBundleId = <String, int>{};
  for (int i = 0; i < n; i++) {
    final String pathKey = duplicateGroupKey(projects[i]);
    final int? pathMatch = firstIndexByPathKey[pathKey];
    if (pathMatch != null) uf.union(i, pathMatch);
    firstIndexByPathKey.putIfAbsent(pathKey, () => i);

    for (final String bid in _bundleIdsOf(projects[i])) {
      final int? bidMatch = firstIndexByBundleId[bid];
      if (bidMatch != null) uf.union(i, bidMatch);
      firstIndexByBundleId.putIfAbsent(bid, () => i);
    }
  }

  final Map<int, List<FlutterProject>> byRoot = <int, List<FlutterProject>>{};
  for (int i = 0; i < n; i++) {
    byRoot.putIfAbsent(uf.find(i), () => <FlutterProject>[]).add(projects[i]);
  }

  final List<DuplicateProjectGroup> groups = <DuplicateProjectGroup>[];
  for (final List<FlutterProject> members in byRoot.values) {
    if (members.length < 2) continue;
    final List<FlutterProject> sorted = List<FlutterProject>.from(members)
      ..sort((FlutterProject a, FlutterProject b) =>
          b.lastModified.compareTo(a.lastModified));
    groups.add(
      DuplicateProjectGroup(
        primary: sorted.first,
        duplicates: sorted.sublist(1),
      ),
    );
  }
  return groups;
}

/// A **name collision** — two or more projects that show the same
/// human-readable name to the user but live at unrelated paths, with
/// different bundle ids, and (often) different frameworks entirely
/// (Xcode vs Flutter). Unlike [DuplicateProjectGroup] these are *not*
/// auto-hidden — they're usually two genuinely different projects (e.g. an
/// abandoned old rewrite and its real replacement) that just happen to
/// share a display name, so hiding one automatically would be a silent,
/// possibly-wrong guess. Instead every member gets a permanent, always-on
/// warning badge (no toggle, no click needed) so the user can never again
/// pick the wrong one by mistake.
///
/// 2026-09-13 incident this exists for: `HarugirokApp` (abandoned
/// Swift+WebView shell, `devtool/23AppdeveloperReleaser/HarugirokApp`) and
/// `harugirok` (the real, working Flutter native app,
/// `appDev/harugirok`) both resolved to the Korean display name "사계기록".
/// [groupDuplicateProjects] correctly did **not** merge them (different
/// path segments, different bundle ids, different [ProjectKind]) — but that
/// also meant nothing flagged the collision, so Delete Fix silently built
/// the wrong one from a remembered fast-path. This groups them by name so
/// the UI can warn on both, and marks the least-recently-modified member as
/// [NameCollisionGroup.likelyStale] so it's visually demoted (not hidden).
class NameCollisionGroup {
  const NameCollisionGroup({required this.members, required this.likelyStale});

  /// All projects sharing this display name, most-recently-modified first.
  final List<FlutterProject> members;

  /// Subset of [members] Delete Fix believes are the older/abandoned ones
  /// (everything except the most recently modified). Still shown, still
  /// buildable — just labeled so the user notices before picking one.
  final List<FlutterProject> likelyStale;
}

/// Normalizes a project name for collision comparison: lowercase, strip
/// non-alphanumerics, and drop a trailing "app" (`HarugirokApp` →
/// `harugirok`, matching the plain Flutter folder name `harugirok`). Uses
/// only synchronous [FlutterProject] fields ([FlutterProject.productName],
/// [FlutterProject.packageName]) so this can run on every scan without any
/// extra disk I/O (the fuller, async, Info.plist-aware Korean display name
/// in [ProjectDisplayName] is a UI-only concern — this just needs "close
/// enough" to catch the collision).
String _normalizeNameForCollision(String raw) {
  final String stripped = raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9가-힣]'), '');
  return stripped.endsWith('app') && stripped.length > 3
      ? stripped.substring(0, stripped.length - 3)
      : stripped;
}

Set<String> _collisionNameCandidates(FlutterProject p) => <String>{
      _normalizeNameForCollision(p.productName),
      _normalizeNameForCollision(p.packageName),
    }..removeWhere((String s) => s.isEmpty);

/// Finds every project whose name collides with at least one other project
/// that [groupDuplicateProjects] did **not** already merge with it (i.e. a
/// different path family and no shared bundle id) — computed automatically
/// on every scan, no user action required.
List<NameCollisionGroup> groupNameCollisions(List<FlutterProject> projects) {
  // Projects already explained as stale-copy duplicates shouldn't also be
  // flagged as a name collision — that would just be the same warning
  // twice under a different label.
  final Set<String> alreadyDuplicateRoots = <String>{
    for (final DuplicateProjectGroup g in groupDuplicateProjects(projects))
      for (final FlutterProject p in <FlutterProject>[g.primary, ...g.duplicates])
        p.rootPath,
  };

  final Map<String, List<FlutterProject>> byName = <String, List<FlutterProject>>{};
  for (final FlutterProject p in projects) {
    if (alreadyDuplicateRoots.contains(p.rootPath)) continue;
    for (final String key in _collisionNameCandidates(p)) {
      byName.putIfAbsent(key, () => <FlutterProject>[]).add(p);
    }
  }

  final List<NameCollisionGroup> groups = <NameCollisionGroup>[];
  final Set<String> seenRootCombos = <String>{};
  for (final List<FlutterProject> raw in byName.values) {
    // Dedup within this bucket by rootPath (a project can match the bucket
    // via both productName and packageName).
    final Map<String, FlutterProject> byRoot = <String, FlutterProject>{
      for (final FlutterProject p in raw) p.rootPath: p,
    };
    if (byRoot.length < 2) continue;
    final String combo = (byRoot.keys.toList()..sort()).join('|');
    if (!seenRootCombos.add(combo)) continue;
    final List<FlutterProject> sorted = byRoot.values.toList()
      ..sort((FlutterProject a, FlutterProject b) =>
          b.lastModified.compareTo(a.lastModified));
    groups.add(NameCollisionGroup(
      members: sorted,
      likelyStale: sorted.sublist(1),
    ));
  }
  return groups;
}
