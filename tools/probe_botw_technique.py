#!/usr/bin/env python3
"""Observe one exact macro on a private save; never infer trick success from completion."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

from test_game_macros_live import manifest, player_ready

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'games/totk/scripts/dev'))
from game_slot import GameSlot


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, required=True)
    parser.add_argument('--profile', type=Path, default=Path.home() / 'Library/Application Support/MacNativeGames/BotW/profile')
    parser.add_argument('--catalog', type=Path, default=ROOT / 'games/botw/assets/macros/catalog.json')
    parser.add_argument('--variant', default='30帧·悬崖实验')
    parser.add_argument('--fps', type=int, choices=(30, 60), default=30)
    parser.add_argument('--hold-seconds', type=int, default=0)
    parser.add_argument('--no-frame-capture', action='store_true', help='measure a repeat without consecutive GPU readbacks; retains before/after window images')
    parser.add_argument('--sparse-frame-capture', action='store_true', help='capture one game frame every 200ms to reduce diagnostic overhead at 60 FPS')
    parser.add_argument('--status-capture', action='store_true', help='capture the native player status overlay (requires statusshot in the installed runtime)')
    parser.add_argument('--prepare', type=Path, help='private-session commands; pause <seconds> is interpreted by this script')
    parser.add_argument('--wait-for-start', action='store_true', help='allow up to 10 minutes to prepare the private scene, then create <probe>/start')
    args = parser.parse_args()
    if not 0 <= args.hold_seconds <= 180:
        parser.error('hold-seconds must be 0..180')
    catalog = json.loads(args.catalog.read_text())
    if not isinstance(catalog, list) or not any(i['variant']['id'] == args.variant for i in catalog):
        parser.error('variant must exist in the supplied catalog')
    variant = next(i['variant'] for i in catalog if i['variant']['id'] == args.variant)
    timeline = variant['timeline']
    playback_fps = min(args.fps, variant.get('execution', {}).get('fpsLimit') or args.fps)
    duration = timeline['duration'] / (1e6 if timeline['unit'] == 'microsecond' else timeline['referenceFps'])
    observations = math.ceil(max(6, duration + 2) * 10)
    if observations > 300:
        parser.error('observation is limited to 30 seconds')
    for item in catalog:
        item['variant']['source'] = 'user-probe'  # prevent installed builtins replacing this exact private snapshot
    info = plistlib.loads((args.app / 'Contents/Info.plist').read_bytes())
    if info.get('CFBundleShortVersionString') != '1.6.0':
        parser.error('only BotW 1.6.0 is supported')
    work = Path(tempfile.mkdtemp(prefix='mng-technique-'))
    print(f'Probe: {work}', flush=True)
    report = dict(sourceCommit=info.get('MNGSourceCommit'), fps=args.fps, variant=args.variant,
                  consecutiveFrames=not args.no_frame_capture and not args.sparse_frame_capture,
                  captureMode='none' if args.no_frame_capture else 'sparse' if args.sparse_frame_capture else 'consecutive',
                  techniqueSuccess=None, judgment='Manual review of frames and positions required.')
    report['catalogSHA256'] = hashlib.sha256(json.dumps(catalog, sort_keys=True).encode()).hexdigest()
    (work / 'catalog.json').write_text(json.dumps(catalog, ensure_ascii=False, indent=2))
    with GameSlot(owner='codex', purpose='frame-resolved BotW technique on private save', expect_seconds=300) as slot:
        before = manifest(args.profile)
        if not before:
            parser.error('the profile has no save files')
        shutil.copytree(args.profile, work / 'profile')
        uid = re.search(r'^\*([0-9a-f]{32})\t', (work / 'profile/users.txt').read_text(), re.M)
        if not uid:
            parser.error('cannot identify the private profile active user')
        library = work / 'macros' / uid[1]
        library.mkdir(parents=True)
        (library / 'library.json').write_text(json.dumps(dict(schemaVersion=1, items=catalog,
            preferences=dict(selected=args.variant, startupDefault=args.variant)), ensure_ascii=False))
        commands, log = work / 'input.txt', work / 'runtime.log'
        commands.touch()
        (work / 'controls.txt').touch()
        (work / '.contribution.txt.upload').write_text('off\n')
        (work / '.contribution.txt.reminded').write_text('never\n')
        res = args.app / 'Contents/Resources/totk'
        env = dict(os.environ, TOTK_PROFILE_DIR=str(work / 'profile'), TOTK_CONTROLS=str(work / 'controls.txt'),
            TOTK_INPUT_FILE=str(commands), TOTK_SHADER_CACHE=str(work / 'cache'), TOTK_ROMFS_PROOF_DIR=str(work),
            TOTK_SHADER_CONTRIB=str(work / 'contribution.txt'), TOTK_BOARD_DIR=str(work),
            TOTK_SHARED_FONTS='extracted/firmware/shared-fonts', TOTK_NATIVE_DIR=str(res / 'build'),
            TOTK_SLOT_OWNER='codex', TOTK_SLOT_PURPOSE='private technique observation', TOTK_AUTOLOAD='1',
            TOTK_ASSUME_FOCUS='1', TOTK_IGNORE_USER_INPUT='1', TOTK_RUMBLE='0', TOTK_GYRO='0',
            TOTK_MACRO_TRACE='1', TOTK_MFX='0', TOTK_SURVEY='1', TOTK_UNCAPPED_HZ=str(args.fps),
            TOTK_WINDOW_SIZE='960x540', TOTK_WINDOW_FLOAT='1', TOTK_ASHOT_WIDTH='2560', TOTK_DSU='0',
            TOTK_GPU_ALLOW_SUBMIT='1', TOTK_GPU_WIDEN='1', TOTK_GPU_BLOCKRT='1', TOTK_GPU_MIDCLEAR='1',
            TOTK_CLOUD_SAVE_DIR='0', TOTK_SOURCE_COMMIT=info.get('MNGSourceCommit', 'unknown'))
        for key in ('DM_SAVE', 'DM_SAVE_device', 'TOTK_CLOUD_SAVE_FOLDER', 'TOTK_VR_CONTROL'):
            env.pop(key, None)
        report['realtimePatch'] = env.get('TOTK_REALTIME', '1') != '0'

        def send(*lines):
            with commands.open('a') as out:
                out.write('\n'.join(lines) + '\n')

        def captured_frames():
            return sum(bool(re.fullmatch(r'(?:[a-z]|batch\d+)-\d+\.png', p.name)) for p in work.glob('*.png'))

        def textlog():
            return log.read_text(errors='replace') if log.exists() else ''

        game = None
        expected_frames = 0
        awake = subprocess.Popen(['caffeinate', '-du'])
        try:
            with log.open('w') as output:
                game = slot.popen([str(res / 'build/totk-native'), 'rewritten/botw160', 'boot'],
                                  cwd=res, env=env, stdout=output, stderr=output)
                deadline = time.monotonic() + 140
                while game.poll() is None and time.monotonic() < deadline:
                    send('survey pos macro_ready')
                    time.sleep(.5)
                    if player_ready(textlog()):
                        break
                report['worldReady'] = player_ready(textlog())
                if not report['worldReady']:
                    raise RuntimeError('player position did not initialize; no attempt executed')
                # Initialization of the actor precedes the end of the loading screen.
                time.sleep(12)
                send('macro hide', 'macro status', 'survey pose before', f'wshot {work / "before.png"}')
                time.sleep(1)
                if args.status_capture:
                    send(f'statusshot {work}/status-before.png')
                if args.wait_for_start:
                    print(f'Private scene ready; create {work / "start"} after preparing it.', flush=True)
                    deadline = time.monotonic() + 600
                    while game.poll() is None and not (work / 'start').exists() and time.monotonic() < deadline:
                        send('survey pos preparing')
                        time.sleep(1)
                    if game.poll() is not None or not (work / 'start').exists():
                        raise RuntimeError('private scene preparation timed out; no attempt executed')
                if args.prepare:
                    for line in args.prepare.read_text().splitlines():
                        if line.startswith('pause '):
                            seconds = float(line[6:])
                            if not 0 <= seconds <= 5:
                                raise ValueError('each preparation pause must be 0..5 seconds')
                            time.sleep(seconds)
                        elif line and not line.startswith('#'):
                            send(line)
                if args.prepare or args.wait_for_start:
                    send('survey pose prepared', f'wshot {work / "prepared.png"}')
                    time.sleep(.2)
                send('survey pos attempt_before', f'macro select {args.variant}', 'macro run')
                captures = 0
                expected_frames = 0
                if not args.no_frame_capture:
                    send(f'ashot {work}/a-0.png' if args.sparse_frame_capture else f'ashotn 60 {work}/a-%d.png')
                    captures = 1
                    expected_frames = 1 if args.sparse_frame_capture else 60
                batch_ticks = math.ceil((60 / playback_fps + .1) * 10)
                for i in range(observations):
                    time.sleep(.1)
                    send(f'survey pos attempt_{i}')
                    if i in (15,35):
                        send('macro status')
                    if args.status_capture and i in (15,35,59):
                        send(f'statusshot {work}/status-{i}.png')
                    if not args.no_frame_capture and args.sparse_frame_capture and (i + 1) % 2 == 0:
                        send(f'ashot {work}/a-{(i + 1) // 2}.png')
                        expected_frames += 1
                    elif not args.no_frame_capture and not args.sparse_frame_capture and (i + 1) % batch_ticks == 0 and i + 1 < observations:
                        prefix = chr(97 + captures) if captures < 26 else f'batch{captures}'
                        send(f'ashotn 60 {work}/{prefix}-%d.png')
                        captures += 1
                        expected_frames += 60
                send('macro status', 'survey pose after', f'wshot {work / "after.png"}')
                # Commands and PNG encoding are asynchronous. Do not close before the
                # final observation exists, even when no interactive hold was requested.
                deadline = time.monotonic() + 8
                while game.poll() is None and time.monotonic() < deadline:
                    if (work / 'after.png').exists() and captured_frames() == expected_frames:
                        break
                    time.sleep(.1)
                print('Attempt captured; holding private session.', flush=True)
                deadline = time.monotonic() + args.hold_seconds
                while game.poll() is None and time.monotonic() < deadline:
                    time.sleep(.5)
                send('macro stop', 'close')
                game.wait(timeout=20)
        except (RuntimeError, ValueError, subprocess.TimeoutExpired) as error:
            report['error'] = str(error)
        finally:
            if game is not None:
                if game.poll() is None:
                    game.terminate()
                    game.wait(timeout=10)
                report['exitCode'] = game.returncode
            awake.terminate()
            awake.wait(timeout=5)
            report['userProfileUnchanged'] = manifest(args.profile) == before
            report['frameCount'] = captured_frames()
            report['expectedFrames'] = expected_frames
            trace = [tuple(map(int, values)) for values in re.findall(r'\[macro-input\] ns=(\d+) epoch=(\d+)', textlog())]
            if len(trace) > 1 and trace[-1][0] > trace[0][0]:
                report['macroObservedFps'] = (trace[-1][1]-trace[0][1]) * 1e9 / (trace[-1][0]-trace[0][0])
            report['positions'] = [dict(tag=tag, ns=int(ns), xyz=list(map(float, xyz.split(','))))
                for tag, xyz, ns in re.findall(
                    r'tag=(attempt_(?:before|\d+)) status=position .*?xyz=([-\d.,]+) .*?ns=(\d+)', textlog())]
            speeds = []
            for a, b in zip(report['positions'], report['positions'][1:]):
                dt = (b['ns'] - a['ns']) / 1e9
                if dt > 0:
                    speeds.append(math.hypot(b['xyz'][0]-a['xyz'][0], b['xyz'][2]-a['xyz'][2]) / dt)
            # Supporting evidence only: damage knockback can also produce speed.
            # Keep techniqueSuccess unset until the bomb collision is reviewed.
            report['maxObservedHorizontalSpeed'] = max(speeds, default=0)
            report['inputStates'] = [json.loads(line.split('[macros] ', 1)[1]) for line in textlog().splitlines()
                                     if line.startswith('[macros] {')]
            if not report.get('error') and (not report['inputStates'] or
                    report['inputStates'][-1].get('reason') != 'completed' or '[macro-input]' not in textlog()):
                report['error'] = 'macro did not complete a sampled input sequence; this is not a trick attempt'
            (work / 'report.json').write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
            print(json.dumps({k: v for k, v in report.items() if k != 'positions'}, ensure_ascii=False, indent=2), flush=True)
    return int(bool(report.get('error')) or not report['userProfileUnchanged'] or report.get('exitCode') != 0)


if __name__ == '__main__':
    raise SystemExit(main())
