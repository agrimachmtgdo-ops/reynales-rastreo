/**
 * MENÚ ANTERIOR A F1. Se conserva completo como mecanismo de reversión: con NEXT_PUBLIC_MENU_ANTERIOR=1 el panel vuelve a
 * mostrarlo sin tocar datos ni rutas (ver lib/menu.ts, que decide cuál se usa y define el menú de los nueve módulos).
 *
 * Menú del panel (plan de navegación v2, aprobado por Ronald el 2026-12-16; diseño Subframe «Menú 01-03»).
 * Ocho grupos por proceso: Inicio, Comercial, Despacho, Producción, Báscula y almacén, Control de producción, Finanzas y
 * Configuración. Cada enlace se muestra según los perfiles del usuario y, en el ERP, según su cargo.
 * Ocultar un enlace NO es seguridad ni borra nada: cada página y la base siguen protegiendo los datos.
 */
import { veAcopio, veCuentasAcopio, type Modulo, type Perfil, type Permisos } from './perfiles.ts';

export type NombreIcono =
  | 'tablero' | 'pendientes' | 'cotizaciones' | 'pedidos' | 'prospectos' | 'compradores' | 'whatsapp' | 'atencion' | 'tareas' | 'precios'
  | 'programa' | 'misiones' | 'almacen' | 'estiba' | 'bloqueos' | 'fletes'
  | 'recepciones' | 'acopio' | 'produccion' | 'turnos' | 'envasado' | 'lotes' | 'trazabilidad' | 'silos' | 'mantenimiento' | 'parte'
  | 'balance' | 'graficaProduccion' | 'informeProduccion'
  | 'erp' | 'firmas' | 'deudas' | 'pagos' | 'cobranzas' | 'cuentas' | 'tipoCambio' | 'reportes' | 'catalogos' | 'ajustes' | 'usuarios' | 'empresa';

/**
 * corto: nombre para la barra inferior del celular. nuevoHasta: muestra el punto «nuevo» hasta esa fecha (AAAA-MM-DD).
 * seccion: el enlace queda marcado en toda esa sección (p. ej. «ERP Finanzas» en cualquier ruta /erp/…).
 * claves: otras palabras con las que el buscador Ctrl K encuentra la pantalla.
 */
export type Enlace = { href: string; texto: string; icono: NombreIcono; corto?: string; nuevoHasta?: string; seccion?: string; claves?: string; sub?: SubEnlace[]; subEnLateral?: boolean };
/** Pantalla dentro de una entrada del menú de F1 (pestañas de la sección). */
/** enPagina: la pantalla ya trae su propia pestaña hacia esta sección; no se repite en la barra de secciones. */
export type SubEnlace = { href: string; texto: string; claves?: string; enPagina?: boolean };
export type Grupo = { titulo: string; enlaces: Enlace[]; icono?: NombreIcono; aparte?: boolean };
/** modulo: el enlace desaparece si ese módulo está apagado en esta base (configuracion_modulos). */
type Def = Enlace & { ver: (p: Permisos) => boolean; modulo?: Modulo };

export const tiene = (p: Permisos, ...perfiles: Perfil[]) => perfiles.some((x) => p.perfiles.includes(x));
/** Administrador y gerencia ven casi todo el panel (salvo Usuarios, Datos de la empresa y el ERP sin cargo). */
export const todo = (p: Permisos) => p.esAdmin || tiene(p, 'gerencia');
const NUEVO = '2027-01-11';
/** Portería: entrada y salida de camiones con semáforo (caso 6273PFK, entrega 2). */
const ENLACE_PORTERIA: Enlace = { href: '/porteria', texto: 'Portería', icono: 'almacen', nuevoHasta: NUEVO, claves: 'guardia puerta entrada salida placa' };

/** Cargos del ERP que llevan las finanzas: gerente, jefa adm. financiera, auxiliar y contadora (registra y concilia). */
export const CARGOS_FINANZAS = ['gerente_general', 'jefe_adm_financiero', 'auxiliar_adm', 'contadora'];
/** Ve «ERP Finanzas» y todas sus pestañas: el administrador o un cargo de finanzas (igual que erp_acceso() en la base). */
export const veFinanzasErp = (p: Permisos) => p.esAdmin || CARGOS_FINANZAS.includes(p.cargoErp ?? '');
/** Ve «Por aprobar»: el administrador, el gerente o la jefa adm. financiera (quienes firman). */
export const apruebaErp = (p: Permisos) => p.esAdmin || p.cargoErp === 'gerente_general' || p.cargoErp === 'jefe_adm_financiero';
/** Despacho liquida fletes y ve el control de despacho: cargo «despacho» o, mientras no tenga cargo, el perfil logística. */
export const despachoErp = (p: Permisos) => p.cargoErp === 'despacho' || (!p.cargoErp && tiene(p, 'logistica'));

