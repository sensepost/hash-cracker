"""Execute campaigns with controlled crashes, native stops and mutable pots."""
import json
import os
import re
import shlex
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

from rule_files import rule_file_count

REPO = Path(__file__).resolve().parents[1]

FAKE_HASHCAT = '''#!/usr/bin/env python3
import json, os, pathlib, signal, sys
root = pathlib.Path(os.environ['FIXTURE_ROOT'])
log = root / 'calls'
prior = log.read_text().splitlines() if log.exists() else []
arguments = sys.argv[1:]
stop = os.environ.get('FIXTURE_STOP', '')
version = os.environ.get('FIXTURE_VERSION', '7')
if arguments == ['--help']:
    if version == 'broken': sys.exit(1)
    print('--restore', '--restore-position' if version == '8' else '')
    sys.exit()
resumed = '--restore' in arguments or '--restore-position' in arguments
if '--restore' in arguments and version != '8':
    manifest = json.loads((root / 'campaign.json').read_text())
    session = next(arg.split('=', 1)[1] for arg in arguments if arg.startswith('--session='))
    command = next(command for step in manifest['steps'] for command in step['commands'] if command['session'] == session)
    arguments = command['executed_argv'][1:]
inputs = {arg: pathlib.Path(arg).read_text() for arg in arguments
          if ('/workspace/' in arg or 'hash-cracker-tmp.' in arg) and pathlib.Path(arg).is_file()}
with log.open('a') as stream:
    stream.write(json.dumps({'args': sys.argv[1:], 'inputs': inputs}) + '\\n')
if '--restore' in arguments: sys.exit()  # Hashcat 8 only prints how to continue.
if not prior:
    with (root / 'pot').open('a') as stream: stream.write('new:newpassword\\n')
if stop == 'kill-resume' and resumed:
    restore = next(arg.split('=', 1)[1] for arg in sys.argv if arg.startswith('--restore-file-path='))
    pathlib.Path(restore).unlink(missing_ok=True)
    os.kill(os.getppid(), signal.SIGKILL)
if stop == 'lock-workspace':
    pathlib.Path(next(iter(inputs))).parent.chmod(0o500)
if len(prior) == 1:
    if stop == 'kill': os.kill(os.getppid(), signal.SIGKILL)
    if stop in ('2', '3', '4', '5'):
        restore = next(arg.split('=', 1)[1] for arg in sys.argv if arg.startswith('--restore-file-path='))
        pathlib.Path(restore).write_text('checkpoint')
        sys.exit(int(stop))
    if stop.startswith('no-restore-'): sys.exit(int(stop[-1]))
sys.exit(1)
'''


class CampaignExecutionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='hash-cracker-recovery-')
        self.root = Path(self.temp.name)
        for name, value in [('hashes', 'hash\n'), ('pot', 'h:originalpassword\n'),
                            ('words', 'password\n'), ('words2', 'welcome\n')]:
            (self.root / name).write_text(value)
        self.fake = self.root / 'hashcat'
        self.fake.write_text(FAKE_HASHCAT)
        self.fake.chmod(0o700)
        config = self.root / 'config'
        config.write_text('\n'.join([
            f'HASHCAT=({shlex.quote(str(self.fake))})', 'DEVICE=1', 'HASHTYPE=1000',
            *[key + '=' + shlex.quote(str(self.root / value)) for key, value in
              [('HASHLIST', 'hashes'), ('POTFILE', 'pot'), ('WORDLIST', 'words'), ('WORDLIST2', 'words2')]]]))
        self.env = dict(os.environ, HASH_CRACKER_CONFIG=str(config),
                        SESSION_LOG_DIR=str(self.root / 'logs'), FIXTURE_ROOT=str(self.root),
                        PYTHONDONTWRITEBYTECODE='1', NO_COLOR='1')
        self.manifest = self.root / 'campaign.json'

    def tearDown(self):
        self.temp.cleanup()

    def run_cli(self, *args):
        return subprocess.run(['/bin/bash', './hash-cracker.sh', '--no-session-log', *map(str, args)],
                              cwd=REPO, env=self.env, capture_output=True, text=True, timeout=90)

    def calls(self):
        return [json.loads(line) for line in (self.root / 'calls').read_text().splitlines()]

    def plan(self, job=9, path=None):
        result = self.run_cli('--plan', job, '--output', path or self.manifest)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def status(self, *expected, path=None):
        """Read the status, which must leave the campaign and its files alone."""
        path = path or self.manifest
        files = [path, *sorted(Path(f'{path}.state').rglob('*'))]
        before = [(file.stat().st_mtime_ns, file.is_file() and file.read_bytes()) for file in files]
        # The status needs no configuration.
        result = subprocess.run(
            ['/bin/bash', './hash-cracker.sh', '--campaign-status', str(path)], cwd=REPO,
            env=dict(self.env, HASH_CRACKER_CONFIG=str(self.root / 'missing')),
            capture_output=True, text=True, timeout=90)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stderr, '')
        for text in expected:
            self.assertIn(text, result.stdout)
        self.assertEqual([path, *sorted(Path(f'{path}.state').rglob('*'))], files)
        self.assertEqual(
            [(file.stat().st_mtime_ns, file.is_file() and file.read_bytes()) for file in files], before)
        return result.stdout

    def test_slow_lock_status_does_not_look_like_another_owner(self):
        # Leave every file empty for a moment before its text is written.
        modules = self.root / 'modules'
        modules.mkdir()
        (modules / 'sitecustomize.py').write_text(
            'import pathlib, time\n'
            'def slow_write_text(path, text, *args, **options):\n'
            "    with open(path, 'w') as stream:\n"
            '        time.sleep(1)\n'
            '        stream.write(text)\n'
            'pathlib.Path.write_text = slow_write_text\n'
        )
        self.env['PYTHONPATH'] = str(modules)
        self.plan()

        state = Path(f'{self.manifest}.state')
        self.assertEqual([path.name for path in state.glob('lock-*')], [])
        ready, release = state / 'owner.ready', state / 'owner.release'
        owner = subprocess.Popen([sys.executable, 'scripts/campaign.py', 'lock-hold',
                                  '--manifest', str(self.manifest), '--ready', str(ready),
                                  '--release', str(release), '--owner', str(os.getpid())],
                                 cwd=REPO, env=self.env)
        try:
            deadline = time.monotonic() + 30
            while not ready.exists() and time.monotonic() < deadline:
                time.sleep(0.01)
            self.assertEqual(ready.read_text(), 'acquired\n')
            result = self.run_cli('--execute', self.manifest)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn('Campaign is already owned by another process', result.stdout)
        finally:
            release.touch()
            owner.wait(timeout=30)

    def resume_args(self, command):
        """The arguments that continue a stopped command with the Hashcat version of the test."""
        if self.env.get('FIXTURE_VERSION') == '8':
            return command['executed_argv'][1:] + ['--restore-position']
        return ['--session=' + command['session'], '--restore-file-path=' + command['restore_file'], '--restore']

    def check_stop_resume(self, stop, expected_rc, resumable):
        self.env['FIXTURE_STOP'] = stop
        self.plan()
        self.status('| status: planned | steps: 0/1 completed', f'commands: 0/{rule_file_count(9)}',
                    f'Start it with: ./hash-cracker.sh --execute {self.manifest}')
        result = self.run_cli('--execute', self.manifest)
        self.assertEqual(result.returncode, expected_rc, result.stdout + result.stderr)
        self.assertEqual('--resume continues this command.' in result.stdout, resumable)
        if stop == 'kill':
            state, details = 'failed', 'command 2: stopped without a result, started '
        elif resumable:
            state, details = 'paused', f'command 2: interrupted (exit {stop}), checkpoint available'
        else:
            state, details = 'failed', f'command 2: failed (exit {stop[-1]})'
        output = self.status(f'| status: {state} | steps: 0/1 completed', f'commands: 1/{rule_file_count(9)}', details,
                             'No process is working on this campaign.',
                             f'Continue it with: ./hash-cracker.sh --resume {self.manifest}')
        self.assertEqual(', no checkpoint' in output, stop == 'kill')
        stopped = json.loads(self.manifest.read_text())
        step = stopped['steps'][0]
        command = step['commands'][1]
        self.assertEqual(len(self.calls()), 2, 'later commands must not run after native abort')
        self.assertEqual(len(step['generated_inputs']), 1)
        resumed = self.run_cli('--resume', self.manifest)
        self.assertEqual(resumed.returncode, 0, resumed.stdout + resumed.stderr)
        calls = self.calls()
        self.assertEqual(calls[1]['inputs'], calls[2]['inputs'])
        if resumable:
            self.assertEqual(calls[2]['args'], self.resume_args(command))
        else:
            self.assertFalse({'--restore', '--restore-position'} & set(calls[2]['args']))
        completed = json.loads(self.manifest.read_text())['steps'][0]
        self.assertEqual(completed['commands'][1]['attempts'], 1 if resumable else 2)
        if resumable:
            self.assertEqual(command['session'], completed['commands'][1]['session'])
            self.assertEqual(completed['commands'][1]['interruptions'][0]['exit_code'], int(stop))
            outcomes = completed['commands'][1]['attempt_outcomes']
            self.assertEqual(len(outcomes), 1)
            self.assertEqual(outcomes[0]['outcome'], 'completed')
            self.assertEqual(outcomes[0]['exit_code'], 1)
            self.assertEqual(
                {event['attempt'] for event in completed['commands'][1]['interruptions']},
                {1},
            )
        elif stop == 'kill':
            outcomes = completed['commands'][1]['attempt_outcomes']
            self.assertEqual(len(outcomes), 2)
            self.assertEqual(outcomes[0]['outcome'], 'unknown')
            self.assertIsNone(outcomes[0]['exit_code'])
            self.assertIsNone(outcomes[0]['duration_seconds'])
            self.assertIsNotNone(outcomes[0]['detected_at'])
            self.assertEqual(outcomes[0]['session'], command['session'])
            self.assertNotEqual(outcomes[1]['session'], command['session'])
        else:
            outcomes = completed['commands'][1]['attempt_outcomes']
            self.assertEqual(len(outcomes), 2)
            self.assertEqual(outcomes[0]['outcome'], 'failed')
            self.assertEqual(outcomes[0]['exit_code'], int(stop[-1]))
            self.assertEqual(outcomes[1]['outcome'], 'completed')
            self.assertEqual(outcomes[1]['exit_code'], 1)
            self.assertNotEqual(outcomes[0]['session'], outcomes[1]['session'])
        output = self.status('| status: completed | steps: 1/1 completed', 'commands: {0}/{0}'.format(rule_file_count(9)),
                             'All steps are completed.')
        self.assertNotIn('command 2:', output)
        self.assertEqual(completed['state'], 'completed')
        self.assertEqual(completed['generated_inputs'], [])
        self.assertFalse(list((Path(str(self.manifest) + '.state') / 'workspace').rglob('*')))

    def test_checkpoint_stop_and_resume(self):
        self.check_stop_resume('3', 130, True)

    def test_runtime_stop_and_resume(self):
        self.check_stop_resume('4', 130, True)

    def test_quit_and_resume(self):
        self.check_stop_resume('2', 130, True)

    def test_finish_and_resume(self):
        self.check_stop_resume('5', 130, True)

    def test_hashcat_8_stop_and_resume(self):
        self.env['FIXTURE_VERSION'] = '8'
        self.check_stop_resume('3', 130, True)

    def test_hashcat_that_does_not_start_keeps_the_checkpoint(self):
        self.env['FIXTURE_STOP'] = '3'
        self.plan()
        result = self.run_cli('--execute', self.manifest)
        self.assertEqual(result.returncode, 130, result.stdout + result.stderr)
        before = json.loads(self.manifest.read_text())['steps'][0]['commands'][1]
        self.env['FIXTURE_VERSION'] = 'broken'
        for _ in range(2):
            result = self.run_cli('--resume', self.manifest)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn('this Hashcat does not start: ' + str(self.fake), result.stdout + result.stderr)
            self.assertIn('The checkpoint is kept.', result.stderr)
            self.assertTrue(Path(before['restore_file']).is_file())
            self.assertEqual(len(self.calls()), 2)

        self.env['FIXTURE_VERSION'] = '8'
        result = self.run_cli('--resume', self.manifest)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.calls()[2]['args'], self.resume_args(before))
        after = json.loads(self.manifest.read_text())['steps'][0]['commands'][1]
        self.assertEqual((after['state'], after['attempts']), ('completed', 1))

    def test_quit_without_restore_fails_and_retries(self):
        self.check_stop_resume('no-restore-2', 2, False)

    def test_checkpoint_without_restore_fails_and_retries(self):
        self.check_stop_resume('no-restore-3', 3, False)

    def test_finish_without_restore_fails_and_retries(self):
        self.check_stop_resume('no-restore-5', 5, False)

    def test_tools_that_campaigns_do_not_use_may_change(self):
        tools = self.root / 'tools'
        tools.mkdir()
        self.env['PATH'] = f"{tools}{os.pathsep}{self.env['PATH']}"
        self.env['MKPASS_BIN'] = str(tools / 'mkpass')
        self.env.pop('CEWL', None)
        self.env['COMMON_SUBSTR_BIN'] = str(tools / 'common-substr')
        self.env['FIXTURE_STOP'] = '3'
        self.plan()
        for name in ('cewl', 'mkpass'):
            (tools / name).write_text('#!/bin/sh\n')
            (tools / name).chmod(0o700)
        result = self.run_cli('--execute', self.manifest)
        self.assertEqual(result.returncode, 130, result.stdout + result.stderr)

        helper = tools / 'common-substr'
        helper.write_text('#!/bin/sh\n')
        result = self.run_cli('--resume', self.manifest)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn(f'campaign artifact set changed (new: {helper.resolve()}); '
                      'undo this change or create a new plan', result.stderr)
        self.assertEqual(len(self.calls()), 2)

        for path in tools.iterdir():
            path.unlink()
        result = self.run_cli('--resume', self.manifest)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_campaign_of_another_release_names_that_release(self):
        advice = ('This campaign was planned by v6.0.1, and only that version can run it. '
                  'You are using v')
        switch = 'Create a new plan, or switch back with: git checkout v6.0.1\n'
        self.env['FIXTURE_STOP'] = '3'
        self.plan()

        def make_old():
            manifest = json.loads(self.manifest.read_text())
            manifest['release'] = 'v6.0.1 "Old Release"'
            self.manifest.write_text(json.dumps(manifest))
            return self.manifest.read_bytes()

        planned = self.manifest.read_bytes()
        make_old()
        self.status(advice, f'{switch}Start it with: ./hash-cracker.sh --execute {self.manifest}')
        self.manifest.write_bytes(planned)
        self.assertNotIn('git checkout', self.status())

        result = self.run_cli('--execute', self.manifest)
        self.assertEqual(result.returncode, 130, result.stdout + result.stderr)
        paused = self.manifest.read_bytes()
        old = make_old()
        self.status(advice, f'{switch}Continue it with: ./hash-cracker.sh --resume {self.manifest}')
        result = self.run_cli('--resume', self.manifest)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn(advice, result.stderr)
        self.assertIn(switch, result.stderr)
        self.assertEqual(self.manifest.read_bytes(), old)
        self.assertEqual(len(self.calls()), 2)

        # The release that made the plan continues where it stopped.
        self.manifest.write_bytes(paused)
        result = self.run_cli('--resume', self.manifest)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('--restore', self.calls()[2]['args'])
        self.assertNotIn('git checkout', self.status('All steps are completed.'))

    def test_missing_accepted_checkpoint_fails_before_resume_mutates_campaign(self):
        for stop in ('3', '4'):
            with self.subTest(stop=stop):
                (self.root / 'calls').unlink(missing_ok=True)
                self.env['FIXTURE_STOP'] = stop
                path = self.root / f'campaign-{stop}.json'
                self.plan(path=path)
                result = self.run_cli('--execute', path)
                self.assertEqual(result.returncode, 130, result.stdout + result.stderr)
                manifest = json.loads(path.read_text())
                command = manifest['steps'][0]['commands'][1]
                restore = Path(command['restore_file'])
                self.assertTrue(restore.is_file())
                restore.unlink()
                snapshot = path.read_bytes()
                calls_before = self.calls()
                generated_before = {
                    item['path']: Path(item['path']).read_bytes()
                    for item in manifest['steps'][0]['generated_inputs']
                }

                self.status(f'interrupted (exit {stop}), checkpoint missing',
                            'This campaign cannot be resumed', path=path)
                resumed = self.run_cli('--resume', path)
                self.assertNotEqual(resumed.returncode, 0, resumed.stdout + resumed.stderr)
                self.assertIn('campaign checkpoint is missing', resumed.stdout + resumed.stderr)
                self.assertEqual(path.read_bytes(), snapshot)
                self.assertEqual(self.calls(), calls_before)
                self.assertEqual(
                    generated_before,
                    {path: Path(path).read_bytes() for path in generated_before},
                )

    def test_failed_attempt_history_survives_retry(self):
        self.env['FIXTURE_STOP'] = 'no-restore-7'
        self.plan()
        result = self.run_cli('--execute', self.manifest)
        self.assertEqual(result.returncode, 7, result.stdout + result.stderr)
        first = json.loads(self.manifest.read_text())['steps'][0]['commands'][1]
        self.assertEqual(first['attempt_outcomes'][0]['outcome'], 'failed')
        self.assertEqual(first['attempt_outcomes'][0]['exit_code'], 7)

        result = self.run_cli('--resume', self.manifest)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        command = json.loads(self.manifest.read_text())['steps'][0]['commands'][1]
        self.assertEqual(len(command['attempt_outcomes']), 2)
        self.assertEqual([item['exit_code'] for item in command['attempt_outcomes']], [7, 1])
        self.assertEqual([item['attempt'] for item in command['attempt_outcomes']], [1, 2])
        self.assertNotEqual(
            command['attempt_outcomes'][0]['session'],
            command['attempt_outcomes'][1]['session'],
        )

    def test_pause_then_crash_without_checkpoint_starts_new_unknown_attempt(self):
        self.check_pause_then_crash()

    def test_hashcat_8_pause_then_crash_starts_new_unknown_attempt(self):
        self.env['FIXTURE_VERSION'] = '8'
        self.check_pause_then_crash()

    def check_pause_then_crash(self):
        self.env['FIXTURE_STOP'] = '4'
        self.plan()
        paused = self.run_cli('--execute', self.manifest)
        self.assertEqual(paused.returncode, 130, paused.stdout + paused.stderr)
        before = json.loads(self.manifest.read_text())['steps'][0]['commands'][1]
        first_session = before['session']
        first_restore = Path(before['restore_file'])
        self.assertTrue(first_restore.is_file())
        self.assertEqual(before['attempts'], 1)
        self.assertEqual(before['interruptions'][0]['exit_code'], 4)
        first_outcome = before['attempt_outcomes'][0]
        first_argv_sha256 = first_outcome['argv_sha256']
        self.assertIsNotNone(first_argv_sha256)

        self.env['FIXTURE_STOP'] = 'kill-resume'
        crashed = self.run_cli('--resume', self.manifest)
        self.assertEqual(crashed.returncode, 137, crashed.stdout + crashed.stderr)
        after_crash = json.loads(self.manifest.read_text())['steps'][0]['commands'][1]
        calls_after_crash = self.calls()
        self.assertEqual(len(calls_after_crash), 3)
        self.assertEqual(calls_after_crash[2]['args'], self.resume_args(before))
        self.assertEqual(after_crash['state'], 'running')
        self.assertEqual(after_crash['session'], first_session)
        self.assertEqual(after_crash['attempts'], 1)
        self.assertEqual(after_crash['attempt_outcomes'][0]['argv_sha256'], first_argv_sha256)
        self.assertFalse(first_restore.exists())

        self.env['FIXTURE_STOP'] = ''
        recovered = self.run_cli('--resume', self.manifest)
        self.assertEqual(recovered.returncode, 0, recovered.stdout + recovered.stderr)
        calls = self.calls()
        self.assertGreater(len(calls), len(calls_after_crash))
        self.assertFalse({'--restore', '--restore-position'} & set(calls[3]['args']))
        retry_session = next(
            arg.split('=', 1)[1] for arg in calls[3]['args'] if arg.startswith('--session=')
        )
        self.assertEqual(calls[1]['inputs'], calls[2]['inputs'])
        self.assertEqual(calls[1]['inputs'], calls[3]['inputs'])

        final_step = json.loads(self.manifest.read_text())['steps'][0]
        self.assertEqual(final_step['state'], 'completed')
        self.assertTrue(all(command['state'] == 'completed' for command in final_step['commands']))
        first_command_session = final_step['commands'][0]['session']
        final_resume_sessions = [
            next(arg.split('=', 1)[1] for arg in call['args'] if arg.startswith('--session='))
            for call in calls[len(calls_after_crash):]
        ]
        self.assertNotIn(first_command_session, final_resume_sessions,
                         'final resume must skip the already-completed first command')
        command = final_step['commands'][1]
        self.assertEqual(command['attempts'], 2)
        self.assertEqual(
            [(event['attempt'], event['session'], event['exit_code'])
             for event in command['interruptions']],
            [(1, first_session, 4)],
        )
        outcomes = command['attempt_outcomes']
        self.assertEqual(len(outcomes), 2)
        self.assertEqual(outcomes[0]['outcome'], 'unknown')
        self.assertEqual(outcomes[0]['session'], first_session)
        self.assertIsNone(outcomes[0]['exit_code'])
        self.assertIsNone(outcomes[0]['duration_seconds'])
        self.assertIsNotNone(outcomes[0]['detected_at'])
        self.assertEqual(outcomes[1]['outcome'], 'completed')
        self.assertEqual(outcomes[1]['attempt'], 2)
        self.assertEqual(outcomes[1]['session'], retry_session)
        self.assertNotEqual(outcomes[1]['session'], first_session)

    def test_sigkill_reuses_frozen_inputs(self):
        self.check_stop_resume('kill', 137, False)

    def test_interruption_between_commands_reuses_frozen_inputs(self):
        # The config is sourced again inside the processor subshell, so this PID
        # identifies only our fixture processor, including command substitutions.
        # Bash 3.2 on macOS has no BASHPID.
        with (self.root / 'config').open('a') as stream:
            stream.write('\nexport FIXTURE_PROCESSOR_PID='
                         "${BASHPID:-$(exec sh -c 'echo $PPID')}\n")
        binaries = self.root / 'bin'
        binaries.mkdir()
        wrapper = binaries / 'python3'
        wrapper.write_text(f'''#!{sys.executable}
import os, pathlib, signal, sys
root = pathlib.Path(os.environ['FIXTURE_ROOT'])
args = sys.argv[1:]
if len(args) > 1 and args[:2] == ['scripts/campaign.py', 'command-start']:
    if args[args.index('--command-index') + 1] == '1' and not (root / 'between-stop').exists():
        (root / 'between-stop').touch()
        os.kill(int(os.environ['FIXTURE_PROCESSOR_PID']), signal.SIGTERM)
        sys.exit(1)
os.execv({sys.executable!r}, [{sys.executable!r}, *args])
''')
        wrapper.chmod(0o700)
        self.env['PATH'] = str(binaries) + os.pathsep + self.env['PATH']
        self.plan()
        result = self.run_cli('--execute', self.manifest)
        self.assertEqual(result.returncode, 130, result.stdout + result.stderr)
        stopped = json.loads(self.manifest.read_text())['steps'][0]
        self.assertEqual(stopped['commands'][0]['state'], 'completed')
        self.assertEqual(stopped['commands'][1]['state'], 'pending')
        self.assertEqual(len(stopped['generated_inputs']), 1)
        self.assertEqual(len(self.calls()), 1)
        result = self.run_cli('--resume', self.manifest)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.calls()[0]['inputs'], self.calls()[1]['inputs'])

    def test_failed_cleanup_check_keeps_the_saved_input(self):
        binaries = self.root / 'bin'
        binaries.mkdir()
        wrapper = binaries / 'python3'
        wrapper.write_text(f'''#!{sys.executable}
import os, pathlib, signal, sys
root = pathlib.Path(os.environ['FIXTURE_ROOT'])
if sys.argv[1:3] == ['scripts/campaign.py', 'path-preserved'] and (root / 'kill-check').exists():
    os.kill(os.getpid(), signal.SIGKILL)
os.execv({sys.executable!r}, [{sys.executable!r}, *sys.argv[1:]])
''')
        wrapper.chmod(0o700)
        self.env['PATH'] = str(binaries) + os.pathsep + self.env['PATH']
        self.env['FIXTURE_STOP'] = '3'
        self.plan()
        (self.root / 'kill-check').touch()
        result = self.run_cli('--execute', self.manifest)
        self.assertEqual(result.returncode, 130, result.stdout + result.stderr)
        self.assertIn('(exit code 137). Keeping it.', result.stderr)
        (self.root / 'kill-check').unlink()
        result = self.run_cli('--resume', self.manifest)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.calls()[1]['inputs'], self.calls()[2]['inputs'])
        workspace = Path(f'{self.manifest}.state') / 'workspace'
        self.assertEqual([path for path in workspace.rglob('*') if path.is_file()], [])

    def test_plan_execute_resume_via_symlink(self):
        alias = self.root / 'alias.json'
        alias.symlink_to(self.manifest)
        self.env['FIXTURE_STOP'] = '4'
        self.plan(path=alias)
        self.assertTrue(alias.is_symlink())
        result = self.run_cli('--execute', alias)
        self.assertEqual(result.returncode, 130, result.stdout + result.stderr)
        result = self.run_cli('--resume', alias)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(alias.is_symlink())
        self.assertFalse(Path(str(alias) + '.state').exists())

    def test_replan_leaves_paused_campaign_resumable(self):
        alias = self.root / 'alias.json'
        alias.symlink_to(self.manifest)
        self.env['FIXTURE_STOP'] = '3'
        self.plan()
        result = self.run_cli('--execute', self.manifest)
        self.assertEqual(result.returncode, 130, result.stdout + result.stderr)
        session = json.loads(self.manifest.read_text())['steps'][0]['commands'][1]['session']

        def saved_files():
            state = Path(str(self.manifest) + '.state')
            return {path: path.read_bytes() for path in [self.manifest, *state.rglob('*')]
                    if path.is_file()}

        before = saved_files()
        self.assertTrue(any(path.suffix == '.restore' for path in before))
        for path in (self.manifest, alias):
            with self.subTest(path=path.name):
                result = self.run_cli('--plan', 9, '--output', path)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn('campaign output already exists', result.stderr)
                self.assertNotIn('Campaign plan ready', result.stdout)
                self.assertEqual(saved_files(), before)
        self.assertEqual(len(self.calls()), 2)

        result = self.run_cli('--resume', self.manifest)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('--restore', self.calls()[2]['args'])
        self.assertIn('--session=' + session, self.calls()[2]['args'])

    def test_campaign_without_plaintexts_completes_after_cracks(self):
        cases = [('empty', '', 'No cracked plaintexts available yet'),
                 ('blank', 'h:\n', 'there are not enough cracked plaintexts')]
        for name, potfile, message in cases:
            with self.subTest(potfile=name):
                manifest = self.root / f'{name}.json'
                (self.root / 'pot').write_text(potfile)
                (self.root / 'calls').unlink(missing_ok=True)
                self.plan(job=14, path=manifest)
                result = self.run_cli('--execute', manifest)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn(message, result.stdout + result.stderr)
                self.assertFalse((self.root / 'calls').exists())
                step = json.loads(manifest.read_text())['steps'][0]
                self.assertEqual(step['state'], 'failed')
                self.assertFalse(step.get('generated_inputs'))

                (self.root / 'pot').write_text('h:password\n')
                resumed = self.run_cli('--resume', manifest)
                self.assertEqual(resumed.returncode, 0, resumed.stdout + resumed.stderr)
                step = json.loads(manifest.read_text())['steps'][0]
                self.assertEqual(step['state'], 'completed')
                self.assertEqual(len(self.calls()), 1)

    def configure(self, line):
        with (self.root / 'config').open('a') as stream:
            stream.write(f'\n{line}\n')

    def test_extra_hashcat_options_reach_every_attack(self):
        self.configure('HASHCAT_ARGS=(--username -w "${FIXTURE_PROFILE-3}" "--outfile=/a b/found")')
        self.env['HASHCAT_ARGS'] = '--from-environment'
        options = ['--username', '-w', '3', '--outfile=/a b/found']

        result = self.run_cli('--dry-run', '--job', 14)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        preview = ' --username -w 3 --outfile=/a\\ b/found '
        self.assertIn(f'Extra Hashcat options:{preview.rstrip()}\n', result.stdout)
        self.assertRegex(result.stdout, r'\[DRY-RUN\] .*' + re.escape(preview))
        result = self.run_cli('--job', 14)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

        self.plan()
        self.env['FIXTURE_PROFILE'] = '4'
        result = self.run_cli('--execute', self.manifest)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn('campaign runtime changed for hashcat_args', result.stderr)
        self.assertEqual(len(self.calls()), 1)
        del self.env['FIXTURE_PROFILE']
        result = self.run_cli('--execute', self.manifest)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

        self.assertEqual(len(self.calls()), 16)
        for call in self.calls():
            start = call['args'].index('--username')
            self.assertEqual(call['args'][start:start + 4], options)
            self.assertNotIn('--from-environment', call['args'])

    def test_configuration_mistakes_are_explained(self):
        conflict = 'it conflicts with the options that hash-cracker uses'
        separate = 'Write options and values separately'
        for line, expected_rc, message in (
                ('HASHCAT_ARGS=(-w 3 --session=mine)', 1, conflict),
                ('HASHCAT_ARGS=(--potfile-d)', 1, conflict),
                ('HASHCAT_ARGS=(--restore-position)', 1, conflict),
                ('HASHCAT_ARGS=(-m 0)', 1, conflict),
                ('HASHCAT_ARGS=(--show)', 1, conflict),
                ('HASHCAT_ARGS=(--speed-only)', 1, conflict),
                ('HASHCAT_ARGS=(--username "")', 1, 'HASHCAT_ARGS contains an empty element'),
                ('HASHCAT_ARGS="--username -w 3"', 1, separate),
                ('MASK_SPEED=0', 1, 'MASK_SPEED must be a decimal integer from 1 to'),
                ('MASK_SECONDS=1h', 1, 'MASK_SECONDS must be a decimal integer from 1 to'),
                # Every job reads the configuration again.
                ('MASK_SPEED=0100\nMASK_SECONDS=08', 0, 'at most 8 seconds at 100 guesses per second'),
                ('HASHCAT_ARGS=""', 0, 'Dry-run enabled'),
                ('HASHCAT_ARGS+=(--username)', 0, ' --username -d 1 '),
                ('HASHCAT_ARGS=(--status --status-timer=60 -O)', 0, ' --status --status-timer=60 -O -d 1 '),
                ('HASHCAT+=(--username)', 0, 'use HASHCAT_ARGS for extra Hashcat options')):
            with self.subTest(line):
                config = (self.root / 'config').read_text()
                self.configure(line)
                result = self.run_cli('--dry-run', '--job', 13)
                (self.root / 'config').write_text(config)
                output = result.stdout + result.stderr
                self.assertEqual(result.returncode, expected_rc, output)
                self.assertIn(message, output)
                commands = [text for text in output.splitlines() if '[DRY-RUN] /' in text]
                self.assertEqual(len(commands), 1 - expected_rc, output)
                for command in commands:
                    self.assertNotIn("''", command)
                    self.assertLessEqual(command.count('--username'), 1)

    @unittest.skipIf(os.geteuid() == 0, 'root ignores directory permissions')
    def test_resume_deletes_files_that_a_completed_step_left(self):
        cases = [('unchanged', 0, 'Campaign has no incomplete steps'),
                 ('other-release', 0, 'Campaign has no incomplete steps'),
                 ('changed-input', 1, 'campaign input changed for wordlist')]
        for name, expected_rc, message in cases:
            with self.subTest(name):
                manifest = self.root / f'{name}.json'
                self.env['FIXTURE_STOP'] = 'lock-workspace'
                self.plan(job=14, path=manifest)
                result = self.run_cli('--execute', manifest)
                output = result.stdout + result.stderr
                self.assertEqual(result.returncode, 1, output)
                self.assertIn('could not be deleted', output)
                step = json.loads(manifest.read_text())['steps'][0]
                self.assertEqual(step['state'], 'completed')
                workspace = Path(f'{manifest}.state') / 'workspace'
                left = sorted(str(path) for path in workspace.resolve().iterdir())
                self.assertTrue(left)
                self.assertEqual(step['pending_cleanup'], left)
                calls = len(self.calls())

                stopped = json.loads(manifest.read_text())
                if name == 'other-release':
                    stopped['release'] = 'v6.0.1 "Old Release"'
                if name == 'changed-input':
                    (self.root / 'words').write_text('changed\n')
                manifest.write_text(json.dumps(stopped))
                resumed = self.run_cli('--resume', manifest)
                output = resumed.stdout + resumed.stderr
                self.assertEqual(resumed.returncode, expected_rc, output)
                self.assertIn(message, output)
                self.assertEqual(list(workspace.iterdir()), [])
                step = json.loads(manifest.read_text())['steps'][0]
                self.assertEqual(step['pending_cleanup'], [])
                self.assertEqual(len(self.calls()), calls, 'cleanup must not run Hashcat')

    def test_fingerprint_plain_and_hex_generate_same_fragments(self):
        self.env['FINGERPRINT_SEGMENT_MAX'] = '1'
        results = []
        for word in ('password', '$HEX[70617373776f7264]'):
            (self.root / 'pot').write_text('h:' + word + '\n')
            (self.root / 'calls').unlink(missing_ok=True)
            result = self.run_cli('--job', 14)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            results.append(list(self.calls()[0]['inputs'].values()))
        self.assertEqual(results[0], results[1])
        self.assertIn('p\n', results[1][0])

    def test_retention_cli_environment_and_configuration_export_decimal_json(self):
        output = self.root / 'stats.json'
        for flags, expected in [(('--session-log-keep', '08'), 8),
                                (('--session-log-keep=010',), 10),
                                (('--session-log-keep=2147483647',), 2147483647)]:
            result = self.run_cli('--dry-run', '--job', 99, '--stats-export', output, *flags)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(json.loads(output.read_text())['logging']['keep'], expected)
        self.env['SESSION_LOG_KEEP'] = '0008'
        result = self.run_cli('--dry-run', '--job', 99, '--stats-export', output)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(json.loads(output.read_text())['logging']['keep'], 8)
        with (self.root / 'config').open('a') as stream:
            stream.write('\nSESSION_LOG_KEEP=010\n')
        result = self.run_cli('--dry-run', '--job', 99, '--stats-export', output)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(json.loads(output.read_text())['logging']['keep'], 10)
        with (self.root / 'config').open('a') as stream:
            stream.write('SESSION_LOG_KEEP=2147483648\n')
        snapshot = output.read_bytes()
        result = self.run_cli('--dry-run', '--job', 99, '--stats-export', output)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(output.read_bytes(), snapshot)
