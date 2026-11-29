import { NOVEDAD, textoCantidad, type Novedad } from '@/lib/entrega';
import { nombrePresentacion } from '@/lib/lotes';
import { diferenciaPct, type Conteo, type LoteCamionTransbordo, type Recepcion } from '@/lib/transbordo';

const hora = (iso: string) =>
  new Date(iso).toLocaleString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' });
const miles = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 1 });

function Fotos({ enlaces, texto }: { enlaces?: (string | null)[]; texto: string }) {
  if (!enlaces?.some(Boolean)) return null;
  return (
    <div className="fotos-enlaces">
      {enlaces.map((url, n) => url && (
        <a key={n} href={url} target="_blank" rel="noreferrer">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src={url} alt={`${texto} ${n + 1}`} loading="lazy" />
        </a>
      ))}
    </div>
  );
}

/** Lo que el operador recibió de este camión en el transbordo (tramo intermedio). */
export function RecepcionTransbordo({ recepcion, tolerancia }: { recepcion: Recepcion | null; tolerancia: number }) {
  if (!recepcion) {
    return <p className="nota-estimado">Recibido en el transbordo sin conteo del operador.</p>;
  }
  const r = recepcion;
  const dif = diferenciaPct(r.kg_recibidos, r.kg_esperados);
  const fuera = dif != null && Math.abs(dif) > tolerancia;
  const conNovedad = fuera || r.novedad !== 'sin_novedad';
  return (
    <details className={`carga-camion agregar prueba-entrega${conNovedad ? ' con-novedad' : ''}`} open={conNovedad}>
      <summary>
        Recepción en el transbordo: <strong>{conNovedad ? `con novedad (${NOVEDAD[r.novedad as Novedad] ?? r.novedad})` : 'conforme'}</strong>
      </summary>
      <ul className="datos-camion">
        <li>Recibido: <strong>{textoCantidad(r.presentacion, r.unidades, Number(r.kg_recibidos))}</strong>
          {r.kg_esperados != null && <> de {miles(Number(r.kg_esperados))} kg que salieron</>}
          {dif != null && Math.abs(dif) > 0.001 && (
            <> · <strong className={fuera ? 'texto-alerta' : undefined}>{dif > 0 ? '+' : ''}{miles(Number(r.kg_recibidos) - Number(r.kg_esperados))} kg ({dif.toFixed(1)} %)</strong></>
          )}
        </li>
        {r.nota && <li>Detalle: {r.nota}</li>}
        <li>{r.operador ?? 'Operador'} (transbordo) · {hora(r.registrada_en)}</li>
      </ul>
      <Fotos enlaces={r.enlaces} texto="Foto de la recepción" />
    </details>
  );
}

/** Lo que el operador cargó en este camión en el transbordo, con sus lotes. */
export function ConteoTransbordo({ conteo, lotes }: { conteo: Conteo | null; lotes: LoteCamionTransbordo[] }) {
  if (!conteo) {
    return <p className="nota-estimado">El operador todavía no contó la carga de este camión: se usan las toneladas declaradas.</p>;
  }
  return (
    <details className="carga-camion agregar">
      <summary>
        Conteo en el transbordo: <strong>{textoCantidad(conteo.presentacion, conteo.unidades, Number(conteo.kg))}</strong>
        {lotes.length > 0 && <> · {lotes.length === 1 ? '1 lote' : `${lotes.length} lotes`}</>}
      </summary>
      {lotes.length > 0 ? (
        <ul className="datos-camion">
          {lotes.map((l) => (
            <li key={`${l.producto_id}-${l.lote}`}>
              Lote <strong>{l.lote}</strong> · {l.producto} · {l.presentacion === 'granel' ? `${miles(Number(l.kg))} kg` : `${miles(l.unidades ?? 0)} (${nombrePresentacion(l.presentacion).toLowerCase()})`}
            </li>
          ))}
        </ul>
      ) : <p className="nota-estimado">Sin lotes: el camión de fábrica no tenía lotes registrados.</p>}
      <p className="ayuda">{conteo.operador ?? 'Operador'} (transbordo) · {hora(conteo.actualizado_en)}</p>
      <Fotos enlaces={conteo.enlaces} texto="Foto del conteo" />
    </details>
  );
}
