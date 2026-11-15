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
      in {
        packages.runtime = runtime;

        devShells.default = pkgs.mkShell {
          nativeBuildInputs = [
            ruby
            pkgs.git
            pkgs.pkg-config
            pkgs.sqlite
            pkgs.libyaml.dev
            pkgs.tailwindcss_4
            pkgs.nodejs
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
