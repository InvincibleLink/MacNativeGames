#!/usr/bin/env python3
"""Run the packaged BotW runtime on a private save copy and test macro plumbing.

The user's profile is hashed before/after. This uses the shared game slot, never
modifies save positions, and does not judge windbomb/TCR success.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'games/totk/scripts/dev'))
from game_slot import GameSlot


def manifest(folder):
    return {str(p.relative_to(folder)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in folder.rglob('*') if p.is_file()}


def player_ready(text):
    # BotW allocates the Havok object before initializing its position. A nonzero
    # pointer alone can still mean the loading screen, so require matching roots.
    lines = re.findall(r'tag=macro_ready status=position .*?xyz=([-\d.,]+) matrix=0x[\da-f]+ xyz=([-\d.,]+)', text)
    if not lines:
        return False
    havok, matrix = ([float(v) for v in point.split(',')] for point in lines[-1])
    return any(abs(v)>0.01 for v in havok) and sum((a-b)**2 for a,b in zip(havok,matrix))<25


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--app', type=Path, required=True)
    ap.add_argument('--profile', type=Path, default=Path.home() / 'Library/Application Support/MacNativeGames/BotW/profile')
    ap.add_argument('--fps', type=int, choices=(30, 60, 120), default=30)
    ap.add_argument('--mfx', choices=('0', 'interp'), default='0')
    ap.add_argument('--gui', action='store_true', help='launch the app executable for manual keyboard/window acceptance')
    ap.add_argument('--hold-seconds', type=int, default=0, help='leave the editor open before closing (for manual acceptance)')
    ap.add_argument('--technique', choices=('windbomb',), help='capture a windbomb attempt on the private save; judge the images manually')
    args = ap.parse_args()
    if not 0 <= args.hold_seconds <= 180:
        ap.error('--hold-seconds must be 0..180')
    info = plistlib.loads((args.app / 'Contents/Info.plist').read_bytes())
    if info.get('CFBundleShortVersionString') != '1.6.0':
        ap.error('this acceptance script currently targets BotW 1.6.0')
    before = manifest(args.profile)
    if not before:
        ap.error('profile must contain an existing save')
    work = Path(tempfile.mkdtemp(prefix='mng-macro-live-'))
    shutil.copytree(args.profile, work / 'profile')
    commands, log = work / 'input.txt', work / 'runtime.log'
    commands.touch()
    (work / 'controls.txt').write_text('')
    (work / '.contribution.txt.upload').write_text('off\n')
    (work / '.contribution.txt.reminded').write_text('never\n')
    res = args.app / 'Contents/Resources/totk'
    env = dict(os.environ, TOTK_PROFILE_DIR=str(work / 'profile'), TOTK_CONTROLS=str(work / 'controls.txt'),
               TOTK_INPUT_FILE=str(commands), TOTK_SHADER_CACHE=str(work / 'cache'),
               TOTK_ROMFS_PROOF_DIR=str(work), TOTK_SHADER_CONTRIB=str(work / 'contribution.txt'),
               TOTK_BOARD_DIR=str(work), TOTK_SHARED_FONTS='extracted/firmware/shared-fonts',
               TOTK_NATIVE_DIR=str(res / 'build'), TOTK_SLOT_OWNER='codex', TOTK_SLOT_PURPOSE='macro acceptance on private save copy',
               TOTK_AUTOLOAD='1', TOTK_ASSUME_FOCUS='1', TOTK_IGNORE_USER_INPUT='1',
               TOTK_RUMBLE='0', TOTK_GYRO='0', TOTK_MACRO_TRACE='1', TOTK_MFX=args.mfx, TOTK_SURVEY='1',
               TOTK_UNCAPPED_HZ=str(args.fps), TOTK_WINDOW_SIZE='960x540', TOTK_WINDOW_FLOAT='1',
               TOTK_GPU_ALLOW_SUBMIT='1', TOTK_GPU_WIDEN='1', TOTK_GPU_BLOCKRT='1', TOTK_GPU_MIDCLEAR='1',
               TOTK_SOURCE_COMMIT=info.get('MNGSourceCommit', 'unknown'))
    for name in ('DM_SAVE', 'DM_SAVE_device', 'TOTK_CLOUD_SAVE_DIR', 'TOTK_CLOUD_SAVE_FOLDER', 'TOTK_VR_CONTROL'):
        env.pop(name, None)
    env['TOTK_DSU'] = '0'
    env['TOTK_CLOUD_SAVE_DIR'] = '0'  # GUI launcher must not offer or synchronize a cloud folder.
    if args.gui:
        env['TOTK_ASSUME_FOCUS'] = '0'
        env['TOTK_IGNORE_USER_INPUT'] = '0'
        env['TOTK_DEBUG_LOG'] = '1'
    started = time.monotonic()
    started_wall = time.time()
    gui_log = Path.home() / 'Library/Logs/MacNativeGames/botw.log'
    report = dict(app=str(args.app), directory=str(work), fps=args.fps, mfx=args.mfx, gui=args.gui,
                  realtime_patch=env.get('TOTK_REALTIME', '1') != '0', source_commit=info.get('MNGSourceCommit'))
    print(json.dumps(report), flush=True)

    def send(*lines):
        with commands.open('a') as out:
            out.write('\n'.join(lines) + '\n')

    def readlog():
        text = log.read_text(errors='replace') if log.exists() else ''
        if args.gui and gui_log.exists() and gui_log.stat().st_mtime >= started_wall:
            text += gui_log.read_text(errors='replace')
        return text

    def wait_for(predicate, seconds):
        deadline = time.monotonic() + seconds
        while game.poll() is None and time.monotonic() < deadline:
            if predicate(readlog()):
                return True
            time.sleep(0.2)
        return False

    with GameSlot(owner='codex', purpose='BotW macro acceptance on a save copy', expect_seconds=300) as slot:
        with log.open('w') as output:
            command = [str(args.app / 'Contents/MacOS' / info['CFBundleExecutable'])] if args.gui else [str(res / 'build/totk-native'), 'rewritten/botw160', 'boot']
            game = slot.popen(command,
                             cwd=res, env=env, stdout=output, stderr=output)
            try:
                report['save_load_started'] = None if args.gui else wait_for(lambda text: '[autoload] load started' in text, 100)
                deadline = time.monotonic() + 100
                while game.poll() is None and time.monotonic() < deadline:
                    send('survey pos macro_ready')
                    if wait_for(player_ready, 1):
                        break
                report['world_ready'] = player_ready(readlog())
                if not report['world_ready']:
                    raise RuntimeError('player did not load; macro gameplay acceptance was not run')
                # Let streaming settle before measuring the normal gameplay input cadence.
                wait_for(lambda text: False, 5)
                send(f'wshot {work / "game.png"}', 'macro run')
                wait_for(lambda text: '[macro-input]' in text, 10)
                time.sleep(2)
                send('macro stop', 'macro status', 'macro record 0.25', 'macro status')
                time.sleep(0.5)
                send('key 34 400')
                time.sleep(3)
                send('macro stop', 'macro show')
                time.sleep(1)
                send(f'wshot {work / "window-game.png"}', f'macro snapshot {work / "ui"}', 'macro status')
                time.sleep(1)
                if args.technique:
                    # This only observes the current save's setup. Completion of
                    # the input sequence must never be reported as trick success.
                    send('macro hide')
                    time.sleep(2)
                    send('survey pos technique_before', 'macro select 30帧·悬崖实验', 'macro run')
                    for index, delay in enumerate((0.55, 0.35, 0.35, 0.3, 0.4, 0.4, 0.7)):
                        time.sleep(delay)
                        send(f'wshot {work / ("technique-"+str(index)+".png")}',
                             f'survey pos technique_{index}', 'macro status')
                    time.sleep(1)
                    report['technique_attempt'] = args.technique
                    report['technique_success'] = None
                    report['technique_judgment'] = 'Manual image and position review required; no automatic success claim.'
                wait_for(lambda text: False, args.hold_seconds)
                send('macro hide', 'close')
                game.wait(timeout=20)
            except (RuntimeError, subprocess.TimeoutExpired) as error:
                report['error'] = str(error)
            finally:
                if game.poll() is None:
                    game.terminate()
                    game.wait(timeout=10)
    text = readlog()
    if args.gui:
        log.write_text(text)
    states = [json.loads(line.split('[macros] ', 1)[1]) for line in text.splitlines() if line.startswith('[macros] {')]
    recordings = [json.loads(p.read_text()) for p in (work / 'macros').rglob('recordings/*.json')]
    trials = [json.loads(p.read_text()) for p in (work / 'macros').rglob('trials/*.json')]
    ratios = []
    for raw in recordings:
        for a, b in zip(raw['samples'], raw['samples'][1:]):
            real_us = (b['ns']-a['ns'])/1000
            if real_us > 1000:
                ratios.append((b['standardUs']-a['standardUs'])/real_us)
    trace = [tuple(map(int, match)) for match in re.findall(r'\[macro-input\] ns=(\d+) epoch=(\d+)', text)]
    cadence = ((trace[-1][1]-trace[0][1])*1e9/(trace[-1][0]-trace[0][0])) if len(trace)>1 else 0
    report.update(exit_code=game.returncode, seconds=round(time.monotonic()-started, 1),
                  input_trace_lines=text.count('[macro-input]'),
                  observed_input_epoch_hz=round(cadence, 2), slow_recording_ratios=ratios,
                  speed_restored=bool(states) and states[-1].get('speed') == 1,
                  slow_speed_observed=any(s.get('speed') == 0.25 for s in states),
                  trial_has_output_trace=any(t.get('outputTrace') for t in trials),
                  ui_snapshots_present=all((work / 'ui' / name).is_file() for name in ('palette.png', 'editor.png')),
                  libraries=[str(p) for p in (work / 'macros').rglob('library.json')],
                  raw_recordings=[str(p) for p in (work / 'macros').rglob('recordings/*.json')],
                  user_profile_unchanged=manifest(args.profile) == before)
    (work / 'report.json').write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps(report, indent=2), flush=True)
    if (not report['user_profile_unchanged'] or game.returncode or not report.get('world_ready') or
        not report['input_trace_lines'] or not report['raw_recordings'] or not report['speed_restored'] or
        not report['slow_speed_observed'] or not report['trial_has_output_trace'] or not report['ui_snapshots_present'] or
        not ratios or any(abs(r-0.25)>0.002 for r in ratios)):
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
