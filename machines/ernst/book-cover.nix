# `book-cover <dir> <author> <title>`: a square cover for an Audiobookshelf
# book folder — see book-cover.py.  A function, not a module: disc-rip.nix and
# yt-audio.nix each call it, and Nix builds the one derivation once.
{pkgs}:
pkgs.writeShellApplication {
  name = "book-cover";
  runtimeInputs = [pkgs.python3 pkgs.ffmpeg-headless];
  text = ''
    exec python3 -I ${./book-cover.py} "$@"
  '';
}