/**
 * Registra terceros con papel «Cliente» (pedido de Ronald 2026-12-17): el perfil comercial o el cargo «comercial» del ERP.
 * Igual que erp_puede_terceros() en la base. Sin un cargo de finanzas solo ve la pestaña Terceros del ERP.
 */
export const registraTercerosCliente = (p: Permisos) => tiene(p, 'comercial') || p.cargoErp === 'comercial';

/**
 * Venta local (VL2, 17-dic-2026): la ven finanzas, el vendedor (perfil o cargo comercial) y gerencia, que aprueba
 * descuentos y créditos. Igual que vl_ve() / vl_vende() en la base.
 */
export const veVentaLocal = (p: Permisos) => veFinanzasErp(p) || registraTercerosCliente(p) || tiene(p, 'gerencia');

/**
 * Pantallas del ERP, en los grupos de sus pestañas (NavErp recibe esta lista ya filtrada con erpGruposPara). En el menú
 * lateral hay un solo enlace, «ERP Finanzas»; el buscador Ctrl K sí muestra cada pantalla. La base decide qué hace cada cargo.
 */
export const ERP_GRUPOS: { titulo: string; enlaces: Def[] }[] = [
  { titulo: 'Bandeja', enlaces: [
    { href: '/erp/firmas', texto: 'Por aprobar', corto: 'Aprobar', icono: 'firmas', claves: 'firmas autorizar aprobaciones', ver: apruebaErp },
    { href: '/erp', texto: 'Deudas y saldos', corto: 'Deudas', icono: 'deudas', claves: 'saldos vencidos cuentas por pagar cobrar', ver: veFinanzasErp },
  ] },
  { titulo: 'Por pagar', enlaces: [
    { href: '/erp/soya', texto: 'Soya por lote', corto: 'Soya', icono: 'recepciones', claves: 'productores grano lote precio', ver: veFinanzasErp },
    { href: '/erp/compras', texto: 'Compras', icono: 'pedidos', claves: 'insumos proveedores orden de compra bolsas', ver: veFinanzasErp },
    { href: '/erp/fletes', texto: 'Fletes', icono: 'fletes', claves: 'transporte camiones choferes liquidar', ver: (p) => veFinanzasErp(p) || despachoErp(p) },
    { href: '/erp/estiba', texto: 'Estiba', icono: 'estiba', claves: 'estibadores carguio', ver: veFinanzasErp },
    { href: '/erp/pagos', texto: 'Pagos y anticipos', corto: 'Pagos', icono: 'pagos', claves: 'transferencias anticipos pagar', ver: veFinanzasErp },
  ] },
  { titulo: 'Por cobrar', enlaces: [
    { href: '/erp/ventas', texto: 'Ventas y facturas', corto: 'Ventas', icono: 'cotizaciones', claves: 'facturas exportacion clientes', ver: veFinanzasErp },
    { href: '/erp/ventas-locales', texto: 'Ventas locales', corto: 'Locales', icono: 'precios', claves: 'nota de venta mostrador sacos yacuiba monteagudo bolivianos', ver: veVentaLocal },
    { href: '/erp/cobros', texto: 'Cobros', icono: 'cobranzas', claves: 'cobranzas abonos saldo inicial por cobrar', ver: veFinanzasErp },
    { href: '/erp/despacho', texto: 'Control de despacho', corto: 'Despacho', icono: 'bloqueos', claves: 'salida camion limite credito', ver: (p) => veFinanzasErp(p) || despachoErp(p) },
  ] },
  { titulo: 'Caja y bancos', enlaces: [
    { href: '/erp/propuestas', texto: 'Propuesta de pagos', corto: 'Propuesta', icono: 'tareas', claves: 'dia de pago', ver: veFinanzasErp },
    { href: '/erp/cuentas', texto: 'Cuentas y movimientos', corto: 'Cuentas', icono: 'cuentas', claves: 'bancos tesoreria saldos iniciales', ver: veFinanzasErp },
    { href: '/erp/ventas-locales/caja', texto: 'Caja de ventas locales', corto: 'Caja ventas', icono: 'cobranzas', claves: 'cobrar nota contado efectivo qr arqueo cierre del dia contadora', ver: veFinanzasErp },
    { href: '/erp/caja-chica', texto: 'Caja chica', icono: 'cobranzas', claves: 'gastos rendicion arqueo reposicion', ver: veFinanzasErp },
    { href: '/erp/conciliacion', texto: 'Conciliación', icono: 'balance', claves: 'extracto bancario', ver: veFinanzasErp },
  ] },
  { titulo: 'Posición y cierre', enlaces: [
    { href: '/erp/posicion', texto: 'Posición diaria', corto: 'Posición', icono: 'balance', claves: 'flujo de caja liquidez', ver: veFinanzasErp },
    { href: '/erp/cierre', texto: 'Cierre mensual', corto: 'Cierre', icono: 'reportes', claves: 'mes paquete firmas', ver: veFinanzasErp },
  ] },
  { titulo: 'Terceros', enlaces: [
    { href: '/erp/terceros', texto: 'Terceros', icono: 'usuarios', claves: 'clientes proveedores transportistas nit cuentas bancarias', ver: (p) => veFinanzasErp(p) || registraTercerosCliente(p) },
  ] },
];
const ERP_PANTALLAS: Def[] = ERP_GRUPOS.flatMap((g) => g.enlaces);

