// @ts-nocheck
/** SOLO PARA LA RAMA DE PRUEBA VISUAL. Base simulada dentro del proceso, con datos inventados. No hay conexión con el ERP real. No fusionar. */
import { ficticio } from '../../../pruebas/apoyo/panelFicticio.ts';

const YO = '00000000-0000-4000-8000-000000000999';
export const MODOS = { normal: {}, conteo: { conteo: true }, gerencia: { perfil: 'gerencia', cargo: null }, comercial: { perfil: 'comercial', cargo: null }, vacio: { vacio: true }, falla: { falla: 'erp_posicion' } };
export function fetchFicticio(nombreModo = 'normal'): typeof fetch {
  const modo = { perfil: 'administrador', cargo: 'gerente_general', conteo: false, falla: '', vacio: false, ...(MODOS[nombreModo] ?? (nombreModo.startsWith('falla-') ? { falla: nombreModo.slice(6) } : {})) };
  const hoy = new Date(Date.now() - 4 * 3600e3).toISOString().slice(0, 10), f = ficticio(hoy), ayer = new Date(Date.parse(hoy) - 86400e3).toISOString().slice(0, 10), salida = `${ayer}T15:00:00Z`;
  const asig = (n, t, ticket, pais) => ({ id: `00000000-0000-4000-8000-0000000006${n}0`, mision_id: `00000000-0000-4000-8000-0000000007${n}0`, etapa: 'en_ruta', toneladas_cargadas: t, toneladas_declaradas: t, ticket_balanza: ticket, peso_bruto_kg: ticket ? t * 1000 + 15000 : null, tara_kg: ticket ? 15000 : null, precinto: null, llegada_transbordo: null, transportista_id: null, vehiculo: { placa: '0000-AAA' }, transportista: { razon_social: 'Transporte de ejemplo' }, conductor: { nombre: 'Chofer de ejemplo' },
    mision: { codigo: `MIS-${n}`, factura: n === 2 ? '12' : null, guia: null, dex: null, cliente_id: `c${n}`, destino_id: 'd', producto_id: 'p', cliente: { razon_social: `Cliente de ejemplo ${n}` }, destino: { nombre: 'Destino de ejemplo', pais }, producto: { nombre: 'Producto A', presentacion: 'saco_50' }, envio: null } });
  const asignaciones = [asig(1, 28.5, 'T-1', 'PE'), asig(2, 27, null, 'BO')], previo = (b) => modo.vacio || b.p_hasta < f.lineas[0].desde;
  const rpc = {
    perfiles_actuales: () => [modo.perfil], erp_cargo: () => modo.cargo, fin_yo: () => ({ restringido: false }), mi_operador: () => null, alarmas_campana: () => [], whatsapp_esperando: () => [],
    resumen_produccion: (b) => (modo.vacio ? f.lineas.map((l) => ({ ...l, turnos: 0, aprobados: 0, provisionales: 0, produccion_kg: 0, materia_prima_kg: 0, soya_kg: 0, dias: [] })) : previo(b) ? f.lineas.map((l) => ({ ...l, produccion_kg: l.produccion_kg * 0.8, materia_prima_kg: l.materia_prima_kg * 0.8, soya_kg: l.soya_kg * 0.8 })) : f.lineas), turnos_produccion: () => (modo.vacio ? [] : f.turnos), cumplimiento_plan: () => (modo.vacio ? { dias: [], turnos: [], cambios: [] } : f.cumplimiento), mano_obra_turnos: () => (modo.vacio ? { turnos: [] } : f.manoObra),
    existencias_silos_harina: () => (modo.conteo ? { ...f.silos, conteo_abierto: YO, silos: null } : f.silos), exi_compromisos: () => (modo.vacio ? [] : f.compromisos), exi_existencias: () => (modo.vacio ? [] : f.existencias), confiabilidad_planta: () => f.confiabilidad, datos_plan_produccion: () => f.plan,
    erp_facturacion: (b) => (modo.vacio ? [] : previo(b) ? f.facturas.map((x) => ({ ...x, id: `p${x.id}`, fecha_venta: b.p_hasta, total: x.total * 1.25, acreditado: x.acreditado * 1.25 })) : f.facturas), erp_camiones_por_facturar: () => asignaciones.map((a) => ({ asignacion_id: a.id, neto_kg: a.toneladas_cargadas * 1000 })), erp_ciclo_lista: () => [], erp_posicion: () => f.posicion, erp_cuentas_propias: () => f.cuentas, erp_soya_lotes: () => f.soya, fin_apertura_por_pagar: () => null, tes_prevision: () => f.prevision,
    alarmas_tiempos_detalle: () => [['comercial', true], ['comercial', false], ['produccion', true], ['almacen', null]].map(([area, a], i) => ({ id: String(i), tipo: 'x', nombre: 'Aviso de ejemplo', area, nivel: 'resumen', nivel_origen: 'resumen', titulo: 'x', estado: a === null ? 'abierta' : 'resuelta', creada_en: f.ahora, tomada_en: null, resuelta_en: a === null ? null : f.ahora, resuelta_como: 'origen', escalada_en: a === false ? f.ahora : null, plazo_min: 60, min_laborales: 40, min_toma: 5, a_tiempo: a })),
  };
  const tablas = {
    pedidos: () => (modo.vacio ? [] : f.compromisos.map((c, i) => { const d = (n) => new Date(Date.parse(hoy) + n * 86400e3).toISOString().slice(0, 10), t = (Number(c.reservado_kg) + Number(c.por_reservar_kg)) / 1000; return { id: c.id, toneladas: t * 2, entrega_hasta: d(24 + i), envios: [-9, -3, 6, 24 + i].map((x, k) => ({ numero: k + 1, toneladas: t / 2, entrega_comprometida: d(x), estado: k ? 'pendiente' : 'cumplido' })) }; })),
    erp_factura_camiones: () => [{ id: '1', asignacion_id: asignaciones[0].id }],
    usuarios: () => [{ id: YO, nombre: 'Usuario de prueba', activo: true }], empresa: () => [{ ciudad: 'Yacuiba, Tarija', nombre_corto: 'Empresa de prueba', razon_social: 'Empresa de prueba', logo_url: null }], alarmas: () => (modo.vacio ? [] : f.alarmas), eventos_turno: () => (modo.vacio ? [] : f.eventos),
    asignaciones: (q) => (modo.vacio || q.includes('tramo=gte.2') ? [] : asignaciones), eventos: () => (modo.vacio ? [] : asignaciones.map((a, i) => ({ id: String(i), asignacion_id: a.id, tipo: 'en_ruta', etapa: 'en_ruta', etapa_nueva: 'en_ruta', ocurrido_en: salida, detalle: {} }))),
    turnos_planta: () => (modo.vacio ? [] : f.turnos.map((t, i) => ({ id: t.id, fecha: t.fecha, estado: t.estado, registro_tardio: i % 2 === 1, cierre_tardio: false, devuelto_en: i === 3 ? f.ahora : null, reabierto_en: null, motivo_reapertura: null, observacion_devolucion: i === 3 ? 'Error al anotar los sacos' : null, linea: { nombre: t.linea }, jefe: { nombre: `Jefe de ejemplo ${(i % 2) + 1}` } }))),
  };
  return async (entrada, op = {}) => {
    const pet = entrada instanceof Request ? entrada : null, url = new URL(pet ? pet.url : String(entrada)), metodo = op.method ?? pet?.method ?? 'GET', cab = new Headers(op.headers ?? pet?.headers), r = url.pathname;
    const dar = (s, x, h = {}) => new Response(metodo === 'HEAD' ? null : JSON.stringify(x), { status: s, headers: { 'content-type': 'application/json', ...h } });
    if (r.startsWith('/auth/')) return dar(200, { id: YO });
    const esRpc = r.includes('/rpc/'), n = r.split('/').pop();
    if (modo.falla === n) return dar(500, { code: 'XX000', message: 'Falla simulada' });
    if (esRpc) { const cuerpo = op.body ? JSON.parse(String(op.body)) : {}; return dar(200, rpc[n] ? rpc[n](cuerpo) : []); }
    const d = tablas[n] ? tablas[n](url.search) : [];
    if ((cab.get('accept') ?? '').includes('pgrst.object')) return dar(200, d[0] ?? null);
    return dar(200, d, { 'content-range': `${d.length ? `0-${d.length - 1}` : '*'}/${d.length}` });
  };
}
export const usuarioFicticio = { claims: { sub: YO, email: 'prueba@ejemplo.test', role: 'authenticated' } };
