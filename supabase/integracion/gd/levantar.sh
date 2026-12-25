#!/usr/bin/env bash
# Supabase aislado para las pruebas de integración de gestión documental: los servicios oficiales (Postgres, Auth, PostgREST y Storage) en
# contenedores de este equipo. No usa la nube, no conoce ninguna base de la empresa y las claves son al azar, solo para esta corrida.
# Uso: bash supabase/integracion/gd/levantar.sh  →  deja las claves en $GD_DIR/entorno (por defecto /tmp/gd-integracion). Requiere docker, psql, node.
set -euo pipefail
cd "$(dirname "$0")"; AQUI=$PWD; export GD_DIR=${GD_DIR:-/tmp/gd-integracion}; mkdir -p "$GD_DIR"
PW=$(openssl rand -hex 16); JS=$(openssl rand -hex 32)
ficha() { ROL=$1 JS=$JS node -e 'const c=require("crypto"),b=x=>Buffer.from(JSON.stringify(x)).toString("base64url"),n=Math.floor(Date.now()/1e3),h=b({alg:"HS256",typ:"JWT"})+"."+b({role:process.env.ROL,iss:"supabase",iat:n,exp:n+864e3});console.log(h+"."+c.createHmac("sha256",process.env.JS).update(h).digest("base64url"))'; }
ANON=$(ficha anon); SRV=$(ficha service_role); DB=127.0.0.1:54322/postgres
( umask 077; printf 'export GD_ANON=%s GD_SERVICIO=%s GD_JWT=%s GD_URL=http://127.0.0.1:54321 GD_BASE=postgres://postgres:%s@%s\n' "$ANON" "$SRV" "$JS" "$PW" "$DB" > "$GD_DIR/entorno" )
for c in gd-db gd-auth gd-rest gd-storage; do docker rm -f $c > /dev/null 2>&1 || true; done
[ -f "$GD_DIR/pasarela.pid" ] && kill "$(cat "$GD_DIR/pasarela.pid")" 2> /dev/null || true
docker run -d --name gd-db --network host -e POSTGRES_HOST=/var/run/postgresql -e PGPORT=54322 -e POSTGRES_PORT=54322 -e PGPASSWORD=$PW -e POSTGRES_PASSWORD=$PW -e POSTGRES_DB=postgres -e JWT_EXP=3600 \
  supabase/postgres:17.6.1.136 postgres -c config_file=/etc/postgresql/postgresql.conf -c log_min_messages=fatal -c port=54322 > /dev/null
A="psql -X -q -v ON_ERROR_STOP=1 postgres://supabase_admin:$PW@$DB"
for _ in $(seq 60); do $A -c 'alter user authenticator password '"'$PW'"'; alter user supabase_auth_admin password '"'$PW'"'; alter user supabase_storage_admin password '"'$PW'"';' > /dev/null 2>&1 && docker exec gd-db pg_isready -q -h localhost -p 54322 && break; sleep 1; done
sleep 1; $A -c 'select 1' > /dev/null
docker run -d --name gd-auth --network host -e GOTRUE_API_HOST=127.0.0.1 -e GOTRUE_API_PORT=54325 -e API_EXTERNAL_URL=http://127.0.0.1:54321 -e GOTRUE_DB_DRIVER=postgres -e GOTRUE_DB_DATABASE_URL=postgres://supabase_auth_admin:$PW@$DB \
  -e GOTRUE_SITE_URL=http://127.0.0.1:5490 -e GOTRUE_JWT_ADMIN_ROLES=service_role -e GOTRUE_JWT_AUD=authenticated -e GOTRUE_JWT_DEFAULT_GROUP_NAME=authenticated -e GOTRUE_JWT_EXP=3600 -e GOTRUE_JWT_SECRET=$JS -e GOTRUE_EXTERNAL_EMAIL_ENABLED=true \
  -e GOTRUE_MAILER_AUTOCONFIRM=true supabase/gotrue:v2.200.0 > /dev/null
docker run -d --name gd-storage --network host -e SERVER_HOST=127.0.0.1 -e SERVER_PORT=54326 -e ANON_KEY=$ANON -e SERVICE_KEY=$SRV -e AUTH_JWT_SECRET=$JS -e DATABASE_URL=postgres://supabase_storage_admin:$PW@$DB -e STORAGE_PUBLIC_URL=http://127.0.0.1:54321 \
  -e REQUEST_ALLOW_X_FORWARDED_PATH=true -e FILE_SIZE_LIMIT=52428800 -e STORAGE_BACKEND=file -e GLOBAL_S3_BUCKET=local -e FILE_STORAGE_BACKEND_PATH=/var/lib/storage -e TENANT_ID=local -e REGION=local -e ENABLE_IMAGE_TRANSFORMATION=false supabase/storage-api:v1.112.8 > /dev/null
for u in 54325/health 54326/status; do for _ in $(seq 60); do curl -sf -o /dev/null http://127.0.0.1:$u && break; sleep 1; done; done
# Todas las migraciones, en su orden, como en un proyecto nuevo.
n=0; for f in "$AQUI"/../../migrations/*.sql; do psql -X -q -1 -v ON_ERROR_STOP=1 "postgres://postgres:$PW@$DB" -f "$f" > "$GD_DIR/migracion.log" 2>&1 || { echo "Falló $(basename "$f")"; grep -E 'ERROR|DETAIL' "$GD_DIR/migracion.log"; exit 1; }; n=$((n+1)); done
docker run -d --name gd-rest --network host -e PGRST_DB_URI=postgres://authenticator:$PW@$DB -e PGRST_DB_SCHEMAS=public -e PGRST_DB_ANON_ROLE=anon -e PGRST_DB_EXTRA_SEARCH_PATH=public,extensions -e PGRST_SERVER_HOST=127.0.0.1 -e PGRST_SERVER_PORT=54324 -e PGRST_JWT_SECRET=$JS postgrest/postgrest:v14.18 > /dev/null
nohup node "$AQUI/pasarela.mjs" > "$GD_DIR/pasarela.log" 2>&1 & echo $! > "$GD_DIR/pasarela.pid"
for _ in $(seq 60); do [ "$(curl -s -o /dev/null -w '%{http_code}' -H "apikey: $ANON" -H "Authorization: Bearer $ANON" http://127.0.0.1:54321/rest/v1/)" = 200 ] && break; sleep 1; done
echo "Listo: $n migraciones aplicadas. Claves de esta corrida en $GD_DIR/entorno"
