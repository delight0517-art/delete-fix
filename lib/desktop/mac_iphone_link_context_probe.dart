import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_build_identity.dart';
import 'devicectl_cli.dart';
import 'ios_device_connectivity_probe.dart';

/// Severity for a grouped block in [MacIphoneLinkContextReport].
enum MacIphoneLinkSeverity {
  info,
  ok,
  warn,
  error,
}

/// One titled block of diagnostic lines (no personal files — tooling only).
@immutable
class MacIphoneLinkSection {
  const MacIphoneLinkSection({
    required this.title,
    required this.lines,
    required this.severity,
  });

  final String title;
  final List<String> lines;
  final MacIphoneLinkSeverity severity;
}

/// Bounded snapshot of Mac-side facts that affect **USB / CoreDevice / Xcode**
/// reaching an iPhone. Does **not** scan Documents, Desktop, or arbitrary dirs.
@immutable
class MacIphoneLinkContextReport {
  const MacIphoneLinkContextReport({
    required this.at,
    required this.sections,
    required this.commandLog,
    required this.durationMs,
    this.coreDeviceIdHint,
  });

  final DateTime at;
  final List<MacIphoneLinkSection> sections;
  final List<String> commandLog;
  final int durationMs;
  final String? coreDeviceIdHint;

  String copyPlaintext() {
    final StringBuffer b = StringBuffer();
    b.writeln(
      'Delete Fix — Mac↔iPhone 연결 환경 진단 (${at.toIso8601String()}) · '
      '${durationMs}ms',
    );
    b.writeln(
      '앱 빌드: ${AppBuildIdentity.instance.isLoaded ? AppBuildIdentity.instance.versionPlusBuild : "(로드 전 — 앱을 한 번 재시작 후 다시 복사)"}',
    );
    if (coreDeviceIdHint != null && coreDeviceIdHint!.isNotEmpty) {
      b.writeln('힌트 CoreDevice UUID: $coreDeviceIdHint');
    }
    b.writeln('── 명령 로그 ──');
    for (final String c in commandLog) {
      b.writeln(c);
    }
    for (final MacIphoneLinkSection s in sections) {
      b.writeln('── ${s.title} ──');
      for (final String l in s.lines) {
        b.writeln(l);
      }
    }
    return b.toString();
  }
}

/// Collects **toolchain + daemon + USB/CoreDevice** signals for support logs.
class MacIphoneLinkContextProbe {
  MacIphoneLinkContextProbe._();

