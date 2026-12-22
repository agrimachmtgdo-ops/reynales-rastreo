import Link from 'next/link';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, hoyLaPaz, kilos, num } from '@/lib/erp';
import { fechaHoraBo } from '@/lib/fechas';
import { ACCIONES_PRECIO, type FichaObligacion } from '@/lib/recorridoCompras';
import { Chip, tonoEstado } from '../Controles';
import { Fila, NotaFirma, Segmentado } from '../Formulario';
import CampoFecha from '../CampoFecha';
import CifraViva from '../CifraViva';
import Confirmar from '../Confirmar';
import BotonEnviar from '../Envio';
import { fijarReferencia, proponerParte } from '../acciones';

const MONEDAS = [['BOB', 'Bolivianos'], ['USD', 'Dólares']] as const;
const separador = { borderTop: '1px solid var(--e-borde)', paddingTop: 16 };

/** F4 · Un lote puede tener precio para una parte de sus kilos mientras el resto sigue pendiente. */
export default function Partes({ o, numero, abierto, corrige, registra }: { o: FichaObligacion; numero: number; abierto: boolean; corrige: boolean; registra: boolean }) {
  const volver = `/erp/soya?lote=${o.id}`;
  const pendiente = num(o.pendiente_kg);
  const sinPrecio = o.pendiente_kg !== null;
  return (
    <>
      {o.origen_id ? <p className="ayuda" style={{ margin: 0 }}>Es una <Link href={`/erp/soya?lote=${o.origen_id}`}>parte de otro lote</Link>: sus camiones y descuentos están allí.</p> : null}
      {o.partes.length > 0 && (
        <div>
          <h3 style={{ margin: '0 0 4px', fontSize: 15 }}>Partes con precio</h3>
          <ul className="erp-lista-simple">{o.partes.map((p) => (
            <li key={p.id}><span><Link href={`/erp/soya?lote=${p.id}`}><strong>L-{p.numero}</strong></Link> · {kilos(num(p.kilos))}<span className="erp-secundario">{p.precio_t && p.moneda ? `${monto(num(p.precio_t), p.moneda)} por tonelada` : 'Precio rechazado'}{p.monto && p.moneda ? ` = ${monto(num(p.monto), p.moneda)}` : ''}</span></span>
              <Chip tono={p.rechazada ? 'error' : tonoEstado(p.estado)}>{p.rechazada ? 'Por corregir' : ESTADOS[p.estado] ?? p.estado}</Chip></li>
          ))}</ul>
        </div>
      )}
      {sinPrecio && (o.ref_precio_t || o.revisar_el) ? (
        <div className="erp-aviso">
          {o.ref_precio_t && o.ref_moneda ? <Fila k={`Estimado a ${monto(num(o.ref_precio_t), o.ref_moneda)} por tonelada`} v={monto(Math.round(pendiente * num(o.ref_precio_t) / 10) / 100, o.ref_moneda)} /> : null}
          <span className="erp-secundario">{[o.ref_fuente && `Fuente: ${o.ref_fuente}`, o.revisar_el && `Próxima revisión: ${fechaCorta(o.revisar_el)}`, 'No es deuda'].filter(Boolean).join(' · ')}</span>
        </div>
      ) : null}
      {registra && (abierto || corrige) && (
        <details style={separador} open={corrige}><summary>{corrige ? 'Corregir esta parte' : 'Registrar el precio de una parte'}</summary>
          <form action={proponerParte} className="erp-formulario" style={{ marginTop: 12 }}>
            <input type="hidden" name="lote" value={o.id} /><input type="hidden" name="volver" value={volver} />
            <div className="erp-rejilla">
              <label className="erp-campo">Kilos con precio<input name="kilos" required inputMode="decimal" defaultValue={corrige ? num(o.pendiente_kg).toLocaleString('es-BO') : undefined} /></label>
              <label className="erp-campo">Precio por tonelada<input name="precio" required inputMode="decimal" /></label>
              <Segmentado nombre="moneda" etiqueta="Moneda" opciones={MONEDAS} valor="BOB" />
              <label className="erp-campo ancho">Nota (opcional)<input name="nota" maxLength={300} /></label>
            </div>
            <label className="erp-casilla"><input type="checkbox" name="rau" value="si" /> Tengo la copia del RAU del productor</label>
            {corrige ? null : <div className="erp-resumen-fila"><span>Queda sin precio</span><CifraViva modo="campo" campo="kilos" negar base={pendiente} formato="kg" /></div>}
            <NotaFirma>Solo esta parte pasa a la aprobación del Gerente General. El resto del lote sigue abierto y recibe camiones.</NotaFirma>
            <div><Confirmar texto="Registrar precio de la parte" claseBoton="boton" titulo={`Registrar el precio de una parte del lote L-${numero}`} detalle="La deuda de esta parte nace cuando el Gerente General aprueba el precio." confirmar="Registrar precio" /></div>
          </form>
        </details>
      )}
      {registra && sinPrecio && (
        <details style={separador}><summary>Precio de referencia y próxima revisión</summary>
          <form action={fijarReferencia} className="erp-formulario" style={{ marginTop: 12 }}>
            <input type="hidden" name="lote" value={o.id} /><input type="hidden" name="volver" value={volver} />
            <div className="erp-rejilla">
              <label className="erp-campo">Precio de referencia por tonelada<input name="precio" inputMode="decimal" defaultValue={o.ref_precio_t ? num(o.ref_precio_t).toLocaleString('es-BO') : ''} /></label>
              <Segmentado nombre="moneda" etiqueta="Moneda" opciones={MONEDAS} valor={o.ref_moneda ?? 'BOB'} />
              <label className="erp-campo">Fuente<input name="fuente" maxLength={200} defaultValue={o.ref_fuente ?? ''} /></label>
              <CampoFecha nombre="revisar" etiqueta="Próxima revisión" valor={o.revisar_el && o.revisar_el >= hoyLaPaz() ? o.revisar_el : null} obligatorio={false} />
            </div>
            <NotaFirma>Es una estimación: no crea deuda ni entra en los saldos.</NotaFirma>
            <div><BotonEnviar texto="Guardar referencia" className="boton secundario" /></div>
          </form>
        </details>
      )}
      {o.historial.length > 0 && (
        <details style={separador}><summary>Historial del precio</summary>
          <ul className="erp-lista-simple" style={{ marginTop: 8 }}>{o.historial.map((h, i) => (
            <li key={i}><span><strong>{ACCIONES_PRECIO[h.accion]}</strong>{[h.kilos && kilos(num(h.kilos)), h.precio_t && h.moneda && `${monto(num(h.precio_t), h.moneda)} por tonelada`, h.monto && h.moneda && monto(num(h.monto), h.moneda)].filter(Boolean).map((x) => ` · ${String(x)}`)}
              <span className="erp-secundario">{[fechaHoraBo(h.en), h.quien, h.detalle].filter(Boolean).join(' · ')}</span></span></li>
          ))}</ul>
        </details>
      )}
    </>
  );
}
