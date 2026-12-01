# monero-node

> **Generated with Claude.** The code, configuration and this guide were
> written by Claude, an AI model made by Anthropic, at the owner's request.
> Treat it like code from any unknown author: read all of it and check it
> before trusting it with funds.

Builds `monerod` and `monero-wallet-rpc` from a **signed Monero release tag**,
on GitHub-hosted runners, without third-party code, and publishes two Docker
images to GitHub Container Registry (GHCR). Compose files run the node (pruned,
mainnet, behind Tor) and the wallet RPC on your server.

This guide is for you, the person operating the repository. Every step says
**where** it happens and **what you should see**.

---

## 1. What this repository does

How trust flows, from source to running container:

1. `vendor/monero` (a Git submodule) pins one exact Monero commit. It is the only
   place the version is set.
2. `verify.sh` checks that a stable release tag points at that commit, that the
   tag's signature is valid **and** made by a key listed in
   `keys/fingerprints.txt`, and that Monero's own submodules match the tag.
   Nothing is compiled otherwise.
3. Monero's `contrib/depends` downloads every dependency and checks its SHA-256
   against hashes in the signed source tree. A mismatch stops the build.
4. The compiler and tools come from Ubuntu 20.04, the environment Monero
   itself uses to build v0.18. The runtime images are the newest Debian 13
   slim. Each Release records the digests of both images.
5. The workflow scans the binaries for anything identifying the build machine,
   pushes the images, asks the registry for their digests, and checks that the
   binaries in the image each digest names are byte-identical to the audited
   ones.
6. A Git tag and a GitHub Release record the Monero version, commit and
   signer, the binary hashes and the image digests. You deploy by digest.

| File | Purpose |
|---|---|
| `.github/workflows/build.yml` | Verify, build, audit, publish, tag and release (on changes to `main`, or by hand) |
| `.github/workflows/detect.yml` | Daily: newer Monero tag? Verify it and open a pull request (never merges) |
| `Dockerfile` | Build stage plus two runtime images: `monerod` and `monero-wallet-rpc` |
| `verify.sh` | Tag signature, pinned signer, commit and submodule checks |
| `bootstrap.sh` | One-time Git setup after unpacking the tarball |
| `keys/luigi1111.asc`, `keys/tobtoht.asc` | Public keys of the people who sign Monero release tags |
| `keys/fingerprints.txt` | The fingerprints allowed to sign |
| `config/monerod.conf` | Node settings, commented line by line |
| `config/monero-wallet-rpc.conf` | Wallet RPC settings, commented line by line |
| `monerod.yaml` | Compose file: node alone |
| `wallet-rpc.yaml` | Compose file: wallet RPC alone |
| `compose.yaml` | Compose file: node and wallet RPC together (includes the two above) |
| `.dockerignore` | Allow-list: only `Dockerfile`, `verify.sh` and `keys/` reach the build |
| `.gitignore` | Keeps `data/`, `wallets/` and `.env` out of Git |
| `CLAUDE.md` | Rules and verified facts for AI coding agents that work on this repository |
| `vendor/monero` | Created by `bootstrap.sh`: the Monero submodule |

### Why it is built this way

- **No actions at all.** Every workflow step is plain shell using tools that
  come with GitHub's runner image (`git`, `docker`, `gh`, `jq`). There is no
  third-party code to pin or audit, and not even `actions/checkout`.
- **Submodule plus a fresh clone inside the build.** The submodule pins the
  commit and makes every version bump a reviewable one-line diff. The Docker
  build clones that exact commit again because it needs the Git metadata, both
  to check the tag signature and so that the binaries report `-release`
  instead of `-unknown`. That also makes the build self-contained: anyone can
  reproduce it with one `docker buildx build` command.
