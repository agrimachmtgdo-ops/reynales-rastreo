import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import AvisoSaldoProvisional from '@/componentes/AvisoSaldoProvisional';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { cargarMetasProduccion } from '@/lib/metasProduccionServidor';
import type { ResumenLinea } from '@/lib/resumenProduccion';
import VistaMetas from './VistaMetas';

export const dynamic = 'force-dynamic';

const DIA = 86_400_000;
const restar = (f: string, d: number) => new Date(Date.parse(`${f}T00:00:00Z`) - d * DIA).toISOString().slice(0, 10);

/** Producción → Metas y umbrales por línea (plan v2 P4; diseño Subframe «Producción v2 - Metas y umbrales por línea», aprobado 13-dic-2026). */
export default async function PaginaMetas() {
  const supabase = await crearClienteServidor();
  const hoy = hoyBolivia();
  const semanas = [0, 1, 2, 3].map((i) => ({ desde: restar(hoy, 7 * i + 6), hasta: restar(hoy, 7 * i) }));
  const [{ data: permisos }, metas, ...res] = await Promise.all([
    consultarPermisos(supabase),
    cargarMetasProduccion(supabase),
    ...semanas.map((s) => supabase.rpc('resumen_produccion', { p_desde: s.desde, p_hasta: s.hasta })),
  ]);
  if (!permisos.veBalance) redirect('/produccion/turnos');
  const resumenes = res.map((r) => ((r.data ?? []) as ResumenLinea[]));

  if (!metas.disponible) {
    return (
      <>
      <AvisoLectura /><AvisoSaldoProvisional />
      <section className="rp-pagina tb-pagina">
        <div className="rp-cabecera"><h1>Metas y umbrales por línea</h1></div>
        <div className="mensaje-error">{mensajeLectura('las metas por línea', metas.error)}</div>
      </section>
      </>
    );
  }
  const lineas = metas.lineas.filter((l) => l.estimado || resumenes.some((r) => r.some((x) => x.linea_id === l.linea_id && x.turnos > 0)) || l.valores);
  // Velocidad (real ÷ capacidad) de cada línea en las últimas 4 semanas, la más reciente primero.
  const velocidades: Record<string, (number | null)[]> = {};
  for (const l of metas.lineas) {
    velocidades[l.linea_id] = resumenes.map((r) => {
      const d = r.find((x) => x.linea_id === l.linea_id)?.oee?.desempeno_pct;
      return d === null || d === undefined ? null : Math.round(Number(d)) / 100;
    });
  }
  return <><AvisoLectura /><AvisoSaldoProvisional /><VistaMetas lineas={lineas} todas={metas.lineas} velocidades={velocidades} editable={metas.puedeEditar} /></>;
}
