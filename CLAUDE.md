# CLAUDE.md

Instructions for AI coding agents (Claude Code or similar) working on this
repository. Read this file and README.md in full before changing anything.

## What this is

Builds `monerod` and `monero-wallet-rpc` from a GPG-signed Monero release tag on
GitHub-hosted runners, publishes two images to GHCR, and ships compose files for
a pruned mainnet node behind Tor (Tor runs on another machine) plus a wallet RPC
used by a trading bot on the same server. Real money depends on it: security
beats convenience, every time.

## How the owner wants you to work

- **Ask before assuming.** Anything that changes behaviour, security, exposure
  or deployment: ask first. If a request is ambiguous, ask; do not guess.
- **Explain why**, briefly, for every change you make or propose.
- **Less is more.** The owner audits every line; trust in this repo depends on
  them being able to read all of it.
  - No new files, options, abstractions, wrappers, Makefiles, helper scripts,
    extra jobs, badges or "just in case" features unless asked.
  - Prefer deleting to adding. If a request needs disproportionate complexity,
    say so and propose the simplest alternative.
  - Comments explain *why*, one line where possible. No filler.
  - After a change, report the repository's file and line counts.
- **Never write facts from memory.** Ports, flags, fingerprints, digests and
  package names are checked against primary sources (Monero source at the
  pinned tag, official docs, the registry), and you say where each came from.
- Repository text is in English. The owner speaks Spanish.

## Files

| File | Role |
|---|---|
| `.github/workflows/build.yml` | On push to `main` (build inputs) or by hand: build, audit, push, digest check, tag and Release |
| `.github/workflows/detect.yml` | Daily: newer stable Monero tag? Verify it, push branch `monero-vX`, open PR. Never merges |
| `Dockerfile` | `build` stage on Ubuntu 20.04 (apt, clone, verify, depends, compile, strip) + Debian runtime stages `monerod`, `monero-wallet-rpc` |
| `verify.sh` | The single verification routine, used by bootstrap, detect and the Docker build |
| `bootstrap.sh` | One-time: `git init` (SHA-1), add submodule (first dropping any unregistered leftover at `vendor/monero`), pin tag, verify, stage. Uses the owner's own Git identity |
| `keys/*.asc`, `keys/fingerprints.txt` | Signer keys and the allow-list of primary fingerprints |
| `config/monerod.conf`, `config/monero-wallet-rpc.conf` | Runtime settings, commented line by line |
| `monerod.yaml`, `wallet-rpc.yaml`, `compose.yaml` | Node alone, wallet alone, both (`include:` of the other two) |
| `.dockerignore` | Allow-list: only `Dockerfile`, `verify.sh`, `keys/` reach the build |
| `.gitignore` | `data/`, `wallets/`, `.env` |
| `vendor/monero` | Submodule. Its commit is the only place the Monero version is set |

## Invariants: never break these

1. **No actions.** Workflows contain no `uses:`. Only `run:` steps using tools
   preinstalled on GitHub's `ubuntu-24.04` runner (git, docker/buildx, gh, jq,
   coreutils, binutils). No third-party code anywhere, including in the build.
2. **One version source.** The `vendor/monero` gitlink. No version files; the
   image/Release version is derived: `<verified tag>-<first 7 chars of this repo's commit>`.
3. **Verify before compile.** `verify.sh` must pass before any compilation:
   exactly one stable tag `vA.B.C.D` at HEAD, annotated, the name inside the
   signed tag object equal to the ref name (blocks a renamed old tag), valid
   signature, signer's primary fingerprint in `keys/fingerprints.txt`, tag
   commit == HEAD; Monero's
   own submodules are fetched only after the signature check; the tree is clean.
4. **Keys.** Never add or change a key or fingerprint unless the owner has
   cross-checked it in two independent sources. Never type a fingerprint from
   memory.
5. **Images.** Build stage: `BUILD_BASE=ubuntu:20.04`, the environment of
   Monero's own Dockerfile and depends CI for v0.18, with the same apt packages
   as Monero's Dockerfile plus `gnupg`. Runtime: `BASE=debian:trixie-slim`, a
   floating tag, the owner's explicit choice (November 2026) after being told
   it gives up review of base changes. The workflow resolves both tags to
   digests once per run, uses them for all three builds and records them in
   the Release. Do not switch to `debian:latest` (the full image; it jumps
   Debian major versions), pin digests, or change the build environment
   without asking.
6. **Least privilege.** `permissions: {}` at workflow level; each job asks only
   for what it needs. The token is never in the environment of the build step.
   No `pull_request` or `pull_request_target` triggers. The build job publishes
   only from `refs/heads/main` (manual runs can pick any branch).