- **Built in Ubuntu 20.04, like Monero itself.** Monero's own Dockerfile and
  its CI build v0.18 in `ubuntu:20.04` (glibc 2.31, GCC 9). Newer systems
  cannot build v0.18's dependencies without patches: boost 1.69 does not
  compile with glibc 2.34 or later, which broke the first build on Debian 13.
  Ubuntu 20.04 no longer gets security updates, but here it only compiles
  source that has already been verified, and it never runs on your server.
- **Runs on the newest Debian 13 (trixie), by your choice.** Each build takes
  the current `debian:trixie-slim` for the runtime images, so they get Debian's
  latest fixes. The cost: a base image change is never reviewed before it is
  used; the digest recorded in each Release is how you trace it. Debian, not
  Alpine: Monero's `x86_64-linux-gnu` target links against glibc, and Alpine
  uses musl, which Monero v0.18 does not target.
- **Same steps as Monero's `make depends target=x86_64-linux-gnu`**, copied
  from its Makefile, but compiling only the two programs that are shipped, and
  without Trezor hardware-wallet support, which a server bot does not use.
- **No Guix comparison.** `contrib/guix` only exists on Monero's `master`
  branch. The v0.18 releases are still built with Gitian, so your binaries
  cannot be compared bit for bit with the official ones. The simpler
  alternative used here: you, or anyone, can rebuild with the image digests
  recorded in a Release and compare hashes (section 7). They match as long
  as Ubuntu's archive serves the same packages. When a Monero release ships
  with Guix, this is worth revisiting.
- **Versions** look like `v0.18.5.4-1a2b3c4`: the Monero tag followed by the
  first 7 characters of this repository's commit. They are deterministic, need
  no counter, and a commit that already has a release is never built again.

---

## 2. First-time setup (on your machine)

You need `git`, `gpg` and `tar`.

### 2.1 Unpack

```sh
tar -xf monero-node.tar
cd monero-node
```

You should see the files listed in section 1, without `vendor/`.

### 2.2 Cross-check the signing keys

Do not trust `keys/fingerprints.txt` just because it came in this tarball.
Check each fingerprint in **two sources independent of each other**.

First, see what the key files contain:

```sh
gpg --show-keys keys/luigi1111.asc keys/tobtoht.asc
```

You should see these primary-key fingerprints, matching `keys/fingerprints.txt`:

- luigi1111: `8777 AB8F 778E E894 87A2  F8E7 F4AC A018 3641 E010`
- tobtoht: `E87B D921 CDD8 85C9 D78A  38C5 E45B 10DD 027D 2472`

Then compare with the sources. Run each in a throwaway keyring so nothing
touches your own:

```sh
export GNUPGHOME=$(mktemp -d)

# Source A: Monero's repository.
# luigi1111's key file is in utils/gpg_keys/ of every release tag, unchanged since v0.14.0.0 (2019).
curl -fsSL https://raw.githubusercontent.com/monero-project/monero/v0.18.5.4/utils/gpg_keys/luigi1111.asc | gpg --show-keys
# tobtoht's key file is only on master (not in the v0.18 release branch).
curl -fsSL https://raw.githubusercontent.com/monero-project/monero/master/utils/gpg_keys/tobtoht.asc | gpg --show-keys

# Source B: outside Monero's repository.
# tobtoht maintains Feather Wallet, whose repository also publishes his key:
curl -fsSL https://raw.githubusercontent.com/feather-wallet/feather/master/utils/pubkeys/tobtoht.asc | gpg --show-keys
# Key servers:
gpg --keyserver hkps://keys.openpgp.org --recv-keys E87BD921CDD885C9D78A38C5E45B10DD027D2472
gpg --keyserver hkps://keyserver.ubuntu.com --recv-keys 8777AB8F778EE89487A2F8E7F4ACA0183641E010

unset GNUPGHOME
```

Every source must show the same 40-character fingerprint. When this
repository was prepared (November 2026): tobtoht's fingerprint matched in
Monero's `master`, in Feather Wallet's repository and on keys.openpgp.org.
luigi1111's key was **not** found on keys.openpgp.org; its file is identical
in every Monero tag from v0.14.0.0 to v0.18.5.4, and he signed every release
tag from v0.18.4.0 to v0.18.5.3. If you cannot find luigi1111's key on
keyserver.ubuntu.com, that long history is your second check.

