# version

`--version` and `-v` print the version and exit 0, `version` names the build, and `version --output json` prints the version and commit hash as JSON. The release workflow writes the version into the build, so a working copy reads "dev" and a release its version number: the test checks that the version reaches the output, never its value.

Run it alone with `scripts/smoke-tests.sh version`.
