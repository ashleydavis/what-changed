# install-hooks.sh

Turns on the Git hooks in `.githooks/` for this clone, so [`test-everything.sh`](test-everything.md) runs before each commit. Run it once per clone, because Git keeps this setting in the clone's own configuration.

## Usage

```bash
./scripts/install-hooks.sh
```

## How it works

It sets `core.hooksPath` to `.githooks` in the clone's Git configuration. The path is relative, so the hooks also work in a worktree.
