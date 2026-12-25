import { redirect } from 'next/navigation';
import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaHoraBo } from '@/lib/fechas';
import { HECHO, kilos } from '@/lib/gd/textos';
import { Encabezado } from '../../(panel)/erp/Pestanas';
import { observarMovimiento } from '../acciones';
import Dialogo from '../Dialogo';
import { quienSoy } from '../datos';

export const dynamic = 'force-dynamic';
type Movimiento = { expediente_id: string; codigo: string; producto: string | null; hecho: string; ocurrido_en: string | null; placa: string | null; kg: number | null };

/** Lo que Almacén registró de cada expediente: carga y salida. Sin facturas, clientes ni importes. Consulta: no mueve inventario. */
export default async function PaginaMovimientos() {
  const yo = await quienSoy();
  if (!yo.almacen && !yo.ve_todo) redirect(yo.ve ? '/expedientes' : '/');
  const { data, error } = await (await crearClienteServidor()).rpc('gd_almacen');
  const filas = (data ?? []) as Movimiento[];
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Movimientos físicos" ayuda="Carga y salida de los camiones de cada expediente. Solo consulta: no mueve inventario." />
      {error ? <p className="erp-aviso error" role="alert">{mensajeError(error, 'No se pudieron leer los movimientos.')}</p> : (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          {filas.length === 0 ? <p className="erp-vacio">Ningún expediente en trabajo tiene movimientos todavía.</p> : (
            <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla">
              <thead><tr><th>Expediente</th><th>Hecho</th><th>Camión</th><th>Producto</th><th className="num">Kilos</th><th>Fecha y hora</th><th /></tr></thead>
              <tbody>{filas.map((m, i) => (
                <tr key={`${m.expediente_id}${m.hecho}${i}`}>
                  <td><strong>{yo.ve_todo ? <Link href={`/expedientes/${m.expediente_id}?ver=operacion`}>{m.codigo}</Link> : m.codigo}</strong></td><td>{HECHO[m.hecho] ?? m.hecho}</td><td>{m.placa ?? '—'}</td><td>{m.producto ?? '—'}</td><td className="num">{kilos(m.kg)}</td><td>{fechaHoraBo(m.ocurrido_en)}</td>
                  <td>{yo.almacen ? <Dialogo boton="Avisar diferencia" titulo={`Diferencia en ${m.codigo}`}><FormularioAccion accion={observarMovimiento} boton="Enviar"><input type="hidden" name="expediente" value={m.expediente_id} />
                    <label className="erp-campo">Qué no coincide<textarea name="detalle" required minLength={5} maxLength={480} rows={3} /></label></FormularioAccion></Dialogo> : null}</td>
                </tr>))}</tbody>
            </table></div>)}
        </section>)}
    </>
  );
}
