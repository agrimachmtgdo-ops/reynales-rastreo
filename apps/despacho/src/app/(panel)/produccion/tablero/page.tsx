import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { avisosPorAtender, filasPorDia, leerPeriodo, metasDe, periodo, type ClavePeriodo, type ResumenLinea } from '@/lib/resumenProduccion';
import { cargarMetasProduccion } from '@/lib/metasProduccionServidor';
import { PorAtender, PorDia, TarjetaHarina, TarjetaPesada } from './Tarjetas';

export const dynamic = 'force-dynamic';

const PERIODOS: { id: ClavePeriodo; texto: string }[] = [
  { id: '7d', texto: '7 días' }, { id: 'mes', texto: 'Mes' }, { id: 'hoy', texto: 'Hoy' },
];

/** Producción → Tablero (plan v2 P2; diseño Subframe «Producción v2 - Tablero de producción», aprobado 13-dic-2026). */
export default async function PaginaTablero({ searchParams }: { searchParams: Promise<{ periodo?: string }> }) {
  const sp = await searchParams;
  const clave = leerPeriodo(sp.periodo);
  const hoy = hoyBolivia();
  const per = periodo(clave, hoy);
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }, metas] = await Promise.all([
    consultarPermisos(supabase),
    supabase.rpc('resumen_produccion', { p_desde: per.desde, p_hasta: per.hasta }),
    cargarMetasProduccion(supabase),
  ]);
  if (!permisos.veBalance) redirect('/produccion/turnos');

  const lineas = ((data ?? []) as ResumenLinea[]).filter((r) => r.turnos > 0 || (r.harina?.silos ?? []).some((s) => Number(s.kg) > 0));
  const avisos = avisosPorAtender(lineas, metas.porLinea);
  const dias = filasPorDia(lineas);
  const hayHarina = lineas.some((r) => r.estimado);
  const hayPesada = lineas.some((r) => !r.estimado);

  return (
    <section className="rp-pagina tb-pagina">
      <div className="rp-cabecera rp-cabecera-fila">
        <div>
          <p className="rp-migas"><Link href="/produccion/turnos">Producción</Link> › <span>Tablero</span></p>
          <h1>Tablero de producción</h1>
          <p className="rp-bajada">{per.titulo} · Cifras oficiales = turnos aprobados</p>
        </div>
        <div className="rp-acciones">
          <nav className="t4-pestanas" aria-label="Período">
            {PERIODOS.map((p) => (
              <Link key={p.id} href={p.id === '7d' ? '/produccion/tablero' : `/produccion/tablero?periodo=${p.id}`} aria-current={p.id === clave ? 'page' : undefined}>{p.texto}</Link>
            ))}
          </nav>
          <Link className="boton secundario" href="/produccion/reportes">Reportes</Link>
          <Link className="boton secundario" href="/produccion/metas">Metas</Link>
          <Link className="boton secundario" href="/produccion/turnos">Turnos</Link>
        </div>
      </div>

      {error ? (
        <div className="mensaje-error">No se pudo leer el resumen de producción: {error.message}</div>
      ) : (
        <>
          <PorAtender avisos={avisos} />
          {lineas.length === 0 ? (
            <p className="vacio-catalogo">No hay turnos en este período.</p>
          ) : (
            <div className="tb-lineas">
              {lineas.map((r) => (r.estimado && r.harina ? <TarjetaHarina key={r.linea_id} r={r} hoy={clave === 'hoy'} m={metasDe(metas.porLinea, r.linea_id)} /> : <TarjetaPesada key={r.linea_id} r={r} m={metasDe(metas.porLinea, r.linea_id)} />))}
            </div>
          )}

          <PorDia dias={dias} hayPesada={hayPesada} hayHarina={hayHarina} />
        </>
      )}
    </section>
  );
}
