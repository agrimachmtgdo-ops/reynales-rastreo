# Levanta en local lo mínimo de Supabase para probar archivos de verdad: un PostgreSQL aparte (copia de BASE), storage-api y postgrest en Docker.
# Se incluye con «source»: define levantar, apagar y las direcciones. Solo escucha en 127.0.0.1, con claves inventadas en el momento, y no toca BASE.
# Requiere docker encendido, psql/initdb de la misma versión que BASE y node 22. Imágenes públicas (Docker Hub, las mismas de public.ecr.aws/supabase).
IMG_ARCHIVOS="${IMG_ARCHIVOS:-supabase/storage-api:v1.25.7}"; IMG_DATOS="${IMG_DATOS:-postgrest/postgrest:v12.2.12}"
PG691=${PG691:-55691}; export ARCHIVOS_URL="http://127.0.0.1:${PUERTO_ARCHIVOS:-55692}" DATOS_URL="http://127.0.0.1:${PUERTO_DATOS:-55693}"
DIR691="$(mktemp -d /tmp/almacen691.XXXX)"; export OBJETOS691="$DIR691/objetos"; NOM691="evidencias691-$$"
export CLAVE691="$(node -e 'process.stdout.write(require("crypto").randomBytes(32).toString("hex"))')"
export BD691="postgresql://postgres@127.0.0.1:$PG691/evidencias"
P691=(psql -X -q -t -A -v ON_ERROR_STOP=1 -d "$BD691")
como_pg() { if [ "$(id -u)" = 0 ]; then runuser -u postgres -- "$@"; else "$@"; fi; }
llave() { node -e 'const c=require("crypto"),b=(x)=>Buffer.from(JSON.stringify(x)).toString("base64url");const t=b({alg:"HS256",typ:"JWT"})+"."+b({role:process.argv[1],iss:"prueba",iat:1,exp:4102444800});process.stdout.write(t+"."+c.createHmac("sha256",process.env.CLAVE691).update(t).digest("base64url"))' "$1"; }
archivos_encender() {
  docker run -d --rm --name "$NOM691-archivos" --network host -v "$OBJETOS691:/objetos" -e SERVER_HOST=127.0.0.1 -e SERVER_PORT="${ARCHIVOS_URL##*:}" -e SERVER_ADMIN_PORT=$((PG691 + 5)) \
    -e DATABASE_URL="$BD691" -e DB_INSTALL_ROLES=false -e AUTH_JWT_SECRET="$CLAVE691" -e ANON_KEY="$(llave anon)" -e SERVICE_KEY="$(llave service_role)" \
    -e STORAGE_BACKEND=file -e FILE_STORAGE_BACKEND_PATH=/objetos -e STORAGE_FILE_BACKEND_PATH=/objetos -e STORAGE_S3_BUCKET=pruebas -e STORAGE_S3_REGION=local -e TENANT_ID=pruebas -e UPLOAD_FILE_SIZE_LIMIT=52428800 "$IMG_ARCHIVOS" > /dev/null
  local i; for i in $(seq 60); do curl -sf --noproxy 127.0.0.1 "$ARCHIVOS_URL/status" > /dev/null && return 0; sleep 0.5; done
  echo "FALLÓ: el almacenamiento no arrancó"; docker logs --tail 20 "$NOM691-archivos" 2>&1 | cut -c1-400; return 1
}
apagar() {
  docker rm -f "$NOM691-archivos" "$NOM691-datos" > /dev/null 2>&1 || true
  como_pg "$BIN691/pg_ctl" -D "$DIR691/pg" -m immediate stop > /dev/null 2>&1 || true
  rm -rf "$DIR691"
}
levantar() {
  BIN691="$(pg_config --bindir)"; [ -x "$BIN691/initdb" ] || BIN691="$(ls -d /usr/lib/postgresql/*/bin | tail -1)"
  docker info > /dev/null 2>&1 || { echo "FALLÓ: Docker está apagado (dockerd)"; return 1; }
  mkdir -p "$OBJETOS691"; chmod 755 "$DIR691"; mkdir "$DIR691/pg"; [ "$(id -u)" != 0 ] || chown postgres "$DIR691/pg"
  como_pg "$BIN691/initdb" -D "$DIR691/pg" -U postgres -A trust -E UTF8 --locale=C.UTF-8 > /dev/null
  como_pg "$BIN691/pg_ctl" -D "$DIR691/pg" -w -l "$DIR691/pg/registro" -o "-p $PG691 -c listen_addresses=127.0.0.1 -c unix_socket_directories='$DIR691/pg' -c timezone=America/La_Paz -c fsync=off" start > /dev/null
  psql -X -q -d "postgresql://postgres@127.0.0.1:$PG691/postgres" -c "create role anon nologin" -c "create role authenticated nologin" -c "create role service_role nologin bypassrls" -c "create role authenticator login noinherit" \
    -c "grant anon, authenticated, service_role to authenticator" -c "do \$\$ begin if '$(psql -XAtq -d "$1" -c 'select current_user')' <> 'postgres' then create role \"$(psql -XAtq -d "$1" -c 'select current_user')\"; end if; end \$\$" -c "create database evidencias" -c "grant all on database evidencias to authenticator"
  pg_dump -O -d "$1" | grep -v '^\\\(un\)\?restrict' | psql -X -q -v ON_ERROR_STOP=1 -d "$BD691" > "$DIR691/copia.log" 2>&1 || { echo "FALLÓ: no se pudo copiar la base"; tail -3 "$DIR691/copia.log"; return 1; }
  # El esquema «storage» simulado se cambia por el verdadero (lo arma storage-api); los depósitos y las políticas de las migraciones se vuelven a poner tal cual.
  "${P691[@]}" <<'SQL'
create table public.p691_depositos as select id, name, public, file_size_limit, allowed_mime_types from storage.buckets;
create table public.p691_politicas as select format('create policy %I on storage.%I for %s to %s%s%s', policyname, tablename, cmd, array_to_string(roles, ', '), ' using (' || qual || ')', ' with check (' || with_check || ')') as q from pg_policies where schemaname = 'storage';
drop schema storage cascade;
create schema storage; grant usage on schema storage to anon, authenticated, service_role;
alter default privileges in schema storage grant all on tables to anon, authenticated, service_role;
alter default privileges in schema storage grant all on functions to anon, authenticated, service_role;
SQL
  archivos_encender
  "${P691[@]}" <<'SQL'
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) select * from public.p691_depositos;
do $$ declare r record; begin for r in select q from public.p691_politicas loop execute r.q; end loop; end $$;
drop table public.p691_depositos, public.p691_politicas;
grant usage on schema public, auth to anon, authenticated, service_role;
SQL
  docker run -d --rm --name "$NOM691-datos" --network host -e PGRST_SERVER_HOST=127.0.0.1 -e PGRST_SERVER_PORT="${DATOS_URL##*:}" -e PGRST_DB_URI="postgresql://authenticator@127.0.0.1:$PG691/evidencias" \
    -e PGRST_DB_ANON_ROLE=anon -e PGRST_DB_SCHEMAS=public -e PGRST_JWT_SECRET="$CLAVE691" "$IMG_DATOS" > /dev/null
}
