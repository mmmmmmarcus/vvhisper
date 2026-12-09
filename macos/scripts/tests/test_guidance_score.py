import sys
from pathlib import Path
import unittest


sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "guidance_audit"))
from score import score


class GuidanceScoreTests(unittest.TestCase):
    def grade(self, a, b, c):
        manifest = {"trials": []}
        grades = {}
        for arm, scores in zip("ABC", [a, b, c]):
            for i, points in enumerate(scores):
                trial = f"{arm}{i}"
                manifest["trials"].append({"trial": trial, "arm": arm})
                if points is not None:
                    automated = min(6, points)
                    coverage = min(2, points - automated)
                    grades[trial] = {"valid": True, "automated": automated, "coverage": coverage,
                                     "quality": points - automated - coverage}
        return score(manifest, grades)

    def test_ties_choose_least_context(self):
        self.assertEqual(self.grade([5, 6, 7], [6] * 3, [6] * 3)["retain"], "C")

    def test_largest_arm_must_outperform_current_winner(self):
        self.assertEqual(self.grade([8] * 3, [7] * 3, [5] * 3)["retain"], "B")
        self.assertEqual(self.grade([9] * 3, [7] * 3, [5] * 3)["retain"], "A")
        self.assertEqual(self.grade([8] * 3, [7] * 3, [6] * 3)["retain"], "A")

    def test_missing_run_has_no_prune_decision(self):
        result = self.grade([10] * 3, [0, 0, None], [0] * 3)
        self.assertIsNone(result["medians"])
        self.assertIsNone(result["retain"])
