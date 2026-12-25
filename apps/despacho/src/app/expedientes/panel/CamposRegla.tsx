'use client';
import { useState } from 'react';
import { nombrePais, PAISES_FRECUENTES } from '@/lib/paises';
import { AREA, MODALIDAD, modalidadesDe, tipoDocumento, TIPOS_REGLA } from '@/lib/gd/textos';

export interface Opcion { id: string; nombre: string }
export type Regla = { id: string; mercado: string; pais: string | null; cliente_id: string | null; producto_id: string | null; modalidad: string | null; tipo: string; area: string; obligatorio: boolean; exime: boolean; motivo: string | null; orden: number };

/** Condiciones de una operación. Vacío vale para todos. */
export function CamposCondicion({ clientes, productos, mercado, alCambiar }: { clientes: Opcion[]; productos: Opcion[]; mercado: string; alCambiar: (m: string) => void }) {
  return (<>
    <label className="erp-campo">Operación<select name="mercado" value={mercado} onChange={(e) => alCambiar(e.target.value)}><option value="exportacion">Exportación</option><option value="nacional">Nacional</option></select></label>
    {mercado === 'exportacion' ? <label className="erp-campo">Destino<select name="pais" defaultValue=""><option value="">Todos</option>{PAISES_FRECUENTES.filter((c) => c !== 'BO').map((c) => <option key={c} value={c}>{nombrePais(c)}</option>)}</select></label> : null}
    <label className="erp-campo">Cliente<select name="cliente_id" defaultValue=""><option value="">Todos</option>{clientes.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}</select></label>
    <label className="erp-campo">Producto<select name="producto_id" defaultValue=""><option value="">Todos</option>{productos.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}</select></label>
    <label className="erp-campo">Modalidad<select key={mercado} name="modalidad" defaultValue=""><option value="">Todas</option>{modalidadesDe(mercado).map((x) => <option key={x} value={x}>{MODALIDAD[x]}</option>)}</select></label>
  </>);
}
export default function CamposRegla({ r, clientes, productos, condicion }: { r?: Regla; clientes: Opcion[]; productos: Opcion[]; condicion?: string }) {
  const [mercado, setMercado] = useState(r?.mercado ?? 'exportacion');
  const [pide, setPide] = useState(r?.exime ? 'exime' : r && !r.obligatorio ? 'opcional' : 'obligatorio');
  const baja = pide === 'exime' || (!!r?.obligatorio && pide !== 'obligatorio');
  return (
    <div className="erp-rejilla tres">
      {r ? <>{(['mercado', 'pais', 'cliente_id', 'producto_id', 'modalidad', 'tipo'] as const).map((k) => <input key={k} type="hidden" name={k} value={r[k] ?? ''} />)}<p className="erp-campo ancho">{r.mercado === 'nacional' ? 'Venta nacional' : 'Exportación'}{condicion ? `: ${condicion}` : ''}</p></> : <>
        <CamposCondicion clientes={clientes} productos={productos} mercado={mercado} alCambiar={setMercado} />
        <label className="erp-campo">Documento<select name="tipo" required defaultValue=""><option value="" disabled>Elija</option>{TIPOS_REGLA.map((t) => <option key={t} value={t}>{tipoDocumento(t)}</option>)}</select></label></>}
      <label className="erp-campo">Le toca a<select name="area" defaultValue={r?.area ?? 'comercio_exterior'}>{Object.entries(AREA).map(([k, x]) => <option key={k} value={k}>{x}</option>)}</select></label>
      <label className="erp-campo">Se pide<select name="pide" value={pide} onChange={(e) => setPide(e.target.value)}><option value="obligatorio">Obligatorio</option><option value="opcional">Si corresponde</option><option value="exime">Eximir de lo general</option><option value="no">Quitar esta regla</option></select></label>
      {baja || r?.motivo ? <label className="erp-campo ancho">Motivo<input name="motivo" required={baja} minLength={5} maxLength={300} defaultValue={r?.motivo ?? ''} /></label> : null}
      {pide === 'exime' ? <p className="erp-campo ancho">Levanta solo reglas que no nombren nada más que esta. Si el destino también lo exige, la exención debe nombrar el destino.</p> : null}
    </div>);
}
