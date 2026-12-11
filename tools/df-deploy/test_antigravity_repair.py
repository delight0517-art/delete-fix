#!/usr/bin/env python3
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import antigravity_repair as ar  # noqa: E402
import repair_providers as providers  # noqa: E402


def _make_paths(tmp: Path) -> ar.RepairPaths:
    df_dir = tmp / '.deletefix'
    logs_root = tmp / 'Library/Logs/Delete Fix'
    return ar.RepairPaths(
        df_dir=df_dir,
        backlog_json=df_dir / 'debug_backlog.json',
        projects_json=df_dir / 'projects.json',
        auto_update_json=df_dir / 'auto-update.json',
        lock_file=df_dir / 'antigravity-repair.lock',
        logs_root=logs_root,
        backlog_md=logs_root / 'debug_backlog.md',
        repair_reports_dir=logs_root / 'antigravity_repairs',
        deploy_logs_dir=df_dir / 'logs',
        df_deploy=tmp / 'df-deploy',
    )


def _init_git_repo(repo: Path) -> str:
    repo.mkdir(parents=True, exist_ok=True)
    subprocess.run(['/usr/bin/git', '-C', str(repo), 'init'], check=True, capture_output=True)
    subprocess.run(['/usr/bin/git', '-C', str(repo), 'config', 'user.email', 'test@example.com'], check=True, capture_output=True)
    subprocess.run(['/usr/bin/git', '-C', str(repo), 'config', 'user.name', 'Test'], check=True, capture_output=True)
    (repo / 'pubspec.yaml').write_text('name: demo\nversion: 1.0.0+1\n', encoding='utf-8')
    subprocess.run(['/usr/bin/git', '-C', str(repo), 'add', '.'], check=True, capture_output=True)
    subprocess.run(['/usr/bin/git', '-C', str(repo), 'commit', '-m', 'init'], check=True, capture_output=True)
    return subprocess.run(
        ['/usr/bin/git', '-C', str(repo), 'rev-parse', 'HEAD'],
        check=True, capture_output=True, text=True,
    ).stdout.strip()


