/**
 * ERP · Registrar pago o anticipo (diseño Subframe «ERP 04 v3», aprobado 2026-12-16): cálculos puros del formulario.
 * Repiten en pantalla las reglas que la base aplica al guardar (erp_pago_registrar y erp_puede_aprobar en
 * supabase/migrations/20280303000100_erp_fase1_compras_deudas.sql), para avisar antes y no recién al registrar.
 * La base sigue siendo la que decide.
 */
import { leerMonto } from './tesoreria.ts';

export type Moneda = 'BOB' | 'USD';

/** Desde este monto (en Bs) aprueba solo el Gerente General. */
export const LIMITE_GERENTE_BS = 20000;
/** Desde este monto (en Bs) el pago va por banco: no en efectivo (bancarización). */
export const LIMITE_EFECTIVO_BS = 50000;
/** El mismo respaldo que usa la base (erp_bs) cuando no hay tipo de cambio cargado. */
export const TC_RESPALDO = 6.96;

export const r2 = (n: number) => Math.round(n * 100) / 100;

/**
 * Lee el monto como lo escribe la gente en Bolivia: «40.000» = cuarenta mil, «1.234,5», «1234.5». Usa el mismo lector
 * que Tesorería (y que registrarPago en el servidor), para que lo que se ve en el resumen sea lo que se guarda.
 * Vacío, inválido o negativo = 0.
 */
export function leerCifra(v: string): number {
  const n = leerMonto(v);
  return n !== null && Number.isFinite(n) && n > 0 ? n : 0;
}

/** «36.600,00»: para escribir en el campo de monto. */
export const cifraCampo = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

export function enBs(monto: number, moneda: Moneda, tc: number | null): number {
  return moneda === 'USD' ? monto * (tc && tc > 0 ? tc : TC_RESPALDO) : monto;
}

/** Lo que aún se puede pagar al tercero: lo que se le debe menos lo que ya está en trámite (nunca negativo). */
export function disponible(saldo: number, enTramite: number): number {
  return Math.max(r2(saldo - enTramite), 0);
}

/**
 * Quién aprueba, igual que erp_puede_aprobar: nadie aprueba lo que registró; si registró el Gerente General, aprueba
 * el Jefe administrativo financiero; la estiba la aprueba cualquiera de los dos; desde Bs 20.000, el Gerente General.
 */
export function quienAprueba(montoBs: number, origen: string | null, cargoRegistra: string | null): string {
  if (cargoRegistra === 'gerente_general') return 'el Jefe administrativo financiero';
  if (origen === 'estiba') return cargoRegistra === 'jefe_adm_financiero' ? 'el Gerente General' : 'el Jefe administrativo financiero o el Gerente General';
  if (montoBs >= LIMITE_GERENTE_BS) return 'el Gerente General (desde Bs 20.000)';
  return cargoRegistra === 'jefe_adm_financiero' ? 'el Gerente General' : 'el Jefe administrativo financiero (hasta Bs 20.000)';
}

export type Aviso = { tono: 'error' | 'espera'; texto: string };

/** Avisos del formulario antes de registrar (los mismos rechazos de la base, dichos a tiempo). */
export function avisos(d: {
  tipo: 'pago' | 'anticipo'; monto: number; moneda: Moneda; medio: string; tc: number | null;
  disponible: number; tieneTercero: boolean; pendienteDocumento: number | null;
}): Aviso[] {
  const lista: Aviso[] = [];
  const bs = enBs(d.monto, d.moneda, d.tc);
  if (d.medio === 'efectivo' && bs >= LIMITE_EFECTIVO_BS) {
    lista.push({ tono: 'error', texto: 'Desde Bs 50.000 el pago va por banco, no en efectivo. Elija transferencia, cheque, depósito o QR.' });
  }
  if (d.tipo === 'pago' && d.tieneTercero && d.monto > 0 && r2(d.monto) > d.disponible) {
    lista.push({
      tono: 'error',
      texto: d.disponible > 0
        ? `El pago supera lo que se le puede pagar (${d.moneda === 'USD' ? '$us' : 'Bs'} ${cifraCampo(d.disponible)}). Si es adelantado, regístrelo como anticipo.`
        : 'No se le debe nada en esta moneda (o ya está todo en trámite). Si es adelantado, regístrelo como anticipo.',
    });
  } else if (d.tipo === 'pago' && d.pendienteDocumento !== null && d.monto > 0 && r2(d.monto) > d.pendienteDocumento) {
    lista.push({ tono: 'espera', texto: 'El monto pasa lo pendiente de ese documento: el resto se aplica a la deuda general del tercero.' });
  }
  return lista;
}
