"""Read-only player status adapter and native view; no game assets required."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
ROOT=Path(__file__).resolve().parents[1]
@unittest.skipUnless(sys.platform=='darwin','native macOS status view')
class BotwStatusTests(unittest.TestCase):
    def test_adapter_motion_and_view(self):
        with tempfile.TemporaryDirectory() as d:
            exe=Path(d)/'status-probe'
            subprocess.run(['xcrun','clang','-std=c11','-fobjc-arc','-DGAME_BOTW160=1','-Wall','-Wextra','-Werror','-I',str(ROOT/'games/totk/runtime'),str(ROOT/'tests/botw_status_probe.m'),'-framework','Cocoa','-framework','QuartzCore','-o',str(exe)],check=True)
            subprocess.run([str(exe)],check=True,timeout=20)
