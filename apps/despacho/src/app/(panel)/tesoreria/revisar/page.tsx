import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import FormularioAccion from '@/componentes/FormularioAccion';
import { LIMITES_INICIALES, fechaCorta, monto, textoAprobaciones, type Limites, type Moneda } from '@/lib/tesoreria';
import PestanasTesoreria from '../Pestanas';
import { anularOperacion, aprobarOperacion, guardarLimites, marcarLlegada, rechazarOperacion, revisarOperacion } from '../accionesLibro';

export const dynamic = 'force-dynamic';

interface Pendiente {
  operacion_id: string; numero: string; tipo: string; estado: 'por_aprobar' | 'por_revisar'; fecha: string; resumen: string | null;
  detalle: string | null; monto: number; moneda: Moneda; direccion: 'entra' | 'sale'; equivalente_bs: number; registrado_por: string | null;
  es_mio: boolean; aprobaciones: number; aprobaciones_requeridas: number; requiere_propietario: boolean; aprobado_por: string | null;
  puede_revisar: boolean; puede_aprobar: boolean; comprobante: boolean;
}
interface Transito {
  movimiento_id: string; operacion_id: string; numero: string; estado: string; fecha: string; fecha_esperada: string;
  desde: string; hacia: string; monto_sale: number; moneda_sale: Moneda; monto: number; moneda: Moneda; tc: number | null; dias_demora: number;
}
interface Persona { id: string; nombre: string; perfiles: string[] }

