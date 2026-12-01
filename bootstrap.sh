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

[ -d .git ] || git init --quiet --initial-branch=main
if ! git config --file .gitmodules submodule.vendor/monero.url >/dev/null 2>&1; then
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
