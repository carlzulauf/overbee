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
        # for itself and what it starts here: tmux, and git and diff
        tools = pkgs.buildEnv {
          name = "overbee-tools";
          paths = [ pkgs.tmux pkgs.git pkgs.diffutils ];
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

        # The desktop app (desktop/): a GTK 4 window of WebKit tabs onto an
        # overbee, run with `nix run .#desktop`, which starts the packaged
        # server (OVERBEE_SERVER) when this machine's isn't running.
        # wrapGAppsHook4 gives it the typelibs, GSettings schemas and GIO
        # modules (TLS) it needs.
        desktopPython = pkgs.python3.withPackages (ps: [ ps.pygobject3 ]);
        # WebKit's web processes run in a bubblewrap sandbox that can't follow
        # NixOS's /etc/fonts, so fontconfig there found no config and drew
        # every page in DejaVu Sans, whose tall ascent puts text high in its
        # boxes. This config carries the fonts Chromium settles on here
        # (Liberation for Arial and friends), with fontconfig's own rules, and
        # still takes the system's /etc/fonts/conf.d where it can read it.
        desktopFonts = pkgs.writeText "overbee-desktop-fonts.conf" ''
          <?xml version="1.0"?>
          <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
          <fontconfig>
            <include>${pkgs.fontconfig.out}/etc/fonts/fonts.conf</include>
            <include ignore_missing="yes">${pkgs.fontconfig.out}/etc/fonts/conf.d</include>
            <dir>${pkgs.liberation_ttf}</dir>
            <dir>${pkgs.dejavu_fonts}</dir>
            <dir>${pkgs.noto-fonts-color-emoji}</dir>
          </fontconfig>
        '';
        desktop = pkgs.stdenv.mkDerivation {
          pname = "overbee-desktop";
          version = "0.1.0";
          src = ./desktop;
          nativeBuildInputs = [ pkgs.wrapGAppsHook4 pkgs.gobject-introspection pkgs.makeWrapper ];
          buildInputs = [ pkgs.gtk4 pkgs.webkitgtk_6_0 pkgs.glib-networking pkgs.gsettings-desktop-schemas ];
          dontBuild = true;
          installPhase = ''
            mkdir -p $out/bin $out/share/overbee-desktop $out/share/applications
            cp overbee_desktop.py $out/share/overbee-desktop/
            # The nav bar's bee, as the app's icon under its app id: its CSS
            # colours as the light theme's (emerald's neutral and warning),
            # since an icon has no stylesheet, on a square canvas
            mkdir -p $out/share/icons/hicolor/scalable/apps
            sed -e 's/var(--bee-outer)/#333c4d/g' -e 's/var(--bee-inner)/#ffbe00/g' \
                -e 's/viewBox="5 4.415 241.734 200.585"/viewBox="5 -16.16 241.734 241.734"/' \
              ${./app/assets/images/bee.svg} > $out/share/icons/hicolor/scalable/apps/io.mrks.Overbee.svg
            # GSK_RENDERER=gl: GTK's default Vulkan renderer can't import the
            # dmabufs WebKit renders with Mesa's GL on some GPUs (Lunar Lake's
            # XR24 with modifier 0x0100000000000010), and falls back to
            # downloading every frame and converting it on the CPU, which made
            # typing lag. The GL renderer imports them directly.
            makeWrapper ${desktopPython}/bin/python3 $out/bin/overbee-desktop \
              --add-flags $out/share/overbee-desktop/overbee_desktop.py \
              --set FONTCONFIG_FILE ${desktopFonts} \
              --set-default GSK_RENDERER gl \
              --set-default OVERBEE_SERVER ${overbee}/bin/overbee-server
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
