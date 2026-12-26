import Link from 'next/link';
import type { ReactNode } from 'react';
import { conFiltros } from '@/lib/carteras';
import { fechaBo } from '@/lib/fechas';
import type { LineaHoy } from '@/lib/panel/hoy';
import { CERTEZA, CLASE_DECISION, DESTINO, cifra, textoValor, type Decision, type Fuente, type Indicador, type Tono } from '@/lib/panel/modelo';
import { comparacionCorta, type Periodo } from '@/lib/panel/periodo';
import type { Reparto } from './Piezas';

/** Resumen ejecutivo (01.01). Solo dibuja: las cuentas vienen hechas de lib/panel. Todo enlace abre una pantalla; ninguno registra nada. */
const SIGNO: Record<Tono, string> = { bien: '✓', atencion: '!', alerta: '▲', neutro: '' };
const Sello = ({ t, tono = 'neutro' }: { t: string; tono?: Tono }) => <span className={`rg-estado ${tono}`}>{SIGNO[tono] && <span aria-hidden="true">{SIGNO[tono]} </span>}{t}</span>;

function Hechos({ l }: { l: LineaHoy }) {
  return (
    <dl>{([['Turno', l.turno], ['Jefe', l.jefe], ['Inicio', l.inicio], ['Último registro', l.ultimo], ['Ritmo', l.ritmo], ['Paradas', l.paradas]] as const).map(([t, h]) => <div key={t}><dt>{t}</dt><dd className={h.tono === 'alerta' || h.tono === 'atencion' ? h.tono : undefined}>{h.t}</dd></div>)}</dl>
  );
}
export function Lineas({ xs, monitor }: { xs: LineaHoy[]; monitor?: boolean }) {
  if (!xs.length) return <p className="aviso-alerta" role="alert">No se pudo leer el estado de las líneas.</p>;
  return (
    <section className="rg-lineas" aria-label="Las líneas hoy">{xs.map((x) => {
      const l = monitor ? { ...x, jefe: { t: 'No se muestra en el monitor' } } : x;
      return (
        <article key={l.id}>
          <header><h2>{l.nombre}</h2><Sello t={l.fisico.t} tono={l.fisico.tono} /></header>
          <p className="rg-hoy"><span>Hoy</span> <strong>{l.produccion.t}</strong> <span>{l.plan.kg ? `de ${l.plan.t} del plan` : l.plan.t}{l.avance.pct !== null && `, ${l.avance.t}`}</span></p>
          {l.avance.pct !== null && <span className="rg-avance" aria-hidden="true"><i style={{ width: `${Math.min(100, l.avance.pct)}%` }} /></span>}
          <div className="rg-hechos"><Hechos l={l} /><p className="pg-nota">{l.nota}</p></div>
          <details className="rg-mas"><summary>Turno, jefe y paradas</summary><Hechos l={l} /><p className="pg-nota">{l.nota}</p></details>
        </article>
      );
    })}</section>
  );
}

export function DecisionesHoy({ lista, total, asuntos, conError, bandeja, reparto }: { lista: Decision[]; total: number; asuntos: number; conError: boolean; bandeja: string; reparto: Reparto[] }) {
  return (
    <section className="rg-decidir" aria-labelledby="rg-decidir">
      <header><h2 id="rg-decidir">Decisiones de hoy</h2><Link className="pg-detalle" href={bandeja}>{total === 1 ? 'Ver el pendiente' : `Ver los ${total} pendientes`}</Link></header>
      {conError && <p className="aviso-alerta" role="alert">No se pudieron leer todos los pendientes: esta lista puede estar incompleta.</p>}
      {lista.length === 0 ? <p className="pg-vacio">{conError ? 'No se pudo comprobar si hay decisiones pendientes.' : 'No hay decisiones pendientes.'}</p> : (
        <ol>{lista.map((d, i) => (
          <li key={d.id}>
            <Link href={d.enlace} className={d.clase}>
              <b aria-hidden="true">{i + 1}</b>
              <span className="rg-asunto"><strong>{d.titulo}</strong>
                <small>{CLASE_DECISION[d.clase]} · {d.responsable}{d.magnitud ? ` · ${d.magnitud}` : ''}</small>
                <small><span className={d.vencido ? 'pg-rojo' : undefined}>{d.plazo}</span> · {d.desde ? `Desde el ${fechaBo(d.desde)}` : 'Sin fecha de inicio'} · {DESTINO[d.destino]}</small></span>
              <em>{d.accion}<span aria-hidden="true"> ›</span></em>
            </Link>
          </li>
        ))}</ol>
      )}
      <p className="pg-nota rg-alcance">{asuntos} asuntos agrupan {total} pendientes. {reparto.map((r, i) => <span key={r.destino}>{i > 0 && ' · '}{r.href ? <Link href={r.href}>{DESTINO[r.destino]}: {r.n}</Link> : `${DESTINO[r.destino]}: ${r.n}`}</span>)}</p>
    </section>
  );
}

