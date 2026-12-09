# The household's people and roles: the one place privilege is decided.
#   admin      wheel, Authelia `admins`
#   household  no wheel, Authelia group `go`
#   kiosk      shared session (TV, Deck): no wheel, no Authelia group
# modules/users/rbac.nix asserts nobody outside `admin` holds wheel.
# `login = true`: the person has a household login on ernst (Authelia, Nextcloud "Go").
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
      # Household group, not admins: the admin UIs are lgo's.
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
