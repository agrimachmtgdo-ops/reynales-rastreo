import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import BotonImprimir from '@/componentes/BotonImprimir';
import SubirComprobanteEstiba from '@/componentes/SubirComprobanteEstiba';
import { subirComprobanteEstiba } from '../../acciones';
import { anticiposVigentes, bs, cifra, montoEnLetras, sacosDe, sumarUnidades, TEXTO_MEDIO, textoAjuste, textoSemana, textoTrabajos, textoUnidades } from '@/lib/estiba';
import { cargarLiquidacionCuadrilla, semanaYCuadrilla } from '@/lib/estibaServidor';

export const dynamic = 'force-dynamic';

const zona = { timeZone: 'America/La_Paz' } as const;
const fechaLarga = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { ...zona, day: 'numeric', month: 'long', year: 'numeric' });
const diaMes = (iso: string) => new Date(iso).toLocaleDateString('es-BO', { ...zona, day: 'numeric', month: 'short' }).replace('.', '');
const ahora = () => new Date().toLocaleString('es-BO', { ...zona, day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' });

/** P3 · Recibo de pago de estiba imprimible (diseño «Estiba - v3 recibo imprimible»). */
export default async function PaginaReciboEstiba({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const pedido = semanaYCuadrilla(await searchParams);
  if (!pedido) notFound();
  const { semana, cuadrilla } = pedido;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.manejaDineroEstiba) notFound();
  const { error, fila } = await cargarLiquidacionCuadrilla(supabase, semana, cuadrilla);
  if (!error && !fila) notFound();
  if (error || !fila) return <section className="pagina-almacen"><p className="mensaje-error">No se pudo cargar la liquidación: {error}</p></section>;

  const pago = fila.pago ?? null;
  const borrador = fila.estado !== 'aprobada' && fila.estado !== 'pagada';
  const total = Number(fila.total ?? 0);
  const unidades = sumarUnidades(fila.detalle.map((d) => d.unidades));
  // M3: el recibo de un pago usa el nombre y el jefe del día del pago, aunque después se renombre la cuadrilla.
  const nombre = pago?.cuadrilla_nombre ?? fila.nombre;
  const jefe = pago?.cuadrilla_jefe ?? fila.jefe;
  const recibio = pago?.recibio ?? jefe;
  const porFirmar = !!pago && !pago.comprobante && Number(pago.total) > 0;
  const ci = pago?.recibio_ci ?? null;
  const anticipos = anticiposVigentes(fila.anticipos);
  const saldoAnterior = Number(fila.saldo_anterior ?? 0);
  const saldo = Number(fila.saldo ?? 0);

  return (
    <section className="pagina-recibo-estiba">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/almacen/estiba?semana=${semana}`}>‹ Volver a Estiba</Link>
        <div className="acciones-empaque">
          {fila.estado === 'aprobada' && <Link className="boton secundario" href={`/almacen/estiba/pagar?semana=${semana}&cuadrilla=${cuadrilla}`}>Registrar pago</Link>}
          {pago?.comprobante && <a className="boton secundario" href={`/almacen/estiba/comprobante/${pago.id}`} target="_blank" rel="noreferrer">Ver comprobante</a>}
          {pago?.comprobante && permisos.esAdmin && <SubirComprobanteEstiba tipo="pago" id={pago.id} semana={semana} cuadrilla={cuadrilla} guardar={subirComprobanteEstiba} cambiar />}
          <BotonImprimir principal texto="Imprimir / PDF" />
        </div>
      </div>
      {borrador && <p className="clave-aviso no-imprimir">La semana todavía no está aprobada: este recibo es un borrador y sus montos pueden cambiar.</p>}
      {!borrador && !pago && <p className="clave-aviso no-imprimir">Borrador sin número: el recibo para firmar se imprime después de registrar el pago, con su número EST.</p>}
      {porFirmar && pago && (
        <div className="aviso-por-firmar no-imprimir" role="status">
          <div><strong>Por firmar</strong><span>1. Imprima este recibo con su número {pago.numero}. 2. Hágalo firmar por {recibio}. 3. Suba la foto.</span></div>
          <SubirComprobanteEstiba tipo="pago" id={pago.id} semana={semana} cuadrilla={cuadrilla} guardar={subirComprobanteEstiba} />
        </div>
      )}
      {(fila.anulados ?? []).length > 0 && (
        <p className="nota-estimado no-imprimir">Pagos anulados de esta semana: {(fila.anulados ?? []).map((a) => `${a.numero ?? 'sin número'} (${a.motivo ?? 'sin motivo'})`).join(' · ')}.</p>
      )}

      <article className="hoja-recibo-estiba">
        <header className="cabeza-recibo">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/logo.png" alt="Industrias Reynales" className="logo-recibo" />
          <div>
            <h1>{borrador ? 'Borrador de recibo de estiba' : 'Recibo de pago de estiba'}</h1>
            <strong className="numero-recibo">{pago?.numero ? `N.º ${pago.numero}` : 'N.º se asigna al registrar el pago'}</strong>
            <span className="detalle">{pago?.fecha_pago ? `Fecha de pago: ${fechaLarga(pago.fecha_pago)}` : 'Fecha de pago: ____________'}
              {pago?.medio ? ` · ${TEXTO_MEDIO[pago.medio]}${pago.referencia ? ` N.º ${pago.referencia}` : ''}` : ''}</span>
          </div>
        </header>

        <div className="datos-recibo">
          <div><span className="rotulo">Cuadrilla</span><strong>{nombre}</strong><span>Jefe: {jefe}{ci && recibio === jefe ? ` · C.I. ${ci}` : ''}</span></div>
          <div><span className="rotulo">Semana</span><strong>{textoSemana(semana)} de {semana.slice(0, 4)}</strong>
            <span>{fila.camiones} {fila.camiones === 1 ? 'camión' : 'camiones'} · {textoUnidades(unidades)}</span></div>
        </div>

        <table className="tabla-recibo">
          <thead><tr><th>Camión y fecha de carga</th><th className="numero">Sacos</th><th className="numero">Adicionales</th><th className="numero">Importe</th></tr></thead>
          <tbody>
            {fila.detalle.map((d, i) => (
              <tr key={`${d.asignacion_id ?? 'x'}-${i}`}>
                <td>{d.placa ?? 'Camión'} · {diaMes(d.fin_carga)}{d.compartido_con ? ` (relevo con ${d.compartido_con})` : ''}</td>
                <td className="numero">{sacosDe(d.unidades) ? cifra(sacosDe(d.unidades)) : textoUnidades(d.unidades)}</td>
                <td className="numero">{d.trabajos?.length ? textoTrabajos(d.trabajos) : '—'}</td>
                <td className="numero">{bs(d.monto)}</td>
              </tr>
            ))}
            {(fila.diferencias ?? []).map((d, i) => (
              <tr key={`dif-${i}`} className="fila-extra">
                <td colSpan={3}>Diferencia de la semana del {textoSemana(d.semana_origen)}{d.placa ? ` · ${d.placa}` : ''} (cambio después del cierre)</td>
                <td className="numero">{d.monto >= 0 ? '+' : '−'} {bs(Math.abs(Number(d.monto)))}</td>
              </tr>
            ))}
            {(fila.ajustes ?? []).map((a) => (
              <tr key={a.id} className="fila-extra">
                <td colSpan={3}>{textoAjuste(a)}</td>
                <td className="numero">{a.monto >= 0 ? '+' : '−'} {bs(Math.abs(Number(a.monto)))}</td>
              </tr>
            ))}
            {saldoAnterior < 0 && (
              <tr className="fila-extra"><td colSpan={3}>Saldo en contra de semanas anteriores (anticipos mayores a lo ganado)</td><td className="numero">− {bs(-saldoAnterior)}</td></tr>
            )}
            {anticipos.map((a) => (
              <tr key={a.id} className="fila-extra">
                <td colSpan={3}>Menos anticipo {a.numero} del {a.fecha.split('-').reverse().join('/')}</td>
                <td className="numero">− {bs(Number(a.monto))}</td>
              </tr>
            ))}
          </tbody>
          <tfoot><tr><th colSpan={3}>Total recibido</th><td className="numero"><strong>{bs(total)}</strong></td></tr></tfoot>
        </table>

        <p>Son: {montoEnLetras(total)}.</p>
        <p className="declaracion-recibo">Recibo por mí y por mi cuadrilla el importe indicado por el servicio de estiba de la semana. {saldo < 0
          ? ` Los anticipos recibidos pasan lo ganado: queda un saldo en contra de ${bs(-saldo)} que se descontará en la próxima semana.`
          : ' Declaro que no queda saldo pendiente por esta semana.'}</p>
        {pago?.nota && <p className="detalle">Nota: {pago.nota}</p>}

        <div className="firmas-recibo">
          <div><strong>{recibio}</strong><span>{recibio === jefe ? 'Jefe de cuadrilla' : 'Recibió'} · C.I. {ci ?? '______________'}</span></div>
          <div><strong>Entregué conforme</strong><span>Nombre y firma · Industrias Reynales</span></div>
        </div>
        <p className="pie-recibo">Cerró: {fila.cerrada_por ?? '—'} · Aprobó: {fila.aprobada_por ?? '—'}{pago?.pagada_por ? ` · Registró el pago: ${pago.pagada_por}` : ''} · Generado por el sistema de despacho el {ahora()}</p>
      </article>
    </section>
  );
}
