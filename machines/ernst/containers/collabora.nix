# Collabora Online (coolwsd) — the editor behind Nextcloud Office, at office.goclan.org.
#
# The browser loads the editor from this host in an iframe inside cloud.goclan.org, and coolwsd
# then fetches and saves the file over WOPI from cloud.goclan.org. So both names must reach each
# other through Traefik, and this one must be reachable wherever Nextcloud is: both entrypoints.
#
# NO forward-auth (appApiHosts): the Nextcloud Android app opens documents in a webview that
# cannot follow Authelia's 302. The boundary is WOPI itself — every editing session needs a
# short-lived access token Nextcloud minted for a logged-in user, and Nextcloud only answers WOPI
# calls from this container's address (`wopi_allowlist` in containers/nextcloud.nix).
#
# What is NOT reachable through Traefik (router in traefik/dynamic.nix): the admin console and the
# unauthenticated `convert-to` API. coolwsd's own `post_allow` cannot do that job here, because
# every request arrives from Traefik's address.
#
# Nothing on zdata: the systemplate and child roots are rebuilt from the store, and documents live
# in Nextcloud. So no pinned uid and no state dir.
{...}: let
  traefikAddr = "10.0.90.12";
  port = 9980;
  baseDomain = "goclan.org";
in {
  clanarchy.containers.collabora = {
    enable = true;
    mac = "02:00:00:90:00:1e";

    allowFrom = [
      {
        peer = traefikAddr;
        inherit port;
      }
    ];

    config = {...}: {
      time.timeZone = "Europe/Berlin";

      services.collabora-online = {
        enable = true;
        inherit port;

        # Only documents from our own Nextcloud may be opened.
        aliasGroups = [{host = "https://cloud.${baseDomain}:443";}];

        settings = {
          server_name = "office.${baseDomain}";

          # TLS is Traefik's; coolwsd speaks plain HTTP and builds https:// URLs.
          ssl = {
            enable = false;
            termination = true;
          };

          # No frame_ancestors: the WOPI host (the alias group above) is always allowed to embed
          # the editor, and that is the only page that should.
          net = {
            proto = "IPv4";
            listen = "any";
          };

          admin_console.enable = false;
        };
      };

      documentation.enable = false;
      documentation.nixos.enable = false;
    };
  };
}
