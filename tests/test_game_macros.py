"""Pure production macro core, with sanitizers and no game assets."""
from pathlib import Path
import subprocess
import shutil
import sys
import json
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

class MacroCore(unittest.TestCase):
    def test_windbomb_action_boundaries(self):
        catalog=json.loads((ROOT / 'games/botw/assets/macros/catalog.json').read_text())
        windbombs=[i['variant'] for i in catalog if i['macroId']=='windbomb']
        self.assertEqual([(v['name'],v['timeline']['referenceFps'],v['source']) for v in windbombs], [('30帧·悬崖',30,'builtin'),('60帧·悬崖',60,'builtin')])
        for item in catalog:
            if item['macroId'] not in ('windbomb', 'windbomb-relay'):
                continue
            with self.subTest(variant=item['variant']['id']):
                timeline=item['variant']['timeline'];events=timeline['events'];fps=timeline['referenceFps']
                manual='手动引爆' in item['variant']['id']
                presses=[e for e in events if 'L' in e.get('down', [])]
                self.assertEqual(len(presses), 2 if manual else 3)
                bow=next(e for e in events if 'ZR' in e.get('down', []))
                self.assertLessEqual((bow['at']-presses[0]['at'])/fps, 1/30+1e-9)
                closed=None;held=set()
                for event in events:
                    if 'UP' in event.get('up', []):
                        closed=event['at']
                    held.difference_update(event.get('up', []));held.update(event.get('down', []))
                    if 'L' in event.get('down', []):
                        self.assertNotIn('UP', held)
                        if closed is not None:
                            self.assertGreaterEqual((event['at']-closed)/fps, 2/30-1e-9)
                self.assertFalse(held)
                self.assertTrue(all(e.get('note') for e in events))

    @unittest.skipUnless(sys.platform == 'darwin', 'AppKit requires macOS')
    def test_actual_appkit_editor_and_input_session(self):
        with tempfile.TemporaryDirectory() as d:
            exe = Path(d) / 'macro-ui'
            runtime = ROOT / 'games/totk/runtime'
            subprocess.run(['xcrun', 'clang', '-std=c11', '-fobjc-arc', '-g', '-Wall', '-Wextra', '-Werror',
                            '-Wno-deprecated-declarations', '-DGAME_BOTW=1', '-DGAME_BOTW160=1',
                            '-I', str(runtime), '-I', str(ROOT / 'games/totk/third_party/d2r_gfx/gfx/nvn/include'),
                            str(ROOT / 'tests/macro_ui_probe.m'),
                            *[str(runtime / p) for p in ('macro_engine.c', 'macro_record.c', 'macro_store.m', 'macro_edit.m', 'macro_runtime.m')],
                            '-framework', 'Cocoa', '-framework', 'QuartzCore',
                            '-Wl,-undefined,dynamic_lookup', '-o', str(exe)], check=True)
            run = subprocess.run([str(exe), str(Path(d) / 'profile'), '/tmp/mng-macro-editor.png'], capture_output=True, text=True, timeout=30)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertIn('pass: actual macro UI', run.stdout)

    @unittest.skipUnless(sys.platform == 'darwin', 'Foundation requires macOS')
    def test_library_and_shipped_catalog(self):
        embedded = (ROOT / 'shared/runtime/macro_presets.inc').read_text().split('=\n', 1)[1].strip().removesuffix(';')
        self.assertEqual(json.loads(json.loads(embedded)), json.loads((ROOT / 'games/botw/assets/macros/catalog.json').read_text()))
        with tempfile.TemporaryDirectory() as d:
            exe = Path(d) / 'macro-store'
            subprocess.run(['xcrun', 'clang', '-std=c11', '-fobjc-arc', '-Wall', '-Wextra', '-Werror',
                            '-fsanitize=address,undefined', '-I', str(ROOT / 'shared/runtime'),
                            str(ROOT / 'tests/macro_store_probe.m'), str(ROOT / 'shared/runtime/macro_store.m'),
                            str(ROOT / 'shared/runtime/macro_edit.m'),
                            str(ROOT / 'shared/runtime/macro_engine.c'), '-framework', 'Foundation', '-o', str(exe)], check=True)
            run = subprocess.run([str(exe), str(Path(d) / 'library')], capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertIn('pass: macro catalog', run.stdout)

    def test_input_and_recording_contract(self):
        with tempfile.TemporaryDirectory() as d:
            exe = Path(d) / 'macro-probe'
            compiler = ['xcrun', 'clang'] if sys.platform == 'darwin' else [shutil.which('clang') or 'cc']
            subprocess.run([*compiler, '-std=c11', '-g', '-Wall', '-Wextra', '-Werror',
                            '-fsanitize=address,undefined', '-I', str(ROOT / 'shared/runtime'),
                            str(ROOT / 'tests/macro_engine_probe.c'),
                            str(ROOT / 'shared/runtime/macro_engine.c'),
                            str(ROOT / 'shared/runtime/macro_record.c'), '-o', str(exe)], check=True)
            run = subprocess.run([str(exe)], capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertIn('pass: macro snapshots', run.stdout)

if __name__ == '__main__':
    unittest.main()
