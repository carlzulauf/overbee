{
  description = "overbee - web terminals for tmux";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    {
      # overbee, overbee-desktop and rbbot-ruby, as this flake builds them,
      # with its own nixpkgs and ruby
      overlays.default = final: prev:
        let packages = self.packages.${prev.stdenv.hostPlatform.system};
        in {
          inherit (packages) overbee overbee-desktop rbbot-ruby;
          rbbot = packages.rbbot;
        };
    } //
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = import nixpkgs { inherit system; };
        ruby = pkgs.ruby_4_0;

        # BUNDLE_PATH installs into <path>/ruby/<abi version>, so point
        # GEM_HOME at that same directory, keeping each ruby version's gems
        # apart because native extensions link against one exact libruby.
        gemEnv = ''
          export BUNDLE_PATH="$HOME/.local/share/gems/overbee/ruby-${ruby.version}"
          export GEM_HOME="$BUNDLE_PATH/ruby/${ruby.version.libDir}"
          export GEM_PATH="$GEM_HOME"
          export PATH="$GEM_HOME/bin:$PATH"
        '';

        # The editor overbee proxies, with its extensions. It's the same store
        # path everywhere: overbee copies it to an SSH host, and the out-link
        # pins it here.
        editor = import ./editor { inherit pkgs; };
        # The ruby overbee runs on every host where it has nothing better,
        # with rbbot's extension gems and tproj (nix/rbbot-ruby.nix)
        rbbotRuby = import ./nix/rbbot-ruby.nix { inherit pkgs ruby; };
        editorEnv = ''
          export OVERBEE_EDITOR="${editor}"
          export OVERBEE_RBBOT_RUBY="${rbbotRuby}"
        '';
        # What the package's server falls back on, after the machine's own,
        # for itself and what it starts here: tmux, git and diff, and yt-dlp
        # (with its ffmpeg) for the Download video widget
        tools = pkgs.buildEnv {
          name = "overbee-tools";
          paths = [ pkgs.tmux pkgs.git pkgs.diffutils pkgs.yt-dlp ];
          pathsToLink = [ "/bin" ];
        };

        # What the service runs under: the exact ruby the gems were built
        # against, with the libraries they link pinned by the out-link. tmux
        # is deliberately not included, because a client must match the
        # version of the server it attaches to, which is the host's.
        runtime = pkgs.writeShellScriptBin "overbee-env" ''
          # pins: ${pkgs.sqlite.out} ${pkgs.libyaml.out} ${pkgs.openssl.out} ${pkgs.zlib.out} ${pkgs.libffi.out}
          export PATH="${ruby}/bin:$PATH"
          ${gemEnv}
          ${editorEnv}
          exec "$@"
        '';

        # The app's gems, built from Gemfile.lock as the dev shell's bundle
        # install builds them, but when the package is (nix/bundle.nix)
        gems = (import ./nix/bundle.nix {
          inherit pkgs ruby;
          gemdir = ./.;
          name = "overbee-gems";
        }).overrideAttrs (_: {
          # tailwindcss-ruby's own Tailwind, 100MB that never runs: the CSS is
          # built with nixpkgs' when the package is, as in the dev shell
          postInstall = ''
            rm -rf $out/ruby/*/gems/tailwindcss-ruby-*-linux*/exe/*-linux*
          '';
        });

        # The server, which the desktop app runs (nix/overbee.nix)
        overbee = import ./nix/overbee.nix { inherit pkgs ruby gems editor rbbotRuby tools; };

        # SearXNG on 127.0.0.1, for web_search, which the desktop app starts
        # alongside its server when none's running (nix/searxng.nix)
        searxng = import ./nix/searxng.nix { inherit pkgs; };

        # The rbbot CLI (rbbot-cli/), built from its own lock alone, by way of
        # the gemset.nix bin/rbbot-cli-lock writes with bundix, so each gem is
        # fetched by its hash, built in the store, and copied to every
        # machine as it is. bundlerApp wants the app to be a gem from
        # RubyGems, where this one is the lock's path source, so its exe is
        # wrapped with the bundle's ruby instead. Only rbbot goes on the PATH.
        rbbotGems = groups: pkgs.bundlerEnv {
          name = "rbbot-cli-gems";
          gemdir = ./rbbot-cli;
          inherit ruby groups;
        };
        rbbotSource = pkgs.lib.fileset.toSource {
          root = ./rbbot-cli;
          fileset = pkgs.lib.fileset.unions [ ./rbbot-cli/exe ./rbbot-cli/lib ];
        };
        rbbot = pkgs.runCommand "rbbot-cli-${(import ./rbbot-cli/gemset.nix).rbbot-cli.version}" {
          nativeBuildInputs = [ pkgs.makeWrapper ];
          meta.mainProgram = "rbbot";
        } ''
          mkdir -p $out/bin $out/share
          cp -r ${rbbotSource} $out/share/rbbot-cli
          makeWrapper ${(rbbotGems [ "default" ]).wrappedRuby}/bin/ruby $out/bin/rbbot \
            --add-flags $out/share/rbbot-cli/exe/rbbot
        '';

        # The desktop app's npm dependencies (desktop/package-lock.json):
        # yaml, to read desktop.yml. Each package is fetched by the lock's
        # integrity hash, so there's no hash here to keep up to date.
        desktopModules = pkgs.importNpmLock.buildNodeModules {
          npmRoot = ./desktop;
          nodejs = pkgs.nodejs;
        };

        # The desktop app (desktop/): an Electron window of Chromium tabs onto
        # an overbee, run with `nix run .#desktop`, which starts the packaged
        # server (OVERBEE_PACKAGED_SERVER) when this machine's isn't running.
        desktop = pkgs.stdenv.mkDerivation {
          pname = "overbee-desktop";
          version = pkgs.lib.trim (builtins.readFile ./VERSION);
          src = ./desktop;
          nativeBuildInputs = [ pkgs.makeWrapper pkgs.librsvg ];
          dontBuild = true;
          installPhase = ''
            mkdir -p $out/bin $out/share/overbee-desktop $out/share/applications
            cp main.js preload.js settings.js package.json $out/share/overbee-desktop/
            cp -r ${desktopModules}/node_modules $out/share/overbee-desktop/
            # The nav bar's bee, as the app's icon under its app id: its CSS
            # colours as the light theme's (emerald's neutral and warning),
            # since an icon has no stylesheet, on a square canvas, and a PNG
            # of it for the window, which Chromium can't draw from an SVG
            mkdir -p $out/share/icons/hicolor/scalable/apps $out/share/icons/hicolor/256x256/apps
            sed -e 's/var(--bee-outer)/#333c4d/g' -e 's/var(--bee-inner)/#ffbe00/g' \
                -e 's/viewBox="5 4.415 241.734 200.585"/viewBox="5 -16.16 241.734 241.734"/' \
              ${./app/assets/images/bee.svg} > $out/share/icons/hicolor/scalable/apps/io.mrks.Overbee.svg
            rsvg-convert -w 256 -h 256 $out/share/icons/hicolor/scalable/apps/io.mrks.Overbee.svg \
              -o $out/share/icons/hicolor/256x256/apps/io.mrks.Overbee.png
            # On Wayland, natively, when there's a Wayland display: Chromium
            # only guesses it from XDG_SESSION_TYPE, which a session started
            # some other way may not set. CHROME_DESKTOP is its app id there,
            # which GNOME matches to the .desktop file and its icon. The
            # server starts through bash, which closes what it'd inherit.
            # The packaged server and SearXNG are only defaults: a flag,
            # OVERBEE_SERVER or OVERBEE_SEARXNG, or desktop.yml overrides
            # them (desktop/settings.js).
            # Electron 44 (Chromium 152) or later, which renders to the
            # display's colour space (GNOME's gamma 2.2) as Chrome does, so
            # pages' dark colours match Chrome's. Electron 43 (Chromium 150)
            # tagged its frames sRGB unconverted, and they came out darker.
            makeWrapper ${pkgs.electron_44}/bin/electron $out/bin/overbee-desktop \
              --add-flags "\''${WAYLAND_DISPLAY:+--ozone-platform=wayland}" \
              --add-flags $out/share/overbee-desktop \
              --set CHROME_DESKTOP io.mrks.Overbee.desktop \
              --set-default OVERBEE_DESKTOP_BASH ${pkgs.bash}/bin/bash \
              --set OVERBEE_PACKAGED_SERVER ${overbee}/bin/overbee-server \
              --set OVERBEE_PACKAGED_SEARXNG ${searxng}/bin/overbee-searxng
            substitute overbee-desktop.desktop $out/share/applications/io.mrks.Overbee.desktop \
              --replace-fail "Exec=overbee-desktop" "Exec=$out/bin/overbee-desktop"
          '';
          meta = {
            description = "Overbee's desktop app: tabs onto this machine's own overbee, which it runs";
            mainProgram = "overbee-desktop";
            platforms = pkgs.lib.platforms.linux;
          };
        };
      in {
        packages.runtime = runtime;
        packages.gems = gems;
        packages.rbbot-ruby = rbbotRuby;
        packages.overbee = overbee;
        packages.searxng = searxng;
        packages.overbee-desktop = desktop;
        packages.desktop = desktop;
        packages.default = desktop;

        apps.desktop = {
          type = "app";
          program = "${desktop}/bin/overbee-desktop";
        };
        packages.rbbot = rbbot;

        apps.rbbot = {
          type = "app";
          program = "${rbbot}/bin/rbbot";
        };

        # The packaged server, from nothing: a new database and secret, then
        # /up and the dashboard, which on a machine with no tmux lists nothing,
        # and then the package's tmux, tproj and rbbot-ruby
        checks.overbee = pkgs.runCommand "overbee-check" { nativeBuildInputs = [ pkgs.curl ]; } ''
          export HOME=$TMPDIR XDG_DATA_HOME=$TMPDIR/data PORT=3399
          ${overbee}/bin/overbee-server > server.log 2>&1 &
          pid=$!
          for i in $(seq 600); do
            curl -fs -o /dev/null http://127.0.0.1:$PORT/up && break
            kill -0 $pid 2>/dev/null || { cat server.log; exit 1; }
            sleep 0.1
          done
          curl -fs -o /dev/null http://127.0.0.1:$PORT/up || { cat server.log; exit 1; }
          curl -fs -o /dev/null http://localhost:$PORT/ || { cat server.log; exit 1; }
          kill $pid
          wait $pid || true
          # The sandbox has no tmux, tproj or ruby but the package's
          ${overbee}/bin/overbee-rails runner '
            host = Host.find_by!(ssh: nil)
            abort "no tmux" unless host.run("tmux", "-V").success?
            abort "no tproj" unless host.run(*host.tproj, "--list", "--json").output.strip == "[]"
            result = Rbbot::Runner.new(host, Dir.pwd).run(%(require "faraday"; puts 1))
            abort "rbbot-ruby: #{result.stderr}" unless result.stdout == "1
"
          '
          touch $out
        '';

        # The desktop app's settings (desktop/settings.js): its flags, their
        # environment variables and desktop.yml, and its downloads
        # (desktop/downloads.js), with node's test runner
        checks.desktop = pkgs.runCommand "overbee-desktop-check" { } ''
          cp -r ${./desktop} desktop && chmod -R u+w desktop
          rm -rf desktop/node_modules
          ln -s ${desktopModules}/node_modules desktop/node_modules
          HOME=$TMPDIR ${pkgs.nodejs}/bin/node --test desktop/test/
          touch $out
        '';

        # The packaged SearXNG, from nothing: it makes its secret, answers its
        # health check, and gives JSON results, as web_search asks for them
        # (none, with no network in the sandbox)
        checks.searxng = pkgs.runCommand "overbee-searxng-check" { nativeBuildInputs = [ pkgs.curl ]; } ''
          export HOME=$TMPDIR XDG_DATA_HOME=$TMPDIR/data OVERBEE_SEARXNG_PORT=8899
          ${searxng}/bin/overbee-searxng > searxng.log 2>&1 &
          pid=$!
          for i in $(seq 300); do
            curl -fs -o /dev/null http://127.0.0.1:8899/healthz && break
            kill -0 $pid 2>/dev/null || { cat searxng.log; exit 1; }
            sleep 0.2
          done
          curl -fs http://127.0.0.1:8899/healthz || { cat searxng.log; exit 1; }
          curl -fs 'http://127.0.0.1:8899/search?q=overbee&format=json' | grep -q '"results"' || { cat searxng.log; exit 1; }
          test -s $TMPDIR/data/overbee/searxng_secret
          kill $pid
          wait $pid || true
          touch $out
        '';

        # rbbot --version from the package, and the gem's specs against the
        # store's build of its gems
        checks.rbbot = pkgs.runCommand "rbbot-cli-check" { } ''
          ${rbbot}/bin/rbbot --version
          cp -r ${./rbbot-cli} cli && chmod -R u+w cli && cd cli
          # rspec's binstub runs Bundler.setup, which wants the gemspec beside
          # the env's Gemfile, so it's loaded from the gems as they are, and
          # given the specs, which it doesn't find by its pattern that way
          HOME=$TMPDIR ${(rbbotGems [ "default" "test" ]).wrappedRuby}/bin/ruby -e 'load Gem.bin_path("rspec-core", "rspec")' -- --format progress $(find spec -name '*_spec.rb' | sort)
          touch $out
        '';

        devShells.default = pkgs.mkShell {
          nativeBuildInputs = [
            ruby
            pkgs.git
            pkgs.pkg-config
            pkgs.sqlite
            pkgs.libyaml.dev
            pkgs.tailwindcss_4
            pkgs.nodejs
            # writes rbbot-cli/gemset.nix from its lock (bin/rbbot-cli-lock)
            pkgs.bundix
          ];

          shellHook = ''
            ${gemEnv}
            ${editorEnv}
            # The prebuilt binary the tailwindcss-ruby gem ships won't run on
            # NixOS, so use nixpkgs' instead.
            export TAILWINDCSS_INSTALL_DIR="${pkgs.tailwindcss_4}/bin"
          '';
        };
      });
}
