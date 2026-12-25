import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import AvisoSaldoProvisional from '@/componentes/AvisoSaldoProvisional';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import BotonImprimir from '@/componentes/BotonImprimir';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { cargarPlan, metaAprobada } from '@/lib/planServidor';
import { hoyBolivia } from '@/lib/reportes';
import { SEMAFORO, diferenciaReferencia, entradasPorTipo, mermaYHisExt, pct, textoObservacion, type Balance } from '@/lib/balance';
import { duracionTexto, pctOee } from '@/lib/oee';
import { SELECT_PARTE, cambiosDespues, cumplimiento, disponibilidad, toneladasTexto, type ParteDiario } from '@/lib/parteDiario';
import { SELECT_TURNO, fechaLarga, horaBolivia, presentacionTexto, type Presentacion, type TurnoPlanta } from '@/lib/turnos';
import { aprobarParte, reabrirParte } from './acciones';
import { NombreEmpresa } from '@/componentes/EmpresaContexto';

export const dynamic = 'force-dynamic';

const kg = (n: number | null | undefined) => `${Math.round(Number(n ?? 0)).toLocaleString('es-BO')} kg`;
const ayerDe = (f: string) => new Date(Date.parse(`${f}T00:00:00Z`) - 86_400_000).toISOString().slice(0, 10);
const mananaDe = (f: string) => new Date(Date.parse(`${f}T00:00:00Z`) + 86_400_000).toISOString().slice(0, 10);

