#!/usr/bin/env bash
#
# Build and upload one lambda/api/<func> zip. Factored out of
# build-api.sh so build-api.sh can run multiple of these in parallel
# under xargs -P. See build-api.sh for the determinism rationale.
#
# Each function zip is self-contained: third-party deps from
# requirements.txt and helper.py (when imported) are bundled at the
# zip root. No Lambda layers.
#
# Caller must:
#   - cd to lambda/api/ before invoking
#   - set TF_VAR_CONTROL_DOMAIN
#   - have AWS credentials available (the OIDC default chain in CI)
#
# Usage:
#   build-api-one.sh <func_dir>
#
# Args:
#   func_dir  Directory name (not path) under lambda/api/, e.g. "list".

set -euo pipefail

FUNC="${1:?function dir required}"
AWS_S3_BUCKET="admin.${TF_VAR_CONTROL_DOMAIN}"

# Bucket ownership is verified once by build-api.sh (the canonical caller)
# before it fans this script out; see .github/scripts/verify-bucket-owner.sh.

export SOURCE_DATE_EPOCH=946684800
export PYTHONDONTWRITEBYTECODE=1

[ -d "${FUNC}" ] || { echo "[build-api-one] missing dir ${FUNC}" >&2; exit 1; }

pushd "${FUNC}" >/dev/null

# Function build. The zip is extracted to /var/task/, which is on
# sys.path; deps and helper.py therefore go at the zip root, not
# under a python/ subdir. Staged in ./build/ so reruns do not leave
# cruft in the source tree.
#
# Every *.py at the function dir root is shipped (function.py plus
# any sibling modules like healthchecks_iac/config.py that the
# handler imports). requirements.txt is intentionally excluded - it
# is a build input, not runtime code.
rm -rf ./build
mkdir -p ./build
find . -maxdepth 1 -type f -name '*.py' -exec cp {} ./build/ \;
# Only invoke pip when there is a real requirement (a non-blank,
# non-comment line); a whitespace-only requirements.txt would otherwise
# make pip error. --require-hashes makes a missing or mismatched hash fail
# the build instead of silently shipping a drifted wheel, so errors are
# no longer swallowed.
if grep -qE '^[[:space:]]*[^[:space:]#]' requirements.txt 2>/dev/null; then
  pip install --no-compile --require-hashes -r requirements.txt -t ./build
fi
if grep -qE '^[[:space:]]*(from|import)[[:space:]]+compose' function.py 2>/dev/null; then
  cp ../_shared/compose.py ./build/compose.py
fi
# compose.py itself imports helper, so scan the staged copy too: a handler
# that only imports compose still needs helper.py in its zip.
if grep -qE '^[[:space:]]*(from|import)[[:space:]]+helper' function.py ./build/compose.py 2>/dev/null; then
  cp ../_shared/helper.py ./build/helper.py
  # helper.py imports imap_session, which imports imap_pool (the Lambda IMAP
  # connection layer), so both ship in every zip that carries helper.py.
  cp ../_shared/imap_session.py ./build/imap_session.py
  cp ../_shared/imap_pool.py ./build/imap_pool.py
fi
if grep -qE '^[[:space:]]*(from|import)[[:space:]]+admin_limits' function.py 2>/dev/null; then
  cp ../_shared/admin_limits.py ./build/admin_limits.py
fi
# The agent-grant endpoints and the /mcp authorizer share agent_grants (token
# format, hashing, the cabal-agent-grants row shape); stdlib(+boto3) only, like
# admin_limits.py.
if grep -qE '^[[:space:]]*(from|import)[[:space:]]+agent_grants' function.py 2>/dev/null; then
  cp ../_shared/agent_grants.py ./build/agent_grants.py
fi
# The agent access settings endpoints and the /mcp authorizer share
# agent_access (the per-user switch and the OAuth agent rows in
# cabal-agent-access); it imports agent_grants, so that ships with it.
if grep -qE '^[[:space:]]*(from|import)[[:space:]]+agent_access' function.py 2>/dev/null; then
  cp ../_shared/agent_access.py ./build/agent_access.py
  cp ../_shared/agent_grants.py ./build/agent_grants.py
fi
# The /mcp authorizer verifies Cognito access tokens from the MCP OAuth
# sign-in through agent_oauth; stdlib only, like agent_grants.py.
if grep -qE '^[[:space:]]*(from|import)[[:space:]]+agent_oauth' function.py 2>/dev/null; then
  cp ../_shared/agent_oauth.py ./build/agent_oauth.py
