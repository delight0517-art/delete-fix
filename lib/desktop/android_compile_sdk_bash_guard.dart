import 'android_compile_sdk_align_patch.dart';
import 'android_jvm_align_patch.dart';

/// Bash blocks embedded in generated Android Terminal scripts so **stale**
/// `job_*.sh` / `term_apk_*.sh` still apply the compileSdk floor before Gradle.
abstract final class AndroidCompileSdkBashGuard {
  AndroidCompileSdkBashGuard._();

  static const String _markerSnippet = 'DeleteFix: compileSdk 35 floor';
  static const String _jvmMarkerSnippet = 'DeleteFix: JVM 17 alignment';

  static String _gradleAfterEvaluateRepairBlock() => '''
_df_repair_gradle_after_evaluate_conflicts() {
  if [ ! -f android/build.gradle.kts ]; then
    return 0
  fi
  local changed=0
  if grep -q 'evaluationDependsOn' android/build.gradle.kts 2>/dev/null \\
      && grep -qF '$_markerSnippet' android/build.gradle.kts 2>/dev/null \\
      && grep -q 'afterEvaluate' android/build.gradle.kts 2>/dev/null \\
      && ! grep -q 'plugins.withId("com.android.library")' android/build.gradle.kts 2>/dev/null; then
    echo "▌ Delete Fix self-heal: compileSdk floor afterEvaluate → plugins.withId 교체"
    python3 - <<'DF_COMPILE_SDK_AE_PY'
import pathlib, re
p = pathlib.Path("android/build.gradle.kts")
t = p.read_text()
t = re.sub(
    r"\\n// DeleteFix: compileSdk \\d+ floor[^\\n]*\\n[\\s\\S]*?(?=\\n// DeleteFix:|\\ntasks\\.register|\\Z)",
    "",
    t,
)
safe = """${AndroidCompileSdkAlignPatch.ktsBlockForEmbed()}"""
p.write_text(t.rstrip() + "\\n" + safe + "\\n")
DF_COMPILE_SDK_AE_PY
    changed=1
  fi
  if grep -qF '$_jvmMarkerSnippet' android/build.gradle.kts 2>/dev/null; then
    local jvm_fix=0
    if grep -q 'plugins.withId("com.android.library")' android/build.gradle.kts 2>/dev/null \\
        && grep -q 'compileOptions' android/build.gradle.kts 2>/dev/null; then
      jvm_fix=1
    elif grep -q 'evaluationDependsOn' android/build.gradle.kts 2>/dev/null \\
        && grep -q 'afterEvaluate' android/build.gradle.kts 2>/dev/null \\
        && ! grep -q 'if (name == "app") return@subprojects' android/build.gradle.kts 2>/dev/null; then
      jvm_fix=1
    fi
    if [ "\$jvm_fix" -eq 1 ]; then
      echo "▌ Delete Fix self-heal: JVM 블록 → task-only (:app 제외) 교체"
      python3 - <<'DF_JVM_AE_PY'
import pathlib
p = pathlib.Path("android/build.gradle.kts")
t = p.read_text()
marker = "// DeleteFix: JVM 17 alignment for all modules"
start = t.find(marker)
if start >= 0:
    sub = t.find("subprojects {", start)
    if sub >= 0:
        depth = 0
        end = sub
        for i, ch in enumerate(t[sub:], start=sub):
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    end = i + 1
                    break
        cut = start
        if cut > 0 and t[cut - 1] == "\\n":
            cut -= 1
        safe = """${AndroidJvmAlignPatch.tasksOnlyKtsBlockForEmbed()}"""
        t = t[:cut].rstrip() + "\\n" + safe + "\\n" + t[end:].lstrip()
        p.write_text(t)
DF_JVM_AE_PY
      changed=1
    fi
  fi
  return "\$changed"
}
''';