Why these two keys: v0.18.5.4 is signed by tobtoht, and the releases before it
by luigi1111. binaryFate's key (published in the verification guide on
getmonero.org) signs the `hashes.txt` of the official binaries, not Git tags,
so it is not needed here.

If anything does not match, **stop**.

### 2.3 Run the bootstrap

```sh
./bootstrap.sh v0.18.5.4
```

It creates the Git repository, adds Monero as `vendor/monero`, fetches the tags,
checks out `v0.18.5.4`, verifies it and stages everything. It takes about a
minute. You should see:

```
VERIFIED v0.18.5.4 85f036ba7019cd36f08e8a38a27c37ea7b522618 E87BD921CDD885C9D78A38C5E45B10DD027D2472
```

followed by the next steps. Any `VERIFY FAILED` line means stop. Running
`bootstrap.sh` again is harmless. Run it as `./bootstrap.sh`, not
`sh bootstrap.sh`: it needs bash.

If it says `this Git repository uses sha256`: your Git creates SHA-256
repositories (check with `git config --show-origin --get init.defaultObjectFormat`
and `echo $GIT_DEFAULT_HASH`). GitHub and Monero only work with SHA-1, a
submodule must use the same hash as its parent, and a repository cannot be
converted in place. If the repository already exists on GitHub, clone it again
(a clone is always SHA-1) and run `bootstrap.sh` in the clone. Otherwise,
unpack the tarball into a new folder and run it there; it creates the
repository as SHA-1 whatever your Git's default is.

### 2.4 Commit and push

Git records the name and email you have configured, and in a public repository
they are public. If you want the dedicated account's identity on these commits,
set it for this repository only. GitHub shows the account's private `noreply`
address under Settings → Emails.

```sh
git config user.name "<dedicated account name>"
git config user.email "<id+name@users.noreply.github.com>"
git commit -m "Pin Monero v0.18.5.4"
```

On **github.com** (signed in as the dedicated account), create a new **public**
repository and leave it **empty** (no README, licence or `.gitignore`). Then do
the Actions settings of section 3.1 before pushing. Back on your machine:

```sh
git remote add origin https://github.com/<account>/<repository>.git
git push -u origin main
```

On GitHub you should see your files and `vendor/monero @ 85f036b`. The push
starts the first **build** run (Actions tab). Expect it to take one to two
hours.

---

## 3. GitHub settings (on github.com, repository → Settings)

### 3.1 Actions (do this before the first push)

**Settings → Actions → General**

- *Actions permissions*: choose **Allow \<account\>, and select non-\<account\>,
  actions and reusable workflows**, untick every box and leave the list empty.
  No action from anyone can run. These workflows use none, so they still run.
- *Fork pull request workflows from outside collaborators*: **Require approval
  for all external contributors**. These workflows have no `pull_request`
  trigger, so code from a fork never runs anyway; this is a second guard.
- *Workflow permissions*: **Read repository contents and packages
  permissions**, and tick **Allow GitHub Actions to create and approve pull
  requests**. The detect workflow needs that tick to open its pull request.
  Each job also declares its own minimal `permissions:`.

### 3.2 Protect `main` (after the first push)

**Settings → Rules → Rulesets → New ruleset → New branch ruleset**

- Enforcement status: **Active**. Target branches: **Include default branch**.
- Tick **Restrict deletions**, **Block force pushes** and **Require a pull
  request before merging** (required approvals: 0, because you are the only
  maintainer).

Check: `git push origin main` with a new local commit must now be rejected.

### 3.3 Image visibility (after the first successful build)

GHCR makes a new package **private** by default, even in a public repository.
Your node then needs a token to download it.

