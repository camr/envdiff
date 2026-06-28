# envdiff

Diff two `.env` files by key. Values are never shown.

Built for teams that need to audit environment drift between staging and production without leaking secrets into logs, terminals, or CI output.

## Install

**Homebrew (macOS / Linux):**
```sh
brew install camr/tap/envdiff
```

**Go install:**
```sh
go install github.com/camr/envdiff@latest
```

**Download binary** (Linux, macOS, Windows) from the [releases page](https://github.com/camr/envdiff/releases).

## Usage

```
envdiff [flags] <file-a> <file-b>

Diff two .env files by key. Values are never shown.
Use - to read file-a from stdin.

flags:
  -v          also print keys with identical values
  --no-color  disable colored output
  --version   print version and exit

exit codes:
  0  files are equivalent
  1  differences found
  2  error (bad args, file not found, etc.)
```

## Example

```
$ envdiff .env.example .env.production
--- .env.example  +++ .env.production
1 removed, 1 added, 2 changed

- REMOVED_KEY                               (only in .env.example)
+ NEW_KEY                                   (only in .env.production)
~ DATABASE_URL                              (changed)
~ SECRET_KEY                                (changed)
```

With `-v` to also show matching keys:

```
$ envdiff -v .env.example .env.production
--- .env.example  +++ .env.production
1 removed, 1 added, 2 changed, 1 same

- REMOVED_KEY                               (only in .env.example)
+ NEW_KEY                                   (only in .env.production)
~ DATABASE_URL                              (changed)
~ SECRET_KEY                                (changed)
= API_KEY                                   (same)
```

Identical files produce no output and exit 0 — safe in CI:

```sh
envdiff .env.example .env || echo "environment drift detected"
```

Pipe-friendly with `--no-color`:

```sh
envdiff --no-color .env.staging .env.production | grep '^~'
```

## Supported formats

- `KEY=value`
- `KEY="value"` and `KEY='value'` (quotes stripped)
- `export KEY=value`
- Comments (`# ...`) and blank lines are ignored

## Design

- **Values never appear in output** — only key names and their diff status
- **Exit 1 on any difference** — integrate directly into pre-deploy scripts or CI gates
- **Color auto-detected** — respects `NO_COLOR` env var and disables when piped
- **Single static binary** — no runtime dependencies

## License

MIT
