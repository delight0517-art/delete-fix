/// Deterministic, per-project sibling bundle-id segment (no user typing).
///
/// Rules match [isValidSiblingBundleSuffix]: letter first, then letters/digits,
/// max 24 chars. We use 8 chars (`s` + 7 hex) to stay well under Apple limits.
abstract final class SiblingSuffixAllocator {
  SiblingSuffixAllocator._();

  /// Stable for the same [projectRoot] + [baseBundleId]; changes if either changes.
  static String deterministic({
    required String projectRoot,
    required String baseBundleId,
  }) {
    final String root = projectRoot.trim().replaceAll('\\', '/');
    final String base = baseBundleId.trim();
    int h = Object.hash(root, base);
    h ^= h >> 16;
    h ^= h >> 8;
    h = h & 0xffffffff;
    final String hex = h.toUnsigned(32).toRadixString(16).padLeft(8, '0');
    final String tail = hex.length > 7 ? hex.substring(hex.length - 7) : hex;
    final String candidate = 's$tail';
    return candidate;
  }
}
