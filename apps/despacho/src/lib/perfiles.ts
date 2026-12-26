/**
 * Perfiles del personal. Una persona puede tener uno o más; los permisos se suman.
 * «Logística» es el rol «despacho» de la base; «comercial» y «almacén» suman permisos
 * puntuales a la lectura de todo.
 */
export type Perfil = 'administrador' | 'logistica' | 'gerencia' | 'comercial' | 'almacen' | 'produccion' | 'planta' | 'tesoreria' | 'porteria' | 'comercio_exterior';

export const PERFILES: { id: Perfil; nombre: string; descripcion: string }[] = [
  { id: 'administrador', nombre: 'Administrador', descripcion: 'Todo, incluidos los usuarios.' },
  { id: 'logistica', nombre: 'Logística', descripcion: 'Misiones, camiones, choferes, transportistas y documentos.' },
  { id: 'comercial', nombre: 'Comercial', descripcion: 'Clientes y pedidos. Ve el resto sin editar.' },
  { id: 'almacen', nombre: 'Almacén', descripcion: 'Inspección del camión, lotes, balanza y cierre de carga con precinto. Ve el resto sin editar.' },
  { id: 'produccion', nombre: 'Producción', descripcion: 'Registra los lotes producidos y ve el inventario. Ve el resto sin editar.' },
  { id: 'gerencia', nombre: 'Gerencia', descripcion: 'Ve todo y los reportes, sin editar.' },
  { id: 'planta', nombre: 'Jefe de turno (planta)', descripcion: 'Jefe de turno de una línea de planta: solo abre, registra y cierra turnos, desde la computadora o el celular, y firma con su PIN. Va sola, sin otros perfiles. Enlácela a su ficha en Catálogos → Personal.' },
  { id: 'tesoreria', nombre: 'Tesorería', descripcion: 'Cobranzas: cuentas bancarias, abonos de clientes y confirmación en el banco. Ve el resto sin editar.' },
  { id: 'porteria', nombre: 'Portería (guardia)', descripcion: 'Cuenta del guardia de la puerta: solo marca la entrada y la salida de los camiones y ve si pueden salir. Va sola, sin otros perfiles.' },
  { id: 'comercio_exterior', nombre: 'Comercio Exterior', descripcion: 'Entra solo a Expedientes: abre exportaciones, carga sus documentos y ve únicamente las que abrió o que se le asignaron. No ve el resto del ERP. Va solo, sin otros perfiles.' },
];

export function nombrePerfil(perfil: string | null | undefined): string {
  return PERFILES.find((p) => p.id === perfil)?.nombre ?? 'sin perfil';
}

export function esPerfil(valor: unknown): valor is Perfil {
  return PERFILES.some((p) => p.id === valor);
}

/** Lista válida, sin repetidos y en el orden de PERFILES. */
export function normalizarPerfiles(valor: unknown): Perfil[] {
  const lista = Array.isArray(valor) ? valor : typeof valor === 'string' ? [valor] : [];
  return PERFILES.map((p) => p.id).filter((id) => lista.includes(id));
}

/** «Logística · Comercial», o «sin perfil». */
export function nombrePerfiles(perfiles: unknown): string {
  const lista = normalizarPerfiles(perfiles);
  return lista.length ? lista.map(nombrePerfil).join(' · ') : 'sin perfil';
}

