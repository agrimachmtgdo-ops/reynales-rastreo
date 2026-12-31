/**
 * F0-E · Quién abre cada pantalla sensible y cada descarga (riesgos 5 y 6 de la matriz de accesos).
 *
 * Que el menú oculte un enlace no impide escribir la dirección. Aquí están las 11 pantallas de prioridad alta y media y las
 * 30 descargas que solo protegía la base: la página responde «No tiene acceso» y la descarga, 403. La base sigue siendo
 * la protección de los datos (RLS): esta tabla no amplía permisos. Una ruta que no está en la lista no cambia.
 *
 * Reversión: NEXT_PUBLIC_SIN_CONTROL_PANTALLAS=1.
 */
import { despachoErp, tiene, todo, veFinanzasErp } from './menuAnterior.ts';
import { veSimulacionSilos } from './rebalse.ts';
import type { Permisos } from './perfiles.ts';

type Ver = (p: Permisos) => boolean;

const direccion: Ver = (p) => todo(p) || p.cargoErp === 'gerente_general';
const oficina: Ver = (p) => p.perfiles.length > 0 && !p.soloPlanta && !p.soloPorteria && !p.soloComex;
const planta: Ver = (p) => direccion(p) || tiene(p, 'produccion', 'almacen');
const operacion: Ver = (p) => direccion(p) || tiene(p, 'logistica') || despachoErp(p);
/** Reportes de clientes y documentos: finanzas por cargo; el perfil Tesorería sin cargo no los usa. */
const reportesClientes: Ver = (p) => direccion(p) || veFinanzasErp(p) || tiene(p, 'comercial', 'produccion', 'almacen', 'logistica') || p.cargoErp === 'despacho';
const cotizaciones: Ver = (p) => p.vePrecios || p.cargoErp === 'gerente_general';
/** Consulta operativa: el comercial sigue el despacho de sus clientes (la base solo le entrega esos); almacén y producción preparan la carga. */
const consultaDespacho: Ver = (p) => operacion(p) || tiene(p, 'comercial', 'almacen', 'produccion');

/** Pantallas: se compara la ruta completa, sin los parámetros. */
const PANTALLAS: [RegExp, Ver][] = [
  [/^\/lotes\/ficha$/, planta],
  // Logística conserva lo que ya hacía en la ficha del lote (registrar análisis y dictaminar).
  [/^\/calidad(\/(recepcion|proceso|terminado|laboratorio|historial|fichas))?$/, (p) => planta(p) || tiene(p, 'logistica')],
  [/^\/existencias(\/(reservas|regularizar|vinculos|excepciones))?$/, (p) => planta(p) || tiene(p, 'logistica')],
  [/^\/existencias\/compromisos$/, (p) => planta(p) || tiene(p, 'logistica', 'comercial')],
  // Almacenes v2.0: logística registra lotes, igual que en la base. El conteo lo anota también quien opera planta.
  [/^\/almacen\/(existencias(\/(corte|harina))?|movimientos|sectores)$/, (p) => planta(p) || tiene(p, 'logistica')],
  [/^\/almacen\/inventario(\/corte)?$/, (p) => planta(p) || tiene(p, 'logistica') || p.operaPlanta],
  [/^\/almacen\/salidas$/, (p) => p.usaPorteria],
  [/^\/misiones\/nueva$/, operacion],
  [/^\/produccion\/silos\/simulacion$/, (p) => direccion(p) || veSimulacionSilos(p)],
  [/^\/misiones\/[0-9a-f-]{36}$/i, consultaDespacho],
  [/^\/reportes\/documentos$/, reportesClientes],
  [/^\/reportes\/cartera$/, reportesClientes],
  [/^\/catalogos\/cuentas-bancarias$/, (p) => veFinanzasErp(p)],
  [/^\/pedidos\/[0-9a-f-]{36}$/i, (p) => consultaDespacho(p) || veFinanzasErp(p) || tiene(p, 'tesoreria')],
  [/^\/pedidos\/cotizaciones\/[0-9a-f-]{36}(\/editar)?$/i, cotizaciones],
  [/^\/programa\/[0-9a-f-]{36}$/i, consultaDespacho],
  [/^\/produccion\/silos\/existencias$/, (p) => direccion(p) || p.veExistenciasSilos],
];

/** Descargas: el mismo permiso que su pantalla. */
const DESCARGAS: [RegExp, Ver][] = [
  [/^\/inicio\/(excel|pdf)$/, (p) => direccion(p) || p.vePendientes],
  [/^\/lotes\/(exportar|inventario\/exportar|movimientos\/(exportar|pdf|producto)|resumen\/(exportar|pdf))$/, planta],
  // El acta de inventario la abre quien ve el conteo; la base solo entrega libros a quien puede verlos.
  [/^\/almacen\/inventario\/acta$/, (p) => planta(p) || tiene(p, 'logistica')],
  [/^\/misiones\/exportar$/, operacion],
  [/^\/pedidos\/cotizaciones\/([^/]+\/(contrato\/)?pdf|exportar)$/, cotizaciones],
  // La lista de pedidos la abre todo el personal de oficina; la base entrega a cada uno sus clientes.
  [/^\/pedidos\/exportar$/, (p) => oficina(p) || direccion(p)],
  [/^\/produccion\/exportar$/, (p) => direccion(p) || tiene(p, 'produccion', 'logistica')],
  [/^\/produccion\/(parte|reportes)\/exportar$/, (p) => direccion(p) || p.veBalance],
  [/^\/produccion\/recepciones\/exportar$/, planta],
  [/^\/reportes\/alarmas\/(exportar|pdf)$/, (p) => direccion(p) || p.vePendientes],
  [/^\/reportes\/recepciones\/((calidad|proveedores|tiempos)\/)?(exportar|pdf)$/, (p) => p.veReportesPlanta],
  [/^\/reportes\/despachos\/(exportar|pdf)$/, (p) => p.veReportesPlanta || p.esComercial],
  [/^\/reportes\/(cartera|documentos)\/exportar$/, reportesClientes],
  [/^\/(cumplimiento|reportes|reportes\/mes)\/exportar$/, oficina],
  [/^\/tipo-cambio\/exportar$/, (p) => direccion(p) || veFinanzasErp(p) || tiene(p, 'tesoreria')],
];

/** Catálogos: el comercial mantiene los contactos de sus clientes y consulta productos; choferes, camiones y lugares no. */
const CATALOGOS_COMERCIAL = ['clientes', 'productos'];

/** ¿El usuario puede abrir esta ruta? Acepta la dirección con parámetros (importa la pestaña de Catálogos). */
export function puedeAbrir(ruta: string, p: Permisos): boolean {
  if (process.env.NEXT_PUBLIC_SIN_CONTROL_PANTALLAS === '1') return true;
  const u = new URL(ruta, 'http://panel');
  const camino = u.pathname.replace(/(.)\/$/, '$1');
  if (camino === '/catalogos') {
    return direccion(p) || tiene(p, 'logistica', 'produccion')
      || (tiene(p, 'comercial') && CATALOGOS_COMERCIAL.includes(u.searchParams.get('pestana') ?? 'clientes'));
  }
  const regla = [...PANTALLAS, ...DESCARGAS].find(([re]) => re.test(camino));
  return !regla || regla[1](p);
}

/** ¿La descarga tiene regla? Evita consultar permisos en las que ya se protegen solas. */
export const descargaControlada = (camino: string) => DESCARGAS.some(([re]) => re.test(camino));
