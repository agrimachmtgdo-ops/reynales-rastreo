import Link from 'next/link';
import { notFound } from 'next/navigation';
import { decideAcopio, veLiquidacionAcopio } from '@/lib/perfiles';
import { formatoHora } from '@/lib/tipos';
import { numeroTexto } from '@/lib/acopioCalidad';
import { fechaCorta, montoTexto, numeroLiquidacion, textoEstadoLiquidacion, type Moneda } from '@/lib/acopioLiquidacion';
import { leerLiquidacion } from '@/lib/acopioLiquidacionServidor';
import { centavosTexto, ORIGENES_PLAZO, textoPlazoPago, venceDesdeAprobacion } from '@/lib/acopioPagos';
import { PasoLiquidacion, ResolverAlerta, TablaLineas } from '@/componentes/AccionesLiquidacion';
import { CambiarPlazoLiquidacion } from '@/componentes/AccionesPagosAcopio';
import { cambiarEstadoLiquidacion, resolverAlerta } from '../../accionesLiquidacion';
import { cambiarPlazoLiquidacion } from '../../accionesPagos';
import { CabeceraAcopio, contextoAcopio, EstadoLiquidacion, SinAcopio } from '../../comun';

export const dynamic = 'force-dynamic';

const AVISOS: Record<string, string> = {
  calculada: 'Liquidación calculada y guardada en borrador.',
  enviar: 'Enviada a revisión.',
  devolver: 'Devuelta a borrador.',
  aprobar: 'Aprobada: los importes quedan fijos.',
  anular: 'Liquidación anulada: sus microlotes se pueden volver a liquidar.',
};
const EVENTOS: Record<string, string> = {
  preparada: 'Preparada', recalculada: 'Recalculada', enviada: 'Enviada a revisión', devuelta: 'Devuelta a borrador', aprobada: 'Aprobada', anulada: 'Anulada',
  alerta: 'Aviso: cambió un microlote', alerta_resuelta: 'Aviso resuelto', plazo: 'Plazo de pago cambiado',
};

