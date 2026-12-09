import copy
import importlib.util
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('keyboard_skins', ROOT / 'scripts/keyboard-skins.py')
skins = importlib.util.module_from_spec(spec)
spec.loader.exec_module(skins)

class SkinContractTests(unittest.TestCase):
    def setUp(self):
        self.catalog = json.loads((ROOT / 'Design/Skins/template.json').read_text())
    def test_template_and_shipping_catalog(self):
        skins.validate(self.catalog)
        skins.validate(json.loads((ROOT / 'Shared/KeyboardSkins.json').read_text()))
    def test_layout_and_unknown_fields_fail_at_every_level(self):
        for target in [self.catalog, self.catalog['skins'][1], self.catalog['skins'][1]['light'], self.catalog['skins'][1]['surface']]:
            for field in ['width', 'height', 'spacing', 'fontSize', 'rows', 'hitTarget', 'gesture', 'imageURL']:
                target[field] = 12
                with self.assertRaises(ValueError): skins.validate(self.catalog)
                del target[field]
    def test_bad_ids_and_missing_native(self):
        for ident in ['native', 'Bad ID', '../skin', 'x' * 49]:
            candidate = copy.deepcopy(self.catalog); candidate['skins'][1]['id'] = ident
            with self.assertRaises(ValueError): skins.validate(candidate)
        with self.assertRaises(ValueError): skins.validate({'schemaVersion': 1, 'skins': [self.catalog['skins'][1]]})
    def test_incomplete_palettes_colors_and_numbers(self):
        for field, value in [('radius', -1), ('radius', 25), ('radius', float('nan')), ('borderWidth', 3), ('radius', True)]:
            candidate = copy.deepcopy(self.catalog); candidate['skins'][1]['surface'][field] = value
            with self.assertRaises(ValueError): skins.validate(candidate)
        for value in ['red', '#FFFFFF00', '#GG0000', 123]:
            candidate = copy.deepcopy(self.catalog); candidate['skins'][1]['dark']['text'] = value
            with self.assertRaises(ValueError): skins.validate(candidate)
        del self.catalog['skins'][1]['dark']
        with self.assertRaises(ValueError): skins.validate(self.catalog)

    def test_aqua_gradient_bounds_and_geometry_rejection(self):
        valid = json.loads((ROOT / 'Shared/KeyboardSkins.json').read_text())
        for change in [lambda c: c.update(schemaVersion=1),
                       lambda c: c['skins'][1]['light']['gradients']['key'][1].update(position=1.1),
                       lambda c: c['skins'][1]['light']['gradients']['key'][0].update(position=.1),
                       lambda c: c['skins'][1]['light']['gradients']['key'][1].update(color='red'),
                       lambda c: c['skins'][1]['light']['gradients']['key'][0].update(width=99),
                       lambda c: c['skins'][1]['surface'].update(pillRadius=25)]:
            candidate = copy.deepcopy(valid); change(candidate)
            with self.assertRaises(ValueError): skins.validate(candidate)

    def test_finish_is_bounded_paint_only(self):
        valid = json.loads((ROOT / 'Shared/KeyboardSkins.json').read_text())
        for group, field, value in [('stripes', 'spacing', 0), ('stripes', 'width', 99), ('keyShadow', 'blur', 99), ('actionRadial', 'start', .9), ('actionHighlight', 'height', 3), ('innerHighlight', 'fontSize', 22)]:
            candidate = copy.deepcopy(valid)
            candidate['skins'][1]['light']['finish'][group][field] = value
            with self.assertRaises(ValueError): skins.validate(candidate)
        candidate = copy.deepcopy(valid); candidate['schemaVersion'] = 2
        with self.assertRaises(ValueError): skins.validate(candidate)

if __name__ == '__main__': unittest.main()
