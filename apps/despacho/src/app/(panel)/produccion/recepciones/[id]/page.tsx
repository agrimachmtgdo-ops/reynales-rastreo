import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { formatoHora } from '@/lib/tipos';
import { estadoRecepcion, kg, pct, type Recepcion } from '@/lib/recepciones';
import { TIPOS_MOVIMIENTO } from '@/lib/lotesProducidos';
import FormularioAccion from '@/componentes/FormularioAccion';
import { anularRecepcion, rechazarAditivo } from '../acciones';

export const dynamic = 'force-dynamic';

interface Mov { id: string; tipo: string; kg: number; motivo: string | null; creado_en: string; usuario: { nombre: string } | null }

/** Ficha de la recepción: datos, lote creado con su saldo, descuento comercial y anular con motivo. */
export default async function FichaRecepcion({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ nueva?: string }> }) {
  const [{ id }, { nueva }] = await Promise.all([params, searchParams]);
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('recepciones_planta')
      .select('*, proveedor:proveedores(codigo, nombre, zona), producto:productos(nombre), silo:silos(codigo, nombre), lote:lotes_producidos(codigo, saldo_kg, estado), registro:usuarios!recepciones_planta_registrado_por_fkey(nombre), anulo:usuarios!recepciones_planta_anulada_por_fkey(nombre)')
      .eq('id', id).maybeSingle(),
  ]);
  if (!data) notFound();
  const r = data as unknown as Recepcion & { registro: { nombre: string } | null; anulo: { nombre: string } | null };
  const { data: movs } = await supabase.from('movimientos_lote')
    .select('id, tipo, kg, motivo, creado_en, usuario:usuarios!movimientos_lote_registrado_por_fkey(nombre)')
    .eq('lote_id', r.lote_id).order('creado_en');
  const movimientos = (movs ?? []) as unknown as Mov[];
  const anulada = !!r.anulada_en;
  const usado = !anulada && Number(r.lote?.saldo_kg) !== Number(r.neto_kg);
  const aditivo = r.tipo === 'aditivo';
  const est = estadoRecepcion(r);
  const rechazado = est.texto === 'Rechazado';

  return (
    <section className="rp-pagina">
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas"><Link href="/produccion/recepciones">Producción › Recepciones</Link> › <span>{r.lote?.codigo}</span></p>
          <h1>Recepción {r.lote?.codigo} {(anulada || aditivo) && <span className={`rp-pildora ${est.clase}`}>{est.texto}</span>}</h1>
          <p className="rp-bajada">{r.producto?.nombre} · {r.proveedor?.nombre} · {formatoHora(r.fecha)}</p>
        </div>
        <div className="rp-acciones no-imprimir">
          {permisos.registraRecepciones && <Link className="boton secundario" href="/produccion/recepciones/nueva">+ Otra recepción</Link>}
        </div>
      </div>
      {nueva && !anulada && <div role="status" className="mensaje-ok">Recepción registrada: el lote {r.lote?.codigo} entró con {kg(r.neto_kg)}{aditivo ? ' en cuarentena. Registre su análisis para liberarlo.' : '.'}</div>}
      {anulada && <div className="mensaje-error">Anulada el {formatoHora(r.anulada_en)}{r.anulo ? ` por ${r.anulo.nombre}` : ''}: {r.motivo_anulacion}</div>}

      <div className="rp-dos">
        <div className="rp-principal">
          <section className="rp-tarjeta">
            <h2 className="rp-paso"><span className="rp-num verde">1</span><span><strong>Quién trajo</strong></span></h2>
            <dl className="ficha-datos">
              <div><dt>Proveedor</dt><dd>{r.proveedor?.codigo} · {r.proveedor?.nombre}{r.proveedor?.zona ? ` (${r.proveedor.zona})` : ''}</dd></div>
              <div><dt>Fecha y hora</dt><dd>{formatoHora(r.fecha)}</dd></div>
              <div><dt>Placa</dt><dd>{r.placa}</dd></div>
              <div><dt>Guía</dt><dd>{r.guia ?? '—'}</dd></div>
              <div><dt>Chofer</dt><dd>{r.chofer ?? '—'}</dd></div>
              <div><dt>Registró</dt><dd>{r.registro?.nombre ?? '—'}</dd></div>
            </dl>
          </section>
          <section className="rp-tarjeta">
            <h2 className="rp-paso"><span className="rp-num oro">2</span><span><strong>Pesos de báscula</strong></span></h2>
            <dl className="ficha-datos">
              <div><dt>Bruto</dt><dd>{kg(r.bruto_kg)}</dd></div>
              <div><dt>Tara</dt><dd>{kg(r.tara_kg)}</dd></div>
              <div><dt>Neto físico</dt><dd><strong>{kg(r.neto_kg)}</strong></dd></div>
            </dl>
          </section>
          <section className="rp-tarjeta">
            <h2 className="rp-paso"><span className="rp-num cafe">3</span><span><strong>Calidad y destino</strong></span></h2>
            <dl className="ficha-datos">
              <div><dt>Humedad</dt><dd>{pct(r.humedad_pct)}{r.descuento_humedad_pct != null
                ? <small className="ayuda-campo"> descuento {pct(r.descuento_humedad_pct)} (tabla del tipo)</small>
                : !aditivo && <small className="ayuda-campo"> base {pct(r.humedad_base)}</small>}</dd></div>
              <div><dt>Impurezas</dt><dd>{pct(r.impurezas_pct)}{r.descuento_impurezas_pct != null
                ? <small className="ayuda-campo"> descuento {pct(r.descuento_impurezas_pct)} (tabla del tipo)</small>
                : !aditivo && <small className="ayuda-campo"> base {pct(r.impurezas_base)}</small>}</dd></div>
              {!aditivo && <div><dt>Grano dañado</dt><dd>{pct(r.danado_pct)}</dd></div>}
              <div><dt>Silo</dt><dd>{r.silo?.codigo}{r.silo?.nombre ? ` · ${r.silo.nombre}` : ''}</dd></div>
              {r.observaciones && <div><dt>Observaciones</dt><dd>{r.observaciones}</dd></div>}
            </dl>
          </section>
          <section className="rp-tarjeta">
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
          </section>
        </div>

        <aside className="rp-lateral">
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
                    : est.texto === 'Liberado' ? 'Calidad lo liberó: ya se puede usar.' : 'Rechazado: devuélvalo al proveedor.'}</small>
                  <Link href={`/lotes/${r.lote_id}`} className="rp-resumen-enlace">Análisis y liberación ›</Link>
                </div>
              )
            ) : (
              <div className="rp-resumen-descuento">
                <div><span>Descuento comercial</span><strong>{kg(r.descuento_kg)}</strong></div>
                <small>Solo para liquidar al proveedor. No baja el saldo del lote.</small>
              </div>
            )}
          </div>
          {aditivo && !anulada && est.texto === 'Cuarentena' && permisos.controlaMateriaPrima && !usado && (
            <div className="rp-previas">
              <small>Rechazar el aditivo</small>
              <FormularioAccion accion={rechazarAditivo.bind(null, r.id, r.lote_id)} boton="Rechazar aditivo" claseBoton="boton secundario"
                confirmar="¿Rechazar este aditivo? El lote quedará «Rechazado» y no se podrá usar.">
                <label>Motivo <span className="obligatorio" aria-hidden="true">*</span>
                  <textarea name="motivo" required rows={2} maxLength={300} placeholder="Ej. humedad alta, olor a moho" /></label>
              </FormularioAccion>
            </div>
          )}
          {permisos.anulaRecepciones && !anulada && !rechazado && (
            <div className="rp-previas">
              <small>Anular la recepción</small>
              {usado ? (
                <p className="ayuda">El lote ya se usó: no se puede anular. Corríjalo con un ajuste.</p>
              ) : (
                <FormularioAccion accion={anularRecepcion.bind(null, r.id)} boton="Anular recepción" claseBoton="boton secundario"
                  confirmar="¿Anular esta recepción? El lote quedará en 0 y se guardará el motivo.">
                  <label>Motivo <span className="obligatorio" aria-hidden="true">*</span>
                    <textarea name="motivo" required rows={2} maxLength={300} placeholder="Ej. tara mal digitada" /></label>
                </FormularioAccion>
              )}
            </div>
          )}
        </aside>
      </div>
    </section>
  );
}
