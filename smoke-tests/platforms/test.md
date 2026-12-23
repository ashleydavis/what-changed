# platforms

One target names this machine's platform and one names another platform, so the same config checks both sides wherever the suite runs. After a change, `targets` and `targets list` never name the other platform's target, and `summary` reports it as `wrong-platform` rather than unchanged, without calling the files it watches "Watched by no target". JSON output records whether each target applies here. `targets list` names every runnable target whatever has changed, where `targets` names none after a capture. `targets list --output json` reads the option from the subcommand: when `targets` and `targets list` both declared `--output`, the flag resolved to the parent's copy and a request for JSON returned text.

Run it alone with `scripts/smoke-tests.sh platforms`.
