#!/usr/bin/env python3
"""Increment the build number for a Flutter (pubspec.yaml) or native iOS (project.yml) project."""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path


_PUBSPEC_VERSION_RE = re.compile(
    r'^(version:\s*[0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)(\s*(?:#.*)?)$',
    re.MULTILINE,
)
_PROJECT_YML_BUILD_RE = re.compile(
    r'^(\s*CURRENT_PROJECT_VERSION:\s*["\']?)([0-9]+)(["\']?\s*(?:#.*)?)$',
    re.MULTILINE,
)


def bump_project_version(project_root: Path) -> dict[str, object]:
    """Increment the build number in-place and return summary metadata."""
    root = project_root.resolve()
    if not root.is_dir():
        return {'bumped': False, 'reason': f'project root not found: {root}'}

    pubspec = root / 'pubspec.yaml'
    if pubspec.is_file():
        text = pubspec.read_text(encoding='utf-8')
        match = _PUBSPEC_VERSION_RE.search(text)
        if not match:
            return {'bumped': False, 'reason': 'pubspec.yaml missing version: x.y.z+N'}
        old_build = int(match.group(2))
        new_build = old_build + 1
        updated_pubspec = (
            text[:match.start()]
            + f'{match.group(1)}+{new_build}{match.group(3)}'
            + text[match.end():]
        )
        pubspec.write_text(updated_pubspec, encoding='utf-8')
        modified_files = [str(pubspec)]

        release_info = root / 'lib' / 'core' / 'constants' / 'app_release_info.dart'
        if release_info.is_file():
            info_text = release_info.read_text(encoding='utf-8')
            pattern = re.compile(
                rf"(buildNumber\s*=\s*['\"]){old_build}(['\"])"
            )
            if pattern.search(info_text):
                release_info.write_text(
                    pattern.sub(rf'\g<1>{new_build}\g<2>', info_text, count=1),
                    encoding='utf-8',
                )
                modified_files.append(str(release_info))

        return {
            'bumped': True,
            'kind': 'flutter',
            'from': str(old_build),
            'to': str(new_build),
            'files': modified_files,
        }

    project_yml = root / 'project.yml'
    if project_yml.is_file():
        text = project_yml.read_text(encoding='utf-8')
        match = _PROJECT_YML_BUILD_RE.search(text)
        if not match:
            return {'bumped': False, 'reason': 'project.yml missing CURRENT_PROJECT_VERSION'}
        old_build = int(match.group(2))
        new_build = old_build + 1
        updated_yml = (
            text[:match.start()]
            + f'{match.group(1)}{new_build}{match.group(3)}'
            + text[match.end():]
        )
        project_yml.write_text(updated_yml, encoding='utf-8')
        return {
            'bumped': True,
            'kind': 'xcodegen',
            'from': str(old_build),
            'to': str(new_build),
            'files': [str(project_yml)],
        }

    return {'bumped': False, 'reason': 'neither pubspec.yaml nor project.yml found'}


def main() -> int:
    parser = argparse.ArgumentParser(description='Bump project build number by +1.')
    parser.add_argument('--project-root', required=True, help='Project root directory')
    args = parser.parse_args()

    result = bump_project_version(Path(args.project_root))
    print(json.dumps(result, ensure_ascii=False))
    return 0 if result.get('bumped') else 1


if __name__ == '__main__':
    sys.exit(main())
