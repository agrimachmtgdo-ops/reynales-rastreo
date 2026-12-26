import Link from 'next/link';
import { cifra, etiqueta, textoValor, type CeldaTabla, type Decision, type Grafico, type Indicador, type Seccion, type Tabla, type Tono } from '@/lib/panel/modelo';

/** Piezas del Panel gerencial. Solo dibujan lo que ya viene calculado en lib/panel. */
const TONO: Record<Tono, string> = { bien: 'bien', atencion: 'atencion', alerta: 'alerta', neutro: '' };
const SIGNO: Record<Tono, string> = { bien: '✓', atencion: '!', alerta: '▲', neutro: '' };
const PALABRA: Record<Tono, string> = { bien: 'Bien', atencion: 'Atención', alerta: 'Alerta', neutro: '' };
/** Filas que se dibujan; el Excel lleva todas. */
const MAX_FILAS = 60;

export function Tarjeta({ i }: { i: Indicador }) {
  const e = etiqueta(i), t = i.tono ?? 'neutro';
  return (
    <article className={`pg-tarjeta ${TONO[t]}`}>
      <h3>{i.nombre}{t !== 'neutro' && <span className={`pg-tono ${TONO[t]}`}><span aria-hidden="true">{SIGNO[t]}</span> {PALABRA[t]}</span>}</h3>
      <p className={i.valor === null ? 'pg-valor pg-falta' : 'pg-valor'}>{textoValor(i)}</p>
      {i.ademas && <p className="pg-ademas">{i.ademas}</p>}
      {e && <p className={`pg-etiqueta${i.falta ? ' provisional' : ''}`}>{e}</p>}
      {(i.meta || i.comparacion) && <p className="pg-comparacion">{[i.meta, i.comparacion].filter(Boolean).join('. ')}</p>}
      {i.nota && <p className="pg-nota">{i.nota}</p>}
      <p className="pg-fuente">{[i.alcance, i.fuente, i.corte].filter(Boolean).join(' · ')}</p>
      {i.enlace && <Link className="pg-detalle" href={i.enlace} aria-label={`Ver detalle de ${i.nombre}`}>Ver detalle</Link>}
    </article>
  );
}

function Barras({ g }: { g: Grafico }) {
  const max = Math.max(1, ...g.puntos.flatMap((p) => [p.real ?? 0, p.meta ?? 0])), alto = (v: number) => `${Math.max(1, (v / max) * 100)}%`;
  const estimado = g.puntos.some((p) => p.estimado), conMeta = g.puntos.some((p) => p.meta);
  return (
    <figure className="pg-grafico">
      <figcaption><strong>{g.titulo}</strong>{g.nota && conMeta && <span>{g.nota}</span>}</figcaption>
      <ul className="pg-leyenda"><li><i className={estimado ? 'pg-marca estimada' : 'pg-marca'} />{g.real}</li>{conMeta ? <li><i className="pg-marca raya" />{g.meta}</li> : <li>Sin plan aprobado en estos días</li>}</ul>
      {g.puntos.length === 0 ? <p className="pg-vacio">No hay días con registro en el período.</p> : (
        <div className="pg-barras" aria-hidden="true">
          <span className="pg-tope">{cifra(max, g.unidad)}</span>
          {g.puntos.map((p, i) => (
            <div key={p.etiqueta} className="pg-dia" title={`${p.etiqueta}: ${p.real === null ? 'pendiente de registro' : cifra(p.real, g.unidad)}; plan ${p.meta ? cifra(p.meta, g.unidad) : 'sin aprobar'}`}>
              <div className="pg-columna">{p.real ? <span className={estimado ? 'pg-barra estimada' : 'pg-barra'} style={{ height: alto(p.real) }} /> : null}{p.meta ? <span className="pg-plan" style={{ bottom: alto(p.meta) }} /> : null}</div>
              <small>{g.puntos.length <= 10 || i % Math.ceil(g.puntos.length / 10) === 0 ? p.etiqueta.slice(0, 5) : ''}</small>
            </div>
          ))}
        </div>
      )}
      {g.puntos.length > 0 && (
        <details className="pg-cifras"><summary>Ver las cifras</summary>
          <div className="tabla-desplazable"><table className="pg-tabla"><thead><tr><th>Día</th><th className="der">{g.real}</th><th className="der">{g.meta}</th></tr></thead>
            <tbody>{g.puntos.map((p) => <tr key={p.etiqueta}><td>{p.etiqueta}</td><td className="der">{p.real ? cifra(p.real, g.unidad) : 'Pendiente de registro'}</td><td className="der">{p.meta ? cifra(p.meta, g.unidad) : 'Sin plan'}</td></tr>)}</tbody></table></div>
        </details>
      )}
    </figure>
  );
}

