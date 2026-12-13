import Link from 'next/link';
import { notFound } from 'next/navigation';
import { hoyBolivia } from '@/lib/reportes';
import { fechaBoleta, numeroBoleta } from '@/lib/acopio';
import { ACCIONES_FUERA_LIMITE, kg2Texto, ppbTexto, puedeAnularMicrolote, textoContramuestra, textoEstado, type AccionFueraLimite } from '@/lib/acopioCalidad';
import { leerDestinos, leerMicrolote } from '@/lib/acopioServidor';
import { decideAcopio } from '@/lib/perfiles';
import { formatoHora } from '@/lib/tipos';
import { AflatoxinaMicrolote, DecisionMicrolote, MotivoMicrolote } from '@/componentes/AccionesMicrolote';
import { anularMicrolote, decidirMicrolote, registrarAflatoxina, retenerMicrolote } from '../../accionesCalidad';
import { CabeceraAcopio, contextoAcopio, EstadoMicrolote, leerConfiguracionCalidad, SinAcopio, SinCalidad, VistaCalidad } from '../../comun';

export const dynamic = 'force-dynamic';

const EVENTOS: Record<string, string> = {
  creado: 'Creado', laboratorio: 'Resultado de laboratorio', retenido: 'Retenido', liberado: 'Liberado', rechazado: 'Rechazado',
  destino: 'Cambio de destino', remuestreo: 'Otra muestra', anulado: 'Anulado',
};
const limites = (ppb: number | null, b1: number | null) => `${ppbTexto(ppb)}${b1 != null ? ` · B1 ${ppbTexto(b1)}` : ''}`;

/**
 * Fase 1 · B · Un microlote: de qué boleta y de qué productor viene, su calidad, el resultado de aflatoxina con el
 * límite de su destino, las decisiones y su historia completa.
 */
