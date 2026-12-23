#!/usr/bin/env bash
# Isolate the HTTP fixture and disposable credentials from the application.
set -euo pipefail
cd "$(dirname "$0")/.."
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/target}"
tmp=$(mktemp -d)
cp Cargo.toml Cargo.lock "$tmp/"
cp -r src "$tmp/"
cp qa/local_qa.rs "$tmp/src/"
printf '\n#[cfg(test)] mod local_qa;\n' >> "$tmp/src/main.rs"
node qa/mock.cjs &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true; rm -rf "$tmp"' EXIT
sleep 1
kill -0 "$pid"
cd "$tmp"
unset FIREBASE_PROJECT_ID FIREBASE_PRIVATE_KEY FIREBASE_CLIENT_EMAIL
export AWS_EC2_METADATA_DISABLED=true NO_PROXY=127.0.0.1
export SESSION_SECRET=local-qa-session-only-00000000000000000000000
export QR_HMAC_SECRET=local-qa-qr-only-00000000000000000000000
cargo test --locked --offline local_qa -- --nocapture