const Celda = ({ c }: { c: CeldaTabla }) => {
  const t = c.tono && c.tono !== 'neutro' ? <span className={`pg-tono ${TONO[c.tono]}`}><span aria-hidden="true">{SIGNO[c.tono]}</span> {c.t}</span> : c.t;
  return c.enlace ? <Link href={c.enlace}>{t}</Link> : <>{t}</>;
};
export function TablaPanel({ t }: { t: Tabla }) {
  return (
    <section className="pg-bloque" aria-labelledby={`pg-${t.id}`}>
      <header><h3 id={`pg-${t.id}`}>{t.titulo}</h3>{t.enlace && <Link className="pg-detalle" href={t.enlace.href}>{t.enlace.t}</Link>}</header>
      {t.nota && <p className="pg-nota">{t.nota}</p>}
      {t.filas.length === 0 ? <p className="pg-vacio">{t.vacio}</p> : (
        <div className="tabla-desplazable" tabIndex={0} role="region" aria-labelledby={`pg-${t.id}`}>
          <table className="pg-tabla pg-apilable">
            <thead><tr>{t.columnas.map((c) => <th key={c.t} scope="col" className={c.der ? 'der' : undefined}>{c.t}</th>)}</tr></thead>
            <tbody>{t.filas.slice(0, MAX_FILAS).map((f, i) => <tr key={i}>{f.map((c, k) => <td key={k} data-t={t.columnas[k]?.t} className={[t.columnas[k]?.der ? 'der' : '', c.v === null && t.columnas[k]?.der ? 'pg-sin' : ''].join(' ').trim() || undefined}><Celda c={c} /></td>)}</tr>)}</tbody>
          </table>
        </div>
      )}
      {t.filas.length > MAX_FILAS && <p className="pg-nota">Se muestran {MAX_FILAS} de {t.filas.length}. El Excel lleva todas.</p>}
    </section>
  );
}

export function SeccionPanel({ s, oculto }: { s: Seccion; oculto?: boolean }) {
  return (
    <section className="pg-seccion">
      <h2 className={oculto ? 'solo-lector' : undefined}>{s.titulo}</h2>
      {s.nota && <p className="pg-nota">{s.nota}</p>}
      {!!s.indicadores?.length && <div className="pg-tarjetas">{s.indicadores.map((i) => <Tarjeta key={i.id} i={i} />)}</div>}
      {!!s.graficos?.length && <div className="pg-graficos">{s.graficos.map((g) => <Barras key={g.id} g={g} />)}</div>}
      {s.tablas?.map((t) => <TablaPanel key={t.id} t={t} />)}
    </section>
  );
}

export function Decisiones({ lista, total, conError, bandeja }: { lista: Decision[]; total: number; conError: boolean; bandeja: string }) {
  return (
    <section className="pg-seccion pg-decidir" aria-labelledby="pg-decidir">
      <header><h2 id="pg-decidir">Decisiones prioritarias</h2><Link className="pg-detalle" href={bandeja}>{total === 1 ? 'Ver el pendiente' : `Ver los ${total} pendientes`}</Link></header>
      {conError && <p className="aviso-alerta" role="alert">No se pudieron leer todos los pendientes: esta lista puede estar incompleta.</p>}
      {lista.length === 0 ? <p className="pg-vacio">{conError ? 'No se pudo comprobar si hay decisiones pendientes.' : 'No hay decisiones pendientes.'}</p> : (
        <ol>{lista.map((d) => (
          <li key={d.id}>
            <div><strong>{d.titulo}</strong><span className={`pg-tipo ${d.naturaleza}`}>{d.naturaleza === 'gerencia' ? 'Decide Gerencia' : 'Tarea del área'}</span></div>
            <p>{d.consecuencia}</p>
            <dl><div><dt>Responsable</dt><dd>{d.responsable}</dd></div><div><dt>Plazo</dt><dd className={d.vencido ? 'pg-rojo' : undefined}>{d.plazo}</dd></div></dl>
            <Link className="boton secundario" href={d.enlace} aria-label={`${d.accion}: ${d.titulo}`}>{d.accion}</Link>
          </li>
        ))}</ol>
      )}
    </section>
  );
}
