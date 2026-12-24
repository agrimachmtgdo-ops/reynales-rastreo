/**
 * Gráficos del reporte, dibujados en SVG en el servidor (sin librerías).
 * Reglas: una sola escala por gráfico, marcas finas con punta redondeada, rejilla tenue,
 * etiquetas directas, el dato exacto al pasar el mouse (title) y siempre una tabla debajo.
 * Colores de marca validados: verde #00963F y dorado #E2A900 (el dorado lleva siempre su
 * valor escrito, porque tiene poco contraste sobre blanco); el café no se usa como serie.
 */
import { formatoHoras } from '@/lib/reportes';

export const COLOR_SERIE = ['var(--c-dato, #00963F)', 'var(--c-dato-2, #E2A900)', '#3A7BD5'] as const;

function escalaMaxima(maximo: number): { tope: number; marcas: number[] } {
  if (maximo <= 0) return { tope: 1, marcas: [0, 1] };
  const paso = 10 ** Math.floor(Math.log10(maximo));
  const tope = [1, 2, 2.5, 5, 10].map((m) => m * paso).find((t) => t >= maximo) ?? maximo;
  const n = tope / paso <= 2.5 ? 5 : 4;
  return { tope, marcas: Array.from({ length: n + 1 }, (_, i) => (tope / n) * i) };
}

const numero = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 1 });

/** Columnas verticales (ej. entregas por semana). */
export function GraficoColumnas({
  titulo, datos, unidad,
}: { titulo: string; datos: { etiqueta: string; valor: number; detalle?: string }[]; unidad: string }) {
  const ancho = 640, alto = 260, izq = 48, abajo = 40, arriba = 28;
  const { tope, marcas } = escalaMaxima(Math.max(0, ...datos.map((d) => d.valor)));
  const anchoBanda = (ancho - izq) / Math.max(1, datos.length);
  const barra = Math.min(36, anchoBanda * 0.6);
  const y = (v: number) => arriba + (alto - arriba - abajo) * (1 - v / tope);
  const mayor = Math.max(...datos.map((d) => d.valor));
  return (
    <figure className="grafico">
      <figcaption>{titulo}</figcaption>
      <svg viewBox={`0 0 ${ancho} ${alto}`} role="img" aria-label={`${titulo}. El detalle está en la tabla.`}>
        {marcas.map((m) => (
          <g key={m}>
            <line x1={izq} x2={ancho} y1={y(m)} y2={y(m)} className="rejilla-grafico" />
            <text x={izq - 6} y={y(m) + 6} textAnchor="end" className="eje">{numero(m)}</text>
          </g>
        ))}
        {datos.map((d, i) => {
          const x = izq + anchoBanda * i + (anchoBanda - barra) / 2;
          const h = Math.max(0, y(0) - y(d.valor));
          return (
            <g key={d.etiqueta} className="marca">
              <rect x={izq + anchoBanda * i} y={arriba} width={anchoBanda} height={alto - arriba - abajo} fill="transparent" />
              {h >= 4 ? <path d={`M${x},${y(0)} v${-(h - 4)} q0,-4 4,-4 h${barra - 8} q4,0 4,4 v${h - 4} z`} style={{ fill: COLOR_SERIE[0] }} />
                : h > 0 && <rect x={x} y={y(d.valor)} width={barra} height={h} style={{ fill: COLOR_SERIE[0] }} />}
              {d.valor > 0 && (d.valor === mayor || datos.length <= 6) && (
                <text x={x + barra / 2} y={y(d.valor) - 8} textAnchor="middle" className="valor">{numero(d.valor)}</text>
              )}
              <text x={x + barra / 2} y={alto - 12} textAnchor="middle" className="eje">{d.etiqueta}</text>
              <title>{`${d.etiqueta}: ${numero(d.valor)} ${unidad}${d.detalle ? ` · ${d.detalle}` : ''}`}</title>
            </g>
          );
        })}
      </svg>
    </figure>
  );
}

