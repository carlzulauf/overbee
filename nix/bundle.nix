# A Gemfile's bundle, as the dev shell's `bundle install` makes it, but
# offline, when the package is built.
#
# Nix fetches every gem from RubyGems by the sha256 its Gemfile.lock records
# under CHECKSUMS: the plain ruby builds, and the platform builds for this
# machine's architecture on glibc Linux. Bundler then installs them from
# vendor/cache. It picks the same platform gems the dev shell does, and
# compiles the same extensions, against the same libraries. So a change to
# the gems is `bundle update` and a commit, with no gemset.nix to regenerate
# and no hash to update.
#
# The result is BUNDLE_PATH, with the gems under ruby/<ABI version>/. The app
# runs with BUNDLE_GEMFILE at its own Gemfile, which is this one.
{
  pkgs,
  ruby,
  # A directory with the Gemfile and Gemfile.lock
  gemdir,
  name,
  without ? [ "development" "test" ],
  buildInputs ? [ ],
}:
let
  inherit (pkgs) lib;

  lockfile = gemdir + "/Gemfile.lock";

  # "  name (version[-platform]) sha256=hex", which only CHECKSUMS lines are
  checksums = lib.filter (entry: entry != null) (
    map (
      line:
      let
        found = builtins.match "  ([^ ]+) \\(([^)]+)\\) sha256=([0-9a-f]{64})" line;
      in
      if found == null then
        null
      else
        let
          full = builtins.elemAt found 1;
          # versions have no dashes, so the first one starts the platform
          parts = builtins.match "([^-]+)(-(.+))?" full;
        in
        {
          name = builtins.elemAt found 0;
          inherit full;
          platform = builtins.elemAt parts 2;
          sha256 = builtins.elemAt found 2;
        }
    ) (lib.splitString "\n" (builtins.readFile lockfile))
  );

  arch = pkgs.stdenv.hostPlatform.parsed.cpu.name;
  wanted = entry: entry.platform == null || lib.elem entry.platform [ "${arch}-linux" "${arch}-linux-gnu" ];

  gems = map (
    entry:
    pkgs.fetchurl {
      name = "${entry.name}-${entry.full}.gem";
      url = "https://rubygems.org/gems/${entry.name}-${entry.full}.gem";
      inherit (entry) sha256;
    }
  ) (lib.filter wanted checksums);
in
pkgs.stdenv.mkDerivation {
  inherit name;
  src = lib.fileset.toSource {
    root = gemdir;
    fileset = lib.fileset.unions [
      (gemdir + "/Gemfile")
      lockfile
    ];
  };

  nativeBuildInputs = [
    ruby
    pkgs.pkg-config
  ];
  # What the dev shell's gems build against
  buildInputs = [
    pkgs.libyaml
    pkgs.openssl
    pkgs.zlib
    pkgs.libffi
    pkgs.sqlite
  ]
  ++ buildInputs;

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR
    mkdir -p vendor/cache
    ${lib.concatMapStrings (gem: "ln -s ${gem} vendor/cache/${gem.name}\n") gems}
    export BUNDLE_FROZEN=true BUNDLE_PATH=$out BUNDLE_WITHOUT=${lib.concatStringsSep ":" without}
    bundle install --local --jobs $NIX_BUILD_CORES
    runHook postBuild
  '';

  # What building left behind: the .gem copies, and the extensions' build
  # trees and logs, whose compiler paths would keep the compiler in the
  # closure. Precompiled gems carry an extension for each ruby they support,
  # and only this ruby's is kept.
  installPhase = ''
    runHook preInstall
    rm -rf $out/ruby/*/cache
    find $out/ruby/*/gems -path '*/ext/*' -type f \( -name '*.o' -o -name Makefile -o -name '*.so' \) -delete
    find $out/ruby/*/gems $out/ruby/*/extensions -type f \( -name mkmf.log -o -name gem_make.out \) -delete
    find $out/ruby/*/gems/*-linux*/lib -mindepth 2 -maxdepth 2 -type d -regex '.*/[0-9]+\.[0-9]+' \
      ! -name ${ruby.version.majMin} -exec rm -rf {} +
    runHook postInstall
  '';

  passthru = { inherit gems checksums; };
}
