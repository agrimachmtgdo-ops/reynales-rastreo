import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import Link from 'next/link';
import { hoyBolivia } from '@/lib/reportes';
import { fechaBoleta, kgTexto, numeroBoleta } from '@/lib/acopio';
import { leerTableroAcopio } from '@/lib/acopioReportesServidor';
import { CabeceraAcopio, contextoAcopio, leerConfiguracion, SinAcopio } from './comun';
import { Tablero } from './tablero';

export const dynamic = 'force-dynamic';

const PERIODOS: Record<string, { titulo: string; dias: number }> = {
  hoy: { titulo: 'Hoy', dias: 0 }, semana: { titulo: 'Últimos 7 días', dias: 6 }, mes: { titulo: 'Últimos 30 días', dias: 29 }, ano: { titulo: 'Últimos 365 días', dias: 364 },
};
const desdeDias = (hoy: string, dias: number) => new Date(Date.parse(`${hoy}T00:00:00Z`) - dias * 86_400_000).toISOString().slice(0, 10);

type Fila = {
  id: string; numero: number; fecha: string; sacos: number; bruto_kg: number; tara_kg: number; neto_kg: number; anulada_en: string | null;
  proveedor: { nombre: string; codigo: string; zona: string | null } | null;
};

/** Fase 1 · A · Acopio de maní → boletas por entrega de cada productor (báscula de plataforma, en sacos). */
export default async function PaginaAcopio({ searchParams }: { searchParams: Promise<{ periodo?: string; q?: string }> }) {
  const sp = await searchParams;
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <><AvisoLectura /><SinAcopio activo={activo} ve={ve} /></>;
  const periodo = PERIODOS[sp.periodo ?? ''] ? sp.periodo! : 'semana';
  const q = (sp.q ?? '').trim().toLowerCase();
  const hoy = hoyBolivia();
  const [config, { data, error }, tablero] = await Promise.all([
    leerConfiguracion(supabase),
    // Por páginas: la base entrega hasta 1.000 filas por consulta y el neto del periodo las suma todas.
    completas((d, h) => supabase.from('boletas_acopio')
      .select('id, numero, fecha, sacos, bruto_kg, tara_kg, neto_kg, anulada_en, proveedor:proveedores(nombre, codigo, zona)')
      .gte('fecha', desdeDias(hoy, PERIODOS[periodo]!.dias)).order('numero', { ascending: false }).range(d, h)),
    // Fase 1 · E · Tablero (cada cifra solo para quien la puede ver).
    leerTableroAcopio(supabase),
  ]);
  const filas = ((data ?? []) as unknown as Fila[]).filter((b) => !q
    || String(b.numero).includes(q) || (b.proveedor?.nombre ?? '').toLowerCase().includes(q) || (b.proveedor?.codigo ?? '').toLowerCase().includes(q));
  const validas = filas.filter((b) => !b.anulada_en);
  const netoTotal = validas.reduce((a, b) => a + Number(b.neto_kg), 0);
  const sacosTotal = validas.reduce((a, b) => a + Number(b.sacos), 0);
  const deHoy = validas.filter((b) => b.fecha === hoy);
  const falta = !config?.tipo_proveedor_id || !config.producto_id || config.tara_saco_kg == null;

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      <CabeceraAcopio
        titulo="Boletas de acopio"
        bajada="Una boleta por entrega de cada productor: los sacos se pesan en la báscula de plataforma (una o varias pesadas) y se descuenta la tara de los sacos vacíos."
        seccion="boletas"
        permisos={permisos}
        acciones={permisos.registraRecepciones && !falta ? <Link className="boton" href="/acopio/nueva">+ Nueva boleta</Link> : undefined}
      />
      {falta && (
        <div className="mensaje-error" role="status">
          Antes de la primera boleta falta configurar el acopio (tipo de proveedor de los productores, producto y peso de un saco vacío).
          {permisos.esAdmin ? <> Hágalo en <Link href="/acopio/configuracion">Configuración</Link>.</> : ' Pídaselo al administrador.'}
        </div>
      )}
      {error && <div className="mensaje-error" role="alert">No se pudieron leer las boletas. Vuelva a intentarlo.</div>}

      <Tablero t={tablero} />

      <div className="rp-cifras">
        <div><small>Boletas de hoy</small><strong>{deHoy.length}</strong><span>{kgTexto(deHoy.reduce((a, b) => a + Number(b.neto_kg), 0))} neto</span></div>
        <div><small>Neto del periodo</small><strong className="verde">{kgTexto(netoTotal)}</strong><span>{validas.length} {validas.length === 1 ? 'boleta' : 'boletas'} · {sacosTotal.toLocaleString('es-BO')} sacos</span></div>
        {config && <div><small>Siguiente boleta</small><strong>{numeroBoleta(config.siguiente_numero)}</strong><span>{config.producto?.nombre ?? 'Sin producto configurado'}</span></div>}
      </div>

      <form className="rp-filtros" action="/acopio">
        <div className="rp-filtros-derecha">
          <label className="rp-buscar"><span className="solo-lector">Buscar</span>
            <input name="q" defaultValue={sp.q ?? ''} placeholder="Productor, código o número" /></label>
          <label><span className="solo-lector">Periodo</span>
            <select name="periodo" defaultValue={periodo}>
              {Object.entries(PERIODOS).map(([c, p]) => <option key={c} value={c}>{p.titulo}</option>)}
            </select></label>
          <button className="boton secundario boton-chico">Ver</button>
        </div>
      </form>

      <div className="tabla-desplazable">
        <table className="tabla-importar">
          <thead>
            <tr><th>N.º</th><th>Fecha</th><th>Productor</th><th>Comunidad</th><th className="numero">Sacos</th><th className="numero">Bruto</th><th className="numero">Tara</th><th className="numero">Neto</th><th></th></tr>
          </thead>
          <tbody>
            {filas.length === 0 && (
              <tr><td colSpan={9} className="vacio-catalogo">No hay boletas en este periodo.{permisos.registraRecepciones && !falta ? ' Use «Nueva boleta» cuando llegue un productor.' : ''}</td></tr>
            )}
            {filas.map((b) => (
              <tr key={b.id} className={b.anulada_en ? 'fila-error' : undefined}>
                <td><Link href={`/acopio/${b.id}`}>{numeroBoleta(b.numero)}</Link></td>
                <td>{fechaBoleta(b.fecha)}</td>
                <td>{b.proveedor?.nombre ?? '—'} <small>{b.proveedor?.codigo}</small></td>
                <td>{b.proveedor?.zona ?? '—'}</td>
                <td className="numero">{Number(b.sacos).toLocaleString('es-BO')}</td>
                <td className="numero">{kgTexto(b.bruto_kg)}</td>
                <td className="numero">{kgTexto(b.tara_kg)}</td>
                <td className="numero"><strong>{kgTexto(b.neto_kg)}</strong></td>
                <td>{b.anulada_en ? <span className="rp-pildora rojo">Anulada</span> : <a href={`/acopio/${b.id}/pdf`} target="_blank" rel="noreferrer">PDF</a>}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
    </>
  );
}
