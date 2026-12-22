import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { formatoBs } from '@/lib/costos';
import { formatoFecha } from '@/lib/pedidos';
import { hoyBolivia } from '@/lib/reportes';
import { NOMBRE_EVENTO, textoRegla, textoUmbral, TIPOS_REGLA, type ReglaLiquidacion, type TipoRegla } from '@/lib/liquidacion';
import NavReportes from '@/componentes/NavReportes';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fijarRegla } from '../eventos/acciones';

export const dynamic = 'force-dynamic';

const UMBRAL: Partial<Record<TipoRegla, { etiqueta: string; ayuda: string }>> = {
  tarde_fabrica: { etiqueta: 'Minutos de tolerancia', ayuda: 'Cuenta si llega más de estos minutos después de la hora de presentación (120 = 2 h).' },
  retraso_transito: { etiqueta: 'Horas de tolerancia', ayuda: 'Cuenta si llega más de estas horas después de lo estimado al salir (sin las horas de bloqueo).' },
  faltante: { etiqueta: '% de faltante', ayuda: 'Vacío = la tolerancia de entrega configurada.' },
  incentivo: { etiqueta: 'Viajes mínimos del mes', ayuda: 'Se gana con el mes sin eventos que cuenten y al menos estos viajes.' },
};

/** R3b: el administrador fija montos de penalidades e incentivo con fecha de vigencia. */
export default async function PaginaReglas() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCostos) notFound();
  const { data, error } = await supabase.from('reglas_liquidacion').select('tipo, modo, monto, umbral, vigente_desde').order('vigente_desde', { ascending: false });
  const hoy = hoyBolivia();
  const reglas = (data ?? []).map((r) => ({ ...r, monto: r.monto === null ? null : Number(r.monto), umbral: r.umbral === null ? null : Number(r.umbral) })) as Omit<ReglaLiquidacion, 'vigente'>[];
  const vigente = (t: TipoRegla) => reglas.find((r) => r.tipo === t && r.vigente_desde <= hoy) ?? null;
  const bs = (n: number) => formatoBs(n, 0);

  return (
    <>
      <AvisoLectura />
      <NavReportes activa="transportistas" esComercial={permisos.soloClientesPropios} veCostos={permisos.veCostos}
        titulo="Reglas de incentivos y penalidades"
        descripcion={<>Montos en bolivianos con fecha de vigencia: cada evento usa la regla vigente en su fecha y las anteriores quedan en el historial. {permisos.esAdmin ? 'Solo el administrador los cambia.' : 'Solo el administrador los cambia; usted los ve.'}</>}
        acciones={<Link className="boton secundario" href="/reportes/transportistas/eventos">← Eventos y liquidación</Link>} />
      {error && <section className="tarjeta"><p className="mensaje-error">{error.message.includes('does not exist') || error.code === '42P01' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</p></section>}
      {TIPOS_REGLA.map((t) => {
        const r = vigente(t);
        const historial = reglas.filter((x) => x.tipo === t);
        const u = UMBRAL[t];
        return (
          <section key={t} className="tarjeta">
            <div className="titulo-reporte">
              <div>
                <h2 style={{ margin: 0 }}>{NOMBRE_EVENTO[t]}</h2>
                <p className="ayuda" style={{ margin: '4px 0 0' }}>
                  Hoy: <strong>{textoRegla(r ? { ...r, vigente: true } : null, bs)}</strong>
                  {(() => { const x = textoUmbral(r ? { ...r, vigente: true } : null, t, 0); return x && t !== 'faltante' ? ` · ${x}` : ''; })()}
                  {r ? ` · desde el ${formatoFecha(r.vigente_desde)}` : ''}
                </p>
              </div>
              {(!r || r.modo === 'sin_monto') && <span className="etiqueta-estado pendiente">Sin monto</span>}
            </div>
            {permisos.esAdmin && (
              <details className="agregar no-imprimir">
                <summary>Cambiar desde una fecha</summary>
                <FormularioAccion accion={fijarRegla} boton="Guardar regla" cancelar>
                  <input type="hidden" name="tipo" value={t} />
                  <label><span className="etiqueta-campo">Cómo se cobra</span>
                    <select name="modo" defaultValue={r?.modo ?? 'sin_monto'}>
                      <option value="fijo">{t === 'incentivo' ? 'Monto fijo al mes' : 'Monto fijo por camión'}</option>
                      {t === 'faltante' && <option value="valor">Valor de lo faltante (precio del pedido)</option>}
                      <option value="sin_monto">Sin monto (solo se cuenta)</option>
                    </select>
                  </label>
                  <label><span className="etiqueta-campo">Monto en Bs (si es fijo)</span>
                    <input name="monto" inputMode="decimal" defaultValue={r?.monto ?? ''} placeholder="Ej.: 400" />
                  </label>
                  {u && (
                    <label><span className="etiqueta-campo">{u.etiqueta}</span>
                      <input name="umbral" inputMode="decimal" defaultValue={r?.umbral ?? ''} />
                      <span className="ayuda-campo">{u.ayuda}</span>
                    </label>
                  )}
                  <label><span className="etiqueta-campo">Rige desde</span>
                    <input type="date" name="vigente_desde" required defaultValue={`${hoy.slice(0, 7)}-01`} />
                    <span className="ayuda-campo">Los eventos anteriores a esta fecha siguen con la regla anterior.</span>
                  </label>
                </FormularioAccion>
              </details>
            )}
            {historial.length > 1 && (
              <details className="agregar">
                <summary>Historial ({historial.length})</summary>
                <ul className="datos-camion">
                  {historial.map((h) => <li key={h.vigente_desde}>Desde el {formatoFecha(h.vigente_desde)}: {textoRegla({ ...h, vigente: false }, bs)}{h.umbral !== null ? ` · umbral ${h.umbral.toLocaleString('es-BO')}` : ''}</li>)}
                </ul>
              </details>
            )}
          </section>
        );
      })}
    </>
  );
}
