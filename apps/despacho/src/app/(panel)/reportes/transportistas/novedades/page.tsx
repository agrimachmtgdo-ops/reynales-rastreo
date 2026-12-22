import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import { sumarDias, VENTANA_DIAS } from '@/lib/evaluacion';
import { NOMBRE_RESPONSABLE_NOVEDAD, type NovedadEntrega } from '@/lib/novedades';
import NavReportes from '@/componentes/NavReportes';
import ResponsableNovedad from '@/componentes/ResponsableNovedad';

export const dynamic = 'force-dynamic';

const hora = (iso: string) => new Date(iso).toLocaleString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' });
const kg = (n: number | null) => (n == null ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`);

/** R3a: novedades de entrega y de transbordo de los últimos 90 días, con quién responde por cada una. */
export default async function PaginaNovedades({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCostos) notFound();
  const hasta = hoyBolivia();
  const desde = sumarDias(hasta, -(VENTANA_DIAS - 1));
  const todas = sp.ver === 'todas';
  const { data, error } = await supabase.rpc('novedades_entrega', { p_desde: desde, p_hasta: hasta });
  const lista = ((data ?? []) as NovedadEntrega[]).map((n) => ({ ...n, faltante_pct: n.faltante_pct == null ? null : Number(n.faltante_pct) }));
  const sinConfirmar = lista.filter((n) => !n.responsable);
  const ver = todas ? lista : sinConfirmar;

  return (
    <>
      <AvisoLectura />
      <NavReportes activa="transportistas" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos}
        titulo="Novedades de entrega"
        descripcion={<>Del {formatoFecha(desde)} al {formatoFecha(hasta)}. Cada novedad (faltante, daño, humedad, precinto) se carga a quien responde por ella; solo las del transportista restan en su puntaje. Sin confirmar, cuenta la sugerencia.</>}
        acciones={<Link className="boton secundario" href="/reportes/transportistas">← Evaluación de transportistas</Link>} />
      <section className="tarjeta">
        <nav className="segmento-estado" aria-label="Novedades a mostrar">
          <Link href="/reportes/transportistas/novedades" className={!todas ? 'activo' : undefined}>Sin responsable confirmado ({sinConfirmar.length})</Link>
          <Link href="/reportes/transportistas/novedades?ver=todas" className={todas ? 'activo' : undefined}>Todas ({lista.length})</Link>
        </nav>
        {error && <p className="mensaje-error">{error.message.includes('Could not find the function') ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</p>}
        {!error && ver.length === 0 && <p>{todas ? 'No hubo novedades en la ventana.' : 'Todas las novedades tienen responsable confirmado.'}</p>}
      </section>
      {ver.map((n) => (
        <section key={`${n.origen}-${n.asignacion_id}`} className="tarjeta">
          <div className="titulo-reporte">
            <div>
              <h2 style={{ margin: 0 }}><Link href={`/misiones/${n.mision_id}`}>{n.mision_codigo}</Link> · {n.placa ?? '—'} · {n.transportista}</h2>
              <p className="ayuda" style={{ margin: '4px 0 0' }}>
                {n.cliente} · tramo {n.tramo} · {hora(n.registrada_en)} · esperado {kg(n.kg_esperados)}, recibido {kg(n.kg_recibidos)}
                {n.faltante_pct != null && n.faltante_pct > 0 ? ` (faltan ${n.faltante_pct.toLocaleString('es-BO')} %)` : ''}
                {n.nota ? ` · «${n.nota}»` : ''}
              </p>
            </div>
            {n.cuenta && <span className={`etiqueta-estado ${n.cuenta === 'transportista' ? 'pendiente' : 'gris'}`}>Cuenta: {NOMBRE_RESPONSABLE_NOVEDAD[n.cuenta]}</span>}
          </div>
          <ResponsableNovedad n={n} puedeEditar={permisos.veCostos} />
        </section>
      ))}
    </>
  );
}
