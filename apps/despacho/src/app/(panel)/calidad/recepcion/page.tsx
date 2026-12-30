import Link from 'next/link';
import { cargarRecepciones, contextoCalidad, rubrosDelProducto, textoDe, uuidDe, type RecepcionCalidad } from '@/lib/calidadOperativaServidor';
import { diferencias } from '@/lib/calidadOperativa';
import { fechaHoraBo } from '@/lib/fechas';
import { COLUMNA_RUBRO, esMateriaPrima, esRubroFijo, espera, esperaCalidad, kg, NOMBRE_DECISION, NOMBRE_RUBRO, placaTexto, textoProblemasGuardados, type Rubro } from '@/lib/recepciones';
import AvisoLectura from '@/componentes/AvisoLectura';
import MarcoCalidad, { ListaPendientes, SinModulo, type Pendiente } from '../MarcoCalidad';
import FormularioRecepcion from './FormularioRecepcion';

export const dynamic = 'force-dynamic';

const observado = (r: RecepcionCalidad) => r.decision === 'condicion' || r.decision === 'rechazada' || (r.problemas ?? []).length > 0;
const pendiente = (r: RecepcionCalidad): Pendiente => ({
  id: r.id, href: `/calidad/recepcion?r=${r.id}`, titulo: [r.ticket_entrada && `Ticket ${r.ticket_entrada}`, placaTexto(r.placa)].filter(Boolean).join(' · '), detalle: `${r.producto?.nombre ?? '—'} · ${r.proveedor?.nombre ?? '—'}`,
  estado: `${esperaCalidad(r) ? 'Espera su evaluación' : r.decision ? `Evaluado: ${NOMBRE_DECISION[r.decision].toLowerCase()}` : 'Se decide en la salida'} · ${espera(r.entrada_en ?? r.fecha)}`,
  tono: r.decision === 'rechazada' ? 'pendiente' : esperaCalidad(r) || observado(r) ? 'alerta' : r.decision ? 'ok' : 'gris',
});
const NOMBRE_CAMPO: Record<string, string> = { ...Object.fromEntries(Object.entries(COLUMNA_RUBRO).map(([r, c]) => [c, NOMBRE_RUBRO[r as Rubro]])), olor: 'Olor', insectos_vivos: 'Insectos vivos', calidad: 'Otros rubros', decision: 'Decisión' };
const plano = (o: Record<string, unknown>) => ({ ...o, calidad: o.calidad && typeof o.calidad === 'object' ? Object.entries(o.calidad).map(([k, v]) => `${k.replace(/_/g, ' ')} ${String(v).replace('.', ',')}`) : null, decision: NOMBRE_DECISION[o.decision as keyof typeof NOMBRE_DECISION] ?? o.decision });

