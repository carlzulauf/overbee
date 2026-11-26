#!@shell@
# overbee-server: this machine's own overbee, the native environment, from
# the package. Its state is in $XDG_DATA_HOME/overbee: the database, and the
# secret made the first time. It listens on 127.0.0.1 and $PORT (3337).
set -eu
export PATH="@coreutils@/bin:$PATH"
app=@app@

state="${XDG_DATA_HOME:-$HOME/.local/share}/overbee"
mkdir -p "$state"
if [ ! -s "$state/secret_key_base" ]; then
  (umask 077 && od -An -N64 -tx1 /dev/urandom | tr -d ' \n' > "$state/secret_key_base")
fi

export RAILS_ENV=native
export PORT="${PORT:-3337}"
export LANG="${LANG:-C.UTF-8}"
export SECRET_KEY_BASE="$(cat "$state/secret_key_base")"
export DATABASE_URL="sqlite3:$state/native.sqlite3"
export BUNDLE_GEMFILE="$app/Gemfile" BUNDLE_PATH=@gems@ BUNDLE_FROZEN=true BUNDLE_WITHOUT=development:test
# The cache the build made, by booting once, read-only like the rest
export BOOTSNAP_CACHE_DIR="$app/tmp/cache" BOOTSNAP_READONLY=1
export OVERBEE_EDITOR=@editor@
# zoneinfo for tzinfo (config/boot.rb), where the machine names none
export TZDIR="${TZDIR:-@tzdata@/share/zoneinfo}"

cd "$app"
@ruby@/bin/ruby bin/rails db:prepare
exec @ruby@/bin/ruby -e 'require "bundler/setup"; load Gem.bin_path("puma", "puma")' -- \
  -C config/puma.rb -b "tcp://127.0.0.1:$PORT"