/** Barras horizontales ordenadas (ej. toneladas por cliente). */
export function GraficoBarras({
  titulo, datos, unidad, unidadUno,
}: { titulo: string; datos: { etiqueta: string; valor: number; detalle?: string }[]; unidad: string; unidadUno?: string }) {
  const u = (v: number) => (v === 1 && unidadUno ? unidadUno : unidad);
  const fila = 44, izq = 230, ancho = 640, der = 120;
  const alto = Math.max(1, datos.length) * fila + 8;
  const tope = Math.max(1, ...datos.map((d) => d.valor));
  const largo = (v: number) => ((ancho - izq - der) * v) / tope;
  return (
    <figure className="grafico">
      <figcaption>{titulo}</figcaption>
      <svg viewBox={`0 0 ${ancho} ${alto}`} role="img" aria-label={`${titulo}. El detalle está en la tabla.`}>
        <line x1={izq} x2={izq} y1={0} y2={alto} className="rejilla-grafico" />
        {datos.map((d, i) => {
          const w = largo(d.valor);
          const yy = i * fila + 8;
          return (
            <g key={d.etiqueta} className="marca">
              <rect x={0} y={yy - 4} width={ancho} height={fila} fill="transparent" />
              <text x={izq - 10} y={yy + 18} textAnchor="end" className="eje-nombre">
                {d.etiqueta.length > 18 ? `${d.etiqueta.slice(0, 17)}…` : d.etiqueta}
              </text>
              {w > 0 && <path d={`M${izq},${yy + 2} h${Math.max(0, w - 6)} q6,0 6,6 v12 q0,6 -6,6 h${-Math.max(0, w - 6)} z`} style={{ fill: COLOR_SERIE[0] }} />}
              <text x={izq + w + 8} y={yy + 20} className="valor">{numero(d.valor)} {u(d.valor)}</text>
              <title>{`${d.etiqueta}: ${numero(d.valor)} ${u(d.valor)}${d.detalle ? ` · ${d.detalle}` : ''}`}</title>
            </g>
          );
        })}
      </svg>
    </figure>
  );
}

/** Barra dividida: mediana de cada parte del viaje con transbordo, con leyenda y etiquetas. */
export function BarraPartes({ titulo, partes }: { titulo: string; partes: { nombre: string; horas: number | null }[] }) {
  const total = partes.reduce((s, p) => s + (p.horas ?? 0), 0);
  if (total <= 0) return <figure className="grafico"><figcaption>{titulo}</figcaption><p className="ayuda">Sin viajes con transbordo en el período.</p></figure>;
  const ancho = 640, alto = 34;
  let x = 0;
  return (
    <figure className="grafico">
      <figcaption>{titulo}</figcaption>
      <svg viewBox={`0 0 ${ancho} ${alto}`} role="img" aria-label={`${titulo}: ${partes.map((p) => `${p.nombre} ${formatoHoras(p.horas)}`).join(', ')}`}>
        {partes.map((p, i) => {
          const w = ((p.horas ?? 0) / total) * ancho;
          const segmento = (
            <g key={p.nombre} className="marca">
              <rect x={x} y={4} width={Math.max(0, w - 2)} height={26} rx={i === 0 || i === partes.length - 1 ? 4 : 0} style={{ fill: COLOR_SERIE[i] }} />
              {w > 70 && <text x={x + w / 2} y={22} textAnchor="middle" className={i === 1 ? 'valor-sobre-claro' : 'valor-sobre-oscuro'}>{formatoHoras(p.horas)}</text>}
              <title>{`${p.nombre}: ${formatoHoras(p.horas)} (mediana)`}</title>
            </g>
          );
          x += w;
          return segmento;
        })}
      </svg>
      <ul className="leyenda-grafico">
        {partes.map((p, i) => (
          <li key={p.nombre}><span className="muestra" style={{ background: COLOR_SERIE[i] }} aria-hidden="true" />{p.nombre}: <strong>{formatoHoras(p.horas)}</strong></li>
        ))}
      </ul>
    </figure>
  );
}

/** Barra de avance contra una meta (ej. puntualidad 90 %). */
export function BarraMeta({ titulo, valor, meta, detalle, rotulo = 'a tiempo' }: { titulo: string; valor: number | null; meta: number; detalle: string; rotulo?: string }) {
  const ancho = 640, alto = 40;
  return (
    <figure className="grafico">
      <figcaption>{titulo}</figcaption>
      {valor === null ? <p className="ayuda">{detalle}</p> : (
        <>
          <p style={{ margin: '0 0 6px' }}>
            <strong className="numero-meta">{Math.round(valor * 100)} %</strong> {rotulo} · meta {Math.round(meta * 100)} %{' '}
            {valor >= meta ? '✓ cumple' : '✗ por debajo de la meta'} <span className="ayuda">({detalle})</span>
          </p>
          <svg viewBox={`0 0 ${ancho} ${alto}`} role="img" aria-label={`${titulo}: ${Math.round(valor * 100)} %, meta ${Math.round(meta * 100)} %`}>
            <rect x={0} y={10} width={ancho} height={16} rx={4} style={{ fill: 'var(--c-pista, #ece7de)' }} />
            <rect x={0} y={10} width={Math.max(0, ancho * Math.min(1, valor))} height={16} rx={4} style={{ fill: COLOR_SERIE[0] }}>
              <title>{`${Math.round(valor * 100)} % ${rotulo}`}</title>
            </rect>
            <line x1={ancho * meta} x2={ancho * meta} y1={4} y2={32} style={{ stroke: 'var(--c-eje, #2b1d10)' }} strokeWidth={2} />
            <text x={ancho * meta} y={40} textAnchor="middle" className="eje">meta</text>
          </svg>
        </>
      )}
    </figure>
  );
}