fi
# The address-mutation handlers publish the address_changed SNS event through
# address_events; stdlib(+boto3) only, like admin_limits.py, so it ships even in
# the zips whose requirements.txt is empty.
if grep -qE '^[[:space:]]*(from|import)[[:space:]]+address_events' function.py 2>/dev/null; then
  cp ../_shared/address_events.py ./build/address_events.py
fi
# process_dmarc imports imap_session directly (login-only dmarc-user dial,
# no helper.py); ship it plus its imap_pool dependency for any such handler.
if grep -qE '^[[:space:]]*(from|import)[[:space:]]+imap_session' function.py 2>/dev/null; then
  cp ../_shared/imap_session.py ./build/imap_session.py
  cp ../_shared/imap_pool.py ./build/imap_pool.py
fi
# The RSS fetcher and (from phase 3) the RSS API share the rss_* modules:
# URL normalizer, guarded HTTP fetch, feed parser, cadence math. They import
# only each other, the stdlib, and the third-party pins in the consuming
# function's requirements.txt; ship the whole set whenever any is imported.
# Every sibling module is scanned, not just function.py: in mcp the import is
# in feed_tools.py.
if grep -qE '^[[:space:]]*(from|import)[[:space:]]+rss_' ./*.py 2>/dev/null; then
  cp ../_shared/rss_*.py ./build/
fi
# send imports smtp_session (private-submission dial); stdlib-only module.
if grep -qE '^[[:space:]]*(from|import)[[:space:]]+smtp_session' function.py 2>/dev/null; then
  cp ../_shared/smtp_session.py ./build/smtp_session.py
fi
# send records who sent what and mcp checks it (in its verified_tool.py), both
# through sent_record; stdlib-only module.
if grep -qE '^[[:space:]]*(from|import)[[:space:]]+sent_record' ./*.py 2>/dev/null; then
  cp ../_shared/sent_record.py ./build/sent_record.py
fi
# fetch_bimi rasterizes BIMI SVG logos to PNG with a bundled static resvg
# binary (fetched + sha256-verified at build time, not committed). It ships
# at the zip root so the handler can exec /var/task/resvg. resvg only has a
# linux-x86_64 build, so this Lambda is x86_64 (terraform .../call/lambda.tf).
# app.yml builds every zip on an arm64 runner, though, so pip would install
# arm64 builds of any compiled dependency this function gained, and its
# imports would break at runtime. Fail the build instead: its pip closure
# must stay pure python.
if [ "${FUNC}" = "fetch_bimi" ]; then
  compiled=$(find ./build -type f \( -name '*.so' -o -name '*.so.*' \) -print)
  if [ -n "${compiled}" ]; then
    echo "[build-api-one] ${FUNC} runs on x86_64, but its dependencies include compiled code built for this runner:" >&2
    echo "${compiled}" >&2
    exit 1
  fi
  # cwd here is lambda/api/<FUNC>, so the repo root is three levels up.
  ../../../.github/scripts/fetch-resvg.sh ./build/resvg
fi

pushd ./build >/dev/null
find . -depth -name '__pycache__' -type d -exec rm -rf {} + 2>/dev/null || true
find . -name '*.pyc' -delete 2>/dev/null || true
find . -name 'direct_url.json' -delete 2>/dev/null || true
find . -type d -exec chmod 0755 {} +
find . -type f -exec chmod 0644 {} +
# The bundled resvg binary must stay executable in the zip (Lambda preserves
# the stored unix mode); the blanket 0644 above would otherwise strip it.
[ -f resvg ] && chmod 0755 resvg
find . -exec touch -h -d "@${SOURCE_DATE_EPOCH}" {} +
find . -type f -print | LC_ALL=C sort | zip -X -D -@ ../../"${FUNC}.zip" >/dev/null
popd >/dev/null
rm -rf ./build

popd >/dev/null

openssl dgst -sha256 -binary "${FUNC}.zip" | openssl enc -base64 | tr -d "\n" > "${FUNC}.zip.base64sha256"
aws s3 cp "${FUNC}.zip.base64sha256" "s3://${AWS_S3_BUCKET}/lambda/${FUNC}.zip.base64sha256" --no-progress --acl private --content-type text/plain
aws s3 cp "${FUNC}.zip" "s3://${AWS_S3_BUCKET}/lambda/${FUNC}.zip" --no-progress --acl private

# Build-provenance manifest (sha256 + git commit + builder identity) next
# to the zip in S3. See .github/scripts/emit-lambda-manifest.sh.
../../.github/scripts/emit-lambda-manifest.sh "${FUNC}" "${FUNC}.zip" "${AWS_S3_BUCKET}"
