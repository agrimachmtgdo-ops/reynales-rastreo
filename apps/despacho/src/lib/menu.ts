/**
 * Menú del panel (plan de navegación N2 + N3, aprobado 2026-12-11; diseño Subframe «Menú - v2»).
 * Siete grupos que siguen el proceso y cada enlace se muestra según los permisos del usuario.
 * Ocultar un enlace NO es seguridad: cada página y la base siguen protegiendo los datos.
 */
import { veAcopio, veCuentasAcopio, type Modulo, type Perfil, type Permisos } from './perfiles.ts';

export type NombreIcono =
  | 'tablero' | 'pendientes' | 'cotizaciones' | 'pedidos' | 'prospectos' | 'compradores' | 'whatsapp' | 'atencion' | 'tareas' | 'precios'
  | 'programa' | 'misiones' | 'almacen' | 'estiba' | 'bloqueos'
  | 'recepciones' | 'acopio' | 'produccion' | 'turnos' | 'lotes' | 'silos' | 'mantenimiento' | 'parte' | 'balance'
  | 'cobranzas' | 'cuentas' | 'tipoCambio' | 'reportes' | 'catalogos' | 'ajustes' | 'usuarios' | 'empresa';

/**
 * corto: nombre para la barra inferior del celular. nuevoHasta: muestra «nuevo» hasta esa fecha (AAAA-MM-DD).
 * seccion: el enlace queda marcado en toda esa sección (p. ej. «ERP Finanzas» en cualquier ruta /erp/…).
 */
export type Enlace = { href: string; texto: string; icono: NombreIcono; corto?: string; nuevoHasta?: string; seccion?: string };
export type Grupo = { titulo: string; enlaces: Enlace[] };
/** modulo: el enlace desaparece si ese módulo está apagado en esta base (configuracion_modulos). */
type Def = Enlace & { ver: (p: Permisos) => boolean; modulo?: Modulo };

const tiene = (p: Permisos, ...perfiles: Perfil[]) => perfiles.some((x) => p.perfiles.includes(x));
/** Administrador y gerencia ven todo el panel (salvo Usuarios y Ajustes del tablero). */
const todo = (p: Permisos) => p.esAdmin || tiene(p, 'gerencia');
const NUEVO = '2027-01-11';

/**
 * Pantallas del ERP, en los grupos de sus pestañas (app/(panel)/erp/NavErp.tsx usa esta misma lista: un solo nombre por
 * pantalla). En el menú lateral hay un solo enlace, «ERP Finanzas», que lleva a la primera pantalla que ve el usuario;
 * el buscador Ctrl K sí muestra cada pantalla. Ocultar no es seguridad: la base decide qué hace cada cargo.
 */
