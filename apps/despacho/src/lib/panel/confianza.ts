/**
 * Panel gerencial · cuánto se puede confiar en cada cifra (01.01). Cada control dice cuántos casos cumplen, de cuántos y qué falta. No hay nota general: promediar
 * áreas pide reglas y pesos que Gerencia todavía no aprobó, y un promedio alto taparía un bloqueo. Nunca califica a una persona.
 */
import { AREAS } from '../alarmas.ts';
import type { DatosPanel } from './vistas.ts';
import { sinPresentacion } from './cobertura.ts';
import { saldosOcultos } from './inventario.ts';
import { cifra, suma, type Tabla } from './modelo.ts';

export interface Control { area: string; control: string; cumple: number | null; de: number | null; unidad?: 'kg'; falta: string; enlace: string }
const APROBADO = 'Falta la aprobación del turno';

export function controles(d: DatosPanel): Control[] {
  const r: Control[] = [], pr = d.produccion && !d.produccion.error ? d.produccion.lineas : null, inv = d.inventario, com = d.comercial, fin = d.finanzas, ts = d.desempeno?.turnos ?? null, cerrados = ts?.filter((x) => x.estado !== 'abierto') ?? null, ciego = inv ? saldosOcultos(inv) : null;
  const add = (area: string, control: string, cumple: number | null, de: number | null, falta: string, enlace: string, unidad?: 'kg') => r.push({ area, control, cumple, de, falta, enlace, unidad });
  add('Producción', 'Turnos aprobados', pr && suma(pr.map((l) => l.aprobados)), pr && suma(pr.map((l) => l.turnos)), APROBADO, '/produccion/turnos?estado=atender');
  add('Producción', 'Turnos registrados a tiempo', cerrados && cerrados.filter((x) => !x.registro_tardio && !x.cierre_tardio).length, cerrados && cerrados.length, 'La demora puede ser del sistema, del turno o de otra área', '/produccion/turnos');
  add('Producción', 'Turnos cerrados sin devolución', cerrados && cerrados.filter((x) => !x.devuelto && !x.reabierto).length, cerrados && cerrados.length, 'Se corrigió después de cerrar. Puede repetir turnos del renglón anterior', '/produccion/turnos');
  const conCierre = pr?.filter((l) => !l.estimado) ?? null;
  if (conCierre?.length) { const dias = suma(conCierre.map((l) => (l.dias ?? []).filter((x) => Number(x.turnos) > 0).length)); add('Producción', 'Días de soya para leche con cierre', Math.max(0, dias - suma(conCierre.map((l) => l.dias_sin_cierre))), dias, 'Falta el cierre del día', '/produccion/balance'); }
  if (ciego) add('Almacenes', 'Existencias comprobadas', null, null, ciego.nota, '/produccion/confiabilidad');
  else {
    const c = inv?.confiabilidad?.cobertura, ex = inv?.existencias;
    add('Almacenes', 'Existencias comprobadas', c ? Number(c.verificado_kg) || 0 : null, c ? Number(c.teorico_kg) : null, 'Falta contar en planta: no significa que el producto no esté', '/produccion/confiabilidad', 'kg');
    add('Calidad', 'Lotes con decisión de Calidad', ex ? ex.filter((e) => e.impedimento !== 'En análisis' && e.impedimento !== 'En producción').length : null, ex ? ex.length : null, 'Esperan un resultado', '/lotes');
  }
  add('Comercial', 'Pedidos con presentación definida', com?.compromisos ? com.compromisos.filter((c) => !sinPresentacion(c)).length : null, com?.compromisos?.length ?? null, 'Sin presentación no se sabe qué envasar', '/existencias/compromisos');
  const t = com?.despachos?.t;
  add('Logística', 'Despachos con ticket de balanza', t ? t.camiones - t.sinTicket : null, t ? t.camiones : null, 'Su peso es el declarado', '/reportes/despachos');
  if (fin?.acceso) {
    add('Finanzas', 'Cuentas con saldo inicial aprobado', fin.cuentas ? fin.cuentas.aprobadas : null, fin.cuentas ? fin.cuentas.activas : null, 'Sin él, el saldo no es el dinero que hay', '/erp/posicion');
    add('Finanzas', 'Lotes de soya con precio', fin.soya ? fin.soya.filter((x) => x.monto !== null && x.moneda).length : null, fin.soya ? fin.soya.length : null, 'La deuda existe y no se puede calcular', '/erp/soya');
  }
  for (const a of d.desempeno?.tiempos?.areas ?? []) add(AREAS[a.area] ?? a.area, 'Avisos resueltos a tiempo', a.aTiempo, a.evaluadas, 'Solo los que tienen plazo y ya se pueden evaluar', '/reportes/alarmas');
  return r;
}
const texto = (c: Control, v: number | null) => (v === null ? 'Sin dato' : c.unidad ? cifra(v, c.unidad) : v.toLocaleString('es-BO'));
export function tablaConfianza(cs: Control[]): Tabla {
  return {
    id: 'confianza', titulo: 'Confianza por área', nota: 'Cada renglón es un control distinto: dos porcentajes pueden contar el mismo turno y no se suman. Índice por área e índice general: sin calcular. Son una propuesta hasta que Gerencia apruebe sus reglas y pesos. No califica a ninguna persona.',
    columnas: [{ t: 'Área' }, { t: 'Control' }, { t: 'Cumplen', der: true }, { t: 'De', der: true }, { t: 'Parte', der: true }, { t: 'Qué falta' }],
    filas: [...cs].sort((a, b) => a.area.localeCompare(b.area, 'es')).map((c) => { const pct = c.cumple !== null && c.de ? (c.cumple / c.de) * 100 : null; return [{ t: c.area }, { t: c.control, enlace: c.enlace }, { t: texto(c, c.cumple), v: c.cumple }, { t: texto(c, c.de), v: c.de }, pct === null ? { t: c.de === 0 ? 'Sin casos' : 'Sin dato', v: null } : { t: cifra(pct, '%'), v: Math.round(pct * 10) / 10, tono: pct >= 95 ? 'bien' as const : pct >= 60 ? 'atencion' as const : 'alerta' as const }, { t: c.cumple !== null && c.cumple === c.de ? 'Nada' : c.falta }]; }),
    vacio: 'No se pudieron leer los controles.',
  };
}
