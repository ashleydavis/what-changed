# init-keeps-config

`init` in a directory with a config keeps that config as it is, and still adds the `.what-changed/` line to `.gitignore`, which a project with a config and no ignore line is missing.

Run it alone with `scripts/smoke-tests.sh init-keeps-config`.
