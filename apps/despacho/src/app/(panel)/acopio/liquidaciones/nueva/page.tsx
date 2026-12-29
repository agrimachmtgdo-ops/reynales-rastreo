import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import Link from 'next/link';
import { veLiquidacionAcopio } from '@/lib/perfiles';
import { hoyBolivia } from '@/lib/reportes';
import { numeroLiquidacion } from '@/lib/acopioLiquidacion';
import {
  leerBoletasParaLiquidar, leerConfiguracionLiquidacion, leerLiquidacion, leerPrecios, tipoCambioDelDia,
} from '@/lib/acopioLiquidacionServidor';
import { FormularioLiquidacion } from '@/componentes/AccionesLiquidacion';
import { prepararLiquidacion } from '../../accionesLiquidacion';
import { CabeceraAcopio, contextoAcopio, leerConfiguracion, SinAcopio, SinLiquidacion } from '../../comun';

export const dynamic = 'force-dynamic';
const UUID = /^[0-9a-f-]{36}$/i;

/**
 * Fase 1 · C · Preparar una liquidación: se elige el productor, después sus boletas, la moneda y el tipo de cambio. Con
 * ?id= se recalcula un borrador (por ejemplo, después de cambiar un precio o una regla).
 */
export default async function PaginaNuevaLiquidacion({ searchParams }: { searchParams: Promise<{ productor?: string; id?: string }> }) {
  const sp = await searchParams;
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <><AvisoLectura /><SinAcopio activo={activo} ve={ve} /></>;
  const id = sp.id && UUID.test(sp.id) ? sp.id : null;
  const cabecera = (
    <CabeceraAcopio titulo={id ? 'Recalcular liquidación' : 'Nueva liquidación'} seccion="liquidaciones" permisos={permisos}
      bajada="Se ve el cálculo antes de guardar. Se guarda como borrador; después se envía a revisión y la aprueba gerencia o el administrador." />
  );
  if (!veLiquidacionAcopio(permisos)) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error" role="alert">Las liquidaciones las preparan producción, gerencia y el administrador.</div></section></>;
  }
  const reglas = await leerConfiguracionLiquidacion(supabase);
  if (!reglas) return <><AvisoLectura /><section className="rp-pagina">{cabecera}<SinLiquidacion /></section></>;
  const borrador = id ? await leerLiquidacion(supabase, id) : null;
  if (id && (!borrador || borrador.estado !== 'borrador')) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error" role="alert">Solo se recalcula una liquidación en borrador. <Link href="/acopio/liquidaciones">Volver</Link></div></section></>;
  }
  const productor = borrador?.productor.id ?? (sp.productor && UUID.test(sp.productor) ? sp.productor : null);
  const config = await leerConfiguracion(supabase);
  const { data: productores } = config?.tipo_proveedor_id
    ? await completas((d, h) => supabase.from('proveedores').select('id, codigo, nombre, proveedores_tipos!inner(tipo_id)')
      .eq('proveedores_tipos.tipo_id', config.tipo_proveedor_id).order('nombre').order('id').range(d, h))
    : { data: [] };
  const lista = (productores ?? []) as { id: string; codigo: string; nombre: string }[];
  const hoy = hoyBolivia();
  const [boletas, precios, tcDia] = productor
    ? await Promise.all([leerBoletasParaLiquidar(supabase, productor, id), leerPrecios(supabase, reglas.productoId), tipoCambioDelDia(supabase, hoy)])
    : [[], [], null];
  const seleccion = borrador ? borrador.boletas.map((b) => b.id) : [];
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      {cabecera}
      {borrador ? (
        <p className="rp-ayuda">Liquidación {numeroLiquidacion(borrador.numero)} de {borrador.productor.nombre}. <Link href={`/acopio/liquidaciones/${borrador.id}`}>Volver al detalle</Link></p>
      ) : (
        <form className="rp-filtros" action="/acopio/liquidaciones/nueva">
          <label className="rp-campo rp-crece"><span>Productor</span>
            <select name="productor" defaultValue={productor ?? ''} required>
              <option value="" disabled>— Elija el productor —</option>
              {lista.map((p) => <option key={p.id} value={p.id}>{p.nombre} ({p.codigo})</option>)}
            </select></label>
          <button className="boton secundario boton-chico">Ver sus boletas</button>
        </form>
      )}
      {productor && (
        <FormularioLiquidacion key={productor} accion={prepararLiquidacion} id={borrador?.id ?? null} proveedorId={productor} boletas={boletas}
          reglas={reglas.reglas} precios={precios} moneda={borrador?.moneda ?? reglas.moneda} tipoCambioDia={tcDia}
          maxDias={reglas.tipoCambioMaxDias} hoy={hoy}
          fuente={borrador ? (borrador.tipo_cambio_fuente === 'manual' ? 'manual' : 'tipos_cambio') : null}
          tipoCambio={borrador?.tipo_cambio_fuente === 'manual' ? borrador.tipo_cambio : null}
          motivoTipoCambio={borrador?.tipo_cambio_motivo ?? null}
          seleccion={seleccion} observaciones={borrador?.observaciones ?? null} />
      )}
    </section>
    </>
  );
}
