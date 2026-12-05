/**
 * Toneladas recibidas por día, semana o mes: columna verde = peso líquido, tope dorado = descuento
 * (la columna entera es el neto físico). El detalle va en el título de cada columna y en la tabla.
 */
export default function GraficoRecepciones({ datos }: { datos: { clave: string; etiqueta: string; netoKg: number; liquidoKg: number; camiones: number }[] }) {
  const ancho = 720, alto = 250, izq = 44, abajo = 34, arriba = 24;
  const maxT = Math.max(0, ...datos.map((d) => d.netoKg / 1000));
  const paso = maxT <= 0 ? 1 : 10 ** Math.floor(Math.log10(maxT)) * (maxT / 10 ** Math.floor(Math.log10(maxT)) > 5 ? 2 : maxT / 10 ** Math.floor(Math.log10(maxT)) > 2 ? 1 : 0.5);
  const tope = Math.max(paso, Math.ceil(maxT / paso) * paso);
  const marcas = Array.from({ length: Math.round(tope / paso) + 1 }, (_, i) => +(i * paso).toFixed(3));
  const banda = (ancho - izq) / Math.max(1, datos.length);
  const barra = Math.min(120, banda * 0.72);
  const y = (t: number) => arriba + (alto - arriba - abajo) * (1 - t / tope);
  // Con muchas columnas se muestra una etiqueta cada tanto.
  const cada = Math.max(1, Math.ceil(datos.length / 12));
  const t = (kg: number) => (kg / 1000).toLocaleString('es-BO', { maximumFractionDigits: kg >= 100_000 ? 0 : 1 });
  const mayor = Math.max(...datos.map((d) => d.netoKg));
  return (
    <svg className="rr-grafico" viewBox={`0 0 ${ancho} ${alto}`} role="img" aria-label="Toneladas recibidas por período. El detalle está en la tabla de abajo.">
      {marcas.map((m) => (
        <g key={m}>
          <line x1={izq} x2={ancho} y1={y(m)} y2={y(m)} className="rr-rejilla" />
          <text x={izq - 6} y={y(m) + 4} textAnchor="end" className="rr-eje">{m.toLocaleString('es-BO')}</text>
        </g>
      ))}
      {datos.map((d, i) => {
        const x = izq + banda * i + (banda - barra) / 2;
        const hNeto = y(0) - y(d.netoKg / 1000);
        const hLiq = y(0) - y(d.liquidoKg / 1000);
        const grado = d.netoKg > 0 ? (100 * d.liquidoKg) / d.netoKg : null;
        return (
          <g key={d.clave}>
            <title>{`${d.etiqueta}: neto ${t(d.netoKg)} t · líquido ${t(d.liquidoKg)} t · ${d.camiones} camión${d.camiones === 1 ? '' : 'es'}${grado != null ? ` · grado ${grado.toLocaleString('es-BO', { maximumFractionDigits: 2 })}` : ''}`}</title>
            <rect x={izq + banda * i} y={arriba} width={banda} height={alto - arriba - abajo} fill="transparent" />
            {hNeto > 0 && <rect x={x} y={y(d.netoKg / 1000)} width={barra} height={Math.max(hNeto - hLiq, 0)} className="rr-col-desc" rx={barra > 12 ? 3 : 0} />}
            {hLiq > 0 && <rect x={x} y={y(d.liquidoKg / 1000)} width={barra} height={hLiq} className="rr-col-liq" />}
            {d.netoKg > 0 && (datos.length <= 12 || d.netoKg === mayor) && (
              <text x={x + barra / 2} y={y(d.netoKg / 1000) - 6} textAnchor="middle" className="rr-valor">{t(d.netoKg)} t</text>
            )}
            {i % cada === 0 && <text x={x + barra / 2} y={alto - 12} textAnchor="middle" className="rr-eje">{d.etiqueta}</text>}
          </g>
        );
      })}
    </svg>
  );
}
