# SearXNG for the web_search tool, on this machine alone: the desktop app
# starts it alongside its own overbee (desktop/main.js), when nothing answers
# at its port already. overbee-searxng runs it on 127.0.0.1 and
# $OVERBEE_SEARXNG_PORT (8888, SearXNG's own), with JSON results on, which
# overbee asks for, and its limiter off, as only this machine reaches it. Its
# secret is made the first time, and kept with overbee's data.
{ pkgs }:
let
  settings = pkgs.writeText "overbee-searxng.yml" ''
    use_default_settings:
      engines:
        # They want Tor, and only log that they couldn't load
        remove:
          - ahmia
          - torch
    general:
      instance_name: overbee
    server:
      bind_address: "127.0.0.1"
      port: 8888
      limiter: false
      public_instance: false
      # SEARXNG_SECRET's, which the launcher sets
      secret_key: "set by overbee-searxng"
    search:
      formats:
        - html
        - json
  '';
in
pkgs.writeShellApplication {
  name = "overbee-searxng";
  runtimeInputs = [ pkgs.coreutils ];
  text = ''
    data="''${OVERBEE_DATA_DIR:-''${XDG_DATA_HOME:-$HOME/.local/share}/overbee}"
    mkdir -p "$data"
    secret="$data/searxng_secret"
    if [ ! -s "$secret" ]; then
      (umask 077 && head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$secret")
    fi
    SEARXNG_SECRET="$(cat "$secret")"
    export SEARXNG_SECRET
    export SEARXNG_SETTINGS_PATH=${settings}
    export SEARXNG_BIND_ADDRESS=127.0.0.1
    export SEARXNG_PORT="''${OVERBEE_SEARXNG_PORT:-8888}"
    exec ${pkgs.searxng}/bin/searxng-run
  '';
  meta = {
    description = "SearXNG on 127.0.0.1, for overbee's web_search";
    mainProgram = "overbee-searxng";
    platforms = pkgs.lib.platforms.linux;
  };
}
