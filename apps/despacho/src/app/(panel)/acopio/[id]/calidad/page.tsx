import AvisoLectura from '@/componentes/AvisoLectura';
import { randomUUID } from 'node:crypto';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { numeroBoleta } from '@/lib/acopio';
import { numeroTexto } from '@/lib/acopioCalidad';
import { leerBoletaBase, leerCalidadBoleta, leerMicrolotesBoleta, leerMuestraProducto } from '@/lib/acopioServidor';
import FormularioCalidadAcopio from '@/componentes/FormularioCalidadAcopio';
import { registrarCalidad } from '../../accionesCalidad';
import { CabeceraAcopio, contextoAcopio, leerConfiguracionCalidad, SinAcopio, SinCalidad } from '../../comun';

export const dynamic = 'force-dynamic';

/**
 * Fase 1 · B · Muestra de calidad de una boleta (o, con ?microlote=, de uno de sus microlotes), pensada para la tableta
 * de recepción. Si ya hay un análisis vigente, se corrige: el nuevo lo reemplaza y el anterior queda guardado.
 */
export default async function PaginaCalidadBoleta({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ microlote?: string }> }) {
  const [{ id }, sp] = await Promise.all([params, searchParams]);
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <><AvisoLectura /><SinAcopio activo={activo} ve={ve} /></>;
  const config = await leerConfiguracionCalidad(supabase);
  const b = await leerBoletaBase(supabase, id);
  if (!b) notFound();
  const microlotes = sp.microlote ? await leerMicrolotesBoleta(supabase, b.id) : [];
  const ml = sp.microlote ? microlotes.find((m) => m.id === sp.microlote) : null;
  if (sp.microlote && !ml) notFound();
  const volver = ml ? `/acopio/microlotes/${ml.id}` : `/acopio/${b.id}`;
  const cabecera = (
    <CabeceraAcopio titulo={ml ? `Calidad del microlote ${ml.codigo}` : `Calidad de la boleta ${numeroBoleta(b.numero)}`} seccion="calidad"
      bajada={`${b.productor?.nombre ?? '—'} · muestra de recepción: resultados por rubro y distribución por calibre.`} />
  );
  if (!config) return <><AvisoLectura /><section className="rp-pagina">{cabecera}<SinCalidad /></section></>;
  if (!permisos.registraRecepciones) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error">La calidad la registran almacén, producción o el administrador.</div></section></>;
  }
  if (b.anulada_en || ml?.estado === 'anulado') {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error">{b.anulada_en ? 'La boleta está anulada.' : 'El microlote está anulado.'}</div></section></>;
  }
  const [{ rubros, clases }, analisis] = await Promise.all([leerMuestraProducto(supabase, b.producto_id), leerCalidadBoleta(supabase, b.id)]);
  const vigente = analisis.find((a) => a.microlote_id === (ml?.id ?? null));
  const previos = vigente ? {
    valores: Object.fromEntries(vigente.valores.map((v) => [v.rubro, numeroTexto(v.valor)])),
    calibres: Object.fromEntries(vigente.calibres.map((c) => [c.clase_id, numeroTexto(c.pct)])),
  } : null;
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      {cabecera}
      {rubros.length === 0 && clases.length === 0 ? (
        <div className="mensaje-error">El producto no tiene rubros de muestra ni calibres. Configúrelos en <Link href="/catalogos/planta/materias">Catálogos → Planta → Materias primas</Link>.</div>
      ) : (
        <FormularioCalidadAcopio accion={registrarCalidad} uid={randomUUID()} boletaId={b.id} microloteId={ml?.id ?? null} volver={volver}
          rubros={rubros} clases={clases} tolerancia={config.calibres_tolerancia_pct} previos={previos} />
      )}
    </section>
    </>
  );
}