const saldo = (i: Indicador) => /^(Saldo|Al |Situación)/.test(i.corte);
const etiqueta = (i: Indicador) => (i.valor === null ? 'Sin cifra confiable' : `${CERTEZA[i.certeza]}${i.falta ? ', provisional' : ''}`);
/** Una de las ocho tarjetas. Dice si es del período elegido o de ahora, cómo se obtuvo y qué la limita. */
export function Tarjeta8({ i, p, periodo, href }: { i: Indicador; p: Periodo; periodo: string; href: string }) {
  const ahora = saldo(i), t = i.tono ?? 'neutro', c = ahora ? null : comparacionCorta(i.comparacion, p, false);
  return (
    <Link href={href} className={`rg-tarjeta ${t}`}>
      <span className="rg-nombre">{i.nombre}<small>{ahora ? 'Ahora' : periodo}</small></span>
      <strong className={i.valor === null ? 'falta' : undefined}>{textoValor(i)}</strong>
      {(i.ademas || i.meta) && <span className="rg-dato">{[i.ademas, i.meta].filter(Boolean).join('. ')}</span>}
      <span className="rg-dato">{c && !/^Sin/.test(c) ? c : i.nota ? i.nota.split(/(?<=[a-záéíóú0-9)%]\.)\s/)[0] : i.alcance}</span>
      <span className={`rg-certeza${i.falta || i.valor === null ? ' provisional' : ''}`}>{etiqueta(i)}{!ahora && c && /^Sin/.test(c) ? `. ${c}` : ''}</span>
    </Link>
  );
}

/** «Último turno 25/12/2026» pasa a «25/12»; lo de hoy, a su hora. Un aviso de falla queda entero. */
const breve = (t: string, hoy: string) => { const m = t.match(/(\d{2}\/\d{2})\/\d{4}(?: (\d{2}:\d{2}))?$/); return !m ? t : m[0].startsWith(hoy) ? m[2] ?? 'hoy' : m[1]!; };
export function Fuentes({ fuentes, hoy, children }: { fuentes: Fuente[]; hoy: string; children: ReactNode }) {
  return <div className="rg-fuentes"><ul aria-label="Último dato de cada fuente"><li>Último dato:</li>{fuentes.map((f) => <li key={f.nombre} className={f.estado === 'error' ? 'error' : undefined}><strong>{f.nombre}</strong> <span title={f.dato}>{breve(f.dato, hoy)}</span></li>)}</ul>{children}</div>;
}

/** Disciplina operativa: hechos de los turnos y de los avisos, con su total. Los grupos pueden repetir turnos y no se suman. */
export function Disciplina({ xs, href }: { xs: Indicador[]; href: string }) {
  if (!xs.length) return null;
  return (
    <section className="rg-disciplina" aria-labelledby="rg-disciplina">
      <header><h2 id="rg-disciplina">Disciplina operativa</h2><Link className="pg-detalle" href={href}>Abrir Desempeño</Link></header>
      <dl>{xs.map((i) => <div key={i.id}><dt>{i.nombre}</dt><dd><strong>{textoValor(i)}</strong><span>{i.valor === null ? i.nota : i.nota ?? i.alcance}</span></dd></div>)}</dl>
      <p className="pg-nota">Un mismo turno puede figurar tarde y también devuelto: no se suman. Un atraso puede deberse al sistema o a otra área; aquí no se califica a nadie.</p>
    </section>
  );
}

/** Para un monitor a la vista de todos: sin nombres, montos ni saldos. El servidor no lee ventas, inventarios ni finanzas, y del aviso solo manda la clase, el área y cuántos son. */
export function DecisionesMonitor({ lista }: { lista: Decision[] }) {
  return (
    <section className="rg-decidir" aria-labelledby="rg-decidir">
      <header><h2 id="rg-decidir">Asuntos abiertos</h2></header>
      {lista.length === 0 ? <p className="pg-vacio">No hay asuntos abiertos.</p> : (
        <ol>{lista.map((d, i) => <li key={d.id}><div className={`rg-fijo ${d.clase}`}><b aria-hidden="true">{i + 1}</b><span className="rg-asunto"><strong>{CLASE_DECISION[d.clase]}</strong><small>{d.area}. {d.casos === 1 ? 'Un aviso' : `${cifra(d.casos, 'casos')} avisos`}</small></span><em className={d.vencido ? 'pg-rojo' : undefined}>{d.vencido ? 'Fuera de plazo' : /^Sin/.test(d.plazo) ? 'Sin plazo fijado' : 'En plazo'}</em></div></li>)}</ol>
      )}
    </section>
  );
}
