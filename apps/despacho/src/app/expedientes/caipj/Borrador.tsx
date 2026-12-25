'use client';
import { useState } from 'react';
import { llenarFormulario, type VentaFormulario } from '@/lib/gd/caipj/formulario';

/** CAIPJ-03. Llena la plantilla en este navegador: ni la plantilla ni el resultado se suben. Siempre es un borrador. */
export default function Borrador({ gestion, mes, quincena, ventas, sinValidar }: { gestion: number; mes: number; quincena: 1 | 2; ventas: VentaFormulario[]; sinValidar: number }) {
  const [precio, setPrecio] = useState<'referencia' | 'fiscal'>('referencia'); const [dice, setDice] = useState<{ bien: boolean; texto: string; avisos: string[] } | null>(null); const [ocupado, setOcupado] = useState(false);
  async function generar(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault(); const d = new FormData(e.currentTarget); const f = d.get('plantilla'); if (!(f instanceof File) || !f.size) { setDice({ bien: false, texto: 'Elija la plantilla vacía en Excel.', avisos: [] }); return; } setOcupado(true);
    try {
      const cambio = Number(String(d.get('cambio') ?? '').replace(',', '.')); const r = await llenarFormulario(new Uint8Array(await f.arrayBuffer()), ventas, { gestion, mes, quincena, precio, cambio: cambio > 0 ? { valor: cambio, fuente: String(d.get('fuente') ?? '') } : null });
      const u = URL.createObjectURL(new Blob([r.archivo], { type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' })); const a = document.createElement('a'); a.href = u; a.download = r.nombre; a.click(); setTimeout(() => URL.revokeObjectURL(u), 10_000);
      setDice({ bien: true, texto: `Guardado como ${r.nombre} en la carpeta Descargas.`, avisos: [...(sinValidar ? [`Quedan ${sinValidar} por validar: no están en este borrador.`] : []), ...r.avisos] });
    } catch (x) { setDice({ bien: false, texto: x instanceof Error ? x.message : 'No se pudo llenar la plantilla.', avisos: [] }); } finally { setOcupado(false); }
  }
  return (
    <section className="erp-tarjeta"><div className="erp-tarjeta-cabeza"><h2>Borrador del formulario</h2></div>
      <p>Llena la plantilla de la empresa sin cambiar su formato ni sus fórmulas. Es para comparar: no aprueba ni presenta nada.</p>
      <form onSubmit={generar}><div className="erp-rejilla">
        <label className="erp-campo doble">Plantilla vacía, en Excel<input type="file" name="plantilla" accept=".xlsx" /></label>
        <label className="erp-campo">Precio<select value={precio} onChange={(e) => setPrecio(e.target.value as 'referencia')}><option value="referencia">El de referencia</option><option value="fiscal">El de la factura</option></select></label>
        {precio === 'fiscal' ? <><label className="erp-campo">Tipo de cambio, Bs por dólar<input name="cambio" inputMode="decimal" maxLength={10} /></label><label className="erp-campo doble">De dónde sale<input name="fuente" maxLength={200} /></label></> : null}</div>
        <button className="boton" disabled={ocupado}>{ocupado ? 'Llenando…' : 'Generar el borrador'}</button></form>
      <div role="status">{dice ? <><p className={`erp-aviso ${dice.bien ? 'ok' : 'error'}`}>{dice.texto}</p>{dice.avisos.length ? <ul>{dice.avisos.map((a) => <li key={a}>{a}</li>)}</ul> : null}</> : null}</div>
    </section>);
}
