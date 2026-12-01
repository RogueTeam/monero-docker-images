#!/usr/bin/env bash
# Verify that a Monero checkout sits exactly on a stable release tag signed by a
# pinned key; only then check out Monero's own submodules and confirm they match.
# Used by bootstrap.sh, the detect workflow and the Docker build.
# Usage: verify.sh <path-to-monero-checkout>    Prints: VERIFIED <tag> <commit> <signer>
set -euo pipefail

repo=${1:?usage: verify.sh <path-to-monero-checkout>}
keys=$(cd "$(dirname "$0")" && pwd)/keys
die() { echo "VERIFY FAILED: $*" >&2; exit 1; }

commit=$(git -C "$repo" rev-parse HEAD)

# Exactly one stable tag (vA.B.C.D, so no rc/beta) must point at this commit.
tag=$(git -C "$repo" tag --points-at HEAD | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || true)
[ -n "$tag" ] || die "no stable release tag points at $commit"
[ "$(wc -l <<<"$tag")" -eq 1 ] || die "several release tags point at $commit"
[ "$(git -C "$repo" cat-file -t "refs/tags/$tag")" = tag ] || die "$tag is not an annotated (signable) tag"
# The name inside the signed object must match, or an old signed tag could be
# republished under a newer-looking name.
[ "$(git -C "$repo" for-each-ref --format='%(tag)' "refs/tags/$tag")" = "$tag" ] \
  || die "$tag points at a signed tag object with a different name"
[ "$(git -C "$repo" rev-parse "refs/tags/$tag^{commit}")" = "$commit" ] || die "$tag does not point at $commit"

# Import only the keys shipped in this repository, into a throwaway keyring.
GNUPGHOME=$(mktemp -d)
export GNUPGHOME
trap 'rm -rf "$GNUPGHOME"' EXIT
gpg --batch --quiet --import "$keys"/*.asc

# A valid signature is not enough: the signing primary key must be pinned.
status=$(git -C "$repo" verify-tag --raw "$tag" 2>&1) || die "bad or unknown signature on $tag:
$status"
signer=$(awk '$2 == "VALIDSIG" {print $NF}' <<<"$status")
[ "$(wc -w <<<"$signer")" -eq 1 ] || die "expected exactly one valid signature on $tag"
pinned=$(grep -Eo '^[0-9A-F]{40}' "$keys/fingerprints.txt")
grep -qx "$signer" <<<"$pinned" || die "$tag is signed by $signer, which is not in keys/fingerprints.txt"

# Monero's own submodules are fetched only now: their URLs and commits come
# from the tree that the signature above covers.
git -C "$repo" submodule --quiet update --init --recursive
bad=$(git -C "$repo" submodule status --recursive | grep -v '^ ' || true)
[ -z "$bad" ] || die "Monero's submodules do not match $tag: $bad"
dirty=$(git -C "$repo" status --porcelain)
[ -z "$dirty" ] || die "the Monero checkout has local changes or extra files: $dirty"

echo "VERIFIED $tag $commit $signer"