export const ERP_GRUPOS: { titulo: string; enlaces: Def[] }[] = [
  { titulo: 'Bandeja', enlaces: [
    { href: '/erp/firmas', texto: 'Por aprobar', icono: 'pendientes', ver: todo },
    { href: '/erp', texto: 'Deudas y saldos', corto: 'Deudas', icono: 'cuentas', ver: todo },
  ] },
  { titulo: 'Por pagar', enlaces: [
    { href: '/erp/soya', texto: 'Soya por lote', corto: 'Soya', icono: 'recepciones', ver: todo },
    { href: '/erp/compras', texto: 'Compras', icono: 'pedidos', ver: todo },
    { href: '/erp/fletes', texto: 'Fletes', icono: 'misiones', ver: (p) => todo(p) || tiene(p, 'logistica') },
    { href: '/erp/estiba', texto: 'Estiba', icono: 'estiba', ver: todo },
    { href: '/erp/pagos', texto: 'Pagos y anticipos', corto: 'Pagos', icono: 'cobranzas', ver: todo },
  ] },
  { titulo: 'Por cobrar', enlaces: [
    { href: '/erp/ventas', texto: 'Ventas y facturas', corto: 'Ventas', icono: 'cotizaciones', ver: (p) => todo(p) || tiene(p, 'comercial') },
    { href: '/erp/cobros', texto: 'Cobros', icono: 'cobranzas', ver: (p) => todo(p) || tiene(p, 'comercial') },
    { href: '/erp/despacho', texto: 'Control de despacho', corto: 'Despacho', icono: 'bloqueos', ver: (p) => todo(p) || tiene(p, 'logistica') },
  ] },
  { titulo: 'Caja y bancos', enlaces: [
    { href: '/erp/propuestas', texto: 'Propuesta de pagos', corto: 'Propuesta', icono: 'cuentas', ver: todo },
    { href: '/erp/cuentas', texto: 'Cuentas y movimientos', corto: 'Cuentas', icono: 'cuentas', ver: todo },
    { href: '/erp/caja-chica', texto: 'Caja chica', icono: 'cobranzas', ver: todo },
    { href: '/erp/conciliacion', texto: 'Conciliación', icono: 'balance', ver: todo },
  ] },
  { titulo: 'Posición y cierre', enlaces: [
    { href: '/erp/posicion', texto: 'Posición diaria', corto: 'Posición', icono: 'balance', ver: todo },
    { href: '/erp/cierre', texto: 'Cierre mensual', corto: 'Cierre', icono: 'reportes', ver: todo },
  ] },
  { titulo: 'Terceros', enlaces: [
    { href: '/erp/terceros', texto: 'Terceros', icono: 'usuarios', ver: (p) => todo(p) || tiene(p, 'comercial') },
  ] },
];
const ERP_PANTALLAS: Def[] = ERP_GRUPOS.flatMap((g) => g.enlaces);

