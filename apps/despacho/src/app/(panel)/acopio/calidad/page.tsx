import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import Link from 'next/link';
import { hoyBolivia } from '@/lib/reportes';
import { fechaBoleta, kgTexto, numeroBoleta } from '@/lib/acopio';
import { CabeceraAcopio, contextoAcopio, leerConfiguracionCalidad, SinAcopio, SinCalidad } from '../comun';

export const dynamic = 'force-dynamic';

type Fila = {
  id: string; numero: number; fecha: string; neto_kg: number;
  proveedor: { nombre: string; codigo: string } | null;
  analisis: { id: string; microlote_id: string | null; reemplazado_en: string | null }[] | null;
  microlotes: { id: string; kg: number; estado: string }[] | null;
};

/** Fase 1 · B · Boletas de los últimos 30 días con su calidad: cuáles faltan muestrear y cuáles dividir en microlotes. */
export default async function PaginaCalidad({ searchParams }: { searchParams: Promise<{ falta?: string }> }) {
  const sp = await searchParams;
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <><AvisoLectura /><SinAcopio activo={activo} ve={ve} /></>;
  const cabecera = (
    <CabeceraAcopio titulo="Calidad del acopio" seccion="calidad" permisos={permisos}
      bajada="Muestra de recepción de cada boleta (rubros del catálogo y distribución por calibre) y su división en microlotes." />
  );
  const config = await leerConfiguracionCalidad(supabase);
  if (!config) return <><AvisoLectura /><section className="rp-pagina">{cabecera}<SinCalidad /></section></>;
  const desde = new Date(Date.parse(`${hoyBolivia()}T00:00:00Z`) - 29 * 86_400_000).toISOString().slice(0, 10);
  const { data, error } = await completas((d, h) => supabase.from('boletas_acopio')
    .select('id, numero, fecha, neto_kg, proveedor:proveedores(nombre, codigo), analisis:analisis_calidad_acopio(id, microlote_id, reemplazado_en), microlotes:microlotes_acopio(id, kg, estado)')
    .is('anulada_en', null).gte('fecha', desde).order('numero', { ascending: false }).range(d, h));
  const todas = ((data ?? []) as unknown as Fila[]).map((b) => {
    const vivos = (b.microlotes ?? []).filter((m) => m.estado !== 'anulado');
    const enMl = vivos.reduce((a, m) => a + Math.round(Number(m.kg) * 100), 0);
    return {
      ...b, conCalidad: (b.analisis ?? []).some((a) => !a.reemplazado_en && a.microlote_id === null),
      microlotes: vivos.length, sinDividir: Math.round(Number(b.neto_kg) * 100) - enMl,
    };
  });
  const filas = sp.falta === 'calidad' ? todas.filter((b) => !b.conCalidad) : sp.falta === 'microlotes' ? todas.filter((b) => b.sinDividir > 0) : todas;
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      {cabecera}
      {error && <div className="mensaje-error" role="alert">No se pudieron leer las boletas. Vuelva a intentarlo.</div>}
      <div className="rp-cifras">
        <div><small>Boletas (30 días)</small><strong>{todas.length}</strong></div>
        <div><small>Sin muestra de calidad</small><strong>{todas.filter((b) => !b.conCalidad).length}</strong><span><Link href="/acopio/calidad?falta=calidad">Ver</Link></span></div>
        <div><small>Sin dividir en microlotes</small><strong>{todas.filter((b) => b.sinDividir > 0).length}</strong><span><Link href="/acopio/calidad?falta=microlotes">Ver</Link></span></div>
      </div>
      <div className="tabla-desplazable">
        <table className="tabla-importar">
          <thead><tr><th>N.º</th><th>Fecha</th><th>Productor</th><th className="numero">Neto</th><th>Calidad</th><th>Microlotes</th><th></th></tr></thead>
          <tbody>
            {filas.length === 0 && <tr><td colSpan={7}>No hay boletas con este filtro.</td></tr>}
            {filas.map((b) => (
              <tr key={b.id}>
                <td><Link href={`/acopio/${b.id}`}>{numeroBoleta(b.numero)}</Link></td>
                <td>{fechaBoleta(b.fecha)}</td>
                <td>{b.proveedor?.nombre ?? '—'}</td>
                <td className="numero">{kgTexto(Number(b.neto_kg))}</td>
                <td><span className={`rp-pildora ${b.conCalidad ? '' : 'oro'}`}>{b.conCalidad ? 'Registrada' : 'Falta'}</span></td>
                <td>{b.microlotes === 0 ? <span className="rp-pildora oro">Sin dividir</span>
                  : b.sinDividir > 0 ? <span className="rp-pildora oro">{b.microlotes} · falta dividir</span> : <span className="rp-pildora">{b.microlotes}</span>}</td>
                <td>{permisos.registraRecepciones && !b.conCalidad ? <Link href={`/acopio/${b.id}/calidad`}>Registrar calidad</Link> : <Link href={`/acopio/${b.id}`}>Ver</Link>}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
    </>
  );
}
