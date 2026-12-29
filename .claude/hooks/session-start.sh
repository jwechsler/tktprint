#!/bin/bash
# SessionStart hook for Claude Code cloud sessions: installs the Ruby in
# .ruby-version and the gems, creates local config from the examples, and
# prepares the test database, so `bundle exec rspec` works straight away.
# Does nothing on any other machine. Safe to run repeatedly: each step is
# skipped when its result is already there.
set -euo pipefail

if [ "${CLAUDE_CODE_REMOTE:-}" != "true" ]; then
  exit 0
fi

cd "$(dirname "${BASH_SOURCE[0]}")/../.."

log() { echo "[session-start] $*"; }

ruby_version="$(tr -d '[:space:]' < .ruby-version)"
rbenv_root="${RBENV_ROOT:-/opt/rbenv}"
ruby_dir="$rbenv_root/versions/$ruby_version"

# The same prebuilt Ruby that ruby/setup-ruby uses in CI. It has to live at the
# path it was built for, so rbenv gets a link to it.
install_prebuilt_ruby() {
  [ "$(uname -m)" = "x86_64" ] || return 1
  local os_version toolcache url tmp
  os_version="$(. /etc/os-release && echo "$VERSION_ID")"
  toolcache="/opt/hostedtoolcache/Ruby/$ruby_version"
  url="https://github.com/ruby/ruby-builder/releases/download/ruby-$ruby_version/ruby-$ruby_version-ubuntu-$os_version-x64.tar.gz"
  tmp="$(mktemp -d)"
  if curl -fsSL --retry 3 -o "$tmp/ruby.tar.gz" "$url" &&
    mkdir -p "$toolcache" "$rbenv_root/versions" &&
    tar -xzf "$tmp/ruby.tar.gz" -C "$toolcache" &&
    "$toolcache/x64/bin/ruby" -v; then
    ln -sfn "$toolcache/x64" "$ruby_dir"
    rm -rf "$tmp"
  else
    rm -rf "$tmp"
    return 1
  fi
}

if [ ! -x "$ruby_dir/bin/ruby" ]; then
  log "Installing Ruby $ruby_version..."
  if ! install_prebuilt_ruby; then
    log "No prebuilt Ruby $ruby_version; building it (needs cache.ruby-lang.org)..."
    rbenv install --skip-existing "$ruby_version"
  fi
fi
export PATH="$ruby_dir/bin:$PATH"

# Never overwrites: each machine's own config is gitignored
for example in config/*.yml.example; do
  target="${example%.example}"
  if [ ! -e "$target" ]; then
    cp "$example" "$target"
    log "Created $target"
  fi
done

if ! bundle check > /dev/null 2>&1; then
  log "Installing gems..."
  bundle install
fi

# Later schema changes are picked up by maintain_test_schema! in spec/rails_helper.rb
if [ ! -s db/test.sqlite3 ]; then
  log "Preparing the test database..."
  DISABLE_SPRING=1 RAILS_ENV=test bundle exec rails db:create db:schema:load
fi

# Put this Ruby first on PATH for the session's own commands
if [ -n "${CLAUDE_ENV_FILE:-}" ]; then
  echo "export PATH=\"$ruby_dir/bin:\$PATH\"" >> "$CLAUDE_ENV_FILE"
fi

log "Ready: $(ruby -v)"
