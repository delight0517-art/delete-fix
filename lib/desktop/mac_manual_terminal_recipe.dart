import 'dart:io';

import 'apple_xcodebuild_policy.dart';
import 'macos_runner_product_name.dart';
import 'models.dart';
import 'native_apple_build.dart';
import 'native_terminal_build_destination.dart';
import 'native_terminal_post_build.dart';
import 'terminal_script_header.dart';

/// Copy-paste **shell commands only** for Mac deploy when Delete Fix’s
/// in-app `flutter build macos` / xcodebuild pipeline is unstable.
abstract final class MacManualTerminalRecipe {
  MacManualTerminalRecipe._();

  static String _shellSingleQuoted(String s) =>
      "'${s.replaceAll("'", "'\\''")}'";

  static Future<String> _flutterBin() async {
    final ProcessResult w =
        await Process.run('which', <String>['flutter'], runInShell: false);
    if (w.exitCode == 0) {
      final String p = w.stdout.toString().trim();
      if (p.isNotEmpty) return p;
    }
    const List<String> candidates = <String>[
      '/opt/homebrew/bin/flutter',
      '/usr/local/bin/flutter',
    ];
    for (final String p in candidates) {
      if (await File(p).exists()) return p;
    }
    return 'flutter';
  }

  /// Returns `#` comments and **zsh/bash** commands (one per line).
  static Future<String> build({
    required FlutterProject project,
    NativeTerminalBuildDestination destination =
        NativeTerminalBuildDestination.macHost,
  }) async {
    final String root = project.rootPath.trim();
    final String qRoot = _shellSingleQuoted(root);
    final StringBuffer b = StringBuffer();
    // Enable `#` comments in zsh — silences the "command not found: #"
    // flood when the user pastes this block into the default macOS zsh.
    b.writeln(TerminalScriptHeader.zshCommentsEnableLine);
    for (final String line in TerminalScriptHeader.commentLines(
      scriptKind: 'Mac release build (manual)',
      extraLine: '한 줄씩 또는 블록 붙여넣기. 경로 따옴표 유지.',
    )) {
      b.writeln(line);
    }
    b.writeln('');

    if (project.kind == ProjectKind.flutter) {
      final String flutter = await _flutterBin();
      final String fq = _shellSingleQuoted(flutter);
      final String macAppBase = await MacosRunnerProductName.resolveDisplayName(
        projectRoot: root,
        pubspecPackageName: project.packageName,
      );
      b.writeln('cd $qRoot');
      b.writeln(
        r'export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"',
      );
      b.writeln(_macSigningSelfHealBlock());
      b.writeln('$fq pub get');
      // Two-step build:
      //   1) `flutter build macos --config-only` generates the xcconfig +
      //      Generated.xcconfig + Pods without actually invoking the build,
      //      so we can hand off to xcodebuild directly.
      //   2) `xcodebuild ... -allowProvisioningUpdates
      //      -allowProvisioningDeviceRegistration build`
      //      runs the actual build with the provisioning flags Apple's
      //      signing flow needs:
      //        · -allowProvisioningUpdates: lets Xcode create/refresh the
      //          provisioning profile when none matches `BUNDLE_ID`.
      //          Required when automatic signing is disabled.
      //        · -allowProvisioningDeviceRegistration: lets Xcode register
      //          *this Mac* as a development device in the Apple Developer
      //          account if it isn't already. Required for the very first
      //          local Mac build on a new account — otherwise xcodebuild
      //          says: 'Device "<name>" isn't registered in your developer
      //          account.'
      //      Plain `flutter build macos --release` does NOT forward either
      //      flag to xcodebuild and fails at one of these two checks.
      b.writeln('$fq build macos --release --config-only');
      b.writeln('xcodebuild \\');
      b.writeln('  -workspace macos/Runner.xcworkspace \\');
      b.writeln('  -scheme Runner \\');
      b.writeln('  -configuration Release \\');
      b.writeln('  -destination "platform=macOS" \\');
      b.writeln('  -derivedDataPath build/macos \\');
      b.writeln('  -allowProvisioningUpdates \\');
      b.writeln('  -allowProvisioningDeviceRegistration \\');
      b.writeln('  build');
      b.writeln(
        NativeTerminalPostBuild.shellAfterFlutterMacBuild(
          projectRoot: root,
          preferredAppBaseName: macAppBase,
        ),
      );
      return b.toString();
    }

    if (isNativeAppleBuildableKind(project.kind)) {
      final NativeXcodeLayout? layout = await resolveNativeXcodeLayout(
        root,
        destination: destination,
      );
      if (layout == null) {
        b.writeln('# Xcode 프로젝트를 찾지 못했습니다.');
        b.writeln('cd $qRoot');
        return b.toString();
      }
      final List<String> schemes = await listXcodeSchemes(
        workingDirectory: root,
        layout: layout,
      );
      final String? scheme = pickSchemeName(
        schemes,
        productHint: project.productName,
      );
      if (scheme == null) {
        b.writeln('# xcodebuild -list 에서 scheme 를 찾지 못했습니다.');
        b.writeln('cd $qRoot');
        return b.toString();
      }
      final String dd = derivedDataPathForDeleteFix(root);
      final String qScheme = _shellSingleQuoted(scheme);
      final String qDd = _shellSingleQuoted(dd);
      final AppleXcodebuildPlan plan =
          await AppleXcodebuildPolicy.planForNativeProject(
        projectRoot: root,
        layout: layout,
        destination: destination,
      );
      final String qDest = _shellSingleQuoted(plan.destinationArg);
      final List<String> tail =
          AppleXcodebuildPolicy.xcodebuildSigningAndBuildTail(plan);
      final String tailStr = tail.join(' ');
      b.writeln('cd $qRoot');
      b.writeln(
        r'export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"',
      );
      b.writeln(_macSigningSelfHealBlock());
      for (final String echo in plan.terminalEchoLines) {
        b.writeln('echo ${_shellSingleQuoted(echo)}');
      }
      if (layout.hasWorkspace) {
        b.writeln(
          'xcodebuild -workspace ${_shellSingleQuoted(layout.workspacePath!)} '
          '-scheme $qScheme -configuration Release '
          '-destination $qDest -derivedDataPath $qDd '
          '$tailStr',
        );
      } else {
        b.writeln(
          'xcodebuild -project ${_shellSingleQuoted(layout.projectPath!)} '
          '-scheme $qScheme -configuration Release '
          '-destination $qDest -derivedDataPath $qDd '
          '$tailStr',
        );
      }
      final bool iosDest = plan.targetsIosDevice;
      final String? appBase = hostAppNameFromScheme(scheme);
      b.writeln(
        NativeTerminalPostBuild.shellAfterBuild(
          derivedDataPath: dd,
          iosDestination: iosDest,
          preferredAppBaseName: appBase,
        ),
      );
      if (iosDest) {
        b.writeln(
          'echo ${_shellSingleQuoted('▌ iPhone 탭에서 실행한 빌드 — 폰 설치·실행까지 시도합니다.')}',
        );
      } else {
        b.writeln(
          'echo ${_shellSingleQuoted('▌ Mac 탭 — 빌드된 .app 을 이 Mac에서 실행합니다 (iPhone 설치 없음).')}',
        );
      }
      return b.toString();
    }

    b.writeln('# 이 프로젝트 종류는 Terminal 레시피를 지원하지 않습니다.');
    b.writeln('cd $qRoot');
    return b.toString();
  }

