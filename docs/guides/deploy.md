# Deploying

Deployment is the clan CLI. There is no wrapper around it in this repo, on
purpose — see [why](#why-there-is-no-deploy-helper) at the end.

```
clan machines update <machine>     # in the devShell (direnv or nix develop)
```

`<machine>` is one of `miralda`, `jens`, `biene`, `birte`, `ernst`. Omit it
entirely and clan attempts every configured machine, which is rarely what you
want.

## Everyday use

```
clan machines update ernst          # build and switch
clan machines update miralda biene  # several at once
clan machines list                  # what is managed
clan machines generations ernst     # what has been deployed
```

Clan finds each machine itself, trying its networks in priority order: **iroh**
(`p2p-ssh-iroh`, works through NAT, needs the machine's ticket in `vars/`),
then **ZeroTier**. `clan ssh <machine>` uses the same path; `clan network list`
and `clan network ping <machine>` show what answers. Nothing has to be passed
in the normal case.

| Flag | Use |
|------|-----|
| `--target-host HOST` | deploy to a different address than the configured one |
| `--build-host HOST` | build somewhere other than the target — useful for birte, which is slow |
| `--tags TAG...` | select machines by inventory tag instead of by name |
| `--host-key-check {strict,ask,accept-new,tofu,none}` | SSH host-key policy; `ask` is the default and is what prompts on a first ZeroTier connection |
| `--no-check` | skip the pre-switch safety checks (switch inhibitors) |
| `--debug` | full logging when something is wrong |

### When clan cannot reach a machine

The laptops have **no LAN DNS names** (`jens.skynet.lan` does not resolve);
only ernst does. Pass an address instead:

```
clan machines update biene --target-host root@<biene-zt-ipv6>
```

The ZeroTier address is in `vars/shared/zerotier-ip-<machine>-zerotier/ip/value`.
See [networking](networking.md) for the checks to run first.

## It needs a TTY

`clan vars generate` runs for **every** machine in the flake as part of an
update, so an unanswered prompt anywhere blocks any target — and a prompt with
nowhere to appear fails with `termios.error` rather than something legible. Run
deploys from a real terminal, not from a tool or a script.

## Outside the devShell

```
nix develop --command clan machines update miralda
```

Or drive `nixos-rebuild` yourself, which is what to reach for in the one case
clan does not cover — staging a change for the next boot *without* activating
it:

```
nix run nixpkgs#nixos-rebuild -- boot --flake .#miralda --target-host root@miralda.goclan.org --no-reexec -j auto
```

Always `--no-reexec`, never `--fast`, and never `--build-host localhost`.

**There is no stage-for-next-boot mode in clan.** `clan machines update` runs
`switch-to-configuration boot` *and* `switch`, so the boot entry is written and
the change is activated. That matters for anything that could cost you the
machine — bootloader, disko, impermanence — so have console or
[remote unlock](remote-unlock.md) access to hand before running it.

## Vars, and the health check

Deployment generates missing vars itself (and prompts for inputs); to do it
on its own: `clan vars generate <machine>`.

**clan commits the result by itself, as a git commit on top of whatever was
checked out** — it shows up in jj as a separate change, not in `@`. Get it
onto `main` as its own PR:

```
jj log -r 'all() ~ ::main'                  # find "vars: update via generator …"
jj bookmark set vars/<slug> -r <change-id>
jj git push --bookmark vars/<slug>
gh pr create --head vars/<slug> --fill
```

A var that never reaches `main` is regenerated (differently) by the next
deploy from another checkout.

!!! warning "The health check covers every machine"
    `clan machines update` health-checks **all** machines before proceeding. If
    any machine has vars needing re-encryption the update is blocked — repair
    with `clan vars fix <name>`. This used to be cited as a reason to fall back
    to the `deploy` helper; that helper is gone, and bypassing the check was
    never a fix.

## When a deploy fails

`clan machines update` exits non-zero if any unit failed during activation, and
prints the failing units at the end. That output is worth reading rather than
retrying — several real problems on ernst surfaced exactly there, including a
mount that had been failing on every boot for a month.

A failed *unit* does not mean a failed *deploy*: the new generation is still
activated. And the host's view is not the whole picture — for ernst, check
inside each container too:

`post-deploy <machine>` gathers this in one pass. By hand: `clan ssh
<machine>` and `systemctl --failed`, and on ernst also inside each container
(as root, bash):

```bash
for c in $(machinectl list --no-legend | awk '{print $1}'); do
  echo "== $c"
  systemd-run --machine="$c" --collect --pipe --quiet systemctl --failed --no-legend
done
```

`--collect` is not optional: without it a failed probe unit lingers and fires a
spurious `ContainerSystemdUnitFailed` alert.

### Build succeeds but the copy fails

The build happens locally; only the store closure is copied. If hostname
resolution is the problem, pass the address directly with
`--target-host root@<ip>`.

### The switch exits 101 halfway

The deploy lost its connection while `switch-to-configuration` was running, so
services it had stopped were never started again. On a laptop deploying itself,
the usual reason is that the terminal was killed: an app opened from the
Noctalia launcher used to live inside `noctalia-umbriel.service`, which a deploy
may restart. Open the terminal with Mod+Return, or deploy from another machine.

`cat /proc/self/cgroup` in the terminal must not name
`noctalia-umbriel.service`. To recover, reboot: the new generation is already
the boot default.

### SSH signing fails

`sign_and_send_pubkey: signing failed … agent refused operation` is a YubiKey
problem, not a deploy problem — see [YubiKey](yubikey.md#ssh-signing-fails).

## Why there is no `deploy` helper

The old `deploy-<machine>` helpers (removed in #59) drove `nixos-rebuild`
directly and so skipped clan's inventory: no vars, no secrets. Two ways to
deploy that looked the same and were not. The same holds for `nh os switch`.
Do not reintroduce one, not even as an alias.

## Related

- [Accepting pull requests](accepting-pull-requests.md) — review and merge flow
- [Updating the fleet](updating-the-fleet.md) — flake-input bumps across all five machines
- [First-time install](first-time-install.md) — `clan flash` / `clan machines install`
- [YubiKey](yubikey.md) — the card that authenticates the deploy
