import Link from 'next/link';
import type { Caso, TarjetaLinea } from '@/lib/panel/centro';
import { CERTEZA, textoValor, type Tono } from '@/lib/panel/modelo';
import type { Supuestos } from '@/lib/panel/proyeccion';
import { BotonProyeccion } from './Simulacion';

/** Centro de control de producción (01.02). Solo dibuja: las cuentas vienen de lib/panel. Ningún enlace registra, aprueba ni corrige. */
const SIGNO: Record<Tono, string> = { bien: '✓', atencion: '!', alerta: '▲', neutro: '' };
const Hecho = ({ t, v, tono }: { t: string; v: string; tono?: Tono }) => <div><dt>{t}</dt><dd className={tono === 'alerta' || tono === 'atencion' ? tono : undefined}>{v}</dd></div>;

/** Los nueve accesos. En el celular se acomodan en tres columnas: ninguno queda escondido a un lado. */
export function Accesos({ opciones, actual, de = 'Producción' }: { opciones: { id: string; texto: string; href: string }[]; actual: string; de?: string }) {
  return <nav className="pc-accesos" aria-label={`Accesos de ${de}`}>{opciones.map((x) => <Link key={x.id} href={x.href} aria-current={actual === x.id ? 'page' : undefined}>{x.texto}</Link>)}</nav>;
}
/** Hasta tres alertas antes de cualquier cifra. */
export function Alertas({ xs }: { xs: Caso[] }) {
  const con = xs.filter((x) => x.corto).slice(0, 3);
  return con.length ? <ul className="pc-alertas" aria-label="Lo que hay que resolver">{con.map((x) => <li key={x.id}><Link href={x.enlace} className={x.clase}><span aria-hidden="true">{x.clase === 'parada' ? '▲' : '!'}</span> {x.corto}</Link></li>)}</ul> : null;
}
export function TarjetasLinea({ xs, periodo, sup, ver }: { xs: TarjetaLinea[]; periodo: string; sup: { s: Supuestos; nominal: number } | null; ver: Record<string, string> }) {
  if (!xs.length) return <p className="aviso-alerta" role="alert">No se pudo leer el estado de las líneas.</p>;
  return (
    <section className={`pc-lineas${xs.length === 1 ? ' una' : ''}`} aria-label="Las dos líneas">{xs.map((x) => (
      <article key={x.codigo} className={x.codigo}>
        <header><h2>{x.h.nombre}</h2><span className={`rg-estado ${x.h.fisico.tono ?? 'neutro'}`}>{SIGNO[x.h.fisico.tono ?? 'neutro']} {x.h.fisico.t}</span></header>
        <p className="pc-cifra"><span>{periodo}</span><strong className={x.periodo.valor === null ? 'falta' : undefined}>{textoValor(x.periodo)}</strong><small>{x.periodo.valor === null ? x.periodo.nota : `${CERTEZA[x.periodo.certeza]}${x.periodo.falta ? ', provisional' : ''}`}</small></p>
        {x.meta.pct !== null && <span className="rg-avance" aria-hidden="true"><i style={{ width: `${Math.min(100, x.meta.pct)}%` }} /></span>}
        <p className="pc-meta">{x.meta.t}</p>
        <p className="pc-ahora">Ahora{x.hoy ? `. ${x.hoy}` : ''}</p>
        <dl><Hecho t="Turno" v={x.h.turno.t} tono={x.h.turno.tono} /><Hecho t="Jefe" v={x.h.jefe.t} tono={x.h.jefe.tono} /><Hecho t="Horario real" v={x.horario} /><Hecho t="Última señal" v={x.senal} /><Hecho t="Último registro" v={x.h.ultimo.t} tono={x.h.ultimo.tono} /><Hecho t="Ritmo" v={x.h.ritmo.t} /><Hecho t="Paradas del turno activo" v={x.h.paradasTurno.t} tono={x.h.paradasTurno.tono} /><Hecho t="Paradas del día" v={x.h.paradasDia.t} /><Hecho t="Cierre de hoy" v={x.proyeccion.t} tono={x.proyeccion.tono} /><Hecho t="Respaldo" v={x.confianza.t} tono={x.confianza.tono} /></dl>
        <footer><Link className="boton secundario" href={ver[x.codigo]!}>Ver la línea</Link>{x.codigo === 'harina' && sup && <BotonProyeccion s={sup.s} nominal={sup.nominal} />}</footer>
      </article>
    ))}</section>
  );
}
/** Con cuánto respaldo cuenta lo que se ve. No hay una nota general. */
export function Respaldo({ filas, href, alcance, abrir = 'Abrir Confiabilidad' }: { abrir?: string; filas: { t: string; v: string; tono?: Tono }[]; href: string; alcance: string }) {
  return (
    <section className="rg-decidir pc-respaldo" aria-labelledby="pc-respaldo">
      <header><h2 id="pc-respaldo">Qué respalda estas cifras</h2><Link className="pg-detalle" href={href}>{abrir}</Link></header>
      <dl>{filas.map((x) => <div key={x.t} className="rg-renglon"><dt>{x.t}</dt><dd className={x.tono === 'atencion' || x.tono === 'alerta' ? x.tono : undefined}>{x.v}</dd></div>)}</dl>
      <p className="pg-nota">{alcance}</p>
    </section>
  );
}
