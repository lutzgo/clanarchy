##############################################################################
# Paperless-ngx — the household document store.                        (M32)
#
# WHAT IT IS FOR, stated before anything technical.  lgo and Sabine scan paper
# with their phones and have nowhere to put it.  Three requirements, from lgo:
#
#   | it gets in from a phone      | FairScan has no cloud of its own — it
#   |                              | shares a PDF to another app, or saves into
#   |                              | a folder a storage app provides.  BOTH of
#   |                              | those doors are wired: the Paperless
#   |                              | Mobile app straight to the API, and a
#   |                              | Nextcloud folder that IS the consumption
#   |                              | directory (see the inbox section below).
#   | everything is searchable     | OCR in German and English, then Whoosh
#   |                              | full-text over the extracted text.  Office
#   |                              | files too, via Tika + Gotenberg.
#   | the local AI can answer      | NOT in this file.  M32b gives mneme
#   | questions about it           | `document_search` / `document_read` over
#   |                              | this container's REST API on the `doc0`
#   |                              | leg declared here.
#
# ── WHY THIS TIER ─────────────────────────────────────────────────────────────
#
# nspawn, and the test is the one containers/nextcloud.nix and romm.nix both
# state: `services.paperless` is a first-class NixOS module, and the podman tier
# is for upstreams that ship only an image.  Invariant #1 — a service moves up a
# tier when it starts talking to the internet on its own behalf, not for being
# reachable from it.  This one answers; it does not dial out.
#
# ── THE INGRESS POSTURE ───────────────────────────────────────────────────────
#
# `docs.goclan.org` is in `appApiHosts`, so it carries NO forward-auth, and the
# one test in containers/ingress-policy.nix is why: Paperless Mobile
# authenticates against /api/token/ and then sends a DRF token header on every
# request.  It cannot render a login page and it cannot follow a 302.
#
# This is therefore CWA's and Nextcloud's arrangement — OIDC INSTEAD OF the
# middleware.  A browser gets Authelia and two-factor; the app protocol reaches
# the application directly and is bounded by the application's own accounts.
# Attaching the `authelia` middleware to this router is a build failure, by
# check (e) of `withWan` in containers/traefik.nix.
#
# Unlike `cloud`, it DOES get a `wanLoginPaths` entry, and the distinction is
# the point rather than an inconsistency — see that block in traefik.nix.
#
# ── THE ARCHIVE SORTS ITSELF ──────────────────────────────────────────────────
#
# lgo, 2026-12-23: "I uploaded a document without setting anything, and this
# should trigger tagging, renaming, ordering."  Paperless 3.x ships exactly that
# as a workflow action, "Apply AI suggestions", which WRITES title, tags,
# correspondent, document type and created date instead of only offering them
# in the UI.  The workflow "Sort with the local model" below fires on
# Document Added and has a Manual trigger too, so the whole archive is re-run
# with one bulk "Run workflow" (Documents → select all → Run workflow).
#
#   | model       | `qwen3.6-35b-a3b-64k` on llama-swap, the one Hermes, mneme,
#   |             | Karakeep and Nextcloud already name.  The GPU group is
#   |             | exclusive and the card is shared with the TV, so any other
#   |             | text model would evict theirs on every scan.
#   | the leg     | doc0's HOST end, `exposeOn` entry `paperless` in clan.nix —
#   |             | Nextcloud's dav0 shape: the leg mneme uses to read paperless
#   |             | carries paperless's requests to the model the other way.
#   | embeddings  | NONE.  Without a backend the classifier picks its candidate
#   |             | tags from Tantivy "More Like This" neighbours, which is
#   |             | enough for 470 documents and needs no new model download.
#   | ordering    | PAPERLESS_FILENAME_FORMAT below, year/correspondent/title,
#   |             | so a correspondent set by the model moves the file.  Storage
#   |             | paths are left out: the action cannot create them.
#   | title rules | PAPERLESS_AI_TYPE_TITLE_RULES below: a title such as
#   |             | "Bezugsmitteilung 08/2026" fixes the type whatever the
#   |             | model picked (paperless-ai-full-vocabulary.patch).
#
# THE CONSUMPTION DIRECTORY MUST STAY EMPTY.  With SUBDIRS_AS_TAGS every
# consume attempt creates the folder names as tags BEFORE it fails, and the
# consumer retries what is left on every start.  On 2026-12-23 four broken
# citizengo-import files (an empty PDF, an encrypted .eml) had been sitting in
# inbox/citizengo/… and recreated `citizengo`, `Dokumente`, `2024`, `03` each
# time the container restarted.
#
# Tags are only ever ADDED by the action, never removed, and only from the
# EXISTING list (see the two actions in the provisioning script): a new tag
# is created by hand and the model starts using it.  The junk from the folder
# import (116 tags: timestamps, months, years, `citizengo`) was deleted by
# hand on 2026-12-23 before the first full run; a CSV and a pg_dump of the
# state before are in /srv/state/migrate/paperless-pre-ai-sort-2026-12-23.
#
# ── WHAT IS DELIBERATELY NOT HERE ─────────────────────────────────────────────
#
# * A PROMETHEUS SCRAPE TARGET.  Paperless exposes no OpenMetrics endpoint, so
#   a job could only ever be `up == 0`.  That is M13's Ollama lesson and
#   standing note SN3 — a broken instrument is indistinguishable from a bad
#   result — and it is the same call containers/nextcloud.nix and karakeep.nix
#   made.  What it gets instead is `ContainerSystemdUnitFailed` for free: the
#   `clanarchy-container-units` collector walks `machinectl list` on a
#   one-minute timer, so any failed unit in here becomes a host-side metric.
#
# * A HOMEPAGE WIDGET.  A plain link tile ships instead.  The widget needs an
#   API token, and adding a prompt to the `homepage-tokens` generator does not
#   re-run it — clan treats a generator as satisfied once every *file* it
#   declares exists — so it would need `--regenerate`, which re-asks all six
#   existing prompts.  Not worth that for a dashboard number.
#
# * AN IMAP CONSUMPTION PATH and a laptop watch folder.  Both were offered and
#   both were declined.  The SANE/hplip scanner is on miralda and jens, so
#   modules/immich-upload.nix's quiescence-timer shape is the route if flatbed
#   scanning ever becomes a habit.
#
# * AN OFF-BOX BACKUP, because there is none anywhere in this fleet and this
#   file is not the place to invent one.  ZFS snapshots live on the same pool as
#   the data and `zdata/backup` is reserved and deliberately uncreated.  This
#   milestone makes that gap matter MORE, since scanned paper gets thrown away —
#   `exporter.enable` below is a mitigation and is not a fix.
##############################################################################
{
  config,
  pkgs,
  lib,
  ...
}: let
  ##############################################################################
  # Identity.
  ##############################################################################
  # ── NOT FROM THE 3000 BLOCK, AND THAT IS NOT AN OVERSIGHT ──────────────────
  #
  # `ids.uids.paperless` is 315, a well-known NixOS static id, and the nixpkgs
  # module assigns it unconditionally:
  #
  #     users = lib.optionalAttrs (cfg.user == defaultUser) {
  #       users.${cfg.user} = { uid = config.ids.uids.paperless; … };
  #
  # So pinning a 3000-block number on top of it is not a choice this file gets
  # to make — it is the `hass` = 286 option conflict, verbatim:
  #
  #     The option `containers.paperless.users.users.paperless.uid' has
  #     conflicting definition values: 315 / 3042
  #
  # It fails at EVALUATION, which is the good case.  The alternative — setting
  # `services.paperless.user` to something other than the default so the
  # module's own `users` block is skipped, then declaring the account by hand —
  # buys a 3000-block number and costs a hand-rolled user for no benefit.
  #
  # So 315 it is, recorded in machines/ernst/allocations.nix's out-of-block
  # sub-table beside `hass` 286, `postgres` 71 and M31's four mail daemons, with
  # the same sentence they carry: the 3000-block convention does not apply to it
  # and it must not be renumbered into the block.  NEXT FREE in the 3000 block
  # does not advance for it.
  #
  # It still lands on zdata unmapped like every other container id here, which
  # is why it is in that table at all.
  paperlessUid = 315;
  paperlessGid = 315;

  # Not ours to choose either: `ids.uids.postgres`.  Appears on
  # /srv/state/{immich,nextcloud,miniflux,paperless}/postgresql.
  postgresUid = 71;
  postgresGid = 71;

  # ── THE SHARED INGEST GROUP ────────────────────────────────────────────────
  #
  # A group-only allocation from the 3000 block, the way gid 3000 `media` is,
  # and the ONE id this milestone takes from there (M31 took 3041 for
  # `virtualMail`; NEXT FREE is now 3043).
  #
  # It exists because /srv/docs/inbox has TWO principals: Nextcloud (uid 3037)
  # writes a scan into it over WebDAV, and paperless (uid 315) consumes and
  # then UNLINKS it.  Neither is in the other's private group, so without a
  # third group shared between them paperless would be reading Nextcloud's
  # files on the `other` bits by luck — which is exactly the sentence
  # containers/cwa.nix:509-535 wrote about its own ingest directory.
  #
  # Declared in BOTH container configs, because each `containers.<n>.config` is
  # its own NixOS evaluation with no access to the host option tree.  That is
  # the same reason nextcloud.nix restates `mediaGid = 3000`.
  docsinGid = 3042;

  # The Nextcloud uid, restated here for the same reason, because this file
  # creates the directory that both of them use.
  nextcloudUid = 3037;

  ##############################################################################
  # Peers, ports and paths.
  ##############################################################################

  # The one VLAN-90 peer allowed to reach this service.  Every human client —
  # a browser, the Paperless Mobile app on either phone — arrives through it.
  # M5's backend-bypass hardening, mechanism (a).
  traefikAddr = "10.0.90.12";

  # ── THE SECOND PEER, AND IT IS NOT ON VLAN 90 ──────────────────────────────
  #
  # mneme is a HOST service and has to reach this container.  It cannot do that
  # over 10.0.90.32: the host's route to the services VLAN is `via 10.0.50.1`,
  # measured, so every call would hairpin out to the UDM-Pro and back.  M29b
  # hit this exact wall reaching SearXNG and the answer was a point-to-point
  # /128 leg — `web0` — so this is `web0`'s shape and not `ai*`'s.
  #
  # THE DIRECTION IS THE SECURITY PROPERTY.  The host end dials IN; nothing
  # accepts on the way back.  There is no `mkBridges` call and no host-side
  # `ip6tables` accept for `fdca:fe95::2` anywhere in this repository — ernst's
  # `nixos-fw` drops unmatched input, so a compromised paperless is exactly as
  # boxed in as it was.  The only accept is INSIDE the container, below, and it
  # names one source address.
  docVeth = "doc0";
  docHost = "fdca:fe95::1";
  docCont = "fdca:fe95::2";

  # Granian, the module's own server.  Not 80: unlike Nextcloud there is no
  # nginx in front of it inside the container, so this is the application port
  # and the module's default.
  paperlessPort = 28981;

  baseDomain = "goclan.org";
  hostName = "docs.${baseDomain}";

  # Authelia's portal as the OIDC issuer.  Restated rather than shared, as in
  # traefik.nix, authelia.nix and nextcloud.nix.
  autheliaIssuer = "https://auth.${baseDomain}";

  # ── TWO DATASETS, THE SAME SPLIT IMMICH AND NEXTCLOUD MAKE ─────────────────
  #
  # zdata/docs carries recordsize=1M: a scanned PDF is written whole and is
  # never partially rewritten in place, which is the access pattern that would
  # make 1M wrong.  recordsize is a MAXIMUM and not a quantum, so the small
  # files cost nothing there.
  #
  # The index, the classifier model and the logs do NOT go there — they are
  # small random writes and belong at /srv/state's 128K default.  That is why
  # `dataDir` and `mediaDir` are set apart rather than left at the module's
  # default, which nests media inside data.
  docsRoot = "/srv/docs";
  mediaDir = "${docsRoot}/media";
  exportDir = "${docsRoot}/export";
  stateRoot = "/srv/state/paperless";
  dataDir = "${stateRoot}/data";

  # ── THE INGEST DIRECTORY, AND WHY IT IS NOT UNDER /srv/docs ────────────────
  #
  # It MUST be outside `mediaDir`: the consumer walks its own directory and
  # deletes what it has taken, so pointed inside the archive it would
  # re-consume paperless's own output forever.  That part is obvious.
  #
  # WHAT IS NOT OBVIOUS is why it is on /srv/state rather than one directory
  # along at /srv/docs/inbox, which is where it started.  This directory is
  # bind-mounted into TWO containers — paperless consumes from it, Nextcloud
  # writes into it — and a bind mount whose host path does not exist is a
  # container that does not start.  On /srv/docs that would mean A MISSING
  # zdata/docs TAKES NEXTCLOUD DOWN WITH IT: the household's file sync, its
  # calendars and its contacts, stopped by a dataset belonging to a service it
  # has nothing to do with.
  #
  # That is precisely the coupling containers/arr/ refuses when it orders
  # only `before` on /srv/audiobooks — "Sonarr must not go down because an
  # unrelated library is missing" — and the answer here is the same in spirit:
  # the shared path lives where BOTH users already depend on it.  Nextcloud's
  # own `nextcloud-dirs` already requires `srv-state.mount`, so putting the
  # inbox under /srv/state adds no dependency it did not have.
  #
  # It costs nothing to put it here, because THIS IS A QUEUE AND NOT A LIBRARY.
  # Nothing lives in it longer than one `PAPERLESS_CONSUMER_POLLING` interval,
  # so /srv/docs's 1M recordsize would buy it nothing, and the archive — the
  # part that must be snapshotted and must be on 1M — is untouched by this.
  #
  # The one honest cost: /srv/state carries `exec=on`, because services there
  # drop and invoke helper scripts, where /srv/docs is `exec=off`.  Nothing
  # executes anything in here — paperless reads PDFs — but it is a weaker
  # property than the archive's and is stated rather than glossed.
  consumeDir = "${stateRoot}/inbox";

  ##############################################################################
  # Secrets staging.
  #
  # NOT a bind of /run/secrets itself: that path is a symlink to a
  # per-generation directory which is REPLACED on every deploy, so an nspawn
  # bind established at container start would keep exposing a deleted
  # generation.  containers/traefik.nix carries the long form.
  ##############################################################################
  secretsDir = "/run/paperless-secrets";
  adminPassFile = "${secretsDir}/admin-pass";
  mnemeTokenDst = "${secretsDir}/mneme-token";
  mnemeGoTokenDst = "${secretsDir}/mneme-go-token";

  # ── ONE EnvironmentFile, AND WHY IT IS NOT `settings` ──────────────────────
  #
  # Two of paperless's settings cannot go in `settings` below, because that
  # attrset is rendered into the Nix store:
  #
  #   PAPERLESS_SECRET_KEY                — Django's signing key.
  #   PAPERLESS_SOCIALACCOUNT_PROVIDERS   — embeds the OIDC client secret.
  #
  # Both are written by paperless-secrets.service into this file instead.
  #
  # ── THIS FILE HAS TWO READERS WITH DIFFERENT PARSERS, AND EVERY VALUE IN ──
  #    IT IS THEREFORE SINGLE-QUOTED
  #
  # An earlier version of this comment said systemd's `EnvironmentFile` keeps
  # quotes as part of the value and wrote the JSON bare.  THAT IS WRONG, and it
  # cost `paperless-provision` its first deploy (2026-10-05):
  #
  #     json.decoder.JSONDecodeError: Expecting property name enclosed in
  #     double quotes: line 1 column 2 (char 1)
  #
  # The confusing part is that the SERVICES were fine.  Two readers:
  #
  #   systemd `EnvironmentFile=`   paperless-web and friends.  Reads the file
  #                               itself; strips matching quotes.
  #   bash `source`               `paperless-manage`, which does
  #                               `set -o allexport; source <file>` — and
  #                               therefore applies BRACE EXPANSION and word
  #                               splitting to an unquoted value.
  #
  # Measured on ernst with a two-arm control, the only way to tell these apart:
  #
  #     bare   + bash source  ->  {openid_connect:{OAUTH_PKCE_ENABLED:true,…}}
  #     bare   + systemd      ->  {"openid_connect":{"OAUTH_PKCE_ENABLED":true,…}}
  #     quoted + bash source  ->  {"openid_connect":{"OAUTH_PKCE_ENABLED":true,…}}
  #     quoted + systemd      ->  {"openid_connect":{"OAUTH_PKCE_ENABLED":true,…}}
  #
  # So bash silently ate every double quote in the JSON, and only the one
  # consumer that goes through the wrapper noticed.  Single quotes satisfy both
  # readers, and they are safe here because the JSON contains double quotes
  # only.
  #
  # containers/homepage.nix:300-312 says NOT to quote, and that is not a
  # contradiction to reconcile — that file's values are read by homepage's own
  # Go template engine, not by systemd or by bash.  Check the reader, not the
  # convention.
  envFile = "${secretsDir}/env";

  adminGen = config.clan.core.vars.generators.paperless-admin;
  secretGen = config.clan.core.vars.generators.paperless-secret;
  mnemeGen = config.clan.core.vars.generators.paperless-mneme-token;
  mnemeGoGen = config.clan.core.vars.generators.paperless-mneme-go-token;

  # Declared in containers/authelia.nix beside the other relying parties — ONE
  # GENERATOR PER RELYING PARTY is that file's rule, and it is why this reaches
  # across rather than declaring its own.  Authelia takes the DIGEST; this
  # container takes the PLAINTEXT half of the same pair.
  oidcGen = config.clan.core.vars.generators.authelia-oidc-paperless;

  ##############################################################################
  # mneme's account, as a file rather than a heredoc.
  #
  # A `<<'PYEOF'` heredoc inside a Nix `''` string works only as long as the
  # indentation Nix strips happens to leave the terminator in column 0 — which
  # depends on the least-indented line ANYWHERE in that string.  Add one
  # shallower line later and the heredoc silently never terminates.  A store
  # file has no such coupling, and `paperless-manage shell` reads a script from
  # stdin, so this costs nothing.
  ##############################################################################
  provisionScript = pkgs.writeText "paperless-provision.py" ''
    # Provision mneme's accounts and their API tokens: view, plus metadata
    # corrections for `mneme`, never delete or upload.  Run by
    # paperless-provision.service, inside the container, as the paperless user.
    #
    # BOTH WRITES ARE UPSERTS, so this is idempotent across deploys by
    # construction rather than by a stamp file.  A stamp file would be worse
    # than nothing: it would claim the account exists after somebody deleted it
    # in the admin UI.
    from django.contrib.auth.models import Group, Permission, User
    from documents.models import Document, Workflow, WorkflowAction, WorkflowTrigger
    from guardian.shortcuts import assign_perm
    from paperless.models import ApplicationConfiguration
    from rest_framework.authtoken.models import Token

    TOKEN_FILE = "${mnemeTokenDst}"
    GO_TOKEN_FILE = "${mnemeGoTokenDst}"

    # FOUR VIEW PERMISSIONS, plus EDIT_PERMS below for `mneme` only.  An agent
    # with a tool is a thing that can be talked into something, so this is
    # scoped rather than convenient: no tool here can be talked into deleting
    # the household's records.
    PERMS = [
        "view_document",
        "view_tag",
        "view_correspondent",
        "view_documenttype",
    ]

    # Read from the staged file, not from argv.  nextcloud-provision has to put
    # its OIDC secret on a command line because `occ` offers no file form; this
    # one does not have to, so it does not — the token never appears in
    # /proc/<pid>/cmdline.
    with open(TOKEN_FILE) as fh:
        key = fh.read().strip()

    user, _ = User.objects.update_or_create(
        username="mneme",
        defaults={
            "is_active": True,
            "is_staff": False,
            "is_superuser": False,
            "first_name": "mneme",
            "last_name": "(agent, read-only)",
        },
    )

    # No usable password: this account exists to hold a token, so anything
    # arriving at the login form as `mneme` must fail.
    user.set_unusable_password()
    user.save()

    # mneme (lgo's and sgo's agents) may also CORRECT metadata: Hermes's
    # document_update (clan.nix `documents.write`).  Still no delete_* and no
    # add_document, so nothing can be removed or uploaded through this token.
    # mneme-go below keeps the four view permissions and nothing else.
    EDIT_PERMS = ["change_document", "add_correspondent"]
    user.user_permissions.set(Permission.objects.filter(codename__in=PERMS + EDIT_PERMS))

    # ── DELETE THEN CREATE, BECAUSE `key` IS THE PRIMARY KEY ──────────────
    #
    # This shipped as
    #
    #     Token.objects.update_or_create(user=user, defaults={"key": key})
    #
    # with a comment claiming it was "keyed on the USER, so re-running with a
    # rotated token replaces the key rather than colliding".  IT IS NOT.
    # rest_framework's Token has `key` as its PRIMARY KEY and `user` as a
    # OneToOneField, and Django cannot UPDATE a primary key — assigning a new
    # one and saving INSERTS a second row:
    #
    #     IntegrityError: duplicate key value violates unique constraint
    #     "authtoken_token_user_id_key"  DETAIL: Key (user_id)=(4) already exists.
    #
    # Measured 2026-10-06 at NRestarts=284: the unit had been failing since the
    # first token rotation, so the staged token never reached the database and
    # the API answered 401 to it.  Nothing a human uses was affected, which is
    # why it went unnoticed — the only client is the agent.
    #
    # Delete-then-create is how DRF tokens are rotated.  It is safe to run when
    # no token exists: `.delete()` on an empty queryset is a no-op.
    Token.objects.filter(user=user).delete()
    Token.objects.create(user=user, key=key)

    print(f"mneme: token set, {user.user_permissions.count()} permissions")

    # ── mneme-go, the family agent's account ──────────────────────────────
    #
    # The same four permissions and the same token handling, under its own name so its requests
    # are told apart in the logs. That alone does not narrow it: view_document sees every
    # unowned document. mneme-go is started with `--documents-tag Familie` and enforces the tag
    # itself, failing closed — the tag is created here (empty, matching nothing automatically),
    # and the household puts it on what the family agent may read.
    from documents.models import Tag

    with open(GO_TOKEN_FILE) as fh:
        go_key = fh.read().strip()
    go_user, _ = User.objects.update_or_create(
        username="mneme-go",
        defaults={
            "is_active": True,
            "is_staff": False,
            "is_superuser": False,
            "first_name": "mneme-go",
            "last_name": "(family agent, read-only)",
        },
    )
    go_user.set_unusable_password()
    go_user.save()
    go_user.user_permissions.set(Permission.objects.filter(codename__in=PERMS))
    Token.objects.filter(user=go_user).delete()
    Token.objects.create(user=go_user, key=go_key)
    Tag.objects.get_or_create(name="Familie", owner=None, defaults={"matching_algorithm": Tag.MATCH_NONE})
    print(f"mneme-go: token set, {go_user.user_permissions.count()} permissions")

    # ── THE GROUP EVERY HUMAN SIGN-IN LANDS IN ────────────────────────────
    #
    # django-allauth creates an account on first OIDC login
    # (SOCIALACCOUNT_AUTO_SIGNUP) with NO permissions at all, and paperless
    # then refuses even /api/ui_settings/.  What the person sees is
    #
    #     Error loading settings — 403 — You do not have permission to
    #     perform this action
    #
    # on a dashboard that otherwise rendered, which reads as a broken server
    # rather than as an empty permission set.  lgo hit it on the first real
    # login (2026-10-05).
    #
    # `PAPERLESS_SOCIAL_ACCOUNT_DEFAULT_GROUPS` names this group, so the fix
    # is automatic from the second account onward.  The group has to EXIST
    # before allauth can put anyone in it, which is why it is created here
    # rather than left to the admin UI.
    #
    # ── WHAT IT GRANTS, AND WHAT IT DELIBERATELY DOES NOT ─────────────────
    #
    # Every permission in the `documents` app and nothing else.  That is
    # view/add/change/delete on documents, tags, correspondents, document
    # types, storage paths, saved views, notes, custom fields, share links
    # and workflows — the archive treated as shared household property, which
    # is how Immich and Nextcloud already work here.
    #
    # NOT the `auth` app: no adding users, no changing group membership, no
    # granting anyone else access.  That stays with the two superusers.
    #
    # NOT `paperless_mail` either, and that is not an oversight — IMAP
    # consumption is deliberately not configured (see this file's header), so
    # those twelve permissions would configure a feature that is off.
    #
    # ── WHO THIS LETS IN, STATED RATHER THAN IMPLIED ──────────────────────
    #
    # `docs` is an `appApiHosts` name, so Authelia has no `access_control`
    # rule for it; what gates the OIDC client is its own `two_factor` policy.
    # So ANY Authelia identity that passes 2FA signs up and lands here —
    # including `go`, the couch account that autologins on the television
    # without a password.  That was raised as a decision rather than slid
    # past, and lgo chose full access on 2026-10-05: this is a two-person
    # household archive, and the alternative was a permission grant by hand
    # after every first login.
    #
    # If that ever stops being true, the narrower shape is this same group
    # with `delete_*` filtered out, NOT removing the default group — an
    # account with no permissions is the 403 above, not a safe default.
    # ── THE DATABASE OVERRIDES THE ENVIRONMENT, AND IT DOES IT SILENTLY ───
    #
    # paperless keeps an `ApplicationConfiguration` row that WINS over every
    # PAPERLESS_* variable it shadows.  Opening Settings in the browser and
    # pressing Save writes EVERY form field into that row, so a value this
    # repo declares stops applying the moment somebody looks at the settings
    # page — with nothing anywhere saying so.
    #
    # MEASURED on the first real scan (2026-10-05).  `PAPERLESS_OCR_LANGUAGE`
    # was `deu+eng` in the unit environment and the row held `deu,eng`, which
    # is not a tesseract language spec at all:
    #
    #     MissingDependencyError: OCR engine does not have language data for
    #     the following requested languages:  deu,eng
    #
    # The error blames missing language data, so the obvious reading is that
    # the package lacks German — and it does not.  The nixpkgs module derives
    # tesseract's `enableLanguages` from this very setting by splitting on
    # `+`, so the engine had `deu`, `eng`, `equ` and `osd`; what it was asked
    # for was one language whose name contained a comma.  The same row also
    # held `mode = redo`, quietly overriding `PAPERLESS_OCR_MODE = skip`.
    #
    # ── SO NIX OWNS EXACTLY WHAT NIX DECLARES, AND NOTHING ELSE ───────────
    #
    # These two fields are reset to NULL on every provision, which makes the
    # environment authoritative for them again — Open WebUI's
    # `ENABLE_PERSISTENT_CONFIG = False` applied to the two settings that have
    # a declaration to defend.
    #
    # THE REST OF THE ROW IS LEFT ALONE ON PURPOSE.  `deskew`, `rotate_pages`,
    # `unpaper_clean`, `output_type` and the barcode switches are scanner
    # preferences this repo does not declare, so they stay runtime state and
    # the UI keeps them.  Blanket-nulling the row would be this file deciding
    # things it never had an opinion about.
    #
    # THE COST, STATED: changing OCR language or mode in the web UI now lasts
    # until the next deploy and then reverts.  Change them here instead.  That
    # is the same trade every declarative setting in this fleet makes, and it
    # is strictly better than the alternative it replaces — a declared value
    # that silently does nothing, which is SN3's "broken instrument" in
    # configuration form.
    NIX_OWNED_OCR_FIELDS = ["language", "mode"]

    for cfg in ApplicationConfiguration.objects.all():
        stale = {f: getattr(cfg, f) for f in NIX_OWNED_OCR_FIELDS if getattr(cfg, f) is not None}
        if stale:
            for f in NIX_OWNED_OCR_FIELDS:
                setattr(cfg, f, None)
            cfg.save()
            print(f"ocr config: cleared UI overrides {stale}, environment now authoritative")

    HOUSEHOLD_GROUP = "household"

    group, created = Group.objects.get_or_create(name=HOUSEHOLD_GROUP)
    group.permissions.set(
        Permission.objects.filter(content_type__app_label="documents")
    )
    print(
        f"{HOUSEHOLD_GROUP}: {'created' if created else 'updated'}, "
        f"{group.permissions.count()} permissions"
    )

    # ── AND THE OBJECT-LEVEL HALF, WHICH IS A SEPARATE SYSTEM ─────────────
    #
    # The group above grants MODEL permissions — "may view documents in
    # general".  Paperless ALSO enforces OBJECT permissions through
    # django-guardian, and a document carries an `owner`: whoever uploaded it
    # through the web UI.  A document with an owner is invisible to everyone
    # else, model permission or not.
    #
    # MEASURED 2026-10-06, and it is why the agent could answer about one
    # document and not the others:
    #
    #   id 1  owner None  (arrived via the Scan Inbox)  -> mneme sees it
    #   id 2  owner lgo   (uploaded in the web UI)      -> invisible
    #   id 3  owner lgo   (uploaded in the web UI)      -> invisible
    #
    # That failure is worse than "no results", because it is INCONSISTENT: the
    # agent answers confidently about part of the archive and claims ignorance
    # about the rest, with nothing to tell the household which is which.
    #
    # There was no `PAPERLESS_DEFAULT_PERMISSIONS_*` at 2.20.15 — checked in
    # settings.py; it does not exist.  What paperless offers instead is a
    # WORKFLOW, which is a database object, so it is provisioned here for the
    # same reason the group is.
    #
    # TRIGGER IS "Document Added", NOT "Consumption Started", because it fires
    # for BOTH doors: the consumption directory and a web-UI upload.
    # Consumption Started runs before the document exists and would miss every
    # upload.
    AGENTS_GROUP = "agents"

    # A group with NO model permissions, and that is the whole reason it exists
    # separately from `household`.  Django unions a user's own permissions with
    # those of every group it belongs to, so putting mneme in `household` would
    # hand it `delete_document` — the one thing the agents' account is built
    # not to have.  This group carries object-level view and, for the documents
    # someone owns, object-level change (mneme's model-level change_document
    # reaches the unowned ones only).  mneme-go is not in it.
    agents, _ = Group.objects.get_or_create(name=AGENTS_GROUP)
    agents.permissions.clear()
    user.groups.set([agents])

    # Triggers and actions are looked up THROUGH their workflow, never by type
    # alone: the AI workflow below has its own Document Added trigger, and a
    # bare get_or_create(type=DOCUMENT_ADDED) would then hit two rows and raise.
    def ensure_workflow(name, order, trigger_types, action_type):
        workflow, created = Workflow.objects.get_or_create(
            name=name,
            defaults={"order": order, "enabled": True},
        )
        workflow.order = order
        workflow.enabled = True
        workflow.save()
        triggers = []
        for t in trigger_types:
            trig = workflow.triggers.filter(type=t).first()
            if trig is None:
                trig = WorkflowTrigger.objects.create(type=t)
            triggers.append(trig)
        workflow.triggers.set(triggers)
        act = workflow.actions.filter(type=action_type).first()
        if act is None:
            act = WorkflowAction.objects.create(type=action_type)
        workflow.actions.set([act])
        return workflow, act, created

    workflow, action, wf_created = ensure_workflow(
        "Share with the household",
        0,
        [WorkflowTrigger.WorkflowTriggerType.DOCUMENT_ADDED],
        WorkflowAction.WorkflowActionType.ASSIGNMENT,
    )
    action.assign_view_groups.set([group, agents])
    action.assign_change_groups.set([agents])
    action.save()
    print(
        f"workflow: {'created' if wf_created else 'updated'}, "
        f"view for {sorted(g.name for g in action.assign_view_groups.all())}"
    )

    # ── BACKFILL, because a workflow only fires on NEW documents ──────────
    #
    # Without this, everything added before this unit first ran stays
    # invisible and the inconsistency above survives the fix.  Idempotent:
    # guardian's assign_perm is a no-op when the permission already exists.
    backfilled = 0
    for doc in Document.objects.all():
        for grp in (group, agents):
            assign_perm("view_document", grp, doc)
        assign_perm("change_document", agents, doc)
        backfilled += 1
    print(f"backfill: view granted on {backfilled} existing document(s)")

    # ── SORT WITH THE LOCAL MODEL (see "THE ARCHIVE SORTS ITSELF" above) ──
    #
    # overwrite: a new document's title is its filename (`scan_2026_…`) and its
    # date the upload day, so without it the action would leave both alone.
    # The Manual trigger is the re-run handle: select documents in the UI (or
    # bulk_edit `run_workflow`) to sort them again.
    #
    # THREE ACTIONS, ONE MODEL CALL EACH, because `create_missing` is one flag
    # for every field.  Measured on the trial run (2026-12-23, 5 documents):
    # with it on, the model invented 3–5 new tags per document (AWO,
    # Essensgeld, Kita, Psychiatrie, "Behörden & Ämter" next to the existing
    # "Behörden & Amt"), which across 470 documents is a tag list nobody can
    # use.  So:
    #   1. title, correspondent, date — may CREATE a correspondent, which is
    #      right: a new sender is a new correspondent.
    #   2. document type — may NOT create.  The first full run made 67 types
    #      for 470 documents; they were merged by hand to a short list, and a
    #      new type is created by hand.
    #   3. tags — may NOT create; a suggestion only lands when it matches an
    #      existing tag (difflib ratio >= 0.8, paperless_ai/matching.py).  The
    #      vocabulary is grown by hand, by creating the tag.
    # Each action is its own Celery task.  They do not clobber each other:
    # the first saves with update_fields, the second only adds to the m2m.
    #
    # Declared whole on every run, Nextcloud's aiServices rule: an edit in the
    # workflow editor is put back on the next deploy.
    ai_wf, _, ai_created = ensure_workflow(
        "Sort with the local model",
        10,
        [
            WorkflowTrigger.WorkflowTriggerType.DOCUMENT_ADDED,
            WorkflowTrigger.WorkflowTriggerType.MANUAL,
        ],
        WorkflowAction.WorkflowActionType.APPLY_AI_SUGGESTIONS,
    )
    # ── THE TAXONOMY IS UNOWNED, OR THE MODEL CANNOT SEE IT ──────────────
    #
    # The action runs as the DOCUMENT's owner, and 430 of 470 documents have
    # none, so it matches only against unowned tags, correspondents and types
    # (paperless_ai/matching.py: permitted_object_ids with user None).  On
    # 2026-12-23 51 of 61 tags were owned by lgo (created in the UI), and the
    # trial created an unowned second "Gesundheit" beside lgo's.  The archive
    # is household property (the `household` group above), so the labels are
    # too.  Re-asserted every deploy; a tag created in the UI between deploys
    # is invisible to the model until the next one.
    from documents.models import Correspondent, DocumentType, StoragePath, Tag
    for model in (Tag, Correspondent, DocumentType, StoragePath):
        n = model.objects.exclude(owner=None).update(owner=None)
        print(f"{model.__name__}: {n} made unowned")

    # And the old scikit-learn auto-matching is OFF: it tagged recipes
    # "Käufe & Produkte" and flight tickets "Anleitung", runs before the
    # workflow, and the model only ever ADDS tags, so its guesses stayed.
    # A tag created in the UI defaults to Auto; this puts it back to None.
    for model in (Tag, Correspondent, DocumentType):
        n = model.objects.exclude(matching_algorithm=model.MATCH_NONE).update(
            matching_algorithm=model.MATCH_NONE
        )
        print(f"{model.__name__}: auto-matching turned off on {n}")

    F = WorkflowAction.AISuggestionField
    ai_specs = [
        ([F.TITLE, F.CORRESPONDENT, F.CREATED], True),
        ([F.DOCUMENT_TYPE], False),
        ([F.TAGS], False),
    ]
    ai_actions = list(
        ai_wf.actions.filter(
            type=WorkflowAction.WorkflowActionType.APPLY_AI_SUGGESTIONS,
        ).order_by("order", "id")
    )
    while len(ai_actions) < len(ai_specs):
        ai_actions.append(
            WorkflowAction.objects.create(
                type=WorkflowAction.WorkflowActionType.APPLY_AI_SUGGESTIONS,
            )
        )
    for i, (act, (fields, create)) in enumerate(zip(ai_actions, ai_specs)):
        act.order = i
        act.ai_suggestion_fields = fields
        act.ai_overwrite_existing = True
        act.ai_create_missing = create
        act.save()
    ai_wf.actions.set(ai_actions[: len(ai_specs)])
    print(f"workflow 'Sort with the local model': {'created' if ai_created else 'updated'}")
  '';
