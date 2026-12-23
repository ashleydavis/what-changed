# output-formats

`--output json` and `--output yaml` render the same change as data, without the text report. `targets --output json` is a list a parser can read. An unknown format is refused, and the error names the formats the CLI accepts.

Run it alone with `scripts/smoke-tests.sh output-formats`.
