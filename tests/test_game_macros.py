"""Pure production macro core, with sanitizers and no game assets."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

class MacroCore(unittest.TestCase):
    def test_actual_appkit_editor_and_input_session(self):
        with tempfile.TemporaryDirectory() as d:
            exe = Path(d) / 'macro-ui'
            runtime = ROOT / 'games/totk/runtime'
            subprocess.run(['xcrun', 'clang', '-std=c11', '-fobjc-arc', '-g', '-Wall', '-Wextra', '-Werror',
                            '-Wno-deprecated-declarations', '-DGAME_BOTW=1', '-DGAME_BOTW160=1',
                            '-I', str(runtime), '-I', str(ROOT / 'games/totk/third_party/d2r_gfx/gfx/nvn/include'),
                            str(ROOT / 'tests/macro_ui_probe.m'),
                            *[str(runtime / p) for p in ('macro_engine.c', 'macro_record.c', 'macro_store.m', 'macro_runtime.m')],
                            '-framework', 'Cocoa', '-framework', 'QuartzCore',
                            '-Wl,-undefined,dynamic_lookup', '-o', str(exe)], check=True)
            run = subprocess.run([str(exe), str(Path(d) / 'profile'), '/tmp/mng-macro-editor.png'], capture_output=True, text=True, timeout=30)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertIn('pass: actual macro UI', run.stdout)

    def test_library_and_shipped_catalog(self):
        with tempfile.TemporaryDirectory() as d:
            exe = Path(d) / 'macro-store'
            subprocess.run(['xcrun', 'clang', '-std=c11', '-fobjc-arc', '-Wall', '-Wextra', '-Werror',
                            '-fsanitize=address,undefined', '-I', str(ROOT / 'shared/runtime'),
                            str(ROOT / 'tests/macro_store_probe.m'), str(ROOT / 'shared/runtime/macro_store.m'),
                            str(ROOT / 'shared/runtime/macro_engine.c'), '-framework', 'Foundation', '-o', str(exe)], check=True)
            run = subprocess.run([str(exe), str(Path(d) / 'library')], capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertIn('pass: macro catalog', run.stdout)

    def test_input_and_recording_contract(self):
        with tempfile.TemporaryDirectory() as d:
            exe = Path(d) / 'macro-probe'
            subprocess.run(['xcrun', 'clang', '-std=c11', '-g', '-Wall', '-Wextra', '-Werror',
                            '-fsanitize=address,undefined', '-I', str(ROOT / 'shared/runtime'),
                            str(ROOT / 'tests/macro_engine_probe.c'),
                            str(ROOT / 'shared/runtime/macro_engine.c'),
                            str(ROOT / 'shared/runtime/macro_record.c'), '-o', str(exe)], check=True)
            run = subprocess.run([str(exe)], capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertIn('pass: macro snapshots', run.stdout)

if __name__ == '__main__':
    unittest.main()
