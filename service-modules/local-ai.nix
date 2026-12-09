# @clanarchy/local-ai: llama-swap in front of llama-server, plus voice, vision and image generation.
# Each role is a file in ./local-ai/; operating notes are in ./local-ai.md.
{lib, ...}: let
  mkBridges = import ./local-ai/bridges.nix {inherit lib;};

  role = name: extra: import (./local-ai + "/${name}.nix") ({inherit lib;} // extra);
in {
  _class = "clan.service";
  manifest.name = "@clanarchy/local-ai";
  manifest.description = "Local AI: llama.cpp inference, voice, vision and image generation.";
  manifest.readme = builtins.readFile ./local-ai.md;

  roles.inference = role "inference" {inherit mkBridges;};
  roles.models = role "models" {};
  roles.speech = role "speech" {};
  roles.agent = role "agent" {inherit mkBridges;};
  roles.voice = role "voice" {inherit mkBridges;};
  roles.imagegen = role "imagegen" {};
  roles.search = role "search" {};
  roles.webui = role "webui" {};
  roles.ollama = role "ollama" {};
  roles.opencode = role "opencode" {};
  roles.hermes = role "hermes" {};
}