const DEFINICION: { titulo: string; enlaces: Def[] }[] = [
  { titulo: 'Inicio', enlaces: [
    { href: '/', texto: 'Tablero', icono: 'tablero', claves: 'camiones mapa', ver: (p) => todo(p) || tiene(p, 'logistica') },
    { href: '/pendientes', modulo: 'alarmas', texto: 'Pendientes', icono: 'pendientes', claves: 'alarmas avisos', ver: (p) => p.vePendientes },
    { href: '/reportes', texto: 'Reportes', icono: 'reportes', claves: 'indicadores cumplimiento', ver: () => true },
  ] },
  { titulo: 'Comercial', enlaces: [
    { href: '/comercial/whatsapp', modulo: 'whatsapp', texto: 'WhatsApp', icono: 'whatsapp', claves: 'mensajes chat', ver: (p) => p.vePrecios },
    { href: '/comercial/atencion', modulo: 'whatsapp', texto: 'Atención', icono: 'atencion', nuevoHasta: NUEVO, claves: 'llamadas rescate clientes', ver: (p) => p.vePrecios },
    { href: '/pedidos', texto: 'Pedidos', icono: 'pedidos', claves: 'ordenes clientes proforma', ver: (p) => todo(p) || tiene(p, 'comercial', 'tesoreria') },
    { href: '/pedidos/cotizaciones', modulo: 'comercial', texto: 'Cotizaciones', corto: 'Cotizar', icono: 'cotizaciones', nuevoHasta: NUEVO, claves: 'proforma presupuesto', ver: (p) => p.vePrecios },
    { href: '/comercial/compradores', modulo: 'inteligencia_mercado', texto: 'Compradores', icono: 'compradores', claves: 'mercado importadores', ver: (p) => p.vePrecios },
    { href: '/comercial/prospectos', modulo: 'comercial', texto: 'Prospectos', icono: 'prospectos', claves: 'clientes nuevos', ver: (p) => p.vePrecios },
    { href: '/precios', modulo: 'comercial', texto: 'Precios', icono: 'precios', claves: 'lista de precios', ver: (p) => p.vePrecios },
    { href: '/comercial/tareas', modulo: 'comercial', texto: 'Mis tareas', corto: 'Tareas', icono: 'tareas', claves: 'seguimiento', ver: (p) => p.vePrecios },
    // Comercial sin cargo de finanzas entra a ERP › Terceros solo por aquí; los de finanzas lo ven dentro del ERP.
    // Venta local: el vendedor y gerencia sin cargo de finanzas entran por aquí; finanzas la ve dentro del ERP.
    { href: '/erp/ventas-locales', texto: 'Ventas locales', corto: 'Locales', icono: 'precios', nuevoHasta: NUEVO, claves: 'nota de venta mostrador sacos', ver: (p) => veVentaLocal(p) && !veFinanzasErp(p) },
    { href: '/erp/terceros', texto: 'Clientes (terceros)', corto: 'Terceros', icono: 'usuarios', claves: 'clientes terceros nit ci registrar cliente nuevo', ver: (p) => registraTercerosCliente(p) && !veFinanzasErp(p) },
  ] },
  { titulo: 'Despacho', enlaces: [
    { href: '/programa', modulo: 'despacho', texto: 'Programa de envíos', corto: 'Programa', icono: 'programa', claves: 'envios calendario', ver: (p) => todo(p) || tiene(p, 'logistica') },
    { href: '/misiones', modulo: 'despacho', texto: 'Misiones', icono: 'misiones', claves: 'viajes camiones choferes ruta', ver: (p) => todo(p) || tiene(p, 'logistica') },
    { href: '/almacen/estiba', modulo: 'despacho', texto: 'Estiba', icono: 'estiba', nuevoHasta: NUEVO, claves: 'estibadores carguio', ver: (p) => todo(p) || tiene(p, 'logistica') },
    { href: '/misiones/bloqueos', modulo: 'despacho', texto: 'Bloqueos de ruta', corto: 'Bloqueos', icono: 'bloqueos', claves: 'carretera paro', ver: (p) => todo(p) || tiene(p, 'logistica') },
    // Quien liquida fletes sin llevar las finanzas (Tatiana) entra al ERP solo por aquí; los de finanzas lo ven en el ERP.
    { href: '/erp/fletes', texto: 'Fletes por pagar', corto: 'Fletes', icono: 'fletes', claves: 'liquidar transporte', ver: (p) => despachoErp(p) && !veFinanzasErp(p) },
  ] },
  { titulo: 'Producción', enlaces: [
    { href: '/produccion', modulo: 'planta', texto: 'Plan de producción', corto: 'Plan', icono: 'produccion', claves: 'programa planta', ver: (p) => todo(p) || tiene(p, 'produccion') },
    { href: '/produccion/turnos', modulo: 'planta', texto: 'Turnos', icono: 'turnos', claves: 'linea operadores', ver: (p) => todo(p) || tiene(p, 'produccion') },
    { href: '/produccion/por-aprobar', modulo: 'planta', texto: 'Bandeja de aprobación', corto: 'Aprobar', icono: 'turnos', nuevoHasta: NUEVO, claves: 'bandeja pendientes aprobacion cierres lotes en analisis atrasados', ver: (p) => p.veBalance || p.apruebaTurnos },
    // INDREY IoT · E1 (16-dic-2026): estado en vivo de las extrusoras desde su ESP32.
    { href: '/produccion/centro-control', modulo: 'planta', texto: 'Centro de control', corto: 'En vivo', icono: 'mantenimiento', nuevoHasta: NUEVO, claves: 'extrusoras iot en vivo motores', ver: (p) => p.veBalance || p.operaPlanta },
    { href: '/produccion/envasado', modulo: 'planta', texto: 'Envasado', icono: 'envasado', claves: 'embolsado silo sacos', ver: (p) => p.operaPlanta },
    { href: '/produccion/parte', modulo: 'planta', texto: 'Parte diario', corto: 'Parte', icono: 'parte', claves: 'informe diario', ver: (p) => p.veBalance },
    { href: '/lotes', texto: 'Lotes', icono: 'lotes', claves: 'inventario producto terminado', ver: (p) => todo(p) || tiene(p, 'produccion', 'almacen') },
    { href: '/produccion/trazabilidad', modulo: 'planta', texto: 'Trazabilidad', icono: 'trazabilidad', claves: 'rastreo lote origen', ver: (p) => todo(p) || tiene(p, 'produccion') },
    { href: '/produccion/mantenimiento', modulo: 'planta', texto: 'Mantenimiento', icono: 'mantenimiento', claves: 'maquinas equipos', ver: (p) => p.veBalance },
  ] },
  { titulo: 'Báscula y almacén', enlaces: [
    { href: '/produccion/recepciones', modulo: 'planta', texto: 'Recepciones', corto: 'Recepción', icono: 'recepciones', claves: 'bascula pesaje soya materia prima entrada', ver: (p) => todo(p) || tiene(p, 'almacen', 'produccion') },
    { href: '/almacen', modulo: 'despacho', texto: 'Almacén', icono: 'almacen', claves: 'carga salida inspeccion precinto balanza', ver: (p) => todo(p) || tiene(p, 'almacen', 'produccion') },
    // Venta local (VL4): almacén carga las notas cobradas; sin montos.
    { href: '/erp/ventas-locales/carga', texto: 'Carga de ventas locales', corto: 'Carga VL', icono: 'almacen', nuevoHasta: NUEVO, claves: 'nota de venta sacos lote retiro mostrador', ver: (p) => todo(p) || tiene(p, 'almacen', 'produccion') },
    { ...ENLACE_PORTERIA, modulo: 'despacho', ver: (p) => todo(p) || tiene(p, 'almacen', 'produccion') },
    { href: '/produccion/silos', modulo: 'planta', texto: 'Conteo de silos', corto: 'Silos', icono: 'silos', claves: 'existencias stock', ver: (p) => p.veBalance },
    // Fase 1 · A · boletas de acopio y productores de maní (solo donde el módulo «acopio» está prendido: Monteagudo).
    { href: '/acopio', modulo: 'acopio', texto: 'Acopio de maní', corto: 'Acopio', icono: 'acopio', claves: 'boletas productores', ver: veAcopio },
  ] },
  { titulo: 'Control de producción', enlaces: [
    { href: '/produccion/tablero', modulo: 'planta', texto: 'Tablero de producción', corto: 'Producción', icono: 'graficaProduccion', claves: 'indicadores rendimiento', ver: todo },
    { href: '/produccion/balance', modulo: 'planta', texto: 'Balance oficial', corto: 'Balance', icono: 'balance', claves: 'merma rendimiento', ver: todo },
    { href: '/produccion/reportes', modulo: 'planta', texto: 'Reportes de producción', corto: 'Informes', icono: 'informeProduccion', claves: 'informes', ver: todo },
  ] },
  { titulo: 'Finanzas', enlaces: [
    // «ERP Finanzas» va primero (lo agrega gruposPara). Posición, Terceros y saldos, Compras, Tesorería y Cuentas bancarias
    // antiguas salen del menú porque el ERP las reemplaza; sus pantallas y datos siguen (muestran una franja que lleva al ERP).
    { href: '/tipo-cambio', texto: 'Tipo de cambio', corto: 'Cambio', icono: 'tipoCambio', claves: 'dolar cotizacion oficial', ver: (p) => todo(p) || tiene(p, 'tesoreria') },
    // Queda hasta que las 4 deudas pasen al ERP como «saldo inicial por cobrar»; luego sale del menú (la pantalla queda).
    { href: '/cobranzas', texto: 'Cobranzas anterior (consulta)', corto: 'Cobranzas', icono: 'cobranzas', claves: 'cuotas deudas clientes', ver: (p) => p.veCobranzas },
    // Fase 1 · D · cuentas por pagar a productores de maní (solo con el módulo «acopio» prendido: Monteagudo).
    { href: '/acopio/cuentas', modulo: 'acopio', texto: 'Pagos a productores', corto: 'Productores', icono: 'cuentas', nuevoHasta: NUEVO, claves: 'anticipos liquidaciones mani', ver: veCuentasAcopio },
  ] },
  { titulo: 'Configuración', enlaces: [
    { href: '/catalogos', texto: 'Catálogos', icono: 'catalogos', claves: 'productos clientes camiones choferes', ver: (p) => todo(p) || tiene(p, 'logistica', 'produccion') },
    // Los avisos de «Detenido» y «Sin contacto» de los camiones los cambian administración y logística.
    { href: '/ajustes-tablero', texto: 'Avisos de camiones', corto: 'Avisos', icono: 'ajustes', claves: 'ajustes del tablero detenido sin contacto', ver: (p) => p.esAdmin || tiene(p, 'logistica') },
    { href: '/usuarios', texto: 'Usuarios', icono: 'usuarios', claves: 'perfiles accesos cargos', ver: (p) => p.esAdmin },
    // Fase 0 B · nombre, logo y datos de la empresa dueña de esta base.
    { href: '/empresa', texto: 'Datos de la empresa', corto: 'Empresa', icono: 'empresa', claves: 'logo nit', ver: (p) => p.esAdmin },
  ] },
];

