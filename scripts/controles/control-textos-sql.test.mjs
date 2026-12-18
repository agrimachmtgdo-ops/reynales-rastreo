// Pruebas del control «Textos fijos del SQL frente a valores reales»: node --test scripts/controles/control-textos-sql.test.mjs
import { strict as assert } from 'node:assert';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { controlar, revisarSql, tablasConColumna } from './control-textos-sql.mjs';

const regla = {
  tabla: 'productos', columna: 'presentacion',
  valores: new Set(['Granel', 'Sacos de 40 kg', 'Sacos de 50 kg']), convertir_con: 'presentacion_codigo',
};
const otras = new Set(['lotes_producidos', 'vl_lineas', 'pedidos']);
const revisar = (sql) => revisarSql(sql, regla, otras);

// El error real (vl_precios_lista de 20280328000100_venta_local_vl1.sql).
const ERROR_REAL = `
create function public.vl_precios_lista(p_unidad uuid, p_fecha date default null)
returns table (producto_id uuid, producto text, presentacion text, precio_saco numeric)
language sql stable security definer set search_path = public as $$
  select pr.id, pr.nombre, pr.presentacion,
         (select v.precio_saco from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id limit 1)
    from public.productos pr
   where pr.activo and pr.presentacion in ('saco_50', 'saco_40', 'big_bag_1200') and public.vl_ve()
   order by pr.nombre
$$;`;

test('detecta el error real de vl_precios_lista', () => {
  const h = revisar(ERROR_REAL);
  assert.equal(h.length, 1);
  assert.equal(h[0].linea, 8);
  assert.equal(h[0].literal, 'saco_50, saco_40, big_bag_1200');
  assert.match(h[0].motivo, /pr\.presentacion in .*no son valores reales de productos\.presentacion.*presentacion_codigo/);
});

test('acepta la corrección con presentacion_codigo(...)', () => {
  assert.deepEqual(revisar(ERROR_REAL.replace('pr.presentacion in', 'presentacion_codigo(pr.presentacion) in')), []);
  assert.deepEqual(revisar(ERROR_REAL.replace('pr.presentacion in', 'public.presentacion_codigo( pr.presentacion ) in')), []);
});

test('acepta los valores reales y la comparación con variables', () => {
  assert.deepEqual(revisar(`select 1 from productos p where p.presentacion in ('Sacos de 50 kg', 'Granel');`), []);
  assert.deepEqual(revisar(`select 1 from productos p where p.presentacion = 'Sacos de 40 kg' or p.presentacion is null;`), []);
  assert.deepEqual(revisar(`select 1 from productos p where p.presentacion = v_pres;`), []);
  assert.deepEqual(revisar(`select 1 from productos p where p.presentacion in (select x from y where x = 'saco_50');`), []);
});

test('variable de fila de productos dentro de una función (plpgsql)', () => {
  const sql = `create function f(p uuid) returns void language plpgsql as $$
declare v_prod public.productos%rowtype;
begin
  select * into v_prod from public.productos where id = p;
  if v_prod.presentacion is null or v_prod.presentacion not in ('saco_50', 'saco_40') then raise exception 'x'; end if;
end $$;`;
  const h = revisar(sql);
  assert.equal(h.length, 1);
  assert.equal(h[0].linea, 5);
  assert.match(h[0].motivo, /v_prod\.presentacion not in/);
  // Declarada como record y llenada con select … into desde productos: también.
  assert.equal(revisar(sql.replace('public.productos%rowtype', 'record')).length, 1);
});

test('=, <>, any(array[...]) y el texto a la izquierda', () => {
  assert.equal(revisar(`select 1 from public.productos p where p.presentacion = 'saco_50';`).length, 1);
  assert.equal(revisar(`select 1 from public.productos p where p.presentacion <> 'granel';`).length, 1);
  assert.equal(revisar(`select 1 from public.productos p where p.presentacion = any(array['saco_50', 'Granel']);`)[0].literal, 'saco_50');
  assert.equal(revisar(`select 1 from public.productos p where 'saco_40' = p.presentacion;`).length, 1);
  assert.equal(revisar(`select 1 from public.productos where productos.presentacion = 'saco_50';`).length, 1);
  assert.equal(revisar(`update public.productos set presentacion = 'saco_50' where id = 1;`).length, 1);
  assert.deepEqual(revisar(`update public.productos set presentacion = 'Sacos de 50 kg' where id = 1;`), []);
});