7. **Shell.** Scripts: bash with `set -euo pipefail`. Workflows:
   `defaults.run.shell: bash` (= `-eo pipefail`). Dockerfile `RUN` is dash
   without pipefail: never pipe into anything whose failure matters.
8. **Runtime images.** The resolved Debian slim, one binary each,
   `USER 10001:10001`, no added packages, no wrapper scripts.
9. **Exposure.** Full RPC 18081 on 127.0.0.1 inside the container, never
   published. Clearnet P2P 18080 bound to 127.0.0.1, never published. Restricted
   RPC 18089 and P2P-over-Tor 18083 published only on `BIND_IP` (default
   127.0.0.1). Wallet RPC 18088 only on the host's 127.0.0.1, with a login.
   ZMQ off. Never `0.0.0.0` on the host side.
10. **Containers.** `read_only`, `cap_drop: [ALL]`, `no-new-privileges`,
    `logging: local` with `max-size`/`max-file`; logs to stdout only.
11. **Anonymity.** Nothing identifying the owner or the build machine in
    binaries, images, labels, Releases, logs or commits: build path `/build`,
    `-ffile-prefix-map`, `SOURCE_DATE_EPOCH`, `strip`, the `strings` audit,
    bot identity for automated commits.
12. Keep the note at the top of README.md saying the repository was generated
    with Claude.

## Verified facts (Monero v0.18.5.4, November 2026). Do not "fix" these

- Tag signers: luigi1111 `8777AB8F778EE89487A2F8E7F4ACA0183641E010` signed
  v0.18.4.0 to v0.18.5.3; tobtoht `E87BD921CDD885C9D78A38C5E45B10DD027D2472`
  signed v0.18.5.4. tobtoht's key is in `utils/gpg_keys/` on Monero's `master`
  only, not in `release-v0.18`. Older signed tags (e.g. v0.17.3.2) also pass
  `verify.sh`; downgrades are stopped only by PR review.
- `contrib/guix` exists only on `master`; v0.18 releases are built with Gitian.
  No bit-for-bit comparison with official binaries is possible.
