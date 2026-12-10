# Security Policy

Thank you for taking the time to report a problem. ShellFormation is a hobby project by one person, provided without warranty (see [LICENSE](LICENSE)).

## Reporting

Please report privately through this repo's **Security and quality** tab → **Report a vulnerability**, not in a public issue. A short report with the commit SHA, steps to reproduce on the latest `main`, and the impact helps the most.

## Scope

The boundary is the VM: guest code should not run code on the host, or touch host files outside the folders you mount. Only the latest `main` is supported.

Out of scope: what the guest does with folders you mounted, the guest reaching the network or host loopback services, attacks that need control of your host files or cloud-init file, the behavior of software you run in the VM (coding agents included), and bugs in QEMU, Ubuntu, Pi or Claude Code (please report those upstream).

## Response

Best effort, with no deadlines and no bug bounty. Not every report will lead to a change. Please hold a public disclosure until a fix ships or we agree on a date.
