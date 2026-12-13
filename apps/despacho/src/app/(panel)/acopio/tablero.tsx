import Link from 'next/link';
import { kgTexto } from '@/lib/acopio';
import { kg2Texto } from '@/lib/acopioCalidad';
import { centavosTexto } from '@/lib/acopioPagos';
import type { TableroAcopio } from '@/lib/acopioReportes';

/**
 * Fase 1 · E · Tablero de la página del acopio (tablero_acopio() en la base): kg de hoy y de los últimos 7 días,
 * microlotes pendientes de laboratorio y retenidos, liquidaciones en revisión y saldo a pagar por moneda. Cada cifra sale
 * solo si el perfil la puede ver (la base no la manda si no). Sin la migración de la Parte E, no se muestra.
 */
export function Tablero({ t }: { t: TableroAcopio | null }) {
  if (!t) return null;
  const r = t.recepcion;
  const l = t.liquidaciones;
  const saldos = t.pagos?.saldos ?? [];
  const cifras: { titulo: string; valor: string; detalle?: string; clase?: string; href?: string }[] = [];
  if (r) {
    cifras.push({ titulo: 'Acopio de hoy', valor: kgTexto(r.kg_hoy), detalle: `${r.boletas_hoy} ${r.boletas_hoy === 1 ? 'boleta' : 'boletas'}`, clase: 'verde' });
    cifras.push({ titulo: 'Últimos 7 días', valor: kgTexto(r.kg_semana), detalle: `${r.boletas_semana} ${r.boletas_semana === 1 ? 'boleta' : 'boletas'}`, href: '/acopio/reportes?reporte=recepcion' });
    cifras.push({ titulo: 'Esperan laboratorio', valor: String(r.pendientes_laboratorio), detalle: kg2Texto(r.kg_pendientes), clase: r.pendientes_laboratorio ? 'ambar' : undefined, href: '/acopio/microlotes' });
    cifras.push({ titulo: 'Retenidos', valor: String(r.retenidos), detalle: kg2Texto(r.kg_retenidos), clase: r.retenidos ? 'rojo' : undefined, href: '/acopio/microlotes' });
  }
  if (l) {
    cifras.push({ titulo: 'Liquidaciones en revisión', valor: String(l.en_revision), detalle: `${l.borradores} en borrador${l.con_avisos ? ` · ${l.con_avisos} con avisos` : ''}`, href: '/acopio/liquidaciones' });
  }
  for (const s of saldos) {
    cifras.push({
      titulo: `Saldo a pagar (${s.moneda})`, valor: centavosTexto(s.por_pagar_cts, s.moneda), clase: s.vencidas ? 'rojo' : undefined, href: '/acopio/cuentas',
      detalle: [s.vencidas ? `${s.vencidas} vencidas` : null, s.vencen_semana ? `${s.vencen_semana} vencen esta semana` : null,
        s.a_favor_cts ? `a favor ${centavosTexto(s.a_favor_cts, s.moneda)}` : null].filter(Boolean).join(' · ') || undefined,
    });
  }
  if (t.pagos && saldos.length === 0) cifras.push({ titulo: 'Saldo a pagar', valor: '0', detalle: 'Nada pendiente con productores', href: '/acopio/cuentas' });
  if (cifras.length === 0) return null;
  return (
    <div className="rp-cifras" aria-label="Tablero del acopio">
      {cifras.map((c) => (
        <div key={c.titulo}>
          <small>{c.href ? <Link href={c.href}>{c.titulo}</Link> : c.titulo}</small>
          <strong className={c.clase}>{c.valor}</strong>
          {c.detalle && <span>{c.detalle}</span>}
        </div>
      ))}
    </div>
  );
}
