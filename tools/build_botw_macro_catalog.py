"""Compile overlapping button pulses; atMs is a press START, holdMs is independent.

Do not turn each row into press -> release -> next row: vendor macros deliberately
start another button while the previous button or rune menu is still held.
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUTTONS = 'A B X Y L3 R3 L R ZL ZR PLUS MINUS LEFT UP RIGHT DOWN'.split()


def events_for(recipe):
    groups = {}

    def group(at, note):
        if not isinstance(at, int) or at < 0:
            raise ValueError('atMs must be a nonnegative integer')
        row = groups.setdefault(at, dict(at=at*1000, down=[], up=[], axes={}, notes=[]))
        row['notes'].append(note)
        return row

    for pulse in recipe['pulses']:
        start, hold = pulse['atMs'], pulse['holdMs']
        if not isinstance(hold, int) or hold <= 0 or any(b not in BUTTONS for b in pulse['buttons']):
            raise ValueError('invalid button pulse')
        group(start, pulse['note'])['down'].extend(pulse['buttons'])
        group(start+hold, '松开：'+pulse['note'])['up'].extend(pulse['buttons'])
    for axis in recipe.get('axes', []):
        group(axis['atMs'], axis['note'])['axes'].update({str(k): v for k,v in axis['values'].items()})
    result = []
    for at, row in sorted(groups.items()):
        event = dict(id=f"{recipe['key']}-{at}", at=row['at'], note='；'.join(row['notes']))
        for key in ('down', 'up', 'axes'):
            if row[key]:
                event[key] = row[key]
        if set(event.get('down', [])) & set(event.get('up', [])):
            raise ValueError('one button has two opposite edges at the same time')
        result.append(event)
    return result


def build_catalog(existing, recipes):
    catalog = [i for i in existing if i['macroId'] not in ('windbomb', 'tcr', 'windbomb-relay')]
    for recipe in recipes:
        events = events_for(recipe)
        owned = [b for b in BUTTONS if any(b in p['buttons'] for p in recipe['pulses'])]
        axes = sorted({int(k) for a in recipe.get('axes', []) for k in a['values']})
        for version in recipe['variants']:
            unit = recipe.get('clock', 'microsecond')
            fps = version.get('referenceFps', 30)
            playback = events
            duration = events[-1]['at'] + 100000
            if unit == 'input_frame':
                playback = [dict(e, at=(e['at'] * fps + 500000) // 1000000) for e in events]
                if any(b['at'] <= a['at'] for a,b in zip(playback, playback[1:])):
                    raise ValueError('frame quantization collapses event groups; author grouped frame events explicitly')
                duration = (duration * fps + 500000) // 1000000
            elif unit != 'microsecond':
                raise ValueError('unsupported recipe clock')
            catalog.append(dict(schemaVersion=1, macroId=recipe['macroId'], name=recipe['name'], gameId='botw', variant=dict(
                id=version['id'], name=version['name'], buttonTitle=version['buttonTitle'], revisionId=recipe.get('revisionId', 'builtin-2026-12-01-pulses-2'), source='builtin',
                reference=dict(gameVersions=['1.6.0', '1.9.0'], scene=recipe['scene'], tips=recipe['tips'], sources=recipe['sources']),
                timeline=dict(unit=unit, referenceFps=fps, duration=duration, events=playback),
                input=dict(policy='takeover', ownedButtons=owned, ownedAxes=axes),
                repeat=dict(mode='count', count=1, gap=0))))
            if recipe.get('execution'):
                catalog[-1]['variant']['execution'] = dict(recipe['execution'])
    return catalog


def update_catalog():
    source = ROOT / 'games/botw/assets/macros/catalog.json'
    recipes = json.loads((source.parent / 'recipes.json').read_text())
    catalog = build_catalog(json.loads(source.read_text()), recipes)
    source.write_text(json.dumps(catalog, ensure_ascii=False, indent=2)+'\n')
    return catalog


if __name__ == '__main__':
    update_catalog()