/** Grupos que ve el usuario. La cuenta «planta» (tableta de una línea) solo registra turnos y el envasado desde silo. */
export function gruposPara(p: Permisos): Grupo[] {
  if (p.soloPlanta) {
    return [{ titulo: 'Producción', enlaces: [{ href: '/planta', texto: 'Turnos', icono: 'turnos' }, { href: '/planta/envasar-silo', texto: 'Envasado', icono: 'envasado' }] }];
  }
  if (p.soloPorteria) return [{ titulo: 'Báscula y almacén', enlaces: [ENLACE_PORTERIA] }];
  if (p.soloComex) return [{ titulo: 'Comercio Exterior', enlaces: [{ href: '/expedientes', texto: 'Expedientes', icono: 'parte' }] }];
  return DEFINICION
    .map((g) => ({ titulo: g.titulo, enlaces: g.titulo === 'Finanzas' ? [...enlaceErp(p), ...visibles(g.enlaces, p)] : visibles(g.enlaces, p) }))
    .filter((g) => g.enlaces.length > 0);
}

const visibles = (defs: Def[], p: Permisos): Enlace[] => defs
  .filter((e) => e.ver(p) && !(e.modulo && (p.modulosApagados ?? []).includes(e.modulo)))
  .map(({ ver: _ver, modulo: _modulo, ...e }) => e);