- **Public (recommended)**: your profile → **Packages** →
  `<repository>/monerod` → **Package settings** → *Danger Zone* → **Change
  visibility** → Public. Do the same for `<repository>/monero-wallet-rpc`. This cannot be undone. The node then pulls without any
  credentials.
- **Stay private**: on github.com create a *classic* personal access token with
  only the `read:packages` scope. On the node server run
  `docker login ghcr.io -u <account>` and paste the token. Anyone who obtains
  that server can read your packages with it.

---

## 4. Runners

Nothing to install. Both workflows run on GitHub's `ubuntu-24.04` runners,
which are free and unlimited for public repositories (4 CPUs, 16 GB RAM). No
VPN or Tor is needed: the runners are GitHub's machines, not yours. The only
credential the workflows use is the automatic, per-run `GITHUB_TOKEN`, and the
build step itself never sees it.

---

## 5. Deploy the node (on the node server)

You need **Docker Engine 28.0 or later** (older versions let machines on the
same local network reach ports published only on 127.0.0.1), the Compose
plugin **v2.20 or later** (for `include:`), and an SSD. Check with
`docker version` and `docker compose version`.

1. **Get the files.**
   `git clone https://github.com/<account>/<repository>.git monero-node && cd monero-node`.
   You do not need the submodule here.
2. **Create the data folders** with the owner the containers run as (UID/GID
   10001):
   `sudo install -d -o 10001 -g 10001 -m 700 data wallets`
3. **Fill in the Tor values** in `config/monerod.conf`: replace `TOR_IP` and
   `P2P_ONION_ADDRESS` (section 6). Until you do, monerod exits with
   `Failed to initialize p2p server`.
4. **Create `.env`**, copying the image references from the release notes on
   GitHub (Releases → the newest one):
   ```
   MONEROD_IMAGE=ghcr.io/<account>/<repository>/monerod:v0.18.5.4-<rev>@sha256:<digest>
   WALLET_RPC_IMAGE=ghcr.io/<account>/<repository>/monero-wallet-rpc:v0.18.5.4-<rev>@sha256:<digest>
   BIND_IP=<this server's IP on the private link to the Tor host>
   ```
5. **Start.** Node and wallet: `docker compose up -d`. Node only:
   `docker compose -f monerod.yaml up -d`.
6. **Check.**
   - `docker compose ps`: `monerod` turns `healthy` within a few minutes.
   - `docker compose logs -f monerod`: startup messages, no errors.
   - `docker compose exec monerod monerod status`:
     `Height: …/… (…%) on mainnet`. The first sync takes a day or more.
   - Wallet RPC login, generated at every start:
     `sudo cat wallets/monero-wallet-rpc.18088.login`.
     For a fixed login, set `rpc-login` in `config/monero-wallet-rpc.conf`.

Logs go only to stdout, and Docker keeps at most 3 × 10 MB per container.

---

## 6. Put the node behind Tor (on the Tor host)

Tor runs on **another machine**, the "Tor host". It needs to reach this
server's ports 18083 and 18089, and this server needs to reach its SOCKS port
9050. That traffic is not encrypted, so connect the two machines over a private
link, ideally **WireGuard**, and use the link addresses as `BIND_IP` (node
server) and `TOR_IP` (Tor host). Docker-published ports bypass host firewalls
such as `ufw`, so never set `BIND_IP` to a public address.

Install Tor from the Tor Project's own Debian repository (see "Tor Project's
Debian repository" on support.torproject.org), then add this to `/etc/tor/torrc`:

```
# SOCKS port for monerod (tx-proxy). Listen on the private link only.
SocksPort TOR_IP:9050
SocksPolicy accept NODE_IP
SocksPolicy reject *

# Onion service 1, P2P: public. Other Monero nodes connect here.
HiddenServiceDir /var/lib/tor/monero-p2p/
HiddenServicePort 18083 NODE_IP:18083

# Onion service 2, restricted RPC: only your devices (client authorization).
HiddenServiceDir /var/lib/tor/monero-rpc/
HiddenServicePort 18089 NODE_IP:18089
```

