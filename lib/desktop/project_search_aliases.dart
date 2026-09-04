/// User nicknames for projects whose folder/product name doesn't spell out
/// the nickname (e.g. the user calls the "isle" app family "cage" out loud
/// but none of its folders/bundle ids contain that word).
///
/// Add an entry here whenever the user says "I call X 'Y'" — key is the
/// nickname (lowercase), value is the list of real search terms it should
/// also match against.
const Map<String, List<String>> kProjectSearchAliases = {
  'cage': ['isle'],
};

/// Returns true if [needle] (already lowercased, trimmed) matches any of
/// [haystacks] (compared case-insensitively), either directly or via a
/// known nickname in [kProjectSearchAliases].
bool matchesProjectSearch(String needle, Iterable<String> haystacks) {
  if (needle.isEmpty) return true;
  final List<String> lowerHaystacks =
      haystacks.map((String h) => h.toLowerCase()).toList();
  if (lowerHaystacks.any((String h) => h.contains(needle))) return true;
  final List<String>? aliasTerms = kProjectSearchAliases[needle];
  if (aliasTerms == null) return false;
  return aliasTerms.any(
    (String term) => lowerHaystacks.any((String h) => h.contains(term)),
  );
}
