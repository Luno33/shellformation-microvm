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