  static Future<MacIphoneLinkContextReport> run({
    String? coreDeviceIdHint,
  }) async {
    final DateTime t0 = DateTime.now();
    if (!Platform.isMacOS) {
      return MacIphoneLinkContextReport(
        at: DateTime.now(),
        sections: const <MacIphoneLinkSection>[
          MacIphoneLinkSection(
            title: '지원 플랫폼',
            lines: <String>['이 진단은 macOS 전용입니다.'],
            severity: MacIphoneLinkSeverity.warn,
          ),
        ],
        commandLog: const <String>[],
        durationMs: DateTime.now().difference(t0).inMilliseconds,
        coreDeviceIdHint: coreDeviceIdHint,
      );
    }
    final List<String> cmdLog = <String>[];
    final List<MacIphoneLinkSection> sections = <MacIphoneLinkSection>[];

    void logCmd(String line) => cmdLog.add(line);

    Future<ProcessResult> runBrief(
      String exe,
      List<String> args, {
      Duration timeout = const Duration(seconds: 10),
    }) async {
      logCmd('$exe ${args.join(' ')}');
      return runBoundedProcess(exe, args, timeout: timeout);
    }

    sections.add(
      const MacIphoneLinkSection(
        title: '무엇을 보는지',
        lines: <String>[
          '이 진단은 **iPhone 연결에 필요한 macOS 도구·데몬·네트워크 힌트**만 확인합니다.',
          '문서·사진·전체 디스크를 훑지 않으며, 보이는 줄은 대부분 공개 시스템 명령 결과입니다.',
          '회사용 MDM/VPN/방화벽은 이 앱에서 막음 여부를 완전히 알 수 없습니다 — 아래 체크리스트를 함께 보세요.',
        ],
        severity: MacIphoneLinkSeverity.info,
      ),
    );

    // ── Software ─────────────────────────────────────────────────────────
    final List<String> soft = <String>[];
    try {
      final ProcessResult sw =
          await runBrief('sw_vers', const <String>['-productVersion']);
      final ProcessResult bd =
          await runBrief('sw_vers', const <String>['-buildVersion']);
      soft.add(
        'macOS ${sw.stdout.toString().trim()} (build ${bd.stdout.toString().trim()})',
      );
    } catch (e) {
      soft.add('sw_vers 실패: $e');
    }
    try {
      final ProcessResult arch = await runBrief('uname', const <String>['-m']);
      soft.add('아키텍처: ${arch.stdout.toString().trim()}');
    } catch (e) {
      soft.add('uname 실패: $e');
    }
    sections.add(MacIphoneLinkSection(
      title: 'Mac 소프트웨어',
      lines: soft,
      severity: MacIphoneLinkSeverity.info,
    ));

    // ── Xcode / CLI ──────────────────────────────────────────────────────
    final List<String> xc = <String>[];
    MacIphoneLinkSeverity xcSev = MacIphoneLinkSeverity.ok;
    try {
      final ProcessResult xp =
          await runBrief('xcode-select', const <String>['-p']);
      if (xp.exitCode == 0) {
        xc.add('xcode-select -p → ${xp.stdout.toString().trim()}');
      } else {
        xc.add('xcode-select -p 실패 (exit ${xp.exitCode})');
        xcSev = MacIphoneLinkSeverity.error;
      }
    } catch (e) {
      xc.add('xcode-select 예외: $e');
      xcSev = MacIphoneLinkSeverity.error;
    }
    try {
      final ProcessResult find =
          await runBrief('xcrun', const <String>['--find', 'devicectl']);
      if (find.exitCode == 0) {
        xc.add('devicectl 경로: ${find.stdout.toString().trim()}');
      } else {
        xc.add(
          'xcrun --find devicectl 실패 exit ${find.exitCode} '
          '${find.stderr.toString().trim()}',
        );
        xcSev = MacIphoneLinkSeverity.error;
      }
    } catch (e) {
      xc.add('devicectl 탐색 예외: $e');
      xcSev = MacIphoneLinkSeverity.error;
    }
    try {
      final ProcessResult which =
          await runBrief('which', const <String>['flutter']);
      if (which.exitCode == 0) {
        xc.add('flutter: ${which.stdout.toString().trim()}');
      } else {
        xc.add('PATH 에 flutter 없음 (which 실패)');
        xcSev = xcSev == MacIphoneLinkSeverity.error
            ? xcSev
            : MacIphoneLinkSeverity.warn;
      }
    } catch (e) {
      xc.add('which flutter 예외: $e');
    }
    sections.add(MacIphoneLinkSection(
      title: 'Xcode · 명령행 도구',
      lines: xc,
      severity: xcSev,
    ));

    // ── USB mux socket + daemon ───────────────────────────────────────────
    final List<String> mux = <String>[];
    MacIphoneLinkSeverity muxSev = MacIphoneLinkSeverity.ok;
    try {
      final File sock = File('/var/run/usbmuxd');
      final bool exists = sock.existsSync();
      mux.add(
        exists
            ? '/var/run/usbmuxd 존재 (Apple USB ↔ 사용자 공간 브리지 소켓)'
            : '/var/run/usbmuxd 없음 — USB 스택 비정상·재부팅 필요할 수 있음',
      );
      if (!exists) muxSev = MacIphoneLinkSeverity.warn;
    } catch (e) {
      mux.add('usbmux 소켓 확인 예외: $e');
      muxSev = MacIphoneLinkSeverity.warn;
    }
    try {
      final ProcessResult pg =
          await runBrief('pgrep', const <String>['-x', 'usbmuxd']);
      final String out = pg.stdout.toString().trim();
      mux.add(
        pg.exitCode == 0 && out.isNotEmpty
            ? 'usbmuxd 프로세스 실행 중 (pgrep pid: $out)'
            : 'usbmuxd 프로세스를 pgrep 으로 찾지 못함 — 재연결·재부팅 후 재시도',
      );
      if (pg.exitCode != 0 || out.isEmpty) {
        muxSev = muxSev == MacIphoneLinkSeverity.warn
            ? muxSev
            : MacIphoneLinkSeverity.warn;
      }
    } catch (e) {
      mux.add('pgrep usbmuxd 예외: $e');
      muxSev = MacIphoneLinkSeverity.warn;
    }

    try {
      final ProcessResult io =
          await runBrief('ioreg', const <String>['-p', 'IOUSB', '-l', '-w', '0'],
              timeout: const Duration(seconds: 12));
      final String out = io.stdout.toString();
      final bool iphoneLike = RegExp(
        r'"USB Product Name"\s*=\s*"(iPhone|iPad|iPod)',
      ).hasMatch(out);
      mux.add(
        iphoneLike
            ? 'ioreg USB 트리: iPhone/iPad/iPod 클래스 장치 패턴 **감지**'
            : 'ioreg USB 트리: 모바일 장치 제품명 패턴 **없음** (케이블·허브·전원 확인)',
      );
      if (!iphoneLike) muxSev = MacIphoneLinkSeverity.warn;
      if (io.exitCode != 0) {
        mux.add('ioreg exit ${io.exitCode}');
        muxSev = MacIphoneLinkSeverity.warn;
      }
    } catch (e) {
      mux.add('ioreg 예외/시간 초과: $e');
      muxSev = MacIphoneLinkSeverity.warn;
    }
    sections.add(MacIphoneLinkSection(
      title: 'USB · usbmuxd',
      lines: mux,
      severity: muxSev,
    ));

    // ── CoreDevice device list (bounded) ───────────────────────────────────
    final List<String> cd = <String>[];
    MacIphoneLinkSeverity cdSev = MacIphoneLinkSeverity.info;
    try {
      final ProcessResult dj = await DevicectlCli.run(
        const <String>['list', 'devices', '--json-output', '-'],
        timeout: const Duration(seconds: 18),
      );
      logCmd('xcrun devicectl list devices --json-output -');
      if (dj.exitCode != 0) {
        cd.add('devicectl JSON 목록 실패 exit ${dj.exitCode}');
        cd.add(_cap(
          dj.stderr.toString().trim().isEmpty
              ? dj.stdout.toString().trim()
              : dj.stderr.toString().trim(),
          1200,
        ));
        cdSev = MacIphoneLinkSeverity.error;
      } else {
        try {
          final Map<String, dynamic> parsed =
              jsonDecode(dj.stdout.toString()) as Map<String, dynamic>;
          final List<dynamic> devices =
              (parsed['result']?['devices'] as List<dynamic>?) ??
                  const <dynamic>[];
          cd.add('CoreDevice 목록: ${devices.length}행');
          if (coreDeviceIdHint != null && coreDeviceIdHint!.isNotEmpty) {
            final String hint = coreDeviceIdHint!;
            Map<String, dynamic>? hit;
            for (final dynamic d in devices) {
              if (d is Map<String, dynamic>) {
                final String? id = d['identifier'] as String?;
                if (id == hint) {
                  hit = d;
                  break;
                }
              }
            }
            if (hit != null) {
              final Map<String, dynamic>? conn =
                  hit['connectionProperties'] as Map<String, dynamic>?;
              cd.add(
                '선택 힌트 UUID 일치: tunnel=${conn?['tunnelState']} '
                'transport=${conn?['transportType']}',
              );
            } else {
              cd.add(
                '선택 힌트 UUID 가 JSON 목록에 **없음** — 상단에서 기기 새로 고침 후 재진단',
              );
              cdSev = MacIphoneLinkSeverity.warn;
            }
          }
          cd.add(_cap(dj.stdout.toString(), 2800));
        } catch (e) {
          cd.add('JSON 파싱 실패: $e');
          cd.add(_cap(dj.stdout.toString(), 1200));
          cdSev = MacIphoneLinkSeverity.warn;
        }
      }
    } catch (e) {
      cd.add('devicectl 목록 예외: $e');
      cdSev = MacIphoneLinkSeverity.error;
    }
    sections.add(MacIphoneLinkSection(
      title: 'CoreDevice (devicectl)',
      lines: cd,
      severity: cdSev,
    ));

    // ── Two-layer probe (reuse) ────────────────────────────────────────────
    try {
      final IosDeviceConnectivityReport rep =
          await IosDeviceConnectivityProbe.probe(
        expectedUdid: coreDeviceIdHint,
        overallTimeout: const Duration(seconds: 8),
      );
      sections.add(
        MacIphoneLinkSection(
          title: '연결 스택 요약 (Lockdownd vs CoreDevice)',
          lines: <String>[
            rep.oneLineKo(),
            ...rep.verboseLinesKo(),
          ],
          severity: rep.state == IosConnectivityState.bothLayersWork
              ? MacIphoneLinkSeverity.ok
              : (rep.state == IosConnectivityState.neitherLayerReachable
                  ? MacIphoneLinkSeverity.error
                  : MacIphoneLinkSeverity.warn),
        ),
      );
    } catch (e) {
      sections.add(MacIphoneLinkSection(
        title: '연결 스택 요약',
        lines: <String>['프로브 예외: $e'],
        severity: MacIphoneLinkSeverity.warn,
      ));
    }

    // ── Firewall hint ─────────────────────────────────────────────────────
    final List<String> fw = <String>[];
    MacIphoneLinkSeverity fwSev = MacIphoneLinkSeverity.info;
    try {
      final ProcessResult r = await runBrief(
        'defaults',
        const <String>[
          'read',
          '/Library/Preferences/com.apple.alf',
          'globalstate',
        ],
        timeout: const Duration(seconds: 5),
      );
      final String v = r.stdout.toString().trim();
      if (r.exitCode == 0) {
        final String human = switch (v) {
          '0' => '방화벽 꺼짐',
          '1' => '방화벽 켜짐 (특정 앱 허용 가능)',
          '2' => '모든 유입 연결 차단 (개발 도구에 영향 줄 수 있음)',
          _ => '상태 코드: $v',
        };
        fw.add('애플 방화벽 globalstate=$v → $human');
        if (v == '2') fwSev = MacIphoneLinkSeverity.warn;
      } else {
        fw.add('방화벽 설정 읽기 실패 exit ${r.exitCode}');
        fwSev = MacIphoneLinkSeverity.info;
      }
    } catch (e) {
      fw.add('방화벽 힌트 읽기 예외: $e');
    }
    sections.add(MacIphoneLinkSection(
      title: '네트워크 방화벽 (Mac)',
      lines: fw,
      severity: fwSev,
    ));

    // ── Stuck devicectl processes ──────────────────────────────────────────
    try {
      final ProcessResult pg =
          await runBrief('pgrep', const <String>['-lf', 'devicectl'],
              timeout: const Duration(seconds: 5));
      final String out = pg.stdout.toString().trim();
      final List<String> lines = out
          .split('\n')
          .map((String l) => l.trim())
          .where((String l) => l.isNotEmpty)
          .toList();
      final List<String> shown =
          lines.length > 12 ? lines.sublist(0, 12) : List<String>.from(lines);
      final List<String> body = <String>[...shown];
      if (lines.length >= 3) {
        body.add('');
        body.add(
          '▌ **여러 devicectl** 이 동시에 보이면 CoreDevice 가 한 번에 여러 작업을 '
          '처리 중일 수 있어요.',
        );
        body.add(
          '▌ Xcode → **Window → Devices and Simulators** 에 노란 '
          '「**Preparing … Xcode will continue when the operation completes**」'
          '이 있으면, 그동안 Delete Fix·`flutter install`·앱 목록이 **느리거나 '
          '50초 타임아웃** 될 수 있습니다. **준비가 끝날 때까지 기다리거나** Xcode 를 '
          '종료한 뒤 Delete Fix 를 새로 고침 하세요.',
        );
        body.add(
          '▌ Xcode 창의 **INSTALLED APPS** 가 비어 **No apps installed** 로만 보여도 '
          'Apple UI 한계일 수 있어요 — Delete Fix iPhone 탭의 목록과는 별개입니다.',
        );
      }
      MacIphoneLinkSeverity sev = MacIphoneLinkSeverity.info;
      if (lines.length >= 6) {
        sev = MacIphoneLinkSeverity.error;
      } else if (lines.length >= 4) {
        sev = MacIphoneLinkSeverity.warn;
      }
      sections.add(MacIphoneLinkSection(
        title: 'devicectl 관련 프로세스',
        lines: body.isEmpty ? <String>['실행 중인 devicectl 줄 없음'] : body,
        severity: sev,
      ));
    } catch (e) {
      sections.add(MacIphoneLinkSection(
        title: 'devicectl 관련 프로세스',
        lines: <String>['pgrep 실패: $e'],
        severity: MacIphoneLinkSeverity.info,
      ));
    }

    // ── Manual checklist ───────────────────────────────────────────────────
    sections.add(
      const MacIphoneLinkSection(
        title: '보안·개인정보 (수동으로 확인)',
        lines: <String>[
          '시스템 설정 → 개인정보 보호 및 보안 → **개발자 도구**: '
              '터미널·Xcode·**Delete Fix** 가 허용돼 있는지',
          '폰에서 **이 컴퓨터 신뢰**, 화면 잠금 해제, 개발자 모드(iOS)',
          '회사 **MDM / VPN / Little Snitch / Lulu** 등이 로컬 소켓·XPC를 막지 않는지',
          'USB 허브 대신 **직결**, 케이블 교체, 다른 USB 포트',
          'Xcode → Devices 에 **「Preparing …」** 이 있으면 끝날 때까지 대기하거나 '
              'Xcode 종료 후 Delete Fix 새로 고침',
          'Devices 에 **Disconnected** + **Browsing on the local area network…** '
              '이면 USB 직결·잠금 해제를 먼저 — 무선 탐색만으로는 devicectl 이 자주 느려집니다',
          '이상 지속 시 Xcode 한 번 실행 → Window → Devices and Simulators 에서 동일 기기 보이는지',
        ],
        severity: MacIphoneLinkSeverity.info,
      ),
    );

    final int ms = DateTime.now().difference(t0).inMilliseconds;
    return MacIphoneLinkContextReport(
      at: DateTime.now(),
      sections: sections,
      commandLog: cmdLog,
      durationMs: ms,
      coreDeviceIdHint: coreDeviceIdHint,
    );
  }

  static String _cap(String s, int max) {
    final String t = s.trim();
    if (t.length <= max) return t;
    return '${t.substring(0, max)}…';
  }
}
