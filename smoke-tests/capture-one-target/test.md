# capture-one-target

With both targets changed, capturing `unit` captures that target alone, and `targets` still names `documentation`. This is the rule the per-target baseline exists for: capturing `unit` after the unit tests passed must not mark `documentation` as up to date, because its tests never ran.

Run it alone with `scripts/smoke-tests.sh capture-one-target`.
