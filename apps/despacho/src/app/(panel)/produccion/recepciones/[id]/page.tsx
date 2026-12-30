import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { formatoHora } from '@/lib/tipos';
import { autorizaDecisionRecepcion, COLUMNA_RUBRO, esMateriaPrima, esperaCalidad, espera, estadoRecepcion, kg, NOMBRE_DECISION, NOMBRE_RUBRO, pct, placaTexto, RUBROS, textoGrado, textoProblemasGuardados, textoRechazo, type Recepcion } from '@/lib/recepciones';
import { TIPOS_MOVIMIENTO } from '@/lib/lotesProducidos';
import FormularioAccion from '@/componentes/FormularioAccion';
import { anularRecepcion, cambiarDecision, guardarFotoBoleta, rechazarAditivo } from '../acciones';
import FotoBoleta from '@/componentes/FotoBoleta';
import { faltaFotoBoleta } from '@/lib/boletaRecepcion';
import CambiarDecisionRecepcion from '@/componentes/CambiarDecisionRecepcion';
import { normalizarPerfiles } from '@/lib/perfiles';

export const dynamic = 'force-dynamic';

interface Mov { id: string; tipo: string; kg: number; motivo: string | null; creado_en: string; usuario: { nombre: string } | null }

/** Ficha de la recepción: datos, lote creado con su saldo, descuento comercial y anular con motivo. */
export default async function FichaRecepcion({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ nueva?: string }> }) {
  const [{ id }, { nueva }] = await Promise.all([params, searchParams]);
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data }, { data: perfiles }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('recepciones_planta')
      .select('*, proveedor:proveedores(codigo, nombre, zona), producto:productos(nombre), silo:silos(codigo, nombre), lote:lotes_producidos(codigo, saldo_kg, estado, analisis:analisis_lote(id)), registro:usuarios!recepciones_planta_registrado_por_fkey(nombre), anulo:usuarios!recepciones_planta_anulada_por_fkey(nombre), autorizo:usuarios!recepciones_planta_decision_autoriza_fkey(nombre)')
      .eq('id', id).maybeSingle(),
    supabase.rpc('perfiles_actuales'),
  ]);
  if (!data) notFound();
  const r = data as unknown as Recepcion & { registro: { nombre: string } | null; anulo: { nombre: string } | null; autorizo: { nombre: string } | null };
  const { data: movs } = r.lote_id ? await supabase.from('movimientos_lote')
    .select('id, tipo, kg, motivo, creado_en, usuario:usuarios!movimientos_lote_registrado_por_fkey(nombre)')
    .eq('lote_id', r.lote_id).order('creado_en') : { data: [] };
  const movimientos = (movs ?? []) as unknown as Mov[];
  // Fase 0 · D: pesadas de la báscula de plataforma, clase o calibre y rubros propios del producto (por ejemplo, aflatoxina).
  const plataforma = r.pesaje === 'plataforma';
  const conCalidad = !!r.calidad && Object.keys(r.calidad).length > 0;
  const [{ data: pesadasFilas }, { data: claseFila }, { data: rubrosFilas }] = await Promise.all([
    plataforma ? supabase.from('pesadas_recepcion').select('numero, bruto_kg, tara_kg, neto_kg, sacos').eq('recepcion_id', r.id).order('numero') : Promise.resolve({ data: [] }),
    r.clase_id ? supabase.from('clases_producto').select('codigo, nombre').eq('id', r.clase_id).maybeSingle() : Promise.resolve({ data: null }),
    conCalidad ? supabase.rpc('rubros_de_recepcion', { p_productos: [r.producto_id] }) : Promise.resolve({ data: [] }),
  ]);
  const pesadas = (pesadasFilas ?? []) as { numero: number; bruto_kg: number; tara_kg: number; neto_kg: number; sacos: number | null }[];
  const claseRec = claseFila as { codigo: string; nombre: string | null } | null;
  const rubrosRec = (rubrosFilas ?? []) as { rubro: string; nombre: string; unidad: string }[];
  const otrosRubros = Object.entries(r.calidad ?? {}).map(([k, v]) => {
    const d = rubrosRec.find((x) => x.rubro === k);
    return { rubro: k, nombre: d?.nombre ?? k.replace(/_/g, ' '), valor: `${Number(v).toLocaleString('es-BO', { maximumFractionDigits: 3 })} ${d?.unidad ?? ''}`.trim() };
  });
  // C2 · Historial de la decisión (entrada, salida o cambio con motivo). Si la tabla aún no existe, no se muestra.
  const { data: decs } = esMateriaPrima(r.tipo) ? await supabase.from('recepciones_decisiones')
    .select('id, decision, momento, motivo, cambio_motivo, registrado_en, autorizo:usuarios!recepciones_decisiones_autoriza_fkey(nombre), registro:usuarios!recepciones_decisiones_registrado_por_fkey(nombre)')
    .eq('recepcion_id', r.id).order('registrado_en') : { data: [] };
  const historial = (decs ?? []) as unknown as { id: string; decision: 'aceptada' | 'condicion' | 'rechazada'; momento: string; motivo: string | null;
    cambio_motivo: string | null; registrado_en: string; autorizo: { nombre: string } | null; registro: { nombre: string } | null }[];
  const anulada = !!r.anulada_en;
  // Camión en planta (o entrada anulada antes de pesar la tara): todavía sin tara, neto ni lote.
  const abierta = r.estado === 'en_planta';
  // Camión rechazado (en la entrada, sin descargar, o en la salida): sin lote ni inventario.
  const rechazada = r.estado === 'rechazada';
  const sinLote = abierta || rechazada;
  const fila = r as unknown as Record<string, unknown>;
  const OLOR: Record<string, string> = { normal: 'Normal', moho: 'Moho', otro: 'Otro (anormal)' };
  const entrada = r.entrada_en ?? r.fecha;
  const alertas = r.alertas_salida ?? [];
  const usado = !anulada && !sinLote && Number(r.lote?.saldo_kg) !== Number(r.neto_kg);
  const aditivo = r.tipo === 'aditivo';
  const est = estadoRecepcion(r);
  const rechazado = est.texto === 'Rechazado';

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas"><Link href="/produccion/recepciones">Producción › Recepciones</Link> › <span>{r.lote?.codigo ?? r.placa ?? 'Entrega en sacos'}</span></p>
          <h1>{sinLote ? (r.placa ? `Camión ${r.placa}` : 'Entrega en sacos') : `Recepción ${r.lote?.codigo}`} {(anulada || aditivo || sinLote) && <span className={`rp-pildora ${est.clase}`}>{est.texto}</span>}</h1>
          <p className="rp-bajada">{r.producto?.nombre} · {r.proveedor?.nombre} · {formatoHora(r.fecha)}</p>
        </div>
        <div className="rp-acciones no-imprimir">
          {!aditivo && !anulada && <Link className="boton secundario" href={`/calidad/recepcion?r=${r.id}`}>Calidad</Link>}
          {abierta && !anulada && !esperaCalidad(r) && permisos.registraRecepciones && <Link className="boton" href={`/produccion/recepciones/${r.id}/salida`}>Pesar salida</Link>}
          {permisos.registraRecepciones && <Link className="boton secundario" href="/produccion/recepciones/nueva">+ Entrada de camión</Link>}
        </div>
      </div>
      {abierta && !anulada && <div role="status" className="rp-aviso">En planta desde hace {espera(entrada)}: falta pesar la tara. El lote se crea al cerrar la salida.
        {r.decision ? ` Decisión antes de descargar: ${NOMBRE_DECISION[r.decision]}.` : esMateriaPrima(r.tipo) && !r.evalua_calidad ? ' Entró sin decisión: se decide en la salida.' : ''}</div>}
      {!anulada && esperaCalidad(r) && <div role="status" className="rp-aviso">Falta la evaluación de Calidad: el camión todavía no puede descargar ni salir. <Link href={`/calidad/recepcion?r=${r.id}`}>Evaluar la muestra ›</Link></div>}
      {nueva && !anulada && !abierta && <div role="status" className="mensaje-ok">Recepción cerrada: el lote {r.lote?.codigo} entró con {kg(r.neto_kg)}{aditivo ? ' en cuarentena. Registre su análisis para liberarlo.' : '.'}</div>}
      {rechazada && <div className="mensaje-error">{textoRechazo(r.decision_momento, !!r.silo_id)}{r.salida_en ? ` el ${formatoHora(r.salida_en)}` : ''}{r.autorizo ? `, autorizó ${r.autorizo.nombre}` : ''}: {r.decision_motivo}. No se creó lote ni inventario.{r.decision_momento === 'cambio' && r.silo_id ? ' Si el camión ya descargó, debe volver a cargar el grano antes de salir.' : ''}</div>}
      {abierta && !anulada && esMateriaPrima(r.tipo) && r.decision && autorizaDecisionRecepcion(normalizarPerfiles(perfiles)) && (
        <CambiarDecisionRecepcion accion={cambiarDecision.bind(null, r.id)} actual={r.decision} volver="ficha"
          problemas={textoProblemasGuardados(r.problemas)} />
      )}
      {r.decision === 'condicion' && <div role="status" className="rp-aviso">Aceptado con condición{r.autorizo ? ` (autorizó ${r.autorizo.nombre})` : ''}: {r.decision_motivo}</div>}
      {anulada && <div className="mensaje-error">Anulada el {formatoHora(r.anulada_en)}{r.anulo ? ` por ${r.anulo.nombre}` : ''}: {r.motivo_anulacion}</div>}

      {faltaFotoBoleta(r) && permisos.registraRecepciones && (
        <div className="rp-aviso no-imprimir">
          <strong>Falta la foto de la boleta.</strong>
          <FormularioAccion accion={guardarFotoBoleta.bind(null, r.id)} boton="Guardar la foto" claseBoton="boton secundario boton-chico"><FotoBoleta /></FormularioAccion>
        </div>
      )}

      <div className="rp-dos">
        <div className="rp-principal">
          <section className="rp-tarjeta">
            <h2 className="rp-paso"><span className="rp-num verde">1</span><span><strong>Quién trajo</strong></span></h2>
            <dl className="ficha-datos">
              <div><dt>Proveedor</dt><dd>{r.proveedor?.codigo} · {r.proveedor?.nombre}{r.proveedor?.zona ? ` (${r.proveedor.zona})` : ''}</dd></div>
              <div><dt>Fecha y hora</dt><dd>{formatoHora(r.fecha)}</dd></div>
              <div><dt>Placa</dt><dd>{r.placa ?? '—'}</dd></div>
              <div><dt>Guía</dt><dd>{r.guia ?? '—'}</dd></div>
              <div><dt>Chofer</dt><dd>{r.chofer ?? '—'}</dd></div>
              <div><dt>Registró</dt><dd>{r.registro?.nombre ?? '—'}</dd></div>
              {r.entrada_en && <div><dt>Entrada</dt><dd>{formatoHora(r.entrada_en)}{r.ticket_entrada ? ` · ticket ${r.ticket_entrada}` : ''}</dd></div>}
              {r.salida_en && <div><dt>Salida</dt><dd>{formatoHora(r.salida_en)}{r.ticket_salida ? ` · ticket ${r.ticket_salida}` : ''}</dd></div>}
              {r.pide_boleta && <div><dt>Registrada</dt><dd>{formatoHora(r.creado_en)}</dd></div>}
              {(r.foto_boleta || faltaFotoBoleta(r)) && <div><dt>Boleta</dt><dd>{r.foto_boleta
                ? <a href={`/produccion/recepciones/${r.id}/boleta`} target="_blank" rel="noreferrer">Ver la foto de la boleta</a> : 'Falta la foto'}</dd></div>}
            </dl>
          </section>
          <section className="rp-tarjeta">
            <h2 className="rp-paso"><span className="rp-num oro">2</span><span><strong>{plataforma ? 'Pesos de la báscula de plataforma' : 'Pesos de báscula'}</strong></span></h2>
            {pesadas.length > 0 && (
              <div className="tabla-desplazable"><table className="tabla-catalogo">
                <thead><tr><th>Pesada</th><th>Peso</th><th>Tara</th><th>Neto</th><th>Sacos</th></tr></thead>
                <tbody>{pesadas.map((p) => (
                  <tr key={p.numero}><td>{p.numero}</td><td>{kg(p.bruto_kg)}</td><td>{kg(p.tara_kg)}</td><td>{kg(p.neto_kg)}</td><td>{p.sacos ?? '—'}</td></tr>
                ))}</tbody>
              </table></div>
            )}
            <dl className="ficha-datos">
              <div><dt>Bruto</dt><dd>{kg(r.bruto_kg)}</dd></div>
              <div><dt>Tara</dt><dd>{abierta ? 'Falta: se pesa a la salida' : rechazada && r.tara_kg == null ? 'No se pesó (rechazado)' : kg(r.tara_kg)}</dd></div>
              <div><dt>Neto físico</dt><dd><strong>{kg(r.neto_kg)}</strong></dd></div>
              {r.sacos != null && <div><dt>Sacos</dt><dd>{r.sacos.toLocaleString('es-BO')}</dd></div>}
            </dl>
            {alertas.length > 0 && (
              <div className="rp-alertas-salida">
                <strong>Alertas confirmadas al cerrar</strong>
                <ul>{alertas.map((a) => <li key={a.tipo}>{a.texto}</li>)}</ul>
              </div>
            )}
          </section>
          <section className="rp-tarjeta">
            <h2 className="rp-paso"><span className="rp-num cafe">3</span><span><strong>Calidad y destino</strong></span></h2>
            <dl className="ficha-datos">
              <div><dt>Humedad</dt><dd>{pct(r.humedad_pct)}{r.grado != null
                ? <small className="ayuda-campo"> castigo {textoGrado(Number(r.descuento_humedad_pct ?? 0))}</small>
                : r.descuento_humedad_pct != null
                ? <small className="ayuda-campo"> descuento {pct(r.descuento_humedad_pct)} (tabla del tipo)</small>
                : !aditivo && <small className="ayuda-campo"> base {pct(r.humedad_base)}</small>}</dd></div>
              <div><dt>Impurezas</dt><dd>{pct(r.impurezas_pct)}{r.grado != null
                ? <small className="ayuda-campo"> castigo {textoGrado(Number(r.descuento_impurezas_pct ?? 0))}</small>
                : r.descuento_impurezas_pct != null
                ? <small className="ayuda-campo"> descuento {pct(r.descuento_impurezas_pct)} (tabla del tipo)</small>
                : !aditivo && <small className="ayuda-campo"> base {pct(r.impurezas_base)}</small>}</dd></div>
              {!aditivo && RUBROS.filter((x) => x !== 'humedad' && x !== 'impurezas' && (x === 'danado' || fila[COLUMNA_RUBRO[x]] != null)).map((x) => (
                <div key={x}><dt>{NOMBRE_RUBRO[x]}</dt><dd>{pct(fila[COLUMNA_RUBRO[x]] as number | null)}
                  {r.castigos?.[x] ? <small className="ayuda-campo"> castigo {textoGrado(Number(r.castigos[x]))}</small> : null}</dd></div>
              ))}
              {otrosRubros.map((x) => <div key={x.rubro}><dt>{x.nombre}</dt><dd>{x.valor}</dd></div>)}
              {claseRec && <div><dt>Clase o calibre</dt><dd>{claseRec.nombre ? `${claseRec.codigo} · ${claseRec.nombre}` : claseRec.codigo}</dd></div>}
              {!aditivo && r.olor && <div><dt>Olor</dt><dd>{OLOR[r.olor] ?? r.olor}</dd></div>}
              {!aditivo && r.insectos_vivos != null && <div><dt>Insectos vivos</dt><dd>{r.insectos_vivos ? 'Sí' : 'No'}</dd></div>}
              {r.grado != null && <div><dt>Grado</dt><dd><strong>{textoGrado(Number(r.grado))}</strong><small className="ayuda-campo"> 100 − suma de castigos (tabla de castigos)</small></dd></div>}
              <div><dt>Silo</dt><dd>{r.silo ? `${r.silo.codigo}${r.silo.nombre ? ` · ${r.silo.nombre}` : ''}` : rechazada ? 'No descargó' : '—'}</dd></div>
              {r.observaciones && <div><dt>Observaciones</dt><dd>{r.observaciones}</dd></div>}
            </dl>
          </section>
          {historial.length > 0 && <section className="rp-tarjeta">
            <h2>Decisión sobre el camión</h2>
            <ol className="rp-historial-decision">
              {historial.map((d) => (
                <li key={d.id}><strong>{NOMBRE_DECISION[d.decision]}</strong>
                  <small>{formatoHora(d.registrado_en)} · {d.momento === 'cambio' ? 'cambio' : d.momento === 'entrada' ? 'en la entrada, antes de descargar' : 'en la salida'}
                    {d.registro ? ` · registró ${d.registro.nombre}` : ''}{d.autorizo ? ` · autorizó ${d.autorizo.nombre}` : ''}</small>
                  {d.motivo && <span>{d.motivo}</span>}
                  {d.cambio_motivo && <span>Por qué se cambió: {d.cambio_motivo}</span>}
                </li>
              ))}
            </ol>
          </section>}
          {!sinLote && <section className="rp-tarjeta">
            <h2>Movimientos del lote</h2>
            <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
              <thead><tr><th>Fecha</th><th>Movimiento</th><th>Kg</th><th>Quién</th></tr></thead>
              <tbody>{movimientos.map((m) => (
                <tr key={m.id}>
                  <td>{formatoHora(m.creado_en)}</td>
                  <td data-etiqueta="Movimiento">{TIPOS_MOVIMIENTO[m.tipo] ?? m.tipo}{m.motivo && <div className="ayuda-campo">{m.motivo}</div>}</td>
                  <td data-etiqueta="Kg">{kg(m.kg)}</td>
                  <td data-etiqueta="Quién">{m.usuario?.nombre ?? '—'}</td>
                </tr>
              ))}</tbody>
            </table></div>
          </section>}
        </div>

        <aside className="rp-lateral">
          {rechazada ? (
            <div className="rp-resumen">
              <div className="rp-resumen-cabeza gris">
                <small>{r.pesaje === 'plataforma' ? 'Entrega rechazada' : 'Rechazado en la salida'}</small>
                <strong>{placaTexto(r.placa)}</strong>
                <span>{r.producto?.nombre}</span>
              </div>
              <div className="rp-resumen-neto"><small>Peso bruto (entrada)</small><strong>{kg(r.bruto_kg)}</strong></div>
              <dl className="rp-resumen-datos">
                <div><dt>Lote</dt><dd>No se creó</dd></div>
                <div><dt>Estado</dt><dd><span className="rp-pildora rojo">Rechazado</span></dd></div>
              </dl>
            </div>
          ) : abierta ? (
            <div className="rp-resumen">
              <div className={`rp-resumen-cabeza ${anulada ? 'gris' : 'oro'}`}>
                <small>{anulada ? 'Entrada anulada' : 'En planta · falta la tara'}</small>
                <strong>{placaTexto(r.placa)}</strong>
                <span>{r.producto?.nombre}</span>
              </div>
              <div className="rp-resumen-neto"><small>Peso bruto (entrada)</small><strong>{kg(r.bruto_kg)}</strong></div>
              <dl className="rp-resumen-datos">
                <div><dt>Silo</dt><dd>{r.silo?.codigo}</dd></div>
                <div><dt>Ticket de entrada</dt><dd>{r.ticket_entrada ?? '—'}</dd></div>
              </dl>
            </div>
          ) : (
          <div className="rp-resumen">
            <div className={`rp-resumen-cabeza ${anulada || rechazado ? 'gris' : est.clase === 'oro' ? 'oro' : ''}`}>
              <small>{aditivo ? 'Lote de aditivo' : 'Lote de materia prima'}</small>
              <strong>{r.lote?.codigo}</strong>
              <span>{r.producto?.nombre}</span>
            </div>
            <div className="rp-resumen-neto"><small>Saldo actual</small><strong>{kg(r.lote?.saldo_kg)}</strong></div>
            <dl className="rp-resumen-datos">
              <div><dt>Entró (neto físico)</dt><dd>{kg(r.neto_kg)}</dd></div>
              <div><dt>Silo</dt><dd>{r.silo?.codigo}</dd></div>
              <div><dt>Estado</dt><dd><span className={`rp-pildora ${est.clase}`}>{est.texto}</span></dd></div>
            </dl>
            {aditivo && Number(r.descuento_kg) > 0 && (
              <div className="rp-resumen-descuento">
                <div><span>Descuento comercial</span><strong>{kg(r.descuento_kg)}</strong></div>
                <small>Según la tabla de este tipo. Solo para liquidar al proveedor.</small>
              </div>
            )}
            {aditivo ? (
              !anulada && (
                <div className="rp-resumen-descuento">
                  <div><span>{est.texto === 'Cuarentena' ? 'Espera análisis' : est.texto === 'Liberado' ? 'Apto para producir' : 'No apto'}</span></div>
                  <small>{est.texto === 'Cuarentena'
                    ? 'No se puede usar en producción hasta que calidad registre el análisis y lo libere.'
                    : est.texto === 'Liberado' ? (r.lote?.analisis?.length ? 'Calidad lo liberó: ya se puede usar.' : 'Liberado sin análisis cargado (antes no se pedía).') : 'Rechazado: devuélvalo al proveedor.'}</small>
                  <Link href={`/lotes/${r.lote_id}`} className="rp-resumen-enlace">Análisis y liberación ›</Link>
                </div>
              )
            ) : r.grado != null ? (
              <div className="rp-resumen-descuento">
                <div><span>Grado</span><strong>{textoGrado(Number(r.grado))}</strong></div>
                <div><span>Castigo en kilos</span><strong>− {kg(r.descuento_kg)}</strong></div>
                <div><span>Peso líquido</span><strong>{kg(Number(r.neto_kg) - Number(r.descuento_kg))}</strong></div>
                <small>Neto × grado / 100, con la tabla de castigos de este tipo. Solo para liquidar al proveedor: no baja el saldo del lote.</small>
              </div>
            ) : (
              <div className="rp-resumen-descuento">
                <div><span>Descuento comercial</span><strong>{kg(r.descuento_kg)}</strong></div>
                <small>Solo para liquidar al proveedor. No baja el saldo del lote.</small>
              </div>
            )}
          </div>
          )}
          {aditivo && !abierta && !anulada && est.texto === 'Cuarentena' && permisos.controlaMateriaPrima && !usado && (
            <div className="rp-previas">
              <small>Rechazar el aditivo</small>
              <FormularioAccion accion={rechazarAditivo.bind(null, r.id, r.lote_id!)} boton="Rechazar aditivo" claseBoton="boton secundario"
                confirmar="¿Rechazar este aditivo? El lote quedará «Rechazado» y no se podrá usar.">
                <label>Motivo <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
                  <textarea name="motivo" required rows={2} maxLength={300} placeholder="Ej. humedad alta, olor a moho" /></label>
              </FormularioAccion>
            </div>
          )}
          {permisos.anulaRecepciones && !anulada && !rechazado && (
            <div className="rp-previas">
              <small>{abierta ? 'Anular la entrada' : 'Anular la recepción'}</small>
              {abierta ? (
                <FormularioAccion accion={anularRecepcion.bind(null, r.id)} boton="Anular entrada" claseBoton="boton secundario"
                  confirmar="¿Anular esta entrada? El camión deja de figurar en planta; no se creó ningún lote.">
                  <input type="hidden" name="en_planta" value="1" />
                  <label>Motivo <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
                    <textarea name="motivo" required rows={2} maxLength={300} placeholder="Ej. se fue sin descargar, placa mal escrita" /></label>
                </FormularioAccion>
              ) : usado ? (
                <p className="ayuda">El lote ya se usó: no se puede anular. Corríjalo con un ajuste.</p>
              ) : (
                <FormularioAccion accion={anularRecepcion.bind(null, r.id)} boton="Anular recepción" claseBoton="boton secundario"
                  confirmar="¿Anular esta recepción? El lote quedará en 0 y se guardará el motivo.">
                  <label>Motivo <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
                    <textarea name="motivo" required rows={2} maxLength={300} placeholder="Ej. tara mal digitada" /></label>
                </FormularioAccion>
              )}
            </div>
          )}
        </aside>
      </div>
    </section>
    </>
  );
}