class AntigravityRepairTests(unittest.TestCase):
    def test_signing_repair_prompt_uses_only_existing_moasis_session(self):
        prompt = ar.build_antigravity_prompt(
            job_title='Doctor AI iOS signing',
            project_root='/project',
            only_chat_error='Provisioning profile missing HealthKit entitlement',
        )

        self.assertIn('현재 세션에 M-Oasis MCP가 제공될 때만', prompt)
        self.assertIn('3F Browser의 Focus Fence 허용', prompt)
        self.assertIn('MCP/3F가 오프라인·미가용이거나 정책이 거부하면', prompt)
        self.assertIn('재로그인·계정 전환·자격 증명 재설정을 요구하지 마세요', prompt)
        self.assertIn('Apple Team ID/인증서/권한을 추측하거나 임의로 생성하지 마세요', prompt)

    def test_build_clean_env_strips_antigravity_vars(self):
        with mock.patch.dict(os.environ, {
            'ANTIGRAVITY_LS_ADDRESS': 'localhost:1234',
            'ANTIGRAVITY_CSRF_TOKEN': 'secret',
            'ANTIGRAVITY_CONVERSATION_ID': 'conv-1',
            'ANTIGRAVITY_AGENT': '1',
            'PATH': '/usr/bin:/bin',
        }, clear=True):
            env = ar.build_clean_env()
        for key in ar.STRIP_ENV_KEYS:
            self.assertNotIn(key, env)
        self.assertIn('.local/bin', env['PATH'])

    def test_primary_model_invocation_and_verified_edit(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            paths = _make_paths(tmp)
            repo = tmp / 'repo'
            _init_git_repo(repo)
            seen_cmds = []

            real_run = subprocess.run

            def fake_run(cmd, cwd=None, env=None, capture_output=None, text=None, timeout=None):
                if not cmd or 'agy' not in str(cmd[0]):
                    return real_run(cmd, cwd=cwd, env=env, capture_output=capture_output, text=text, timeout=timeout)
                seen_cmds.append(cmd)
                (Path(cwd) / 'pubspec.yaml').write_text('name: demo\nversion: 1.0.0+2\n', encoding='utf-8')
                payload = json.dumps({
                    'conversation_id': 'conv-primary',
                    'status': 'SUCCESS',
                    'response': 'pubspec.yaml 빌드 번호를 2로 올렸습니다.',
                })
                return subprocess.CompletedProcess(cmd, 0, stdout=payload + '\n', stderr='')

            with mock.patch.object(ar, 'resolve_agy_bin', return_value='/usr/local/bin/agy'), \
                 mock.patch.object(ar.subprocess, 'run', side_effect=fake_run):
                res = ar.run_agy_with_fallback(
                    paths=paths,
                    project_root=str(repo),
                    job_title='demo build',
                    session_id='ses_1',
                    only_chat_error='HTTP 503',
                )

            self.assertTrue(res['ok'])
            self.assertTrue(res['fixed'])
            self.assertFalse(res['fallbackUsed'])
            self.assertEqual(res['modelUsed'], ar.PRIMARY_MODEL)
            self.assertEqual(res['changedFiles'], ['pubspec.yaml'])
            self.assertEqual(len(seen_cmds), 1)
            self.assertNotIn('--effort', seen_cmds[0])
            self.assertIn('--mode', seen_cmds[0])
            idx = seen_cmds[0].index('--mode')
            self.assertEqual(seen_cmds[0][idx + 1], 'accept-edits')
            self.assertEqual(seen_cmds[0][-2], '-p')

    def test_fallback_to_hydrogen_high_when_primary_fails(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            paths = _make_paths(tmp)
            repo = tmp / 'repo'
            _init_git_repo(repo)
            calls = []

            real_run = subprocess.run

            def fake_run(cmd, cwd=None, env=None, capture_output=None, text=None, timeout=None):
                if not cmd or 'agy' not in str(cmd[0]):
                    return real_run(cmd, cwd=cwd, env=env, capture_output=capture_output, text=text, timeout=timeout)
                model = cmd[cmd.index('--model') + 1]
                calls.append(model)
                if model == ar.PRIMARY_MODEL:
                    err_json = json.dumps({'status': 'ERROR', 'error': 'quota exhausted'})
                    return subprocess.CompletedProcess(cmd, 1, stdout=err_json + '\n', stderr='')
                (Path(cwd) / 'pubspec.yaml').write_text('name: demo\nversion: 1.0.0+2\n', encoding='utf-8')
                ok_json = json.dumps({
                    'conversation_id': 'conv-fallback',
                    'status': 'SUCCESS',
                    'response': '수정 완료',
                })
                return subprocess.CompletedProcess(cmd, 0, stdout='warning: note\n' + ok_json + '\n', stderr='')

            with mock.patch.object(ar, 'resolve_agy_bin', return_value='/usr/local/bin/agy'), \
                 mock.patch.object(ar.subprocess, 'run', side_effect=fake_run):
                res = ar.run_agy_with_fallback(
                    paths=paths,
                    project_root=str(repo),
                    job_title='demo build',
                    session_id='ses_2',
                )

            self.assertEqual(calls, [ar.PRIMARY_MODEL, ar.FALLBACK_MODEL])
            self.assertTrue(res['ok'])
            self.assertTrue(res['fixed'])
            self.assertTrue(res['fallbackUsed'])
            self.assertEqual(res['modelUsed'], ar.FALLBACK_MODEL)
            self.assertIn('quota exhausted', res['primaryError'])
            self.assertEqual(res['changedFiles'], ['pubspec.yaml'])

    def test_router_exhaustion_uses_chatgpt_and_applies_a_checked_proposal(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            repo = tmp / 'repo'
            _init_git_repo(repo)
            patch = (
                'diff --git a/pubspec.yaml b/pubspec.yaml\n'
                '--- a/pubspec.yaml\n+++ b/pubspec.yaml\n'
                '@@ -1,2 +1,2 @@\n name: demo\n'
                '-version: 1.0.0+1\n+version: 1.0.0+2\n'
            )
            with mock.patch.object(ar, 'resolve_agy_bin', return_value='/usr/local/bin/agy'), \
                 mock.patch.object(ar, '_invoke_single_agy', return_value={
                     'ok': False, 'model': 'Gemini', 'error': 'quota exhausted',
                 }) as gemini, \
                 mock.patch.object(ar, 'router_proposal', return_value={
                     'ok': False, 'model': 'Only Chat Account Router', 'error': 'unavailable',
                 }) as router, \
                 mock.patch.object(ar, 'codex_proposal', return_value={
                     'ok': True, 'model': 'ChatGPT · signed-in Codex',
                     'response': json.dumps({'summary': 'Fixed version', 'patch': patch}),
                 }) as codex:
                result = ar.run_agy_with_fallback(
                    paths=_make_paths(tmp), project_root=str(repo), job_title='test', session_id='t',
                )
            self.assertEqual(gemini.call_count, 2)
            router.assert_called_once()
            codex.assert_called_once()
            self.assertTrue(result['fixed'])
            self.assertEqual(result['modelUsed'], 'ChatGPT · signed-in Codex')
            self.assertEqual(result['changedFiles'], ['pubspec.yaml'])
            self.assertIn('version: 1.0.0+2', (repo / 'pubspec.yaml').read_text())

    def test_router_is_used_without_antigravity_and_blocks_creation(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            repo = tmp / 'repo'
            _init_git_repo(repo)
            patch = (
                'diff --git a/unrequested b/unrequested\n'
                'new file mode 100644\n--- /dev/null\n+++ b/unrequested\n'
                '@@ -0,0 +1 @@\n+not an authorized file\n'
            )
            with mock.patch.object(ar, 'resolve_agy_bin', return_value=None), \
                 mock.patch.object(ar, 'router_proposal', return_value={
                     'ok': True, 'model': 'Only Chat Account Router',
                     'response': json.dumps({'summary': 'Invalid', 'patch': patch}),
                 }) as router, mock.patch.object(ar, 'codex_proposal') as codex:
                result = ar.run_agy_with_fallback(
                    paths=_make_paths(tmp), project_root=str(repo), job_title='test', session_id='t',
                )
            router.assert_called_once()
            codex.assert_not_called()
            self.assertFalse(result['fixed'])
            self.assertFalse((repo / 'unrequested').exists())
            self.assertIn('existing text files', result['error'])

    def test_provider_that_modified_source_does_not_trigger_another_provider(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            repo = tmp / 'repo'
            _init_git_repo(repo)

            def incomplete_edit(**_):
                (repo / 'pubspec.yaml').write_text('name: demo\nversion: 1.0.0+2\n')
                return {'ok': False, 'model': 'Gemini', 'error': 'quota exhausted'}

            with mock.patch.object(ar, 'resolve_agy_bin', return_value='/usr/local/bin/agy'), \
                 mock.patch.object(ar, '_invoke_single_agy', side_effect=incomplete_edit) as gemini, \
                 mock.patch.object(ar, 'router_proposal') as router, \
                 mock.patch.object(ar, 'codex_proposal') as codex:
                result = ar.run_agy_with_fallback(
                    paths=_make_paths(tmp), project_root=str(repo), job_title='test', session_id='t',
                )
            gemini.assert_called_once()
            router.assert_not_called()
            codex.assert_not_called()
            self.assertFalse(result['fixed'])
            self.assertEqual(result['changedFiles'], ['pubspec.yaml'])

    def test_router_uses_an_explicit_gpt_model_and_read_only_tools(self):
        status = {'routerModels': ['gpt-oss:20b', 'ollama/qwen', 'gpt-6-luna'],
                  'accountRouterReadiness': {'connected': True, 'available': None}}
        events = (
            b'data: {"type":"message_delta","delta":"proposal"}\n'
            b'data: {"type":"turn_complete"}\n'
            b'data: [DONE]\n'
        )
        with mock.patch.object(providers._HTTP, 'open', side_effect=[
            io.BytesIO(json.dumps(status).encode()), io.BytesIO(events),
        ]) as request:
            result = providers.router_proposal(project_root='/repo', prompt='test', timeout_seconds=10)
        self.assertTrue(result['ok'])
        body = json.loads(request.call_args.args[0].data)
        self.assertEqual(body['modelSelection'], 'account-router:gpt-6-luna')
        self.assertEqual(body['allowedTools'], ['read_file'])
        self.assertEqual(body['approvalPolicy'], 'read-only')
        self.assertNotIn('workspaceWriteApproval', body)

    def test_router_does_not_dispatch_when_only_local_models_exist(self):
        status = {'routerModels': ['gpt-oss:20b', 'ollama/qwen'],
                  'accountRouterReadiness': {'connected': True}}
        with mock.patch.object(providers._HTTP, 'open', return_value=io.BytesIO(json.dumps(status).encode())) as request:
            result = providers.router_proposal(project_root='/repo', prompt='test', timeout_seconds=10)
        self.assertFalse(result['ok'])
        request.assert_called_once()

    def test_no_changes_and_apple_login_marker_semantics(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            paths = _make_paths(tmp)
            repo = tmp / 'repo'
            _init_git_repo(repo)

            real_run = subprocess.run

            def fake_no_edit(cmd, cwd=None, env=None, capture_output=None, text=None, timeout=None):
                if not cmd or 'agy' not in str(cmd[0]):
                    return real_run(cmd, cwd=cwd, env=env, capture_output=capture_output, text=text, timeout=timeout)
                return subprocess.CompletedProcess(
                    cmd, 0,
                    stdout=json.dumps({'conversation_id': 'c1', 'status': 'SUCCESS', 'response': '아무것도 안 바꿈'}) + '\n',
                    stderr='',
                )

            with mock.patch.object(ar, 'resolve_agy_bin', return_value='/usr/local/bin/agy'), \
                 mock.patch.object(ar.subprocess, 'run', side_effect=fake_no_edit):
                res = ar.run_agy_with_fallback(
                    paths=paths, project_root=str(repo), job_title='t', session_id='s_noedit',
                )
            self.assertTrue(res['ok'])
            self.assertFalse(res['fixed'])
            self.assertEqual(res['changedFiles'], [])

            def fake_apple_login(cmd, cwd=None, env=None, capture_output=None, text=None, timeout=None):
                if not cmd or 'agy' not in str(cmd[0]):
                    return real_run(cmd, cwd=cwd, env=env, capture_output=capture_output, text=text, timeout=timeout)
                # Even if an accidental edit occurred, apple login marker marks fixed=False
                (Path(cwd) / 'pubspec.yaml').write_text('name: demo\nversion: 1.0.0+9\n', encoding='utf-8')
                return subprocess.CompletedProcess(
                    cmd, 0,
                    stdout=json.dumps({
                        'conversation_id': 'c2',
                        'status': 'SUCCESS',
                        'response': f'로그인 필요\n{ar.APPLE_LOGIN_MARKER}',
                    }) + '\n',
                    stderr='',
                )

            with mock.patch.object(ar, 'resolve_agy_bin', return_value='/usr/local/bin/agy'), \
                 mock.patch.object(ar.subprocess, 'run', side_effect=fake_apple_login):
                res2 = ar.run_agy_with_fallback(
                    paths=paths, project_root=str(repo), job_title='t', session_id='s_apple',
                )
            self.assertTrue(res2['appleLoginRequired'])
            self.assertFalse(res2['fixed'])

    def test_sync_backlog_dedup_missing_external_and_auto_update_import(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            paths = _make_paths(tmp)
            repo_a = tmp / 'repo_a'
            repo_b = tmp / 'repo_b'
            repo_c = tmp / 'repo_c'
            head_a = _init_git_repo(repo_a)
            head_b = _init_git_repo(repo_b)
            head_c = _init_git_repo(repo_c)

            paths.df_dir.mkdir(parents=True, exist_ok=True)
            paths.logs_root.mkdir(parents=True, exist_ok=True)
            paths.projects_json.write_text(json.dumps({
                'version': 1,
                'projects': {
                    'projA': {'rootPath': str(repo_a), 'platform': 'ios', 'bundleId': 'com.a', 'deviceId': 'd1'},
                    'projB': {'rootPath': str(repo_b), 'platform': 'ios', 'bundleId': 'com.b', 'deviceId': 'd1'},
                    'projC': {'rootPath': str(repo_c), 'platform': 'native_ios', 'bundleId': 'com.c', 'deviceId': 'd1'},
                },
            }))
            now = int(time.time())
            paths.auto_update_json.write_text(json.dumps({
                'projA': {'status': 'skip', 'built_at': now + 60, 'built_head': head_a},
                'projB': {'status': 'failed-known', 'failed_head': head_b, 'reason': 'already failed'},
                'projC': {'status': 'failed-known', 'failed_head': head_c, 'reason': 'changed binary needs newer version'},
            }))
            paths.backlog_json.write_text(json.dumps([
                {
                    'id': 'dbg_missing',
                    'recordedAt': '2026-12-01T10:00:00',
                    'status': 'pending_debug',
                    'sessionId': 's_missing',
                    'jobTitle': 'missing',
                    'projectRoot': str(tmp / 'does_not_exist'),
                    'error': 'err',
                },
                {
                    'id': 'dbg_resolved',
                    'recordedAt': '2026-12-01T10:00:00',
                    'status': 'pending_debug',
                    'sessionId': 's_a',
                    'jobTitle': 'projA',
                    'projectRoot': str(repo_a),
                    'error': 'HTTP 503',
                },
                {
                    'id': 'dbg_b_old',
                    'recordedAt': '2026-12-02T10:00:00',
                    'status': 'pending_debug',
                    'sessionId': 's_b1',
                    'jobTitle': 'projB old',
                    'projectRoot': str(repo_b),
                    'error': 'provider_failure',
                },
                {
                    'id': 'dbg_b_new',
                    'recordedAt': '2026-12-03T10:00:00',
                    'status': 'pending_debug',
                    'sessionId': 's_b2',
                    'jobTitle': 'projB new',
                    'projectRoot': str(repo_b),
                    'error': 'model_unavailable',
                },
            ]))

            entries = ar.sync_backlog(paths, sync_auto_update=True)
            by_id = {e['id']: e for e in entries}
            self.assertEqual(by_id['dbg_missing']['status'], 'skipped_missing_project')
            self.assertEqual(by_id['dbg_resolved']['status'], 'resolved_externally')
            self.assertEqual(by_id['dbg_b_old']['status'], 'superseded')
            self.assertEqual(by_id['dbg_b_new']['status'], 'pending_debug')

            # projC was unfixed in auto-update.json and not in backlog -> imported!
            imported = [e for e in entries if e.get('projectName') == 'projC']
            self.assertEqual(len(imported), 1)
            self.assertEqual(imported[0]['status'], 'pending_debug')
            self.assertEqual(imported[0]['failedHead'], head_c)

    def test_clear_auto_update_and_trigger_df_deploy(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            paths = _make_paths(tmp)
            repo = tmp / 'repo'
            head = _init_git_repo(repo)
            paths.df_dir.mkdir(parents=True, exist_ok=True)
            paths.df_deploy.write_text('#!/bin/sh\nexit 0\n', encoding='utf-8')
            paths.df_deploy.chmod(0o755)
            paths.projects_json.write_text(json.dumps({
                'version': 1,
                'projects': {
                    'risesync': {'rootPath': str(repo), 'platform': 'native_ios', 'bundleId': 'com.r', 'deviceId': 'd1'},
                },
            }))
            paths.auto_update_json.write_text(json.dumps({
                'risesync': {'status': 'failed-known', 'failed_head': head, 'failed_at': 123, 'transient': 2},
            }))

            cleared = ar.clear_auto_update_failure(paths, str(repo))
            self.assertEqual(cleared, ['risesync'])
            st = json.loads(paths.auto_update_json.read_text())
            self.assertEqual(st['risesync']['status'], 'repaired-pending-build')
            self.assertNotIn('failed_head', st['risesync'])

            with mock.patch.object(ar, '_is_build_running', return_value=False), \
                 mock.patch.object(ar, '_notify_macos'):
                trig = ar.trigger_df_deploy(paths, str(repo))
            self.assertTrue(trig['triggered'])
            self.assertEqual(trig['results'][0]['returncode'], 0)
            st2 = json.loads(paths.auto_update_json.read_text())
            self.assertEqual(st2['risesync']['status'], 'built')
            self.assertEqual(st2['risesync']['built_head'], head)

    def test_lock_prevents_concurrent_drain(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            paths = _make_paths(tmp)
            with ar._acquire_lock(paths.lock_file, wait_seconds=0.0) as locked:
                self.assertTrue(locked)
                res = ar.drain_backlog(paths=paths)
                self.assertEqual(res.get('skipped'), 'locked')


if __name__ == '__main__':
    unittest.main()
