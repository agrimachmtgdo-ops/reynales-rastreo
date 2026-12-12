import Link from 'next/link';
import { notFound } from 'next/navigation';
import { hoyBolivia } from '@/lib/reportes';
import { fechaBoleta, numeroBoleta } from '@/lib/acopio';
import { ACCIONES_FUERA_LIMITE, kg2Texto, ppbTexto, textoEstado, type AccionFueraLimite } from '@/lib/acopioCalidad';
import { leerDestinos, leerMicrolote } from '@/lib/acopioServidor';
import { decideAcopio } from '@/lib/perfiles';
import { formatoHora } from '@/lib/tipos';
import { AflatoxinaMicrolote, DecisionMicrolote, MotivoMicrolote } from '@/componentes/AccionesMicrolote';
import { anularMicrolote, decidirMicrolote, registrarAflatoxina, retenerMicrolote } from '../../accionesCalidad';
import { CabeceraAcopio, contextoAcopio, EstadoMicrolote, leerConfiguracionCalidad, SinAcopio, SinCalidad, VistaCalidad } from '../../comun';

export const dynamic = 'force-dynamic';

const EVENTOS: Record<string, string> = {
  creado: 'Creado', laboratorio: 'Resultado de laboratorio', retenido: 'Retenido', liberado: 'Liberado', rechazado: 'Rechazado',
  destino: 'Cambio de destino', anulado: 'Anulado',
};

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
  return (
    <section className="rp-pagina">
      <CabeceraAcopio titulo={`Microlote ${m.codigo}`} seccion="microlotes" permisos={permisos}
        bajada={`${m.productor.nombre} · boleta ${numeroBoleta(m.boleta.numero)} del ${fechaBoleta(m.boleta.fecha)}`} />
      {sp.calidad && <div role="status" className="mensaje-ok">Calidad del microlote registrada.</div>}
      {m.estado === 'anulado' && <div role="status" className="mensaje-error">Anulado: {m.anulado_motivo}</div>}

      <div className="rp-cifras">
        <div><small>Kg</small><strong>{kg2Texto(m.kg)}</strong><span>{m.clase ? `Calibre ${m.clase.codigo}` : 'Sin calibre'}</span></div>
        <div><small>Estado</small><strong><EstadoMicrolote estado={m.estado} /></strong>
          <span>{m.requiere_laboratorio ? 'Requiere resultado de laboratorio' : 'Sin análisis obligatorio'}</span></div>
        <div><small>Aflatoxina</small><strong className={m.aflatoxina_dictamen === 'fuera_limite' ? '' : 'verde'}>{m.aflatoxina_ppb == null ? '—' : ppbTexto(m.aflatoxina_ppb)}</strong>
          <span>{m.aflatoxina_dictamen === 'fuera_limite' ? `Fuera del límite (${ppbTexto(m.aflatoxina_limite_ppb)})` : m.aflatoxina_dictamen === 'dentro_limite' ? `Dentro del límite (${ppbTexto(m.aflatoxina_limite_ppb)})` : 'Sin resultado'}</span></div>
        <div><small>Destino</small><strong>{m.destino?.nombre ?? '—'}</strong><span>{m.destino ? `Límite ${ppbTexto(m.destino.limite_ppb)}` : ''}</span>
          {m.estado === 'retenido' && accion && <span className="oro">Fuera de límite: {accion.toLowerCase()}</span>}</div>
      </div>

      <div className="rp-dos">
        <div className="rp-principal rp-columna">
          {vivo && registra && (m.estado === 'pendiente_laboratorio' || m.estado === 'retenido' || m.estado === 'liberado') && (
            <AflatoxinaMicrolote accion={registrarAflatoxina} id={m.id} boletaId={m.boleta.id} estado={m.estado} destinoId={m.destino?.id ?? null}
              destinos={opciones} hoy={hoyBolivia()} fechaBoleta={m.boleta.fecha} />
          )}
          {vivo && decide && (m.estado === 'retenido' || m.estado === 'pendiente_laboratorio') && (
            <DecisionMicrolote accion={decidirMicrolote} id={m.id} boletaId={m.boleta.id} estado={m.estado} destinoId={m.destino?.id ?? null} destinos={opciones.filter((d) => d.activo)} />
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
            {m.aflatoxina_ppb != null && <div><dt>Laboratorio</dt><dd>{[m.aflatoxina_metodo, m.aflatoxina_laboratorio, m.aflatoxina_certificado && `cert. ${m.aflatoxina_certificado}`].filter(Boolean).join(' · ')}
              {m.aflatoxina_fecha ? ` · ${fechaBoleta(m.aflatoxina_fecha)}` : ''} · registró {m.aflatoxinaPor}</dd></div>}
            {m.decision_motivo && <div><dt>Decisión</dt><dd>{m.decision_motivo} · {m.decisionPor}{m.decision_en ? ` · ${formatoHora(m.decision_en)}` : ''}</dd></div>}
            <div><dt>Creó</dt><dd>{m.creadoPor} · {formatoHora(m.creado_en)}</dd></div>
          </dl>
          {vivo && (registra || decide) && m.estado === 'liberado' && (
            <MotivoMicrolote accion={retenerMicrolote} id={m.id} boletaId={m.boleta.id} boton="Retener" titulo="Motivo de la retención"
              ayuda="Vuelve a «pendiente de laboratorio» y no se libera sin un resultado nuevo. El resultado anterior queda en la historia." />
          )}
          {vivo && decide && (
            <MotivoMicrolote accion={anularMicrolote} id={m.id} boletaId={m.boleta.id} boton="Anular microlote" titulo="Motivo de la anulación" peligro
              ayuda="Sus kg vuelven a quedar libres en la boleta para armar otro microlote. El código no se reutiliza." />
          )}
        </aside>
      </div>
      <p><Link href="/acopio/microlotes">← Volver a los microlotes</Link></p>
    </section>
  );
}
