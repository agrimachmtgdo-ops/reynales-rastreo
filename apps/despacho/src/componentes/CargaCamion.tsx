import { fechaBo } from '@/lib/fechas';
import CamposBalanza from './CamposBalanza';
import FormularioAccion from './FormularioAccion';
import SelectorProducto from './SelectorProducto';
import { Req } from './Obligatorio';
import type { Producto } from '@/lib/productos';
import {
  cantidadLote, compararLotesBalanza, formatoKg, nombrePresentacion, PRESENTACIONES, presentacionSugerida, salioSinLotes,
  type LoteCamion,
} from '@/lib/lotes';
import { cargarInventario, guardarLote, quitarLote, registrarBalanza } from '@/app/(panel)/misiones/acciones';
import AvisoContado from './AvisoContado';
import type { ContadoRechazado } from '@/lib/contadoImpago';
import AvisoLotes from './AvisoLotes';
import type { LotePorCargar } from '@/lib/calidadSalidas';
import CargarDesdeInventario, { type LoteDisponible } from './CargarDesdeInventario';

interface CamionCarga {
  id: string;
  etapa: string;
  tramo?: number;
  toneladas_cargadas: number | null;
  kg_lotes?: number | null;
  ticket_balanza?: string | null;
  peso_bruto_kg?: number | null;
  tara_kg?: number | null;
}

/**
 * «Carga del camión» (tramo 1): ticket de balanza y lotes de producción que lleva.
 * Solo administrador y logística ven los formularios; los demás perfiles ven los datos.
 */
