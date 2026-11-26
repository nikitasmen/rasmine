#!/bin/sh
# Sync documents under /srv/files into the Open WebUI "Files" knowledge base (RAG). Local only: talks to 127.0.0.1.
# Setup: Open WebUI > Settings > Account > API keys, then add OWUI_TOKEN=sk-... to scripts/.env (gitignored).
# Needs: curl, jq (apt install jq). Safe to re-run: only new/changed files upload. Cron example:
#   0 4 * * * /srv/scripts/rag-sync.sh >> /var/log/rag-sync.log 2>&1
# ponytail: deleted files are not removed from the KB, and filenames with newlines are unsupported.
# ponytail: images are skipped (text RAG can't read them); add OCR/vision later if needed.
# shellcheck source=/dev/null
. /srv/scripts/.env
: "${OWUI_TOKEN:?set OWUI_TOKEN in scripts/.env}"
URL=${OWUI_URL:-http://127.0.0.1:3002}
ROOT=${RAG_ROOT:-/srv/files}
DIR=/srv/llama/data/rag
mkdir -p "$DIR"; touch "$DIR/state.tsv"   # state: path<TAB>mtime<TAB>file_id

api() { curl -fsS -H "Authorization: Bearer $OWUI_TOKEN" "$@"; }

if [ ! -s "$DIR/kb" ]; then
  api -X POST -H 'Content-Type: application/json' \
    -d '{"name":"Files","description":"Documents from /srv/files"}' \
    "$URL/api/v1/knowledge/create" | jq -r .id > "$DIR/kb"
fi
KB=$(cat "$DIR/kb")
[ -n "$KB" ] && [ "$KB" != null ] || { rm -f "$DIR/kb"; echo "could not create knowledge base" >&2; exit 1; }

# Documents only, no hidden files/dirs, no obvious secrets, max 20MB.
find "$ROOT" -type f -size -20480k ! -path '*/.*' \
  ! -iname '*.key' ! -iname '*.pem' ! -iname 'id_*' ! -iname '*.kdbx' ! -iname '*.gpg' \
  \( -iname '*.pdf' -o -iname '*.txt' -o -iname '*.md' -o -iname '*.docx' -o -iname '*.doc' \
     -o -iname '*.pptx' -o -iname '*.xlsx' -o -iname '*.csv' -o -iname '*.json' -o -iname '*.yml' \
     -o -iname '*.yaml' -o -iname '*.toml' -o -iname '*.log' -o -iname '*.py' -o -iname '*.js' \
     -o -iname '*.ts' -o -iname '*.sh' -o -iname '*.html' -o -iname '*.epub' -o -iname '*.rst' \) |
while IFS= read -r f; do
  mt=$(stat -c %Y "$f")
  old=$(P=$f awk -F'\t' '$1==ENVIRON["P"]{print $2" "$3}' "$DIR/state.tsv")
  [ "${old%% *}" = "$mt" ] && continue
  if [ -n "$old" ]; then   # changed file: drop the previous copy first
    oid=${old#* }
    api -X POST -H 'Content-Type: application/json' -d "$(jq -n --arg i "$oid" '{file_id:$i}')" \
      "$URL/api/v1/knowledge/$KB/file/remove" >/dev/null || true
    api -X DELETE "$URL/api/v1/files/$oid" >/dev/null || true
  fi
  # synchronous processing: the call returns once the file is embedded (slow on a Pi, that's expected)
  id=$(api -F "file=@$f" "$URL/api/v1/files/?process_in_background=false" | jq -r .id) || id=
  if [ -z "$id" ] || [ "$id" = null ]; then echo "FAILED upload: $f" >&2; continue; fi
  api -X POST -H 'Content-Type: application/json' -d "$(jq -n --arg i "$id" '{file_id:$i}')" \
    "$URL/api/v1/knowledge/$KB/file/add" >/dev/null || echo "FAILED add (duplicate content?): $f" >&2
  # record either way so a failing file is not retried on every run
  P=$f awk -F'\t' '$1!=ENVIRON["P"]' "$DIR/state.tsv" > "$DIR/state.tmp"
  printf '%s\t%s\t%s\n' "$f" "$mt" "$id" >> "$DIR/state.tmp" && mv "$DIR/state.tmp" "$DIR/state.tsv"
  echo "synced: $f"
done