/** El único enlace del ERP en el menú lateral (solo finanzas): lleva a la primera pantalla del ERP que ve el usuario. */
function enlaceErp(p: Permisos): Enlace[] {
  const primera = veFinanzasErp(p) ? visibles(ERP_PANTALLAS, p)[0] : undefined;
  return primera ? [{ href: primera.href, texto: 'ERP Finanzas', corto: 'ERP', icono: 'erp', nuevoHasta: NUEVO, seccion: '/erp', claves: 'finanzas contabilidad tesoreria' }] : [];
}

/** Pestañas del ERP que ve el usuario (sin funciones: el marco del ERP, en el servidor, las pasa a NavErp). */
export function erpGruposPara(p: Permisos): Grupo[] {
  return ERP_GRUPOS.map((g) => ({ titulo: g.titulo, enlaces: visibles(g.enlaces, p) })).filter((g) => g.enlaces.length > 0);
}

/** Grupos para el buscador Ctrl K: los del menú, con cada pantalla del ERP en lugar del enlace único «ERP Finanzas». */
export function gruposBuscador(p: Permisos): Grupo[] {
  return gruposPara(p).map((g) => (g.titulo === 'Finanzas'
    ? { titulo: g.titulo, enlaces: g.enlaces.flatMap((e) => (e.seccion === '/erp' ? visibles(ERP_PANTALLAS, p) : [e])) }
    : g));
}

