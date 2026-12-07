Shell history synced across machines with [Atuin](https://atuin.sh), served
from a machine on the ZeroTier overlay.

- **server**: `atuin-server` on its ZeroTier address only (SQLite), reachable
  only from the client machines' ZeroTier addresses. `openRegistration` is off
  except while creating an account.
- **client**: `programs.atuin` for one user (`user`, default `lgo`), nushell,
  zsh and bash integration on Ctrl+R (the up arrow is left alone). All clients
  of an instance share one encryption key, a shared clan var, so history from
  every machine decrypts everywhere.

The server only ever sees ciphertext: records are encrypted on the client.

First use, once:

1. Deploy the server with `openRegistration = true`, then `atuin register -u <user> -e <email>`
   on one client, then set it back to false and deploy again.
2. On every other client: `atuin login -u <user>` (the key is already there).