export default function CargaCamion({
  camion, misionId, lotes, productos, productoMision, puedeEditar, tolerancia, abierto = false, inventario,
}: {
  camion: CamionCarga;
  misionId: string;
  lotes: LoteCamion[];
  productos: Producto[];
  productoMision: string | null;
  puedeEditar: boolean;
  tolerancia: number;
  /** Abre el bloque (pantalla de almacén). */
  abierto?: boolean;
  /** B3: lotes con saldo para cargar desde el inventario. */
  inventario?: { lotes: LoteDisponible[]; bloqueo: boolean; hoy: string; delPedido?: string[]; calidad?: LotePorCargar[] | null; ultimos?: Record<string, number> | null; contado?: ContadoRechazado };
}) {
  const comparacion = compararLotesBalanza(camion.kg_lotes, camion.toneladas_cargadas, tolerancia);
  const sinLotes = salioSinLotes(camion);
  /** Hay pesaje real: ticket o peso bruto. Sin eso, toneladas_cargadas es lo previsto al armar la misión. */
  const pesado = Boolean(camion.ticket_balanza || camion.peso_bruto_kg);
  const salioSinPesar = !pesado && camion.etapa !== 'programado' && camion.etapa !== 'cancelado' && (camion.tramo ?? 1) === 1;
  /** Lo previsto al armar la misión (antes de pesar) o, al corregir, lo ya registrado: sirve para avisar diferencias grandes. */
  const previsto = camion.toneladas_cargadas != null ? Number(camion.toneladas_cargadas) : null;
  const productoBase = productos.find((p) => p.id === productoMision) ?? null;
  const sugerida = presentacionSugerida(productoBase?.presentacion) ?? 'saco_50';
  const resumen = [
    lotes.length === 0 ? 'sin lotes' : lotes.length === 1 ? '1 lote' : `${lotes.length} lotes`,
    camion.ticket_balanza ? `ticket ${camion.ticket_balanza}` : null,
  ].filter(Boolean).join(' · ');

  return (
    <details id={`carga-${camion.id}`} className="carga-camion agregar" open={abierto || salioSinPesar || (comparacion?.fuera ?? false)}>
      <summary>
        Carga del camión: <strong>{resumen}</strong>
        {sinLotes && <span className="etiqueta sin-peso">Sin lotes</span>}
        {comparacion?.fuera && <span className="etiqueta sin-peso">Lotes ≠ balanza</span>}
      </summary>

      {sinLotes && (
        <p className="alerta" role="alert">
          <strong>Salió sin lotes registrados.</strong> Anote los lotes que lleva para poder rastrearlos ante un reclamo.
        </p>
      )}

      <h5>Lotes</h5>
      {lotes.length === 0 ? (
        <p className="nota-estimado">Aún no hay lotes registrados en este camión.</p>
      ) : (
        <div className="tabla-desplazable"><table className="tabla-lotes">
          <thead>
            <tr><th>Lote</th><th>Producto</th><th>Producción</th><th>Cantidad</th>{puedeEditar && <th><span className="solo-lector">Acciones</span></th>}</tr>
          </thead>
          <tbody>
            {lotes.map((l) => (
              <tr key={l.id}>
                <td data-etiqueta="Lote"><strong>{l.lote}</strong>{l.lote_producido_id && <div className="detalle">Del inventario</div>}</td>
                <td data-etiqueta="Producto">{l.producto?.nombre ?? '—'} · {nombrePresentacion(l.presentacion)}</td>
                <td data-etiqueta="Producción">{fechaBo(l.fecha_produccion)}</td>
                <td data-etiqueta="Cantidad">{cantidadLote(l)}</td>
                {puedeEditar && (
                  <td>
                    <FormularioAccion accion={quitarLote.bind(null, l.id, misionId)} boton="Quitar" claseBoton="boton boton-chico secundario" confirmar={{ titulo: `¿Quitar el lote ${l.lote} de este camión?`, texto: 'El lote deja de figurar en la carga del camión y en sus documentos. Puede volver a agregarlo después.', accion: 'Sí, quitar' }}>
                      <></>
                    </FormularioAccion>
                  </td>
                )}
              </tr>
            ))}
          </tbody>
          <tfoot>
            <tr>
              <td colSpan={3}>Total de lotes</td>
              <td colSpan={puedeEditar ? 2 : 1}>
                <strong>{formatoKg(Number(camion.kg_lotes ?? 0))}</strong>
                {comparacion && (
                  <span className={comparacion.fuera ? 'alerta' : 'coincide-balanza'}>
                    {' '}({comparacion.difKg >= 0 ? '+' : '−'}{formatoKg(Math.abs(comparacion.difKg))} frente a la balanza, {comparacion.pct.toFixed(1)} %
                    {comparacion.fuera ? `: supera el ${tolerancia.toLocaleString('es-BO')} % permitido` : ''})
                  </span>
                )}
              </td>
            </tr>
          </tfoot>
        </table></div>
      )}

      {inventario?.calidad && <AvisoLotes titulo={inventario.calidad.some((l) => l.cargado && l.impide) ? 'Ya cargado sin liberar por Calidad: así no puede salir' : 'Ya cargado sin liberar por Calidad: consulte antes de dar salida'} objeciones={inventario.calidad.filter((l) => l.cargado)} excepcion={`/existencias/excepciones?camion=${camion.id}`} />}
      <AvisoContado venta={inventario?.contado} />
      {puedeEditar && inventario && camion.etapa !== 'cancelado' && (
        <details className="agregar agregar-carga no-imprimir" open={lotes.length === 0 && camion.etapa === 'programado'}>
          <summary>Cargar lote del inventario</summary>
          <CargarDesdeInventario lotes={inventario.lotes} delPedido={inventario.delPedido ?? []} bloqueo={inventario.bloqueo} calidad={inventario.calidad} excepcion={`/existencias/excepciones?camion=${camion.id}`} hoy={inventario.hoy} ultimos={inventario.ultimos ?? null}
            cargar={cargarInventario.bind(null, camion.id, misionId)} />
        </details>
      )}
      {puedeEditar && camion.etapa !== 'cancelado' && (
        <details className="agregar agregar-carga no-imprimir" open={!inventario && lotes.length === 0 && camion.etapa === 'programado'}>
          <summary>{inventario ? 'Anotar un lote a mano (no está en el inventario)' : 'Agregar lote'}</summary>
          <FormularioAccion accion={guardarLote.bind(null, camion.id, misionId, null)} boton="Agregar lote" cancelar>
            <div className="rejilla">
              <SelectorProducto productos={productos} actualId={productoMision} obligatorio />
              <label><span className="etiqueta-campo">N.º de lote <Req /></span>
                <input name="lote" required maxLength={40} autoComplete="off" placeholder="Ej. L-2611A" pattern="[A-Za-z0-9./\- ]{1,40}" />
              </label>
              <label><span className="etiqueta-campo">Fecha de producción</span>
                <input name="fecha_produccion" type="date" />
              </label>
              <label><span className="etiqueta-campo">Presentación <Req /></span>
                <select name="presentacion" required defaultValue={sugerida}>
                  {PRESENTACIONES.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
                </select>
              </label>
              <label><span className="etiqueta-campo">Sacos o big bags</span>
                <input name="unidades" inputMode="numeric" placeholder="Ej. 580" />
                <span className="ayuda-campo">Los kg se calculan con el peso de cada unidad.</span>
              </label>
              <label><span className="etiqueta-campo">Kg (solo granel)</span>
                <input name="kg" inputMode="decimal" placeholder="Ej. 12.500" />
              </label>
            </div>
          </FormularioAccion>
        </details>
      )}

      <h5>Balanza</h5>
      {pesado ? (
        <p>
          {camion.peso_bruto_kg != null && camion.tara_kg != null
            ? <>Bruto <strong>{formatoKg(Number(camion.peso_bruto_kg))}</strong> − tara <strong>{formatoKg(Number(camion.tara_kg))}</strong> = neto </>
            : 'Neto '}
          <strong>{camion.toneladas_cargadas != null ? `${Number(camion.toneladas_cargadas).toLocaleString('es-BO', { maximumFractionDigits: 2 })} t` : 'sin registrar'}</strong>
          {camion.ticket_balanza && <> · ticket <strong>{camion.ticket_balanza}</strong></>}
        </p>
      ) : (
        <p className="nota-estimado">
          Aún sin pesar{camion.toneladas_cargadas != null && <> · previsto <strong>{Number(camion.toneladas_cargadas).toLocaleString('es-BO', { maximumFractionDigits: 2 })} t</strong></>}.
        </p>
      )}
      {puedeEditar && camion.etapa !== 'cancelado' && (
        <details className="agregar agregar-carga no-imprimir" open={salioSinPesar || undefined}>
          <summary>{pesado ? 'Corregir balanza' : 'Registrar balanza'}</summary>
          <FormularioAccion accion={registrarBalanza.bind(null, camion.id, misionId)} boton={pesado ? 'Guardar corrección' : 'Guardar balanza'} cancelar clase="form-balanza">
            <CamposBalanza
              ticket={camion.ticket_balanza ?? null}
              bruto={camion.peso_bruto_kg != null ? Number(camion.peso_bruto_kg) : null}
              tara={camion.tara_kg != null ? Number(camion.tara_kg) : null}
              neto={pesado && camion.peso_bruto_kg == null && camion.toneladas_cargadas != null ? Number(camion.toneladas_cargadas) : null}
              previsto={previsto}
            />
          </FormularioAccion>
        </details>
      )}
    </details>
  );
}
