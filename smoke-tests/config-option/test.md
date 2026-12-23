# config-option

`--config` with no value fails. `--config` with a value on a subcommand reaches that subcommand: the CLI fails on the missing file and names it. This guards a regression in which `--config` was declared on the program as well as on each subcommand, and resolved to the program's copy, where no code read it. The flag was accepted, ignored, and the default config used instead.

Run it alone with `scripts/smoke-tests.sh config-option`.
