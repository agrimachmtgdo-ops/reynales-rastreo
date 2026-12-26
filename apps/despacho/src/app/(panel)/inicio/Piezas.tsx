import Link from 'next/link';
import { CERTEZA, DESTINO, FALTA, cifra, etiqueta, textoPartes, textoValor, type CeldaTabla, type Decision, type Destino, type Fuente, type Grafico, type Indicador, type Seccion, type Tabla, type Tono } from '@/lib/panel/modelo';
import { comparacionCorta, textoComparacion, textoTramo, type Periodo } from '@/lib/panel/periodo';

/** Piezas del Panel gerencial. Solo dibujan lo que ya viene calculado en lib/panel. */
const TONO: Record<Tono, string> = { bien: 'bien', atencion: 'atencion', alerta: 'alerta', neutro: '' };
const SIGNO: Record<Tono, string> = { bien: '✓', atencion: '!', alerta: '▲', neutro: '' };
const PALABRA: Record<Tono, string> = { bien: 'Bien', atencion: 'Atención', alerta: 'Alerta', neutro: '' };
/** Filas que se dibujan; el Excel lleva todas. */
const MAX_FILAS = 60;

const Signo = ({ t }: { t: Tono }) => (t === 'neutro' ? null : <span className={`pg-tono ${TONO[t]}`}><span aria-hidden="true">{SIGNO[t]}</span> {PALABRA[t]}</span>);

/** Etiqueta breve de la tarjeta. El estado completo va en «Estado de la información». */
const breve = (i: Indicador) => (i.falta ? `${CERTEZA[i.certeza].split(',')[0]}, provisional` : CERTEZA[i.certeza]);

/** Uno de los ocho indicadores: cifra con su unidad, estado del dato, comparación y período. Toda la tarjeta abre su detalle. */
export function TarjetaPrincipal({ i, p }: { i: Indicador; p: Periodo }) {
  const t = i.tono ?? 'neutro', saldo = /^(Saldo|Al |Situación)/.test(i.corte);
  return (
    <Link href={i.enlace ?? '/inicio'} className={`pg-kpi ${TONO[t]}`}>
      <span className="pg-kpi-nombre">{i.nombre}<Signo t={t} /></span>
      <strong className={i.valor === null ? 'pg-valor pg-falta' : 'pg-valor'}>{textoValor(i)}</strong>
      {i.ademas && <span className="pg-ademas">{i.ademas}</span>}
      <span className={`pg-etiqueta${i.falta ? ' provisional' : ''}`}>{i.valor === null ? 'Sin cifra confiable' : breve(i)}</span>
      <span className="pg-comparacion">{i.valor === null ? 'Sin comparación' : comparacionCorta(i.comparacion, p, saldo)}</span>
      <span className="pg-fuente">{i.corte}<span className="solo-lector">. Ver detalle</span></span>
    </Link>
  );
}

/** La primera oración: lo demás se lee en «Estado de la información». */
const corta = (t: string) => t.split(/(?<=[a-záéíóú0-9)%]\.)\s/)[0]!;

/** Indicador de una vista. La fuente y la fecha van en «Estado de la información». */
export function Tarjeta({ i, seccion = '' }: { i: Indicador; seccion?: string }) {
  const e = etiqueta(i) && breve(i), t = i.tono ?? 'neutro', nombre = seccion && i.nombre.endsWith(`, ${seccion.toLowerCase()}`) ? i.nombre.slice(0, -seccion.length - 2) : i.nombre;
  return (
    <article className={`pg-tarjeta ${TONO[t]}`}>
      <h3>{i.enlace ? <Link href={i.enlace}>{nombre}</Link> : nombre}<Signo t={t} /></h3>
      <p className={i.valor === null ? 'pg-valor pg-falta' : 'pg-valor'}>{textoValor(i)}</p>
      {i.ademas && <p className="pg-ademas">{i.ademas}</p>}
      {e && <p className={`pg-etiqueta${i.falta ? ' provisional' : ''}`}>{e}</p>}
      {(i.partes?.length ?? 0) > 1 && <p className="pg-comparacion">{textoPartes(i)}.</p>}
      {(i.meta || i.comparacion) && <p className="pg-comparacion">{[i.meta, i.comparacion].filter(Boolean).join('. ')}</p>}
      <p className="pg-nota">{corta(i.nota ?? i.alcance)}</p>
    </article>
  );
}