- The Dockerfile runs the two commands of Monero's `make depends
  target=x86_64-linux-gnu` but builds only the `daemon` and `wallet_rpc_server`
  targets, with `-DUSE_DEVICE_TREZOR=OFF` (upstream's `USE_DEVICE_TREZOR_MANDATORY=1`
  is read by no CMake file in v0.18.5.4, and without python3 Trezor would be
  dropped silently anyway). Do not set CFLAGS for `contrib/depends` (it passes its own; OpenSSL's
  configure would change). `CFLAGS`/`CXXFLAGS` with `-ffile-prefix-map` are set
  only for the cmake step; CMake picks them up with the depends toolchain file.
  Without it, 831 absolute paths remained in stripped binaries; with it, 0.
- The version string needs Git metadata: building from a fresh clone gives
  `v0.18.5.4-release`; without `.git` it would be `-unknown`.
- Why Ubuntu 20.04: the first CI build on Debian trixie failed in depends.
  boost 1.69's `boost/thread/pthread/thread_data.hpp:60` has
  `#if PTHREAD_STACK_MIN > 0`, and since glibc 2.34 `PTHREAD_STACK_MIN` is a
  function call, so the preprocessor fails ("missing binary operator before
  token '('"). Reproduced locally with the depends recipe and the same error
  with GCC 13 and GCC 14: it depends on glibc, not the compiler, so Debian 12
  (glibc 2.36) fails too. v0.18's depends needs glibc ≤ 2.33 and must not be
  patched; Ubuntu 20.04 has glibc 2.31.
- Monero `master` (November 2026) builds differently: boost 1.91, a stagex
  toolchain targeting `x86_64-pc-linux-musl` with `-static-pie` and `FROM
  scratch`, and depends CI on `ubuntu:22.04`. None of that is in v0.18.5.4 or
  `release-v0.18` (same commit 85f036b), whose depends has no musl support.
  When the pinned release's own Dockerfile uses stagex, propose migrating to
  it. It is the better design: bootstrapped, reproducible, multi-signed
  toolchain. Do not copy its runtime defaults, which publish the unrestricted
  RPC on 0.0.0.0.
- UPnP was removed in v0.18.5.0; `no-igd` is a no-op, kept explicitly.
- monerod always writes a log file; `log-file=/dev/null` leaves stdout only
  (tested: no file created).
- monerod's HTTP server does not answer HTTP/1.0 without `Host`: the
  healthcheck sends HTTP/1.1 + `Host` + `Connection: close` (tested).
- With the `TOR_IP` / `P2P_ONION_ADDRESS` placeholders, monerod exits 1 with
  "Failed to initialize p2p server". This fail-loud default is intended.
- `tx-proxy` needs an IP, not a hostname. With any anonymity network enabled,
  locally submitted transactions go only over it and wait if no Tor peer exists.
- The restricted RPC on 0.0.0.0 needs `confirm-external-bind`.
  `disable-rpc-ban=1` because all Tor clients share the Tor host's IP.
- The DNS query to `updates.moneropulse.org` at startup is a DNSSEC probe
  (`src/common/dns_utils.cpp`), not an update check; `check-updates=disabled` works.
- `docker compose exec monerod monerod status` works even with an unwritable HOME.
- monero-wallet-rpc has no `--non-interactive`. Without `rpc-login` it writes
  random credentials to `monero-wallet-rpc.<port>.login` in its working
  directory (`WORKDIR /wallets`), mode 0400, deleted at exit. With
  `trusted-daemon`, `create_wallet`, `refresh` and `rescan_spent` work over the
  restricted RPC (tested).
- UID 10001 has no passwd entry, so HOME=/ (read-only). monero-wallet-rpc's
  ring database defaults to `$HOME/.shared-ringdb` and is then silently
  disabled, so a re-sent transaction can pick new decoys and reveal the real
  input. `shared-ringdb-dir=/wallets/.shared-ringdb` is therefore required
  (tested). With it, strace shows neither binary writing outside its volume, so
  `read_only` needs no tmpfs.
- Docker Engine before 28.0 lets hosts on the same L2 segment reach ports
  published on 127.0.0.1; the README requires ≥ 28.0.
- GitHub disables scheduled workflows in public repositories after 60 days
  without activity; the README tells the owner to check `detect` monthly.
- Bash: with pipefail, `cmd | grep -q` can falsely fail (SIGPIPE). Write to a
  file or variable first, as `verify.sh` and the audit step do.
- The `strings` audit skips hostnames shorter than 6 characters (false
  positives, e.g. `vm`).
- GHCR makes new packages private by default, even in a public repository.
- Object format must be SHA-1: GitHub does not support SHA-256 repositories
  (as of late 2026), and a submodule must use its parent's hash. A Git set up
  for SHA-256 (`init.defaultObjectFormat`, `GIT_DEFAULT_HASH`, or Git 3.0's
  default) made `git submodule add` fail with "cannot add a submodule of a
  different hash algorithm". Every `git init` here passes
  `--object-format=sha1`, and `bootstrap.sh` refuses an existing non-SHA-1
  repository (tested with `GIT_DEFAULT_HASH=sha256`).
- The repository may be private: an anonymous `git fetch` of it fails in
  Actions with "could not read Username". Both checkout steps therefore run
  `gh auth setup-git` with `GH_TOKEN` set on that step only. The helper reads
  the token from the environment at each call, so steps without `GH_TOKEN`
  (the build and audit steps) get no credentials (tested).

## Testing a change (say which of these you ran)

- `shellcheck verify.sh bootstrap.sh` and `actionlint` (both clean today).
- `docker compose config` for each compose file, with a dummy `.env`.
- `verify.sh` against a real Monero checkout: a pinned tag passes; an unpinned
  fingerprint, a missing key, an untagged commit and local changes fail.
- Config changes: run the real binaries (built natively from the pinned tag)
  with the config and check startup, the healthcheck and SIGTERM (exit 0).
- Dockerfile and workflow changes can only be fully tested by the build
  workflow or a local Docker build. Say so; never claim they were tested otherwise.

## Common tasks

- **New Monero version:** normally the detect workflow's PR. By hand: in
  `vendor/monero` fetch tags, check out the tag, run `./verify.sh vendor/monero`,
  `git add vendor/monero`, open a PR.
- **New signer:** the owner cross-checks the key (README 2.2), then add
  `keys/<name>.asc` and one line in `keys/fingerprints.txt` in a PR.
- **Newer Debian base:** nothing to edit. Merge any new commit to `main` (an
  empty one through a PR is enough) and run the build workflow by hand; the
  new Release records the new base digest.
- **Config change:** keep the line-by-line comments, check the option exists in
  `--help` of the pinned version, test as above, and update README section 8
  (ports) if exposure changes.

## Out of scope unless the owner asks

Notifications, automatic updates or rollback, monitoring, Guix, a ban list, a
Tor container, multi-arch images, self-hosted runners.
