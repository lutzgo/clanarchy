# darktable across machines

The raws live on ernst and every laptop with darktable works on a copy. What
moves between them is files, never darktable's databases.

| What | Where | How it reaches the other machines |
|---|---|---|
| Raws (ARW, HIF) and **XMP sidecars, which are the edits** | ernst `/srv/darktable` (`zdata/darktable`, snapshotted), laptops `~/Pictures/Darktable` | Syncthing, instance `syncthing-darktable` in `clan.nix` |
| `library.db`, `data.db` | `~/.config/darktable`, per machine | **Not at all.** SQLite files that darktable holds open; syncing them corrupts them |
| Settings, styles (t3mujinpack) | `modules/users/lgo/darktable.nix` | home-manager, at every switch and boot |
| LUTs | `~/goclan/Hobbys/Fotografie/LUT` | Nextcloud |
| Finished exports | Immich | darktable's *Immich* export target (`modules/users/lgo/darktable.nix`) |

One directory per film roll, named `YYYYMMDD…` (darktable's import default).
Keep that prefix: selective sync relies on it.

## Edits on two laptops

darktable writes the XMP after every edit, and `run_crawler_on_start` makes
the other laptop re-read changed XMPs **when darktable starts**. Close
darktable on one laptop before editing the same roll on the other.

An image edited on both laptops before either synced gives Syncthing a
conflict: the losing XMP is kept beside the image as
`<name>.sync-conflict-<date>-<device>.xmp`. darktable ignores it; delete it,
or rename it over the `.xmp` to keep that version instead.

## Selective sync: a laptop without every roll

Syncthing has no on-demand files; a laptop holds every roll it does not
**ignore**. Ignore patterns are per machine, in that machine's
configuration:

```nix
# machines/jens/configuration.nix
services.syncthing.settings.folders.darktable.ignorePatterns = [
  "/2023*"
  "/2024*"
  "/2025*"
];
```

`/2024*` is every roll from 2024. A single roll is `/20240907*` (a trailing
`*`, because some roll names end in a space). Patterns are applied at deploy
through Syncthing's API. They are not synced, so ernst and miralda keep the
full set.

**Ignored is not deleted.** Rolls already on the laptop stay there, frozen:
they no longer sync either way.

### Freeing space: the safe order

1. Add the pattern, deploy that laptop.
2. In darktable, select the roll's images → **remove** (not *delete*). This
   only forgets them in this machine's library.
3. Delete the roll directory under `~/Pictures/Darktable`.

**Deleting a roll that is not ignored deletes it on ernst and every other
laptop.** That includes darktable's *delete* / *move to trash*, which acts on
the file. If it happens: the zdata/darktable snapshots on ernst
(`zfs list -t snapshot zdata/darktable`) hold it for about a month (daily ×7,
weekly ×4, monthly ×1). Restore as root on ernst from
`/srv/darktable/.zfs/snapshot/<snap>/<roll>` and Syncthing sends it out again.

### Getting a roll back

Remove its pattern (or narrow it) and deploy; Syncthing downloads it. Then
import it in darktable (*add to library*): the XMPs bring the edits along.

To drop every pattern on a laptop, set `ignorePatterns = [ ]`. **Removing the
option is not enough**: Syncthing keeps the last patterns it was given.

## Adding a laptop

Add it as a peer of `syncthing-darktable` in `clan.nix`, with
`ignorePerms = true` and its path, and give it patterns if it is small. It
already has Syncthing keys if it is in any other instance; otherwise
`clan vars generate <machine>` first.
