# manifest-sha

Generate and verify SHA-256 manifests for home directory backups. `bin/manifest` is a bash entry point with no network or package dependencies.

```sh
bin/manifest generate --root "$HOME" --output manifest.sha256
bin/manifest verify --root "$HOME" --manifest manifest.sha256
```

Default excludes cover `.git`, `.cache`, `node_modules`, and common trash paths. Pass `--exclude pattern` to add more. Config defaults live in `config/manifest.toml`; command-line flags win.

Run the test suite with `tests/run.sh`.
