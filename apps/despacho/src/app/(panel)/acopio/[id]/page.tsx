import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fechaBoleta, kgTexto, numeroBoleta, taraDistinta } from '@/lib/acopio';
import { leerBoleta } from '@/lib/acopioServidor';
import { formatoHora } from '@/lib/tipos';
import AnularBoletaAcopio from '@/componentes/AnularBoletaAcopio';
import { anularBoleta } from '../acciones';
import { CabeceraAcopio, contextoAcopio, SinAcopio } from '../comun';

export const dynamic = 'force-dynamic';

/** Fase 1 · A · Detalle de una boleta de acopio: pesadas, totales, PDF para imprimir y anulación. */
export default async function PaginaBoleta({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ registrada?: string }> }) {
  const [{ id }, sp] = await Promise.all([params, searchParams]);
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <SinAcopio activo={activo} ve={ve} />;
  const b = await leerBoleta(supabase, id);
  if (!b) notFound();
  return (
    <section className="rp-pagina">
      <CabeceraAcopio titulo={`Boleta ${numeroBoleta(b.numero)}`} seccion="boletas"
        bajada={`${b.productor.nombre} · ${fechaBoleta(b.fecha)} · ${b.producto}`}
        acciones={<>
          <a className="boton secundario" href={`/acopio/${b.id}/pdf?descargar=1`}>Descargar PDF</a>
          <a className="boton" href={`/acopio/${b.id}/pdf`} target="_blank" rel="noreferrer">Imprimir</a>
        </>} />
      {sp.registrada && !b.anulada && <div role="status" className="mensaje-ok">Boleta {numeroBoleta(b.numero)} registrada: {kgTexto(b.neto_kg)} neto. Imprímala para el productor.</div>}
      {b.anulada && <div role="status" className="mensaje-error">Anulada el {formatoHora(b.anulada.en)}: {b.anulada.motivo}</div>}

      <div className="rp-cifras">
        <div><small>Sacos</small><strong>{b.sacos.toLocaleString('es-BO')}</strong><span>{b.pesadas.length} {b.pesadas.length === 1 ? 'pesada' : 'pesadas'}</span></div>
        <div><small>Peso bruto</small><strong>{kgTexto(b.bruto_kg)}</strong></div>
        <div><small>Tara de sacos</small><strong>{kgTexto(b.tara_kg)}</strong><span>{b.tara_saco_kg.toLocaleString('es-BO', { maximumFractionDigits: 3 })} kg por saco</span>
          {taraDistinta(b) && <span className="oro">Distinto de la configuración ({b.tara_saco_config_kg.toLocaleString('es-BO', { maximumFractionDigits: 3 })} kg)</span>}</div>
        <div><small>Peso neto</small><strong className="verde">{kgTexto(b.neto_kg)}</strong></div>
      </div>

      <div className="rp-dos">
        <div className="rp-principal">
          <div className="tabla-desplazable">
            <table className="tabla-importar">
              <thead><tr><th>Pesada</th><th className="numero">Sacos</th><th className="numero">Peso bruto</th></tr></thead>
              <tbody>
                {b.pesadas.map((p) => (
                  <tr key={p.numero}><td>{p.numero}</td><td className="numero">{p.sacos.toLocaleString('es-BO')}</td><td className="numero">{kgTexto(p.bruto_kg)}</td></tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
        <aside className="rp-lateral">
          <dl className="rp-resumen-datos">
            <div><dt>Productor</dt><dd>{b.productor.nombre} ({b.productor.codigo})</dd></div>
            <div><dt>CI o NIT</dt><dd>{b.productor.documento ?? '—'}</dd></div>
            <div><dt>Comunidad</dt><dd>{[b.productor.zona, b.productor.municipio].filter(Boolean).join(' · ') || '—'}</dd></div>
            {b.placa && <div><dt>Placa</dt><dd>{b.placa}</dd></div>}
            {b.observaciones && <div><dt>Observaciones</dt><dd>{b.observaciones}</dd></div>}
            <div><dt>Registró</dt><dd>{b.registradoPor} · {formatoHora(b.registradoEn)}</dd></div>
          </dl>
          {permisos.anulaRecepciones && !b.anulada && <AnularBoletaAcopio id={b.id} accion={anularBoleta} />}
        </aside>
      </div>
      <p><Link href="/acopio">← Volver a las boletas</Link></p>
    </section>
  );
}