/** Todo lo que explica las cifras, en un solo lugar y cerrado. El resumen a la vista dice cuántas son provisionales y cuántas faltan. */
export function EstadoInformacion({ indicadores, fuentes, p }: { indicadores: Indicador[]; fuentes: Fuente[]; p: Periodo }) {
  const faltan = indicadores.filter((i) => i.valor === null).length, prov = indicadores.filter((i) => i.valor !== null && i.falta).length;
  return (
    <details className="pg-estado">
      <summary><strong>Estado de la información</strong><span>{[prov > 0 && `${prov} ${prov === 1 ? 'cifra provisional' : 'cifras provisionales'}`, faltan > 0 && `${faltan} sin cifra`].filter(Boolean).join(' y ') || 'Ninguna cifra provisional'}, de {indicadores.length} indicadores</span></summary>
      <p className="pg-nota"><strong>{textoTramo(p)}.</strong> {textoComparacion(p)} Los saldos y los pendientes son los de ahora, no los del período.</p>
      <ul className="pg-fuentes" aria-label="Última actualización por fuente">{fuentes.map((f) => <li key={f.nombre} className={f.estado === 'error' ? 'error' : undefined}><strong>{f.nombre}:</strong> {f.dato}</li>)}</ul>
      <div className="tabla-desplazable"><table className="pg-tabla pg-apilable">
        <thead><tr><th>Indicador</th><th>Estado</th><th>Qué abarca y qué falta</th><th>Fuente</th><th>Fecha del dato</th></tr></thead>
        <tbody>{indicadores.map((i) => <tr key={i.id}><td data-t="Indicador">{i.nombre}</td><td data-t="Estado">{i.valor === null ? FALTA[i.falta ?? 'insuficiente'] : etiqueta(i)}</td><td data-t="Qué abarca">{[textoPartes(i) && `${textoPartes(i)}.`, i.alcance && `${i.alcance}.`, i.nota].filter(Boolean).join(' ')}</td><td data-t="Fuente">{i.fuente}</td><td data-t="Fecha">{i.corte}</td></tr>)}</tbody>
      </table></div>
    </details>
  );
}

