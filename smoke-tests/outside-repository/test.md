# outside-repository

In a directory that is not a git repository, `summary` fails and names the `git ls-files` command that failed. The suite stops git searching above each test's directory, so this holds wherever the test runner directory is.

Run it alone with `scripts/smoke-tests.sh outside-repository`.
