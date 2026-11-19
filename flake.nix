{
  description = "overbee - web terminals for tmux";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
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
        editorEnv = ''
          export OVERBEE_EDITOR="${editor}"
        '';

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
      in {
        packages.runtime = runtime;
        packages.rbbot = rbbot;

        apps.rbbot = {
          type = "app";
          program = "${rbbot}/bin/rbbot";
        };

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
