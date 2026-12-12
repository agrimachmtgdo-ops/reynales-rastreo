-- Fase 0 · parte C · Simula pg_cron, pg_net y Vault para las pruebas de base nueva (415_base_nueva.sh).
-- Solo se usa en las bases de prueba que arma 415 (nunca en la base de pruebas de siempre ni en Supabase).
-- Las migraciones preguntan por pg_extension: aquí se registran las dos extensiones a mano
-- (allow_system_table_mods existe solo para el superusuario y solo en esta sesión).
set allow_system_table_mods = on;

create schema cron;
create table cron.job (
  jobid    bigserial primary key,
  schedule text not null,
  command  text not null,
  nodename text not null default 'localhost',
  nodeport integer not null default 5432,
  database text not null default current_database(),
  username text not null default current_user,
  active   boolean not null default true,
  jobname  text,
  unique (jobname, username)
);
-- Como pg_cron 1.6: con el mismo nombre (y usuario) actualiza horario y comando, conserva jobid y active
-- (on conflict ... do update set schedule, command, database).
create function cron.schedule(job_name text, schedule text, command text) returns bigint
language plpgsql as $$
declare
  v_id bigint;
begin
  insert into cron.job (jobname, schedule, command) values (job_name, schedule, command)
  on conflict (jobname, username) do update set schedule = excluded.schedule, command = excluded.command
  returning jobid into v_id;
  return v_id;
end $$;
-- Como pg_cron: cambia solo lo que se le pasa (null = se deja como está); no toca active si no se le pasa.
create function cron.alter_job(job_id bigint, schedule text default null, command text default null,
                               database text default null, username text default null, active boolean default null)
returns void language plpgsql as $$
begin
  update cron.job j
     set schedule = coalesce(alter_job.schedule, j.schedule), command = coalesce(alter_job.command, j.command),
         database = coalesce(alter_job.database, j.database), username = coalesce(alter_job.username, j.username),
         active = coalesce(alter_job.active, j.active)
   where j.jobid = job_id;
  if not found then raise exception 'could not find valid entry for job %', job_id; end if;
end $$;
create function cron.unschedule(job_id bigint) returns boolean
language plpgsql as $$
begin
  delete from cron.job where jobid = job_id;
  if not found then raise exception 'could not find valid entry for job %', job_id; end if;
  return true;
end $$;
create function cron.unschedule(job_name text) returns boolean
language plpgsql as $$
begin
  delete from cron.job where jobname = job_name and username = current_user;
  if not found then raise exception 'could not find valid entry for job %', job_name; end if;
  return true;
end $$;

-- pg_net: guarda cada llamada para poder revisar la dirección que usó una tarea.
create schema net;
create table net.llamadas (id bigserial primary key, url text, headers jsonb, body jsonb, timeout_milliseconds integer);
create function net.http_post(url text, body jsonb default '{}'::jsonb, params jsonb default '{}'::jsonb,
                              headers jsonb default '{"Content-Type": "application/json"}'::jsonb,
                              timeout_milliseconds integer default 5000) returns bigint
language plpgsql as $$
declare
  v_id bigint;
begin
  if url is null then raise exception 'net.http_post sin dirección'; end if;
  insert into net.llamadas (url, headers, body, timeout_milliseconds) values (url, headers, body, timeout_milliseconds)
  returning id into v_id;
  return v_id;
end $$;

insert into pg_extension (oid, extname, extowner, extnamespace, extrelocatable, extversion)
values (pg_nextoid('pg_extension', 'oid', 'pg_extension_oid_index'), 'pg_cron', 10, 'cron'::regnamespace, false, '1.6'),
       (pg_nextoid('pg_extension', 'oid', 'pg_extension_oid_index'), 'pg_net', 10, 'net'::regnamespace, false, '0.14');

-- Vault (sin cifrar: es una prueba).
create schema vault;
create table vault.secrets (
  id          uuid primary key default gen_random_uuid(),
  name        text unique,
  description text not null default '',
  secret      text not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create view vault.decrypted_secrets as
  select id, name, description, secret, secret as decrypted_secret, created_at, updated_at from vault.secrets;
create function vault.create_secret(new_secret text, new_name text default null, new_description text default '',
                                    new_key_id uuid default null) returns uuid
language sql as $$
  insert into vault.secrets (secret, name, description) values (new_secret, new_name, coalesce(new_description, ''))
  returning id
$$;
create function vault.update_secret(secret_id uuid, new_secret text default null, new_name text default null,
                                    new_description text default null, new_key_id uuid default null) returns void
language sql as $$
  update vault.secrets
     set secret = coalesce(new_secret, secret), name = coalesce(new_name, name),
         description = coalesce(new_description, description), updated_at = now()
   where id = secret_id
$$;
