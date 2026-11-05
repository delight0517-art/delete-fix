/// Whether an AI chat message asks to recover a missing project or source link.
///
/// Keep generic app visibility questions out of this route: the resulting
/// snapshot contains local source-root paths and should be attached only when
/// the user is asking about project/source discovery or app-to-source mapping.
bool asksProjectDiscoveryRecovery(String text) {
  final String lower = text.toLowerCase();
  final bool referencesProjectOrSource = <String>[
    '프로젝트',
    '소스',
    'project',
    'source',
  ].any(lower.contains);
  final bool referencesApp = <String>['앱', 'app'].any(lower.contains);
  final bool mentionsMissing = <String>[
    '안 보',
    '안보',
    '안 떠',
    '안떠',
    '목록이 비',
    '찾을 수 없',
    '못 찾',
    '누락',
    '안 나와',
    '안나와',
    'not found',
    'missing',
    'not showing',
    "can't find",
    'cannot find',
  ].any(lower.contains);
  final bool asksMapping = <String>[
    '연결 안',
    '연결이 안',
    '연결되지',
    '매칭 안',
    '매칭이 안',
    '매칭되지',
    'not linked',
    'not connected',
  ].any(lower.contains);

  return (referencesProjectOrSource && (mentionsMissing || asksMapping)) ||
      (referencesApp && asksMapping);
}