const DEFINICION: { titulo: string; enlaces: Def[] }[] = [
  { titulo: 'Inicio', enlaces: [
    { href: '/', texto: 'Tablero', icono: 'tablero', ver: (p) => todo(p) || tiene(p, 'logistica', 'comercial', 'almacen') },
    { href: '/pendientes', modulo: 'alarmas', texto: 'Pendientes', icono: 'pendientes', ver: (p) => p.vePendientes },
  ] },
  { titulo: 'Comercial', enlaces: [
    { href: '/pedidos/cotizaciones', modulo: 'comercial', texto: 'Cotizaciones', corto: 'Cotizar', icono: 'cotizaciones', nuevoHasta: NUEVO, ver: (p) => p.vePrecios },
    { href: '/pedidos', texto: 'Pedidos', icono: 'pedidos', ver: (p) => todo(p) || tiene(p, 'logistica', 'comercial', 'tesoreria') },
    { href: '/comercial/prospectos', modulo: 'comercial', texto: 'Prospectos', icono: 'prospectos', ver: (p) => p.vePrecios },
    { href: '/comercial/compradores', modulo: 'inteligencia_mercado', texto: 'Compradores', icono: 'compradores', ver: (p) => p.vePrecios },
    { href: '/comercial/whatsapp', modulo: 'whatsapp', texto: 'WhatsApp', icono: 'whatsapp', ver: (p) => p.vePrecios },
    { href: '/comercial/atencion', modulo: 'whatsapp', texto: 'Atención', icono: 'atencion', nuevoHasta: NUEVO, ver: (p) => p.vePrecios },
    { href: '/comercial/tareas', modulo: 'comercial', texto: 'Mis tareas', corto: 'Tareas', icono: 'tareas', ver: (p) => p.vePrecios },
    { href: '/precios', modulo: 'comercial', texto: 'Precios', icono: 'precios', ver: (p) => p.vePrecios },
  ] },
  { titulo: 'Despacho', enlaces: [
    { href: '/programa', modulo: 'despacho', texto: 'Programa de envíos', corto: 'Programa', icono: 'programa', ver: (p) => todo(p) || tiene(p, 'logistica', 'comercial', 'almacen') },
    { href: '/misiones', modulo: 'despacho', texto: 'Misiones', icono: 'misiones', ver: (p) => todo(p) || tiene(p, 'logistica', 'comercial') },
    { href: '/almacen', modulo: 'despacho', texto: 'Almacén', icono: 'almacen', ver: (p) => todo(p) || tiene(p, 'logistica', 'almacen', 'produccion') },
    { href: '/almacen/estiba', modulo: 'despacho', texto: 'Estiba', icono: 'estiba', nuevoHasta: NUEVO, ver: (p) => p.registraCarga || p.manejaDineroEstiba },
    { href: '/misiones/bloqueos', modulo: 'despacho', texto: 'Bloqueos de ruta', corto: 'Bloqueos', icono: 'bloqueos', ver: (p) => todo(p) || tiene(p, 'logistica') },
  ] },
  // Producción v2 (plan aprobado 2026-12-13): el antiguo grupo «Planta» se parte en Producción, Control,
  // Mantenimiento y Materia prima. Tablero de producción y Reportes de producción se suman en P2 y P3.
  { titulo: 'Producción', enlaces: [
    { href: '/produccion/tablero', modulo: 'planta', texto: 'Tablero de producción', corto: 'Tablero', icono: 'reportes', ver: (p) => p.veBalance },
    { href: '/produccion/reportes', modulo: 'planta', texto: 'Reportes de producción', corto: 'Reportes', icono: 'reportes', ver: (p) => p.veBalance },
    { href: '/produccion/turnos', modulo: 'planta', texto: 'Turnos', icono: 'turnos', ver: (p) => todo(p) || tiene(p, 'produccion') },
    // INDREY IoT · E1 (16-dic-2026): estado en vivo de las extrusoras desde su ESP32.
    { href: '/produccion/centro-control', modulo: 'planta', texto: 'Centro de control', corto: 'En vivo', icono: 'mantenimiento', nuevoHasta: NUEVO, ver: (p) => p.veBalance || p.operaPlanta },
    // Obs. 44 y 51 (registro guiado del 13/12/2026): el envasado desde silo y la trazabilidad tienen su propio enlace.
    { href: '/produccion/envasado', modulo: 'planta', texto: 'Envasado', icono: 'silos', ver: (p) => p.operaPlanta },
    { href: '/produccion', modulo: 'planta', texto: 'Plan de producción', corto: 'Plan', icono: 'produccion', ver: (p) => todo(p) || tiene(p, 'produccion') },
    { href: '/produccion/trazabilidad', modulo: 'planta', texto: 'Trazabilidad', icono: 'lotes', ver: (p) => todo(p) || tiene(p, 'produccion') },
  ] },
  { titulo: 'Control', enlaces: [
    { href: '/produccion/parte', modulo: 'planta', texto: 'Parte diario', corto: 'Parte', icono: 'parte', ver: (p) => p.veBalance },
    { href: '/produccion/balance', modulo: 'planta', texto: 'Balance oficial', corto: 'Balance', icono: 'balance', ver: (p) => p.veBalance },
    { href: '/produccion/silos', modulo: 'planta', texto: 'Conteo de silos', corto: 'Silos', icono: 'silos', ver: (p) => p.veBalance },
  ] },
  { titulo: 'Mantenimiento', enlaces: [
    { href: '/produccion/mantenimiento', modulo: 'planta', texto: 'Mantenimiento', icono: 'mantenimiento', ver: (p) => p.veBalance },
  ] },
  { titulo: 'Materia prima', enlaces: [
    { href: '/produccion/recepciones', modulo: 'planta', texto: 'Recepciones', corto: 'Recepción', icono: 'recepciones', ver: (p) => todo(p) || tiene(p, 'almacen', 'produccion') },
    // Fase 1 · A · boletas de acopio y productores de maní (solo donde el módulo «acopio» está prendido: Monteagudo).
    { href: '/acopio', modulo: 'acopio', texto: 'Acopio de maní', corto: 'Acopio', icono: 'acopio', ver: veAcopio },
    { href: '/lotes', texto: 'Lotes', icono: 'lotes', ver: (p) => todo(p) || tiene(p, 'logistica', 'comercial', 'almacen', 'produccion') },
  ] },
  { titulo: 'Finanzas', enlaces: [
    // Finanzas · F1: un solo libro de deudas. Posición (quién nos debe, a quién debemos, cuánto hay) y Terceros.
    { href: '/finanzas', texto: 'Posición', icono: 'reportes', nuevoHasta: NUEVO, ver: (p) => p.gestionaTesoreria },
    { href: '/finanzas/terceros', texto: 'Terceros y saldos', corto: 'Saldos', icono: 'cuentas', nuevoHasta: NUEVO, ver: (p) => p.gestionaTesoreria },
    { href: '/finanzas/compras', texto: 'Compras', icono: 'pedidos', nuevoHasta: NUEVO, ver: (p) => p.gestionaTesoreria },
    { href: '/cobranzas', texto: 'Cobranzas', icono: 'cobranzas', ver: (p) => p.veCobranzas },
    // Fase 1 · D · cuentas por pagar a productores de maní, anticipos y pagos (solo con el módulo «acopio» prendido).
    { href: '/acopio/cuentas', modulo: 'acopio', texto: 'Pagos a productores', corto: 'Productores', icono: 'cuentas', nuevoHasta: NUEVO, ver: veCuentasAcopio },
    // ERP · E1: empresas, cuentas y cajas, terceros, conceptos y centros de costo.
    { href: '/tesoreria', texto: 'Tesorería', icono: 'cuentas', nuevoHasta: NUEVO, ver: (p) => p.gestionaTesoreria },
    { href: '/catalogos/cuentas-bancarias', texto: 'Cuentas bancarias', corto: 'Cuentas', icono: 'cuentas', nuevoHasta: NUEVO, ver: (p) => p.gestionaCobranzas },
    { href: '/tipo-cambio', texto: 'Tipo de cambio', corto: 'Cambio', icono: 'tipoCambio', ver: (p) => todo(p) || tiene(p, 'logistica', 'comercial', 'tesoreria') },
  ] },
  // ERP Finanzas (menú C, aprobado 2026-12-16): un solo enlace; las pantallas del ERP van en pestañas dentro (NavErp).
  { titulo: 'ERP', enlaces: [] },
  { titulo: 'Análisis', enlaces: [
    { href: '/reportes', texto: 'Reportes', icono: 'reportes', ver: () => true },
  ] },
  { titulo: 'Configuración', enlaces: [
    { href: '/catalogos', texto: 'Catálogos', icono: 'catalogos', ver: (p) => todo(p) || tiene(p, 'logistica', 'produccion') },
    // Los avisos de «Detenido» y «Sin contacto» los cambian administración y logística.
    { href: '/ajustes-tablero', texto: 'Ajustes del tablero', corto: 'Ajustes', icono: 'ajustes', nuevoHasta: NUEVO, ver: (p) => p.esAdmin || tiene(p, 'logistica') },
    { href: '/usuarios', texto: 'Usuarios', icono: 'usuarios', ver: (p) => p.esAdmin },
    // Fase 0 B · nombre, logo y datos de la empresa dueña de esta base.
    { href: '/empresa', texto: 'Datos de la empresa', corto: 'Empresa', icono: 'empresa', ver: (p) => p.esAdmin },
  ] },
];