in {
  ##############################################################################
  # Host side — the datasets, the directories, the secrets and the veth.
  ##############################################################################

  # ── THE SHARED INBOX GETS ITS OWN UNIT, AND THE SPLIT IS THE WHOLE POINT ───
  #
  # This directory is bind-mounted into TWO containers, so its guard must carry
  # only the dependencies BOTH of them have.  `paperless-dirs` above requires
  # `srv-docs.mount`; if Nextcloud were ordered against that unit, a missing
  # zdata/docs would stop the household's file sync, calendars and contacts
  # along with an unrelated document archive.  This unit requires
  # `srv-state.mount` and nothing else — which `nextcloud-dirs` already
  # requires — so it adds Nextcloud no dependency it did not already have.
  #
  # One directory, one declaring unit: the alternative, creating it from both
  # containers' own dirs units, is two declarations for one path and therefore
  # the M3 defect even when the two agree today.
  systemd.services.paperless-inbox = {
    description = "Create the shared scan-ingest directory for paperless and Nextcloud";
    wantedBy = ["multi-user.target"];
    after = ["srv-state.mount"];
    requires = ["srv-state.mount"];
    before = ["container@paperless.service" "container@nextcloud.service"];
    requiredBy = ["container@paperless.service" "container@nextcloud.service"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    path = [pkgs.util-linux pkgs.coreutils];
    script = ''
      set -eu

      # Same parent check as paperless-dirs, and for the same reason: a scan
      # queued onto zroot is a scan that disappears at the next boot, after the
      # phone reported the upload as a success.
      ssrc=$(findmnt --noheadings --output SOURCE --target /srv/state || true)
      if [ "$ssrc" != "zdata/state" ]; then
        echo "paperless-inbox: /srv/state is not zdata/state (found '$ssrc')." >&2
        echo "  Refusing to create the scan inbox on zroot." >&2
        exit 1
      fi

      install -d -o ${toString paperlessUid} -g ${toString paperlessGid} -m 0700 ${stateRoot}

      # ── EVERY BIT OF THIS MODE IS LOAD-BEARING ────────────────────────────
      #
      #   owner  315   paperless, which CONSUMES AND UNLINKS.  Unlinking needs
      #                write on the DIRECTORY, not on the file, which is what
      #                owning it provides.
      #   group  3042  docsin, which Nextcloud's uid is a member of, so the
      #                WebDAV write lands here at all.
      #   2770         setgid, so a file written by Nextcloud keeps group
      #                `docsin` instead of group `nextcloud` — otherwise
      #                paperless, in neither group, would be reading it on the
      #                `other` bits by luck.  cwa.nix:509-535, verbatim.
      #
      # ── THIS LINE IS AN OPENING BID AND NOT THE LAST WORD.  MEASURED. ─────
      #
      # An earlier version of this comment said `services.paperless` declares
      # no tmpfiles rule for a consumption directory it did not create.  THAT
      # WAS WRONG, and the first deploy (2026-10-05) proved it: the directory
      # came out `drwxrws--- 315:315` and Nextcloud's uid could not write to
      # it, so the second ingest door was dead while every unit read active.
      #
      # The module ships (paperless.nix:461-472):
      #
      #     defaultRule = { user = cfg.user; group = <cfg.user's group>; };
      #     "<cfg.consumptionDir>".d = defaultRule;
      #
      # (angle brackets rather than Nix interpolation syntax on purpose, and
      # the attribute name spelled out rather than quoted: this comment lives
      # inside a Nix indented-string literal, so a literal dollar-brace gets
      # interpolated and a doubled apostrophe ENDS THE STRING.  Both were
      # tried here, in that order.  A shell comment is not a comment to Nix.)
      #
      # `defaultRule` carries NO mode, which is exactly why the symptom was
      # confusing: systemd-tmpfiles left 2770 alone and changed only the
      # group, so the setgid bit survived and pointed at the wrong group.
      #
      # It runs INSIDE the container, through the bind, on every start — the
      # Immich `StateDirectoryMode` finding and nextcloud.nix's 0700-becomes-
      # 0750 finding in a third costume.  Upstream re-asserts after we set
      # ours, and upstream wins.
      #
      # So this line still has to exist, because the bind mount needs the path
      # to be there before EITHER container starts — and the in-container rule
      # is amended to agree with it rather than fought (see the
      # `systemd.tmpfiles.settings` override in the container config below).
      # The two declarations are kept deliberately identical; that is the M3
      # defect's shape, and the reason it is accepted here is that neither one
      # can be removed.
      #
      # containers/cwa.nix needs a whole `cwa-ingest-perms` unit to re-apply
      # this after every container start.  THIS FILE STILL DOES NOT, and the
      # difference is real: that unit exists because the path is bound into an
      # OPAQUE PODMAN IMAGE with no declarative handle on its tmpfiles. Here
      # there is one, so the fix is a two-line override rather than a polling
      # health-check loop.
      install -d -o ${toString paperlessUid} -g ${toString docsinGid} -m 2770 ${consumeDir}
    '';
  };

  # ── Stage the secrets where the container can see them ────────────────────
  #
  # ROTATING ANY OF THEM needs a restart, not just a deploy: this unit's script
  # embeds the sops PATH and not the contents, so systemd sees an unchanged unit
  # and does not re-run it.  Every generator therefore carries `restartUnits`.
  # By hand it is:
  #     systemctl restart paperless-secrets container@paperless
  systemd.services.paperless-secrets = {
    description = "Stage Paperless's secret key, admin password, OIDC secret and the agents' tokens";
    after = ["local-fs.target"];
    before = ["container@paperless.service"];
    requiredBy = ["container@paperless.service"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    path = [pkgs.coreutils];
    script = ''
      set -euo pipefail

      # 0711: traversable by anyone, listable by nobody.  The files inside are
      # read by the PAPERLESS uid, unprivileged, so it must be able to walk in;
      # 0700 root:root here produces EACCES with a message that names the file
      # rather than the directory.  See PR #84, which shipped that inversion
      # once.
      install -d -m 0711 -o root -g root ${secretsDir}

      install -m 0400 -o ${toString paperlessUid} -g ${toString paperlessGid} \
        ${adminGen.files."admin-pass".path} ${adminPassFile}

      install -m 0400 -o ${toString paperlessUid} -g ${toString paperlessGid} \
        ${mnemeGen.files."token".path} ${mnemeTokenDst}

      install -m 0400 -o ${toString paperlessUid} -g ${toString paperlessGid} \
        ${mnemeGoGen.files."token".path} ${mnemeGoTokenDst}

      # ── The EnvironmentFile ───────────────────────────────────────────────
      #
      # Written under a tightened umask rather than chmod'ed afterwards: a
      # chmod leaves a window in which the file exists world-readable, which is
      # the finding machines/ernst/photo-import.sh records about its own
      # credential file.
      (
        umask 077
        {
          printf "PAPERLESS_SECRET_KEY='%s'\n" "$(cat ${secretGen.files."secret-key".path})"

          # ── OIDC, as ONE single-quoted JSON line ──────────────────────────
          #
          # `openid_connect` with an explicit `redirect_uri`, because
          # django-allauth otherwise derives one from the request it sees — and
          # what it sees is Traefik's plain-HTTP forward to 10.0.90.32, not
          # https://docs.goclan.org.  That is the same class of failure
          # `overwriteprotocol` fixes for Nextcloud, and it fails CLOSED at
          # Authelia as `invalid_redirect_uri`.
          #
          # SINGLE QUOTES, and the let block above has the measurement: bash's
          # `source` in the `paperless-manage` wrapper brace-expands an
          # unquoted value and silently eats every double quote in the JSON,
          # while systemd's EnvironmentFile reader strips the single quotes and
          # is happy either way.  Safe because the JSON contains no apostrophe.
          printf "PAPERLESS_SOCIALACCOUNT_PROVIDERS='%s'\n" \
            "{\"openid_connect\":{\"OAUTH_PKCE_ENABLED\":true,\"APPS\":[{\"provider_id\":\"authelia\",\"name\":\"Authelia\",\"client_id\":\"paperless\",\"secret\":\"$(cat ${oidcGen.files."paperless-client-secret".path})\",\"settings\":{\"server_url\":\"${autheliaIssuer}\",\"redirect_uri\":\"https://${hostName}/accounts/oidc/authelia/login/callback/\"}}]}}"
        } > ${envFile}
      )

      chown ${toString paperlessUid}:${toString paperlessGid} ${envFile}
    '';
  };

  ##############################################################################
  # Generators.  ALL THREE ARE GENERATED AND NONE IS PROMPTED.
  #
  # Standing note SN5 is the reason and it is not a style preference: `clan
  # machines update` runs generators for EVERY machine in the fleet, so one
  # pending prompt blocks every deploy — and a prompt left BLANK stores nothing,
  # makes `files.<n>.path` evaluate to the literal `/no-such-path`, kills any
  # consumer running under `set -eu`, and re-prompts on every later deploy,
  # which is fatal without a TTY.  That sequence took RomM down on 2026-09-07.
  ##############################################################################

  # Django's signing key.  2.x REQUIRES it and the 26.05 module does not
  # generate one — the runtime-generated `paperless-secret-key.service` is an
  # addition the v3 module carries, and ernst is not on that module.  Without
  # this the container runs on upstream's published default key, which is
  # equivalent to having none.
  clan.core.vars.generators.paperless-secret = {
    files."secret-key".secret = true;
    files."secret-key".restartUnits = [
      "paperless-secrets.service"
      "container@paperless.service"
    ];
    runtimeInputs = [pkgs.coreutils pkgs.openssl];
    script = ''
      openssl rand -base64 64 | tr -d '\n=+/' | cut -c1-64 > "$out/secret-key"
    '';
  };

  # The local superuser, and the RECOVERY PATH — the login that still works
  # when Authelia, the client registration or Traefik is what is broken.  Read
  # it when it is needed:
  #
  #     clan vars get ernst paperless-admin/admin-pass
  #
  # Generated and not prompted precisely BECAUSE it is the recovery path: it
  # should be long and it should not be memorable.  `tr -d '=+/'` because this
  # gets typed into a login form and pasted into shell one-liners, where the
  # base64 punctuation buys nothing and costs quoting mistakes.
  clan.core.vars.generators.paperless-admin = {
    files."admin-pass".secret = true;
    files."admin-pass".restartUnits = [
      "paperless-secrets.service"
      "container@paperless.service"
    ];
    runtimeInputs = [pkgs.coreutils pkgs.openssl];
    script = ''
      openssl rand -base64 48 | tr -d '\n=+/' | cut -c1-48 > "$out/admin-pass"
    '';
  };

  # ── mneme's API token ──────────────────────────────────────────────────────
  #
  # Consumed by M32b.  It is generated HERE rather than read out of paperless
  # after the fact, because the alternative is a prompt — and a DRF token is
  # exactly the kind of runtime credential that would otherwise have to be
  # copied out of a UI by hand and pasted into a prompt that then blocks the
  # fleet.  `paperless-provision` below writes this value INTO the database, so
  # the generator is the source of truth in both directions.
  #
  # 40 lowercase hex characters, which is the shape rest_framework's
  # `Token.generate_key` produces (`binascii.hexlify(os.urandom(20))`).  It is
  # not validated anywhere, but matching the shape means a token in a log looks
  # like what it is.
  clan.core.vars.generators.paperless-mneme-token = {
    files."token".secret = true;

    # ── THE ONE CONSUMER IS A HOST SERVICE, SO IT NEEDS THE OWNER ─────────
    #
    # Every other secret in this file is read by a CONTAINER, and gets there
    # through `paperless-secrets.service`, which `install -m 0400 -o 315`s a
    # copy into /run/paperless-secrets.  This one is different: mneme runs on
    # the HOST and reads /run/secrets directly, so there is no staging unit to
    # set the mode and sops-nix's default of 0400 root:root applies.
    #
    # MEASURED 2026-10-06.  Without this line the daemon logs
    #
    #   ERROR mneme could not read secret /run/secrets/vars/paperless-mneme-token/token:
    #         [Errno 13] Permission denied
    #
    # at startup and then answers every search with the 401 message, because an
    # empty token is still a token as far as the HTTP call is concerned.  The
    # household sees "the document archive is unavailable" and the cause is two
    # layers away.
    #
    # `owner` rather than a `group`: there is exactly one reader and it has its
    # own uid (3039, allocated by M29b).  A group would be a second way to
    # reach the same file for no additional consumer.
    files."token".owner = "mneme";

    files."token".restartUnits = [
      "paperless-secrets.service"
      "container@paperless.service"
      # mneme is a HOST service and reads this file directly, so rotating the
      # token has to bounce it too.  Harmless while M32b is unbuilt — a
      # restartUnit naming a unit that does not exist yet is not an error.
      "mneme.service"
    ];
    runtimeInputs = [pkgs.coreutils pkgs.openssl];
    script = ''
      openssl rand -hex 20 | tr -d '\n' > "$out/token"
    '';
  };

  # The family agent's token, the same shape. mneme-go reads it as a systemd credential (as
  # root), so it needs no owner.
  clan.core.vars.generators.paperless-mneme-go-token = {
    files."token".secret = true;
    files."token".restartUnits = [
      "paperless-secrets.service"
      "container@paperless.service"
      "mneme-go.service"
    ];
    runtimeInputs = [pkgs.coreutils pkgs.openssl];
    script = ''
      openssl rand -hex 20 | tr -d '\n' > "$out/token"
    '';
  };

  # The generated dirs unit knows about the two MOUNTS it guards; the shared
  # inbox is a unit, not a mount, and `paperless-dirs` must still follow it
  # because it writes into ${stateRoot}, which that unit creates. Merged onto
  # the module's definition rather than forking it.
  systemd.services.paperless-dirs = {
    after = ["paperless-inbox.service"];
    requires = ["paperless-inbox.service"];
  };

  ##############################################################################
  # The container.
  ##############################################################################
  #
  # modules/containers/nspawn.nix generates the dirs unit (with both mount
  # guards), the host-side veth network, the VLAN backstop, the `doc0` leg, the
  # container preamble, the in-container networking and the firewall. Its
  # header carries the rationale that used to be restated here: no tmpfiles
  # rules for a path a container binds, and no host-side network for a ULA leg.
  #
  # TWO UNITS STAY HAND-WRITTEN, each for its own reason:
  #
  #   `paperless-inbox` — one directory bound into TWO containers, so it is
  #   ordered against only the dependencies both share (see its own header).
  #
  #   `paperless-secrets` — it stages two whole FILES plus an env file holding
  #   a JSON blob, where the module's `secrets` option writes `KEY=value`.
  clanarchy.containers.paperless = {
    enable = true;
    mac = "02:00:00:90:00:18";

    # NO uid/gid PIN HERE, DELIBERATELY. `services.paperless` assigns
    # `config.ids.uids.paperless` (315) unconditionally, so a second definition
    # is an eval conflict rather than a pin — the `hass`=286 shape. See the let
    # block. It is also why 315 does not come from ernst's 3000 block.

    # Pins the PostgreSQL major through `services.postgresql.package`'s
    # stateVersion-derived default — the thing that must not move under a
    # running database.
    stateVersion = "26.05";

    # The document archive is its own dataset, checked by source AND fstype.
    extraGuardedMounts = [
      {
        path = docsRoot;
        source = "zdata/docs";
        fstype = "zfs";
      }
    ];

    # ── ONE PATH IS THE EXCEPTION AND IT IS UPSTREAM'S, NOT OURS ─────────────
    #
    # `services.paperless` ships `d '${exportDir}' - paperless paperless - -`,
    # which runs INSIDE the container against the inode created here, so
    # exportDir settles at tmpfiles' default 0755 rather than the 0700 below.
    # It is not forced back: competing with a rule the module already declares
    # IS the M3 defect, and the mode is not an exposure. docsRoot itself is
    # 0700, owned by 315, and is NOT bound into the container — only its
    # children are — so nothing in there can re-mode it, and `go`, the couch
    # account that autologins without a password, cannot traverse it at all.
    # If docsRoot is ever bound in whole, re-read this rather than trusting it.
    stateDirs = [
      {
        path = docsRoot;
        owner = paperlessUid;
        group = paperlessGid;
      }
      {
        path = mediaDir;
        owner = paperlessUid;
        group = paperlessGid;
      }
      {
        path = exportDir;
        owner = paperlessUid;
        group = paperlessGid;
      }
      {
        path = dataDir;
        owner = paperlessUid;
        group = paperlessGid;
      }
      # PostgreSQL's own upstream-static id.
      {
        path = "${stateRoot}/postgresql";
        owner = postgresUid;
        group = postgresGid;
      }
    ];

    # mneme's leg, pointing INWARD: M32b gives the agent `document_search`.
    ula = [
      {
        veth = docVeth;
        hostAddress6 = docHost;
        localAddress6 = docCont;
      }
    ];

    bindMounts = {
      "${mediaDir}" = {
        hostPath = mediaDir;
        isReadOnly = false;
      };
      "${consumeDir}" = {
        hostPath = consumeDir;
        isReadOnly = false;
      };
      "${exportDir}" = {
        hostPath = exportDir;
        isReadOnly = false;
      };
      "${dataDir}" = {
        hostPath = dataDir;
        isReadOnly = false;
      };
      "/var/lib/postgresql" = {
        hostPath = "${stateRoot}/postgresql";
        isReadOnly = false;
      };
      # Staged by the hand-written secrets unit above.
      "${secretsDir}" = {
        hostPath = secretsDir;
        isReadOnly = true;
      };
    };

    allowFrom = [
      # Every human client arrives through the proxy, over v4.
      {
        peer = traefikAddr;
        port = paperlessPort;
      }
      # mneme on doc0, over v6 — the only thing that reaches this service
      # without going through Traefik. The family is inferred from the colon.
      {
        peer = docHost;
        port = paperlessPort;
      }
    ];

    config = {
      config,
      pkgs,
      lib,
      ...
    }: {
      ##########################################################################
      # The service.
      ##########################################################################
      services.paperless = {
        enable = true;

        # ── ONE LINE OF UPSTREAM'S PROMPT, PATCHED ───────────────────────────
        #
        # classification.j2 asks for the party the document is "from, or was
        # sent to".  In a household archive that is nearly always the family:
        # after the first full run (2026-12-23) "Lutz Go" was the correspondent
        # of 79 documents, mostly invoices and letters ADDRESSED to him, and
        # generic stand-ins (Arztpraxis 27, Schule, Applicant) filled the rest.
        # The templates are package data (jinja2 PackageLoader), so the fix is
        # a patch.  `--replace-fail` breaks the build when upstream rewords the
        # line, which is when this needs looking at again.
        #
        # doInstallCheck off: the check is the whole paperless test suite, and
        # the change is one line of prompt text.  The frontend is a passthru
        # derivation and is not rebuilt.
        #
        # And paperless-ai-full-vocabulary.patch: upstream shows the model only
        # the tags and types that up to 10 SIMILAR documents carry.  With the
        # archive's old tags stripped (2026-12-23) half the documents came back
        # untagged — the model never saw the list, invented names, and the tag
        # action may not create.  The patch offers the whole (short, curated)
        # tag and type lists, neighbours' choices still ranked first.
        package = pkgs.paperless-ngx.overrideAttrs (old: {
          patches = (old.patches or []) ++ [./paperless-ai-full-vocabulary.patch];
          postPatch =
            (old.postPatch or "")
            + ''
              substituteInPlace src/paperless_ai/prompts/classification.j2 \
                --replace-fail \
                  '- correspondents: the person, institution or company the document is from, or was sent to' \
                  '- correspondents: the institution, company or person that SENT or ISSUED the document (letterhead, sender, issuer). Never the household member it is addressed to: the Go family receives almost everything in this archive, so name a family member only for something they wrote themselves, such as their own e-mail or CV. Leave it empty rather than use a generic word such as Arztpraxis, Schule or Applicant.'
            '';
          doInstallCheck = false;
        });

        # ── `::` AND NOT `0.0.0.0`, AND THE DIFFERENCE IS A REAL BUG ────────
        #
        # This becomes GRANIAN_HOST.  Traefik arrives over IPv4 on eth0 and
        # mneme arrives over IPv6 on `doc0`, so a `0.0.0.0` bind would serve
        # the browser and give the agent ECONNREFUSED on a leg that looks
        # correctly configured from both ends — the `ai0` class of failure,
        # where the socket is up and the only symptom is silence.
        #
        # MEASURED, not reasoned, against the granian 2.7.4 in this very pin
        # (`granian --interface asgi --host :: --port 28991`):
        #
        #     ss -ltn          ->  LISTEN  *:28991  *:*
        #     curl 127.0.0.1   ->  HTTP 200
        #     curl [::1]       ->  HTTP 200
        #
        # So one listener covers both families: granian does not set
        # IPV6_V6ONLY, and `net.ipv6.bindv6only` is 0 on Linux with NixOS not
        # changing it.  If a future granian starts setting V6ONLY the symptom
        # is Traefik getting a 502 while mneme keeps working, and the fix is
        # two listeners rather than one.
        address = "::";
        port = paperlessPort;

        inherit dataDir mediaDir;
        consumptionDir = consumeDir;

        # Local PostgreSQL over the unix socket.
        #
        # THIS FILE THEREFORE DECLARES NO DATABASE PASSWORD, the same call
        # containers/immich.nix and nextcloud.nix make: socket connections use
        # peer authentication, and a credential that is never checked is a
        # credential that should not exist.
        database.createLocally = true;

        # ── OFFICE FILES, which is one of the three requirements ───────────
        #
        # Brings up Tika (content extraction) and Gotenberg (LibreOffice ->
        # PDF), both of which the module wires by their own endpoint options.
        # NEITHER TAKES A uid AND NEITHER IS EXPOSED: `services.tika` defaults
        # to listenAddress 127.0.0.1 and `services.gotenberg` to bindIP
        # 127.0.0.1, both inside this container, and both run `DynamicUser`
        # with nothing on zdata — reason (c) in networking.nix's "takes no uid"
        # list.  It costs a Chromium and a LibreOffice in the closure.
        configureTika = true;

        passwordFile = adminPassFile;
        environmentFile = envFile;

        # ── The exporter, which is the only non-ZFS protection here ─────────
        #
        # Writes the originals plus a metadata JSON that restores WITHOUT
        # paperless, which is what distinguishes it from a snapshot of the
        # database.
        #
        # ⚠ IT STOPS THE PAPERLESS SERVICES WHILE IT RUNS (the unit lists them
        # in `Conflicts`), so the hour is chosen rather than defaulted: 02:30
        # is after the household is asleep and clear of the 01:30 default,
        # which exists to collide with nothing in particular.
        exporter = {
          enable = true;
          directory = exportDir;
          onCalendar = "02:30:00";
        };

        settings = {
          # ALLOWED_HOSTS and CSRF_TRUSTED_ORIGINS are both derived from this.
          # Without it the login POST is refused as a CSRF failure, which
          # presents as a form that silently does nothing.
          PAPERLESS_URL = "https://${hostName}";
          # mneme searches over the doc0 leg with the leg address as Host; without this
          # entry Django answers 400 (DisallowedHost). The URL's host is added on top.
          PAPERLESS_ALLOWED_HOSTS = "[${docCont}]";

          # Traefik terminates TLS and forwards plain HTTP, so Django has to be
          # told how to recognise that the original request was https.  The
          # OIDC redirect depends on it, and so does every absolute URL
          # paperless generates.  Rendered as a JSON array by the module, which
          # JSON-encodes any list or attrset in `settings`.
          PAPERLESS_PROXY_SSL_HEADER = ["HTTP_X_FORWARDED_PROTO" "https"];

          # ── THIS SETTING BUILDS THE PACKAGE, IT DOES NOT ONLY CONFIGURE IT ─
          #
          # German first: the household's paper is German, and tesseract tries
          # the languages in the order given.
          #
          # No package override is needed, but NOT for the reason an earlier
          # version of this comment gave.  It is not that the default
          # `tesseract5` carries every language and we simply use it — the
          # nixpkgs module's `package` option has an `apply` that REBUILDS
          # tesseract from this exact string:
          #
          #     enableLanguages = unique([ "equ" "osd" "eng" ]
          #                              ++ splitString "+" PAPERLESS_OCR_LANGUAGE)
          #
          # So the separator is load-bearing and `+` is the only one that
          # works.  A comma produces a tesseract containing a language called
          # `deu,eng`, and the error names missing language data rather than a
          # malformed setting.  Changing this value is a rebuild, not a
          # restart.
          #
          # ⚠ AND IT CAN BE OVERRIDDEN FROM THE WEB UI — see the
          # `ApplicationConfiguration` block in the provisioning script, which
          # is what stops that from silently winning.
          PAPERLESS_OCR_LANGUAGE = "deu+eng";

          # `skip` leaves a PDF that already has a text layer alone instead of
          # rasterising and re-OCRing it.  For a household that mixes phone
          # scans with downloaded invoices this is most of the corpus.
          #
          # Same UI-override caveat as the language above, and this one was
          # actually overridden on the first deploy: the row held `redo`.
          PAPERLESS_OCR_MODE = "skip";

          # ── POLLING, NOT inotify, AND THIS IS THE ONE SETTING MOST LIKELY
          #    TO BE "TIDIED UP" LATER ──────────────────────────────────────
          #
          # The inbox is a host directory, bind-mounted in, written by a
          # DIFFERENT PRINCIPAL (Nextcloud, over WebDAV).
          # modules/immich-upload.nix:29-44 is this fleet's own argument
          # against inotify on an ingest directory: it reports a file the
          # moment it APPEARS, which for an upload in flight is while it is
          # still being written — and a partial PDF consumes perfectly
          # happily into a corrupt document with a valid checksum, so the
          # retry-on-next-run safety net never catches it either.
          #
          # Polling re-stats until the size stops changing.  60 s is the
          # latency the household sees between sharing a scan and it
          # appearing, which is well inside "smooth".
          PAPERLESS_CONSUMER_POLLING = 60;

          # ── SUBDIRECTORIES, AND THEIR NAMES AS TAGS ───────────────────────
          #
          # For the citizengo.io migration: archival documents arrive as a
          # copied folder tree (`inbox/citizengo/<Tag>/…`), and the folder a
          # document was filed in is the only label it carries.  With both of
          # these set, every path component under the inbox becomes a tag,
          # created if it does not exist.
          #
          # HARMLESS FOR THE EVERYDAY DOORS.  A phone scan lands at the inbox
          # root and gets no tag from this; a household member who makes a
          # folder in `Scan Inbox` gets that folder's name as a tag, which is
          # what they would expect.  Paperless still deletes the file after
          # consuming it, but not the empty folder, so remove empty import
          # folders by hand afterwards.
          PAPERLESS_CONSUMER_RECURSIVE = true;
          PAPERLESS_CONSUMER_SUBDIRS_AS_TAGS = true;

          PAPERLESS_TIME_ZONE = "Europe/Berlin";

          # A human-navigable archive tree, which matters here more than it
          # looks: ZFS snapshots are the backup, and a snapshot is only as
          # useful as the layout inside it.  `{created_year}/{correspondent}`
          # means a recovery can be done with `cp` and without paperless.
          # DOUBLE BRACES, AND PAPERLESS SAYS SO ITSELF.  Shipped as
          # `{created_year}/...`, which 2.20.15 accepts and then warns about on
          # every management command:
          #
          #   Filename format {created_year}/{correspondent}/{title} is using
          #   the old style, please update to use double curly brackets
          #
          # Deprecated upstream, so this is a warning now and a broken archive
          # layout later — and the layout is what makes a ZFS snapshot
          # restorable with `cp` and without paperless.
          PAPERLESS_FILENAME_FORMAT = "{{ created_year }}/{{ correspondent }}/{{ title }}";

          # Loads django-allauth's OIDC provider.  The provider CONFIG, which
          # carries the client secret, is in the EnvironmentFile instead.
          PAPERLESS_APPS = "allauth.socialaccount.providers.openid_connect";

          # ── THE THREE SIGNUP SWITCHES, WHICH ARE INDEPENDENT ───────────────
          #
          # Read out of src/paperless/settings.py:507-526 at this exact
          # version rather than from the docs, because the two that matter
          # pull in opposite directions and `__get_boolean` defaults to "NO"
          # for all but one of them:
          #
          #   ACCOUNT_ALLOW_SIGNUPS        default NO   self-registration form
          #   SOCIALACCOUNT_ALLOW_SIGNUPS  default YES  account creation via OIDC
          #   SOCIALACCOUNT_AUTO_SIGNUP    default NO   skip the intermediate form
          #
          # So an Authelia identity materialises as a paperless account on
          # first login — which is how Sabine gets one without a row in this
          # repo, the same effect as Nextcloud's `--unique-uid=0` mapping —
          # while the public self-registration form stays shut.  Turning the
          # first one off does NOT turn the second one off; they are separate
          # settings and conflating them would lock her out.
          PAPERLESS_SOCIAL_AUTO_SIGNUP = true;

          # The group `paperless-provision` creates, and the line that makes
          # auto-signup produce a USABLE account rather than one that gets a
          # 403 on /api/ui_settings/.  See that script for what the group
          # grants and for who ends up in it.
          #
          # A LIST SETTING, read with paperless's `__get_list`, so it is
          # comma-separated and a single name needs no special form.
          PAPERLESS_SOCIAL_ACCOUNT_DEFAULT_GROUPS = "household";

          # Already the default.  Pinned anyway, because "nobody can register
          # themselves on a WAN-exposed hostname" is a property worth being
          # able to grep for rather than infer from an absence.
          PAPERLESS_ACCOUNT_ALLOW_SIGNUPS = false;

          # ── THE LOCAL LOGIN FORM STAYS ─────────────────────────────────────
          #
          # `PAPERLESS_DISABLE_REGULAR_LOGIN` is deliberately NOT set, and its
          # default is NO.  Keeping the password form is what makes the
          # generated admin above an actual recovery path rather than a
          # decoration — Nextcloud's `allow_multiple_user_backends` argument,
          # applied here.  Same for `PAPERLESS_REDIRECT_LOGIN_TO_SSO`: a login
          # page that redirects straight to a portal is useless on the day the
          # portal is what is broken.

          # OCR is CPU-bound and this machine is shared — llama-server has the
          # dGPU, Jellyfin transcodes on the iGPU, and both compete for memory
          # bandwidth with whatever is scanning.  Two workers is Karakeep's
          # `INFERENCE_NUM_WORKERS = 1` reasoning in CPU form: a 40-page scan
          # should not pin the box.
          PAPERLESS_TASK_WORKERS = 2;

          # ── The local model (see "THE ARCHIVE SORTS ITSELF" in the header) ──
          # doc0's host end; the `paperless` exposeOn entry in clan.nix opens it
          # to this container's leg address and nothing else, so no key.
          PAPERLESS_AI_ENABLED = true;
          PAPERLESS_AI_LLM_BACKEND = "openai-like";
          PAPERLESS_AI_LLM_ENDPOINT = "http://[${docHost}]:11434/v1";
          PAPERLESS_AI_LLM_MODEL = "qwen3.6-35b-a3b-64k";
          PAPERLESS_AI_LLM_API_KEY = "sk-no-key-required";
          # German titles and tags whatever the uploader's UI language.
          PAPERLESS_AI_LLM_OUTPUT_LANGUAGE = "de-de";
          # The model has 64K shared by four slots; the prompt is the first
          # 4000 characters plus the candidate list, well inside 16K.
          PAPERLESS_AI_LLM_CONTEXT_SIZE = 16384;
          # A cold swap is ~15 s, and each document is two calls (classify,
          # then localize).  Karakeep's 300 s, for the same reason.
          PAPERLESS_AI_LLM_REQUEST_TIMEOUT = 300;
          # ── NEVER LET THE MODEL SET AN ACCESS TAG ──────────────────────────
          # `Familie` is not a topic: it is what mneme-go (the family agent —
          # voice in the house, the TV account, room "Go") may read.  On
          # 2026-12-23 the tag pass put it on 43 documents, income declarations
          # and a marriage certificate among them.  paperless-ai-full-vocabulary
          # .patch drops every tag named here from the candidates AND from the
          # result, fuzzy matches included.  Keep in step with clan.nix
          # `principals.go.documents.tag`.
          PAPERLESS_AI_EXCLUDED_TAGS = "Familie";
          # Title rules for the document type: [regex, type], case-insensitive,
          # first match wins, applied after the model (same patch).  On the
          # 2026-12-23 re-run the model filed every monthly Bezugsmitteilung
          # as "Bescheinigung" and worksheets as "Anleitung".  The names must
          # be existing document types; a rule naming a missing one does nothing.
          PAPERLESS_AI_TYPE_TITLE_RULES = builtins.toJSON [
            [
              "bez(ug|üge)s?-?\\s?mitteilung|gehalts(abrechnung|mitteilung)|lohnabrechnung|entgeltabrechnung"
              "Gehaltsabrechnung"
            ]
            [
              "arbeitsblatt|aufgabenblatt|übungsblatt|stundenplan|klassenarbeit|(^|[\\s-])aufgaben\\b"
              "Schulmaterial"
            ]
            [
              "grundriss|floor ?plan"
              "Sonstiges"
            ]
          ];
        };
      };

      # ── Pin the ids ───────────────────────────────────────────────────────
      #
      # The uid/gid are NOT set here, and the let block says why at length:
      # the module assigns `ids.uids.paperless` = 315 itself, and a second
      # definition is an evaluation conflict rather than an override.  What
      # this block does is the group membership that the shared inbox needs.
      users.groups.docsin.gid = docsinGid;
      users.users.paperless.extraGroups = ["docsin"];

      # ── AND THE RULE THAT WOULD OTHERWISE UNDO THE INBOX'S GROUP ──────────
      #
      # `services.paperless` declares the consumption directory in its own
      # `systemd.tmpfiles.settings."10-paperless"` with
      # `group = <paperless's own group>` and no mode.  That runs on every
      # container start, through the bind, and chowns the shared inbox back to
      # `paperless:paperless` — which leaves the setgid bit pointing at a group
      # Nextcloud is not in, so the WebDAV write fails with EACCES and the
      # Nextcloud ingest door silently stops working.
      #
      # Measured on the first deploy; `install -d` on the host had already set
      # 315:3042 and the live directory was still 315:315.
      #
      # THIS AMENDS UPSTREAM'S RULE RATHER THAN ADDING A SECOND ONE, which is
      # the distinction that keeps it out of M3-defect territory: there is
      # still exactly one tmpfiles entry for this path, and `mkForce` changes
      # the group it names.  A competing `systemd.tmpfiles.rules` line would be
      # two rules for one path taking turns winning, one per deploy.
      #
      # The mode is set here too, even though upstream's rule omits it, so the
      # in-container declaration is complete on its own instead of depending on
      # the host-side `install -d` having run first and left 2770 behind.
      systemd.tmpfiles.settings."10-paperless".${consumeDir}.d = {
        group = lib.mkForce "docsin";
        mode = "2770";
      };

      # Tika is a JVM, and a JVM stopped by SIGTERM exits 143, not 0. So every
      # restart of this container (or of the unit) logged "Failed with result
      # 'exit-code'": six "failures" in four days, each one a clean stop, and
      # noise in post-deploy-check's restart-loop count (2026-12-24).
      systemd.services.tika.serviceConfig.SuccessExitStatus = [143];

      ##########################################################################
      # ── Provisioning that only the Django layer can express ────────────────
      #
      # One thing paperless keeps in its DATABASE rather than in a setting, so
      # it is unreachable from `settings` above: mneme's API token, and the
      # account it belongs to (no delete, no upload).
      #
      # It is an UPSERT — `update_or_create` both times — so this unit is
      # idempotent across deploys by construction rather than by a stamp file.
      # A stamp file would be worse than nothing: it would claim the account
      # exists after somebody deleted it in the admin UI.
      ##########################################################################
      systemd.services.paperless-provision = {
        description = "Provision mneme's read-only paperless account and API token";
        wantedBy = ["multi-user.target"];
        after = ["paperless-web.service" "paperless-scheduler.service"];
        requires = ["paperless-scheduler.service"];

        # It retries because the migrations it depends on run in
        # paperless-scheduler's own start, and losing that race on a cold boot
        # is the expected case rather than the exceptional one.  It gives up
        # after ten tries over ten minutes and STAYS FAILED, which is
        # deliberate: `ContainerSystemdUnitFailed` sees failed units inside
        # nspawn containers within a minute, so a genuine misconfiguration
        # alerts instead of being retried forever in silence.
        #
        # The visible symptom of this unit never succeeding is `document_search`
        # returning HTTP 401 once M32b is built.  Nothing a human uses breaks.
        startLimitIntervalSec = 600;
        startLimitBurst = 10;

        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          Restart = "on-failure";
          RestartSec = "60s";
          User = "paperless";
          Group = "paperless";
        };
        path = [config.services.paperless.manage pkgs.coreutils];
        script = ''
          set -euo pipefail
          paperless-manage shell < ${provisionScript}
        '';
      };

      # `curl` is the test plan's instrument for proving this backend is
      # reachable from Traefik and from mneme, and from nowhere else.
      environment.systemPackages = with pkgs; [curl];
      documentation.enable = false;
      documentation.nixos.enable = false;
    };
  };
}