export default async function PaginaMicrolote({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ calidad?: string }> }) {
  const [{ id }, sp] = await Promise.all([params, searchParams]);
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <SinAcopio activo={activo} ve={ve} />;
  const config = await leerConfiguracionCalidad(supabase);
  if (!config) return <section className="rp-pagina"><CabeceraAcopio titulo="Microlote" seccion="microlotes" bajada="" /><SinCalidad /></section>;
  const [m, destinos] = await Promise.all([leerMicrolote(supabase, id), leerDestinos(supabase)]);
  if (!m) notFound();
  const opciones = destinos.filter((d) => d.activo || d.id === m.destino?.id);
  const vivo = m.estado !== 'anulado' && !m.boleta.anulada_en;
  const registra = permisos.registraRecepciones;
  const decide = decideAcopio(permisos);
  const accion = m.destino ? ACCIONES_FUERA_LIMITE[m.destino.accion as AccionFueraLimite] ?? m.destino.accion : null;
  const resultadosMuestra = m.resultados.filter((r) => r.muestra === m.muestra).length;
  const vivoEstado = m.estado === 'pendiente_laboratorio' || m.estado === 'retenido' || m.estado === 'liberado';
  const contramuestra = m.estado === 'retenido' && m.contramuestraPct != null ? textoContramuestra(m.contramuestraPct, m.destino?.nombre) : null;
  return (
    <section className="rp-pagina">
      <CabeceraAcopio titulo={`Microlote ${m.codigo}`} seccion="microlotes" permisos={permisos}
        bajada={`${m.productor.nombre} · boleta ${numeroBoleta(m.boleta.numero)} del ${fechaBoleta(m.boleta.fecha)}`} />
      {sp.calidad && <div role="status" className="mensaje-ok">Calidad del microlote registrada.
        {sp.calidad === '2' ? ' Algún rubro pasa el máximo para aceptar: los microlotes nuevos de la boleta esperan laboratorio.' : ''}</div>}
      {m.estado === 'anulado' && <div role="status" className="mensaje-error">Anulado: {m.anulado_motivo}</div>}
      {contramuestra && <div role="status" className="mensaje-error">{contramuestra} El próximo resultado que se registre es la contramuestra
        (muestra nueva) y se evalúa de nuevo; también puede decidir gerencia.</div>}

      <div className="rp-cifras">
        <div><small>Kg</small><strong>{kg2Texto(m.kg)}</strong><span>{m.clase ? `Calibre ${m.clase.codigo}` : 'Sin calibre'}</span></div>
        <div><small>Estado</small><strong><EstadoMicrolote estado={m.estado} /></strong>
          <span className={m.requiere_laboratorio ? '' : 'oro'}>{m.requiere_laboratorio ? 'Requiere resultado de laboratorio' : 'Sin análisis de aflatoxina'}</span></div>
        <div><small>Aflatoxina{m.muestra > 1 ? ` (muestra ${m.muestra})` : ''}</small>
          <strong className={m.aflatoxina_dictamen === 'fuera_limite' ? '' : 'verde'}>{m.aflatoxina_ppb == null ? '—' : ppbTexto(m.aflatoxina_ppb)}
            {m.aflatoxina_b1_ppb != null ? ` (B1 ${ppbTexto(m.aflatoxina_b1_ppb)})` : ''}</strong>
          <span>{m.aflatoxina_dictamen === 'fuera_limite' ? `Fuera del límite (${limites(m.aflatoxina_limite_ppb, m.aflatoxina_limite_b1_ppb)})`
            : m.aflatoxina_dictamen === 'dentro_limite' ? `Dentro del límite (${limites(m.aflatoxina_limite_ppb, m.aflatoxina_limite_b1_ppb)})` : 'Sin resultado'}
            {resultadosMuestra > 1 ? ` · el peor de ${resultadosMuestra} resultados` : ''}</span></div>
        <div><small>Destino</small><strong>{m.destino?.nombre ?? '—'}</strong><span>{m.destino ? `Límite ${limites(m.destino.limite_ppb, m.destino.limite_b1_ppb)}` : 'Sin destino'}</span>
          {m.estado === 'retenido' && contramuestra && <span className="oro">Retenido para contramuestra</span>}
          {m.estado === 'retenido' && !contramuestra && accion && <span className="oro">Fuera de límite: {accion.toLowerCase()}</span>}</div>
      </div>

      <div className="rp-dos">
        <div className="rp-principal rp-columna">
          {vivo && registra && vivoEstado && (
            <AflatoxinaMicrolote accion={registrarAflatoxina} id={m.id} boletaId={m.boleta.id} estado={m.estado} destino={m.destino}
              ubicacion={m.ubicacion} hoy={hoyBolivia()} fechaBoleta={m.boleta.fecha}
              contramuestra={{ margenPct: config.aflatoxina_margen_contramuestra_pct, retenidoContramuestra: m.contramuestraPct != null }} />
          )}

          <div className="rp-tarjeta rp-seccion">
            <div className="rp-seccion-titulo"><strong>Resultados de laboratorio</strong>
              <small>Todos quedan guardados. En cada muestra manda el peor; uno mejor no saca al microlote de retenido.</small></div>
            {m.resultados.length === 0 ? <p className="rp-ayuda">{m.requiere_laboratorio ? 'Todavía sin resultados.' : 'Sin análisis de aflatoxina.'}</p> : (
              <div className="tabla-desplazable">
                <table className="tabla-importar">
                  <thead><tr><th>Muestra</th><th>Total</th><th>B1</th><th>Dictamen</th><th>Método · laboratorio</th><th>Código · certificado</th><th>Fecha</th><th>Quién</th></tr></thead>
                  <tbody>
                    {m.resultados.map((r) => (
                      <tr key={r.id} className={r.muestra === m.muestra ? '' : 'gris'}>
                        <td>{r.muestra}{r.id === m.aflatoxina_resultado_id ? ' · manda' : ''}</td>
                        <td>{ppbTexto(r.ppb)}</td>
                        <td>{r.b1_ppb == null ? '—' : ppbTexto(r.b1_ppb)}</td>
                        <td className={r.dictamen === 'fuera_limite' ? 'rojo' : 'verde'}>{r.dictamen === 'fuera_limite' ? 'Fuera' : 'Dentro'} de {r.destino} ({limites(r.limite_ppb, r.limite_b1_ppb)})</td>
                        <td>{[r.metodo, r.laboratorio].filter(Boolean).join(' · ')}</td>
                        <td>{[r.codigo_muestra, r.certificado && `cert. ${r.certificado}`].filter(Boolean).join(' · ') || '—'}</td>
                        <td>{fechaBoleta(r.fecha)}</td>
                        <td>{r.registradoPor} · {formatoHora(r.registradoEn)}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </div>

          {vivo && decide && vivoEstado && (
            <DecisionMicrolote accion={decidirMicrolote} id={m.id} boletaId={m.boleta.id} estado={m.estado} dictamen={m.aflatoxina_dictamen}
              destino={m.destino} destinos={opciones.filter((d) => d.activo)} esAdmin={permisos.esAdmin} tieneUbicacion={!!m.ubicacion} />
          )}

          <div className="rp-tarjeta rp-seccion">
            <div className="rp-seccion-titulo"><strong>Calidad</strong>
              {m.calidadDeBoleta && <small>Es la de la boleta: el microlote no tiene muestra propia.</small>}</div>
            {m.calidad ? <VistaCalidad analisis={m.calidad} /> : <p className="rp-ayuda">Sin muestra de calidad.</p>}
            {vivo && registra && <div className="rp-fila"><Link className="boton secundario" href={`/acopio/${m.boleta.id}/calidad?microlote=${m.id}`}>
              {m.calidad && !m.calidadDeBoleta ? 'Corregir la calidad del microlote' : 'Registrar calidad propia'}</Link></div>}
          </div>

          <div className="rp-tarjeta rp-seccion">
            <div className="rp-seccion-titulo"><strong>Historia</strong></div>
            <div className="tabla-desplazable">
              <table className="tabla-importar">
                <thead><tr><th>Cuándo</th><th>Qué</th><th>Estado</th><th>Quién</th><th>Motivo</th></tr></thead>
                <tbody>
                  {m.eventos.map((e) => (
                    <tr key={e.id}>
                      <td>{formatoHora(e.en)}</td>
                      <td>{EVENTOS[e.evento] ?? e.evento}{e.evento === 'laboratorio' && e.detalle.ppb != null ? ` · ${ppbTexto(Number(e.detalle.ppb))}` : ''}</td>
                      <td>{textoEstado(e.estado)}</td>
                      <td>{e.usuario}</td>
                      <td>{e.motivo ?? ''}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>
        </div>

        <aside className="rp-lateral">
          <dl className="rp-resumen-datos">
            <div><dt>Productor</dt><dd><Link href={`/acopio/microlotes?productor=${m.productor.id}&estado=todos`}>{m.productor.nombre}</Link> ({m.productor.codigo})</dd></div>
            <div><dt>Comunidad</dt><dd>{[m.productor.zona, m.productor.municipio].filter(Boolean).join(' · ') || '—'}</dd></div>
            <div><dt>Boleta</dt><dd><Link href={`/acopio/${m.boleta.id}`}>{numeroBoleta(m.boleta.numero)}</Link> · {kg2Texto(m.boleta.neto_kg)} neto</dd></div>
            {m.ubicacion && <div><dt>Ubicación</dt><dd>{m.ubicacion}</dd></div>}
            {m.decision_motivo && <div><dt>Decisión</dt><dd>{m.decision_motivo} · {m.decisionPor}{m.decision_en ? ` · ${formatoHora(m.decision_en)}` : ''}</dd></div>}
            <div><dt>Creó</dt><dd>{m.creadoPor} · {formatoHora(m.creado_en)}</dd></div>
          </dl>
          {vivo && (registra || decide) && m.estado === 'liberado' && (
            <MotivoMicrolote accion={retenerMicrolote} id={m.id} boletaId={m.boleta.id} boton="Retener" titulo="Motivo de la retención"
              pideUbicacion={!m.ubicacion} ayuda="Vuelve a «pendiente de laboratorio» con una muestra nueva y no se libera sin su resultado. Los resultados anteriores quedan guardados." />
          )}
          {vivo && decide && puedeAnularMicrolote(m.estado, m.resultados.length) && (
            <MotivoMicrolote accion={anularMicrolote} id={m.id} boletaId={m.boleta.id} boton="Anular microlote" titulo="Motivo de la anulación" peligro
              ayuda="Sus kg vuelven a quedar libres en la boleta para armar otro microlote. El código no se reutiliza." />
          )}
        </aside>
      </div>
      <p><Link href="/acopio/microlotes">← Volver a los microlotes</Link></p>
    </section>
  );
}
