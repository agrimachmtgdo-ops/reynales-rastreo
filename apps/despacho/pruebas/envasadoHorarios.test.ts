import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const D = '../src/app/(panel)/produccion/envasado/';
const leer = (f: string) => readFileSync(new URL(f, import.meta.url), 'utf8');

test('registrar un envasado pasa por una sola operación, con su inicio y su fin', () => {
  const a = leer(`${D}acciones.ts`);
  assert.match(a, /rpc\('confirmar_envasado_silo'/);
  assert.doesNotMatch(a, /rpc\('(envasar_desde_silo|cerrar_lote_al_envasar)'/, 'ni el envasado ni el cierre se llaman por separado');
  assert.ok(a.indexOf('envasadoEn <= iniciadoEn') < a.indexOf("rpc('confirmar_envasado_silo'"));
});

test('el vacío pide cuándo, cómo y si entraba harina', () => {
  const f = leer(`${D}FormularioEnvasado.tsx`);
  for (const campo of ['vacio_en', 'vacio_metodo', 'vacio_flujo']) assert.match(f, new RegExp(`name="${campo}" required`));
});

test('el formulario y los borradores no reciben saldos', () => {
  for (const f of ['FormularioEnvasado.tsx', 'EnvasadosAbiertos.tsx']) assert.doesNotMatch(leer(D + f), /saldo_kg|saldo_silo|saldo_sistema/);
  assert.doesNotMatch(leer(`${D}PantallaEnvasado.tsx`), /select\([^)]*saldo_kg/, 'el saldo se usa para filtrar, no se pide');
});

test('en la base, solo confirmar llega a mover existencias', () => {
  const sql = leer('../../../supabase/migrations/20280722000100_envasado_horarios.sql').replace(/--.*$/gm, '');
  const cuerpo = (n: string) => sql.slice(sql.indexOf(`function public.${n}(`), sql.indexOf('end $$;', sql.indexOf(`function public.${n}(`)));
  for (const n of ['iniciar_envasado_silo', 'avanzar_envasado_silo']) assert.doesNotMatch(cuerpo(n), /movimientos_lote|lotes_producidos|envasar_desde_silo|cerrar_lote/);
  assert.equal(sql.match(/public\.envasar_desde_silo\(p_datos\)/g)?.length, 2, 'una vez para el repetido y una para el nuevo');
});