  /// Idempotent patch + optional one retry when AppCompat resource linking fails.
  static String preFlutterBuildAndRetryBlock({
    String flutterInvoke = 'flutter',
    String extraFlutterArgs = '',
  }) {
    return '''
# ── Delete Fix: compileSdk floor (flutter_inappwebview AppCompat) ──
${_gradleAfterEvaluateRepairBlock()}
_df_apply_compile_sdk_floor() {
  local m="$_markerSnippet"
  if [ ! -d android ]; then
    return 0
  fi
  _df_repair_gradle_after_evaluate_conflicts >/dev/null 2>&1 || true
  if [ -f android/build.gradle.kts ] && grep -qF 'BaseExtension>()?.apply' android/build.gradle.kts 2>/dev/null \\
      && grep -qE 'compileSdk \\?:|compileSdk =' android/build.gradle.kts 2>/dev/null; then
    echo "▌ Delete Fix self-heal: 잘못된 compileSdk 블록 제거 (BaseExtension → compileSdkVersion)"
    python3 - <<'DF_STRIP_COMPILE_SDK_PY'
import pathlib, re
p = pathlib.Path("android/build.gradle.kts")
t = p.read_text()
t = re.sub(
    r"\\n// DeleteFix: compileSdk \\d+ floor[^\\n]*\\n[\\s\\S]*?(?=\\n// DeleteFix:|\\ntasks\\.register|\\Z)",
    "",
    t,
)
p.write_text(t.rstrip() + "\\n")
DF_STRIP_COMPILE_SDK_PY
  fi
  if [ -f android/build.gradle.kts ] && grep -qF "\$m" android/build.gradle.kts \\
      && grep -q 'evaluationDependsOn' android/build.gradle.kts 2>/dev/null \\
      && grep -q 'afterEvaluate' android/build.gradle.kts 2>/dev/null \\
      && ! grep -q 'plugins.withId("com.android.library")' android/build.gradle.kts 2>/dev/null; then
    echo "▌ Delete Fix self-heal: compileSdk 35 floor — afterEvaluate 블록을 plugins.withId 로 교체"
    _df_repair_gradle_after_evaluate_conflicts
    return 0
  fi
  if [ -f android/build.gradle.kts ] && ! grep -qF "\$m" android/build.gradle.kts; then
    echo "▌ Delete Fix self-heal: android/build.gradle.kts 에 compileSdk 35 floor 추가"
    cat >> android/build.gradle.kts <<'DF_COMPILE_SDK_KTS'
${AndroidCompileSdkAlignPatch.ktsBlockForEmbed()}
DF_COMPILE_SDK_KTS
    return 0
  fi
  if [ -f android/build.gradle ] && ! grep -qF "\$m" android/build.gradle; then
    echo "▌ Delete Fix self-heal: android/build.gradle 에 compileSdk 35 floor 추가"
    cat >> android/build.gradle <<'DF_COMPILE_SDK_GROOVY'
${AndroidCompileSdkAlignPatch.groovyBlockForEmbed()}
DF_COMPILE_SDK_GROOVY
  fi
}
_df_apply_compile_sdk_floor

_df_flutter_build_apk_once() {
  DF_BUILD_STARTED=\$(date +%s)
  $flutterInvoke build apk --release$extraFlutterArgs
  return \$?
}

_df_flutter_build_apk_with_appcompat_heal() {
  _df_apply_compile_sdk_floor
  _df_flutter_build_apk_once
  local code=\$?
  if [ "\$code" -ne 0 ]; then
    echo "▌ Delete Fix self-heal: Gradle 실패 — afterEvaluate/compileSdk 자동 교체 후 APK 빌드 1회 재시도"
    _df_repair_gradle_after_evaluate_conflicts
    _df_apply_compile_sdk_floor
    _df_flutter_build_apk_once
    code=\$?
  fi
  return "\$code"
}

set +e
_df_flutter_build_apk_with_appcompat_heal
FLUTTER_CODE=\$?
set -e
if [ "\$FLUTTER_CODE" -ne 0 ]; then
  if find build/app/outputs -type f -name '*.apk' 2>/dev/null \\
      | grep -vi debug | grep -Ei 'release' | grep -q .; then
    echo "▌ Delete Fix self-heal: Flutter exit \$FLUTTER_CODE — flavor/release APK 는 이미 있음 (app-release.apk 아님) · 설치 계속"
    FLUTTER_CODE=0
  fi
fi
if [ "\$FLUTTER_CODE" -ne 0 ]; then
  echo "FAIL: flutter build apk exit \$FLUTTER_CODE"
  echo "HINT: Gradle 오류를 고친 뒤 다시 실행하세요. **예전 APK는 설치하지 않습니다.**"
  exit 1
fi
'''.trim();
  }