/** Grupos que ve el usuario. La cuenta «planta» (tableta de una línea) solo registra turnos y el envasado desde silo. */
export function gruposPara(p: Permisos): Grupo[] {
  if (p.soloPlanta) {
    return [{ titulo: 'Producción', enlaces: [{ href: '/planta', texto: 'Turnos', icono: 'turnos' }, { href: '/planta/envasar-silo', texto: 'Envasado', icono: 'silos' }] }];
  }
  return DEFINICION
    .map((g) => ({ titulo: g.titulo, enlaces: g.titulo === 'ERP' ? enlaceErp(p) : visibles(g.enlaces, p) }))
    .filter((g) => g.enlaces.length > 0);
}

const visibles = (defs: Def[], p: Permisos): Enlace[] => defs
  .filter((e) => e.ver(p) && !(e.modulo && (p.modulosApagados ?? []).includes(e.modulo)))
  .map(({ ver: _ver, modulo: _modulo, ...e }) => e);

/** El único enlace del ERP en el menú lateral: lleva a la primera pantalla del ERP que ve el usuario. */
function enlaceErp(p: Permisos): Enlace[] {
  const primera = visibles(ERP_PANTALLAS, p)[0];
  return primera ? [{ href: primera.href, texto: 'ERP Finanzas', corto: 'ERP', icono: 'cuentas', nuevoHasta: NUEVO, seccion: '/erp' }] : [];
}