`NODE_IP` is the node server's `BIND_IP`. Run `sudo systemctl restart tor`, then:

- `sudo cat /var/lib/tor/monero-p2p/hostname` → put this address in place of
  `P2P_ONION_ADDRESS.onion` in `config/monerod.conf`.
- `sudo cat /var/lib/tor/monero-rpc/hostname` → the address your wallets use.

The two services must stay separate, as Monero's documentation requires. The
P2P address is announced to the network, so it cannot use client
authorization, and the two must not be linkable.

**Client authorization (v3)** for the RPC service, following the Tor Project's
guide "Client authorization" (community.torproject.org). Install `basez`, then
for each device:

```sh
openssl genpkey -algorithm x25519 -out k.prv.pem
grep -v " PRIVATE KEY" k.prv.pem | base64pem -d | tail --bytes=32 | base32 | sed 's/=//g' > k.prv.key
openssl pkey -in k.prv.pem -pubout | grep -v " PUBLIC KEY" | base64pem -d | tail --bytes=32 | base32 | sed 's/=//g' > k.pub.key
```

- On the Tor host, create
  `/var/lib/tor/monero-rpc/authorized_clients/<device>.auth` containing
  `descriptor:x25519:<contents of k.pub.key>`, then restart Tor.
- On the device's Tor, set `ClientOnionAuthDir /var/lib/tor/onion_auth` in
  torrc. In that folder create `<anything>.auth_private` containing
  `<rpc address without .onion>:descriptor:x25519:<contents of k.prv.key>`,
  then restart Tor. Tor Browser can also take the key in its own interface.
- Delete the key files once they are installed.

To revoke a device, delete its `.auth` file and restart Tor.

**What `monerod.conf` does with Tor:** `tx-proxy` sends the transactions your
wallets submit only over Tor, to onion peers that relay them to the whole
network, so your server's IP is not seen as their origin. `anonymous-inbound`
accepts peers on the P2P onion address. Both are already active; you only
filled in the values. Optional, commented: `proxy=` sends all clearnet P2P
traffic through Tor as well (slower sync). If Tor is down, monerod keeps your
transactions until it can send them over Tor.

**Connect wallets**

- `monero-wallet-rpc` on this server (`compose.yaml`): nothing to do. It uses
  `monerod:18089` on the internal Docker network.
- `monero-wallet-rpc` on another machine (`wallet-rpc.yaml`): in its config,
  set `daemon-address=<rpc address>.onion:18089` and `proxy=<that machine's Tor
  SOCKS>`, and give that Tor the client-authorization key.
- Monero GUI, Feather or `monero-wallet-cli` on your devices: node
  `<rpc address>.onion`, port `18089`, through a Tor that has the key. For
  example: `monero-wallet-cli --proxy 127.0.0.1:9050 --daemon-address <rpc address>.onion:18089 --trusted-daemon`.
- Haveno: it can use a custom node at `<rpc address>.onion:18089` only if the
  Tor it uses holds the client-authorization key. If yours cannot, have the
  bot use `monero-wallet-rpc` on this server.

Check from an authorized device:
`curl --socks5-hostname 127.0.0.1:9050 http://<rpc address>.onion:18089/get_height`
returns `"status": "OK"`. From a device without the key, it does not connect.

---

## 7. Operation

**Approve a new Monero version** (GitHub, then the node server)

1. The detect workflow opens a pull request "Update Monero to vX". Its run log
   shows the `VERIFIED` line. If the signer is not pinned, the run fails in red
   and no pull request is opened (see "New signer" below).
2. Read Monero's release notes (linked in the pull request), and check that the
   diff changes only `vendor/monero`.
3. Merge. The build runs, and a new Release `vX-<rev>` appears.
4. On the node server, put the new image references in `.env`, then run
   `docker compose pull && docker compose up -d` and check as in section 5.

