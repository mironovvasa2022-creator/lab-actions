#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

for variable in DB_MYSQL_ROOT_PASSWORD DB_MYSQL_PASSWORD DB_POSTGRES_PASSWORD; do
  if [[ ! ${!variable:-} =~ ^[a-zA-Z0-9_-]{16,}$ ]]; then
    echo "$variable: нужен пароль от 16 символов (латиница, цифры, дефис, подчёркивание)." >&2
    exit 1
  fi
done

legacy=(docker compose -f legacy/docker-compose.yml)
prod=(docker compose -f docker-compose.prod.yml)
network=prz4-mattermost-net
default_state="$(dirname "${RUNNER_TEMP:-$PWD/.tmp}")/.prz4-state"
state=${PRZ4_STATE_DIR:-"$default_state"}
docker info >/dev/null
mkdir -p "$state"
state="$(cd "$state" && pwd)"
chmod 700 "$state"

lock="$state/lock"
if ! mkdir "$lock" 2>/dev/null; then
  echo "Миграция уже запущена или после прерывания остался каталог $lock." >&2
  exit 1
fi
temp="$(mktemp -d "$state/run.XXXXXXXX")"
cleanup() {
  local result=$?
  if ((result != 0)); then
    echo "Диагностика сохранена локально в $temp с ограниченным доступом." >&2
  else
    rm -rf "$temp"
  fi
  rmdir "$lock"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

pg() {
  "${prod[@]}" exec -T db-postgres psql -X -v ON_ERROR_STOP=1 -Atq -U mmuser -d mattermost "$@"
}
has_flag() {
  "${prod[@]}" exec -T db-postgres sh -c 'test -f "$PGDATA/$1"' _ "$1"
}
set_flag() {
  "${prod[@]}" exec -T db-postgres sh -ec 'touch "$PGDATA/$1.tmp"; mv "$PGDATA/$1.tmp" "$PGDATA/$1"' _ "$1"
}
wait_for_app() {
  local attempt
  for ((attempt=0; attempt<180; attempt++)); do
    if curl --silent --fail --max-time 3 -D "$temp/ping.headers" \
      http://127.0.0.1:8065/api/v4/system/ping > /dev/null &&
      grep -Fiq "X-Version-Id: $1." "$temp/ping.headers"; then
      return 0
    fi
    sleep 2
  done
  echo 'Mattermost не ответил на проверку API ожидаемой версии.' >&2
  return 1
}
verify_posts() {
  pg -c "SELECT id, encode(convert_to(message, 'UTF8'), 'hex') FROM posts WHERE type = ''" |
    tr '|' '\t' | LC_ALL=C sort > "$temp/actual.tsv"
  "${prod[@]}" exec -T db-postgres sh -ec 'cat "$PGDATA/.migration_posts.tsv"' > "$temp/expected.tsv"
  LC_ALL=C comm -23 "$temp/expected.tsv" "$temp/actual.tsv" > "$temp/missing.tsv"
  if [[ ! -s "$temp/expected.tsv" || -s "$temp/missing.tsv" ]]; then
    echo 'Идентификаторы или тексты сообщений отличаются от исходной базы.' >&2
    return 1
  fi
}

"${prod[@]}" up -d --wait --wait-timeout 180 db-postgres
pg -c 'SELECT 1' >/dev/null

if has_flag .migration_completed; then
  echo 'Бэкап и перенос пропущены: миграция завершена.'
  "${prod[@]}" up -d --remove-orphans
  wait_for_app 12.0.1
  verify_posts
  echo 'API Mattermost отвечает.'
  exit 0
fi

if ! has_flag .data_transferred; then
  if [[ -z "$("${legacy[@]}" ps --status running -q db-mysql)" ]]; then
    echo 'Сначала запустите MySQL из legacy и создайте тестовые сообщения.' >&2
    exit 1
  fi
  "${legacy[@]}" stop mattermost

  echo 'Сохраняю дамп MySQL и список сообщений.'
  "${legacy[@]}" exec -T db-mysql sh -ec '
    export MYSQL_PWD="$MYSQL_ROOT_PASSWORD"
    exec mysqldump -uroot --single-transaction --no-tablespaces --set-gtid-purged=OFF mattermost
  ' > "$temp/mysql.sql"
  test -s "$temp/mysql.sql"
  mv "$temp/mysql.sql" "$state/mysql-backup-$(date -u +%Y%m%dT%H%M%SZ)-$$.sql"

  "${legacy[@]}" exec -T db-mysql sh -ec '
    export MYSQL_PWD="$MYSQL_PASSWORD"
    exec mysql -ummuser -BN mattermost -e "$1"
  ' _ "SELECT Id, LOWER(HEX(Message)) FROM Posts WHERE Type = ''" |
    LC_ALL=C sort > "$temp/source-posts.tsv"
  if [[ $(wc -l < "$temp/source-posts.tsv") -lt 3 ]]; then
    echo 'В MySQL должно быть минимум три пользовательских сообщения.' >&2
    exit 1
  fi
  "${prod[@]}" exec -T db-postgres sh -ec '
    umask 077
    cat > "$PGDATA/.migration_posts.tsv.tmp"
    mv "$PGDATA/.migration_posts.tsv.tmp" "$PGDATA/.migration_posts.tsv"
  ' < "$temp/source-posts.tsv"

  # Только выделенная учебная БД. Маркер выставляется до создания первой схемы.
  current_tables="$(pg -c "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public'")"
  if [[ "$current_tables" != 0 ]] && ! has_flag .migration_in_progress; then
    echo 'В целевой базе уже есть таблицы без признака начала этой миграции.' >&2
    exit 1
  fi
  set_flag .migration_in_progress
  pg -c 'DROP SCHEMA public CASCADE; CREATE SCHEMA public AUTHORIZATION mmuser;' > "$temp/reset.log" 2>&1

  export MYSQL_DSN="mmuser:${DB_MYSQL_PASSWORD}@tcp(db-mysql:3306)/mattermost"
  export PG_DSN="postgres://mmuser:${DB_POSTGRES_PASSWORD}@db-postgres:5432/mattermost?sslmode=disable"
  echo 'Готовлю схему PostgreSQL 9.5.0 и конфигурацию pgloader.'
  # Official, pinned release. Check the archive before using its executable.
  release=https://github.com/mattermost/migration-assist/releases/download/v0.8
  archive=migration-assist-Linux-x86_64.tar.gz
  (
    cd "$temp"
    curl -fsSLo "$archive" "$release/$archive"
    curl -fsSLo checksums "$release/migration-assist_0.8_checksums.txt"
    grep -F "$archive" checksums | shasum -a 256 -c
    tar -xzf "$archive" migration-assist
  )
  pgloader_image=mattermost/mattermost-pgloader:latest
  assist=(docker run --rm --platform linux/amd64 --network "$network"
    -e MYSQL_DSN -e PG_DSN
    -v "$temp/migration-assist:/migration-assist:ro"
    --entrypoint /bin/sh "$pgloader_image" -ec)
  "${assist[@]}" '/migration-assist mysql "$MYSQL_DSN"' > "$temp/mysql-check.log" 2>&1 ||
    { echo 'Проверка MySQL завершилась ошибкой.' >&2; exit 1; }
  "${assist[@]}" '/migration-assist postgres "$PG_DSN" --run-migrations --mattermost-version=9.5.0' > "$temp/schema.log" 2>&1 ||
    { echo 'Не удалось создать схему PostgreSQL.' >&2; exit 1; }
  "${assist[@]}" '/migration-assist pgloader --mysql="$MYSQL_DSN" --postgres="$PG_DSN" --remove-null-chars' > "$temp/migration.load" 2> "$temp/config.log"

  echo 'Переношу данные.'
  if ! docker run --rm --network "$network" --platform linux/amd64 \
    -v "$temp/migration.load:/migration.load:ro" mattermost/mattermost-pgloader:latest \
    pgloader /migration.load > "$temp/pgloader.log" 2>&1 ||
    grep -Eiq '(^|[[:space:]])(ERROR|FATAL|KABOOM)([[:space:]:]|$)' "$temp/pgloader.log"; then
    echo 'pgloader завершил перенос с ошибкой.' >&2
    exit 1
  fi
  "${assist[@]}" '/migration-assist postgres post-migrate --create-indexes "$PG_DSN"' > "$temp/indexes.log" 2>&1 ||
    { echo 'Не удалось восстановить индексы PostgreSQL.' >&2; exit 1; }
  verify_posts
  set_flag .data_transferred
fi

for version in 10.11.0 11.7.3 12.0.1; do
  if has_flag ".upgrade-$version"; then
    continue
  fi
  echo "Обновляю Mattermost до $version."
  MM_VERSION="$version" "${prod[@]}" up -d mattermost
  wait_for_app "$version"
  set_flag ".upgrade-$version"
done
verify_posts
wait_for_app 12.0.1
set_flag .migration_completed
"${prod[@]}" up -d --remove-orphans
wait_for_app 12.0.1
echo 'API отвечает. Идентификаторы и тексты исходных сообщений совпадают.'
