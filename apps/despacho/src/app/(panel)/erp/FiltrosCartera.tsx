'use client';
import { useRef } from 'react';

/** Filtros de una cartera: quedan en la dirección, así se conservan al abrir una ficha, registrar y volver. */
export default function FiltrosCartera({ accion, valores, buscar, estados, origenes }: {
  accion: string; valores: { q?: string; moneda?: string; estado?: string; origen?: string }; buscar: string; estados: [string, string][]; origenes?: string[];
}) {
  const form = useRef<HTMLFormElement>(null);
  const enviar = () => form.current?.requestSubmit();
  return (
    <form ref={form} action={accion} className="erp-filtros-cartera" role="search" key={JSON.stringify(valores)}>
      <input type="search" name="q" defaultValue={valores.q ?? ''} placeholder={buscar} aria-label={buscar} />
      {origenes && origenes.length > 0 && (
        <label>Origen<select name="origen" defaultValue={valores.origen ?? ''} onChange={enviar}><option value="">Todos</option>{origenes.map((o) => <option key={o}>{o}</option>)}</select></label>
      )}
      <label>Moneda<select name="moneda" defaultValue={valores.moneda ?? ''} onChange={enviar}><option value="">Todas</option><option value="USD">Dólares</option><option value="BOB">Bolivianos</option></select></label>
      <label>Estado<select name="estado" defaultValue={valores.estado ?? ''} onChange={enviar}>{estados.map(([v, t]) => <option key={v} value={v}>{t}</option>)}</select></label>
      <button className="boton secundario boton-chico">Buscar</button>
    </form>
  );
}
