import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

// Abre el Cierre del día de un día ya registrado, con datos ficticios, igual que el servidor. El 26/12 la ficha no abría:
// la página mandaba a la tabla de pesajes un balance con una función adentro y React la detenía.
const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const [LINEA, CIERRE, TURNO, SILO] = [uuid(1), uuid(2), uuid(3), uuid(4)];
const FECHA = '2026-01-15';

type Estado = 'cantidad' | 'cero';
const captura = (partido: number, merma: number) => [
  { motivo_id: uuid(11), motivo: 'Grano partido', clasificacion: 'subproducto_extrusion', kg: partido, silo: 'HIS-01' },
  { motivo_id: uuid(12), motivo: 'Granillo', clasificacion: 'descarte_comercializable', kg: 0, silo: 'DES-01' },
  { motivo_id: uuid(13), motivo: 'Polvo no recuperable', clasificacion: 'merma_real', kg: merma, silo: null },
].map((c, i) => ({ ...c, etapa: null, estado: (c.kg > 0 ? 'cantidad' : 'cero') as Estado,
  pesajes: c.kg > 0 ? [{ id: uuid(20 + i), bruto: c.kg + 10, tara: 10, neto: c.kg, recipiente: 'BB-1', pesado_en: `${FECHA}T20:00:00Z`, pesado_por: uuid(5), responsable: 'Persona de prueba' }] : [] }));

function abrir(estado: 'registrado' | 'aprobado', partido: number, merma: number) {
  const salida = 1000 + partido + merma;
  const cierre = {
    id: CIERRE, linea_id: LINEA, fecha: FECHA, estado, silo_id: SILO, jefe_id: uuid(6), envasado_kg: 1000, descarte_kg: 0, his_ext_kg: partido, reproceso_kg: 0, salida_kg: salida,
    consumo_medido_kg: null, merma_no_explicada_kg: null, mermas: [], turnos: [{ turno_id: TURNO, nombre: 'Mañana - SG' }], lotes: [{ codigo: 'SH-000000-01', kg: salida }], novedades: null,
    registrado_por: uuid(7), registrado_en: `${FECHA}T21:00:00Z`, aprobado_en: estado === 'aprobado' ? `${FECHA}T22:00:00Z` : null, motivo_aprobacion: null,
    silo: { codigo: 'SI-02' }, jefe: { nombre: 'Jefe de prueba' }, registrador: { nombre: 'Persona de prueba' }, aprobador: estado === 'aprobado' ? { nombre: 'Gerencia de prueba' } : null,
  };
  const jornada = { fecha: FECHA, turnos: 1, turnos_por_aprobar: 1, turnos_abiertos: 0, cierre_id: CIERRE, situacion: 'por_aprobar', producto_kg: 1000, consumo_kg: salida, consumo_metodo: 'calculado',
    subproducto_kg: partido, descarte_kg: 0, por_clasificar_kg: 0, merma_real_kg: merma, reproceso_kg: 0, mermas: [], borrador: null, procesada_kg: salida, en_proceso_inicial_kg: null, en_proceso_final_kg: null };
  const r = spawnSync(process.execPath, ['--conditions=react-server', '--no-warnings', fileURLToPath(new URL('./abrirPagina.mjs', import.meta.url))], {
    encoding: 'utf8', timeout: 60_000, maxBuffer: 20_000_000,
    input: JSON.stringify({
      pagina: '(panel)/produccion/turnos/cierre/page.tsx', parametros: { fecha: FECHA },
      tablas: [
        { tabla: 'lineas_planta', datos: [{ id: LINEA, nombre: 'Soya para leche', registro_consumo: 'dia', cierre_dia_desde: '2026-01-01', rendimiento_plan_pct: 98 }] },
        { tabla: 'turnos_planta', datos: [{ id: TURNO, estado: 'cerrado', hora_inicio: '03:00:00', hora_fin: '11:00:00', correccion_hasta: null, turno: { nombre: 'Mañana - SG' } }] },
        { tabla: 'cierres_dia_planta', si: ['neq(estado,anulado)', 'eq(fecha,'], datos: cierre },
        { tabla: 'cierres_dia_planta', si: ['select(captura)'], datos: { captura: captura(partido, merma) } },
        { tabla: 'eventos_turno', datos: [{ turno_id: TURNO, kg: 1000, unidades: 20 }] },
        { tabla: 'empresa', datos: { ciudad: 'Yacuiba, Tarija' } },
      ],
      funciones: {
        perfiles_actuales: ['administrador'], cierre_dia_pesajes: { pesajes: [], conceptos: [], historial: [] },
        cierre_dia_ficha: { jornada, materia_prima: [], lotes: [], movimientos: [], aprobar: null },
      },
    }),
  });
  assert.equal(r.status, 0, r.stderr);
  return JSON.parse(r.stdout) as { errores: string[]; contenido: string };
}

for (const [caso, estado, partido, merma] of [
  ['por aprobar, con pesajes', 'registrado', 250, 0], ['por aprobar, con todo en cero', 'registrado', 0, 0], ['aprobado, con merma', 'aprobado', 200, 50],
] as const) {
  test(`la ficha de un cierre registrado abre: ${caso}`, () => {
    const { errores, contenido } = abrir(estado, partido, merma);
    assert.deepEqual(errores, []);
    for (const texto of ['Pesajes registrados', 'Grano partido', 'Polvo no recuperable', 'Firma', 'Resumen del día', 'Anular para corregir', ...(estado === 'registrado' ? ['¿Aprobar el día?'] : [])]) assert.ok(contenido.includes(texto), `Falta «${texto}»`);
  });
}
