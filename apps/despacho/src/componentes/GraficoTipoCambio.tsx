import { formatoTc } from '@/lib/tipoCambio';

const MESES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
const corta = (f: string) => `${Number(f.slice(8, 10))} ${MESES[Number(f.slice(5, 7)) - 1]}`;

/**
 * Línea diaria del tipo de cambio. La escala va del mínimo al máximo del rango (con margen),
 * porque las variaciones son de centavos. Los días manuales llevan un punto café.
 */
export default function GraficoTipoCambio({ dias }: { dias: { fecha: string; bs_por_usd: number; fuente: string }[] }) {
  if (dias.length < 2) return <p className="ayuda">Todavía no hay suficientes días para el gráfico.</p>;
  const ancho = 800, alto = 230, izq = 72, der = 14, arriba = 14, abajo = 28;
  const valores = dias.map((d) => d.bs_por_usd);
  // Escala con líneas guía «redondas» (0,05 · 0,1 · 0,25 · 0,5 · 1 Bs), unas 3 o 4.
  const bruto = Math.min(...valores), tope = Math.max(...valores);
  const paso = [0.05, 0.1, 0.25, 0.5, 1, 2].find((p) => (tope - bruto) / p <= 4) ?? 2;
  let min = Math.floor(bruto / paso) * paso, max = Math.ceil(tope / paso) * paso;
  if (max - min < paso * 2) { min -= paso; max += paso; }
  const guias: number[] = [];
  for (let g = min; g <= max + paso / 2; g += paso) guias.push(Math.round(g * 100) / 100);
  const x = (i: number) => izq + ((ancho - izq - der) * i) / (dias.length - 1);
  const y = (v: number) => arriba + (alto - arriba - abajo) * (1 - (v - min) / (max - min));
  const linea = dias.map((d, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(d.bs_por_usd).toFixed(1)}`).join(' ');
  const ultimo = dias[dias.length - 1]!;
  // Rótulos de fecha: unos 6 repartidos.
  const cada = Math.max(1, Math.ceil(dias.length / 6));
  return (
    <svg className="tc-grafico" viewBox={`0 0 ${ancho} ${alto}`} role="img"
      aria-label={`Tipo de cambio del ${corta(dias[0]!.fecha)} al ${corta(ultimo.fecha)}: de ${formatoTc(dias[0]!.bs_por_usd)} a ${formatoTc(ultimo.bs_por_usd)} bolivianos por dólar. El detalle está en el historial.`}>
      {guias.map((g) => (
        <g key={g}>
          <line x1={izq} x2={ancho - der} y1={y(g)} y2={y(g)} className="rejilla-grafico" />
          <text x={izq - 6} y={y(g) + 4} textAnchor="end" className="eje">{g.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}</text>
        </g>
      ))}
      <path d={linea} fill="none" style={{ stroke: 'var(--c-dato, #00963F)' }} strokeWidth={2.5} strokeLinejoin="round" strokeLinecap="round" />
      {dias.map((d, i) => (
        <g key={d.fecha} className="marca">
          <rect x={x(i) - (ancho - izq - der) / dias.length / 2} y={arriba} width={(ancho - izq - der) / dias.length} height={alto - arriba - abajo} fill="transparent" />
          {d.fuente === 'manual' && <circle cx={x(i)} cy={y(d.bs_por_usd)} r={4} style={{ fill: 'var(--c-titulo, #5A371B)' }} />}
          {(i % cada === 0 && i < dias.length - cada / 2) && <text x={x(i)} y={alto - 8} textAnchor="middle" className="eje">{corta(d.fecha)}</text>}
          <title>{`${corta(d.fecha)}: Bs ${formatoTc(d.bs_por_usd)}${d.fuente === 'manual' ? ' (manual)' : ''}`}</title>
        </g>
      ))}
      <text x={ancho - der} y={alto - 8} textAnchor="end" className="eje">{corta(ultimo.fecha)}</text>
      <circle cx={x(dias.length - 1)} cy={y(ultimo.bs_por_usd)} r={5.5} fill="#E2A900" stroke="#fff" strokeWidth={2} />
    </svg>
  );
}
