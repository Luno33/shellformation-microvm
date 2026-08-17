# Supply-Chain Verification

Downloading a build artifact over the network raises two separate questions: did the download complete correctly, and did it actually come from the publisher. Two different mechanisms answer them.

## Checksum: proves integrity, but not origin

A cryptographic hash (SHA-256, say) published alongside the artifact lets a verifier recompute it locally and compare. A mismatch means corruption or tampering somewhere in transit. A match proves only that the file equals whatever produced that hash, it says nothing about who produced it.

If the checksum is fetched from the same server, over the same connection, as the artifact, it shares that connection's trust root. A compromised Transport Layer Security (TLS) trust store, or a corporate proxy that re-signs certificates, can tamper with both consistently. The checksum still matches, both are simply wrong together.

## Signature: proves origin

A cryptographic signature closes that gap. The publisher signs with a private key only they hold. The verifier checks the signature against the matching public key, pinned by fingerprint from a source independent of this download, once, ahead of time. Trust now rests on that pinned fingerprint, not on whatever connection happened to carry today's download.

## Making a signature check optional

Verifying a signature usually needs a dedicated tool. Requiring that tool on every machine that runs the verification is itself a cost, one more dependency, one more thing that can go wrong or be attacked. Making the check opportunistic, run it when the tool is present, warn and fall back to checksum-only when it isn't, keeps the checksum as the floor everyone gets, and adds the stronger guarantee for free wherever the tool already exists, without forcing it on everyone.

## Fail closed, not open, once attempted

If the tool is present and a check is attempted, any failure (an unreachable key server, the wrong key, a bad signature) has to fail the operation outright, never fall back silently to the checksum-only path. Otherwise an attacker able to interfere with the network could deliberately break just the signature check, by blocking the key fetch, say, forcing the weaker path exactly when they need it and defeating the reason the check exists.

## Rebuilding from source proves integrity, not origin either

Cloning a named commit and rebuilding it yourself, then comparing the result's hash to a published artifact, closes the same gap a same-origin checksum leaves open: tampering in the download channel. It closes nothing else. If the upstream project's own source or release pipeline is compromised, a rebuild reproduces that same compromised artifact bit for bit, the comparison matches, and nothing catches it. Proving who wrote a commit needs a signature checked against a key pinned independently of that project's own repository or release infrastructure. Without one, picking which commit to trust is a judgment call, not a verification.

## Updating a pinned hash or fingerprint

This repo's example cloud-init files pin a trust value rather than fetch one at install time: a sha256 in `opencode.cloud-init.yaml` and `pi.cloud-init.yaml`, a GPG key fingerprint in `claude-code.cloud-init.yaml`. To bump a pinned version, bump the script's `version=` line first, its own `curl` line then shows the exact URL to fetch. For a hash, run `sha256sum` on the downloaded file yourself, don't copy the value from a checksums file published alongside it on the same release. For a fingerprint, cross-check the printed value against one published somewhere independent of that download, a project's own security page, say, not just against itself. Repeat from a second network if you can, a match across two independent checks is what makes the pin worth having. Paste the confirmed value into the script. The mismatch it then reports against the old value on the next run is expected, not a bug.
