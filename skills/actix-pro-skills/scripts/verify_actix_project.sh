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

echo "==> [1/7] Checking formatting (cargo fmt --check)"
cargo fmt --check

echo "==> [2/7] Running strict lints (cargo clippy --all-targets -- -D warnings)"
cargo clippy --all-targets -- -D warnings

echo "==> [3/7] Running tests (cargo test)"
cargo test

echo "==> [4/7] Checking for unsafe std::env::set_var in tests/"
if [[ -d tests ]] && grep -rn "std::env::set_var" tests/ >/dev/null 2>&1; then
  echo "WARNING: Found std::env::set_var in tests/ (unsafe in Rust 2024). Use AppConfig::for_testing() instead." >&2
  grep -rn "std::env::set_var" tests/ >&2
  exit 1
fi
echo "OK: No std::env::set_var found in tests/"

echo "==> [5/7] Checking for direct libsql imports/usage outside src/db/"
# Match crate-level libsql usage as a whole identifier:
#   use libsql / use ::libsql / libsql:: / extern crate libsql
# Ignore comment-only // lines and identifiers that merely contain "libsql"
# (e.g. mylibsql). Usage inside src/db/ is allowed.
LIBSQL_CRATE_RE='((^|[^[:alnum:]_])(::)?libsql::)|((^|[^[:alnum:]_])use[[:space:]]+(::)?libsql([^[:alnum:]_]|$))|(extern[[:space:]]+crate[[:space:]]+libsql([^[:alnum:]_]|$))'

libsql_rs_files=()
if [[ -d src ]]; then
  while IFS= read -r -d '' libsql_file; do
    libsql_rs_files+=("${libsql_file}")
  done < <(find src -type f -name '*.rs' ! -path 'src/db/*' -print0)
fi
for libsql_dir in tests examples benches; do
  if [[ -d "${libsql_dir}" ]]; then
    while IFS= read -r -d '' libsql_file; do
      libsql_rs_files+=("${libsql_file}")
    done < <(find "${libsql_dir}" -type f -name '*.rs' -print0)
  fi
done

libsql_hits=""
if [[ ${#libsql_rs_files[@]} -gt 0 ]]; then
  for libsql_file in "${libsql_rs_files[@]}"; do
    while IFS= read -r libsql_match; do
      [[ -z "${libsql_match}" ]] && continue
      libsql_content="${libsql_match#*:}"
      libsql_trimmed="${libsql_content#"${libsql_content%%[![:space:]]*}"}"
      if [[ "${libsql_trimmed}" == //* ]]; then
        continue
      fi
      libsql_hits+="${libsql_file}:${libsql_match}"$'\n'
    done < <(grep -nE "${LIBSQL_CRATE_RE}" "${libsql_file}" || true)
  done
fi

if [[ -n "${libsql_hits}" ]]; then
  echo "WARNING: Found direct libsql crate usage outside src/db/. Keep libsql inside the private src/db/ backend." >&2
  printf '%s' "${libsql_hits}" >&2
  exit 1
fi
echo "OK: No direct libsql crate usage outside src/db/"

echo "==> [6/7] Checking .dockerignore hygiene (if present)"
if [[ -f .dockerignore ]]; then
  if grep -qx '\*' .dockerignore; then
    echo "OK: .dockerignore uses deny-all whitelist (*)"
  else
    echo "WARNING: .dockerignore does not start with deny-all '*' whitelist" >&2
  fi
else
  echo "SKIP: No .dockerignore present"
fi

echo "==> [7/7] Validating docker-compose.yml (if present and docker is available)"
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
