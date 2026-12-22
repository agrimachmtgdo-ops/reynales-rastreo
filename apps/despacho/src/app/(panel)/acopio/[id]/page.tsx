import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { fechaBoleta, kgTexto, numeroBoleta, taraDistinta } from '@/lib/acopio';
import { randomUUID } from 'node:crypto';
import { kg2Texto, ppbTexto } from '@/lib/acopioCalidad';
import { leerBoleta, leerBoletaBase, leerCalidadBoleta, leerDestinos, leerMicrolotesBoleta, leerMuestraProducto } from '@/lib/acopioServidor';
import { formatoHora } from '@/lib/tipos';
import { decideAcopio, veLiquidacionAcopio } from '@/lib/perfiles';
import { precioTexto } from '@/lib/acopioLiquidacion';
import { leerPrecioPactado } from '@/lib/acopioLiquidacionServidor';
import { FormularioPrecioPactado } from '@/componentes/AccionesLiquidacion';
import AnularBoletaAcopio from '@/componentes/AnularBoletaAcopio';
import FormularioMicrolotes from '@/componentes/FormularioMicrolotes';
import { anularBoleta } from '../acciones';
import { crearMicrolotes } from '../accionesCalidad';
import { guardarPrecioPactado } from '../accionesLiquidacion';
import { CabeceraAcopio, contextoAcopio, EstadoMicrolote, leerConfiguracionCalidad, SinAcopio, VistaCalidad } from '../comun';

export const dynamic = 'force-dynamic';

/**
 * Fase 1 · A · Detalle de una boleta de acopio: pesadas, totales, PDF para imprimir y anulación.
 * Fase 1 · B · Con su calidad (muestra de recepción) y sus microlotes (y el formulario para dividirla).
 * Fase 1 · C · Con su precio pactado (lo ven quienes ven liquidaciones; lo ponen gerencia o el administrador).
 */
export default async function PaginaBoleta({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<{ registrada?: string; calidad?: string; microlotes?: string }>;
}) {
  const [{ id }, sp] = await Promise.all([params, searchParams]);
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <><AvisoLectura /><SinAcopio activo={activo} ve={ve} /></>;
  const b = await leerBoleta(supabase, id);
  if (!b) notFound();
  const [calidad, pactado] = await Promise.all([
    leerCalidadDeBoleta(supabase, b.id, permisos.registraRecepciones && !b.anulada),
    veLiquidacionAcopio(permisos) ? leerPrecioPactado(supabase, b.id) : Promise.resolve(undefined),
  ]);
  const decide = decideAcopio(permisos);
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      <CabeceraAcopio titulo={`Boleta ${numeroBoleta(b.numero)}`} seccion="boletas"
        bajada={`${b.productor.nombre} · ${fechaBoleta(b.fecha)} · ${b.producto}`}
        acciones={<>
          <a className="boton secundario" href={`/acopio/${b.id}/pdf?descargar=1`}>Descargar PDF</a>
          <a className="boton" href={`/acopio/${b.id}/pdf`} target="_blank" rel="noreferrer">Imprimir</a>
        </>} />
      {sp.registrada && !b.anulada && <div role="status" className="mensaje-ok">Boleta {numeroBoleta(b.numero)} registrada: {kgTexto(b.neto_kg)} neto. Imprímala para el productor.</div>}
      {sp.calidad && <div role="status" className="mensaje-ok">Calidad registrada.
        {sp.calidad === '2' ? ' Algún rubro pasa el máximo para aceptar: los microlotes nuevos de esta boleta esperan laboratorio.' : ''}</div>}
      {sp.microlotes && <div role="status" className="mensaje-ok">Microlotes creados.</div>}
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
      {calidad && <SeccionesCalidad b={b} c={calidad} registra={permisos.registraRecepciones} />}
      {pactado !== undefined && (pactado || (decide && !b.anulada)) && (
        <div className="rp-tarjeta rp-seccion">
          <div className="rp-seccion-titulo"><strong>Precio pactado</strong>
            <small>Precio por kg negociado con el productor para esta boleta. Se paga en los microlotes que quedan en el calibre declarado; uno reclasificado se paga con la tabla de precios. Lo ponen gerencia o el administrador, con motivo; no cambia una vez aprobada la liquidación de la boleta.</small></div>
          {pactado && <p className="rp-ayuda">{precioTexto(pactado.precio_kg, pactado.moneda)} · {pactado.motivo} · {pactado.pactadoPor}, {formatoHora(pactado.pactadoEn)}</p>}
          {decide && !b.anulada && <FormularioPrecioPactado accion={guardarPrecioPactado} boletaId={b.id} pactado={pactado} puede={decide} />}
        </div>
      )}
      <p><Link href="/acopio">← Volver a las boletas</Link></p>
    </section>
    </>
  );
}

