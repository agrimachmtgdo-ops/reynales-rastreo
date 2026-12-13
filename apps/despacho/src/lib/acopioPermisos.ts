/**
 * Fase 1 · E · Permisos del acopio en un solo lugar: qué ve y qué hace cada perfil en las Partes A a E.
 *
 * Es la misma tabla que arma acopio_permisos() en la base (migración 20271010000100) y la que está en docs/ACOPIO.md;
 * apps/despacho/pruebas/acopioReportes.test.ts y supabase/tests/439_acopio_reportes_encendido.sql comparan las dos con
 * la misma lista. El panel la usa para mostrar u ocultar pestañas, botones, cifras del tablero y reportes; quien manda
 * es la base (cada función se niega con 42501 a quien no corresponde).
 *
 * No hay un perfil «acopio»: los roles del acopio se cubren con los perfiles de hoy (ver ROLES_ACOPIO).
 */
import {
  decideAcopio, moduloActivo, registraPagosAcopio, veAcopio, veCuentasAcopio, veLiquidacionAcopio, type Perfil, type Permisos,
} from './perfiles.ts';

export type ReporteAcopio = 'recepcion' | 'calidad' | 'microlotes' | 'liquidaciones' | 'saldos' | 'pagos';
export const REPORTES_ACOPIO: ReporteAcopio[] = ['recepcion', 'calidad', 'microlotes', 'liquidaciones', 'saldos', 'pagos'];

export type PermisosAcopio = {
  activo: boolean;
  // Parte A · boletas y productores
  ve_acopio: boolean; registra_boletas: boolean; anula_boletas: boolean; carga_productores: boolean; configura: boolean;
  // Parte B · calidad, microlotes y aflatoxina
  registra_calidad: boolean; retiene_microlotes: boolean; decide_microlotes: boolean; corrige_calidad_liberada: boolean; libera_fuera_limite: boolean;
  // Parte C · precios y liquidaciones
  ve_liquidaciones: boolean; prepara_liquidaciones: boolean; aprueba_liquidaciones: boolean; cambia_precios: boolean;
  // Parte D · cuentas y pagos a productores
  ve_pagos: boolean; registra_pagos: boolean; anula_pagos: boolean;
  // Parte E · reportes
  reportes: Record<ReporteAcopio, boolean>;
};

type Base = Pick<Permisos, 'esAdmin' | 'perfiles' | 'modulosApagados' | 'registraRecepciones' | 'editaPlanta'>;

/** Qué ve y hace en el acopio quien tiene estos permisos (todo false con el módulo apagado). */
export function permisosAcopio(p: Base): PermisosAcopio {
  const a = moduloActivo(p, 'acopio');
  const ve = a && veAcopio(p);
  const liq = a && veLiquidacionAcopio(p);
  const pagos = a && veCuentasAcopio(p);
  const recibe = a && p.registraRecepciones;
  const decide = a && decideAcopio(p);
  return {
    activo: a,
    ve_acopio: ve,
    registra_boletas: recibe,
    anula_boletas: decide,
    carga_productores: a && p.editaPlanta,
    configura: a && p.esAdmin,
    registra_calidad: recibe,
    retiene_microlotes: recibe || (a && p.perfiles.includes('gerencia')),
    decide_microlotes: decide,
    // Corregir la calidad de un microlote ya liberado: gerencia o el administrador (Parte B).
    corrige_calidad_liberada: decide,
    libera_fuera_limite: a && p.esAdmin,
    ve_liquidaciones: liq,
    // preparar_liquidacion_acopio: administrador, gerencia o producción (los mismos que ven las liquidaciones).
    prepara_liquidaciones: liq,
    aprueba_liquidaciones: decide,
    cambia_precios: decide,
    ve_pagos: pagos,
    registra_pagos: a && registraPagosAcopio(p),
    anula_pagos: decide,
    reportes: { recepcion: ve, calidad: ve, microlotes: ve, liquidaciones: liq, saldos: pagos, pagos },
  };
}

/** Reportes que puede abrir, en el orden de la pantalla. */
export const reportesPermitidos = (p: PermisosAcopio): ReporteAcopio[] => REPORTES_ACOPIO.filter((r) => p.reportes[r]);

/** Las acciones con «sí», ordenadas: «activo,ve_acopio,…,reportes.pagos» (para comparar con la base en las pruebas). */
export function accionesPermitidas(p: PermisosAcopio): string[] {
  const { reportes, ...resto } = p;
  return [...Object.entries(resto).filter(([, v]) => v).map(([k]) => k), ...REPORTES_ACOPIO.filter((r) => reportes[r]).map((r) => `reportes.${r}`)].sort();
}

/** Los roles del encargo y el perfil de hoy que los cubre (docs/ACOPIO.md). */
export const ROLES_ACOPIO: { rol: string; perfiles: Perfil[]; hace: string }[] = [
  { rol: 'Recepción', perfiles: ['almacen', 'produccion'], hace: 'Registra boletas (báscula de plataforma) y crea microlotes.' },
  { rol: 'Calidad', perfiles: ['almacen', 'produccion'], hace: 'Registra el análisis de la muestra y los resultados de aflatoxina; retiene un microlote.' },
  { rol: 'Liquidación', perfiles: ['produccion'], hace: 'Prepara las liquidaciones y las envía a revisión.' },
  { rol: 'Gerencia', perfiles: ['gerencia'], hace: 'Aprueba liquidaciones, decide los retenidos, cambia precios y anula boletas y pagos.' },
  { rol: 'Pagos', perfiles: ['tesoreria'], hace: 'Registra pagos y anticipos a productores; ve saldos y pagos (sin precios).' },
];