  /// Self-heal macOS Signing:
  /// - Reuses DEVELOPMENT_TEAM from ios pbxproj when macos target is missing.
  /// - Injects `DEVELOPMENT_TEAM` + `CODE_SIGN_STYLE = Automatic` to app configs.
  static String _macSigningSelfHealBlock() {
    return r'''
# === Delete Fix · macOS signing self-heal ===
DF_MAC_PBX="macos/Runner.xcodeproj/project.pbxproj"
if [ -f "$DF_MAC_PBX" ]; then
  DF_MAC_TEAM="$(
    /usr/bin/grep -Eo 'DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*[A-Z0-9]{10}[[:space:]]*;' "$DF_MAC_PBX" \
      | /usr/bin/head -n1 | /usr/bin/sed -E 's/.*=[[:space:]]*([A-Z0-9]{10}).*/\1/' || true
  )"
  if [ -z "$DF_MAC_TEAM" ] && [ -f "ios/Runner.xcodeproj/project.pbxproj" ]; then
    DF_MAC_TEAM="$(
      /usr/bin/grep -Eo 'DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*[A-Z0-9]{10}[[:space:]]*;' "ios/Runner.xcodeproj/project.pbxproj" \
        | /usr/bin/head -n1 | /usr/bin/sed -E 's/.*=[[:space:]]*([A-Z0-9]{10}).*/\1/' || true
    )"
  fi
  if [ -z "$DF_MAC_TEAM" ] && command -v security >/dev/null 2>&1; then
    DF_MAC_TEAM="$(security find-identity -v -p codesigning 2>/dev/null \
      | /usr/bin/sed -nE 's/.*\(([A-Z0-9]{10})\).*/\1/p' | /usr/bin/head -n1)"
  fi
  if [ -n "$DF_MAC_TEAM" ]; then
    echo "▌ Delete Fix self-heal: macOS DEVELOPMENT_TEAM=$DF_MAC_TEAM 자동 점검"
    /usr/bin/python3 - "$DF_MAC_PBX" "$DF_MAC_TEAM" <<'PY'
import re
import sys

pbx = sys.argv[1]
team = sys.argv[2].strip()
if not team:
    raise SystemExit(0)

with open(pbx, "r", encoding="utf-8", errors="ignore") as f:
    text = f.read()
lines = text.splitlines()
out = []
changed = False
in_bs = False
depth = 0
app_cfg = False
has_bundle = False
bundle_idx = None
has_team = False
has_code_sign = False

ext_re = re.compile(r'(Extension|Service|Widget|Tests|ContentBlocker|Monitor|Report)$', re.I)

def parse_bundle(line):
    m = re.search(r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*([^;]+);', line)
    if not m:
        return None
    return m.group(1).strip().replace('"', '')

def flush_block():
    global in_bs, depth, app_cfg, has_bundle, bundle_idx, has_team, has_code_sign, changed
    if in_bs and app_cfg and has_bundle:
        indent = "\t\t\t\t"
        if bundle_idx is not None and bundle_idx < len(out):
            indent = re.match(r'^\s*', out[bundle_idx]).group(0) or indent
        insert_at = (bundle_idx + 1) if bundle_idx is not None else len(out)
        if not has_team:
            out.insert(insert_at, f"{indent}DEVELOPMENT_TEAM = {team};")
            insert_at += 1
            changed = True
        if not has_code_sign:
            out.insert(insert_at, f"{indent}CODE_SIGN_STYLE = Automatic;")
            changed = True
    in_bs = False
    depth = 0
    app_cfg = False
    has_bundle = False
    bundle_idx = None
    has_team = False
    has_code_sign = False

for line in lines:
    t = line.strip()
    if t.startswith("buildSettings = {"):
        flush_block()
        in_bs = True
        depth = 1
        out.append(line)
        continue

    if in_bs:
        depth += t.count("{")
        depth -= t.count("}")
        if t.startswith("DEVELOPMENT_TEAM"):
            has_team = True
            if re.search(r'DEVELOPMENT_TEAM\s*=\s*(""|);', t):
                line = re.sub(r'DEVELOPMENT_TEAM\s*=\s*[^;]*;', f"DEVELOPMENT_TEAM = {team};", line)
                changed = True
        elif t.startswith("CODE_SIGN_STYLE"):
            has_code_sign = True
            if "Automatic" not in t:
                line = re.sub(r'CODE_SIGN_STYLE\s*=\s*[^;]*;', "CODE_SIGN_STYLE = Automatic;", line)
                changed = True

        if t.startswith("PRODUCT_BUNDLE_IDENTIFIER"):
            bid = parse_bundle(t)
            if bid and "${" not in bid and not ext_re.search(bid.split(".")[-1]):
                app_cfg = True
                has_bundle = True
                bundle_idx = len(out)
        out.append(line)
        if depth <= 0:
            flush_block()
        continue

    out.append(line)

flush_block()
if changed:
    with open(pbx, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")
    print("▌ Delete Fix self-heal: macOS pbxproj 서명 설정 자동 보정 완료")
else:
    print("▌ Delete Fix self-heal: macOS pbxproj 서명 설정 이미 정상")
PY
  else
    echo "▌ Delete Fix self-heal: DEVELOPMENT_TEAM 자동 감지 실패 — Xcode에서 Team 선택 필요"
  fi
fi
# === end macOS signing self-heal ===
''';
  }
}
