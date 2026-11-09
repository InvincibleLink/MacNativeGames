"""Build two mod apps from synthetic resources and verify their manifests remain independent."""
import argparse
import hashlib
import json
import plistlib
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import build_app
from test_build_mod import fake_romfs


class ModVariants(unittest.TestCase):
    def test_variant_name_cannot_escape_the_data_folder(self):
        for value in ('../Base', '/tmp/mod', '.', '..', 'Base/Other', '', 'a' * 49):
            with self.subTest(value=value), self.assertRaises(argparse.ArgumentTypeError):
                build_app.mod_variant_name(value)
        self.assertEqual(build_app.mod_variant_name('Challenge-Base'), 'Challenge-Base')

    def test_two_apps_keep_distinct_signed_mods_and_profile_names(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            tree = root / 'tree'
            files = ['build/totk-native-v121', 'build/pso_manifest.tsv', 'build/pso_title.tsv',
                     'build/spirv-cross/spirv-cross', 'prebuilt/macos-arm64/totk_xlate', 'build/app-launcher',
                     'build/shader-seed/v121/pso_manifest.tsv']
            files += [f'rewritten/v121/{name}.patched.bin' for name in ('main', 'sdk', 'subsdk0')]
            files += [f'build/game-data/v121/{name}' for name in build_app.game_data_files('v121')]
            for relative in files:
                p = tree / relative
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_bytes(b'test')
            (tree / 'build/shader-seed/v121/seed-manifest.json').write_text(json.dumps(dict(
                version='v121', chain='totk-native-v9-unverified', shaders=8000,
                files={'pso_manifest.tsv': hashlib.sha256(b'test').hexdigest()})))
            fake_romfs(tree / 'extracted/v121/romfs')
            (tree / 'scripts').symlink_to(ROOT / 'games/totk/scripts', target_is_directory=True)
            (tree / '.venv/bin').mkdir(parents=True)
            (tree / '.venv/bin/python').symlink_to(sys.executable)
            apps = []
            for name in ('Base', 'Recommended'):
                mod = root / name
                source = mod / 'romfs/Pack/A.pack.zs'
                source.parent.mkdir(parents=True)
                source.write_bytes(name.encode())
                app = root / f'{name}.app'

                def sign(staged, logs):
                    # The manifest must already be inside the app at the moment it is signed.
                    self.assertTrue((staged / 'Contents/Resources/totk/mods/v121/manifest.tsv').is_file())
                    pipelines.assert_called_once()

                with patch.object(build_app, 'sign_app', side_effect=sign), \
                        patch.object(build_app, 'resolve_lists'), \
                        patch.object(build_app, 'mac_pipelines') as pipelines, \
                        patch.object(build_app, 'source_commit', return_value='123abcd'), \
                        patch.object(build_app, 'app_seal_valid', return_value=True):
                    build_app.step_app(tree, app, root / 'logs', version='v121', mod=mod, variant=name)
                self.assertFalse((mod / 'romfs/manifest.tsv').exists())
                apps.append(app)
            identifiers, profiles = set(), set()
            for name, app in zip(('Base', 'Recommended'), apps):
                info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
                identifiers.add(info['CFBundleIdentifier'])
                profiles.add(info['MNGDataFolder'])
                self.assertEqual(info['MNGSourceCommit'], '123abcd')
                self.assertEqual((app / 'Contents/MacOS/TOTK').read_bytes(), b'test')
                for filename in build_app.game_data_files('v121'):
                    self.assertEqual((app / f'Contents/Resources/totk/build/game-data/v121/{filename}').read_bytes(), b'test')
                folder = app / 'Contents/Resources/totk/mods/v121'
                self.assertEqual((folder / 'Pack/A.pack.zs').read_bytes(), name.encode())
                fields = (folder / 'manifest.tsv').read_text().splitlines()[-1].split('\t')
                self.assertEqual(fields[2], hashlib.sha256(name.encode()).hexdigest())
                self.assertEqual(fields[3], hashlib.sha256(b'original a').hexdigest())
            self.assertEqual(len(identifiers), 2)
            self.assertEqual(profiles, {'TOTK-Base', 'TOTK-Recommended'})
            data_info = plistlib.loads((tree / 'build/data-bundles/GameData-v121.bundle/Contents/Info.plist').read_bytes())
            self.assertEqual(data_info['CFBundleIdentifier'], 'org.macnativegames.totk.data.v121')

    def test_library_variants_find_shared_game_data_outside_their_profile(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            tree = root / 'tree'
            for relative in [*(f'rewritten/v121/{name}.patched.bin' for name in ('main', 'sdk', 'subsdk0')),
                             *(f'build/game-data/v121/{name}' for name in build_app.game_data_files('v121'))]:
                file = tree / relative
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(b'test')
            fake_romfs(tree / 'extracted/v121/romfs')
            (tree / 'scripts').symlink_to(ROOT / 'games/totk/scripts', target_is_directory=True)
            (tree / '.venv/bin').mkdir(parents=True)
            (tree / '.venv/bin/python').symlink_to(sys.executable)
            mod = root / 'mod'
            (mod / 'romfs/Pack').mkdir(parents=True)
            (mod / 'romfs/Pack/A.pack.zs').write_bytes(b'library mod')

            for base in (None, root / 'external/GameData'):
                with self.subTest(base=base), \
                        patch.object(build_app.Path, 'home', return_value=root / 'home'), \
                        patch.object(build_app, 'place_seed'), patch.object(build_app, 'place_runtime'), \
                        patch.object(build_app, 'mac_pipelines'), patch.object(build_app, 'sign_app'), \
                        patch.object(build_app, 'app_seal_valid', return_value=True), \
                        patch.object(build_app, 'source_commit', return_value='123abcd'), \
                        patch.object(build_app, 'data_bundle') as data_bundle:
                    app = root / ('external.app' if base else 'default.app')
                    build_app.step_app(tree, app, root / 'logs', version='v121', mod=mod, variant='Base',
                                       game_data='library', game_data_folder=base)
                    folder = build_app.library_game_data('totk', 'v121', base)
                    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
                    self.assertEqual(Path(info['MNGGameDataFolder']) / 'v121', folder)
                    self.assertEqual(info['MNGDataFolder'], 'TOTK-Base')
                    self.assertEqual(info['MNGSourceCommit'], '123abcd')
                    self.assertEqual((folder / 'romfs.bin').read_bytes(), b'original aoriginal b')
                    manifest = app / 'Contents/Resources/totk/mods/v121/manifest.tsv'
                    fields = manifest.read_text().splitlines()[-1].split('\t')
                    self.assertEqual(fields[2:], [hashlib.sha256(b'library mod').hexdigest(),
                                                hashlib.sha256(b'original a').hexdigest()])
                    self.assertFalse((app / 'Contents/Resources/totk/extracted/v121/romfs/romfs.bin').exists())
                    data_bundle.assert_not_called()


if __name__ == '__main__':
    unittest.main()
