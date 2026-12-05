import Link from 'next/link';
import {
  AREAS_REPORTE, atajosTiempos, consultaTiempos, duracion, porcentaje, textoMeta, textoPeriodoTiempos,
  type AvisosResumen, type FiltrosTiempos as Filtros, type Tiempos,
} from '@/lib/alarmasTiempos';
import FiltrosTiempos from './FiltrosTiempos';

export const icono = (d: React.ReactNode) => (
  <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{d}</svg>
);

/** Cuerpo del reporte «Tiempo de respuesta por área» (sin lecturas: lo usan la página y su vista previa). */
export default function VistaTiempos({ f, hoy, t, previo, ant, avisos, error }: {
  f: Filtros; hoy: string; t: Tiempos; previo: Tiempos; ant: { desde: string; hasta: string }; avisos: AvisosResumen | null; error: string | null;
}) {
  const q = consultaTiempos(f);
  const meta = avisos?.meta ?? 90;
  const cumple = t.pct == null ? null : Math.round(t.pct * 100) >= meta;
  const lista = atajosTiempos(hoy).map((a) => ({
    id: a.id, texto: a.texto, activo: a.desde === f.desde && a.hasta === f.hasta,
    href: `/reportes/alarmas?${consultaTiempos(f, { desde: a.desde, hasta: a.hasta })}`,
  }));
  // Período anterior: «octubre» si es un mes completo; si no, las fechas.
  const [a, m] = ant.desde.split('-').map(Number) as [number, number];
  const mesCompleto = ant.desde.endsWith('-01') && ant.hasta === new Date(Date.UTC(a, m, 0)).toISOString().slice(0, 10);
  const textoAnt = mesCompleto
    ? new Date(Date.UTC(a, m - 1, 15)).toLocaleDateString('es-BO', { month: 'long', timeZone: 'UTC' })
    : textoPeriodoTiempos(ant);
  const silencio = avisos?.silencio ?? { desde: '19:00', hasta: '07:00' };
  return (
    <>
      <FiltrosTiempos key={q} desde={f.desde} hasta={f.hasta} area={f.area} areas={AREAS_REPORTE} hoy={hoy} atajos={lista} />
      <p className="rr-filtros-impresion solo-imprimir">{textoPeriodoTiempos(f)} · {f.area ?? 'Todas las áreas'}</p>
      {error && <p className="mensaje-error tarjeta">No se pudo leer el reporte: {error}</p>}

      <section className="rr-cifras" aria-label="Cifras del período">
        <article className="rr-cifra rr-cifra-verde">
          <h3>Resueltas a tiempo</h3>
          <p className="rr-cifra-valor">{porcentaje(t.pct)}</p>
          <p className={`alt-meta${cumple === false ? ' bajo' : ''}`}>{textoMeta(t.pct, meta)}</p>
          <p className="rr-cifra-pie">{t.evaluadas ? `${t.aTiempo} de ${t.evaluadas} alarmas, dentro de su plazo` : 'Todavía no hay alarmas del equipo para evaluar'}</p>
        </article>
        <article className="rr-cifra cumple">
          <h3>Tiempo típico de resolución</h3>
          <p className="rr-cifra-valor">{duracion(t.mediana)}</p>
          <p className="rr-cifra-pie">Mediana en horario laboral · {textoAnt}: {duracion(previo.mediana)}</p>
        </article>
        <article className="rr-cifra informativo">
          <h3>Escalaron a usted</h3>
          <p className="rr-cifra-valor alt-oro">{t.escaladas}</p>
          <p className="rr-cifra-pie">{t.pctEscaladas == null ? 'Sin alarmas del equipo' : `${porcentaje(t.pctEscaladas)} de las alarmas de su equipo`}</p>
        </article>
        <article className={`rr-cifra ${t.urgentes ? 'bajo' : ''}`}>
          <h3>Urgentes</h3>
          <p className="rr-cifra-valor">{t.urgentes}</p>
          <p className="rr-cifra-pie">{t.medianaUrgentes == null ? 'Ninguna en el período' : `Tomadas en ${duracion(t.medianaUrgentes)} (mediana)`}</p>
        </article>
      </section>

      <div className="rr-dos">
        <section className="rr-tarjeta">
          <div className="rr-tarjeta-cabeza"><div>
            <h2>Por área</h2>
            <p>Ordenado por la que más escaló · barra = tiempo típico frente a su plazo</p>
          </div></div>
          <div className="tabla-desplazable">
            <table className="rr-tabla alt-tabla">
              <thead><tr><th>Área</th><th className="numero">Alarmas</th><th>Tiempo típico</th><th className="numero">A tiempo</th><th className="numero">Escalaron</th></tr></thead>
              <tbody>
                {t.areas.map((a) => {
                  const ratio = a.mediana != null && a.plazo ? a.mediana / a.plazo : 0;
                  const alerta = ratio > 0.8 || (a.pct != null && Math.round(a.pct * 100) < meta);
                  return (
                    <tr key={a.area} className={alerta ? 'alt-alerta' : undefined}>
                      <th scope="row">{a.area}</th>
                      <td className="numero">{a.alarmas}</td>
                      <td>
                        <div className="alt-barra-celda">
                          <span className="alt-barra" title={a.plazo ? `Plazo típico ${duracion(a.plazo)}` : undefined}><span style={{ width: `${Math.min(100, Math.round(ratio * 100))}%` }} /></span>
                          <strong>{duracion(a.mediana)}</strong>
                        </div>
                      </td>
                      <td className="numero">{porcentaje(a.pct)}</td>
                      <td className="numero"><strong>{a.escalaron}</strong></td>
                    </tr>
                  );
                })}
                {!t.areas.length && <tr><td colSpan={5} className="rr-sin-datos">Sin alarmas del equipo en {textoPeriodoTiempos(f)}.</td></tr>}
                <tr className="alt-usted">
                  <th scope="row">Usted (por decidir)</th>
                  <td className="numero">{t.usted.alarmas}</td>
                  <td>
                    <div className="alt-barra-celda">
                      <span className="alt-barra cafe"><span style={{ width: `${t.usted.mediana == null ? 0 : Math.min(100, Math.round((t.usted.mediana / 120) * 100))}%` }} /></span>
                      <strong>{duracion(t.usted.mediana)}</strong>
                    </div>
                  </td>
                  <td className="numero alt-gris">—</td>
                  <td className="numero alt-gris">{t.usted.abiertas ? `${t.usted.abiertas} abierta${t.usted.abiertas === 1 ? '' : 's'}` : '—'}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>

        <div className="alt-lateral">
          <section className="rr-tarjeta">
            <h2>Lo que más se repite</h2>
            <ul className="alt-repetidas">
              {t.repetidas.map((r) => <li key={r.nombre}><span>{r.nombre}</span><strong>{r.cantidad}</strong></li>)}
              {!t.repetidas.length && <li className="rr-sin-datos">Sin alarmas en el período.</li>}
            </ul>
          </section>
          <section className="rr-tarjeta">
            <h2 className="alt-titulo-icono">
              {icono(<><rect x="5" y="2" width="14" height="20" rx="2" /><path d="M12 18h.01" /></>)}Avisos al celular
            </h2>
            <p className="alt-ayuda">Llegan aunque el panel esté cerrado. De {silencio.desde} a {silencio.hasta} solo suenan las urgentes; el resto entra en el resumen de la mañana.</p>
            <dl className="alt-datos">
              <div><dt>Celulares con avisos</dt><dd className="verde">{avisos ? `${avisos.suscripciones} activo${avisos.suscripciones === 1 ? '' : 's'}` : '—'}</dd></div>
              <div><dt>Silencio</dt><dd>{silencio.desde} a {silencio.hasta}</dd></div>
              <div><dt>Avisos enviados en el período</dt><dd>{avisos?.enviados ?? '—'}</dd></div>
            </dl>
            <p className="alt-ayuda no-imprimir">Se activan en <Link href="/pendientes">Pendientes</Link>, una vez por celular. Horario de silencio y meta en <Link href="/catalogos/alarmas">Catálogos → Alarmas</Link>.</p>
          </section>
          <p className="alt-nota">
            «A tiempo» = resuelta dentro del plazo de su tipo (Catálogos → Alarmas). Las de «Por decidir» no tienen plazo: se muestra cuánto tardó usted. El Excel trae una fila por alarma.
          </p>
        </div>
      </div>
    </>
  );
}
