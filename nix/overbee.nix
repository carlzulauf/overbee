# Overbee's server, as a package: the app, its gems (nix/bundle.nix), its CSS
# built, and bootsnap's cache made by booting it once, all read-only.
# bin/overbee-server runs it as the native environment, for the desktop app.
{
  pkgs,
  ruby,
  gems,
  editor,
}:
let
  inherit (pkgs) lib;
  root = ../.;
  # What the server doesn't need: the specs, the docs, the other packages'
  # sources, and the checkout's own state
  excluded = [
    "spec"
    "doc"
    "rbbot-cli"
    "desktop"
    "nix"
    "tmp"
    "log"
    "storage"
    "flake.nix"
    "flake.lock"
    ".envrc"
    "Procfile.dev"
  ];
  bundleEnv = "BUNDLE_GEMFILE=$app/Gemfile BUNDLE_PATH=${gems} BUNDLE_FROZEN=true BUNDLE_WITHOUT=development:test";
in
pkgs.stdenv.mkDerivation {
  pname = "overbee";
  version = "0.1.0";

  src = lib.fileset.toSource {
    inherit root;
    fileset = lib.fileset.difference root (
      lib.fileset.unions (map (name: lib.fileset.maybeMissing (root + "/${name}")) excluded)
    );
  };

  nativeBuildInputs = [
    pkgs.tailwindcss_4
    ruby
  ];

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    tailwindcss -i app/assets/tailwind/application.css -o app/assets/builds/tailwind.css --minify
    runHook postBuild
  '';

  # Bootsnap's cache knows a file by its mtime, which the store sets to 1, so
  # it's set to 1 before the boot that fills the cache. What the boot left
  # besides the cache (a log) goes.
  installPhase = ''
    runHook preInstall
    app=$out/share/overbee
    mkdir -p $out/share $out/bin
    cp -r . $app
    find $app -exec touch -h -d @1 {} +
    (cd $app && env HOME=$TMPDIR LANG=C.UTF-8 RAILS_ENV=native SECRET_KEY_BASE=build \
      DATABASE_URL=sqlite3:$TMPDIR/build.sqlite3 TZDIR=${pkgs.tzdata}/share/zoneinfo ${bundleEnv} \
      BOOTSNAP_CACHE_DIR=$app/tmp/cache \
      ruby -e 'require "./config/environment"')
    rm -rf $app/log

    substitute ${./overbee-server.sh} $out/bin/overbee-server \
      --subst-var-by shell ${pkgs.runtimeShell} \
      --subst-var-by coreutils ${pkgs.coreutils} \
      --subst-var-by app $app \
      --subst-var-by gems ${gems} \
      --subst-var-by ruby ${ruby} \
      --subst-var-by editor ${editor} \
      --subst-var-by tzdata ${pkgs.tzdata}
    chmod +x $out/bin/overbee-server
    runHook postInstall
  '';

  meta = {
    description = "Web terminals for tmux, and rbbot: this machine's own overbee";
    mainProgram = "overbee-server";
    platforms = lib.platforms.linux;
  };
}
