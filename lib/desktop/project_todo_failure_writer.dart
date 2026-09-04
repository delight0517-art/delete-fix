import 'dart:io';

/// 빌드/설치 실패를 대상 프로젝트 **자신의** `TODO.md`에 append — Delete Fix가
/// Claude Code/API를 직접 호출하지 않고도(API 사용 최소화 원칙), 다음에
/// 사용자가 "앱들의 todo 진행해줘"라고 하면 `todo_priority.sh` → 박새로이가
/// top-down으로 이 항목을 자동으로 집어가게 하기 위한 다리 역할
/// (2026-08-13, 사용자 요청).
///
/// 안전 수칙(전역 지침 — 손으로 관리하는 문서 대량 수정 금지): 이 클래스는
/// **절대 파일 전체를 재작성하지 않는다** — 기존 내용 + 새 항목을 이어붙여
/// 다시 쓰는 append-only 연산만 한다. TODO.md가 없으면 그 프로젝트 컨벤션에
/// 맞는 최소 헤더로 새로 만든다.
abstract final class ProjectTodoFailureWriter {
  ProjectTodoFailureWriter._();

  static const String heading = '## 🔧 박새로이 수리 필요';

  /// [projectRoot]의 `TODO.md`에 실패 항목을 하나 추가한다.
  /// - [stepKo]: 어떤 단계에서 실패했는지 (예: "iPhone Terminal 재설치",
  ///   "Mac 재빌드", "Android APK 빌드").
  /// - [exitCode]/[diagnosisKo]/[logTail]: 있는 만큼만 채워서 기록 — 지어내지
  ///   않는다(모르면 생략).
  static Future<void> record({
    required String projectRoot,
    required String stepKo,
    int? exitCode,
    String? diagnosisKo,
    String? logTail,
  }) async {
    final String root = projectRoot.trim();
    if (root.isEmpty) return;
    try {
      final File file = File('$root/TODO.md');
      String existing = '';
      final bool hadFile = await file.exists();
      if (hadFile) {
        existing = await file.readAsString();
      } else {
        existing =
            '# ${_guessProjectName(root)} — 프로젝트 TODO\n\n'
            '> Delete Fix가 빌드/설치 실패를 감지해 이 파일을 새로 만들었습니다.\n';
      }

      final String stamp = DateTime.now().toIso8601String();
      final StringBuffer add = StringBuffer();
      add.writeln();
      if (!existing.contains(heading)) {
        add.writeln(heading);
        add.writeln();
        add.writeln(
          '> Delete Fix에서 빌드/설치가 실패하면 여기 자동으로 쌓입니다 — '
          '`scripts/todo_priority.sh`로 다음에 이 프로젝트가 상위에 뜨면 '
          '박새로이가 바로 처리합니다. 사람이 직접 지운 항목은 다시 넣지 않음.',
        );
        add.writeln();
      }
      add.writeln(
        '- [ ] **[$stamp] $stepKo 실패**${exitCode != null ? " (exit $exitCode)" : ""}',
      );
      if (diagnosisKo != null && diagnosisKo.trim().isNotEmpty) {
        add.writeln('  - 진단: ${diagnosisKo.trim()}');
      }
      if (logTail != null && logTail.trim().isNotEmpty) {
        final String t = logTail.trim();
        final String shortened =
            t.length > 400 ? t.substring(t.length - 400) : t;
        add.writeln('  - 로그 tail: `${shortened.replaceAll('\n', ' / ')}`');
      }
      add.writeln('  - 대상 경로: `$root`');

      final String combined = existing + add.toString();

      // 안전장치: 새로 쓸 내용이 기존보다 줄어드는 일은 이 클래스 구조상
      // 있을 수 없지만(항상 append), 혹시 existing 읽기가 이상하게 비어
      // 돌아온 극단적 케이스까지 방어 — 원래 내용이 있었는데 지금 읽은 게
      // 비어 있으면 쓰지 않고 조용히 포기(실패 리포팅 때문에 진짜 TODO.md를
      // 날리는 일은 없어야 함).
      if (hadFile && existing.trim().isEmpty) return;

      await file.writeAsString(combined, flush: true);
    } catch (_) {
      // TODO.md에 못 쓰더라도 빌드 실패 리포팅 자체가 앱을 죽이면 안 됨.
    }
  }

  static String _guessProjectName(String root) {
    final List<String> parts =
        root.split('/').where((String s) => s.isNotEmpty).toList();
    return parts.isNotEmpty ? parts.last : 'Project';
  }
}
