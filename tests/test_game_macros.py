"""Pure production macro core, with sanitizers and no game assets."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

class MacroCore(unittest.TestCase):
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