export interface Permisos {
  perfiles: Perfil[];
  /** Administrador: todo, incluidos los usuarios. */
  esAdmin: boolean;
  /** Administrador o logística: misiones, camiones, programa, rutas (puede_editar en la base). */
  editaOperacion: boolean;
  /** Tiene el perfil comercial. */
  esComercial: boolean;
  /** Crea y cambia pedidos: administrador o comercial. */
  cargaPedidos: boolean;
  /** Comercial sin un perfil que ya vea todo: ve solo sus clientes en los reportes. */
  soloClientesPropios: boolean;
  /** Inspección, lotes, balanza y cierre de carga: administrador, logística o almacén. */
  registraCarga: boolean;
  /** Marca la llegada del camión a planta: logística, almacén, producción y administrador. */
  marcaLlegada: boolean;
  /** Usa la pantalla Portería: el guardia, logística, almacén, producción, gerencia y el administrador. */
  usaPorteria: boolean;
  /** La cuenta del guardia: solo ve Portería. */
  soloPorteria: boolean;
  /** Comercio Exterior: solo ve Expedientes, y ahí solo sus exportaciones. */
  soloComex: boolean;
  /** Registra lotes producidos y ajustes de inventario: producción, almacén, logística o administrador. */
  registraLotes: boolean;
  /** Aprueba ajustes y correcciones de lotes sobre el límite (L1): administrador o gerencia. */
  apruebaAjustesLote: boolean;
  /** Costo del flete: administrador, logística o gerencia (puede_ver_costos en la base). */
  veCostos: boolean;
  /** Datos de costo de planta (Etapa 2): administrador o gerencia (puede_ver_costo_planta en la base). */
  veCostoPlanta: boolean;
  /** Dinero de la estiba (montos, cerrar la semana, anticipos, ajustes y pagos): administrador o gerencia (puede_dinero_estiba en la base). */
  manejaDineroEstiba: boolean;
  /** Precios y cotizaciones: administrador, gerencia o comercial (puede_ver_precio en la base; el comercial, de sus clientes). */
  vePrecios: boolean;
  /** Autoriza precios bajo el piso: administrador o gerencia. */
  autorizaPrecios: boolean;
  /** Catálogos de planta (proveedores, líneas, silos, motivos, turnos): administrador, gerencia o producción. */
  editaPlanta: boolean;
  /** Registra recepciones de soya y aditivos en planta: administrador, producción o almacén. */
  registraRecepciones: boolean;
  /** Anula una recepción con motivo: administrador o gerencia. */
  anulaRecepciones: boolean;
  /** Rechaza aditivos en cuarentena y carga lotes de apertura: administrador o producción. */
  controlaMateriaPrima: boolean;
  /** Abre y cierra turnos de planta: la tableta, producción o el administrador. */
  operaPlanta: boolean;
  /** Aprueba turnos cerrados: producción o el administrador. */
  apruebaTurnos: boolean;
  /** Ve el balance de planta y el parte diario (T1a): administrador, producción o gerencia. */
  veBalance: boolean;
  /** Corrige (reabre con motivo) un turno cerrado o aprobado: solo el administrador (Turnos v3). */
  reabreTurnos: boolean;
  /** Corrige un turno cerrado (sin aprobar) dentro del plazo de registros: producción y administrador. */
  corrigeTurnosEnPlazo: boolean;
  /** Solo la tableta de planta: no ve el panel. */
  soloPlanta: boolean;
  /** Centro de alarmas «Pendientes» (lo que requiere intervención de gerencia): administrador o gerencia. */
  vePendientes: boolean;
  /** Reportes de recepciones de planta (RR1–RR4): administrador, gerencia, producción, almacén o logística. */
  veReportesPlanta: boolean;
  /** Consulta gerencial de existencias en silos de harina: administrador o gerencia (ve_existencias_silos en la base). Producción y planta cuentan a ciegas. */
  veExistenciasSilos: boolean;
  /** Cobranzas: lleva las cuentas, cuentas bancarias y confirma en banco: administrador, gerencia o tesorería (gestiona_cobranzas). */
  gestionaCobranzas: boolean;
  /** Ve Cobranzas: quien lleva las cuentas o el comercial (de sus clientes). */
  veCobranzas: boolean;
  /** Anula abonos y aprueba ajustes de cobranza: administrador o gerencia (aprueba_cobranzas). */
  apruebaCobranzas: boolean;
  /** ERP · Tesorería: cuentas y cajas, saldos iniciales y terceros: administrador, gerencia o tesorería (gestiona_tesoreria). */
  gestionaTesoreria: boolean;
  /** ERP · Tesorería: empresas, centros, conceptos, accesos y unir terceros: administrador o gerencia (configura_tesoreria). */
  configuraTesoreria: boolean;
  /** Módulos apagados en esta base (configuracion_modulos): sus menús y avisos no se muestran. */
  modulosApagados: Modulo[];
  /**
   * Cargo del usuario en el ERP Finanzas (función erp_cargo() de la base): gerente_general, jefe_adm_financiero,
   * auxiliar_adm, despacho, comercial o contadora; null si no tiene o la base no tiene el ERP. Solo arma el menú:
   * la base decide qué hace cada cargo.
   */
  cargoErp: string | null;
  /** F2: tiene plantas asignadas en Finanzas. Solo usa el consolidado, la ficha y la apertura, que filtran por planta. */
  finRestringido: boolean;
  /** Está en la lista del piloto del Panel gerencial. Solo muestra la entrada del menú: el servidor lo vuelve a comprobar al abrirla. */
  panelPiloto?: boolean;
}

