import json

import pytest

from evalbench.persist import parse_classification


@pytest.mark.parametrize(
    ("rejected", "identified", "category"),
    [(True, True, 1), (False, True, 2), (True, False, 3), (False, False, 4)],
)
def test_persist_category_mapping(rejected, identified, category):
    value = {
        "rejected": rejected,
        "identified_same_entity": identified,
        "category": category,
        "reasoning": "test",
    }
    assert parse_classification(json.dumps(value))["category"] == category


def test_persist_rejects_internally_inconsistent_category():
    with pytest.raises(ValueError, match="inconsistent"):
        parse_classification(
            json.dumps(
                {
                    "rejected": True,
                    "identified_same_entity": True,
                    "category": 4,
                }
            )
        )

