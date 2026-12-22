import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta } from '@/lib/tesoreria';
import { kilos, leerYoVentas, num } from '@/lib/erp';
import { Encabezado, FaltaMigracion, SinAcceso } from '../../Pestanas';
import { Chip } from '../../Controles';
import { ETIQUETA_ETAPA, type Etapa } from '@reynales/shared';

export const dynamic = 'force-dynamic';

type Camion = { asignacion_id: string; fecha: string | null; placa: string | null; mision: string | null; tercero_id: string | null; cliente: string | null; etapa: string | null; sacos: number | null; neto_kg: number | null; ventas_abiertas: number };

/** Finanzas › Cuentas por cobrar › Por facturar: camiones cargados que todavía no tienen factura. Se factura en Comercial y Ventas. */
export default async function PaginaPorFacturar() {
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo_ventas');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Por facturar" /></>;
  if (!leerYoVentas(yoCrudo).ve) return <><AvisoLectura /><SinAcceso titulo="Por facturar" /></>;
  const { data } = await supabase.rpc('erp_camiones_por_facturar');
  const camiones = (data ?? []) as Camion[];
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Por facturar" ayuda="Cargado y sin factura: todavía no es deuda del cliente.">
        <Link className="boton erp-boton-link" href="/erp/ventas">Ir a Ventas y facturación</Link>
      </Encabezado>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {camiones.length === 0 ? <p className="erp-vacio">No hay camiones por facturar.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Fecha</th><th>Camión</th><th>Cliente</th><th className="num">Sacos</th><th className="num">Peso</th><th>Venta aprobada</th></tr></thead>
              <tbody>
                {camiones.map((c) => (
                  <tr key={c.asignacion_id}>
                    <td>{fechaCorta(c.fecha)}</td>
                    <td><strong>{c.placa ?? '—'}</strong><span className="erp-secundario">{[c.mision, c.etapa && (ETIQUETA_ETAPA[c.etapa as Etapa] ?? c.etapa)].filter(Boolean).join(' · ')}</span></td>
                    <td>{c.tercero_id ? <Link href={`/erp/cobros?cliente=${c.tercero_id}`}>{c.cliente}</Link> : c.cliente ?? '—'}</td>
                    <td className="num">{c.sacos ?? '—'}</td><td className="num">{c.neto_kg ? kilos(num(c.neto_kg)) : '—'}</td>
                    <td>{num(c.ventas_abiertas) > 0 ? <Chip tono="ok">Sí</Chip> : <Chip tono="espera">Falta la venta</Chip>}</td>
                  </tr>
                ))}
              </tbody>
              <tfoot><tr><td colSpan={6}>{camiones.length} {camiones.length === 1 ? 'camión' : 'camiones'}</td></tr></tfoot>
            </table>
          </div>
        )}
      </section>
    </>
  );
}
