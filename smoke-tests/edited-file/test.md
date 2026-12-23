# edited-file

An edited file is reported under the target that watches it, the other target is unchanged, and `targets` names only the affected one. `changes` lists the file without grouping it by target. A second `summary` reports the same change, because reporting never moves the baseline.

Run it alone with `scripts/smoke-tests.sh edited-file`.