**Keep the daily check alive.** In a public repository GitHub disables
scheduled workflows after 60 days without repository activity, and the detect
workflow then stops silently. Once a month, open the Actions tab: if `detect`
shows as disabled, enable it, and run it by hand (**Run workflow**).

**New signer.** Cross-check the new key as in section 2.2. Then, in a pull
request, add `keys/<name>.asc` and its fingerprint line to
`keys/fingerprints.txt`.

**Changing the build** (Dockerfile, keys) works the same way: a pull request,
then a new Release with the same Monero tag and a new suffix.

**Base image updates.** Every build uses the newest `debian:trixie-slim` for
the runtime images and records its digest in the Release. (The build image,
`ubuntu:20.04`, no longer changes.) Runtime images carry Debian's glibc from
that image, so rebuild about once a month, or after a Debian glibc security
advisory, even if Monero has not changed. A commit that already has a Release
is not built again, so you need a new commit: on your machine, run
`git commit --allow-empty -m "Rebuild on newer Debian"` on a branch, push it,
open and merge the pull request, then on GitHub go to **Actions → build → Run
workflow** (branch `main`). You should see a new Release with a new suffix
and a new base digest.

**Rollback** (node server): put the previous Release's image references back
in `.env` and run `docker compose up -d`. Within the same major version
(v0.18.x) the database stays compatible. Across a database format change it
may not; then restore a backup of `data/` or resync.

**Reproduce a build** (any machine with Docker):

```sh
docker buildx build --build-arg BUILD_BASE=<build image from the Release> \
  --build-arg MONERO_COMMIT=<Monero commit from the Release> --target build -t check .
id=$(docker create check) && docker cp "$id:/out" out && docker rm "$id" && sha256sum out/monerod out/monero-wallet-rpc
```

The hashes should equal those in the Release. Use the same commit of this
repository, and the build image **with its digest**, exactly as the Release
shows it. The compiler comes from Ubuntu's archive at the time you rebuild,
so a difference is possible if Ubuntu has changed a package since; if the
hashes differ, compare the compiler versions before suspecting anything else.

**Back up**

- `wallets/`: wallet files and keys. **Most important.** Also keep each
  wallet's seed on paper, offline.
- `config/` and `.env`.
- On the Tor host: `/var/lib/tor/monero-p2p/` and `/var/lib/tor/monero-rpc/`
  (onion keys and `authorized_clients/`). Losing them changes your onion
  addresses.
- Not `data/`: the blockchain can always be downloaded again.

---

## 8. Ports

| Port | Service | Default | Reachable from | Why |
|---|---|---|---|---|
| 18080 | Clearnet P2P | Listens on 127.0.0.1 inside the container; not published | Nowhere (outbound connections only) | Syncing needs only outbound connections. Accepting inbound would advertise your server's IP as a Monero node |
| 18081 | Full RPC | 127.0.0.1 inside the container | `docker compose exec` only | Admin commands (stop, bans, …) must never be exposed |
| 18082 | ZMQ | Disabled (`no-zmq`) | – | Unused |
| 18083 | P2P over Tor | On; published on `BIND_IP` | Tor host → onion service 1 (public) | Lets peers reach you over Tor |
| 18089 | Restricted RPC | On; published on `BIND_IP`; Docker network | Tor host → onion service 2 (client auth); the wallet-rpc container | Wallets: queries and sending transactions |
| 18088 | Wallet RPC | On; published on 127.0.0.1 | This server only (the bot) | Controls funds; login required |
| 9050 | Tor SOCKS (on the Tor host) | – | Node server only (`SocksPolicy`) | Used by `tx-proxy` |

---

## 9. Threats

**What this design protects against**

- Altered Monero source, on GitHub or in transit: the tag must be signed by a
  pinned key, carry its own name inside the signed object, point at the pinned
  commit, and Monero's own submodules must match it.
- Altered dependency downloads: `contrib/depends` checks their hashes.
- Untraceable toolchain changes: each Release records the digests of the
  build and runtime images.
