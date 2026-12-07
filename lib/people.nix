# The household's people and their roles: the one place privilege is decided.
#
# A role decides what an account gets on every layer that reads this file:
#   - wheel on the machines where the account exists (sudo, Nix daemon),
#   - Authelia groups on ernst (forward-auth and OIDC access).
# modules/users/rbac.nix asserts that nobody outside the `admin` role holds
# wheel, so a hand-added "wheel" fails evaluation instead of drifting in.
#
# Roles:
#   admin      runs the fleet: wheel, Authelia `admins`
#   household  a family member: no wheel, Authelia group `go`
#   kiosk      a shared session (TV, Deck): no wheel, no Authelia group
#
# `go` is both the household's group and a user (the shared couch account).
# `login = true`: the person has a household login on ernst (Authelia user,
# member of Nextcloud's "Go" group).
#
# The `admin` account and root are the break-glass path: always wheel/root,
# keys from the sshd instance in clan.nix.
let
  roles = {
    admin = {
      wheel = true;
      authelia = ["admins"];
    };
    household = {
      wheel = false;
      authelia = ["go"];
    };
    kiosk = {
      wheel = false;
      authelia = [];
    };
  };

  people = {
    lgo = {
      role = "admin";
      login = true;
    };
    sabine.role = "household"; # biene; no login on ernst
    sgo = {
      role = "household";
      login = true;
    };
    mgo = {
      role = "household";
      login = true;
    };
    deck.role = "kiosk"; # birte's Steam session
    go = {
      role = "kiosk"; # ernst's couch session, and the shared household login
      login = true;
      # Household group, not admins (2026-12-07): admin UIs (homepage, RomM,
      # tvheadend web, *arr, Grafana) are lgo's.
      authelia = ["go"];
    };
  };

  roleOf = name: roles.${people.${name}.role};
in {
  inherit roles people;

  # Is this account allowed wheel?
  isAdmin = name: name == "admin" || (people ? ${name} && (roleOf name).wheel);

  # ["wheel"] or [], for a user's extraGroups.
  wheelFor = name:
    if (roleOf name).wheel
    then ["wheel"]
    else [];

  # People with a household login on ernst, in a stable order.
  logins = builtins.filter (n: people.${n}.login or false) ["lgo" "sgo" "mgo" "go"];

  # Authelia groups: the person's own override, else the role's.
  autheliaGroupsFor = name: people.${name}.authelia or (roleOf name).authelia;
}
