#!/usr/bin/env python3
"""Validate the paint-only catalog shared by iOS and Android. No dependencies."""
import argparse
import json
import re
from pathlib import Path

COLORS = {'background', 'key', 'function', 'action', 'text', 'actionText', 'border'}

def exact(obj, fields, where):
    if not isinstance(obj, dict) or set(obj) != fields:
        raise ValueError(f'{where}: expected only {sorted(fields)}')

def number(value, low, high):
    if type(value) not in (int, float) or not low <= value <= high:
        raise ValueError(f'Expected finite number from {low} to {high}')

def validate_finish(finish):
    exact(finish, {'radius', 'borderOpacity', 'stripes', 'keyShadow', 'actionShadow', 'innerHighlight', 'actionRadial', 'actionHighlight', 'retainWhileRecording', 'emphasizeReturn'}, 'finish')
    number(finish['radius'], 0, 24); number(finish['borderOpacity'], 0, 1)
    for key in ('retainWhileRecording', 'emphasizeReturn'):
        if type(finish[key]) is not bool: raise ValueError('Expected paint-state boolean')
    def color(value):
        if not isinstance(value, str) or not re.fullmatch(r'#[0-9a-fA-F]{6}', value): raise ValueError('Invalid finish color')
    stripe = finish['stripes']; exact(stripe, {'color', 'opacity', 'spacing', 'width'}, 'stripes')
    color(stripe['color']); number(stripe['opacity'], 0, 1); number(stripe['spacing'], 2, 16); number(stripe['width'], .25, 2)
    if stripe['width'] >= stripe['spacing']: raise ValueError('Stripe must fit its repeat')
    for key in ('keyShadow', 'actionShadow', 'innerHighlight'):
        shadow = finish[key]; exact(shadow, {'color', 'opacity', 'blur', 'y'}, key)
        color(shadow['color']); number(shadow['opacity'], 0, 1); number(shadow['blur'], 0, 4); number(shadow['y'], 0, 4)
    radial = finish['actionRadial']; exact(radial, {'color', 'centerY', 'radiusX', 'radiusY', 'start', 'end'}, 'radial')
    color(radial['color'])
    for key in ('centerY', 'start', 'end'): number(radial[key], 0, 1)
    for key in ('radiusX', 'radiusY'): number(radial[key], .1, 2)
    if radial['start'] >= radial['end']: raise ValueError('Radial stops must increase')
    shine = finish['actionHighlight']; exact(shine, {'opacity', 'inset', 'height'}, 'highlight')
    number(shine['opacity'], 0, 1); number(shine['inset'], 0, 4); number(shine['height'], .1, 1)

def validate(catalog):
    exact(catalog, {'schemaVersion', 'skins'}, 'catalog')
    if type(catalog['schemaVersion']) is not int or catalog['schemaVersion'] not in (1, 2, 3):
        raise ValueError('Unsupported schemaVersion')
    skins = catalog['skins']
    if not isinstance(skins, list) or not 1 <= len(skins) <= 32:
        raise ValueError('Expected 1 to 32 skins')
    ids = set()
    for skin in skins:
        if not isinstance(skin, dict):
            raise ValueError('Expected skin object')
        native = skin.get('id') == 'native'
        exact(skin, {'id', 'name'} if native else {'id', 'name', 'light', 'dark', 'surface'}, 'skin')
        ident = skin['id']
        if not isinstance(ident, str) or not re.fullmatch(r'[a-z][a-z0-9-]{0,47}', ident) or ident in ids:
            raise ValueError('Invalid or duplicate skin id')
        ids.add(ident)
        if not isinstance(skin['name'], str) or not skin['name'].strip() or len(skin['name']) > 60:
            raise ValueError(f'{ident}: invalid name')
        if native:
            continue
        for mode in ('light', 'dark'):
            palette = skin[mode]
            optional = {'gradients'} if catalog['schemaVersion'] >= 2 and isinstance(palette, dict) and 'gradients' in palette else set()
            if catalog['schemaVersion'] == 3 and isinstance(palette, dict) and 'finish' in palette:
                optional.add('finish')
                validate_finish(palette['finish'])
                if 'gradients' not in palette: raise ValueError('Finish requires gradients')
            exact(palette, COLORS | optional, f'{ident}.{mode}')
            if 'gradients' in optional:
                exact(palette['gradients'], {'key', 'function', 'action'}, 'gradients')
                for stops in palette['gradients'].values():
                    if not isinstance(stops, list) or not 2 <= len(stops) <= 8:
                        raise ValueError('Expected 2 to 8 gradient stops')
                    previous = -1
                    for stop in stops:
                        exact(stop, {'position', 'color'}, 'gradient stop')
                        position = stop['position']
                        if type(position) not in (int, float) or not 0 <= position <= 1 or position <= previous:
                            raise ValueError('Gradient stops must increase from 0 to 1')
                        previous = position
                        if not isinstance(stop['color'], str) or not re.fullmatch(r'#[0-9a-fA-F]{6}', stop['color']):
                            raise ValueError('Invalid gradient color')
                    if stops[0]['position'] != 0 or stops[-1]['position'] != 1:
                        raise ValueError('Gradient must cover the full key')
            for color in [palette[key] for key in COLORS]:
                if not isinstance(color, str) or not re.fullmatch(r'#[0-9a-fA-F]{6}', color):
                    raise ValueError(f'{ident}.{mode}: expected opaque #RRGGBB colors')
        optional = {'pillRadius'} if catalog['schemaVersion'] >= 2 and isinstance(skin['surface'], dict) and 'pillRadius' in skin['surface'] else set()
        exact(skin['surface'], {'radius', 'borderWidth'} | optional, f'{ident}.surface')
        for key, maximum in [('radius', 24), ('borderWidth', 2)] + ([('pillRadius', 24)] if optional else []):
            value = skin['surface'][key]
            if type(value) not in (int, float) or not 0 <= value <= maximum:
                raise ValueError(f'{ident}.{key}: expected 0 to {maximum}')
    if 'native' not in ids:
        raise ValueError('Native fallback is required')
    return catalog

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('catalog', nargs='?', type=Path, default=Path(__file__).resolve().parents[1] / 'Shared/KeyboardSkins.json')
    args = parser.parse_args()
    try:
        result = validate(json.loads(args.catalog.read_text()))
    except (ValueError, OSError) as error:
        parser.exit(1, f'Skin validation failed: {error}\n')
    print(f"Validated {len(result['skins'])} keyboard skins (paint only)")