/** Vista 1 · Recepción: evalúa el camión que Báscula ya registró, antes de que descargue. */
export default async function PaginaCalidadRecepcion({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const s = await searchParams;
  const elegida = uuidDe(s.r); const q = textoDe(s.q);
  const { supabase, permisos, planta, funcion, usuario, tolerancia } = await contextoCalidad();
  const { modulo, camiones, aditivos, actual } = await cargarRecepciones(supabase, elegida);
  const n = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
  const lista = [...camiones].sort((a, b) => Number(esperaCalidad(b)) - Number(esperaCalidad(a)) || Number(observado(b)) - Number(observado(a)) || (a.entrada_en ?? a.fecha).localeCompare(b.entrada_en ?? b.fecha))
    .filter((r) => !q || n(`${r.ticket_entrada ?? ''} ${r.placa ?? ''} ${r.producto?.nombre ?? ''} ${r.proveedor?.nombre ?? ''} ${fechaHoraBo(r.entrada_en ?? r.fecha)}`).includes(n(q)));
  const r = actual ?? (elegida ? null : lista[0] ?? null);
  const ficha = r && modulo ? await rubrosDelProducto(supabase, r.producto_id) : null;
  const evaluable = !!r && r.estado === 'en_planta' && !r.anulada_en && esMateriaPrima(r.tipo) && (!!r.decision || !!r.evalua_calidad); const primera = !!r && esperaCalidad(r);
  const fila = r as unknown as Record<string, unknown> | null;
  const medidos = r && ficha ? Object.fromEntries(ficha.rubros.map((x) => [x.rubro, String((esRubroFijo(x.rubro) ? fila![COLUMNA_RUBRO[x.rubro]] : r.calidad?.[x.rubro]) ?? '').replace('.', ',')])) : {};
  return (
    <>
    <AvisoLectura />
    <MarcoCalidad vista="/calidad/recepcion" planta={planta} funcion={funcion} bajada="Cada camión se evalúa una sola vez: en Báscula al entrar, o aquí si Báscula lo dejó para Calidad."
      acciones={permisos.registraRecepciones && <Link className="boton secundario" href="/produccion/recepciones/nueva">+ Entrada de camión</Link>}>
      {!modulo ? <SinModulo href="/produccion/recepciones" texto="Ir a Recepción y báscula" /> : (
        <div className="cal-cuerpo">
          <div className="cal-detalle">
            <ListaPendientes titulo="Camiones en planta" lista={lista.map(pendiente)} activo={r?.id ?? null} buscar={{ ruta: '/calidad/recepcion', q, texto: 'Placa, ticket o fecha' }} vacio={q ? 'Ningún camión coincide.' : 'No hay camiones de materia prima en planta.'} />
            {aditivos.length > 0 && <ListaPendientes titulo="Aditivos en cuarentena" activo={null} vacio="" lista={aditivos.map((a) => ({ id: a.id, href: `/lotes/${a.id}`, titulo: a.codigo, detalle: a.producto, estado: `En cuarentena desde ${fechaHoraBo(a.fecha)}`, tono: 'alerta' }))} />}
          </div>
          <div className="cal-detalle">
            {!r ? <div className="cal-vacio"><p>{elegida ? 'Esa recepción ya no existe.' : 'Elija un camión de la lista. Si acaba de llegar, Báscula registra primero su entrada.'}</p></div> : (
              <>
                <section className="cal-tarjeta" aria-label="Camión">
                  <div className="cal-encabezado"><h2>{placaTexto(r.placa)}</h2>
                    <span className={`etiqueta-estado ${r.decision === 'aceptada' ? 'ok' : r.decision === 'rechazada' ? 'pendiente' : 'alerta'}`}>{r.anulada_en ? 'Anulada' : r.decision ? NOMBRE_DECISION[r.decision] : 'Sin decisión'}</span>
                    <span className="etiqueta-estado gris">{r.estado === 'en_planta' ? 'En planta' : r.estado === 'rechazada' ? 'Salió rechazado' : 'Cerrada'}</span></div>
                  <dl className="cal-datos">
                    <div><dt>Ticket de entrada</dt><dd>{r.ticket_entrada ?? '—'}</dd></div>
                    <div><dt>Entrada</dt><dd>{fechaHoraBo(r.entrada_en ?? r.fecha)}</dd></div>
                    <div><dt>Producto</dt><dd>{r.producto?.nombre ?? '—'}</dd></div>
                    <div><dt>Proveedor</dt><dd>{r.proveedor?.nombre ?? '—'}</dd></div>
                    <div><dt>Peso bruto (Báscula)</dt><dd>{kg(r.bruto_kg)}</dd></div>
                    <div><dt>Silo de destino (Almacenes)</dt><dd>{r.silo?.codigo ?? '—'}</dd></div>
                  </dl>
                  {(r.problemas ?? []).length > 0 && <div className="aviso-fuera">Desviaciones registradas: {textoProblemasGuardados(r.problemas).join(', ')}.</div>}
                  <p className="ayuda-campo"><Link href={`/produccion/recepciones/${r.id}`}>Ver la recepción en Báscula ›</Link>{r.lote && <> · <Link href={`/lotes/${(r.lote as unknown as { id: string }).id}`}>Lote {r.lote.codigo} ›</Link></>}</p>
                </section>
                {evaluable && permisos.registraRecepciones && ficha ? (
                  <section className="cal-tarjeta" aria-label="Evaluación de la muestra">
                    {primera ? <h2>Evaluar la muestra</h2> : <><h2>Muestra ya evaluada</h2><p>{r.evaluaciones.length ? 'Calidad' : 'Báscula'} registró la muestra y la decisión: {NOMBRE_DECISION[r.decision!].toLowerCase()}. No hay que volver a decidir.</p></>}
                    <details className="cal-otra-muestra" open={primera}><summary hidden={primera}>Se tomó otra muestra</summary>
                    <FormularioRecepcion key={`${r.id}:${r.evaluaciones.length}`} id={r.id} usuario={usuario} ficha={ficha} medidos={primera ? {} : medidos} olorPrevio={r.olor ?? null} insectosPrevio={r.insectos_vivos ?? null}
                      decisionPrevia={!r.decision ? null : r.decision === 'aceptada' ? 'aceptar' : r.decision === 'condicion' ? 'condicion' : 'rechazar'} tolerancia={tolerancia} /></details>
                  </section>
                ) : (
                  <p className="mensaje-aviso">{!permisos.registraRecepciones ? 'Usted puede consultar. La evaluación la registran producción, almacén o el administrador.' : r.estado === 'en_planta' && !r.decision ? 'Este camión entró sin decisión: se decide al pesar la salida.' : 'Este camión ya salió de planta: su evaluación queda como se registró.'}</p>
                )}
                {r.evaluaciones.length > 0 && (
                  <section className="cal-tarjeta" aria-label="Evaluaciones">
                    <h2>Evaluaciones de este camión</h2>
                    <ul className="cal-linea">
                      {r.evaluaciones.map((e, i) => {
                        const dif = diferencias(plano(e.antes), plano(e.despues), (k) => NOMBRE_CAMPO[k] ?? k);
                        return (
                          <li key={e.id} className={i ? 'cal-tachado' : undefined}>
                            <div className="fila-calidad"><span className={`etiqueta-estado ${e.decision === 'aceptada' ? 'ok' : e.decision === 'rechazada' ? 'pendiente' : 'alerta'}`}>{NOMBRE_DECISION[e.decision]}</span>{i > 0 && <span className="etiqueta-estado gris">Anterior</span>}
                              <span className="detalle">Muestra {fechaHoraBo(e.tomada_en)} · registró {e.usuario?.nombre ?? '—'} el {fechaHoraBo(e.creado_en)}</span></div>
                            {e.tardio_motivo && <p className="detalle">Registro tardío: {e.tardio_motivo}</p>}
                            {dif.map((x) => <p key={x.campo} className="detalle">{x.campo}: {x.antes} → <strong>{x.despues}</strong></p>)}
                            {e.cambio_motivo && <p className="detalle">Motivo del cambio: {e.cambio_motivo}</p>}
                            {e.medida && <p>Medida: {e.medida} · Responde: {e.responsable} · Seguimiento: {e.seguimiento}</p>}
                          </li>
                        );
                      })}
                    </ul>
                  </section>
                )}
              </>
            )}
          </div>
        </div>
      )}
    </MarcoCalidad>
    </>
  );
}
