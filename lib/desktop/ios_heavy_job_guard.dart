import 'jobs.dart';
import 'ios_project_path_risk.dart';
import 'system_pressure_probe.dart';

/// Prevents stacked `xcodebuild` / `devicectl` / mirror rsync from killing Delete Fix.
class IosHeavyJobGuard {
  IosHeavyJobGuard._();

  /// Running jobs that compete for RAM, Xcode, and CoreDevice (excludes [exceptJobId]).
  static List<Job> runningCompetitors({String? exceptJobId}) {
    final List<Job> out = <Job>[];
    for (final Job j in JobController.instance.jobs) {
      if (!j.isRunning || j.id == exceptJobId) continue;
      if (_isIosHeavyTitle(j.title)) {
        out.add(j);
      }
    }
    return out;
  }

  static bool _isIosHeavyTitle(String title) {
    if (title.contains('Delete Fix')) return false;
    if (_isMacOnlyBuildTitle(title)) return false;
    if (title.contains('재설치')) return true;
    if (title.contains('iOS')) return true;
    if (title.contains('iPhone')) return true;
    if (title.contains('네이티브 iOS')) return true;
    if (title.contains('Pod')) return true;
    if (title.contains('CocoaPods')) return true;
    if (title.contains('설치') && title.contains('폰')) return true;
    if (title.contains('빌드') &&
        (title.contains('폰') || title.contains('iOS'))) {
      return true;
    }
    return false;
  }

  static bool _isMacOnlyBuildTitle(String title) {
    if (!title.contains('Mac')) return false;
    return !title.contains('iOS') && !title.contains('iPhone');
  }

  static String competitorsSummaryKo(Iterable<Job> jobs) {
    final List<String> names = jobs
        .map((Job j) => j.subtitle.trim().isNotEmpty ? j.subtitle : j.title)
        .toSet()
        .toList();
    if (names.isEmpty) return '';
    if (names.length == 1) return '「${names.first}」';
    return names.map((String s) => '「$s」').join(', ');
  }

  /// Hard block comma-path reinstall when another iOS-heavy job is already running.
  static Future<IosHeavyJobBlock?> blockCommaPathRebuildIfContended({
    required String projectRoot,
    required String? exceptJobId,
  }) async {
    if (!IosProjectPathRisk.hasComma(projectRoot)) return null;
    final List<Job> peers = runningCompetitors(exceptJobId: exceptJobId);
    if (peers.isEmpty) return null;

    final SystemPressureSnapshot snap = await SystemPressureProbe.sample(
      projectRootForDisk: projectRoot,
    );
    final String peersKo = competitorsSummaryKo(peers);
    final String ramLine = snap.oneLine();

    return IosHeavyJobBlock(
      reasonKo:
          '**쉼표 경로 프로젝트(isle)** 는 미러 rsync + Xcode가 RAM을 많이 씁니다. '
          '지금 다른 iOS 작업 $peersKo 이(가) 돌고 있어 **동시에 시작하면 Delete Fix가 '
          '다시 강제 종료**될 수 있어요.\n'
          '▌ 할 일: 작업 서랍에서 다른 빌드·재설치를 **취소**하거나 끝날 때까지 기다린 뒤 '
          'isle만 다시 「재설치」하세요.\n'
          '▌ 현재 Mac: $ramLine',
    );
  }

  /// Block any new iOS-heavy job when comma-path rebuild is running.
  static IosHeavyJobBlock? blockNewJobIfCommaRebuildRunning({
    required String projectRoot,
    String? exceptJobId,
  }) {
    for (final Job j in runningCompetitors(exceptJobId: exceptJobId)) {
      if (j.title != '재설치') continue;
      final String? root = j.canonicalProjectRoot;
      if (root != null && IosProjectPathRisk.hasComma(root)) {
        return IosHeavyJobBlock(
          reasonKo:
              '**${j.subtitle}** 재설치(쉼표 경로)가 진행 중입니다. '
              '끝나기 전에 다른 「폰 빌드」를 시작하면 Mac 메모리·CoreDevice가 '
              '겹쳐서 둘 다 실패하거나 Delete Fix가 꺼질 수 있어요.',
        );
      }
    }
    return null;
  }
}

class IosHeavyJobBlock {
  const IosHeavyJobBlock({required this.reasonKo});

  final String reasonKo;
}