function Barras({ g }: { g: Grafico }) {
  const max = Math.max(1, ...g.puntos.flatMap((p) => [p.real ?? 0, p.meta ?? 0])), alto = (v: number) => `${Math.max(1, (v / max) * 100)}%`;
  const estimado = g.puntos.some((p) => p.estimado), conMeta = g.puntos.some((p) => p.meta);
  return (
    <figure className="pg-grafico">
      <figcaption><strong>{g.titulo}</strong>{g.nota && (conMeta || !g.meta) && <span>{g.nota}</span>}</figcaption>
      <ul className="pg-leyenda"><li><i className={estimado ? 'pg-marca estimada' : 'pg-marca'} />{g.real}</li>{!g.meta ? null : conMeta ? <li><i className="pg-marca raya" />{g.meta}</li> : <li>Sin plan aprobado en estos días</li>}</ul>
      {g.puntos.length === 0 ? <p className="pg-vacio">No hay días con registro en el período.</p> : (
        <div className="pg-barras" aria-hidden="true">
          <span className="pg-tope">{cifra(max, g.unidad)}</span>
          {g.puntos.map((p, i) => (
            <div key={p.etiqueta} className="pg-dia" title={`${p.etiqueta}: ${p.real === null ? (g.meta ? 'pendiente de registro' : 'sin ventas en esta moneda') : cifra(p.real, g.unidad)}${!g.meta ? '' : `; plan ${p.meta ? cifra(p.meta, g.unidad) : 'sin aprobar'}`}`}>
              <div className="pg-columna">{p.real ? <span className={estimado ? 'pg-barra estimada' : 'pg-barra'} style={{ height: alto(p.real) }} /> : null}{p.meta ? <span className="pg-plan" style={{ bottom: alto(p.meta) }} /> : null}</div>
              <small>{g.puntos.length <= 10 || i % Math.ceil(g.puntos.length / 10) === 0 ? p.etiqueta.slice(0, 5) : ''}</small>
            </div>
          ))}
        </div>
      )}
      {g.puntos.length > 0 && (
        <details className="pg-cifras"><summary>Ver las cifras</summary>
          <div className="tabla-desplazable"><table className="pg-tabla"><thead><tr><th>Día</th><th className="der">{g.real}</th>{g.meta && <th className="der">{g.meta}</th>}</tr></thead>
            <tbody>{g.puntos.map((p) => <tr key={p.etiqueta}><td>{p.etiqueta}</td><td className="der">{p.real ? cifra(p.real, g.unidad) : g.meta ? 'Pendiente de registro' : 'Sin ventas en esta moneda'}</td>{g.meta && <td className="der">{p.meta ? cifra(p.meta, g.unidad) : 'Sin plan'}</td>}</tr>)}</tbody></table></div>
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
  const cuerpo = (
    <>
      {t.nota && (t.nota.length > 110 ? <details className="pg-ayuda"><summary>Cómo leer esta tabla</summary><p className="pg-nota">{t.nota}</p></details> : <p className="pg-nota">{t.nota}</p>)}
      {t.filas.length === 0 ? <p className="pg-vacio">{t.vacio}</p> : (
        <div className="tabla-desplazable" tabIndex={0} role="region" aria-label={t.titulo}>
          <table className={`pg-tabla pg-apilable${t.columnas.length > 7 ? ' pg-ancha' : ''}`}>
            <thead><tr>{t.columnas.map((c) => <th key={c.t} scope="col" className={c.der ? 'der' : undefined}>{c.t}</th>)}</tr></thead>
            <tbody>{t.filas.slice(0, MAX_FILAS).map((f, i) => <tr key={i}>{f.map((c, k) => <td key={k} data-t={t.columnas[k]?.t} className={[t.columnas[k]?.der ? 'der' : '', c.t.length <= 12 ? 'pg-corta' : '', c.v === null && t.columnas[k]?.der ? 'pg-sin' : ''].join(' ').trim() || undefined}><Celda c={c} /></td>)}</tr>)}</tbody>
          </table>
        </div>
      )}
      {t.filas.length > MAX_FILAS && <p className="pg-nota">Se muestran {MAX_FILAS} de {t.filas.length}. El Excel lleva todas.</p>}
    </>
  );
  if (t.plegada) return <details className="pg-bloque pg-plegada"><summary><strong>{t.titulo}</strong><span>{t.filas.length === 0 ? t.vacio : `${t.filas.length} ${t.filas.length === 1 ? 'renglón' : 'renglones'}`}</span></summary>{t.enlace && <Link className="pg-detalle" href={t.enlace.href}>{t.enlace.t}</Link>}{cuerpo}</details>;
  return (
    <section className="pg-bloque" aria-labelledby={`pg-${t.id}`}>
      <header><h3 id={`pg-${t.id}`}>{t.titulo}</h3>{t.enlace && <Link className="pg-detalle" href={t.enlace.href}>{t.enlace.t}</Link>}</header>
      {cuerpo}
    </section>
  );
}

export function SeccionPanel({ s, oculto }: { s: Seccion; oculto?: boolean }) {
  return (
    <section className="pg-seccion">
      <header><h2 className={oculto ? 'solo-lector' : undefined}>{s.titulo}</h2>{s.enlace && <Link className="pg-detalle" href={s.enlace.href}>{s.enlace.t}</Link>}</header>
      {s.nota && <p className="pg-nota">{s.nota}</p>}
      {!!s.indicadores?.length && <div className="pg-tarjetas">{s.indicadores.map((i) => <Tarjeta key={i.id} i={i} seccion={s.titulo} />)}</div>}
      {!!s.graficos?.length && <div className="pg-graficos">{s.graficos.map((g) => <Barras key={g.id} g={g} />)}</div>}
      {s.tablas?.map((t) => <TablaPanel key={t.id} t={t} />)}
    </section>
  );
}

export interface Reparto { destino: Destino; n: number; href?: string }
export function Decisiones({ lista, total, conError, bandeja, reparto }: { lista: Decision[]; total: number; conError: boolean; bandeja: string; reparto: Reparto[] }) {
  return (
    <section className="pg-seccion pg-decidir" aria-labelledby="pg-decidir">
      <header><h2 id="pg-decidir">Decisiones prioritarias</h2><Link className="pg-detalle" href={bandeja}>{total === 1 ? 'Ver el pendiente' : `Ver los ${total} pendientes`}</Link></header>
      <ul className="pg-reparto" aria-label="A quién le tocan los pendientes">{reparto.map((r) => <li key={r.destino}>{r.href ? <Link href={r.href}>{DESTINO[r.destino]}: <strong>{r.n}</strong></Link> : <span>{DESTINO[r.destino]}: <strong>{r.n}</strong></span>}</li>)}</ul>
      {conError && <p className="aviso-alerta" role="alert">No se pudieron leer todos los pendientes: esta lista puede estar incompleta.</p>}
      {lista.length === 0 ? <p className="pg-vacio">{conError ? 'No se pudo comprobar si hay decisiones pendientes.' : 'No hay decisiones pendientes.'}</p> : (
        <ol>{lista.map((d) => (
          <li key={d.id}>
            <div><strong>{d.titulo}</strong><span className={`pg-tipo ${d.destino}`}>{DESTINO[d.destino]}</span></div>
            <p>{d.consecuencia}{d.contener && <span className="pg-contener"><strong>Contener ahora:</strong> {d.contener}</span>}</p>
            <dl><div><dt>Responsable</dt><dd>{d.responsable}</dd></div><div><dt>Plazo para resolver</dt><dd className={d.vencido ? 'pg-rojo' : undefined}>{d.plazo}</dd></div></dl>
            <Link className="boton secundario" href={d.enlace} aria-label={`${d.accion}: ${d.titulo}`}>{d.accion}</Link>
          </li>
        ))}</ol>
      )}
    </section>
  );
}