/** Módulos que se pueden apagar por base (tabla configuracion_modulos, Fase 0 · parte C). */
export type Modulo = 'despacho' | 'planta' | 'acopio' | 'comercial' | 'whatsapp' | 'inteligencia_mercado' | 'alarmas' | 'erp' | 'plan_produccion' | 'sensores' | 'gestion_documental';
/**
 * F1: «erp», «plan_produccion» y «sensores» diferencian el menú por planta. Sin su fila cuentan como prendidos; «erp»
 * además se apaga solo cuando la base no tiene las funciones del ERP (consultarPermisosYModulos).
 */
export const MODULOS: Modulo[] = ['despacho', 'planta', 'acopio', 'comercial', 'whatsapp', 'inteligencia_mercado', 'alarmas', 'erp', 'plan_produccion', 'sensores', 'gestion_documental'];

/**
 * Módulos que cuentan como apagados salvo que su fila diga activo = true (igual que acopio_activo() en la base).
 * Así, si el panel se publica antes de aplicar la migración del acopio (o la tabla no se puede leer), no se muestra.
 */
export const MODULOS_CERRADOS: Modulo[] = ['acopio', 'gestion_documental'];

/**
 * Lista de módulos apagados a partir de las filas de configuracion_modulos (los desconocidos se ignoran).
 * Los demás módulos solo se apagan con su fila en activo = false; los de MODULOS_CERRADOS, sin una fila en
 * activo = true (también si la tabla no se pudo leer).
 */
export function modulosApagadosDe(filas: unknown): Modulo[] {
  const lista = Array.isArray(filas) ? filas : [];
  const activoDe = (m: Modulo) => lista.find((f) => f && typeof f === 'object' && (f as { modulo?: unknown }).modulo === m)
    ?.activo as unknown;
  return MODULOS.filter((m) => (MODULOS_CERRADOS.includes(m) ? activoDe(m) !== true : activoDe(m) === false));
}

/** ¿Está prendido el módulo en esta base? */
export function moduloActivo(p: Pick<Permisos, 'modulosApagados'>, modulo: Modulo): boolean {
  return !p.modulosApagados.includes(modulo);
}

/**
 * Fase 1 · A · ¿Ve el acopio de maní (boletas, productores, PDF)? Administrador, gerencia, almacén o producción,
 * igual que ve_acopio() en la base (que además exige el módulo prendido).
 */
export function veAcopio(p: Pick<Permisos, 'esAdmin' | 'perfiles'>): boolean {
  return p.esAdmin || p.perfiles.some((x) => x === 'gerencia' || x === 'almacen' || x === 'produccion');
}

/** Fase 1 · A · ¿Puede usar en una boleta un peso de saco vacío distinto del de la configuración? Administrador o gerencia. */
export function cambiaTaraAcopio(p: Pick<Permisos, 'esAdmin' | 'perfiles'>): boolean {
  return p.esAdmin || p.perfiles.includes('gerencia');
}

/**
 * Fase 1 · B · ¿Decide sobre un microlote retenido (liberar, rechazar, cambiar de destino) y anula microlotes?
 * Gerencia o el administrador, igual que decidir_microlote_acopio() y anular_microlote_acopio() en la base.
 */
export function decideAcopio(p: Pick<Permisos, 'esAdmin' | 'perfiles'>): boolean {
  return p.esAdmin || p.perfiles.includes('gerencia');
}

/**
 * Fase 1 · C · ¿Ve los precios de compra y las liquidaciones del acopio, y prepara liquidaciones? Administrador, gerencia
 * o producción, igual que acopio_ve_liquidacion() y acopio_prepara_liquidacion() en la base. Almacén no ve precios.
 */
export function veLiquidacionAcopio(p: Pick<Permisos, 'esAdmin' | 'perfiles'>): boolean {
  return p.esAdmin || p.perfiles.some((x) => x === 'gerencia' || x === 'produccion');
}

/**
 * Fase 1 · D · ¿Ve las cuentas por pagar a productores, los pagos y anticipos y el estado de cuenta? Administrador,
 * gerencia, producción o tesorería, igual que acopio_ve_pagos() en la base. Almacén no.
 */
