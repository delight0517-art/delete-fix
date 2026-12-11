import 'package:app_delete_assistant/desktop/ios_runner_bundle_patch.dart';
import 'package:app_delete_assistant/desktop/sibling_suffix_allocator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('deterministic suffix is valid and stable', () {
    const String root = '/Users/me/proj/foo';
    const String bid = 'com.example.app';
    final String a = SiblingSuffixAllocator.deterministic(
      projectRoot: root,
      baseBundleId: bid,
    );
    final String b = SiblingSuffixAllocator.deterministic(
      projectRoot: root,
      baseBundleId: bid,
    );
    expect(a, b);
    expect(isValidSiblingBundleSuffix(a), isTrue);
    expect(a.length, lessThanOrEqualTo(24));
    expect(RegExp(r'^[a-zA-Z]').hasMatch(a), isTrue);
  });

  test('different folders get different suffixes (usually)', () {
    final String x = SiblingSuffixAllocator.deterministic(
      projectRoot: '/a/p1',
      baseBundleId: 'com.x',
    );
    final String y = SiblingSuffixAllocator.deterministic(
      projectRoot: '/a/p2',
      baseBundleId: 'com.x',
    );
    expect(x, isNot(equals(y)));
  });
}
