import { formatoHora } from '@/lib/tipos';
import { REGLAS, evaluarComposicion, fueraDeCalibre, pct, type ClaseTamano, type Composicion } from '@/lib/composicion';
import { reclasificarLote } from '@/app/(panel)/lotes/acciones';
import FormularioAccion from './FormularioAccion';

export interface ClaseHermana { id: string; nombre: string; clase: ClaseTamano }

/**
 * Fase 2b de la ficha técnica: composición por tamaño del lote (diseño «Ficha del lote - v4»).
 * Barra C-1 / C-2 / C-3 / fuera de calibre, reglas de cada presentación y, si la muestra no
 * corresponde a la clase registrada, el aviso con «Reclasificar».
 */
export default function ComposicionLote({
  loteId, estado, composicion, clase, nombreProducto, hermanas, cargado, puedeRegistrar,
}: {
  loteId: string;
  estado: string;
  composicion: (Composicion & { creado_en: string }) | null;
  /** Clase registrada del lote (null: el producto no tiene clase, p. ej. el producto base). */
  clase: ClaseTamano | null;
  nombreProducto: string;
  /** Clases de la misma familia a las que se puede pasar el lote. */
  hermanas: ClaseHermana[];
  /** El lote ya cargó algún camión: no se reclasifica. */
  cargado: boolean;
  puedeRegistrar: boolean;
}) {
  const ev = composicion ? evaluarComposicion(composicion, clase) : null;
  const destino = ev?.sugerida && ev.sugerida !== clase ? hermanas.find((h) => h.clase === ev.sugerida) ?? null : null;
  const puedeReclasificar = puedeRegistrar && estado !== 'liberado' && !cargado && hermanas.length > 0;
  const tono = !ev ? 'dorado' : ev.cumple === false ? 'dorado' : 'verde';

  return (
    <section id="composicion" className={`seccion-calidad seccion-lote borde-${tono}`} aria-label="Composición por tamaño">
      <div className="cabeza-seccion-lote">
        <div>
          <h3>Composición por tamaño</h3>
          <p className="detalle">
            {composicion ? <>Control en planta del {formatoHora(composicion.creado_en)} · define la presentación del lote</>
              : <>Se anota en el control en planta: % de grano C-1, C-2 y C-3.</>}
          </p>
        </div>
        {!ev ? <span className="etiqueta-estado alerta">Pendiente</span>
          : ev.cumple === false ? <span className="etiqueta-estado alerta">No corresponde a {clase}</span>
          : ev.cumple ? <span className="etiqueta-estado ok">Cumple {clase}</span>
          : ev.sugerida ? <span className="etiqueta-estado ok">Corresponde a {ev.sugerida}</span>
          : <span className="etiqueta-estado gris">Sin clase</span>}
      </div>

      {composicion && ev && (
        <>
          <div className="barra-composicion" role="img"
            aria-label={`C-1 ${pct(composicion.c1)}, C-2 ${pct(composicion.c2)}, C-3 ${pct(composicion.c3)}, fuera de calibre ${pct(fueraDeCalibre(composicion))}`}>
            <span className="tam-c1" style={{ width: `${composicion.c1}%` }} />
            <span className="tam-c2" style={{ width: `${composicion.c2}%` }} />
            <span className="tam-c3" style={{ width: `${composicion.c3}%` }} />
            <span className="tam-fuera" style={{ width: `${fueraDeCalibre(composicion)}%` }} />
          </div>
          <div className="cifras-composicion">
            <div><span className="punto-tam tam-c1" />C-1<strong>{pct(composicion.c1)}</strong></div>
            <div><span className="punto-tam tam-c2" />C-2<strong>{pct(composicion.c2)}</strong></div>
            <div><span className="punto-tam tam-c3" />C-3<strong>{pct(composicion.c3)}</strong></div>
            <div><span className="punto-tam tam-fuera" />Fuera de calibre<strong>{pct(fueraDeCalibre(composicion))}</strong></div>
          </div>

          {ev.cumple === false && (
            <p className="aviso-composicion" role="alert">
              Registrado como {clase}, {ev.sugerida ? <>pero la muestra cumple <strong>{ev.sugerida}</strong>.</> : 'pero la muestra no cumple ninguna presentación.'}
              {' '}Para liberarlo {destino ? 'reclasifíquelo o escriba' : 'escriba'} el motivo.
            </p>
          )}

          <ul className="reglas-composicion">
            {REGLAS.map((r) => {
              const si = ev.clases.includes(r.clase);
              return (
                <li key={r.clase} className={`${si ? 'cumple' : ''}${r.clase === clase ? ' registrada' : ''}`}>
                  <strong>{r.clase}</strong>
                  <span className="detalle">{r.texto}</span>
                  <span className={`etiqueta-estado ${si ? 'ok' : 'gris'}`}>{si ? '✓ Cumple' : 'No cumple'}</span>
                </li>
              );
            })}
          </ul>
        </>
      )}

      {composicion && puedeReclasificar && (
        <details className="registro-calidad" open={Boolean(destino)}>
          <summary>{destino ? `Reclasificar a ${destino.clase}` : 'Reclasificar el lote'}</summary>
          <FormularioAccion accion={reclasificarLote.bind(null, loteId, false)} boton="Reclasificar" cancelar clase="form-ajuste">
            <label>Pasa a
              <select name="producto_id" required defaultValue={destino?.id ?? ''}>
                <option value="" disabled>Seleccione…</option>
                {hermanas.map((h) => (
                  <option key={h.id} value={h.id}>{h.nombre}{ev?.clases.includes(h.clase) ? ' · cumple' : ''}</option>
                ))}
              </select>
            </label>
            <label>Motivo <input name="motivo" maxLength={300} placeholder="Opcional. Ej. Composición del control del 04/12" /></label>
            <p className="ayuda">El lote conserva su número ({nombreProducto} pasa a la clase elegida) y el cambio queda en el historial.</p>
          </FormularioAccion>
        </details>
      )}
      {composicion && puedeRegistrar && estado !== 'liberado' && cargado && (
        <p className="detalle">Este lote ya cargó algún camión: no se puede reclasificar.</p>
      )}
    </section>
  );
}
