# Contributing

## Project status

I work on this hobby project in my own spare time. I use it myself, so a good Pull Request is welcome, but I don't give any promises on when I'll look at issues and/or PRs.

## Design principles

ShellFormation is one file, `shellformation.sh`, and stays that way as long as we can. Every change is held to:

- **Simple to read.** A contributor should follow it top to bottom without jumping elsewhere.
- **As few lines as possible.** Prefer cutting or simplifying over adding.
- **Reliable.** No feature is worth flaky behavior.
- **Simple to configure.** Favor sane defaults over new knobs.
- **Self-explanatory to the user.** `--help` and error messages should make the tool learnable without reading docs.

Open an issue before writing a non-trivial feature. It's easier to agree on whether it fits these five before the code exists than to review a finished PR that doesn't.

## Comments

- Explain *why*, never *what*. `pid="${dir##*-}"` needs no comment; `kill -0 "$pid" 2>/dev/null && continue  # still alive, leave it alone` does.
- Keep the deeper rationale in `docs/` and point to it (`# see "Composing two configs" in docs/guest.md`) instead of inlining a paragraph.
- Short clauses, not full sentences: `# still alive, leave it alone`, not `# This means the process is still alive, so we leave it alone.`

## Naming and errors

- `SCREAMING_SNAKE_CASE` only for settings a user can override via env var (`SHELLFORMATION_RAM`, ...). Everything else, functions and local state, is `lower_snake_case`.
- Subcommands are `cmd_<name>()` (`cmd_build`, `cmd_run`, ...), one per top-level command.
- Every error goes to stderr and exits non-zero: `echo "..." >&2; exit 1` (or `return 1` inside a helper). Say what's wrong and, where there's a fix, how to fix it: `"$img exists, 'shellformation rmi $tag' to rebuild."`, not just `"Image exists"`.

## Folder conventions

- **`docs/`** — one file per topic, named `topic-name.md`, kept short and reviewed like production code. Explains the generic concept (what KVM is, what a microVM is), not `shellformation.sh` internals, so it stays useful even to a reader who never opens the script. Link back to where the project acts on that concept, and to related pages. Every new page must be linked from the README's "Further reading".
- **`examples/`** — one `<name>.cloud-init.yaml` per real, user-facing workload, buildable with `shellformation build -f examples/<name>.cloud-init.yaml` and listed in the README. `test.cloud-init.yaml` is the exception: a minimal fixture for `test/e2e.sh`, not a real example, and stays out of user-facing docs.
- **`test/`** — `e2e.sh` is the fast framework suite (`make test`), `e2e_examples.sh` builds and smoke-tests every real example (`make test-examples`), and `e2e_helpers.sh` holds the shared functions both source. New tests go into one of the two suites; don't add new test runner files without discussing it first.

## Before opening a PR

- Run `make test` (end-to-end check, needs QEMU/KVM and network).
- If your change touches an example under `examples/`, also run `make test-examples`.
- If it changes behavior a user would notice, update the README. If it introduces a new concept worth its own background (a new VM subsystem, a new trust boundary), add a page under `docs/` rather than growing the README.
- Commit messages: imperative mood, capitalized, no trailing period, describes the change (`Harden shellformation.sh and docs for public release`, not `Fixed a bug` or `WIP`).

## Dev commands

```bash
make test           # end-to-end release check, isolated from ~/.shellformation
make test-examples  # check the published examples still build and work (slower)
make nuke           # delete ~/.shellformation entirely (images, instance state, VM key)
make nuke-images    # delete only the images folder, keeping configs and the VM key
make icons          # regenerate assets/logo/dist/*.svg from the source logos
```
