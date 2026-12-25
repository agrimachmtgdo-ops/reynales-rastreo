import Link from 'next/link';
import { redirect } from 'next/navigation';
import { randomUUID } from 'node:crypto';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { abrirExpediente } from '../acciones';
import { quienSoy } from '../datos';
import CamposOperacion, { type Producto } from '../CamposOperacion';

export const dynamic = 'force-dynamic';

/** Abre un expediente nacional o de exportación, sin exigir pedido, misión ni factura. */
export default async function PaginaNuevo() {
  const yo = await quienSoy();
  if (!yo.ve) redirect('/expedientes');
  const supabase = await crearClienteServidor();
  const [{ data: clientes }, { data: personas }, { data: productos }] = await Promise.all([
    supabase.from('clientes').select('id, razon_social, pais').order('razon_social').limit(1000), supabase.rpc('gd_personas', { p_expediente: null }), supabase.rpc('gd_productos'),
  ]);
  return (
    <>
      <AvisoLectura />
      <div className="erp-form-barra"><Link className="erp-volver" href="/expedientes" aria-label="Volver a los expedientes">←</Link><h1 className="erp-form-h1">Nuevo expediente</h1><p className="erp-form-ayuda">El pedido, la misión y la factura se enlazan después.</p></div>
      <section className="erp-tarjeta">
        <FormularioAccion accion={abrirExpediente} boton="Abrir expediente" clase="gd-form">
          <input type="hidden" name="clave" value={randomUUID()} />
          <div className="erp-rejilla tres">
            <label className="erp-campo doble">Nombre<input name="titulo" required minLength={3} maxLength={200} placeholder="Harina de soya, 28 t, junio" /></label>
            <label className="erp-campo">Planta<select name="unidad_id" required defaultValue={yo.plantas.length === 1 ? yo.plantas[0]!.id : ''}><option value="" disabled>Elija</option>{yo.plantas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>
            <CamposOperacion productos={(productos ?? []) as Producto[]} soloExportacion={!yo.ve_todo && !yo.comercial} />
            {clientes?.length ? (
              <label className="erp-campo">Cliente<select name="cliente_id" defaultValue=""><option value="">Sin definir todavía</option>{clientes.map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}</select></label>
            ) : <p className="erp-campo">El cliente lo completa Comercialización.</p>}
            <label className="erp-campo">Responsable<select name="responsable_id" defaultValue=""><option value="">Yo</option>{((personas ?? []) as { id: string; nombre: string }[]).map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>
          </div>
        </FormularioAccion>
      </section>
    </>
  );
}
