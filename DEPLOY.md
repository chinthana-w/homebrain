# Homebrain auto-deployment + private access — DRAFT

**Draft procedure.** Fill in the placeholders before you rely on auto-deploy.
Do not put real tokens, device names, or private hostnames in this file.

## What this sets up

- **Auto-deployment:** every push to `main` deploys itself to your home
  server — no manual log-in, no manual restart.
- **Private access:** you can reach Homebrain from your own devices
  when you are away from home, over Tailscale. It is **not** public.
  There is no port forwarding, no public address, and no one on the
  internet can reach it.

## Placeholders

| Placeholder | What it is | Where you set it |
|---|---|---|
| `<your-tailscale-device>` | MagicDNS name of the home server. The Tailscale admin console lists it under the device. | Not committed. You open `http://<your-tailscale-device>:<HOMEBRAIN_PUBLISH_PORT>`. The SSH secret `MAC_TAILSCALE_HOST` holds the same name or the device's tailnet address. |
| `<HOMEBRAIN_PUBLISH_PORT>` | Host port for the Homebrain dashboard. | `.env`, read by `docker-compose.yml`. Empty uses the compose default. |
| `<checkout-path>` | Persistent git checkout on the home server. | Repository variable `HOMEBRAIN_CHECKOUT_PATH`, or the runner environment of the same name. `scripts/deploy.sh` also accepts that path as its first argument. |
| `<RUNNER_LABELS>` | Labels that select the self-hosted runner. | `deploy.yml` `runs-on`. The draft currently uses `self-hosted`, `macOS`, and `ARM64`; change those if your runner does not have them. |
| `homebrain.example.internal` | Private LAN name for the Caddy proxy, not a public zone. | `.env` key `HOMEBRAIN_LAN_HOST`. Empty uses that name. See README for DNS. |

## How the two parts work

### 1. Private access with Tailscale

Tailscale makes your devices act as if they are on the same private
network, wherever they are. Only devices signed in to your Tailscale
account can see the home server.

1. Install Tailscale on the home server if it is not already signed in.
   Note the MagicDNS name; that is `<your-tailscale-device>`.
2. Install Tailscale on each of your other devices (phone, laptop,
   tablet) and sign in with the same account, if you have not already.
3. From any of your devices, open
   `http://<your-tailscale-device>:<HOMEBRAIN_PUBLISH_PORT>` — that is your Homebrain
   dashboard. The same address works at home and away. If the name
   does not resolve, use the home server's tailnet address from the Tailscale admin console.
4. Do **not** open `<HOMEBRAIN_PUBLISH_PORT>` or the llama.cpp, Jellyfin, and Pi-hole host ports on your home router.
   Those ports are `LLAMA_CPP_PUBLISH_PORT`, `JELLYFIN_PUBLISH_PORT`, and `PIHOLE_PUBLISH_PORT` in `.env`.
   Tailscale replaces port forwarding entirely.

Only the Homebrain port is for remote use. The llama.cpp, Jellyfin, and Pi-hole admin ports stay reachable
the same way if you need them, but do not share their addresses.

### 2. Lock it down first — set an API token

Homebrain's API token is currently optional in
`docker-compose.yml`, which means API calls need no token when `HOMEBRAIN_API_TOKEN` is empty.
Set one **before** you use remote access:

1. On the home server, in the Homebrain folder, create or edit the `.env`
   file and add a long random token, for example:
   `HOMEBRAIN_API_TOKEN=<a-long-random-token-you-generate>`
2. Restart the stack: `docker compose up -d`
3. Keep that token private — anyone with it can call the API.
   When you call the API from outside, send it as the
   `X-Homebrain-Token` header.

Do not put the real token in GitHub, in the workflow file, or in
any file you commit. It lives only in the home server's `.env`.

### 3. Auto-deployment — recommended path: self-hosted runner on the home server

This is the recommended path because it stores **no SSH keys in
GitHub** and opens **no inbound connection**. The home server itself watches
for pushes and deploys them.

1. On the home server, clone the repo (or use your existing checkout) at
   `<checkout-path>`.