/** Rutas que pertenecen a otra sección del menú. */
const ALIAS: [RegExp, string][] = [
  [/^\/planta(\/|$)/, '/produccion/turnos'],
  [/^\/cumplimiento(\/|$)/, '/reportes'],
  [/^\/produccion\/materia-prima(\/|$)/, '/produccion/recepciones'],
  // Atención comercial: Llamadas y Rescate son pestañas de «Atención».
  [/^\/comercial\/(llamadas|rescate)(\/|$)/, '/comercial/atencion'],
];

export const coincide = (ruta: string, href: string) => (href === '/' ? ruta === '/' : ruta === href || ruta.startsWith(href + '/'));

/** El enlace de la sección actual: el de ruta más larga que la contiene (Cotizaciones gana a Pedidos, Estiba a Almacén). */
export function activoDe(ruta: string, enlaces: Enlace[]): string | null {
  const masLargo = (r: string) => {
    let mejor: { href: string; base: string } | null = null;
    for (const e of enlaces) {
      const base = e.seccion ?? e.href;
      if (coincide(r, base) && (!mejor || base.length > mejor.base.length)) mejor = { href: e.href, base };
    }
    return mejor?.href ?? null;
  };
  const alias = ALIAS.find(([re]) => re.test(ruta));
  // Si el usuario no ve la sección del alias (p. ej. la tableta de planta con su propio /planta), se usa la ruta tal cual.
  return (alias && masLargo(alias[1])) || masLargo(ruta);
}

/** Perfil principal para la barra inferior, en este orden. */
const ORDEN: Perfil[] = ['administrador', 'logistica', 'gerencia', 'comercial', 'produccion', 'almacen', 'tesoreria'];
const BARRA: Partial<Record<Perfil, string[]>> = {
  administrador: ['/', '/comercial/whatsapp', '/misiones', '/erp/firmas'],
  logistica: ['/programa', '/misiones', '/almacen/estiba', '/erp/fletes'],
  gerencia: ['/', '/pendientes', '/pedidos', '/reportes'],
  comercial: ['/comercial/whatsapp', '/pedidos', '/pedidos/cotizaciones', '/comercial/tareas'],
  produccion: ['/produccion/turnos', '/produccion/recepciones', '/lotes', '/produccion/envasado'],
  almacen: ['/almacen', '/produccion/recepciones', '/lotes', '/produccion/silos'],
  tesoreria: ['/erp', '/erp/pagos', '/erp/cuentas', '/tipo-cambio'],
};

