# Contributing

## Project status

I work on this hobby project in my own spare time. I use it myself, so a good Pull Request is welcome, but I don't give any promises on when I'll look at issues and/or PRs.

## Design principles

Keep ShellFormation small and easy to understand. Today, the implementation lives in `shellformation.sh`. Prefer that layout while it keeps the code easy to follow. Split out code when a clear boundary makes the project easier to understand or maintain.

Every change should follow these principles:

- **Keep changes easy to follow.** Make it clear what the change does and where it takes effect.
- **Keep it small.** Prefer cutting or simplifying over adding.
- **Reliable.** No feature is worth flaky behavior.
- **Simple to configure.** Favor sane defaults over new knobs.
- **Self-explanatory to the user.** `--help` and error messages should make the tool learnable without reading docs.

Open an issue before writing a non-trivial feature. It's easier to agree on whether it fits these five before the code exists than to review a finished PR that doesn't.

## Comments

- Explain the reason for a choice when it isn't obvious from the code. For example, `mkdir -p "$instances_dir"  # allow reruns when the directory already exists` explains why `-p` matters. `# create the instances directory` just repeats the command.
- Keep inline comments short. Keep the reason for a code choice next to the code, and link to `docs/knowledge/` when background would help (`# see "Merging multiple cloud-config parts" in docs/knowledge/cloud-init-provisioning.md`).

## Naming and errors

- `SCREAMING_SNAKE_CASE` only for settings a user can override via env var (`SHELLFORMATION_RAM`, ...). Everything else, functions and local state, is `lower_snake_case`.
- Subcommands are `cmd_<name>()` (`cmd_build`, `cmd_run`, ...), one per top-level command.
- When a command fails, print a clear error to stderr and exit non-zero. Say what failed, give the cause if you know it, and suggest a fix if there is one: `"$img exists, 'shellformation rmi $tag' to rebuild."`, not just `"Image exists"`.

## Folder conventions

- **`docs/knowledge/`**: one file per topic, named `topic-name.md`, kept short and reviewed like production code. Explains the generic concept (what KVM is, what a microVM is), never this project's names, paths or decisions, so it stays true whatever the project decides. Every fact cites a primary source, precise enough to find the exact version used. Every new page must be linked from `docs/README.md`.
- **`examples/`**: one `<name>.cloud-init.yaml` per real, user-facing workload, buildable with `shellformation build -f examples/<name>.cloud-init.yaml` and listed in the README. `test.cloud-init.yaml` is the exception: a minimal fixture for `test/e2e.sh`, not a real example, and stays out of user-facing docs.
- **`test/`**: `e2e.sh` is the fast framework suite (`make test`), `e2e_examples.sh` builds and smoke-tests every real example (`make test-examples`), and `e2e_helpers.sh` holds the shared functions both source. New tests go into one of the two suites; don't add new test runner files without discussing it first.

## Before opening a PR

- For behavior changes, run `make test` on a supported host if you can. See the [README prerequisites](README.md#prerequisites). The tests also need network access.
- If your change touches an example under `examples/`, run `make test-examples` if you can.
- In your PR, say what you tested and what you couldn't verify, especially for platform-specific changes.
- Text or code taken from another project must be under a license compatible with this project's MIT license, and keep its original copyright and license notices.
- If it changes behavior a user would notice, update the README. If it introduces a new concept worth its own background (a new VM subsystem, a new trust boundary), add a page under `docs/knowledge/` rather than growing the README.
- Commit messages: imperative mood, capitalized, no trailing period, describes the change (`Harden shellformation.sh and docs for public release`, not `Fixed a bug` or `WIP`).
- Every commit has a subject and a concise body, separated by a blank line. The subject follows the format above. The body explains why the change was needed and what it does, including relevant validation.

## Dev commands

```bash
make test           # end-to-end release check, isolated from ~/.shellformation
make test-examples  # check the published examples still build and work (slower)
make nuke           # delete ~/.shellformation entirely (images, instance state, VM key)
make nuke-images    # delete only the images folder, keeping configs and the VM key
make icons          # regenerate assets/logo/dist/*.svg from the source logos
```
