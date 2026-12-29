# A staging overbee, in a container (config/environments/staging.rb), as on
# an abridge/dokku staging VM. Production isn't built from this: it runs as
# nax's user service, from the nix flake (bin/deploy_on_server).
FROM ruby:4.0.10

# tmux, git and diff, which overbee runs on its own machine
RUN apt-get update -qq \
 && apt-get install -y --no-install-recommends tmux git diffutils libsqlite3-dev libyaml-dev \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# gems on their own, so a change to the app doesn't reinstall them
COPY Gemfile Gemfile.lock /app/
RUN bundle config set deployment 'true' \
 && bundle config set without 'development test' \
 && bundle install

COPY . /app

# Tailwind and the digested assets, booting without the secrets
RUN RAILS_ENV=production SECRET_KEY_BASE_DUMMY=1 bin/rails assets:precompile

ENV RAILS_ENV=staging LANG=C.UTF-8 PORT=3000
EXPOSE 3000

# db:prepare, then Puma
CMD ["bin/server"]
