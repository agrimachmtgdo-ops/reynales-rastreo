// Arma Inventarios y Calidad como el servidor, con una base inventada, y escribe { estado, errores, contenido, leidas }. Lo llama inventariosServidor.test.ts en un proceso aparte.
// Entrada (JSON): { perfil, cargo, fuera, conteo, apagado, sinRespuesta: [función o tabla], sinTesoreria, acceso, que: 'pagina' | 'vigente' | 'excel' }
import { register } from 'node:module';
import { readFileSync } from 'node:fs';
import { Writable } from 'node:stream';

const YO = '00000000-0000-4000-8000-000000000999', caso = { perfil: 'administrador', cargo: 'gerente_general', que: 'pagina', acceso: 'resumen', sinRespuesta: [], ...JSON.parse(readFileSync(0, 'utf8')) };
process.env.NEXT_PUBLIC_PANEL_GERENCIAL = caso.apagado ? '0' : '1';
process.env.PANEL_GERENCIAL_PILOTO = caso.fuera ? '00000000-0000-4000-8000-000000000001' : YO;
register('./cargadorServidor.mjs', import.meta.url);
const { almacenFicticio } = await import('./apoyo/almacenFicticio.ts'), { ficticio } = await import('./apoyo/panelFicticio.ts');
const hoy = new Date(Date.now() - 4 * 3_600_000).toISOString().slice(0, 10), x = almacenFicticio(hoy), f = ficticio(hoy), A = x.almacen, ahora = new Date().toISOString(), leidas = [];
const movs = A.lotes.map((l) => ({ id: `k-${l.id}`, lote_id: l.id, tipo: 'produccion', unidades: null, kg: l.kg, creado_en: l.creado, corrige_id: null, conteo_silo_id: null }));
const tablas = {
  lotes_producidos: () => A.lotes.filter((l) => l.kg).map((l) => ({ id: l.id, codigo: l.codigo, producto_id: l.producto_id, clase: l.clase, estado: l.estado, origen: l.origen, presentacion: l.presentacion, saldo_kg: l.kg, saldo_unidades: l.unidades, silo_id: l.silo_id, nave: l.nave, fecha_produccion: l.fecha, vence: l.vence, creado_en: l.creado, turno_id: l.turno ? 't' : null, lote_origen_id: null, producto: { nombre: l.producto, tipo_material: l.clase, clase_tamano: null, producto_base_id: null, stock_seguridad_kg: 0 } })),
  silos: () => A.sitios.map((s) => ({ id: s.id, codigo: s.codigo, nombre: s.nombre, tipo: s.tipo, capacidad_kg: s.capacidad, producto_id: null, linea_id: s.harina ? x.c.ids.H : null, producto: null })),
  movimientos_lote: (q) => (q.includes('conteo_silo_id)') ? movs : []),
  recepciones_planta: (q) => (q.includes('humedad_pct') ? [{ id: 'r', lote_id: x.de('EJ-MP1').id, fecha: `${hoy}T12:00:00Z`, guia: 'G-EJ', neto_kg: 30000, humedad_pct: null, proveedor: { nombre: 'Proveedor de ejemplo' } }] : []),
  lineas_planta: () => [{ id: x.c.ids.H, codigo: 'harina', nombre: 'Harina integral', producto_id: x.P.harina, materia_prima_id: x.P.soya, silo_materia_prima_id: null, silos_materia_prima: [], silos_aditivos: [], rendimiento_plan_pct: 97, cierre_dia_desde: null, registro_produccion: 'estimado', registro_consumo: 'turno', capacidad_kg_h: 1000, factor_capacidad: 0.8, rechazo_pct: null }],
  ordenes_compra: () => [{ id: 'oc', numero: 'OC-EJ-9', tercero_id: 'ter', categoria: 'soya', fecha: hoy, entrega_esperada: null, estado: 'aprobada', aprobada_en: null, tercero: { nombre: 'Proveedor de ejemplo' }, lineas: [{ id: 'ol', numero: 1, descripcion: 'Soya de ejemplo', unidad: 't', cantidad: 30 }] }],
  empresa: () => [{ ciudad: 'Yacuiba, Tarija' }], configuracion_modulos: () => [],
};
const funciones = {
  gestiona_tesoreria: () => !caso.sinTesoreria,
  perfiles_actuales: () => [caso.perfil], erp_cargo: () => caso.cargo, fin_yo: () => ({ restringido: false }), conteo_corte_ver: () => ({ conteo: null, anteriores: [], aparte: [] }), exi_politica_ver: () => ({ calidad_obligatoria: false }), exi_retenciones_lista: () => [], exi_reservas_lista: () => [],
  existencias_silos_harina: () => (caso.conteo ? { ...x.inventario.silos, conteo_abierto: YO, silos: null } : { ...x.inventario.silos, calculado_en: ahora }), confiabilidad_planta: () => ({ ...x.inventario.confiabilidad, corte: ahora }), exi_existencias: () => x.existencias, exi_compromisos: () => x.compromisos, resumen_produccion: () => [], datos_plan_produccion: () => f.plan,
};
const falla = (n) => (caso.sinRespuesta.includes(n) ? { data: null, error: { code: 'XX000', message: 'Falla simulada' } } : null);
globalThis.basePrueba = {
  from: (tabla) => {
    let q = '', uno = false; leidas.push(tabla);
    const p = new Proxy({}, { get: (_, m) => (m === 'then' ? (listo) => { const xs = tablas[tabla]?.(q) ?? []; return listo(falla(tabla) ?? { data: uno ? xs[0] ?? null : /range\((?!0,)/.test(q) ? [] : xs, error: null }); } : (...a) => { q += `${String(m)}(${a.map(String).join(',')})`; if (m === 'maybeSingle' || m === 'single') uno = true; return p; }) });
    return p;
  },
  rpc: async (n) => { leidas.push(n); return falla(n) ?? { data: funciones[n]?.() ?? null, error: null }; },
  auth: { getUser: async () => ({ data: { user: { id: YO } } }) },
};
const dar = (r) => process.stdout.write(JSON.stringify({ leidas, ...r }));
if (caso.que === 'excel') {
  const { GET } = await import(new URL('../src/app/(panel)/inicio/excel/terminados/route.ts', import.meta.url).href), r = await GET(new Request(`https://ejemplo.invalid/inicio/excel/terminados${caso.con ?? ''}`)), b = Buffer.from(await r.arrayBuffer());
  dar({ estado: r.status, contenido: r.status === 200 ? b.subarray(0, 2).toString() : b.toString(), cache: r.headers.get('cache-control'), errores: [] });
} else if (caso.que === 'vigente') {
  const { GET } = await import(new URL('../src/app/(panel)/inicio/vigente/route.ts', import.meta.url).href), r = await GET();
  dar({ estado: r.status, contenido: await r.text(), cache: r.headers.get('cache-control') });
} else {
  const { createElement } = await import('react'), { default: { renderToPipeableStream } } = await import('next/dist/compiled/react-server-dom-webpack/server.node.js'), { default: Pagina } = await import(new URL('../src/app/(panel)/inicio/page.tsx', import.meta.url).href);
  const errores = []; let contenido = '';
  const componentes = new Proxy({}, { get: (_, id) => ({ id, name: String(id).split('#')[1] ?? 'default', chunks: [] }) }), salida = new Writable({ write(t, _, listo) { contenido += t; listo(); } });
  salida.on('finish', () => dar({ errores, contenido }));
  renderToPipeableStream(createElement(Pagina, { searchParams: Promise.resolve({ vista: 'inventario', ...(caso.acceso === 'resumen' ? {} : { acceso: caso.acceso }) }) }), componentes, { onError: (e) => { errores.push(String(e?.message ?? e)); } }).pipe(salida);
}
