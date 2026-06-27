#!/usr/bin/env bash
set -euo pipefail

OWNER="${GITHUB_OWNER:-gargi1991}"
REPO="${GITHUB_REPO:-gargi1991.github.io}"
BRANCH="${GITHUB_BRANCH:-main}"
API="https://api.github.com"

if [[ -z "${GITHUB_TOKEN:-}" ]]; then
  echo "Set GITHUB_TOKEN to a GitHub PAT with repo administration, contents, and Pages write access." >&2
  exit 1
fi

workdir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
curl_config="$(mktemp)"
askpass="$(mktemp)"
cleanup() {
  rm -f "$curl_config" "$askpass"
}
trap cleanup EXIT

chmod 600 "$curl_config" "$askpass"
cat >"$curl_config" <<EOF
header = "Authorization: Bearer ${GITHUB_TOKEN}"
header = "Accept: application/vnd.github+json"
header = "X-GitHub-Api-Version: 2022-11-28"
silent
show-error
fail-with-body
EOF

cat >"$askpass" <<EOF
#!/usr/bin/env bash
case "\$1" in
  *Username*) printf '%s\n' "x-access-token" ;;
  *Password*) printf '%s\n' "${GITHUB_TOKEN}" ;;
  *) printf '\n' ;;
esac
EOF
chmod 700 "$askpass"

api_status() {
  local method="$1"
  local path="$2"
  local data="${3:-}"
  local body_file status
  body_file="$(mktemp)"

  if [[ -n "$data" ]]; then
    status="$(curl --config "$curl_config" \
      -X "$method" \
      -d "$data" \
      -o "$body_file" \
      -w "%{http_code}" \
      "${API}${path}" || true)"
  else
    status="$(curl --config "$curl_config" \
      -X "$method" \
      -o "$body_file" \
      -w "%{http_code}" \
      "${API}${path}" || true)"
  fi

  printf '%s' "$status"
  rm -f "$body_file"
}

repo_status="$(api_status GET "/repos/${OWNER}/${REPO}")"
if [[ "$repo_status" == "404" ]]; then
  echo "Creating ${OWNER}/${REPO}..."
  create_payload="{\"name\":\"${REPO}\",\"description\":\"Personal blog and bio page\",\"private\":false,\"auto_init\":false}"
  create_status="$(api_status POST "/user/repos" "$create_payload")"
  if [[ "$create_status" != "201" ]]; then
    echo "Could not create repository. GitHub API status: ${create_status}" >&2
    exit 1
  fi
elif [[ "$repo_status" != "200" ]]; then
  echo "Could not inspect repository. GitHub API status: ${repo_status}" >&2
  exit 1
fi

cd "$workdir"
if [[ ! -d .git ]]; then
  git init
fi

git checkout -B "$BRANCH"
git add index.html styles.css .nojekyll README.md publish.sh
git config user.name "${GIT_AUTHOR_NAME:-OpenClaw}"
git config user.email "${GIT_AUTHOR_EMAIL:-openclaw@example.local}"

if git diff --cached --quiet; then
  echo "No file changes to commit."
else
  git commit -m "Add personal blog homepage"
fi

git remote remove origin >/dev/null 2>&1 || true
git remote add origin "https://github.com/${OWNER}/${REPO}.git"

echo "Pushing site files to ${OWNER}/${REPO}..."
GIT_ASKPASS="$askpass" GIT_TERMINAL_PROMPT=0 git push -u origin "$BRANCH" --force-with-lease

pages_payload="{\"source\":{\"branch\":\"${BRANCH}\",\"path\":\"/\"}}"
pages_status="$(api_status GET "/repos/${OWNER}/${REPO}/pages")"
if [[ "$pages_status" == "404" ]]; then
  echo "Enabling GitHub Pages..."
  create_pages_status="$(api_status POST "/repos/${OWNER}/${REPO}/pages" "$pages_payload")"
  if [[ "$create_pages_status" != "201" && "$create_pages_status" != "202" ]]; then
    echo "Could not enable Pages. GitHub API status: ${create_pages_status}" >&2
    exit 1
  fi
elif [[ "$pages_status" == "200" ]]; then
  echo "Updating GitHub Pages source..."
  update_pages_status="$(api_status PUT "/repos/${OWNER}/${REPO}/pages" "$pages_payload")"
  if [[ "$update_pages_status" != "204" && "$update_pages_status" != "200" ]]; then
    echo "Could not update Pages. GitHub API status: ${update_pages_status}" >&2
    exit 1
  fi
else
  echo "Could not inspect Pages config. GitHub API status: ${pages_status}" >&2
  exit 1
fi

echo "Done. GitHub Pages should become available at https://${OWNER}.github.io/ after GitHub finishes publishing."