test('no confunde la columna de otra tabla que sí guarda códigos', () => {
  assert.deepEqual(revisar(`select 1 from public.lotes_producidos lp join public.productos p on p.id = lp.producto_id where lp.presentacion = 'granel';`), []);
  // Sin alias y con dos tablas que tienen la columna: no se puede saber cuál es; no se marca.
  assert.deepEqual(revisar(`select 1 from public.lotes_producidos join public.productos on true where presentacion = 'granel';`), []);
  // Sin alias y sin productos en la sentencia: es de otra tabla.
  assert.deepEqual(revisar(`select 1 from public.lotes_producidos where presentacion = 'granel';`), []);
  // La definición de otra tabla (con referencia a productos) no se marca.
  assert.deepEqual(revisar(`create table public.vl_lineas (producto_id uuid references public.productos (id),
    presentacion text not null check (presentacion in ('saco_50', 'saco_40', 'big_bag_1200')));`), []);
});

test('ignora comentarios y textos', () => {
  assert.deepEqual(revisar(`-- antes: from productos pr where pr.presentacion in ('saco_50')\nselect 1;`), []);
  assert.deepEqual(revisar(`/* from productos pr where pr.presentacion = 'saco_50' */ select 1;`), []);
  assert.deepEqual(revisar(`select 'from productos pr where pr.presentacion = ''saco_50''';`), []);
});

test('pruebas que insertan un valor que no existe en la base', () => {
  const sql = `insert into public.productos (id, nombre, presentacion, activo) values
  ('00000000-0000-0000-0000-000000000001', 'Harina, integral', 'saco_50', true),
  ('00000000-0000-0000-0000-000000000002', 'Soya', 'Sacos de 50 kg', true),
  ('00000000-0000-0000-0000-000000000003', 'Maní', null, true);
insert into productos (nombre) values ('Sin presentación');`;
  const h = revisar(sql);
  assert.equal(h.length, 1);
  assert.equal(h[0].linea, 2);
  assert.equal(h[0].literal, 'saco_50');
  assert.match(h[0].motivo, /insert into productos: guarda 'saco_50'/);
});

test('encuentra las otras tablas que tienen la columna', () => {
  const t = tablasConColumna([
    `create table public.productos (id uuid, presentacion text check (presentacion is null or length(presentacion) < 60));`,
    `create table if not exists public.lotes_producidos (\n  id uuid,\n  presentacion text not null\n);`,
    `create table public.otra (id uuid, presentacion_id uuid);`,
    `alter table public.pedidos add column if not exists presentacion text;`,
  ], 'presentacion', 'productos');
  assert.deepEqual([...t].sort(), ['lotes_producidos', 'pedidos']);
});

test('de punta a punta: solo falla por lo nuevo; --todos informa el historial', (t) => {
  const raiz = mkdtempSync(join(tmpdir(), 'control-textos-'));
  t.after(() => rmSync(raiz, { recursive: true, force: true }));
  const git = (...a) => execFileSync('git', ['-C', raiz, '-c', 'user.name=Prueba', '-c', 'user.email=prueba@ejemplo.invalid', ...a], { stdio: 'pipe' });
  mkdirSync(join(raiz, 'supabase/migrations'), { recursive: true });
  mkdirSync(join(raiz, 'supabase/tests'), { recursive: true });
  git('init', '-q', '-b', 'main');
  writeFileSync(join(raiz, 'supabase/migrations/20280101000100_productos.sql'), 'create table public.productos (id int, presentacion text);\n');
  writeFileSync(join(raiz, 'supabase/migrations/20280101000200_vieja.sql'), ERROR_REAL);
  git('add', '.');
  git('commit', '-q', '-m', 'base');
  git('checkout', '-q', '-b', 'rama');
  assert.equal(controlar({ base: 'main', raiz, reglas: [regla] }).hallazgos.length, 0, 'el historial no falla');
  assert.equal(controlar({ todos: true, raiz, reglas: [regla] }).hallazgos.length, 1, '--todos lo informa');
  writeFileSync(join(raiz, 'supabase/migrations/20280101000300_correccion.sql'), ERROR_REAL.replace('pr.presentacion in', 'presentacion_codigo(pr.presentacion) in'));
  writeFileSync(join(raiz, 'supabase/tests/900_prueba.sql'), `insert into public.productos (id, presentacion) values (1, 'saco_50');\n`);
  const { hallazgos, revisados } = controlar({ base: 'main', raiz, reglas: [regla] });
  assert.equal(revisados, 2);
  assert.equal(hallazgos.length, 1);
  assert.equal(hallazgos[0].archivo, 'supabase/tests/900_prueba.sql');
});