/** ERP · E2a · Por revisar y fondos en tránsito (diseño «Tesorería - E2 por revisar y fondos en tránsito»). */
export default async function PaginaRevisar() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <section className="tarjeta"><h1>Tesorería</h1><p>Tesorería la ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section>;
  }
  const configura = permisos.configuraTesoreria;
  const hoy = hoyLaPaz();
  const [pen, tra, lim, prop, per] = await Promise.all([
    supabase.rpc('tesoreria_pendientes'),
    supabase.rpc('tesoreria_transito'),
    supabase.rpc('tesoreria_limites'),
    supabase.from('configuracion').select('valor').eq('clave', 'tesoreria_propietarios').maybeSingle(),
    supabase.rpc('personas_tesoreria'),
  ]);
  if (pen.error) {
    return <section className="tarjeta"><h1>Por revisar</h1><div className="mensaje-error">Falta aplicar en Supabase la migración del libro de tesorería (20280202000100_erp_e2a_libro.sql).</div></section>;
  }
  const pendientes = ((pen.data ?? []) as Pendiente[]).map((p) => ({ ...p, monto: Number(p.monto), equivalente_bs: Number(p.equivalente_bs) }));
  const transito = ((tra.data ?? []) as Transito[]).map((t) => ({ ...t, monto: Number(t.monto), monto_sale: Number(t.monto_sale) }));
  const l = (lim.data ?? {}) as Partial<Limites>;
  const limites: Limites = {
    una_aprobacion: Number(l.una_aprobacion ?? LIMITES_INICIALES.una_aprobacion),
    dos_aprobaciones: Number(l.dos_aprobaciones ?? LIMITES_INICIALES.dos_aprobaciones),
    propietario: Number(l.propietario ?? LIMITES_INICIALES.propietario),
  };
  const propietarios = Array.isArray((prop.data as { valor?: unknown } | null)?.valor) ? ((prop.data as { valor: string[] }).valor) : [];
  const personas = ((per.data ?? []) as Persona[]).filter((p) => p.perfiles.includes('gerencia') || p.perfiles.includes('administrador'));
  const miles = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 0 });
  const totalesTransito = (['USD', 'BOB'] as Moneda[])
    .map((m) => ({ m, n: transito.filter((t) => t.moneda === m).reduce((s, t) => s + t.monto, 0) }))
    .filter((x) => x.n > 0).map((x) => monto(x.n, x.m)).join(' + ');

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Gestión · Tesorería · Por revisar</p>
          <h1>Lo que espera a otra persona</h1>
          <p className="ayuda">Quien registra no puede revisar ni aprobar lo suyo. {configura ? 'Usted revisa y aprueba lo que registraron otros.' : 'Usted revisa lo que registraron otros; aprueban administración o gerencia.'}</p>
        </div>
      </div>
      <PestanasTesoreria activa="revisar" conteos={{ revisar: pendientes.length }} />

      <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-pendientes">
        <div className="teso-tabla-cabeza">
          <h2 id="titulo-pendientes">Por revisar y por aprobar · {pendientes.length}</h2>
          <span className="ayuda">Lo más antiguo primero</span>
        </div>
        <div className="tabla-desplazable">
          <table className="tabla-tarjetas teso-tabla">
            <thead><tr><th>Fecha</th><th>Movimiento</th><th>Registró</th><th className="num">Monto</th><th>Falta</th><th><span className="sr-only">Acción</span></th></tr></thead>
            <tbody>
              {pendientes.map((p) => (
                <tr key={p.operacion_id}>
                  <td data-etiqueta="Fecha">{fechaCorta(p.fecha)}</td>
                  <td data-etiqueta="Movimiento">
                    <strong>{p.resumen ?? p.numero}</strong>
                    <span className="sub-celda">{[p.numero, p.detalle, p.comprobante ? 'comprobante adjunto' : null,
                      p.aprobaciones ? `${p.aprobaciones} de ${p.aprobaciones_requeridas} aprobaciones (${p.aprobado_por})` : null].filter(Boolean).join(' · ')}
                      {p.comprobante && <> · <a href={`/tesoreria/comprobante/${p.operacion_id}`} target="_blank" rel="noreferrer">ver</a></>}</span>
                  </td>
                  <td data-etiqueta="Registró">{p.es_mio ? 'Usted' : p.registrado_por ?? '—'}</td>
                  <td className={`num ${p.tipo === 'transferencia' ? '' : p.direccion === 'sale' ? 'teso-rojo' : 'teso-verde'}`} data-etiqueta="Monto">
                    <strong>{p.tipo === 'transferencia' ? '' : p.direccion === 'sale' ? '− ' : '+ '}{monto(p.monto, p.moneda)}</strong>
                    {p.moneda === 'USD' && <span className="sub-celda">≈ {monto(p.equivalente_bs, 'BOB')}</span>}
                  </td>
                  <td data-etiqueta="Falta">
                    <span className={`teso-chip ${p.estado === 'por_aprobar' ? 'teso-chip-rojo' : 'teso-chip-oro'}`}>
                      {p.estado === 'por_revisar' ? 'Revisar' : textoAprobaciones(p.aprobaciones, p.aprobaciones_requeridas, p.requiere_propietario)}
                    </span>
                  </td>
                  <td className="teso-acciones">
                    <div className="teso-botones-fila">
                      {p.puede_revisar && (
                        <FormularioAccion accion={revisarOperacion.bind(null, p.operacion_id)} boton="Coincide" clase="teso-form-linea"
                          confirmar={`Se confirmará ${p.numero} por ${monto(p.monto, p.moneda)} y sumará al saldo. ¿Coincide con el comprobante?`}><span /></FormularioAccion>
                      )}
                      {p.puede_aprobar && (
                        <FormularioAccion accion={aprobarOperacion.bind(null, p.operacion_id)} boton="Aprobar" clase="teso-form-linea"
                          confirmar={`Se aprobará ${p.numero} por ${monto(p.monto, p.moneda)}. ¿Aprobar?`}><span /></FormularioAccion>
                      )}
                      {(p.puede_revisar || p.puede_aprobar || p.es_mio || (configura && p.estado === 'por_aprobar')) && (
                        <FormularioAccion accion={rechazarOperacion.bind(null, p.operacion_id)} boton={p.es_mio ? 'Retirar' : p.estado === 'por_revisar' ? 'Devolver' : 'Rechazar'}
                          claseBoton="boton secundario" clase="teso-form-linea"
                          confirmar={{ titulo: `¿${p.es_mio ? 'Retirar' : p.estado === 'por_revisar' ? 'Devolver' : 'Rechazar'} ${p.numero}?`, texto: 'No sumará al saldo. Quien lo registró verá el motivo.', accion: p.es_mio ? 'Sí, retirar' : 'Sí, devolver', motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}>
                          <span />
                        </FormularioAccion>
                      )}
                      {!p.puede_revisar && !p.puede_aprobar && !p.es_mio && <span className="ayuda">Espera a administración o gerencia</span>}
                    </div>
                  </td>
                </tr>
              ))}
              {!pendientes.length && <tr><td colSpan={6} className="ayuda">Nada pendiente. Todo lo registrado ya suma en el libro o fue devuelto.</td></tr>}
            </tbody>
          </table>
        </div>
      </section>

      <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-transito">
        <div className="teso-tabla-cabeza">
          <div>
            <h2 id="titulo-transito">Fondos en tránsito · {transito.length}</h2>
            <p className="ayuda">Salieron de una cuenta y todavía no se ven en la otra. No suman en ninguna de las dos hasta marcar «Llegó».</p>
          </div>
          {totalesTransito && <strong>Total {totalesTransito}</strong>}
        </div>
        <div className="tabla-desplazable">
          <table className="tabla-tarjetas teso-tabla">
            <thead><tr><th>Salió</th><th>Transferencia</th><th className="num">Llega</th><th>Estado</th><th><span className="sr-only">Acción</span></th></tr></thead>
            <tbody>
              {transito.map((t) => {
                const demorada = t.dias_demora > 0;
                return (
                  <tr key={t.movimiento_id} className={demorada ? 'teso-demorada' : undefined}>
                    <td data-etiqueta="Salió">{fechaCorta(t.fecha)}</td>
                    <td data-etiqueta="Transferencia">
                      <strong>{t.desde} → {t.hacia}{t.tc ? ` (cambio ${Number(t.tc).toLocaleString('es-BO')})` : ''}</strong>
                      <span className={`sub-celda${demorada ? ' teso-rojo' : ''}`}>
                        {demorada ? `Debía llegar el ${fechaCorta(t.fecha_esperada)} · ${t.dias_demora} día${t.dias_demora === 1 ? '' : 's'} de demora` : `Llega el ${fechaCorta(t.fecha_esperada)}`}
                        {t.estado !== 'confirmado' ? ' · espera aprobación' : ''} · {t.numero}
                      </span>
                    </td>
                    <td className="num" data-etiqueta="Llega"><strong>{monto(t.monto, t.moneda)}</strong></td>
                    <td data-etiqueta="Estado"><span className={`teso-chip ${demorada ? 'teso-chip-rojo-fuerte' : 'teso-chip-oro'}`}>{demorada ? 'Demorada' : 'En camino'}</span></td>
                    <td className="teso-acciones">
                      {t.estado === 'confirmado' ? (
                        <div className="teso-botones-fila">
                          <FormularioAccion accion={marcarLlegada.bind(null, t.movimiento_id)} boton="Llegó" clase="teso-form-linea teso-llego">
                            <label className="sr-only" htmlFor={`llego-${t.movimiento_id}`}>Fecha en el banco</label>
                            <input id={`llego-${t.movimiento_id}`} type="date" name="fecha" defaultValue={hoy} min={t.fecha} max={hoy} required />
                          </FormularioAccion>
                          {configura && (
                            <FormularioAccion accion={anularOperacion.bind(null, t.operacion_id, true)} boton="No llegó: revertir" claseBoton="boton secundario" clase="teso-form-linea"
                              confirmar={{ titulo: `¿Revertir ${t.numero}?`, texto: `Vuelven ${monto(t.monto_sale, t.moneda_sale)} a la cuenta de salida con una reversa unida. La comisión del banco se conserva.`, accion: 'Sí, revertir', motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}>
                              <span />
                            </FormularioAccion>
                          )}
                        </div>
                      ) : <span className="ayuda">«Llegó» se marca después de aprobarla</span>}
                    </td>
                  </tr>
                );
              })}
              {!transito.length && <tr><td colSpan={5} className="ayuda">No hay dinero en tránsito.</td></tr>}
            </tbody>
          </table>
        </div>
      </section>

      <details className="tarjeta teso-editar">
        <summary>Límites de aprobación: Bs {miles(limites.una_aprobacion)} · {miles(limites.dos_aprobaciones)} · {miles(limites.propietario)}</summary>
        <p className="ayuda">Salidas y transferencias: desde Bs {miles(limites.una_aprobacion)} las aprueba administración o gerencia; desde Bs {miles(limites.dos_aprobaciones)}, dos personas distintas; desde Bs {miles(limites.propietario)}, una de ellas el propietario ({propietarios.length ? personas.filter((p) => propietarios.includes(p.id)).map((p) => p.nombre).join(', ') || 'definido' : 'gerencia, mientras no se indique otra persona'}). Los montos en dólares se comparan en Bs al tipo de cambio del día.</p>
        {configura && (
          <FormularioAccion accion={guardarLimites} boton="Guardar límites" clase="teso-form">
            <label>Una aprobación desde (Bs)<input name="una_aprobacion" inputMode="decimal" required defaultValue={String(limites.una_aprobacion)} /></label>
            <label>Dos aprobaciones desde (Bs)<input name="dos_aprobaciones" inputMode="decimal" required defaultValue={String(limites.dos_aprobaciones)} /></label>
            <label>Propietario desde (Bs)<input name="propietario" inputMode="decimal" required defaultValue={String(limites.propietario)} /></label>
            <fieldset className="teso-ancho">
              <legend>Propietario (si no marca a nadie, cuenta gerencia)</legend>
              {personas.map((p) => (
                <label key={p.id} className="teso-check"><input type="checkbox" name="propietarios" value={p.id} defaultChecked={propietarios.includes(p.id)} /> {p.nombre}</label>
              ))}
            </fieldset>
          </FormularioAccion>
        )}
      </details>
      <p className="ayuda">«Devolver» y «Rechazar» piden motivo y quien registró lo ve en el libro. Nada se borra: un error se corrige con una reversa unida al original. «Revertir» una transferencia devuelve el monto a la cuenta de salida, con motivo.</p>
    </div>
  );
}
