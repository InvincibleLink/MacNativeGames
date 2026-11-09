#!/usr/bin/env python3
"""Breath of the Wild: extract and verify the 1.6.0 or 1.9.0 ExeFS from the game file.

The game file is a separate 1.6.0 or 1.9.0 update NSP or a combined cartridge image. Common NSP tickets are supported. The code
comes from the update's Program NCA (the one with a BKTR section, title 01007EF00011E000): its ExeFS
section is read in place, the FS header hash, the hash table and every data block are verified, and the files are
written with an extraction-manifest.json in the format of games/totk/scripts/extract_exefs.py (build_app.py reads it).
If the card holds several updates, --expected selects exactly one by the version manifest's ExeFS hashes.
usage: extract_exefs.py <game file> --keys <prod.keys> --output <new folder> [--expected <version manifest>]
"""
import argparse
import hashlib
import json
import sys
from pathlib import Path

TOTK_SCRIPTS = next(p for p in (Path(__file__).resolve().parents[2] / 'totk/scripts', Path(__file__).resolve().parents[2] / 'scripts')
                    if (p / 'extract_exefs.py').exists())
sys.path.insert(0, str(TOTK_SCRIPTS))
from extract_exefs import common_tickets, container_entries, load_keys, nca_inventory, require  # noqa: E402
from botw_program import update_program, verified_exefs  # noqa: E402


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('game', type=Path)
    ap.add_argument('--keys', required=True, type=Path)
    ap.add_argument('--output', required=True, type=Path)
    ap.add_argument('--expected', type=Path, action='append', help='version manifest selecting an update; repeat for supported versions')
    a = ap.parse_args()
    expected = [json.loads(path.read_text()) for path in a.expected] if a.expected else None
    require(not a.output.exists(), 'Output already exists; choose a new directory')
    keys = load_keys(a.keys)
    with a.game.open('rb') as f:
        kind, entries = container_entries(f, a.game.stat().st_size)
        records = nca_inventory(f, entries, keys)
        tickets = common_tickets(f, entries)
        record, hdr = update_program(records, f, keys, tickets, expected)
        i, files = verified_exefs(f, record, hdr, keys, tickets)
        a.output.mkdir(parents=True)
        extracted = []
        for name, data in files:
            (a.output / name).write_bytes(data)
            extracted.append({'name': name, 'size': len(data), 'sha256': hashlib.sha256(data).hexdigest()})
        manifest = {'source': str(a.game.resolve()), 'source_size': a.game.stat().st_size,
                    'source_mtime_ns': a.game.stat().st_mtime_ns, 'container': kind,
                    'nca_inventory': [r for r, _ in records], 'program': record, 'section_index': i,
                    'integrity': 'FS header, ExeFS hash table, and every ExeFS data block verified; RSA signatures not checked',
                    'files': extracted}
        (a.output.parent / 'extraction-manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
        print(json.dumps({'integrity': manifest['integrity'], 'files': extracted}, indent=2))
        return


if __name__ == '__main__':
    main()
