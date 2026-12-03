import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { horaCorta } from '@/lib/inspeccion';
import { bs, cifra, sacosDe, sumaDiferencias, textoSemana, textoUnidades } from '@/lib/estiba';
import { cargarLiquidacionCuadrilla, semanaYCuadrilla } from '@/lib/estibaServidor';
import FormularioPagoEstiba from '@/componentes/FormularioPagoEstiba';
import { registrarPagoEstiba } from '../../acciones';

export const dynamic = 'force-dynamic';

/** P3 · Registrar el pago de la semana aprobada de una cuadrilla (diseño «Estiba - v3 registrar pago»). */
export default async function PaginaPagarEstiba({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const pedido = semanaYCuadrilla(await searchParams);
  if (!pedido) notFound();
  const { semana, cuadrilla } = pedido;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCostos) notFound();
  const [{ error, fila }, { data: ciData }] = await Promise.all([
    cargarLiquidacionCuadrilla(supabase, semana, cuadrilla),
    supabase.from('pagos_estiba').select('recibio_ci').eq('cuadrilla_id', cuadrilla).not('recibio_ci', 'is', null)
      .order('pagada_en', { ascending: false }).limit(1),
  ]);
  if (!error && !fila) notFound();
  const volver = `/almacen/estiba?semana=${semana}`;
  const reciboHref = `/almacen/estiba/recibo?semana=${semana}&cuadrilla=${cuadrilla}`;
  const hoy = hoyBolivia();

  const encabezado = (
    <nav className="migas-ficha" aria-label="Ruta"><Link href="/almacen">Almacén</Link><span aria-hidden="true">›</span>
      <Link href={volver}>Estiba</Link><span aria-hidden="true">›</span><span>Registrar pago</span></nav>
  );
  if (error || !fila) return <section className="pagina-almacen">{encabezado}<p className="mensaje-error">No se pudo cargar la liquidación: {error}</p></section>;
  if (fila.estado !== 'aprobada') {
    return (
      <section className="pagina-almacen pagina-pago-estiba">{encabezado}
        <h1>{fila.nombre} · semana del {textoSemana(semana)}</h1>
        <p className="clave-aviso">{fila.estado === 'pagada' ? 'Esta semana ya está pagada.' : 'Solo se paga una semana cerrada y aprobada (gerencia o administrador).'}</p>
        <p><Link className="boton secundario" href={fila.estado === 'pagada' ? reciboHref : volver}>{fila.estado === 'pagada' ? 'Ver el recibo' : 'Volver a Estiba'}</Link></p>
      </section>
    );
  }

  const total = Number(fila.total ?? 0);
  const trabajos = Number(fila.monto_trabajos ?? 0);
  const base = Number(fila.monto ?? 0) - trabajos;
  const sacos = sacosDe(fila.unidades);
  return (
    <section className="pagina-almacen pagina-pago-estiba">
      {encabezado}
      <div className="tarjeta-pago-estiba">
        <header className="cabeza-pago-estiba">
          <span className="paso-pago">Paso 4 · Registrar pago</span>
          <h1>{fila.nombre} · semana del {textoSemana(semana)}</h1>
          <p className="detalle">Aprobada{fila.aprobada_por ? ` por ${fila.aprobada_por}` : ''}{fila.aprobada_en ? ` el ${horaCorta(fila.aprobada_en)}` : ''}. Al guardar, la semana queda Pagada y no cambia más.</p>
        </header>
        <div className="cuerpo-pago-estiba">
          <FormularioPagoEstiba semana={semana} cuadrilla={cuadrilla} total={total} jefe={fila.jefe} ciSugerido={(ciData?.[0] as { recibio_ci: string } | undefined)?.recibio_ci ?? null}
            hoy={hoy} reciboHref={reciboHref} registrar={registrarPagoEstiba} />
          <aside className="resumen-pago-estiba" aria-label="Resumen de la semana">
            <span className="titulo-resumen">Resumen de la semana</span>
            <dl>
              <div><dt>Base · {sacos ? `${cifra(sacos)} sacos` : textoUnidades(fila.unidades)} · {fila.camiones} {fila.camiones === 1 ? 'camión' : 'camiones'}</dt><dd>{bs(base)}</dd></div>
              {trabajos !== 0 && <div><dt>Trabajos adicionales</dt><dd className="texto-ok">+ {bs(trabajos)}</dd></div>}
              {(fila.diferencias ?? []).map((d, i) => (
                <div key={`d${i}`}><dt>Diferencia semana del {textoSemana(d.semana_origen)}{d.placa ? ` · ${d.placa}` : ''}</dt>
                  <dd className={d.monto >= 0 ? 'texto-ok' : 'texto-descuento'}>{d.monto >= 0 ? '+' : '−'} {bs(Math.abs(Number(d.monto)))}</dd></div>
              ))}
              {(fila.ajustes ?? []).map((a) => (
                <div key={a.id}><dt>{a.monto > 0 ? 'Extra' : 'Descuento'}: {a.motivo}</dt>
                  <dd className={a.monto >= 0 ? 'texto-ok' : 'texto-descuento'}>{a.monto >= 0 ? '+' : '−'} {bs(Math.abs(Number(a.monto)))}</dd></div>
              ))}
              <div className="total-resumen"><dt>A pagar</dt><dd>{bs(total)}</dd></div>
            </dl>
            {sumaDiferencias(fila) !== 0 && <p className="ayuda-campo">Incluye cambios de semanas anteriores hechos después de su cierre.</p>}
            <div className="pasos-quien">
              <strong>Quién hizo cada paso</strong>
              <span>Cerró: {fila.cerrada_por ?? '—'}{fila.cerrada_en ? ` · ${horaCorta(fila.cerrada_en)}` : ''}</span>
              <span>Aprobó: {fila.aprobada_por ?? '—'}{fila.aprobada_en ? ` · ${horaCorta(fila.aprobada_en)}` : ''}</span>
              <span>Paga: usted · queda en el historial</span>
            </div>
          </aside>
        </div>
      </div>
    </section>
  );
}