/**
 * Línea de 12 meses (R5). Los meses sin dato cortan la línea (no se inventan ceros).
 * La meta, si la hay, es una línea punteada con su rótulo. Cada punto lleva su valor al pasar el mouse.
 */
export function GraficoLinea({
  titulo, datos, formato, meta, porcentaje = false, antetitulo, destacado,
}: {
  titulo: string;
  datos: { etiqueta: string; valor: number | null; detalle?: string }[];
  formato: (v: number) => string;
  meta?: number;
  porcentaje?: boolean;
  /** Rótulo corto sobre el título (ej. «Servicio al cliente»). */
  antetitulo?: string;
  /** Cifra del último mes a la derecha del título. */
  destacado?: { valor: string; detalle: string; tono?: 'cumple' | 'bajo' };
}) {
  const ancho = 640, alto = 240, izq = 56, der = 16, abajo = 36, arriba = 24;
  const valores = datos.map((d) => d.valor).filter((v): v is number => v !== null);
  const maximo = porcentaje ? 1 : Math.max(meta ?? 0, ...valores, 0);
  const { tope, marcas } = porcentaje ? { tope: 1, marcas: [0, 0.25, 0.5, 0.75, 1] } : escalaMaxima(maximo);
  const paso = (ancho - izq - der) / Math.max(1, datos.length - 1);
  const x = (i: number) => izq + (datos.length === 1 ? (ancho - izq - der) / 2 : paso * i);
  const y = (v: number) => arriba + (alto - arriba - abajo) * (1 - v / tope);
  // Tramos continuos (los meses sin dato cortan la línea).
  const tramos: { i: number; v: number }[][] = [];
  datos.forEach((d, i) => {
    if (d.valor === null) return;
    const ultimo = tramos[tramos.length - 1];
    if (ultimo && ultimo[ultimo.length - 1]!.i === i - 1) ultimo.push({ i, v: d.valor });
    else tramos.push([{ i, v: d.valor }]);
  });
  const ultimoConDato = [...datos.keys()].reverse().find((i) => datos[i]!.valor !== null);
  return (
    <figure className="grafico">
      {antetitulo || destacado ? (
        <figcaption className="grafico-cabeza">
          <span>{antetitulo && <small className="antetitulo-reportes">{antetitulo}</small>}<strong>{titulo}</strong></span>
          {destacado && <span className={`grafico-destacado ${destacado.tono ?? ''}`}><b>{destacado.valor}</b><small>{destacado.detalle}</small></span>}
        </figcaption>
      ) : <figcaption>{titulo}</figcaption>}
      {valores.length === 0 ? <p className="ayuda">Todavía no hay datos para este gráfico.</p> : (
        <svg viewBox={`0 0 ${ancho} ${alto}`} role="img" aria-label={`${titulo}. El detalle está en la tabla.`}>
          {marcas.map((m) => (
            <g key={m}>
              <line x1={izq} x2={ancho - der} y1={y(m)} y2={y(m)} className="rejilla-grafico" />
              <text x={izq - 6} y={y(m) + 5} textAnchor="end" className="eje">{porcentaje ? `${Math.round(m * 100)} %` : numero(m)}</text>
            </g>
          ))}
          {meta !== undefined && meta <= tope && (
            <g>
              <line x1={izq} x2={ancho - der} y1={y(meta)} y2={y(meta)} style={{ stroke: 'var(--c-eje, #2b1d10)' }} strokeWidth={1.5} strokeDasharray="5 4" />
              <text x={izq + 6} y={y(meta) - 6} className="eje">meta {formato(meta)}</text>
            </g>
          )}
          {tramos.map((t) => (
            <path key={t[0]!.i} d={t.map((p, k) => `${k ? 'L' : 'M'}${x(p.i)},${y(p.v)}`).join(' ')}
              fill="none" style={{ stroke: COLOR_SERIE[0] }} strokeWidth={2.5} strokeLinecap="round" strokeLinejoin="round" />
          ))}
          {datos.map((d, i) => (
            <g key={d.etiqueta} className="marca">
              <rect x={x(i) - paso / 2} y={arriba} width={paso} height={alto - arriba - abajo} fill="transparent" />
              {d.valor !== null && <circle cx={x(i)} cy={y(d.valor)} r={4} fill="#fff" style={{ stroke: COLOR_SERIE[0] }} strokeWidth={2.5} />}
              {d.valor !== null && i === ultimoConDato && (
                <text x={i === datos.length - 1 && datos.length > 1 ? x(i) - 8 : x(i)} y={y(d.valor) - 10} textAnchor={i === datos.length - 1 && datos.length > 1 ? 'end' : 'middle'} className="valor">{formato(d.valor)}</text>
              )}
              {(datos.length <= 6 || i % 2 === (datos.length - 1) % 2) && (
                <text x={x(i)} y={alto - 12} textAnchor="middle" className="eje">{d.etiqueta}</text>
              )}
              <title>{`${d.etiqueta}: ${d.valor === null ? 'sin datos' : formato(d.valor)}${d.detalle ? ` · ${d.detalle}` : ''}`}</title>
            </g>
          ))}
        </svg>
      )}
    </figure>
  );
}