2. In GitHub, go to the Homebrain repo → Settings → Actions →
   Runners → New self-hosted runner, and follow the
   on-screen install steps on the home server. Give it a clear name and
   labels, and note the labels — that is `<RUNNER_LABELS>`.
3. Set the repository variable `HOMEBRAIN_CHECKOUT_PATH` to `<checkout-path>`.
   Settings → Actions → Variables. The value is not a secret path, but do not put a device name in it.
4. Start the runner on the home server (GitHub's instructions include how
   to run it as a service so it survives restarts).
5. Copy the draft files into the repo and push them to `main`:
   - `.github/workflows/deploy.yml` — fill in `<RUNNER_LABELS>` first
   - `scripts/deploy.sh`
   - this `DEPLOY.md`
6. Test it: make a small change on `main` (for example, a comment
   in the README) and push. In GitHub → Actions, watch the
   "Deploy Homebrain to home server" run. It should end green, and
   `http://<your-tailscale-device>:<HOMEBRAIN_PUBLISH_PORT>/api/v1/health` should
   answer. If the run goes red, the workflow prints the Docker
   status and the last 100 lines of the Homebrain log — fix the
   cause, push again, and it will retry.

What the deploy does on the home server, every time: pulls `main`
(fast-forward only — it refuses rather than overwriting local
changes), runs `docker compose up -d`, waits up to two minutes
for the health check, and fails loudly if Homebrain does not come
back healthy. It never deletes data, never overwrites `.env`,
and never prunes Docker volumes.

### Alternative path: SSH over Tailscale (only if you do not want a runner)

If you would rather not run a GitHub runner on the home server, the
workflow file contains a commented-out second job that deploys
over SSH — but only over Tailscale, never over the public
internet. To use it you need: Remote Login (SSH) turned on,
the home server's tailnet address or MagicDNS name, a username, and an SSH key stored as GitHub secrets
(`MAC_TAILSCALE_HOST`, `MAC_SSH_USER`, `MAC_SSH_KEY`). Enable **one** path only, not both.
The runner path above is recommended because it avoids storing
an SSH key in GitHub at all.

## Roll back

If a deploy makes things worse, roll back from the home server (or over
Tailscale) — do not edit the running containers by hand:

```bash
cd "<checkout-path>"
git log --oneline -5          # find the last good commit
git revert <bad-commit>       # or: git reset --hard <last-good-commit>
docker compose up -d
curl "http://127.0.0.1:${HOMEBRAIN_PUBLISH_PORT}/api/v1/health"
```

`<HOMEBRAIN_PUBLISH_PORT>` comes from `.env`. When that variable is unset, `scripts/deploy.sh` uses the host port default in `docker-compose.yml`.

`git revert` is the safe option: it creates a new commit that
undoes the bad one, and the next push to `main` will deploy that
fix automatically. Your data in `./data` and the `.env` file are
not touched by a revert or by a deploy.

If Homebrain will not start at all, check the logs first:
`docker compose logs --tail=100 homebrain`

## Missing inputs — needed before this can be finished

| Input | Why it is needed | Where it goes |
|---|---|---|
| Tailscale on the home server | Private access. The MagicDNS name is `<your-tailscale-device>`. | Step 1 in "Private access" above |
| Runner labels (`<RUNNER_LABELS>`) | Only needed for the recommended runner path — they tell GitHub which runner is the home server | `deploy.yml`, `runs-on` |
| `<checkout-path>` | The workflow deploys this checkout and refuses to guess a path | Repository variable `HOMEBRAIN_CHECKOUT_PATH` |
| Docker on the home server | Compose has to be running | Install Docker, then `docker compose up -d` |
| HOMEBRAIN_API_TOKEN value | Lock down the API before remote access | Home server's `.env` only — never in GitHub or any committed file |

## What is NOT in this kit

- No port forwarding, no public domain, no public access of any kind.
- No changes to the Homebrain code, the bridge, or the model.
- No secrets are included in these drafts — every secret is a
  placeholder or a GitHub secret you add yourself.
