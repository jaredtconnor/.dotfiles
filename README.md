# .dotfiles

Cross-platform dotfiles managed by [chezmoi](https://www.chezmoi.io/). This one repo configures personal workstations, homelab servers, headless agent VMs, and the work laptop. A few profile flags control what each machine gets. A private companion repo supplies identities and the host inventory.

## Quick Start

```bash
# Fresh machine (macOS/Linux). Clones the public GitHub mirror:
git clone https://github.com/jaredtconnor/.dotfiles.git ~/.dotfiles
cd ~/.dotfiles && ./install.sh

# Windows (PowerShell as admin):
git clone https://github.com/jaredtconnor/.dotfiles.git $HOME\.dotfiles
cd $HOME\.dotfiles; .\install.ps1
```

The bootstrap script installs prerequisites (Homebrew / apt / winget) and chezmoi. It also removes leftover Dotbot symlinks from the old setup, clones this repo to `~/.dotfiles`, optionally clones the private companion, and runs `chezmoi init --apply`.

| Variable | Effect |
|---|---|
| `DOTFILES_REPO_URL` | Where to clone this repo from. Defaults to the GitHub mirror; the canonical source is the private Forgejo. |
| `DOTFILES_PRIVATE_REPO_URL` | Where to clone the private companion from (`install.sh` only). Without it, the machine gets the generic public config. See [Two repos](#two-repos). |
| `CHEZMOI_SERVER=1` | Force the server profile. |
| `CHEZMOI_WORK=1` | Force the work profile. |

`install.ps1` does not clone the companion. On Windows, clone it to `$HOME\.dotfiles-private` before running the script.

## Two Repos

| Repo | Where | Holds |
|---|---|---|
| `dotfiles` (this repo) | Canonical on private Forgejo, mirrored to GitHub | Every config, template, and script. No private values. |
| `dotfiles-private` | Private Forgejo only, never mirrored | `data.yaml` (emails, work hostname, profile host lists, Forgejo address, SSH identities and host groups), `ssh/hosts` (the push list), SSH public-key hints, Hermes config |

Templates read `~/.dotfiles-private/` when they render, using chezmoi `stat` + `include`. If the companion is missing, they fall back to generic output: `~/.ssh/config` has no host blocks, `~/.ssh/hosts` isn't created, Forgejo-hosted externals are skipped, and chezmoi asks whether this is a work machine.

There's a chicken-and-egg problem. The companion's own Forgejo URL is stored inside the companion. So on first bootstrap, you have to supply it yourself, either with `DOTFILES_PRIVATE_REPO_URL` or by cloning it manually. After that, a chezmoi external keeps it up to date.

Secrets live in neither repo. The 1Password SSH agent serves private keys, `~/.env` is created from 1Password, and headless hosts keep on-disk service keys in `~/.ssh/config.local.d/`.

## Profiles

`.chezmoi.toml.tmpl` writes `~/.config/chezmoi/chezmoi.toml` on every `chezmoi init`, which includes every `just sync`. Templates and `.chezmoiignore` branch on these flags:

| Flag | Set when | Effect |
|---|---|---|
| `server` | `CHEZMOI_SERVER` is set, or the hostname is in the companion's `server_hostnames` | Allowlist: only `~/.ssh/config`, `~/.ssh/hosts`, and `~/.config/git/`. No shell frameworks, editors, desktop apps, agent runtimes, or run scripts. The only external is the companion. |
| `work` | Never on servers. Otherwise: `CHEZMOI_WORK` is set, the hostname matches the companion's `work_hostname`, or you answer yes to the one-time prompt | Work Git identity and SSH key, the `~/.agent-tooling-work` overlay from the work GitHub org, and the [home layout](#home-layout) plus `~/Work` |
| `workstation` | The hostname is in the companion's `workstation_hostnames` | The [home layout](#home-layout) (plus `~/Personal` when not `work`), ghq/gwq repo navigation |

Some features are limited to specific hosts listed in the companion:

- `ssh.headless_hosts`: agent VMs with no 1Password. Their SSH config uses the on-disk `agent-claude` key for homelab hosts instead of the 1Password agent.
- `identity.hermes_host`: the only host that gets `~/.hermes/config.yaml`, the `life-ops` clone, and notes-sync.
- `identity.helium_hosts`: the only hosts that get helium-sync (browser sync LaunchAgent).
- `identity.notes_backup_host`: the only host that gets obsidian-autopush (git snapshots of the NAS vault copies).

This produces the following machine classes. Hostnames live in the companion, not here.

| Machine | Flags | Gets |
|---|---|---|
| Personal Mac workstation | `workstation` | Full macOS config, 1Password SSH agent, agent-forwarding `*-hop` aliases |
| Linux dev / agent VM | `workstation` and/or headless | Full Linux config; headless ones authenticate with on-disk service keys |
| Homelab server (Proxmox, NAS) | `server` | SSH and Git config only |
| Work laptop | `work` | Full desktop config, work identity, work AI tooling overlay |
| Windows | none | PowerShell surface, Git Bash rc files, Zed and herdr under `%APPDATA%` |

## Fleet Distribution

Changes flow one way. You edit and commit, push to Forgejo (which mirrors to GitHub), and then each machine pulls and applies. A push to `main` of `dotfiles`, `dotfiles-private`, or `agent-tooling` does the fan-out for you, and a push to `life-ops` syncs the Hermes host (see [Fleet sync on push](#fleet-sync-on-push)); the `just` recipes do the same by hand.

```
any machine:  edit -> commit -> push to Forgejo
                                      |
  fleet-sync       Forgejo workflow on push + nightly: every fleet host, unattended
  just sync        this machine: pull both repos, refresh externals, apply
  just sync-all    this machine, then every host in ~/.ssh/hosts over SSH
  just sync-host   one host from ~/.ssh/hosts
  work laptop      not in the fleet; run `just sync` on it directly
```

### Fleet Sync on Push

`.forgejo/workflows/fleet-sync.yml` is in all three repos, plus `life-ops`, whose copy narrows `FLEET_SYNC_HOSTS` to the Hermes host, the only host that clones it. It runs on the runner that can reach every VLAN, and `scripts/fleet-sync.sh` SSHes to every host at once with a dedicated key. On each host that key is pinned in `authorized_keys` to one command, `sync-chezmoi.sh --unattended`, so the key can do nothing except make a host pull from Forgejo and apply.

An SSH session can't use the 1Password agent, so each Mac in the fleet pulls with its own read-only Forgejo deploy key, `~/.ssh/dotfiles-deploy`. It's registered on `dotfiles`, `dotfiles-private` and `agent-tooling` (and on `life-ops` for the Hermes host only), and only `--unattended` uses it (via `GIT_SSH_COMMAND`), so pushes still go through 1Password. To add a Mac: `manage-service-keys new --host <mac> --type dotfiles`, then add the `.pub` as a read-only deploy key on those three repos.

An unattended sync never prompts and never overwrites a file you edited on that host. It applies everything else, lists the edited files, and leaves them for a `just sync` there. The run fails only when a reachable host failed. Hosts that are asleep are listed and caught up by the nightly run. Third-party skill packs change upstream, not by a push, so the nightly run is also what picks them up.

Forgejo is reachable from the internet, and run logs of a public repo are public. So the `dotfiles` and `agent-tooling` copies print counts only. Per-host output comes from the `dotfiles-private` copy, which also carries the nightly schedule and is what `just fleet-sync` starts.

| Piece | Where |
|---|---|
| Private key | User-level Forgejo secret `FLEET_SYNC_SSH_KEY` (exists nowhere else) |
| Public key | Companion `fleet/fleet-sync.pub` |
| Host list, host keys | User-level Forgejo variables `FLEET_SYNC_HOSTS`, `FLEET_SYNC_KNOWN_HOSTS` |

| Command | Does |
|---|---|
| `just fleet-sync` | Run the workflow now, without a push, with per-host logs (in `dotfiles-private`) |
| `just fleet-sync-publish` | Authorize the key on every host and republish the host list; run after adding a host |
| `just fleet-sync-setup` | New key (first setup, or rotation), then publish. Commit the companion's `fleet/fleet-sync.pub` afterwards |

The fleet is the push list plus the machine you publish from, minus hosts without a `~/.dotfiles` checkout and hosts that pull from the GitHub mirror (the mirror lags the push). Host keys come from your `known_hosts`, so SSH to a new host once before publishing.

### What a sync does

`scripts/sync-chezmoi.sh`, the script behind every sync recipe:

1. Runs `git pull --ff-only origin main` in `~/.dotfiles` and `~/.dotfiles-private`. A diverged checkout fails here instead of merging.
2. Runs `chezmoi init`, so profile changes made in the companion take effect.
3. Refreshes all externals without prompting, then reports which Git externals changed.
4. Applies managed files. By default it's interactive, so you can answer overwrite prompts when a local file has diverged. `--force` overwrites without asking; `sync-force`, `sync-all`, and `sync-host` all use it. `--unattended` (fleet sync) never asks and never overwrites: it skips the files edited locally and exits 3 listing them.

Only one sync runs on a host at a time; a second one waits for the first.

For remote hosts, the script is piped over SSH (`ssh host bash -s -- --force`). It runs on the remote host and pulls from there.

### The Push List

`just sync-all`, `just doctor-all`, and `share-ssh-keys` loop over `~/.ssh/hosts`. That file is rendered from the companion's `ssh/hosts`: one SSH alias per line, with `#` comments allowed.

- Each name must match a `Host` alias in `~/.ssh/config`.
- The current machine (per `hostname -s`) is applied locally, not over SSH.
- A host that fails a 5-second non-interactive SSH probe (because it's offline or asks for a password) is reported as skipped, not failed.
- Each target needs an existing `~/.dotfiles` checkout (run `install.sh` there once). It also needs its own read access to Forgejo, because the pull happens on that host. For hosts without 1Password, put a Forgejo deploy key in `~/.ssh/config.local.d/` (see [Server hosts](#server-hosts)).

The work laptop is left out on purpose. It's network-isolated from the homelab, so a workstation can't push to it. Update it by running `just sync` on the laptop.

### Commands

| Command | Does |
|---|---|
| `just sync` | Pull both repos, refresh externals, apply (prompts when a local file has diverged) |
| `just sync-force` | Same, but overwrites local divergence |
| `just sync-all` | `sync-force` here, then on every reachable host in the push list |
| `just sync-host HOST` | `sync-force` on one host from the push list |
| `just doctor-all` | `chezmoi doctor` here, plus the chezmoi version on each host |
| `just share-keys` | Install the homelab admin public key on each host. The key is fetched from 1Password; the private key never leaves it. |
| `just status` | `chezmoi diff` |
| `just home` | Create the [home layout](#home-layout) buckets, then list the strays `home-tidy` would sort. `just home --apply` moves them. |
| `just verify-publication` | Scan the tree for private data before pushing (see [Publishing](#publishing)) |

### Adding a Machine

1. In the companion: add the hostname to the right list in `data.yaml` (`server_hostnames`, `workstation_hostnames`, `ssh.headless_hosts`, or `work_hostname`). Then add its SSH entry under `ssh.groups`.
2. If a workstation should be able to push to it, add its alias to `ssh/hosts`.
3. Push the companion, then run `just sync` on your workstation so `~/.ssh/config` and `~/.ssh/hosts` include the new host.
4. Run `just share-keys` to authorize your admin key on the new host.
5. On the new host, run `install.sh` with `DOTFILES_PRIVATE_REPO_URL` set, and `DOTFILES_REPO_URL` set to the Forgejo URL if the host should pull from Forgejo rather than the GitHub mirror.
6. For headless hosts, add a Forgejo deploy key under `~/.ssh/config.local.d/`.
7. From your workstation, run `just sync-host <name>` to confirm push works.
8. Run `just fleet-sync-publish` so pushes reach it too.

### Server Hosts

The server profile is intentionally minimal. Only SSH aliases and Git config are applied (the `.chezmoiignore` allowlist), so new configs added to the repo stay off servers unless someone deliberately allows them. Hosts listed in the companion's `server_hostnames` are detected automatically. To force the profile:

```bash
CHEZMOI_SERVER=1 chezmoi init --apply --source ~/.dotfiles
```

Headless servers can't use the 1Password SSH agent. Put host-local Forgejo deploy or service keys in `~/.ssh/config.local.d/*.conf`. `~/.ssh/config` includes that directory before any managed `Host` blocks:

```sshconfig
Host git.example.com
    HostName git.example.com
    User git
    Port 222
    IdentityAgent none
    IdentityFile ~/.ssh/forgejo-deploy
    IdentitiesOnly yes
```

chezmoi replaces a symlinked target directory with a real one. On a container host that rebuilds `$HOME` on every start and links `~/.ssh` into persistent storage, a normal apply would delete that link and with it `authorized_keys`. For such a host, map its hostname to the storage directory in the companion's `identity.dest_dirs`, and chezmoi applies there instead. Then keep the repos, the chezmoi binary, and `~/.config/chezmoi` in that storage, and re-link them into `$HOME` from the container's startup hook.

hubble (the Home Assistant Advanced SSH add-on, hostname `a0d7b954-ssh`) works this way. It applies into `/data`, and the add-on's `init_commands` runs `/data/dotfiles-links.sh`, which recreates `~/.dotfiles`, `~/.dotfiles-private`, `~/.local/bin/chezmoi`, `~/.config/chezmoi`, and `~/.config/git` as links into `/data`. `/data/dotfiles-links.sh` itself lives only on hubble.

## What's Managed

| Category | Contents |
|---|---|
| **Shell** | Zsh (rc, profile, env), Bash, Fish, PowerShell, Starship prompt |
| **Shell config** | 7 alias files, 6 path augmenters, 9 sourced functions, 16 `~/.local/bin` helpers |
| **Editors** | Neovim, VS Code, Cursor (Linux), Zed |
| **Terminals** | Alacritty, Wezterm, Kitty, Ghostty; tmux, sesh, gitmux, herdr |
| **Tools** | Git (templated), mise, Homebrew bundle, 1Password, prettier |
| **macOS** | Hammerspoon, Sketchybar, Aerospace, Espanso, IINA, Raycast, helium-sync |
| **AI tooling** | Claude Code (settings, commands, hooks), ccstatusline, OMP global instructions (`~/.omp/agent/AGENTS.md`), Hermes config (one host) |
| **SSH** | Templated config: 1Password agent or on-disk service keys, per-org GitHub identities, homelab hosts from the companion |
| **Secrets** | `~/.env` is created from 1Password once, on the first interactive apply. Routine and headless applies never call `op`. To regenerate it, delete it and re-apply. |

## How It Works

### Bootstrap Flow

```
install.sh / install.ps1
  ├── Detect OS, install prerequisites (Homebrew / apt / winget) and chezmoi
  ├── Detect and remove old Dotbot symlinks (if migrating)
  ├── Clone repo to ~/.dotfiles
  ├── Clone private companion to ~/.dotfiles-private (if DOTFILES_PRIVATE_REPO_URL)
  └── chezmoi init --apply --source ~/.dotfiles
        ├── .chezmoi.toml.tmpl: resolve server / work / workstation flags
        ├── run_once_before: Brewfile (macOS) / Linux packages
        ├── Externals: companion, zsh frameworks, tmux plugins, agent tooling
        ├── Templates + managed files for this profile
        └── run_after: 1Password ~/.env, OMP install, AI tooling symlinks,
                       SSH pub-key hints, mise setup
```

### Source Layout

```
.chezmoiroot -> home/                   # chezmoi reads sources from home/
install.sh / install.ps1                # bootstrap
justfile                                # sync and fleet recipes
scripts/sync-chezmoi.sh                 # pull + apply, used locally and over SSH
scripts/fleet-sync.sh                   # fleet-sync workflow: unattended sync on every host
scripts/fleet-sync-admin.sh             # fleet-sync key, host authorization, Forgejo variables
.forgejo/workflows/fleet-sync.yml       # sync the fleet on push to main (counts-only log)
scripts/verify-publication.sh           # publication gate
policy/publication-policy.yaml          # public/private classification per path
tests/                                  # profile rendering + policy tests
docs/adr/                               # architecture decisions
CONTEXT.md                              # domain vocabulary
home/
  .chezmoi.toml.tmpl                    # profile flags + companion data
  .chezmoiexternal.toml.tmpl            # external git clones / archives
  .chezmoiignore                        # OS, profile, and host gating
  .chezmoiscripts/                      # run_once / run_onchange / run_after
  .chezmoitemplates/                    # shared fragments (Zed, herdr)
  private_dot_ssh/config.tmpl           # -> ~/.ssh/config (0600)
  private_dot_ssh/hosts.tmpl            # -> ~/.ssh/hosts, from the companion
  private_dot_hermes/                   # Hermes agent config (hermes_host only)
  dot_config/git/config.tmpl            # -> ~/.config/git/config
  dot_config/zsh/                       # aliases/, paths/, functions/
  dot_config/nvim/                      # Neovim
  dot_claude/                           # Claude Code commands, hooks, settings
  dot_pi/agent/                         # Pi: pinned settings, plan-mode config, theme
  dot_omp/                              # OMP global agent instructions
  dot_local/bin/                        # helper executables
  Library/                              # macOS app configs
  AppData/                              # Windows app configs
```

Chezmoi naming conventions: `dot_` = `.`, `private_` = `0600`, `executable_` = `+x`, `.tmpl` = template.

### Externals

Defined in `.chezmoiexternal.toml.tmpl` and refreshed weekly by `chezmoi apply` (monthly for NvChad). `just sync` refreshes them every time.

| External | Target | Applies to |
|---|---|---|
| Private companion (Forgejo) | `~/.dotfiles-private` | Every profile, once the companion is present |
| oh-my-zsh, zgenom | `~/.oh-my-zsh`, `~/.zgenom` | Non-server |
| tmux-sensible, -resurrect, -continuum, -fzf-url, vim-tmux-navigator | `~/.tmux/plugins/` | Non-server |
| NvChad starter | `~/.config/nvchad-nvim` | Non-server |
| `agent-tooling` (Forgejo, public mirror on GitHub) | `~/.agent-tooling` | Non-server, with companion |
| `life-ops` (Forgejo, private) | `~/.life-ops` | Hermes host only (`identity.hermes_host`) |
| Skill packs from `~/.agent-tooling/external-skills.json` | `~/.skills-external/<name>` | Non-server; appear on the second apply of a new machine |
| Work skills overlay (work GitHub org) | `~/.agent-tooling-work` | Work only |

To force a refresh: `just refresh-externals`. It runs `chezmoi apply --refresh-externals=always --include=externals --force`, then the skills mirror script on its own (`--include=externals` skips scripts), so skills new to a pack are linked into the agent runtimes right away.

### AI Tooling Split

Reusable AI tooling lives in `agent-tooling`, with third-party skill packs in `~/.skills-external` and work-only content in the `~/.agent-tooling-work` overlay. `run_after_symlink-ai-mirror.sh` flat-symlinks skills, agents, commands, and hooks from those sources into Claude Code, Cursor, Codex, Pi, and `~/.agents`. It also prunes dead links. When a workflow exists as both a command and a skill, only the command is exported, so it appears once as a slash entry.

Pi is a stock install plus pinned packages, managed under `home/dot_pi/agent/`: cc-safety-net (command and secret-file guard), pi-subagents, pi-lens (LSP and linters on edit), pi-web-access (web search and fetch), pi-ask-user (multiple-choice `ask_user` tool), pi-hashline-edit-pro (hash-anchored `read`/`grep`/`replace` edits in place of `edit`; pi-tool-display hands it `read`, `grep` and `edit`), session recall (pi-session-search, pi-session-finder, pi-episodic-memory, pi-sleep-agent), and three UI-only ones that cost no context: pi-tool-display (`balanced` preset, pinned in `extensions/pi-tool-display/modify_config.json`), pi-powerline-footer (status bar; welcome overlay, AI "working vibes" and the pi-lens status off) and @inobit/pi-themes (extra catppuccin, rose-pine, solarized and tokyonight themes). The pinned theme is `omp-light/titanium`, matching omp, which follows the terminal's light or dark scheme. `modify_settings.json` pins the model, compaction, packages, and subagent model tiering on every apply, and keeps the keys Pi writes itself. Pi installs the packages on its next start. Two extensions are vendored from [davis7dotsh/my-pi-setup](https://github.com/davis7dotsh/my-pi-setup) (MIT): `extensions/background-terminals/` (`bg_start`/`bg_status`/`bg_list`/`bg_kill` tools and a `/ps` viewer for dev servers and watchers) and `extensions/copy-all.ts` (`/copy-all` copies the whole thread). `run_onchange_after_pi-extension-deps` runs `npm ci` for vendored extensions with a lockfile whenever one changes. `themes/` holds oh-my-pi's main themes (MIT) converted to Pi's theme schema (`titanium`, `omp-dark`/`omp-light`, and dark/light github, catppuccin, gruvbox, one, solarized and tokyo-night, plus dark dracula, nord, rose-pine and monokai) and `cobalt-foundry`, built from the iTerm2-Color-Schemes palette; pick one or a light/dark pair in `/settings` → Theme. Skills and prompt templates load straight from `~/.agent-tooling/{skills,commands}` and, on work machines, `~/.agent-tooling-work`; `!skills/**` and `!prompts/**` drop the mirror's copies in `~/.pi/agent` and `~/.agents/skills`, so nothing loads twice. Third-party pack skills are listed one directory each from `~/.skills-external`, using the mirror scripts' selection and precedence (your skills win, then the first pack to claim a name), so pack test fixtures and duplicate names stay out. The shell profiles set `POWERLINE_NERD_FONTS=1`, since the footer doesn't detect Windows Terminal, Zed or VS Code. Pi itself is not installed by chezmoi: use the pi.dev installer or `npm install -g --ignore-scripts @earendil-works/pi-coding-agent`.

cc-safety-net reads its user policy from `~/.cc-safety-net/policy.json` (source `home/dot_cc-safety-net/policy.json`). It turns off the `.env` secret rules (`secret.basename.env`, `secret.pattern.env-variant`) so agents can read and copy env files. The other secret rules and every destructive-command rule stay on. Agents can't edit the target file, so change the source and run `chezmoi apply`.

Personal-life skills for Hermes (planning, goals) live in the private `life-ops` repo instead. Only the Hermes host clones it, and Hermes loads `~/.life-ops/skills` through `skills.external_dirs` in its config. Those skills are not mirrored into the coding agents.

Machine-specific AI settings and ccstatusline config live directly in this repo under `home/dot_claude/` and `home/dot_config/ccstatusline/`.

### Home Layout

`home/.chezmoidata/home_layout.yaml` lists the top-level buckets, and `dev-setup` (or the run-once layout script on `chezmoi apply`) creates them. Workstations and the work laptop get the layout; servers don't.

| Bucket | Holds |
|---|---|
| `~/Code` | Git repos only, `<host>/<owner>/<repo>` via ghq. Windows skips it: repos live flat in `C:\Git`, since nested paths hit the 260-character `MAX_PATH` in Windows tooling |
| `~/Notes/work`, `~/Notes/personal` | Obsidian vaults: notes and images only, because the vaults sync to every device |
| `~/Data/databases`, `~/Data/datasets` | bacpac/dacpac backups; csv/xlsx exports and corpora |
| `~/Tools/bin`, `~/Tools/scripts` | Portable binaries; personal machine scripts |
| `~/Sandbox` | Throwaway experiments and non-git projects |
| `~/Archives` | Stale copies and old logs or dumps, kept in case |
| `~/Work` (`work` hosts) | `Issues/<KEY>` holds per-ticket scripts, queries, logs and data. `Projects/<name>` holds evidence for a vault project. `Scripts`, `References`, `Releases` and `Reviews` cover the rest |
| `~/Personal` (every other host) | The same idea for personal work: `Projects/<name>` for a `Notes/personal` project's working files, `Scripts`, and `References` |

`home-tidy` keeps it that way. It scans `~`, Downloads, Desktop, Documents and Data and moves each stray to the bucket its rule names. A name containing a ticket key (`ALM-610`, `alm717`) goes to `~/Work/Issues/<KEY>`. It also lists any file in a vault that is not a note or an image. A plain run is a dry run and `--apply` does the moves. It never overwrites, never deletes, and never creates a missing bucket. Rules live in `home/dot_config/home-tidy/rules.tmpl`, with the format documented at the top. An entry with no rule is reported as `left` and stays put; add a rule or a `keep` for it.

### Notes Sync

Obsidian Sync is the hub for the personal vault. Every device holds a copy and syncs through it: the Obsidian app on the Macs and phone, and two always-on headless clients (Obsidian's `ob` CLI, from `obsidian-headless`). One runs in a container on a homelab host, writing to the NAS share over NFS (homelab-infra, `obsidian-sync`). That's the backup copy, so edit notes on a device, never on the NAS share directly. The other runs on the Hermes host, so the agent's edits sync without the Obsidian app open:

```
Hermes host: notes-sync LaunchAgent -> ob sync --continuous -> ~/Notes/personal (the agent reads/writes)
                                              |
                                        Obsidian Sync <-> Obsidian app (Macs, phone)
                                              |
                     homelab container (ob) -> NFS -> NAS
```

`run_onchange_after_notes-sync-bootstrap.sh` installs the pinned `ob` into `~/.local/share/obsidian-headless` and loads `com.jared.notes-sync`. `ob`'s database module is native code built for one node ABI, so `~/.local/bin/ob` is a wrapper: it always runs Homebrew's node, and rebuilds the module once whenever that node's ABI changes (after a Homebrew node major upgrade). Other nodes on `PATH` (mise's, Hermes') don't matter. `notes-sync` refuses to start, and launchd retries once a minute, while `ob` is missing or the vault is missing, has no `.obsidian` folder or notes, or isn't set up for Obsidian Sync. `ob` would sync an empty folder as "delete every note". Logs go to `~/.local/share/notes-sync/launchd.log`.

One-time setup on the Hermes host. The login is interactive, so run it yourself:

```sh
launchctl bootout gui/$(id -u)/com.jared.notes-sync      # stop retries during setup
# If a stale copy exists, first copy aside any notes that exist only there, then:
mv ~/Notes/personal ~/Notes/personal.archive-$(date +%F)
ob login
ob sync-list-remote                                       # note the vault name
mkdir -p ~/Notes/personal
ob sync-setup --vault <vault> --path ~/Notes/personal --device-name <host>
ob sync-config --path ~/Notes/personal --mode pull-only   # nothing can push yet
ob sync --path ~/Notes/personal                           # download; compare note count with another device
ob sync-config --path ~/Notes/personal --mode bidirectional
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.jared.notes-sync.plist
launchctl list | grep com.jared.notes-sync               # a PID means it's running
tail ~/.local/share/notes-sync/launchd.log               # expect "syncing ~/Notes/personal"
```

Then:

1. Copy back any notes set aside from the stale copy, and check they reach another device.
2. Point `OBSIDIAN_VAULT_PATH` in `~/.hermes/.env` at `~/Notes/personal` and restart the Hermes gateway.
3. Have the agent write a test note, check it appears on another device, then delete it.

To keep Obsidian settings and plugins in step too (needed only if you open the vault in the Obsidian app on that host), copy `.obsidian` from a synced device first, so `ob` has nothing to push, then turn on config sync with a download-only first pass:

```sh
rsync -a --exclude workspace.json <synced-device>:Notes/personal/.obsidian/ ~/Notes/personal/.obsidian/
ob sync-config --path ~/Notes/personal --mode pull-only \
  --configs app,appearance,appearance-data,hotkey,core-plugin,core-plugin-data,community-plugin,community-plugin-data
ob sync --path ~/Notes/personal                      # .obsidian should come out unchanged
ob sync-config --path ~/Notes/personal --mode bidirectional
```

Never connect the Obsidian app's own Sync to this folder: `ob` is its sync client. A second client on a near-empty `.obsidian` pushed its defaults and deleted settings files for every device on 2026-10-04. If you open the vault in the app there, disconnect Sync in its settings first.

`ob sync-status --path ~/Notes/personal` shows the state at any time.

#### Notes history in git

The NAS copies of the vaults are git repos, pushed to Forgejo (`personal-notes`, `work-notes`). On the notes backup host, which mounts the NAS share, the `obsidian-autopush` user timer runs hourly. It commits each vault when it changed (`Auto-snapshot <date>`) and pushes. The homelab containers that feed the NAS are download-only and also sync `.obsidian`, so the history includes settings and plugins.

The run fails, and `OnFailure=` posts an `ObsidianAutopush` alert to Alertmanager, if the share isn't mounted, a commit or push fails, or a vault's `obsidian-sync-*` container isn't healthy. It still snapshots what it can first. Alertmanager defaults to `http://localhost:9093`; set `ALERTMANAGER_URL` in `~/.config/obsidian-autopush.env` to point elsewhere. Check it with `systemctl --user list-timers obsidian-autopush.timer` and `journalctl --user -u obsidian-autopush`. To snapshot right now, run `systemctl --user start obsidian-autopush`. This replaces `sync-notes`, the rsync loop between a Mac and the NAS; `.chezmoiremove` deletes its script and LaunchAgent.

## Common Commands

All commands work from any directory.

```bash
chezmoi diff                     # preview changes before applying
chezmoi apply                    # apply all changes to home directory
chezmoi add ~/.config/foo/bar    # bring a new file under management
chezmoi add --template ~/.foo    # add as a template
chezmoi edit ~/.zshrc            # edit managed file
chezmoi cat ~/.ssh/config        # show rendered template output
chezmoi managed                  # list all managed files
chezmoi data                     # show all template variables (incl. profile flags)
chezmoi doctor                   # check for problems
chezmoi cd                       # cd into the source directory
```

Prefer `just sync` over `chezmoi update`. It also pulls the companion and reports external changes.

## Publishing

This repo is mirrored to GitHub, so nothing private can land in it. `policy/publication-policy.yaml` classifies every tracked path. `scripts/publication-policy.txt` holds structural patterns (private addressing, tailnet names, key material). The git-ignored `scripts/publication-policy.local.txt` holds the literal identifiers. Host, identity, and network specifics belong in the companion.

```bash
just verify-publication           # gitleaks + policy scan of the working tree
just verify-publication-history   # same, over all reachable history
```

## Design Decisions

1. **Hostname gating, with one exception.** Identity depends on the machine, not on where a repo lives. The single `includeIf gitdir:` block covers `~/.dotfiles` itself, which always pushes with the personal email, including from the work machine. See `dot_config/git/config.personal`.
2. **Public repo plus private companion.** Everything reusable is public. Private values are supplied by the companion when templates render, so a public-only checkout still applies cleanly.
3. **Push over SSH, not a pull timer.** Hosts change only when something was pushed (or the nightly run catches them up), never on their own clock. The fleet-sync key is pinned to the sync command, so the workflow's credential can't open a shell anywhere. That protects the transport, not the payload: whoever can push to `main` of these three repos can run `run_` scripts on every host within a minute.
4. **Server profile is an allowlist.** New configs stay off infrastructure hosts until they're explicitly allowed.
5. **Reusable tooling plus work overlay.** `agent-tooling` goes on every non-server machine; the work overlay only goes on work machines.
6. **VS Code as difftool/mergetool.** Git uses `code --wait --diff` and `code --wait --merge`. Delta handles terminal diffs.
7. **Karabiner excluded.** It's managed manually because of its TypeScript build pipeline.
8. **Repo at `~/.dotfiles`.** chezmoi's `sourceDir` is `~/.dotfiles`, and `.chezmoiroot` points it at `home/`.

## Migration History

This repo replaced an older dotbot-based setup that used symlinks and git submodules; this one uses chezmoi templates and externals. `install.sh` handles the cutover by removing Dotbot symlinks before applying chezmoi. `MIGRATION_MANIFEST.md` is the historical record of how each dotbot entry was mapped.
