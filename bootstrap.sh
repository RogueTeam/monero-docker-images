#!/usr/bin/env bash
# One-time setup after unpacking the tarball: create the Git repository, add
# Monero as a submodule pinned to a release tag, verify the tag's signature and
# stage everything for the first commit. Safe to re-run.
# Usage: ./bootstrap.sh v0.18.5.4
set -euo pipefail

tag=${1:-}
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] \
  || { echo "usage: $0 <stable Monero tag, e.g. v0.18.5.4>" >&2; exit 1; }
for cmd in git gpg; do
  command -v "$cmd" >/dev/null || { echo "missing required command: $cmd" >&2; exit 1; }
done
cd "$(dirname "$0")"

# Monero and GitHub use SHA-1 object IDs, and a submodule must use the same hash
# as its parent, so create SHA-1 whatever Git's default is.
[ -d .git ] || git init --quiet --initial-branch=main --object-format=sha1
format=$(git rev-parse --show-object-format)
[ "$format" = sha1 ] || {
  echo "this Git repository uses $format; Monero and GitHub need sha1 (see README 2.3)" >&2
  exit 1
}
if ! git config --file .gitmodules submodule.vendor/monero.url >/dev/null 2>&1; then
  # Not registered yet. Anything already at vendor/monero (an interrupted
  # attempt, or a Monero clone added by hand) is only a copy of Monero's
  # repository, so drop it and add the submodule properly.
  git rm -r -f --cached --quiet --ignore-unmatch vendor/monero
  rm -rf vendor/monero .git/modules/vendor/monero
  git submodule add --quiet https://github.com/monero-project/monero.git vendor/monero
fi
# A submodule clone does not reliably carry every tag, so fetch them explicitly.
git -C vendor/monero fetch --quiet --tags --force origin
git -C vendor/monero checkout --quiet --detach "refs/tags/$tag"
./verify.sh vendor/monero    # stops here on any problem
git add --all

cat <<EOF

Done: vendor/monero is pinned to $tag (signature verified) and all files are staged.
Next steps, in this directory:

  git status                          # review what will be committed
  git commit -m "Pin Monero $tag"

Create an EMPTY public repository on GitHub (no README, licence or .gitignore), then:

  git remote add origin https://github.com/<account>/<repository>.git
  git push -u origin main
EOF
