import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { normalizarPerfiles } from '@/lib/perfiles';
import { armarCastigos, autorizaDecisionRecepcion, esMateriaPrima, armarTabla, espera, esperaCalidad, fechaHora, gradoMuestra, kg, pct, problemasMuestra, valoresDe, type Recepcion } from '@/lib/recepciones';
import { basesDescuento, silosConSaldo } from '@/lib/recepcionesServidor';
import FormularioSalidaRecepcion from '@/componentes/FormularioSalidaRecepcion';
import CambiarDecisionRecepcion from '@/componentes/CambiarDecisionRecepcion';
import { cambiarDecision, registrarSalida } from '../../acciones';

export const dynamic = 'force-dynamic';

/** Salida del camión, 2ª pesada (diseño Subframe «Recepción - v4 salida (2ª pesada)»). */
export default async function PaginaSalidaRecepcion({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data }, bases, silos, { data: usuarios }, { data: perfiles }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('recepciones_planta')
      .select('*, autorizo:usuarios!recepciones_planta_decision_autoriza_fkey(nombre), proveedor:proveedores(codigo, nombre, zona), producto:productos(nombre, recepcion_humedad_tope, recepcion_impurezas_tope, descuentos:descuentos_recepcion(factor, desde, descuento_pct), castigos:castigos_recepcion(rubro, tramos, maximo, obligatorio)), silo:silos(codigo, nombre)')
      .eq('id', id).maybeSingle(),
    basesDescuento(supabase),
    silosConSaldo(supabase),
    supabase.rpc('autorizan_recepcion'),
    supabase.rpc('perfiles_actuales'),
  ]);
  if (!data) notFound();
  const r = data as unknown as Recepcion & { autorizo?: { nombre: string } | null; producto: { nombre: string; recepcion_humedad_tope: number | null; recepcion_impurezas_tope: number | null;
    descuentos: { factor: string; desde: number; descuento_pct: number }[] | null;
    castigos: { rubro: string; tramos: unknown; maximo: number | null; obligatorio: boolean }[] | null } | null };
  if (r.estado !== 'en_planta' || r.anulada_en) redirect(`/produccion/recepciones/${id}`);

  const [{ data: habitual }, { data: codigo }] = await Promise.all([
    supabase.rpc('tara_habitual_placa', { p_placa: r.placa ?? '', p_excluir: r.id }),
    supabase.rpc('sugerir_codigo_recepcion', { p_producto: r.producto_id, p_fecha: hoyBolivia() }),
  ]);
  const h = (habitual as { mediana: number | null; viajes: number }[] | null)?.[0];
  const silo = silos.find((s) => s.id === r.silo_id);
  const entrada = r.entrada_en ?? r.fecha;
  const autorizan = (usuarios ?? []) as { id: string; nombre: string; perfil: string }[];
  // C2 · Decisión tomada en la entrada: aquí solo se muestra. Puede cambiarla quien autoriza (administración,
  // gerencia o producción: la misma regla que la base), con motivo.
  const tomada = esMateriaPrima(r.tipo) && r.decision
    ? { decision: r.decision, motivo: r.decision_motivo ?? null, autorizo: r.autorizo?.nombre ?? null, en: r.decision_en ?? null } : null;
  const puedeCambiar = !!tomada && autorizaDecisionRecepcion(normalizarPerfiles(perfiles));
  const castigosR = armarCastigos(r.producto?.castigos);
  const valores = valoresDe(r as unknown as Record<string, unknown>);
  const problemas = esMateriaPrima(r.tipo) ? problemasMuestra(castigosR.length ? gradoMuestra(castigosR, valores) : null, r.insectos_vivos ?? null, r.olor ?? null) : [];

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      <div className="rp-cabecera">
        <p className="rp-migas"><Link href="/produccion/recepciones">Producción › Recepciones</Link> › <span>Salida de {r.placa}</span></p>
        <h1>Salida del camión {r.placa} · 2ª pesada</h1>
        <p className="rp-bajada">{r.producto?.nombre} · {r.proveedor?.nombre} · entró {fechaHora(entrada)} · lleva {espera(entrada)} en planta</p>
      </div>
      {!permisos.registraRecepciones ? (
        <div className="mensaje-error">Las salidas las registran producción, almacén o el administrador.</div>
      ) : esperaCalidad(r) ? (
        <div className="mensaje-aviso">Falta la evaluación de Calidad: este camión todavía no puede descargar ni salir. <Link href={`/calidad/recepcion?r=${r.id}`}>Evaluar la muestra ›</Link></div>
      ) : (
        <>
          <section className="rp-tarjeta rp-entrada-resumen" aria-label="Datos de la entrada">
            <h2 className="rp-paso"><span className="rp-num verde">1</span><span><strong>Entrada</strong><small>1ª pesada registrada</small></span></h2>
            <dl className="ficha-datos">
              <div><dt>Peso bruto</dt><dd><strong>{kg(r.bruto_kg)}</strong></dd></div>
              <div><dt>Ticket de entrada</dt><dd>{r.ticket_entrada ?? '—'}</dd></div>
              <div><dt>Guía</dt><dd>{r.guia ?? '—'}</dd></div>
              <div><dt>{esMateriaPrima(r.tipo) ? 'Humedad · impurezas' : 'Humedad'}</dt><dd>{esMateriaPrima(r.tipo) ? `${pct(r.humedad_pct)} · ${pct(r.impurezas_pct)}` : pct(r.humedad_pct)}</dd></div>
              <div><dt>Silo</dt><dd>{r.silo?.codigo}{r.silo?.nombre ? ` · ${r.silo.nombre}` : ''}</dd></div>
            </dl>
          </section>
          {tomada && puedeCambiar && (
            <CambiarDecisionRecepcion accion={cambiarDecision.bind(null, r.id)} actual={tomada.decision} problemas={problemas} />
          )}
          <FormularioSalidaRecepcion
            accion={registrarSalida.bind(null, r.id)}
            datos={{
              tipo: r.tipo, placa: r.placa ?? '', brutoKg: Number(r.bruto_kg), humedad: Number(r.humedad_pct),
              impurezas: r.impurezas_pct == null ? null : Number(r.impurezas_pct), producto: r.producto?.nombre ?? '—',
              codigoLote: typeof codigo === 'string' ? codigo : '…',
              silo: silo ? { codigo: silo.codigo, capacidadKg: silo.capacidadKg, saldoKg: silo.saldoKg } : null,
              valores, olor: r.olor ?? null, insectos: r.insectos_vivos ?? null,
              entradaBoleta: r.pide_boleta ? r.entrada_en ?? null : null,
            }}
            castigos={castigosR}
            autorizan={autorizan}
            tomada={tomada}
            habitual={h && h.mediana != null && h.viajes > 0 ? { mediana: Number(h.mediana), viajes: h.viajes } : null}
            tolerancia={bases.toleranciaTara}
            rangoNeto={bases.rangoNeto}
            hoy={hoyBolivia()}
            tabla={armarTabla(r.producto?.descuentos, r.producto?.recepcion_humedad_tope ?? null, r.producto?.recepcion_impurezas_tope ?? null)}
            humedadBase={Number(r.humedad_base)}
            impurezasBase={Number(r.impurezas_base)}
          />
        </>
      )}
    </section>
    </>
  );
}
