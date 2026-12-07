# Supply-Chain Verification

Checksums compare artifact bytes, while signatures connect signed data to a cryptographic key. Neither check alone answers every question about who produced the source or whether it is trustworthy.

## A checksum compares bytes

A **cryptographic hash** maps data to a fixed-size digest. To check a downloaded artifact, calculate its digest and compare it with an expected digest. A match shows that the bytes agree with that digest. It does not identify who chose the expected value.

If an artifact and its checksum come from the same publisher or download channel, an attacker who can replace both can make the check pass with different bytes. The checksum detects a mismatch, but it does not independently authenticate its own source.

## A signature links data to a key

A **digital signature** is made with a private key and checked with the corresponding public key. A valid signature shows that the signed data matches the signature made by the holder of the private key. It does not, by itself, prove who that key belongs to.

A **fingerprint** is a compact identifier for a public key. A verifier must establish trust in the fingerprint separately, using a source independent of the artifact and signature being checked. A signed checksum file can then authenticate the expected digest, and comparing the artifact against that digest checks the artifact bytes.

## Rebuilding checks a source-to-artifact relationship

A **reproducible build** produces bit-for-bit identical artifacts when the source, build environment, and build instructions are the same. With a reproducible build, matching an artifact against a local rebuild shows that it corresponds to the selected source and build inputs. It does not establish that the selected source is trustworthy. A compromised source can produce a compromised artifact again.

A signed source-control commit can be checked for a valid signature, but that check still depends on trusting the key used to sign it. A signature check establishes a cryptographic relationship to a key, not the real-world identity or intent of its holder.

## Sources

GNU Coreutils manual (online manual, read 2026-12-06):

- `sha256sum` computes SHA-256 checksums and can check whether files match checksums: [SHA-2 utilities](https://www.gnu.org/software/coreutils/manual/html_node/sha2-utilities.html).

GNU Privacy Guard manual (online manual, read 2026-12-06):

- `gpg --verify` checks signed data, including detached signatures, and `gpg --fingerprint` lists public-key fingerprints: [GPG commands](https://www.gnupg.org/documentation/manuals/gnupg/Operational-GPG-Commands.html).

Git manual 2.56.1 (read 2026-12-06):

- `git verify-commit` validates the GPG signature on a commit object: [`git verify-commit`](https://git-scm.com/docs/git-verify-commit).

Reproducible Builds documentation (read 2026-12-06):

- A reproducible build uses the same source, build environment, and instructions to create bit-identical artifacts: [Definitions](https://reproducible-builds.org/docs/definition/).

SLSA v1.1 specification (read 2026-12-06):

- Source, build, artifact-publication, and distribution-channel threats are distinct parts of the software supply chain: [Threats and mitigations](https://slsa.dev/spec/v1.1/threats).
