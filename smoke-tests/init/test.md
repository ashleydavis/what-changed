# init

`init` in an empty directory writes a config to edit and a `.gitignore` that ignores `.what-changed/`. That line is the one people forget when they set the tool up themselves; without it the tool lists its own files as untracked changes and every target looks affected on every run. A second `init` succeeds and says the project is set up already.

Run it alone with `scripts/smoke-tests.sh init`.
