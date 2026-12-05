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
    def test_cemu_pr29_reference_contract(self):
        item=json.loads((ROOT / 'games/botw/assets/macros/research/cemu-pr29-reference.json').read_text())[0]
        events=item['variant']['timeline']['events']
        held=set();axes={};presses={};menu_moves=[]
        for event in events:
            held.difference_update(event.get('up',[]));held.update(event.get('down',[]))
            axes.update(event.get('axes',{}))
            for button in event.get('down',[]):
                presses.setdefault(button,[]).append(event['at'])
            if event.get('axes',{}).get('2'):
                self.assertIn('UP',held)
                menu_moves.append(event['axes']['2'])
            if 'UP' in event.get('up',[]):
                self.assertEqual(axes.get('2'),0)
        self.assertEqual(menu_moves,[-32767,32767,-32767])
        self.assertEqual(len(presses['L']),3)
        self.assertLess(presses['ZR'][0],presses['B'][0])
        self.assertLess(presses['B'][0],presses['L'][1])
        # set_btn includes its 100ms hold before the following Sleep starts.
        self.assertEqual(presses['B'][0]-presses['ZR'][0],200000)
        self.assertEqual(next(e['at'] for e in events if e.get('axes',{}).get('1')==0),3900000)
        self.assertFalse(held)

    def test_technique_action_contexts(self):
        catalog=json.loads((ROOT / 'games/botw/assets/macros/catalog.json').read_text())
        windbombs=[i['variant'] for i in catalog if i['macroId']=='windbomb']
        self.assertEqual([v['name'] for v in windbombs], ['持盾前跳','高帧率兼容'])
        self.assertTrue(all(v['execution']['fpsLimit']==30 for v in windbombs))
        for item in catalog:
            if item['macroId'] not in ('windbomb','tcr','windbomb-relay'):
                continue
            with self.subTest(variant=item['variant']['id']):
                v=item['variant'];events=v['timeline']['events']
                self.assertEqual(v['timeline']['unit'],'input_frame' if item['macroId']=='windbomb' else 'microsecond')
                to_us=lambda at: round(at*1e6/v['timeline']['referenceFps']) if v['timeline']['unit']=='input_frame' else at
                self.assertTrue(v['reference']['sources'])
                self.assertEqual(v['repeat']['count'],1)
                held=set();axes={};menu_switches=[];stick_switches=[];l_presses=0;presses={}
                for event in events:
                    if item['macroId'] in ('windbomb','windbomb-relay') and 'UP' in event.get('up',[]):
                        self.assertFalse(held & {'ZR','ZL'}, 'release switching shoulders before closing the rune menu')
                    held.difference_update(event.get('up', []));held.update(event.get('down', []))
                    axes.update(event.get('axes',{}))
                    for button in event.get('down',[]):
                        presses.setdefault(button,[]).append(to_us(event['at']))
                    if event.get('axes',{}).get('2'):
                        self.assertIn('UP',held, 'rune selection must not turn the camera')
                        stick_switches.append(event['axes']['2'])
                    if item['macroId']=='windbomb' and 'UP' in event.get('up',[]):
                        self.assertEqual(axes.get('2'),0, 'center the right stick before leaving the menu')
                    if item['macroId']=='windbomb' and 'X' in event.get('down',[]):
                        self.assertIn('ZL',held, 'use a front hop rather than a running jump')
                    if item['macroId']=='windbomb' and 'ZR' in event.get('down',[]):
                        self.assertNotIn('ZL',held, 'release shield protection before bow and bomb collision')
                    if 'L' in event.get('down', []):
                        l_presses+=1;self.assertNotIn('UP',held)
                    if 'UP' in held:
                        menu_switches.extend(b for b in event.get('down',[]) if b in ('ZR','ZL'))
                self.assertFalse(held)
                if item['macroId'] in ('windbomb','windbomb-relay'):
                    self.assertEqual(l_presses,3)
                if item['macroId']=='windbomb-relay':
                    self.assertEqual(menu_switches,['ZR','ZL'])
                    self.assertFalse(any('2' in e.get('axes',{}) for e in events))
                if item['macroId']=='windbomb':
                    self.assertEqual(stick_switches,[-32767,32767,-32767])
                    self.assertNotIn('B',presses)
                    self.assertGreater(presses['L'][0],presses['X'][0])
                    self.assertLessEqual(presses['L'][0]-presses['X'][0],66667, 'the first bomb must follow takeoff immediately')
                    forward=next(to_us(e['at']) for e in events if e.get('axes',{}).get('1')==32767)
                    self.assertGreater(presses['X'][0],forward)
                    self.assertLessEqual(presses['X'][0]-forward,100000, 'avoid walking off the ledge before jumping')
                    self.assertEqual(next(to_us(e['at']) for e in events if e.get('axes',{}).get('1')==0),3900000)
                if item['macroId']=='tcr':
                    self.assertTrue(any(set(e.get('down',[])) >= {'ZR','Y'} for e in events))
                    self.assertNotIn('ZL',v['input']['ownedButtons'])
                    self.assertEqual(v['input']['ownedAxes'],[])
                if item['macroId']=='windbomb-relay':
                    self.assertFalse(any('X' in e.get('down',[]) for e in events))
                    self.assertGreater(v['timeline']['duration'],3500000)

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
