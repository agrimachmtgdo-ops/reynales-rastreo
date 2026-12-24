'use client';
import { useState } from 'react';
import { CLASE } from '@/lib/gd/catalogo/productos';
import { PARAMETRO } from '@/lib/gd/textos';

/** Los campos cambian con lo que se propone. La base vuelve a comprobar que no falte ninguno. */
export default function CamposParametro({ productos }: { productos: { id: string; nombre: string }[] }) {
  const [tipo, setTipo] = useState('unidad'); const [unidad, setUnidad] = useState('quintal'); const producto = tipo !== 'clase' && tipo !== 'diferencia'; const suyo = tipo !== 'unidad' || unidad === 'litro';
  return (
    <div className="erp-rejilla">
      <label className="erp-campo ancho">Qué se define<select name="tipo" value={tipo} onChange={(e) => setTipo(e.target.value)}>{Object.entries(PARAMETRO).map(([k, x]) => <option key={k} value={k}>{x}</option>)}</select></label>
      {tipo === 'unidad' ? <label className="erp-campo">Unidad<select name="texto" value={unidad} onChange={(e) => setUnidad(e.target.value)}><option value="quintal">Quintal</option><option value="bolsa">Bolsa</option><option value="big_bag">Big bag</option><option value="litro">Litro</option></select></label> : null}
      {tipo === 'clase' ? <><label className="erp-campo ancho">Nombre, como sale en la factura<input name="texto" required maxLength={300} /></label><label className="erp-campo">Qué es<select name="clase" required defaultValue=""><option value="" disabled>Elija</option>{Object.entries(CLASE).filter(([k]) => k !== 'sin_clasificar').map(([k, x]) => <option key={k} value={k}>{x}</option>)}</select></label></> : null}
      {tipo === 'unidades' ? <label className="erp-campo ancho">Unidades en que se factura, separadas por coma<input name="texto" required maxLength={300} placeholder="Tonelada, Kilogramo" /></label> : null}
      {producto ? <label className="erp-campo doble">Producto<select name="producto_id" required={suyo} defaultValue=""><option value="">{suyo ? 'Elija' : 'Todos los productos'}</option>{productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label> : null}
      {tipo === 'unidad' || tipo === 'diferencia' ? <label className="erp-campo">{tipo === 'diferencia' ? 'Diferencia que se tolera, en %' : `Kilos por ${unidad.replace('_', ' ')}`}<input name="valor" required inputMode="decimal" maxLength={20} /></label> : null}
      {tipo === 'precio' || tipo === 'cantidad' ? <>
        <label className="erp-campo">Mercado<select name="mercado" defaultValue=""><option value="">Los dos</option><option value="nacional">Nacional</option><option value="exportacion">Exportación</option></select></label>
        {tipo === 'precio' ? <label className="erp-campo">Moneda<select name="moneda" defaultValue="BOB"><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label> : null}
        <label className="erp-campo">{tipo === 'precio' ? 'Precio mínimo por tonelada' : 'Toneladas, mínimo'}<input name="minimo" inputMode="decimal" maxLength={20} /></label><label className="erp-campo">{tipo === 'precio' ? 'Precio máximo por tonelada' : 'Toneladas, máximo'}<input name="maximo" inputMode="decimal" maxLength={20} /></label></> : null}
      <label className="erp-campo">Rige desde<input type="date" name="desde" required /></label>
      <label className="erp-campo ancho">Documento que lo respalda<input name="respaldo" required minLength={5} maxLength={300} /></label>
    </div>);
}
