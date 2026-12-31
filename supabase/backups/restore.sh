#!/bin/bash
# Puts a backup into a NEW, empty Supabase project. Needs Docker open. Run it from this folder's
# repository:  bash supabase/backups/restore.sh ~/Downloads/kanbarn-2027-01-01-0323.tar.gz.enc
# It asks for the backup password, then the new project's Session pooler address.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; file="${1:?Say which backup file to use}"
open="$(mktemp -d)"; trap 'rm -rf "$open"' EXIT
[ -n "${BACKUP_PASSWORD:-}" ] || { read -rsp "Backup password: " BACKUP_PASSWORD; echo; }; export BACKUP_PASSWORD
openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -md sha256 -pass env:BACKUP_PASSWORD -in "$file" 2>/dev/null | tar -xzf - -C "$open" 2>/dev/null \
  || { echo "That password doesn't open this file."; exit 1; }
[ -n "${DATABASE_URL:-}" ] || { read -rsp "The new project's Session pooler address, with its password: " DATABASE_URL; echo; }; export DATABASE_URL
sql() { docker run --rm -i --network "${NETWORK:-bridge}" -v "$open:/backup:ro" -e DATABASE_URL postgres:17-alpine sh -c 'exec psql "$DATABASE_URL" -v ON_ERROR_STOP=1 "$@"' psql "$@"; }

# Never write over a project that's in use.
if [ "$(sql -At -c "select to_regclass('public.teams') is not null or exists (select 1 from auth.users)")" != f ]; then
  echo "That project isn't empty, so nothing was changed. Use a new one."; exit 1
fi
# Backups don't hold the rules on stored files or the live updates list, so those come from schema.sql.
awk '/^create policy .* on storage\.objects/{on=1} on{print} on&&/;[ \t]*$/{on=0}' "$here/../schema.sql" > "$open/files.sql"
# roles.sql is left out: it only holds settings that every project has and only Supabase may change.
sql -q --single-transaction -f /backup/schema.sql -c 'set session_replication_role = replica' \
  -f /backup/data.sql -c 'set session_replication_role = origin' -f /backup/files.sql \
  -c "do \$\$ begin if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'teams') then alter publication supabase_realtime add table public.teams; end if; end \$\$" > /dev/null
sql -At -c "select 'Restored ' || (select count(*) from auth.users) || ' accounts, ' || (select count(*) from public.teams) || ' teams, ' || (select count(*) from public.boards) || ' boards and ' || (select count(*) from public.tickets) || ' tickets.'"
