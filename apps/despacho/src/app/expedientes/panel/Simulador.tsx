'use client';
import { useState } from 'react';
import { nombrePais } from '@/lib/paises';
import { porQue, tipoDocumento } from '@/lib/gd/textos';
import { simularRequisitos, type Pedido } from '../acciones';
import { CamposCondicion, type Opcion } from './CamposRegla';

/** Muestra qué documentos pediría una operación con las reglas guardadas, y por qué. No crea nada. */
export default function Simulador({ clientes, productos }: { clientes: Opcion[]; productos: Opcion[] }) {
  const [mercado, setMercado] = useState('exportacion'); const [r, setR] = useState<{ filas?: Pedido[]; error?: string } | null>(null); const [leyendo, setLeyendo] = useState(false);
  return (
    <form onSubmit={async (e) => { e.preventDefault(); const d = new FormData(e.currentTarget); setLeyendo(true); setR(await simularRequisitos(Object.fromEntries([...d].map(([k, v]) => [k, String(v)]))).catch(() => ({ error: 'No se pudo revisar. Intente de nuevo.' }))); setLeyendo(false); }}>
      <div className="erp-rejilla tres"><CamposCondicion clientes={clientes} productos={productos} mercado={mercado} alCambiar={setMercado} /></div>
      <button className="boton secundario" disabled={leyendo}>{leyendo ? 'Revisando…' : 'Ver qué se pediría'}</button>
      {r?.error ? <div className="mensaje-error" role="alert">{r.error}</div> : null}
      {r?.filas ? <ul className="gd-lista" aria-live="polite">{r.filas.map((x) => <li key={x.tipo}><span className="gd-texto"><strong>{tipoDocumento(x.tipo)}</strong>{porQue({ ...x, motivo: null }, nombrePais).map((y) => <span key={y}><br /><small>{y}</small></span>)}</span><small>{x.obligatorio && !x.momento ? 'Obligatorio' : x.momento ? 'Según el recorrido' : 'Si corresponde'}</small></li>)}</ul> : null}
    </form>);
}