/** Fase 1 · C · Detalle de una liquidación: líneas por microlote, totales, historia y los pasos que le tocan al usuario. */
export default async function PaginaLiquidacion({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ ok?: string }> }) {
  const [{ id }, sp] = await Promise.all([params, searchParams]);
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <SinAcopio activo={activo} ve={ve} />;
  if (!veLiquidacionAcopio(permisos)) {
    return (
      <section className="rp-pagina">
        <CabeceraAcopio titulo="Liquidación" seccion="liquidaciones" permisos={permisos} bajada="" />
        <div className="mensaje-error" role="alert">Las liquidaciones las ven producción, gerencia y el administrador.</div>
      </section>
    );
  }
  const [l, { data: usuario }] = await Promise.all([leerLiquidacion(supabase, id), supabase.auth.getUser()]);
  if (!l) notFound();
  // Fase 1 · D · Cuenta por pagar de una liquidación aprobada (sin la migración de la Parte D, o sin cuenta: nada).
  const cuenta = l.estado === 'aprobada' || l.estado === 'anulada'
    ? (((await supabase.rpc('cuentas_pagar_productor_acopio', { p_proveedor: l.productor.id })).data ?? []) as
      { liquidacion_id: string; moneda: Moneda; monto_cts: number | string; saldo_cts: number | string; vence_el: string | null; estado: string }[])
      .find((c) => c.liquidacion_id === l.id) ?? null
    : null;
  const pagado = cuenta ? Number(cuenta.monto_cts) - Number(cuenta.saldo_cts) : 0;
  const yo = usuario.user?.id ?? null;
  const decide = decideAcopio(permisos);
  // Separación de funciones: quien preparó, recalculó o envió a revisión no aprueba (el administrador sí, y queda marcado).
  const preparoYo = !!yo && (yo === l.preparado.id || yo === l.calculado.id || yo === l.enviado?.id);
  const aprueba = decide && (permisos.esAdmin || !preparoYo);
  const abiertas = l.alertas.filter((a) => !a.resuelta);
  const otra: Moneda = l.moneda === 'USD' ? 'BOB' : 'USD';
  const activas = l.lineas.filter((x) => x.activa);
  // Vencimiento de la cuenta: el de la cuenta si ya existe; si no, el que dará el plazo de la liquidación al aprobarla.
  const vence = cuenta?.vence_el ?? (l.aprobado && l.plazo ? venceDesdeAprobacion(l.aprobado.en, l.plazo.dias) : null);
  return (
    <section className="rp-pagina">
      <CabeceraAcopio titulo={`Liquidación ${numeroLiquidacion(l.numero)}`} seccion="liquidaciones" permisos={permisos}
        bajada={`${l.productor.nombre} (${l.productor.codigo}) · ${fechaCorta(l.fecha)} · ${textoEstadoLiquidacion(l.estado)}`}
        acciones={<a className="boton secundario" href={`/acopio/liquidaciones/${l.id}/pdf`} target="_blank" rel="noreferrer">PDF</a>} />
      {sp.ok && AVISOS[sp.ok] && <div className="mensaje-ok" role="status">{AVISOS[sp.ok]}</div>}
      <div className="rp-cifras">
        <div><small>Total</small><strong>{montoTexto(l.total, l.moneda)}</strong><span>{montoTexto(l.total_otra_moneda, otra)}</span></div>
        <div><small>Kg liquidados</small><strong>{numeroTexto(l.total_kg)} kg</strong><span>{activas.length} microlote(s) · {l.boletas.length} boleta(s)</span></div>
        <div><small>Tipo de cambio</small><strong>{numeroTexto(l.tipo_cambio)}</strong>
          <span>{l.tipo_cambio_fuente === 'manual'
            ? `Escrito a mano: ${l.tipo_cambio_motivo ?? '—'}`
            : `Cargado del ${l.tipo_cambio_fecha ? fechaCorta(l.tipo_cambio_fecha) : '—'}`}</span>
          {l.tipo_cambio_fuente === 'manual' && (
            <span>{l.tipo_cambio_oficial != null && l.tipo_cambio_oficial_fecha
              ? `Oficial: ${numeroTexto(l.tipo_cambio_oficial)} (del ${fechaCorta(l.tipo_cambio_oficial_fecha)})` : 'Sin tipo de cambio oficial cargado'}</span>
          )}</div>
        <div><small>Estado</small><strong><EstadoLiquidacion estado={l.estado} /></strong><span>{l.aprobado ? `Aprobó ${l.aprobado.nombre}` : `Preparó ${l.preparado.nombre}`}</span></div>
        {l.plazo && (
          <div><small>Plazo de pago</small><strong>{textoPlazoPago(l.plazo.dias)}</strong>
            <span>{l.plazo.origen === 'manual' ? `Cambiado por gerencia: ${l.plazo.motivo ?? '—'}` : `Según el ${ORIGENES_PLAZO[l.plazo.origen]}`}</span>
            {l.aprobado && l.plazo.dias != null && vence && <span>Vence el {fechaCorta(vence)}</span>}
            {!l.aprobado && l.plazo.dias != null && <span>{l.plazo.dias === 0 ? 'Vence el día que se apruebe' : `Vence ${l.plazo.dias} día(s) después de aprobarla`}</span>}</div>
        )}
      </div>
      {decide && l.plazo && (l.estado === 'borrador' || l.estado === 'en_revision') && (
        <CambiarPlazoLiquidacion accion={cambiarPlazoLiquidacion} id={l.id} plazo={l.plazo.dias} />
      )}
      {abiertas.length > 0 && (
        <div className="mensaje-error" role="alert">
          <strong>{l.estado === 'aprobada' ? 'Atención: cambió un microlote de esta liquidación después de aprobarla.' : 'Atención: cambió un microlote de esta liquidación.'}</strong>
          {l.estado === 'en_revision' && ' No se puede aprobar mientras haya avisos sin resolver: devuélvala a borrador y recalcúlela, o gerencia resuelve el aviso con motivo.'}
          <ul>{abiertas.map((a) => (
            <li key={a.id}>{a.texto} <small>({formatoHora(a.en)})</small>{' '}
              {decide && <ResolverAlerta accion={resolverAlerta} id={l.id} alerta={a.id} />}</li>
          ))}</ul>
        </div>
      )}
      {l.tipo_cambio_aviso && <div className="mensaje-error" role="note">{l.tipo_cambio_aviso}</div>}
      {l.sinSeparacion && (
        <div className="mensaje-error" role="note">Sin separación de funciones: la aprobó el administrador, que también la preparó, recalculó o envió a revisión.</div>
      )}
      {l.anulada && <div className="mensaje-error" role="note">Anulada por {l.anulada.nombre} el {formatoHora(l.anulada.en)}: {l.anulada.motivo}</div>}
      {l.observaciones && <p className="rp-ayuda">Observaciones: {l.observaciones}</p>}
      {cuenta && cuenta.estado === 'vigente' && (
        <p className="rp-ayuda">Cuenta por pagar: saldo {centavosTexto(Number(cuenta.saldo_cts), cuenta.moneda)} de {centavosTexto(Number(cuenta.monto_cts), cuenta.moneda)}
          {cuenta.vence_el ? ` · vence el ${fechaCorta(cuenta.vence_el)}` : ''} · <Link href={`/acopio/cuentas/${l.productor.id}`}>Cuenta del productor</Link></p>
      )}

      <div className="rp-fila">
        {l.estado === 'borrador' && (
          <>
            <Link className="boton secundario" href={`/acopio/liquidaciones/nueva?id=${l.id}`}>Recalcular</Link>
            <PasoLiquidacion accion={cambiarEstadoLiquidacion} id={l.id} paso="enviar" boton="Enviar a revisión"
              ayuda="Se vuelve a calcular: si cambió algún precio, regla, calidad o microlote, hay que recalcularla antes." />
          </>
        )}
        {l.estado === 'en_revision' && (
          <>
            {aprueba && (
              <PasoLiquidacion accion={cambiarEstadoLiquidacion} id={l.id} paso="aprobar" boton="Aprobar"
                ayuda="Al aprobar se vuelve a calcular y los importes quedan fijos (los cambios de precios o reglas posteriores ya no la tocan)." />
            )}
            {decide && !aprueba && <p className="rp-ayuda">Usted la preparó, la recalculó o la envió a revisión: la aprueba otra persona de gerencia o el administrador.</p>}
            {!decide && <p className="rp-ayuda">La aprueban gerencia o el administrador.</p>}
            <PasoLiquidacion accion={cambiarEstadoLiquidacion} id={l.id} paso="devolver" boton="Devolver a borrador" motivo
              ayuda="Vuelve a borrador para corregirla o recalcularla." />
          </>
        )}
        {(l.estado === 'borrador' || l.estado === 'en_revision' || (l.estado === 'aprobada' && decide)) && (
          <PasoLiquidacion accion={cambiarEstadoLiquidacion} id={l.id} paso="anular" boton="Anular" motivo peligro
            ayuda={l.estado === 'aprobada' ? `Una liquidación aprobada se anula con motivo; sus microlotes quedan libres para otra liquidación.${pagado > 0 ? ' Tiene pagos o anticipos aplicados: no se anula hasta que gerencia anule esos pagos o sus aplicaciones (Pagos a productores).' : ''}` : 'Queda anulada con su motivo; sus microlotes quedan libres para otra liquidación.'} />
        )}
      </div>

      {l.alertas.some((a) => a.resuelta) && (
        <div className="rp-tarjeta rp-seccion">
          <div className="rp-seccion-titulo"><strong>Avisos resueltos</strong></div>
          <ul>{l.alertas.filter((a) => a.resuelta).map((a) => (
            <li key={a.id}>{a.texto} · Resuelto por {a.resuelta!.nombre} el {formatoHora(a.resuelta!.en)}: {a.resuelta!.motivo}</li>
          ))}</ul>
        </div>
      )}

      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Líneas</strong>
          <small>Cada microlote con el calibre que se paga, el precio vigente en la fecha de su boleta y los descuentos. Cada línea se redondea a 2 decimales y el total es su suma.</small></div>
        <TablaLineas lineas={l.lineas} moneda={l.moneda} />
      </div>

      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Boletas</strong></div>
        <ul>{l.boletas.map((b) => <li key={b.id}><Link href={`/acopio/${b.id}`}>Boleta {b.numero}</Link> · {fechaCorta(b.fecha)} · {numeroTexto(b.neto_kg)} kg neto</li>)}</ul>
      </div>

      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Historia</strong></div>
        <div className="tabla-desplazable">
          <table className="tabla-importar">
            <thead><tr><th>Cuándo</th><th>Qué</th><th>Quién</th><th>Detalle</th></tr></thead>
            <tbody>
              {l.eventos.map((e) => (
                <tr key={e.id}>
                  <td>{formatoHora(e.en)}</td>
                  <td>{EVENTOS[e.evento] ?? e.evento}</td>
                  <td>{e.usuario}</td>
                  <td>{e.evento === 'plazo' && <>{textoPlazoPago(e.detalle.antes == null ? null : Number(e.detalle.antes))} → {textoPlazoPago(e.detalle.despues == null ? null : Number(e.detalle.despues))}<br /></>}
                    {e.motivo ?? (e.detalle.total != null ? `Total ${montoTexto(Number(e.detalle.total), String(e.detalle.moneda ?? l.moneda))}` : '')}
                    {e.evento === 'aprobada' && e.detalle.sin_separacion === true && <><br /><strong className="rojo">Sin separación de funciones</strong></>}
                    {e.evento === 'aprobada' && Array.isArray(e.detalle.cambios_desde_preparacion) && e.detalle.cambios_desde_preparacion.length > 0 && (
                      <><br /><small className="rp-ayuda">{e.detalle.cambios_desde_preparacion.length} cambio(s) de precios o reglas desde que se preparó</small></>
                    )}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>
    </section>
  );
}
