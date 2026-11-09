"""Preserve a v2 mod's heaps while adding the same 2K allocation as for a retail v7 file."""
import json
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'games/totk/scripts'))
from make_mod_manifest import heap_sizes, heapdef_carried
from test_mod_manifest import sarc, HAS_ZSTD

HEAP = 'System/HeapSize/Product.Nin_NX_NVN.HeapDef.byml.zs'


def heapdef(version):
    keys = ['DynamicTextureAllocatorMem', 'Graphics', 'Heaps', 'OtherHeap', 'Size']
    data = bytearray(b'YB' + struct.pack('<HIII', version, 16, 0, 0))
    strings = b''
    offsets = []
    for key in keys:
        offsets.append(4 + 4 * (len(keys) + 1) + len(strings))
        strings += key.encode() + b'\0'
    offsets.append(4 + 4 * (len(keys) + 1) + len(strings))
    data += struct.pack('<I', 0xc2 | (len(keys) << 8)) + struct.pack('<6I', *offsets) + strings
    data += bytes(-len(data) % 4)

    def node(entries):
        offset = len(data)
        data.extend(struct.pack('<I', 0xc1 | len(entries) << 8))
        for key, kind, value in entries:
            data.extend(struct.pack('<II', keys.index(key) | kind << 24, value))
        return offset

    children = [(name, node([('Size', 0xd1, size)])) for name, size in
                [('DynamicTextureAllocatorMem', 120000), ('Graphics', 210000), ('OtherHeap', 31337)]]
    heaps = node([(name, 0xc1, offset) for name, offset in children])
    root = node([('Heaps', 0xc1, heaps)])
    struct.pack_into('<I', data, 12, root)
    return bytes(data)


@unittest.skipUnless(HAS_ZSTD, 'needs Python 3.14 zstd')
class HeapDefVersions(unittest.TestCase):
    def test_overlay_and_manifest_preserve_v2_and_v7_mod_values(self):
        from compression import zstd
        for version in (2, 7):
            with self.subTest(version=version), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                scripts = root / 'scripts'
                scripts.mkdir()
                script = scripts / 'make_output_res_overlay.py'
                script.write_bytes((ROOT / 'games/totk/scripts/make_output_res_overlay.py').read_bytes())
                folder = root / 'extracted/v121/romfs'
                folder.mkdir(parents=True)
                entries, image = [], b''
                for name, data in [('Pack/ZsDic.pack.zs', zstd.compress(sarc({}))),
                                   (HEAP, zstd.compress(heapdef(7)))]:
                    entries.append(dict(path=name, offset=len(image), size=len(data)))
                    image += data
                (folder / 'romfs.bin').write_bytes(image)
                (folder / 'index.json').write_text(json.dumps(dict(status='pass', files=entries)))
                mod = root / 'mod.byml.zs'
                original = heapdef(version)
                mod.write_bytes(zstd.compress(original))
                result = subprocess.run([sys.executable, script, '2560x1440', '--version', 'v121', '--heapdef', mod],
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                output = root / f'extracted/v121/romfs-patches-out/2560x1440/{HEAP}'
                patched = zstd.decompress(output.read_bytes())
                self.assertEqual(patched[:4], original[:4])
                before, after = heap_sizes(original), heap_sizes(patched)
                self.assertEqual(after['OtherHeap'], before['OtherHeap'])
                growth = after['Graphics'] - before['Graphics']
                self.assertGreater(growth, 0)
                self.assertEqual(after['DynamicTextureAllocatorMem'] - before['DynamicTextureAllocatorMem'], growth)
                self.assertTrue(heapdef_carried(mod, output))
                self.assertEqual(mod.read_bytes(), zstd.compress(original))


if __name__ == '__main__':
    unittest.main()
