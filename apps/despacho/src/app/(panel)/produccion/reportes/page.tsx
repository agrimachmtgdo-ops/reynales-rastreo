import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import type { ResumenLinea } from '@/lib/resumenProduccion';
import { leerPestana, type ParadaProduccion, type PestanaReporte, type TurnoProduccion } from '@/lib/reportesProduccion';
import { PestanaParadas, PestanaProduccion, PestanaRendimiento } from './Pestanas';

export const dynamic = 'force-dynamic';

const PESTANAS: { id: PestanaReporte; texto: string }[] = [
  { id: 'produccion', texto: 'Producción' }, { id: 'paradas', texto: 'Disponibilidad y paradas' }, { id: 'rendimiento', texto: 'Rendimiento y mermas' },
];
const PROXIMAS = ['Silos y factor', 'Energía', 'Conciliación'];

const FECHA = /^\d{4}-\d{2}-\d{2}$/;
const DIA = 86_400_000;
const restar = (f: string, d: number) => new Date(Date.parse(`${f}T00:00:00Z`) - d * DIA).toISOString().slice(0, 10);

type Params = { pestana?: string; desde?: string; hasta?: string; linea?: string };

/** Producción → Reportes (plan v2 P3; diseños Subframe «Producción v2 - Reportes …», aprobados 13-dic-2026). */
export default async function PaginaReportes({ searchParams }: { searchParams: Promise<Params> }) {
  const sp = await searchParams;
  const pestana = leerPestana(sp.pestana);
  const hoy = hoyBolivia();
  const hasta = sp.hasta && FECHA.test(sp.hasta) ? sp.hasta : hoy;
  const desde = sp.desde && FECHA.test(sp.desde) && sp.desde <= hasta ? sp.desde : restar(hasta, 6);
  const linea = sp.linea && /^[0-9a-f-]{36}$/.test(sp.linea) ? sp.linea : null;

  const supabase = await crearClienteServidor();
  const args = { p_desde: desde, p_hasta: hasta, p_linea: linea };
  const [{ data: permisos }, { data: lineasCat }, turnosR, paradasR, resumenR] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('lineas_planta').select('id, nombre').eq('activo', true).order('orden'),
    supabase.rpc('turnos_produccion', args),
    pestana === 'paradas' ? supabase.rpc('paradas_produccion', args) : Promise.resolve({ data: null, error: null }),
    pestana === 'rendimiento' ? supabase.rpc('resumen_produccion', args) : Promise.resolve({ data: null, error: null }),
  ]);
  if (!permisos.veBalance) redirect('/produccion/turnos');

  const error = turnosR.error ?? paradasR.error ?? resumenR.error;
  const turnos = (turnosR.data ?? []) as TurnoProduccion[];
  const paradas = (paradasR.data ?? []) as ParadaProduccion[];
  const resumen = ((resumenR.data ?? []) as ResumenLinea[]).filter((r) => r.turnos > 0);

  const consulta = (extra: Record<string, string>) => {
    const q = new URLSearchParams({ ...(desde !== restar(hoy, 6) || hasta !== hoy ? { desde, hasta } : {}), ...(linea ? { linea } : {}), ...extra });
    const s = q.toString();
    return s ? `?${s}` : '';
  };
  const nombreLinea = (lineasCat ?? []).find((l) => l.id === linea)?.nombre ?? 'Todas las líneas';

  return (
    <section className="rp-pagina tb-pagina rpp-pagina">
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas"><Link href="/produccion/tablero">Producción</Link> › <span>Reportes</span></p>
          <h1>Reportes de producción</h1>
          <p className="rp-bajada">{desde.split('-').reverse().join('/')} al {hasta.split('-').reverse().join('/')} · {nombreLinea} · Gris = provisional (turno sin aprobar)</p>
        </div>
        <div className="rp-acciones rpp-no-imprimir">
          <a className="boton secundario" href={`/produccion/reportes/exportar${consulta({ pestana })}`}>Excel</a>
          <BotonImprimir texto="Imprimir" />
        </div>
      </div>

      <div className="tarjeta rpp-barra rpp-no-imprimir">
        <nav className="t4-pestanas" aria-label="Reporte">
          {PESTANAS.map((p) => (
            <Link key={p.id} href={`/produccion/reportes${consulta(p.id === 'produccion' ? {} : { pestana: p.id })}`} aria-current={p.id === pestana ? 'page' : undefined}>{p.texto}</Link>
          ))}
          {PROXIMAS.map((t) => <span key={t} className="rpp-proxima" title="Llega en la entrega P4">{t}</span>)}
        </nav>
        <form className="rpp-filtros" method="get">
          {pestana !== 'produccion' && <input type="hidden" name="pestana" value={pestana} />}
          <label>Desde <input type="date" name="desde" defaultValue={desde} max={hoy} /></label>
          <label>Hasta <input type="date" name="hasta" defaultValue={hasta} max={hoy} /></label>
          <label>Línea
            <select name="linea" defaultValue={linea ?? ''}>
              <option value="">Todas</option>
              {(lineasCat ?? []).map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
            </select>
          </label>
          <button className="boton secundario" type="submit">Ver</button>
        </form>
      </div>

      {error ? (
        <div className="mensaje-error">No se pudo leer el reporte: {error.message}</div>
      ) : pestana === 'paradas' ? (
        <PestanaParadas paradas={paradas} turnos={turnos} />
      ) : pestana === 'rendimiento' ? (
        <PestanaRendimiento resumen={resumen} turnos={turnos} />
      ) : (
        <PestanaProduccion turnos={turnos} />
      )}
    </section>
  );
}