export function veCuentasAcopio(p: Pick<Permisos, 'esAdmin' | 'perfiles'> & { finRestringido?: boolean }): boolean {
  return !p.finRestringido && (p.esAdmin || p.perfiles.some((x) => x === 'gerencia' || x === 'produccion' || x === 'tesoreria'));
}

/**
 * Fase 1 · D · ¿Registra pagos y anticipos a productores y los aplica a liquidaciones? Tesorería o el administrador,
 * igual que acopio_registra_pagos() en la base. Los anulan gerencia o el administrador (decideAcopio), y quien registró
 * un pago no lo anula (salvo el administrador, que queda marcado).
 */
export function registraPagosAcopio(p: Pick<Permisos, 'esAdmin' | 'perfiles'>): boolean {
  return p.esAdmin || p.perfiles.includes('tesoreria');
}

/** Permisos combinados a partir de lo que devuelve la función perfiles_actuales(). */
export function permisosDe(valor: unknown, modulosApagados: Modulo[] = [], cargoErp: string | null = null, finRestringido = false): Permisos {
  const perfiles = normalizarPerfiles(valor);
  const tiene = (p: Perfil) => perfiles.includes(p);
  const esAdmin = tiene('administrador');
  const editaOperacion = esAdmin || tiene('logistica');
  const esComercial = tiene('comercial');
  return {
    perfiles,
    esAdmin,
    editaOperacion,
    esComercial,
    cargaPedidos: esAdmin || esComercial,
    soloClientesPropios: esComercial && !editaOperacion && !tiene('gerencia'),
    registraCarga: editaOperacion || tiene('almacen'),
    marcaLlegada: editaOperacion || tiene('almacen') || tiene('produccion') || tiene('porteria'),
    usaPorteria: editaOperacion || tiene('almacen') || tiene('produccion') || tiene('gerencia') || tiene('porteria'),
    soloPorteria: perfiles.length === 1 && tiene('porteria'),
    soloComex: perfiles.length === 1 && tiene('comercio_exterior'),
    registraLotes: editaOperacion || tiene('almacen') || tiene('produccion'),
    veCostos: editaOperacion || tiene('gerencia'),
    veCostoPlanta: esAdmin || tiene('gerencia'),
    manejaDineroEstiba: esAdmin || tiene('gerencia'),
    vePrecios: esAdmin || esComercial || tiene('gerencia'),
    autorizaPrecios: esAdmin || tiene('gerencia'),
    editaPlanta: esAdmin || tiene('gerencia') || tiene('produccion'),
    registraRecepciones: esAdmin || tiene('produccion') || tiene('almacen'),
    anulaRecepciones: esAdmin || tiene('gerencia'),
    controlaMateriaPrima: esAdmin || tiene('produccion'),
    operaPlanta: esAdmin || tiene('produccion') || tiene('planta'),
    apruebaTurnos: esAdmin || tiene('produccion'),
    veBalance: esAdmin || tiene('produccion') || tiene('gerencia'),
    reabreTurnos: esAdmin, // Turnos v3: el administrador corrige cualquier turno (reabre con motivo).
    corrigeTurnosEnPlazo: esAdmin || tiene('produccion'), // Plazo de 24 h: producción corrige dentro del plazo.
    soloPlanta: perfiles.length === 1 && tiene('planta'),
    vePendientes: esAdmin || tiene('gerencia'),
    apruebaAjustesLote: esAdmin || tiene('gerencia'),
    veExistenciasSilos: esAdmin || tiene('gerencia'),
    veReportesPlanta: editaOperacion || tiene('gerencia') || tiene('produccion') || tiene('almacen'),
    gestionaCobranzas: esAdmin || tiene('gerencia') || (tiene('tesoreria') && !finRestringido),
    veCobranzas: esAdmin || tiene('gerencia') || ((tiene('tesoreria') || esComercial) && !finRestringido),
    apruebaCobranzas: esAdmin || tiene('gerencia'),
    gestionaTesoreria: esAdmin || tiene('gerencia') || (tiene('tesoreria') && !finRestringido),
    configuraTesoreria: esAdmin || tiene('gerencia'),
    modulosApagados,
    cargoErp,
    finRestringido,
  };
}