  /// Same compileSdk self-heal as APK, but `flutter build appbundle --release`.
  static String preFlutterAppbundleBuildAndRetryBlock({
    String flutterInvoke = 'flutter',
    String extraFlutterArgs = '',
  }) {
    return '''
# ── Delete Fix: compileSdk floor (Play Store AAB) ──
${_gradleAfterEvaluateRepairBlock()}
_df_apply_compile_sdk_floor() {
  local m="$_markerSnippet"
  if [ ! -d android ]; then
    return 0
  fi
  _df_repair_gradle_after_evaluate_conflicts >/dev/null 2>&1 || true
  if [ -f android/build.gradle.kts ] && grep -qF 'BaseExtension>()?.apply' android/build.gradle.kts 2>/dev/null \\
      && grep -qE 'compileSdk \\?:|compileSdk =' android/build.gradle.kts 2>/dev/null; then
    echo "▌ Delete Fix self-heal: 잘못된 compileSdk 블록 제거 (BaseExtension → compileSdkVersion)"
    python3 - <<'DF_STRIP_COMPILE_SDK_PY'
import pathlib, re
p = pathlib.Path("android/build.gradle.kts")
t = p.read_text()
t = re.sub(
    r"\\n// DeleteFix: compileSdk \\d+ floor[^\\n]*\\n[\\s\\S]*?(?=\\n// DeleteFix:|\\ntasks\\.register|\\Z)",
    "",
    t,
)
p.write_text(t.rstrip() + "\\n")
DF_STRIP_COMPILE_SDK_PY
  fi
  if [ -f android/build.gradle.kts ] && grep -qF "\$m" android/build.gradle.kts \\
      && grep -q 'evaluationDependsOn' android/build.gradle.kts 2>/dev/null \\
      && grep -q 'afterEvaluate' android/build.gradle.kts 2>/dev/null \\
      && ! grep -q 'plugins.withId("com.android.library")' android/build.gradle.kts 2>/dev/null; then
    echo "▌ Delete Fix self-heal: compileSdk 35 floor — afterEvaluate 블록을 plugins.withId 로 교체"
    _df_repair_gradle_after_evaluate_conflicts
    return 0
  fi
  if [ -f android/build.gradle.kts ] && ! grep -qF "\$m" android/build.gradle.kts; then
    echo "▌ Delete Fix self-heal: android/build.gradle.kts 에 compileSdk 35 floor 추가"
    cat >> android/build.gradle.kts <<'DF_COMPILE_SDK_KTS'
${AndroidCompileSdkAlignPatch.ktsBlockForEmbed()}
DF_COMPILE_SDK_KTS
    return 0
  fi
  if [ -f android/build.gradle ] && ! grep -qF "\$m" android/build.gradle; then
    echo "▌ Delete Fix self-heal: android/build.gradle 에 compileSdk 35 floor 추가"
    cat >> android/build.gradle <<'DF_COMPILE_SDK_GROOVY'
${AndroidCompileSdkAlignPatch.groovyBlockForEmbed()}
DF_COMPILE_SDK_GROOVY
  fi
}
_df_apply_compile_sdk_floor

_df_flutter_build_aab_once() {
  DF_BUILD_STARTED=\$(date +%s)
  $flutterInvoke build appbundle --release$extraFlutterArgs
  return \$?
}

_df_flutter_build_aab_with_appcompat_heal() {
  _df_apply_compile_sdk_floor
  _df_flutter_build_aab_once
  local code=\$?
  if [ "\$code" -ne 0 ]; then
    echo "▌ Delete Fix self-heal: Gradle 실패 — afterEvaluate/compileSdk 자동 교체 후 AAB 빌드 1회 재시도"
    _df_repair_gradle_after_evaluate_conflicts
    _df_apply_compile_sdk_floor
    _df_flutter_build_aab_once
    code=\$?
  fi
  return "\$code"
}

set +e
_df_flutter_build_aab_with_appcompat_heal
FLUTTER_CODE=\$?
set -e
if [ "\$FLUTTER_CODE" -ne 0 ]; then
  if find build/app/outputs/bundle -type f -name '*.aab' 2>/dev/null \\
      | grep -vi debug | grep -Ei 'release' | grep -q .; then
    echo "▌ Delete Fix self-heal: Flutter exit \$FLUTTER_CODE — flavor/release AAB 는 이미 있음 · 복사 계속"
    FLUTTER_CODE=0
  fi
fi
if [ "\$FLUTTER_CODE" -ne 0 ]; then
  echo "FAIL: flutter build appbundle exit \$FLUTTER_CODE"
  echo "HINT: Gradle 오류를 고친 뒤 다시 실행하세요."
  exit 1
fi
'''.trim();
  }
}
