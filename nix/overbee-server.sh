#!@shell@
# overbee-server: this machine's own overbee, the native environment, from
# the package (bin/server). Its database and secret are in
# $XDG_DATA_HOME/overbee. It listens on 127.0.0.1 and $PORT (3337).
set -eu
export PATH="@coreutils@/bin:$PATH"
app=@app@

export RAILS_ENV=native
export PORT="${PORT:-3337}"
export OVERBEE_DATA_DIR="${OVERBEE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/overbee}"
export OVERBEE_EDITOR=@editor@
export BUNDLE_GEMFILE="$app/Gemfile" BUNDLE_PATH=@gems@ BUNDLE_FROZEN=true BUNDLE_WITHOUT=development:test
# The cache the build made, by booting once, read-only like the rest
export BOOTSNAP_CACHE_DIR="$app/tmp/cache" BOOTSNAP_READONLY=1
# A UTF-8 locale, which commonmarker wants, and zoneinfo for tzinfo
# (config/boot.rb), where the machine names none
export LANG="${LANG:-C.UTF-8}"
export TZDIR="${TZDIR:-@tzdata@/share/zoneinfo}"

cd "$app"
exec @ruby@/bin/ruby bin/server "$@"
