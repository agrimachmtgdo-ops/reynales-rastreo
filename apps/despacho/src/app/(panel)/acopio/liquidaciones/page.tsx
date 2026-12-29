import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import Link from 'next/link';
import { veLiquidacionAcopio } from '@/lib/perfiles';
import { fechaCorta, montoTexto, numeroLiquidacion, ESTADOS_LIQUIDACION, type Moneda } from '@/lib/acopioLiquidacion';
import { numeroTexto } from '@/lib/acopioCalidad';
import { CabeceraAcopio, contextoAcopio, EstadoLiquidacion, SinAcopio, SinLiquidacion } from '../comun';

export const dynamic = 'force-dynamic';

type Fila = {
  id: string; numero: number; fecha: string; estado: string; moneda: Moneda; total: number | string; total_kg: number | string;
  productor: { id: string; nombre: string; codigo: string } | null;
};

/**
 * Fase 1 · C · Liquidaciones a productores: borrador → en revisión → aprobada (o anulada, con motivo). Las ven y preparan
 * administrador, gerencia y producción; aprueban gerencia o el administrador, y quien la preparó o la calculó no la
 * aprueba (salvo el administrador).
 */
export default async function PaginaLiquidaciones({ searchParams }: { searchParams: Promise<{ estado?: string; q?: string }> }) {
  const sp = await searchParams;
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <><AvisoLectura /><SinAcopio activo={activo} ve={ve} /></>;
  const puede = veLiquidacionAcopio(permisos);
  const cabecera = (
    <CabeceraAcopio titulo="Liquidaciones" seccion="liquidaciones" permisos={permisos}
      bajada="Lo que se paga a cada productor por sus microlotes, con los precios por calibre vigentes en la fecha de la boleta y los descuentos por calidad. Los importes quedan fijos al aprobar."
      acciones={puede ? <Link className="boton" href="/acopio/liquidaciones/nueva">Nueva liquidación</Link> : undefined} />
  );
  if (!puede) return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error" role="alert">Las liquidaciones las ven producción, gerencia y el administrador.</div></section></>;
  const estado = sp.estado && sp.estado in ESTADOS_LIQUIDACION ? sp.estado : sp.estado === 'todas' ? 'todas' : 'abiertas';
  const { data, error } = await completas((d, h) => {
    const consulta = supabase.from('liquidaciones_acopio')
      .select('id, numero, fecha, estado, moneda, total, total_kg, productor:proveedores(id, nombre, codigo)')
      .order('numero', { ascending: false }).range(d, h);
    return estado === 'abiertas' ? consulta.in('estado', ['borrador', 'en_revision']) : estado !== 'todas' ? consulta.eq('estado', estado) : consulta;
  });
  if (error && ['42P01', 'PGRST205', '42703'].includes(error.code ?? '')) return <><AvisoLectura /><section className="rp-pagina">{cabecera}<SinLiquidacion /></section></>;
  const q = (sp.q ?? '').trim().toLowerCase();
  const filas = ((data ?? []) as unknown as Fila[])
    .filter((l) => !q || String(l.numero).includes(q) || (l.productor?.nombre ?? '').toLowerCase().includes(q) || (l.productor?.codigo ?? '').toLowerCase().includes(q));
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      {cabecera}
      {error && <div className="mensaje-error" role="alert">No se pudieron leer las liquidaciones. Vuelva a intentarlo.</div>}
      <form className="rp-filtros" action="/acopio/liquidaciones">
        <div className="rp-filtros-derecha">
          <label className="rp-buscar"><span className="solo-lector">Buscar</span>
            <input name="q" defaultValue={sp.q ?? ''} placeholder="Número o productor" /></label>
          <label><span className="solo-lector">Estado</span>
            <select name="estado" defaultValue={estado}>
              <option value="abiertas">Borradores y en revisión</option>
              <option value="todas">Todas</option>
              {Object.entries(ESTADOS_LIQUIDACION).map(([c, e]) => <option key={c} value={c}>{e.texto}</option>)}
            </select></label>
          <button className="boton secundario boton-chico">Ver</button>
        </div>
      </form>
      <div className="tabla-desplazable">
        <table className="tabla-importar">
          <thead><tr><th>Número</th><th>Fecha</th><th>Productor</th><th className="numero">Kg</th><th className="numero">Total</th><th>Estado</th></tr></thead>
          <tbody>
            {filas.length === 0 && <tr><td colSpan={6}>No hay liquidaciones con este filtro.</td></tr>}
            {filas.map((l) => (
              <tr key={l.id}>
                <td><Link href={`/acopio/liquidaciones/${l.id}`}>{numeroLiquidacion(l.numero)}</Link></td>
                <td>{fechaCorta(l.fecha)}</td>
                <td>{l.productor ? `${l.productor.nombre} (${l.productor.codigo})` : '—'}</td>
                <td className="numero">{numeroTexto(Number(l.total_kg))} kg</td>
                <td className="numero">{montoTexto(Number(l.total), l.moneda)}</td>
                <td><EstadoLiquidacion estado={l.estado} /></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
    </>
  );
}