- Third-party CI code: there is none. Tokens have minimal permissions, and the
  build step has no token.
- Registry tampering after the push: the digest and binary-hash check, and you
  deploy by digest.
- Exposure: the full RPC is never reachable. The restricted RPC is reachable
  only through an onion with client authorization. There is no clearnet
  inbound. Containers are read-only, non-root, with no capabilities.
- Linking your transactions to your IP: `tx-proxy`.

**What it does not protect against**

- Malicious code in a correctly signed release, or a stolen signing key.
- A bad Debian base image: by your choice the newest one is used without
  review. You can only trace it afterwards, through the digest in the Release.
- Flaws in the build image: Ubuntu 20.04 gets no more security updates. It
  only compiles verified source and never runs on your server, so the risk is
  a compromised compiler package, which a rebuild elsewhere would expose.
- GitHub itself (runners, Actions, GHCR, your account). A compromised GitHub
  could build or serve something else. The answers are reproducibility
  (rebuild on your own machine and compare hashes) and deploying only digests
  from Releases you checked.
- **Downgrades**: any older tag signed by a pinned key passes `verify.sh`. Only
  pull-request review on the protected `main` prevents it.
- Git object IDs are SHA-1. The tag signature covers a SHA-1 commit ID; Git's
  collision detection is the mitigation.
- Anyone with root on the node server (it holds the wallet keys), the Tor host,
  the bot, or your devices.
- Your ISP sees that you run a Monero node (clearnet P2P). Monero documents
  further timing and Tor-level limits in `docs/ANONYMITY_NETWORKS.md`.

**What you still trust**: Monero's developers and signers (luigi1111,
tobtoht); GitHub; Ubuntu (build image and compiler packages, whose
signatures apt verifies); Debian (runtime image); the upstream projects whose source archives Monero's depends pins by
hash; Docker; Tor; and whoever wrote this repository. That is why it is short
enough to read in full.

---

## 10. Checklist before moving funds (mainnet)

- [ ] Fingerprints cross-checked in two independent sources (section 2.2).
- [ ] Build run green. Its "Verify the Monero tag, then build" step shows
      `VERIFIED <tag> <commit> <pinned fingerprint>`.
- [ ] The audit step shows `Audit clean`.
- [ ] A Release exists, and the running containers use exactly its digests:
      `docker inspect --format '{{.Config.Image}}' $(docker compose ps -q)`
      prints the same references as the Release notes and `.env`.
- [ ] (Recommended) Hashes reproduced on your own machine with the Release's
      build image digest (section 7).
- [ ] Sync complete: `docker compose exec monerod monerod status` shows 100%.
- [ ] Restricted RPC answers through the onion from an authorized device, and
      does not answer from a device without the key.
- [ ] Full RPC unreachable: `docker compose port monerod 18081` prints
      nothing, and `curl -m 5 http://<BIND_IP>:18081/get_info` from the Tor
      host fails.
- [ ] Port scan clean: from another network,
      `nmap -Pn -p 18080-18089 <public IP>` shows nothing open. From the Tor
      host, only 18083 and 18089 are open on `BIND_IP`.
- [ ] Wallet RPC refuses requests without a login:
      `curl -m 5 http://127.0.0.1:18088/json_rpc` returns 401.
- [ ] Clean stop and start: after `docker compose stop`,
      `docker compose ps -a` shows `Exited (0)`. After `docker compose start`
      the node turns healthy again, the height carries on, and the logs show no
      database errors.
- [ ] A small test transaction from the bot's wallet confirms on the network.

---

## Possible extensions (not implemented)

- External notifications (failed build, new pull request, unhealthy node).
- Automatic container updates with automatic rollback.
- Monitoring of block height, peers and disk space.
- A reproducible Guix build compared with the official hashes, once Monero's
  release branch builds with Guix.
- A ban list file (`ban-list=` in `monerod.conf`). None is published by the
  Monero project; community lists exist but need to be trusted and updated.
