#!@shell@
# @name@: this machine's own overbee, the native environment, from the
# package. overbee-server runs the server (bin/server), on 127.0.0.1 and
# $PORT (3337), and overbee-rails runs bin/rails, for a console or a runner,
# on the same database. Its database and secret are in $XDG_DATA_HOME/overbee.
set -eu
# The machine's tools first, then the package's: coreutils, and tmux, git,
# diff and yt-dlp (OVERBEE_TOOLS, which what the server starts gets too)
export PATH="${PATH:+$PATH:}@coreutils@/bin:@tools@/bin"
export OVERBEE_TOOLS=@tools@/bin
app=@app@

export RAILS_ENV=native
export PORT="${PORT:-3337}"
export OVERBEE_DATA_DIR="${OVERBEE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/overbee}"
export OVERBEE_EDITOR=@editor@ OVERBEE_RBBOT_RUBY=@rbbotRuby@
export BUNDLE_GEMFILE="$app/Gemfile" BUNDLE_PATH=@gems@ BUNDLE_FROZEN=true BUNDLE_WITHOUT=development:test
# The cache the build made, by booting once, read-only like the rest
export BOOTSNAP_CACHE_DIR="$app/tmp/cache" BOOTSNAP_READONLY=1
# A UTF-8 locale, which commonmarker wants, and zoneinfo for tzinfo
# (config/boot.rb), where the machine names none
export LANG="${LANG:-C.UTF-8}"
export TZDIR="${TZDIR:-@tzdata@/share/zoneinfo}"

cd "$app"
exec @ruby@/bin/ruby bin/@script@ "$@"
