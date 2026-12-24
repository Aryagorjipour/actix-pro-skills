#!/usr/bin/env bash
set -euo pipefail

# Local, read-only quality gate for Actix Web 4 projects.
# Makes zero network calls and performs zero destructive edits.

PROJECT_DIR="${1:-.}"

if [[ ! -f "${PROJECT_DIR}/Cargo.toml" ]]; then
  echo "ERROR: No Cargo.toml found in '${PROJECT_DIR}'" >&2
  exit 1
fi

echo "==> Checking Actix Web project in: ${PROJECT_DIR}"
cd "${PROJECT_DIR}"

echo "==> [1/6] Checking formatting (cargo fmt --check)"
cargo fmt --check

echo "==> [2/6] Running strict lints (cargo clippy --all-targets -- -D warnings)"
cargo clippy --all-targets -- -D warnings

echo "==> [3/6] Running tests (cargo test)"
cargo test

echo "==> [4/6] Checking for unsafe std::env::set_var in tests/"
if [[ -d tests ]] && grep -rn "std::env::set_var" tests/ >/dev/null 2>&1; then
  echo "WARNING: Found std::env::set_var in tests/ (unsafe in Rust 2024). Use AppConfig::for_testing() instead." >&2
  grep -rn "std::env::set_var" tests/ >&2
  exit 1
fi
echo "OK: No std::env::set_var found in tests/"

echo "==> [5/6] Checking .dockerignore hygiene (if present)"
if [[ -f .dockerignore ]]; then
  if grep -qx '\*' .dockerignore; then
    echo "OK: .dockerignore uses deny-all whitelist (*)"
  else
    echo "WARNING: .dockerignore does not start with deny-all '*' whitelist" >&2
  fi
else
  echo "SKIP: No .dockerignore present"
fi

echo "==> [6/6] Validating docker-compose.yml (if present and docker is available)"
if [[ -f docker-compose.yml ]]; then
  if command -v docker >/dev/null 2>&1; then
    docker compose config -q
    echo "OK: docker-compose.yml syntax is valid"
  else
    echo "SKIP: docker CLI not installed"
  fi
else
  echo "SKIP: No docker-compose.yml present"
fi

echo "==> All checks passed!"
