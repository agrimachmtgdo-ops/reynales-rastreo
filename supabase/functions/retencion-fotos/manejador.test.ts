// Pruebas de «retencion-fotos»: node --experimental-strip-types supabase/functions/retencion-fotos/manejador.test.ts
// Control de acceso: solo la tarea mensual de pg_cron (cabecera x-clave-tarea con la clave de Vault).
import { strict as assert } from 'node:assert';
import { CLAVE_TAREA, claveTarea, clienteFalso, dependencias, ENV_BASE, leer } from '../_pruebas/falsos.ts';
import { manejar } from './manejador.ts';

const pedir = (cabeceras: Record<string, string> = {}) => new Request('https://x/retencion-fotos', { method: 'POST', headers: cabeceras, body: '{}' });
/** Devuelve las filas la primera vez y nada después (como la base cuando ya se marcaron). */
const unaVez = (filas: unknown[]) => { let n = 0; return () => ({ data: n++ === 0 ? filas : [] }); };

// Sin la clave o con otra clave: 401, sin borrar nada.
for (const cabeceras of [{}, { 'x-clave-tarea': 'otra'.repeat(16) }, { Authorization: 'Bearer cualquier-sesion' }]) {
  const servicio = clienteFalso({ clave_tarea_valida: claveTarea });
  const r = await manejar(pedir(cabeceras), dependencias(ENV_BASE, { servicio }));
  assert.equal(r.status, 401);
  assert.deepEqual(servicio.llamadas.map((l) => l.fn), ['clave_tarea_valida']);
  assert.equal(servicio.almacen.length, 0);
}
// Sin configuración del servidor: 500.
assert.equal((await manejar(pedir(), dependencias({}, { servicio: clienteFalso() }))).status, 500);

// Con la clave: borra las fotos vencidas y marca las pruebas; sin la migración de demoras, se la salta.
{
  const servicio = clienteFalso({
    clave_tarea_valida: claveTarea,
    fotos_entrega_vencidas: unaVez([{ prueba_id: 'p1', ruta: 'a/1.jpg' }, { prueba_id: 'p1', ruta: 'a/2.jpg' }, { prueba_id: 'p2', ruta: 'b/1.jpg' }]),
    marcar_fotos_borradas: { data: 2 },
    fotos_demora_vencidas: { error: { code: 'PGRST202', message: 'Could not find the function public.fotos_demora_vencidas' } },
  });
  const r = await manejar(pedir({ 'x-clave-tarea': CLAVE_TAREA }), dependencias(ENV_BASE, { servicio }));
  assert.equal(r.status, 200);
  assert.deepEqual(await leer(r), { pruebas: 2, demoras: 0, archivos: 3, errores: [] });
  assert.equal(servicio.almacen[0]!.cubo, 'documentos');
  assert.deepEqual(servicio.almacen[0]!.args[0], ['a/1.jpg', 'a/2.jpg', 'b/1.jpg']);
  assert.deepEqual(servicio.llamadas.find((l) => l.fn === 'marcar_fotos_borradas')!.args, { p_pruebas: ['p1', 'p2'] });
}
// Si el almacenamiento falla, no se marca ninguna prueba de ese grupo y responde 207 con el error.
{
  const servicio = clienteFalso({
    clave_tarea_valida: claveTarea,
    fotos_entrega_vencidas: unaVez([{ prueba_id: 'p1', ruta: 'a/1.jpg' }]),
    fotos_demora_vencidas: { data: [] },
  }, { almacenamiento: { remove: { error: { message: 'almacenamiento caído' } } } });
  const r = await manejar(pedir({ 'x-clave-tarea': CLAVE_TAREA }), dependencias(ENV_BASE, { servicio }));
  assert.equal(r.status, 207);
  assert.deepEqual((await leer(r)).errores, ['almacenamiento caído']);
  assert.equal(servicio.llamadas.some((l) => l.fn === 'marcar_fotos_borradas'), false);
}
// Fotos de los avisos de demora.
{
  const servicio = clienteFalso({
    clave_tarea_valida: claveTarea,
    fotos_entrega_vencidas: { data: [] },
    fotos_demora_vencidas: unaVez([{ evento_id: 'e1', ruta: 'd/1.jpg' }]),
    marcar_fotos_demora_borradas: { data: 1 },
  });
  const r = await manejar(pedir({ 'x-clave-tarea': CLAVE_TAREA }), dependencias(ENV_BASE, { servicio }));
  assert.deepEqual(await leer(r), { pruebas: 0, demoras: 1, archivos: 1, errores: [] });
  assert.deepEqual(servicio.llamadas.find((l) => l.fn === 'marcar_fotos_demora_borradas')!.args, { p_eventos: ['e1'] });
}
console.log('ok - retencion-fotos');
