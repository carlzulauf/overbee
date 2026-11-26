# rbbot-ruby: the ruby overbee runs on every host where it has nothing
# better. rbbot's scripts run on it when a project's flake has no ruby, or
# the host has none (lib/rbbot/runner.rb), and tproj (vendor/tproj) always
# does. It's one store path, which overbee copies to an SSH host with
# `nix copy`, as it does the editor.
#
# bin/ruby is the ruby, with rbbot's extension gems (nix/rbbot-ruby/) on its
# gem path. They're added by a file RUBYOPT requires, which only adds them
# in this ruby, so a different ruby a script starts isn't handed gems built
# for this one.
{
  pkgs,
  ruby,
}:
let
  gems = import ./bundle.nix {
    inherit pkgs ruby;
    gemdir = ./rbbot-ruby;
    name = "rbbot-ruby-gems";
    without = [ ];
  };
  gemDir = "${gems}/ruby/${ruby.version.libDir}";
  setup = pkgs.writeText "rbbot-ruby.rb" ''
    if RbConfig.ruby == "${ruby}/bin/ruby"
      Gem.paths = {"GEM_HOME" => Gem.dir, "GEM_PATH" => ["${gemDir}", *Gem.path].uniq.join(File::PATH_SEPARATOR)}
    end
  '';
in
pkgs.runCommand "rbbot-ruby-${ruby.version}"
  {
    nativeBuildInputs = [ pkgs.makeWrapper ];
    passthru = { inherit gems ruby; };
    meta = {
      description = "The ruby overbee runs on its hosts, with rbbot's extension gems, and tproj";
      mainProgram = "ruby";
      platforms = pkgs.lib.platforms.linux;
    };
  }
  ''
    mkdir -p $out/bin $out/lib
    cp ${setup} $out/lib/rbbot-ruby.rb
    makeWrapper ${ruby}/bin/ruby $out/bin/ruby \
      --prefix RUBYOPT " " "-r$out/lib/rbbot-ruby.rb"
    { echo "#!${ruby}/bin/ruby"; tail -n +2 ${../vendor/tproj/tproj}; } > $out/bin/tproj
    chmod +x $out/bin/tproj
  ''
