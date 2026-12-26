#!/usr/bin/env bash
# v4.22 batched transactional tracking: add/ensure/remove over JSONL.
set -euo pipefail
NIFT_BIN=${NIFT_BIN:?}
NIFT="$NIFT_BIN"
case "$NIFT" in /*) ;; *) NIFT="$(pwd)/$NIFT";; esac
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
P="$t/site"; mkdir -p "$P/.nift" "$P/content" "$P/templates" "$P/public"
cat >"$P/.nift/config.json" <<'JSON'
{"config":{"content-dir":"content/","content-ext":".html","output-dir":"public/","output-ext":".html","default-template":"templates/template.html","build-threads":1,"incremental-mode":"modified"}}
JSON
cat >"$P/.nift/tracked.json" <<'JSON'
{"tracked":[{"name":"/","title":"Home","template":"templates/template.html"},{"name":"existing","title":"E","template":"templates/template.html"},{"name":"to-remove","title":"R","template":"templates/template.html"}]}
JSON
printf 'T:$[title]|@content\n' >"$P/templates/template.html"
printf 'home\n' >"$P/content/index.html"
printf 'existing\n' >"$P/content/existing.html"
printf 'remove\n' >"$P/content/to-remove.html"
cat >"$t/batch.jsonl" <<'JSONL'
{"op":"add","name":"new-one","title":"One","template":"templates/template.html"}
{"op":"ensure","name":"existing","title":"Ignored","template":"templates/template.html"}
{"op":"remove","name":"to-remove"}
{"op":"add","name":"nested/page","title":"","template":"templates/template.html"}
JSONL
(cd "$P" && "$NIFT" track --batch "$t/batch.jsonl" >/dev/null)
python3 -S - "$P" <<'PY'
import json, pathlib, sys
p=pathlib.Path(sys.argv[1])
entries={e["name"]:e for e in json.loads((p/".nift/tracked.json").read_text())["tracked"]}
assert set(entries)=={"/","existing","new-one","nested/page"}, sorted(entries)
assert entries["new-one"]["title"]=="One", entries["new-one"]
assert entries["nested/page"]["title"]=="", entries["nested/page"]
assert (p/"content/new-one.html").is_file()
assert (p/"content/nested/page.html").is_file()
assert "existing" in entries and "to-remove" not in entries
assert (p/"content/existing.html").is_file()
PY
# Invalid manifest is atomic: no operation applies.
cat >"$t/bad.jsonl" <<'JSONL'
{"op":"add","name":"would-add","title":"","template":"templates/template.html"}
not json
JSONL
if (cd "$P" && "$NIFT" track --batch "$t/bad.jsonl" >/dev/null 2>&1); then
  echo 'invalid batch unexpectedly succeeded' >&2; exit 1
fi
python3 -S - "$P" <<'PY'
import json, pathlib, sys
p=pathlib.Path(sys.argv[1])
names={e["name"] for e in json.loads((p/".nift/tracked.json").read_text())["tracked"]}
assert "would-add" not in names, names
PY
# Duplicate names and path conflicts are refused without changing state.
cat >"$t/conflict.jsonl" <<'JSONL'
{"op":"add","name":"/","title":"Conflict","template":"templates/template.html"}
JSONL
if (cd "$P" && "$NIFT" track --batch "$t/conflict.jsonl" >/dev/null 2>&1); then
  echo 'conflicting batch unexpectedly succeeded' >&2; exit 1
fi
(cd "$P" && "$NIFT" build --all >/dev/null)
grep -q 'T:One|' "$P/public/new-one.html"
test -f "$P/public/nested/page.html" && grep -q 'T:|' "$P/public/nested/page.html"
printf 'PASS v4.22 batch tracking\n'