/**
 * Barras horizontales ordenadas con una línea de referencia (meta o promedio). Cada barra lleva su
 * valor y un texto (ej. el estado), para que el gráfico se lea sin depender del color.
 */
export function GraficoBarrasReferencia({
  titulo, datos, referencia, maximo, formato,
}: {
  titulo: string;
  datos: { etiqueta: string; valor: number; texto?: string; color?: string; detalle?: string }[];
  referencia?: { valor: number; texto: string };
  maximo?: number;
  formato: (v: number) => string;
}) {
  const fila = 40, izq = 200, ancho = 640, der = 170, arriba = referencia ? 22 : 6;
  const alto = Math.max(1, datos.length) * fila + arriba + 4;
  const tope = maximo ?? Math.max(1e-9, referencia?.valor ?? 0, ...datos.map((d) => d.valor)) * 1.05;
  const largo = (v: number) => ((ancho - izq - der) * Math.max(0, Math.min(v, tope))) / tope;
  return (
    <figure className="grafico">
      <figcaption>{titulo}</figcaption>
      {datos.length === 0 ? <p className="ayuda">Todavía no hay datos para este gráfico.</p> : (
        <svg viewBox={`0 0 ${ancho} ${alto}`} role="img" aria-label={`${titulo}. El detalle está en la tabla.`}>
          <line x1={izq} x2={izq} y1={arriba - 4} y2={alto} className="rejilla-grafico" />
          {datos.map((d, i) => {
            const w = largo(d.valor);
            const yy = arriba + i * fila;
            const color = d.color ?? COLOR_SERIE[0];
            return (
              <g key={`${d.etiqueta}-${i}`} className="marca">
                <rect x={0} y={yy} width={ancho} height={fila} fill="transparent" />
                <text x={izq - 10} y={yy + 24} textAnchor="end" className="eje-nombre">
                  {d.etiqueta.length > 22 ? `${d.etiqueta.slice(0, 21)}…` : d.etiqueta}
                </text>
                {w > 0 && <path d={`M${izq},${yy + 8} h${Math.max(0, w - 6)} q6,0 6,6 v12 q0,6 -6,6 h${-Math.max(0, w - 6)} z`} style={{ fill: color }} />}
                <text x={izq + w + 8} y={yy + 24} className="valor">{formato(d.valor)}{d.texto ? ` · ${d.texto}` : ''}</text>
                <title>{`${d.etiqueta}: ${formato(d.valor)}${d.texto ? ` · ${d.texto}` : ''}${d.detalle ? ` · ${d.detalle}` : ''}`}</title>
              </g>
            );
          })}
          {referencia && referencia.valor <= tope && (
            <g>
              <line x1={izq + largo(referencia.valor)} x2={izq + largo(referencia.valor)} y1={arriba - 4} y2={alto} style={{ stroke: 'var(--c-eje, #2b1d10)' }} strokeWidth={1.5} strokeDasharray="5 4" />
              <text x={izq + largo(referencia.valor)} y={12} textAnchor="middle" className="eje">{referencia.texto}</text>
            </g>
          )}
        </svg>
      )}
    </figure>
  );
}