type Cliente = Awaited<ReturnType<typeof contextoAcopio>>['supabase'];

/** Fase 1 · B · Lo que la boleta necesita de la calidad; null si la base no tiene la Parte B (no se muestra nada). */
async function leerCalidadDeBoleta(supabase: Cliente, id: string, conFormulario: boolean) {
  const config = await leerConfiguracionCalidad(supabase);
  if (!config) return null;
  const [base, analisis, microlotes] = await Promise.all([leerBoletaBase(supabase, id), leerCalidadBoleta(supabase, id), leerMicrolotesBoleta(supabase, id)]);
  if (!base) return null;
  const [muestra, destinos] = conFormulario ? await Promise.all([leerMuestraProducto(supabase, base.producto_id), leerDestinos(supabase)]) : [null, []];
  return { config, base, analisis, microlotes, muestra, destinos: destinos.filter((d) => d.activo) };
}

function SeccionesCalidad({ b, c, registra }: {
  b: { id: string; anulada: unknown }; c: NonNullable<Awaited<ReturnType<typeof leerCalidadDeBoleta>>>; registra: boolean;
}) {
  const deBoleta = c.analisis.find((a) => a.microlote_id === null);
  const validos = c.microlotes.filter((m) => m.estado !== 'anulado');
  const yaKg = validos.reduce((a, m) => a + Math.round(m.kg * 100), 0) / 100;
  const siguienteN = c.microlotes.reduce((a, m) => Math.max(a, m.numero), 0) + 1;
  const puede = registra && !b.anulada;
  const fuera = deBoleta?.fuera_aceptacion === true;
  const requiere = c.config.aflatoxina_obligatoria || fuera;
  return (
    <>
      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Calidad de la boleta</strong>
          <small>Muestra de recepción. Cada microlote puede tener la suya; si no, se toma esta.</small></div>
        {deBoleta ? <VistaCalidad analisis={deBoleta} /> : <p className="rp-ayuda">Todavía sin muestra de calidad.</p>}
        {puede && <div className="rp-fila"><Link className="boton secundario" href={`/acopio/${b.id}/calidad`}>{deBoleta ? 'Corregir la calidad' : 'Registrar la calidad'}</Link></div>}
      </div>

      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Microlotes</strong>
          <small>{validos.length ? `${kg2Texto(yaKg)} de ${kg2Texto(c.base.neto_kg)} en ${validos.length} ${validos.length === 1 ? 'microlote' : 'microlotes'}.` : 'La boleta todavía no está dividida en microlotes.'}</small></div>
        {c.microlotes.length > 0 && (
          <div className="tabla-desplazable">
            <table className="tabla-importar">
              <thead><tr><th>Código</th><th className="numero">Kg</th><th>Calibre</th><th>Destino</th><th className="numero">Aflatoxina</th><th>Estado</th></tr></thead>
              <tbody>
                {c.microlotes.map((m) => (
                  <tr key={m.id}>
                    <td><Link href={`/acopio/microlotes/${m.id}`}>{m.codigo}</Link></td>
                    <td className="numero">{kg2Texto(m.kg)}</td>
                    <td>{m.clase?.codigo ?? '—'}</td>
                    <td>{m.destino?.nombre ?? '—'}</td>
                    <td className="numero">{m.aflatoxina_ppb == null ? (m.requiere_laboratorio ? '—' : 'Sin análisis de aflatoxina') : ppbTexto(m.aflatoxina_ppb)}</td>
                    <td><EstadoMicrolote estado={m.estado} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        {puede && c.muestra && (requiere && c.destinos.length === 0
          ? <p className="rp-ayuda">Para crear microlotes falta al menos un destino con su límite de aflatoxina (Acopio → Configuración, administrador).</p>
          : <FormularioMicrolotes accion={crearMicrolotes} uid={randomUUID()} boletaId={b.id} numeroBoleta={c.base.numero} siguienteN={siguienteN}
              netoKg={c.base.neto_kg} yaKg={yaKg} clases={c.muestra.clases} destinos={c.destinos} requiere={requiere} fueraAceptacion={fuera} />)}
      </div>
    </>
  );
}
