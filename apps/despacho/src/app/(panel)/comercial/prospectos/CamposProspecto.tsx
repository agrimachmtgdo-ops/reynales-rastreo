import { INCOTERMS, ORIGENES, PAISES, TEMPERATURAS, type Prospecto } from '@/lib/prospectos';

type Opcion = { id: string; nombre: string };

/** Campos del prospecto (diseño «W3 - ficha del prospecto», tarjeta «Datos del prospecto»). */
export default function CamposProspecto({ p, productos, lugares, conContacto = false }: {
  p?: Partial<Prospecto>; productos: Opcion[]; lugares: Opcion[]; conContacto?: boolean;
}) {
  const pais = p?.pais ?? '';
  return (
    <div className="pros-campos">
      <div className="pros-renglon">
        <label className="ancho">Empresa<input name="empresa" maxLength={120} defaultValue={p?.empresa ?? ''} required={conContacto} /></label>
        <label>RUC / NIT<input name="nit" maxLength={30} defaultValue={p?.nit ?? ''} /></label>
      </div>
      <div className="pros-renglon">
        <label>País
          <select name="pais" defaultValue={pais}>
            <option value="">Sin definir</option>
            {(PAISES.includes(pais) || !pais ? PAISES : [pais, ...PAISES]).map((x) => <option key={x} value={x}>{x}</option>)}
          </select>
        </label>
        <label className="ancho">Ciudad<input name="ciudad" maxLength={60} defaultValue={p?.ciudad ?? ''} /></label>
        <label>Origen
          <select name="origen" defaultValue={p?.origen ?? 'otro'}>
            {ORIGENES.map((o) => <option key={o.id} value={o.id}>{o.nombre}</option>)}
          </select>
        </label>
      </div>
      <div className="pros-renglon">
        <label className="ancho">Producto de interés
          <select name="producto_id" defaultValue={p?.producto_id ?? ''}>
            <option value="">Sin definir</option>
            {productos.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
          </select>
        </label>
        <label>Camiones al mes<input name="camiones_mes" inputMode="decimal" defaultValue={p?.camiones_mes != null ? String(p.camiones_mes).replace('.', ',') : ''} /></label>
      </div>
      <div className="pros-renglon">
        <label>Incoterm
          <select name="incoterm" defaultValue={p?.incoterm ?? ''}>
            <option value="">Sin definir</option>
            {INCOTERMS.map((x) => <option key={x} value={x}>{x}</option>)}
          </select>
        </label>
        <label className="ancho">Lugar de entrega
          <select name="lugar_id" defaultValue={p?.lugar_id ?? ''}>
            <option value="">Sin definir</option>
            {lugares.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
          </select>
        </label>
      </div>
      <fieldset className="pros-temperatura">
        <legend>Temperatura</legend>
        {TEMPERATURAS.map((t) => (
          <label key={t.id}><input type="radio" name="temperatura" value={t.id} defaultChecked={(p?.temperatura ?? 'por_aclarar') === t.id} /> {t.nombre}</label>
        ))}
      </fieldset>
      {conContacto && (
        <div className="pros-renglon">
          <label className="ancho">Contacto principal<input name="contacto_nombre" maxLength={80} placeholder="Nombre y apellido" /></label>
          <label className="ancho">Teléfono o WhatsApp<input name="contacto_telefono" inputMode="tel" maxLength={25} placeholder="+51 987 654 321" /></label>
        </div>
      )}
      <label>Nota<textarea name="nota" rows={3} maxLength={1000} defaultValue={p?.nota ?? ''} placeholder="A quién compra hoy, quién decide, qué necesita…" /></label>
    </div>
  );
}