/**
 * Los (hasta) cuatro accesos fijos de la barra inferior del celular, en orden. Pueden ser pantallas del ERP (Por aprobar,
 * Deudas, Pagos, Cuentas, Fletes), que en el menú van dentro de «ERP Finanzas»; se omite la que el usuario no ve.
 */
export function barraPara(p: Permisos): Enlace[] {
  const todos = gruposBuscador(p).flatMap((g) => g.enlaces);
  if (p.soloPlanta || p.soloPorteria || p.soloComex) return todos;
  const principal = ORDEN.find((x) => p.perfiles.includes(x));
  const rutas = (principal && BARRA[principal]) || ['/', '/reportes'];
  return rutas.map((h) => todos.find((e) => e.href === h)).filter((e): e is Enlace => !!e);
}

/** El acceso de la barra que corresponde a la ruta (la pantalla más precisa), o null si la página está en «Más». */
export function activoEnBarra(ruta: string, p: Permisos, fijos: Enlace[]): string | null {
  const actual = activoDe(ruta, gruposBuscador(p).flatMap((g) => g.enlaces));
  return actual && fijos.some((e) => e.href === actual) ? actual : null;
}

/** El mismo enlace (ruta y nombre): «ERP Finanzas» y «Por aprobar» pueden ir a la misma ruta y son dos accesos. */
export const mismoEnlace = (a: Enlace, b: Enlace) => a.href === b.href && a.texto === b.texto;

/** Muestra el punto «nuevo» (hoy en formato AAAA-MM-DD, hora local). */
export function esNuevo(e: Enlace, hoy: string) {
  return !!e.nuevoHasta && hoy <= e.nuevoHasta;
}

/** Grupos que empiezan plegados en la computadora cuando el menú es largo (más de 14 enlaces). */
export function plegadosPorDefecto(grupos: Grupo[]): string[] {
  const total = grupos.reduce((n, g) => n + g.enlaces.length, 0);
  if (total <= 14) return [];
  return grupos.filter((g) => ['Control de producción', 'Configuración'].includes(g.titulo) && g.enlaces.length > 1).map((g) => g.titulo);
}

/** Texto sin acentos ni mayúsculas, para buscar («cobr» encuentra «Cobranzas», «almacen» encuentra «Almacén»). */
export function normalizar(t: string) {
  return t.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();
}

export type Resultado = Enlace & { grupo: string };

/**
 * Buscador de pantallas (N4): filtra los enlaces que ve el usuario por nombre, grupo o palabras clave.
 * Primero los que empiezan con el texto, luego los que tienen una palabra que empieza así, luego el resto.
 */
export function buscarEnlaces(grupos: Grupo[], texto: string): Resultado[] {
  const todos = grupos.flatMap((g) => g.enlaces.map((e) => ({ ...e, grupo: g.titulo })));
  const q = normalizar(texto);
  if (!q) return todos;
  const puntaje = (r: Resultado) => {
    const n = normalizar(r.texto);
    if (n.startsWith(q)) return 0;
    if (n.split(/\s+/).some((p) => p.startsWith(q))) return 1;
    if (n.includes(q)) return 2;
    if (normalizar(r.grupo).startsWith(q) || (r.corto && normalizar(r.corto).startsWith(q))) return 3;
    if (r.claves && normalizar(r.claves).split(/\s+/).some((p) => p.startsWith(q))) return 3;
    if (r.claves && q.includes(' ') && normalizar(r.claves).includes(q)) return 3;
    return -1;
  };
  return todos
    .map((r, i) => ({ r, p: puntaje(r), i }))
    .filter((x) => x.p >= 0)
    .sort((a, b) => a.p - b.p || a.i - b.i)
    .map((x) => x.r);
}

/** Agrega una ruta a «recientes» (la más nueva primero, sin repetir, máximo 5). */
export function agregarReciente(lista: string[], href: string, max = 5): string[] {
  return [href, ...lista.filter((h) => h !== href)].slice(0, max);
}