/** Producción → Parte diario (diseño Subframe «Parte diario - v1 escritorio»). */
export default async function PaginaParteDiario({ searchParams }: { searchParams: Promise<{ fecha?: string }> }) {
  const sp = await searchParams;
  const hoy = hoyBolivia();
  const fecha = /^\d{4}-\d{2}-\d{2}$/.test(sp.fecha ?? '') && sp.fecha! <= hoy ? sp.fecha! : hoy;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: bal, error }, { data: parteFila }, { data: tur }, { data: lin }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.rpc('balance_dia', { p_fecha: fecha }),
    supabase.from('partes_diarios').select(SELECT_PARTE).eq('fecha', fecha).maybeSingle(),
    supabase.from('turnos_planta').select(SELECT_TURNO).eq('fecha', fecha).order('abierto_en'),
    supabase.from('lineas_planta').select('id, producto_id'),
  ]);

  // T1a: el parte es el balance del día; lo ven administrador, producción y gerencia.
  if (!permisos.veBalance) redirect('/produccion');
  const titulo = `Parte diario · ${fechaLarga(fecha).replace(/^./, (c) => c.toUpperCase())}`;
  const cabecera = (estado: string) => (
    <div className="rp-cabecera rp-cabecera-fila pd-cabecera">
      <div>
        <p className="rp-migas no-imprimir"><Link href="/produccion">Producción</Link> › <Link href={`/produccion/turnos?fecha=${fecha}`}>Turnos</Link> › <span>Parte diario</span></p>
        <p className="pd-empresa solo-imprimir"><NombreEmpresa /> · Control de producción</p>
        <h1>{titulo}</h1>
        <p className="rp-bajada">{estado}</p>
      </div>
      <form className="rp-acciones no-imprimir" action="/produccion/parte">
        <label><span className="solo-lector">Fecha</span><input type="date" name="fecha" defaultValue={fecha} max={hoy} /></label>
        <button className="boton secundario boton-chico">Ver</button>
        <Link className="boton secundario" href={`/produccion/balance?fecha=${fecha}`}>Balance oficial</Link>
        <a className="boton secundario" href={`/produccion/parte/exportar?fecha=${fecha}`}>Excel</a>
        <BotonImprimir texto="Imprimir" />
      </form>
    </div>
  );
  if (error) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera('')}<div className="mensaje-error">{mensajeLectura('esta información', error)}</div></section></>;
  }

  const actuales = (bal ?? []) as Balance[];
  const parte = parteFila as unknown as ParteDiario | null;
  const aprobado = parte?.estado === 'aprobado';
  const lineas = aprobado ? parte!.copia.lineas : actuales;
  const turnos = (tur ?? []) as unknown as TurnoPlanta[];
  const abiertos = turnos.filter((t) => t.estado === 'abierto').length;
  const porAprobar = turnos.filter((t) => t.estado === 'cerrado').length;
  const cambiaron = aprobado ? cambiosDespues(parte!.copia.lineas, actuales) : [];

  // Meta del día del plan de producción (la misma que ve la tableta). Al aprobar queda en la copia.
  let metas: Record<string, number | null> = {};
  if (aprobado) metas = parte!.copia.metas ?? {};
  else if (actuales.length) {
    // Fase 2 del plan: la meta aprobada del día y la línea; sin plan aprobado, la calculada (con lo ya producido hoy).
    const plan = await cargarPlan(supabase);
    for (const l of (lin ?? []) as { id: string; producto_id: string | null }[]) {
      const aprobada = metaAprobada(plan.aprobado, fecha, l.id);
      if (aprobada != null) { metas[l.id] = Math.round(aprobada); continue; }
      const p = plan.planes.find((x) => x.producto.producto_id === l.producto_id);
      const d = p?.horizonte.find((x) => x.fecha === fecha);
      const lineasProducto = plan.lineas.filter((x) => x.producto_id === l.producto_id).length || 1;
      metas[l.id] = d ? (d.parada ? 0 : Math.round(d.metaKg / lineasProducto)) : null;
    }
  }

  const obs = lineas.map((b) => textoObservacion(b)).find(Boolean);
  const estado = turnos.length === 0 ? 'Sin turnos este día.'
    : [`${turnos.length - abiertos} turno${turnos.length - abiertos === 1 ? '' : 's'} cerrado${turnos.length - abiertos === 1 ? '' : 's'} de ${turnos.length}`,
       aprobado ? `aprobado por ${parte!.aprobador?.nombre ?? 'producción'} · ${horaBolivia(parte!.aprobado_en)}` : 'por aprobar',
       obs ? `balance ${obs.charAt(0).toLowerCase()}${obs.slice(1)}` : null].filter(Boolean).join(' · ');

  return (
    <>
    <AvisoLectura /><AvisoSaldoProvisional />
    <section className="rp-pagina pd-pagina">
      {cabecera(estado)}
      <p className="rp-dias no-imprimir">
        <Link href={`/produccion/parte?fecha=${ayerDe(fecha)}`}>‹ Día anterior</Link>
        {fecha < hoy && <Link href={`/produccion/parte?fecha=${mananaDe(fecha)}`}>Día siguiente ›</Link>}
        {fecha !== hoy && <Link href="/produccion/parte">Hoy</Link>}
      </p>

      {cambiaron.length > 0 && (
        <div className="mensaje-error" role="alert">
          <strong>Cambió después de aprobar:</strong> {cambiaron.join(' y ')}. Se muestran las cifras aprobadas; si deben corregirse, el administrador reabre el parte.
        </div>
      )}
      {parte?.estado === 'reabierto' && (
        <div className="mensaje-error pd-aviso">Parte reabierto: {parte.historial.at(-1)?.motivo}. Revise y vuelva a aprobar.</div>
      )}

      {lineas.length === 0 ? (
        <p className="vacio-catalogo">No hay turnos registrados este día. Las líneas los abren en Producción → Turnos.</p>
      ) : (
        <div className="pd-lineas">
          {lineas.map((b) => {
            const sem = SEMAFORO[b.semaforo];
            const mh = mermaYHisExt(b);
            const meta = metas[b.linea_id];
            const cumple = cumplimiento(Number(b.envasado_kg), meta);
            // T2c: disponibilidad con la duración real de los turnos; el parte aprobado antes de T2c usa la de 8 horas.
            const disp = b.oee?.disponibilidad_pct ?? disponibilidad(Number(b.parada_min), b.turnos);
            const tipos = entradasPorTipo(b);
            const soyas = tipos.filter((t) => t.clase === 'materia_prima');
            const soyaKg = soyas.reduce((s, t) => s + Number(t.kg), 0);
            return (
              <article key={b.linea_id} className="tarjeta pd-linea">
                <div className="pd-linea-cabeza">
                  <h2>{b.linea}</h2>
                  <span className={`rp-pildora ${sem.clase === 'amarillo' ? 'oro' : sem.clase}`}>
                    {b.semaforo === 'sin_datos' ? 'Balance sin datos' : b.semaforo === 'error_datos' ? 'Error de datos' : b.semaforo === 'incompleto' ? 'Balance incompleto' : b.semaforo === 'estimado' ? 'Balance estimado (corte quincenal)' : `Balance ${pct(diferenciaReferencia(b))}`}
                  </span>
                </div>
                <div className="pd-cifras">
                  <div className="pd-cifra pd-cifra-verde"><small>Envasado</small><strong>{toneladasTexto(Number(b.envasado_kg))}</strong>
                    <span>{meta == null ? 'sin meta en el plan' : meta === 0 ? 'día de parada en el plan' : `meta ${toneladasTexto(meta)} · ${cumple} %`}</span></div>
                  <div className="pd-cifra"><small>Rendimiento</small><strong>{pct(b.rendimiento_pct, 1)}</strong>
                    <span>{b.transferido_pct != null ? `+ ${pct(b.transferido_pct, 1)} a harina` : b.entradas.aditivos_kg > 0 ? `solo soya ${pct(b.rendimiento_soya_pct, 1)}` : `${b.turnos} turno${b.turnos === 1 ? '' : 's'}`}</span></div>
                  <div className="pd-cifra"><small>Disponibilidad</small><strong>{disp == null ? '—' : pct(disp, 1)}</strong>
                    <span>{b.oee ? `${duracionTexto(Number(b.oee.no_planificada_min) + Number(b.oee.externa_min))} de parada · OEE ${pctOee(b.oee.oee)}` : `${b.parada_min} min de parada`}</span></div>
                </div>
                <dl className="pd-filas">
                  {tipos.length === 0 && <div><dt>Soya consumida</dt><dd>{kg(0)}</dd></div>}
                  {tipos.map((t) => (
                    <div key={`${t.clase}-${t.producto}`} className={t.no_marcado ? 'pd-fila-aviso' : undefined}>
                      <dt>{t.clase === 'subproducto' && !t.producto_id ? 'Subproducto recibido' : t.producto}{t.no_marcado && <small> · no marcado para esta línea</small>}</dt>
                      <dd>{kg(t.kg)}{t.clase === 'materia_prima' && soyas.length > 1 && soyaKg > 0 ? ` · ${Math.round((Number(t.kg) / soyaKg) * 100)} %` : ''}</dd></div>
                  ))}
                  {b.envasado.map((e) => (
                    <div key={`${e.producto}-${e.presentacion}`}><dt>{e.producto} · {presentacionTexto(e.presentacion as Presentacion)}</dt>
                      <dd>{e.unidades ? `${Number(e.unidades).toLocaleString('es-BO')} · ` : ''}{kg(e.kg)}</dd></div>
                  ))}
                  {b.transferido_kg > 0 && <div><dt>Subproducto a silo</dt><dd>{kg(b.transferido_kg)}</dd></div>}
                  <div><dt>Descarte{b.mermas.length ? ` · ${[...new Set(b.mermas.flatMap((m) => m.motivos.map((x) => x.motivo ?? '')))].filter(Boolean).slice(0, 3).join(', ').toLowerCase()}` : ''}</dt>
                    <dd>{kg(mh.perdidaKg)}{mh.perdidaPct != null ? ` · ${pct(mh.perdidaPct, 1)} de lo que entró` : ''}</dd></div>
                  <div><dt>HIS-EXT · aprovechado a silo</dt>
                    <dd>{kg(mh.hisExtKg)}{mh.hisExtPct != null ? ` · ${pct(mh.hisExtPct, 1)} de lo que entró` : ''}</dd></div>
                  {b.merma_destino && Number(b.merma_destino.reproceso_kg) > 0 && (
                    <div><dt>Reproceso · vuelve a la línea</dt><dd>{kg(b.merma_destino.reproceso_kg)}</dd></div>
                  )}
                  <div><dt>Energía</dt><dd>{b.kwh == null ? '—' : `${Math.round(Number(b.kwh)).toLocaleString('es-BO')} kWh${b.kwh_t != null ? ` · ${Number(b.kwh_t).toLocaleString('es-BO')} kWh/t` : ''}`}</dd></div>
                </dl>
              </article>
            );
          })}
        </div>
      )}

      {turnos.length > 0 && (
        <div className="pd-pie">
          <div className="tarjeta pd-novedades">
            <h2>Tres novedades del día</h2>
            {aprobado ? (
              parte!.novedades.length ? <ol>{parte!.novedades.map((n, i) => <li key={i}>{n}</li>)}</ol> : <p className="ayuda">Sin novedades.</p>
            ) : permisos.apruebaTurnos ? (
              <FormularioAccion accion={aprobarParte.bind(null, fecha, metas)} boton={`Aprobar parte del ${fechaLarga(fecha).replace(/^\S+\s/, '')}`} claseBoton="boton pd-aprobar">
                {[1, 2, 3].map((i) => (
                  <label key={i} className="pd-novedad"><span>{i}</span>
                    <input name={`novedad${i}`} maxLength={300} defaultValue={parte?.novedades[i - 1] ?? ''} placeholder={i === 3 ? 'Tercera novedad (opcional)' : 'Escriba una novedad del día'} /></label>
                ))}
                <p className="ayuda">
                  {abiertos > 0 ? `Hay ${abiertos} turno${abiertos === 1 ? '' : 's'} abierto${abiertos === 1 ? '' : 's'}: no se puede aprobar todavía.`
                    : `Se guarda una copia de estas cifras.${porAprobar ? ` También se aprueban los ${porAprobar} turno${porAprobar === 1 ? '' : 's'} cerrado${porAprobar === 1 ? '' : 's'} que faltan.` : ''}`}
                </p>
              </FormularioAccion>
            ) : <p className="ayuda">Producción escribe las novedades al aprobar el día.</p>}
            {turnos.some((t) => t.novedades) && (
              <p className="pd-turnos-novedades">Novedades de los turnos: {turnos.filter((t) => t.novedades).map((t) => `${t.turno?.nombre} ${t.linea?.nombre?.toLowerCase()} «${t.novedades}»`).join(' · ')}</p>
            )}
          </div>
          {aprobado && permisos.esAdmin && (
            <details className="agregar panel-nuevo no-imprimir pd-reabrir">
              <summary><span className="si-cerrado">Reabrir parte</span><span className="si-abierto"><strong>Reabrir parte</strong><span>La copia aprobada queda en el historial.</span></span></summary>
              <FormularioAccion accion={reabrirParte.bind(null, fecha)} boton="Reabrir" claseBoton="boton secundario" cancelar>
                <label>Motivo <Req /><textarea name="motivo" required rows={3} maxLength={300} placeholder="Ej. Faltó pesar una merma del turno noche" /></label>
              </FormularioAccion>
            </details>
          )}
        </div>
      )}
      <p className="ayuda solo-imprimir">Balance: diferencia no explicada del día por línea{lineas.some((b) => b.base_seca) ? ' (harina en materia seca)' : ''}. Impreso el {fechaLarga(hoy)}.</p>
    </section>
    </>
  );
}
