"""Apply the preregistered rule only after all three arms have valid replicates."""
import argparse
import json
from pathlib import Path
import statistics


def score(manifest, grades):
    scores = {arm: [] for arm in "ABC"}
    ids = set()
    for trial in manifest["trials"]:
        trial_id = trial["trial"]
        if trial_id in ids:
            raise ValueError("duplicate trial ID")
        ids.add(trial_id)
        grade = grades.get(trial_id, {})
        if grade.get("valid") is not True:
            continue
        fields = {"automated": 6, "coverage": 2, "quality": 2}
        for field, upper in fields.items():
            value = grade.get(field)
            if type(value) is not int or not 0 <= value <= upper:
                raise ValueError(f"invalid score for {field}")
        scores[trial["arm"]].append(sum(grade[field] for field in fields))
    if set(grades) - ids:
        raise ValueError("grade outside preregistered fixture manifest")
    if any(len(values) != 3 for values in scores.values()):
        return {"scores": scores, "medians": None, "retain": None}
    medians = {arm: statistics.median(values) for arm, values in scores.items()}
    retain = "B" if medians["B"] - medians["C"] >= 2 else "C"
    if medians["A"] - medians[retain] >= 2:
        retain = "A"
    return {"scores": scores, "medians": medians, "retain": retain}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("manifest", type=Path)
    parser.add_argument("grades", type=Path)
    args = parser.parse_args()
    print(json.dumps(score(json.loads(args.manifest.read_text()),
                           json.loads(args.grades.read_text())), indent=2))
