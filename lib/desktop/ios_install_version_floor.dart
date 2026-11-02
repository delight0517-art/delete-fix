/// Shared pre-install guard for locally built iOS apps.
///
/// The guard compares the built bundle's marketing version and build number
/// with the exact bundle installed on the selected device before any installer
/// route runs. Unknown device/version state fails closed.
abstract final class IosInstallVersionFloor {
  IosInstallVersionFloor._();

  static String bashHelperBlock() => r'''
# === Delete Fix · prevent installing an older iOS app over a newer one ===
_df_ios_install_version_floor() {
  /usr/bin/python3 - "$1" "$2" "$3" <<'PY'
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile

app, device, bundle = sys.argv[1:4]

def stop(message):
    print('✗ Delete Fix version guard: ' + message)
    raise SystemExit(1)

try:
    with open(app + '/Info.plist', 'rb') as source:
        built = plistlib.load(source)
except Exception as error:
    stop(f'빌드 Info.plist를 읽지 못함 ({type(error).__name__})')

if str(built.get('CFBundleIdentifier', '')).strip() != bundle:
    stop('빌드 번들 ID가 대상과 다름')

def version_pair(row):
    short = str(row.get('shortVersionString') or row.get('CFBundleShortVersionString') or row.get('version') or '').strip()
    build = str(row.get('buildVersion') or row.get('bundleVersion') or row.get('CFBundleVersion') or '').strip()
    return short, build

built_short, built_build = version_pair(built)
if not built_short or not built_build:
    stop('빌드의 앱 버전 또는 빌드 번호가 비어 있음')

try:
    with tempfile.NamedTemporaryFile(suffix='.json') as output:
        result = subprocess.run(
            ['xcrun', 'devicectl', 'device', 'info', 'apps', '--device', device,
             '--json-output', output.name],
            capture_output=True, text=True, timeout=35,
        )
        output.seek(0)
        device_json = output.read().decode('utf-8', errors='replace')
except Exception as error:
    stop(f'기기 설치 버전을 조회하지 못함 ({type(error).__name__})')
if result.returncode != 0:
    stop('기기 설치 버전을 조회하지 못함; 설치를 진행하지 않음')
try:
    installed_data = json.loads(device_json)
except Exception:
    stop('기기 앱 목록 JSON을 읽지 못함; 설치를 진행하지 않음')

found = None
def walk(node):
    global found
    if found is not None:
        return
    if isinstance(node, dict):
        bid = node.get('bundleIdentifier') or node.get('bundleID') or node.get('identifier')
        if str(bid or '').strip() == bundle:
            found = node
            return
        for value in node.values():
            walk(value)
    elif isinstance(node, list):
        for value in node:
            walk(value)
walk(installed_data)

if found is None:
    print('ℹ Delete Fix version guard: 같은 앱이 없어 새 설치로 진행')
    raise SystemExit(0)

installed_short, installed_build = version_pair(found)
pattern = re.compile(r'^v?(\d+(?:\.\d+)*)(?:-([^+]+))?$')
def parsed(short, build):
    match = pattern.fullmatch(short)
    if not match or not build or not re.fullmatch(r'\d+(?:\.\d+)*', build):
        return None
    core = tuple(int(part) for part in match.group(1).split('.'))
    pre = match.group(2)
    build_tuple = tuple(int(part) for part in build.split('.'))
    return core, pre, build_tuple

def compare(a, b):
    ac, ap, ab = a
    bc, bp, bb = b
    width = max(len(ac), len(bc))
    ac += (0,) * (width - len(ac))
    bc += (0,) * (width - len(bc))
    if ac != bc:
        return (ac > bc) - (ac < bc)
    if ap is None and bp is not None:
        return 1
    if ap is not None and bp is None:
        return -1
    if ap is not None and bp is not None:
        aa = ap.split('.')
        ba = bp.split('.')
        for index in range(max(len(aa), len(ba))):
            if index >= len(aa):
                return -1
            if index >= len(ba):
                return 1
            an = int(aa[index]) if aa[index].isdigit() else None
            bn = int(ba[index]) if ba[index].isdigit() else None
            if an is not None and bn is not None:
                order = (an > bn) - (an < bn)
            elif an is not None:
                order = -1
            elif bn is not None:
                order = 1
            else:
                order = (aa[index] > ba[index]) - (aa[index] < ba[index])
            if order:
                return order
    width = max(len(ab), len(bb))
    ab += (0,) * (width - len(ab))
    bb += (0,) * (width - len(bb))
    return (ab > bb) - (ab < bb)

built_version = parsed(built_short, built_build)
installed_version = parsed(installed_short, installed_build)
if built_version is None or installed_version is None:
    stop('버전 형식을 비교할 수 없음; 설치를 진행하지 않음')

built_label = f'{built_short}+{built_build}'
installed_label = f'{installed_short}+{installed_build}'
order = compare(built_version, installed_version)
if order < 0:
    stop(f'소스/빌드 {built_label}가 기기 {installed_label}보다 낮음; 더 최신 정본을 확인하세요')
if order == 0:
    if os.environ.get('DELETEFIX_ALLOW_SAME_VERSION') != '1':
        stop(f'후보 {built_label}가 설치본과 같아 업데이트가 아님; 명시적 재설치만 DELETEFIX_ALLOW_SAME_VERSION=1 허용')
    print(f'✓ Delete Fix explicit reinstall guard: 빌드 {built_label} = 기기 {installed_label}')
else:
    print(f'✓ Delete Fix update guard: 빌드 {built_label} > 기기 {installed_label}')
PY
}
# === end iOS version guard ===
''';
}
