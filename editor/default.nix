# The editor overbee runs on each host: openvscode-server with the extensions
# of the VSCodium set up in dotbox (nix/includes/gui.nix), and overbee's own.
#
# They're in a read-only extensions directory, so the editor can't install or
# update any itself. It's one store path, which overbee copies to an SSH host
# with `nix copy`, the host fetching what it can from the binary cache.
{ pkgs }:
let
  inherit (pkgs) lib vscode-utils;

  # dotbox's nix/pkgs/open-vsx-extensions, which nixpkgs doesn't package, and
  # ruby-lsp held back to 0.10.6, the last release for VS Code 1.109: later
  # ones need 1.138, and nixpkgs' openvscode-server is behind VSCodium
  openVsx = map (
    ext:
    vscode-utils.buildVscodeMarketplaceExtension {
      mktplcRef = { inherit (ext) publisher name version; };
      vsix = pkgs.fetchurl {
        url = "https://open-vsx.org/api/${ext.publisher}/${ext.name}/${ext.version}/file/${ext.publisher}.${ext.name}-${ext.version}.vsix";
        inherit (ext) hash;
      };
    }
  ) (lib.importJSON ./open-vsx.json);

  # Overbee's commands, back to the projects and on to the project's rbbot
  # and terminal
  overbee = vscode-utils.buildVscodeExtension {
    pname = "overbee";
    version = (lib.importJSON ./extension/package.json).version;
    src = ./extension;
    vscodeExtPublisher = "overbee";
    vscodeExtName = "overbee";
    vscodeExtUniqueId = "overbee.overbee";
  };

  extensions =
    (with pkgs.vscode-extensions; [
      continue.continue
      jnoortheen.nix-ide
      stkb.rewrap
      streetsidesoftware.code-spell-checker
    ])
    ++ openVsx
    ++ [ overbee ];

  # As nixpkgs' vscode-with-extensions lays it out, with the manifest the
  # editor reads its extensions from
  extensionsDir = pkgs.buildEnv {
    name = "overbee-editor-extensions";
    paths = extensions ++ [
      (pkgs.writeTextFile {
        name = "overbee-editor-extensions-json";
        destination = "/share/vscode/extensions/extensions.json";
        text = vscode-utils.toExtensionJson extensions;
      })
    ];
  };
in
pkgs.writeTextFile {
  name = "overbee-editor";
  destination = "/bin/openvscode-server";
  executable = true;
  text = ''
    #!${pkgs.runtimeShell}
    exec ${pkgs.openvscode-server}/bin/openvscode-server --extensions-dir ${extensionsDir}/share/vscode/extensions "$@"
  '';
}