/** Grupos para el buscador Ctrl K: los del menú, con cada pantalla del ERP en lugar del enlace único. */
export function gruposBuscador(p: Permisos): Grupo[] {
  return gruposPara(p).map((g) => (g.titulo === 'ERP' ? { titulo: 'ERP Finanzas', enlaces: visibles(ERP_PANTALLAS, p) } : g));
}

/** Rutas que pertenecen a otra sección del menú. */
const ALIAS: [RegExp, string][] = [
  [/^\/planta(\/|$)/, '/produccion/turnos'],
  [/^\/cumplimiento(\/|$)/, '/reportes'],
  [/^\/produccion\/materia-prima(\/|$)/, '/produccion/recepciones'],
  // Atención comercial: Llamadas y Rescate son pestañas de «Atención».
  [/^\/comercial\/(llamadas|rescate)(\/|$)/, '/comercial/atencion'],
];

const coincide = (ruta: string, href: string) => (href === '/' ? ruta === '/' : ruta === href || ruta.startsWith(href + '/'));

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

/** Perfil principal para la barra inferior, en este orden (decisión 5 del plan). */
const ORDEN: Perfil[] = ['administrador', 'logistica', 'gerencia', 'comercial', 'almacen', 'produccion', 'tesoreria'];
const BARRA: Partial<Record<Perfil, string[]>> = {
  administrador: ['/', '/pedidos', '/programa', '/misiones'],
  logistica: ['/', '/programa', '/misiones', '/almacen'],
  gerencia: ['/', '/pendientes', '/pedidos', '/reportes'],
  comercial: ['/pedidos', '/pedidos/cotizaciones', '/comercial/whatsapp', '/comercial/tareas'],
  almacen: ['/almacen', '/programa', '/lotes', '/produccion/recepciones'],
  produccion: ['/produccion/turnos', '/produccion/recepciones', '/lotes', '/produccion/silos'],
  tesoreria: ['/cobranzas', '/pedidos', '/tipo-cambio', '/reportes'],
};

/** Los (hasta) cuatro accesos fijos de la barra inferior del celular, en orden. */
export function barraPara(p: Permisos, grupos: Grupo[]): Enlace[] {
  const todos = grupos.flatMap((g) => g.enlaces);
  if (p.soloPlanta) return todos;
  const principal = ORDEN.find((x) => p.perfiles.includes(x));
  const rutas = (principal && BARRA[principal]) || ['/', '/reportes'];
  return rutas.map((h) => todos.find((e) => e.href === h)).filter((e): e is Enlace => !!e);
}

/** Muestra la etiqueta «nuevo» (hoy en formato AAAA-MM-DD, hora local). */
export function esNuevo(e: Enlace, hoy: string) {
  return !!e.nuevoHasta && hoy <= e.nuevoHasta;
}

/** Grupos que empiezan plegados en la computadora cuando el menú es largo (más de 14 enlaces). */
export function plegadosPorDefecto(grupos: Grupo[]): string[] {
  const total = grupos.reduce((n, g) => n + g.enlaces.length, 0);
  if (total <= 14) return [];
  return grupos.filter((g) => ['Control', 'Materia prima', 'Finanzas', 'ERP', 'Configuración'].includes(g.titulo) && g.enlaces.length > 1).map((g) => g.titulo);
}

/** Texto sin acentos ni mayúsculas, para buscar («cobr» encuentra «Cobranzas», «almacen» encuentra «Almacén»). */
export function normalizar(t: string) {
  return t.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();
}

export type Resultado = Enlace & { grupo: string };

/**
 * Buscador de pantallas (N4): filtra los enlaces que ve el usuario por nombre o grupo.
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
