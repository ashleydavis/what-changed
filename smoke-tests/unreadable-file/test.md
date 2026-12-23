# unreadable-file

A file the CLI cannot read is reported with the reason, "permission denied", in the text output and in the JSON output's `reason` field. The test makes the file unreadable with `chmod 000`, which has no effect as root or on Windows, so there it passes without checking anything and says why in its log.

Run it alone with `scripts/smoke-tests.sh unreadable-file`.
