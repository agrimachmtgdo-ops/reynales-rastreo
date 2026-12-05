import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { turnoAdmiteEventos } from '@/lib/turnos';
import { leerFirmaVigente } from '@/lib/firmaJefe';
import { leerLimpieza } from '@/lib/alergenos';
import Envasar, { type LoteTurno, type ProductoEnvasado } from '../../Envasar';
import MarcoTurno, { cargarTurno } from '../../MarcoTurno';

export const dynamic = 'force-dynamic';

/** Envasado del turno: producto, presentación, cantidad y PIN del jefe (diseño «Registro de turnos - v2»). */
export default async function PaginaEnvasar({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string }> }) {
  const { id } = await params;
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [datos, { data: permisos }, vigente] = await Promise.all([cargarTurno(supabase, id), consultarPermisos(supabase), leerFirmaVigente()]);
  const { t } = datos;
  if (!turnoAdmiteEventos(t)) redirect(`/planta/${id}`);
  const [{ data: op, error }, { data: jefes }, { data: mue }, { data: lim }] = await Promise.all([
    supabase.rpc('opciones_envasado', { p_turno: id }),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
    supabase.from('eventos_turno').select('presentacion, valor').eq('turno_id', id).eq('tipo', 'muestra').is('anulado_en', null),
    supabase.rpc('limpieza_alergeno_turno', { p_turno: id }),
  ]);
  const muestras = ((mue ?? []) as { presentacion: string; valor: number }[]).map((m) => ({ presentacion: m.presentacion, promedio: Number(m.valor) }));
  const listaJefes = (jefes ?? []) as { id: string; nombre: string }[];
  // T2a: firma del jefe vigente en este navegador (30 minutos); solo se muestra el jefe y la hora.
  const firma = vigente && listaJefes.some((j) => j.id === vigente.jefe) ? { jefeId: vigente.jefe, vence: vigente.vence } : null;
  const o = (op ?? { productos: [], lotes: [] }) as { productos: ProductoEnvasado[]; lotes: LoteTurno[] };
  // T2b: alérgeno de cada producto y lo que dejó la línea (sin la migración, lim es null y no se bloquea nada).
  const limpieza = leerLimpieza(lim);
  const { data: alg } = o.productos.length
    ? await supabase.from('productos').select('id, alergeno').in('id', o.productos.map((x) => x.id))
    : { data: [] };
  const alergenos = Object.fromEntries(((alg ?? []) as { id: string; alergeno: string }[]).map((x) => [x.id, x.alergeno]));

  return (
    <MarcoTurno datos={datos} activo="envasado" ok={sp.ok} soloPlanta={permisos.soloPlanta} veBalance={permisos.veBalance}>
      {error && <div role="alert" className="mensaje-error">
        {error.code === 'PGRST202' ? 'Falta aplicar en Supabase la migración de envasado (20270314000100_envasado_turno.sql).' : error.message}
      </div>}
      <Envasar turnoId={id} linea={t.linea?.nombre ?? ''} productos={o.productos} lotes={o.lotes}
        jefes={listaJefes} jefeInicial={firma?.jefeId ?? t.jefe_cierre_id ?? t.jefe_apertura_id} muestras={muestras} firma={firma}
        limpieza={limpieza} alergenos={alergenos} />
    </MarcoTurno>
  );
}
