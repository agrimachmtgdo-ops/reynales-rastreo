import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import PestanasCatalogo from '@/componentes/PestanasCatalogo';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { nombreTipoTarifa, type TipoTarifa } from '@/lib/tarifas';
import { borrarTarifaRuta, fijarAlertaTarifa, guardarTarifaRuta, guardarTipoTarifa } from './acciones';

export const dynamic = 'force-dynamic';

interface FilaTarifa {
  id: string; transportista_id: string | null; origen_id: string | null; hasta_id: string;
  tarifa: number; tarifa_tipo: string; moneda: string; vigente_desde: string; vigente_hasta: string | null; nota: string | null;
  transportista: { razon_social: string } | null; origen: { nombre: string } | null; hasta: { nombre: string } | null;
}
interface Lugar { id: string; nombre: string; tipo: string; pais: string }

const fecha = (d: string | null) => (d ? d.split('-').reverse().join('/') : '');
const dinero = (monto: number, moneda: string) =>
  `${moneda === 'USD' ? 'US$' : 'Bs'} ${Number(monto).toLocaleString('es-BO', { maximumFractionDigits: 2 })}`;

/** Catálogos → Tarifas: tarifario por ruta, formas de cobro y aviso de tarifa alta. */
export default async function PaginaTarifas() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const [{ data: tiposData, error }, { data: tarifasData }, { data: transData }, { data: lugaresData }, { data: alertaData }] = await Promise.all([
    supabase.from('tipos_tarifa').select('clave, nombre, kg_por_unidad, activo, orden').order('orden'),
    supabase.from('tarifas_ruta')
      .select('id, transportista_id, origen_id, hasta_id, tarifa, tarifa_tipo, moneda, vigente_desde, vigente_hasta, nota, transportista:transportistas(razon_social), origen:ubicaciones!tarifas_ruta_origen_id_fkey(nombre), hasta:ubicaciones!tarifas_ruta_hasta_id_fkey(nombre)')
      .order('vigente_desde', { ascending: false }),
    supabase.from('transportistas').select('id, razon_social').order('razon_social'),
    supabase.from('ubicaciones').select('id, nombre, tipo, pais').order('nombre'),
    supabase.from('configuracion').select('valor').eq('clave', 'tarifa_alerta_pct').maybeSingle(),
  ]);
  const sinMigracion = !!error;
  const tipos = ((tiposData ?? []) as TipoTarifa[]).map((t) => ({ ...t, kg_por_unidad: t.kg_por_unidad == null ? null : Number(t.kg_por_unidad) }));
  const tarifas = (tarifasData ?? []) as unknown as FilaTarifa[];
  const transportistas = (transData ?? []) as { id: string; razon_social: string }[];
  const lugares = (lugaresData ?? []) as Lugar[];
  const origenes = lugares.filter((l) => l.tipo === 'fabrica' || l.pais === 'BO');
  const destinos = lugares.filter((l) => l.tipo !== 'fabrica');
  const alertaPct = Number((alertaData as { valor: unknown } | null)?.valor ?? 10);
  const edita = permisos.editaOperacion;
  const estado = (t: FilaTarifa) =>
    t.vigente_desde > hoy ? { clase: 'futura', texto: `Desde ${fecha(t.vigente_desde)}` }
      : t.vigente_hasta && t.vigente_hasta < hoy ? { clase: 'vencida', texto: `Venció ${fecha(t.vigente_hasta)}` }
        : { clase: 'vigente', texto: t.vigente_hasta ? `Vigente hasta ${fecha(t.vigente_hasta)}` : 'Vigente' };

  const camposTarifa = (t?: FilaTarifa) => (
    <>
      <div className="rejilla rejilla-tarifario">
        <label>Destino o punto de transbordo <Req />
          <select name="hasta_id" required defaultValue={t?.hasta_id ?? ''}>
            <option value="">Seleccione…</option>
            {destinos.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
          </select>
        </label>
        <label>Origen
          <select name="origen_id" defaultValue={t?.origen_id ?? ''}>
            <option value="">Cualquier origen</option>
            {origenes.map((l) => <option key={l.id} value={l.id}>{l.nombre}{l.tipo === 'fabrica' ? ' (fábrica)' : ''}</option>)}
          </select>
        </label>
        <label>Transportista
          <select name="transportista_id" defaultValue={t?.transportista_id ?? ''}>
            <option value="">Cualquier transportista</option>
            {transportistas.map((x) => <option key={x.id} value={x.id}>{x.razon_social}</option>)}
          </select>
        </label>
      </div>
      <div className="rejilla rejilla-tarifario">
        <fieldset className="grupo-tarifa">
          <legend>Tarifa <Req /></legend>
          <div className="tarifa-unida">
            <input name="tarifa" inputMode="decimal" required placeholder="Ej. 1500" aria-label="Monto de la tarifa" defaultValue={t ? String(t.tarifa) : ''} />
            <select name="moneda" defaultValue={t?.moneda ?? 'BOB'} aria-label="Moneda">
              <option value="BOB">Bs</option>
              <option value="USD">US$</option>
            </select>
            <select name="tarifa_tipo" defaultValue={t?.tarifa_tipo ?? 'viaje'} aria-label="Tarifa por">
              {tipos.filter((x) => x.activo || x.clave === t?.tarifa_tipo).map((x) => (
                <option key={x.clave} value={x.clave}>por {nombreTipoTarifa(x.clave, tipos)}</option>
              ))}
            </select>
          </div>
        </fieldset>
        <label>Vigente desde<input name="vigente_desde" type="date" defaultValue={t?.vigente_desde ?? hoy} /></label>
        <label>Vigente hasta<input name="vigente_hasta" type="date" defaultValue={t?.vigente_hasta ?? ''} />
          <span className="ayuda-campo">Vacío = sin fecha de fin.</span>
        </label>
      </div>
      <label>Nota<input name="nota" maxLength={300} defaultValue={t?.nota ?? ''} placeholder="Ej. acuerdo de noviembre, incluye estadía de 1 día" /></label>
    </>
  );

  return (
    <>
      <h1>Catálogos</h1>
      <PestanasCatalogo activa="tarifas" />

      {!permisos.veCostos ? (
        <div className="mensaje-error">Las tarifas las ven administración, logística y gerencia.</div>
      ) : sinMigracion ? (
        <div className="mensaje-error">Falta aplicar en Supabase la migración de tarifas (20270112000100_tipos_tarifa.sql).</div>
      ) : (
        <>
          <section className="tarjeta">
            <div className="cabecera-seccion">
              <div>
                <h2 style={{ margin: 0 }}>Tarifario por ruta</h2>
                <p className="ayuda" style={{ margin: '4px 0 0' }}>
                  Al pedir camiones, el panel sugiere esta tarifa y avisa si la que se escribe es más de {alertaPct} % mayor.
                  Gana la del mismo transportista y la del mismo origen.
                </p>
              </div>
            </div>
            {edita && (
              <details className="agregar" open={tarifas.length === 0}>
                <summary>Agregar tarifa</summary>
                <FormularioAccion accion={guardarTarifaRuta.bind(null, null)} boton="Agregar al tarifario" cancelar>
                  {camposTarifa()}
                </FormularioAccion>
              </details>
            )}
            {tarifas.length === 0 ? (
              <p className="vacio-catalogo">Todavía no hay tarifas. Agregue las rutas frecuentes, por ejemplo Planta Yacuiba → El Alto La Paz.</p>
            ) : (
              <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas tabla-tarifario">
                <thead><tr><th>Ruta</th><th>Transportista</th><th>Tarifa</th><th>Vigencia</th>{edita && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
                <tbody>{tarifas.map((t) => {
                  const e = estado(t);
                  return (
                    <tr key={t.id} className={e.clase === 'vencida' ? 'inactivo' : undefined}>
                      <td><strong>{t.origen?.nombre ?? 'Cualquier origen'} → {t.hasta?.nombre}</strong>{t.nota && <div className="ayuda-campo">{t.nota}</div>}</td>
                      <td data-etiqueta="Transportista">{t.transportista?.razon_social ?? 'Cualquiera'}</td>
                      <td data-etiqueta="Tarifa"><span><strong>{dinero(t.tarifa, t.moneda)}</strong> por {nombreTipoTarifa(t.tarifa_tipo, tipos)}</span></td>
                      <td data-etiqueta="Vigencia"><span className={`etiqueta vigencia-${e.clase}`}>{e.texto}</span></td>
                      {edita && (
                        <td className="acciones-tarifa">
                          <details className="editar-tarifa">
                            <summary>Editar</summary>
                            <FormularioAccion accion={guardarTarifaRuta.bind(null, t.id)} boton="Guardar" cancelar>
                              {camposTarifa(t)}
                            </FormularioAccion>
                            <FormularioAccion accion={borrarTarifaRuta.bind(null, t.id)} boton="Quitar del tarifario" claseBoton="enlace-boton"
                              confirmar="¿Quitar esta tarifa del tarifario? Los pedidos ya registrados no cambian."><span /></FormularioAccion>
                          </details>
                        </td>
                      )}
                    </tr>
                  );
                })}</tbody>
              </table></div>
            )}
          </section>

          <section className="tarjeta">
            <h2>Formas de cobro</h2>
            <p className="ayuda">
              Por camión (cada viaje) o por peso: el costo es tarifa × toneladas × unidades por tonelada
              (1.000 kg ÷ kg de cada unidad). Una forma ya usada no cambia sus kg: cree otra (por ejemplo «bolsa» de 40 kg) y desactive la anterior.
            </p>
            <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
              <thead><tr><th>Forma de cobro</th><th>Cálculo</th><th>Estado</th>{edita && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
              <tbody>{tipos.map((t) => (
                <tr key={t.clave} className={t.activo ? undefined : 'inactivo'}>
                  <td><strong>por {nombreTipoTarifa(t.clave, tipos)}</strong></td>
                  <td data-etiqueta="Cálculo">{t.kg_por_unidad == null ? 'Tarifa × camiones' : `Tarifa × t × ${(1000 / t.kg_por_unidad).toLocaleString('es-BO', { maximumFractionDigits: 2 })} (${t.kg_por_unidad.toLocaleString('es-BO')} kg por unidad)`}</td>
                  <td data-etiqueta="Estado"><span className={`etiqueta ${t.activo ? 'vigencia-vigente' : 'vigencia-vencida'}`}>{t.activo ? 'Activa' : 'Inactiva'}</span></td>
                  {edita && (
                    <td className="acciones-tarifa">
                      <details className="editar-tarifa">
                        <summary>Editar</summary>
                        <FormularioAccion accion={guardarTipoTarifa.bind(null, t.clave)} boton="Guardar" cancelar>
                          <div className="rejilla rejilla-tarifario">
                            <label>Nombre <Req /><input name="nombre" required maxLength={40} defaultValue={t.nombre} /></label>
                            <label>Cálculo
                              <select name="calculo" defaultValue={t.kg_por_unidad == null ? 'camion' : 'peso'} disabled={t.clave === 'viaje'}>
                                <option value="camion">Por camión (viaje)</option>
                                <option value="peso">Por peso</option>
                              </select>
                            </label>
                            <label>Kg por unidad<input name="kg" inputMode="decimal" defaultValue={t.kg_por_unidad ?? ''} disabled={t.clave === 'viaje'} /></label>
                          </div>
                          {t.clave !== 'viaje' && <label className="casilla"><input type="checkbox" name="activo" defaultChecked={t.activo} /> Activa (se ofrece al pedir camiones)</label>}
                          {t.clave === 'viaje' && <input type="hidden" name="activo" value="on" />}
                        </FormularioAccion>
                      </details>
                    </td>
                  )}
                </tr>
              ))}</tbody>
            </table></div>
            {edita && (
              <details className="agregar">
                <summary>Agregar forma de cobro</summary>
                <FormularioAccion accion={guardarTipoTarifa.bind(null, null)} boton="Agregar" cancelar>
                  <div className="rejilla rejilla-tarifario">
                    <label>Nombre <Req /><input name="nombre" required maxLength={40} placeholder="Ej. bolsa, saco, big bag" /></label>
                    <label>Cálculo
                      <select name="calculo" defaultValue="peso">
                        <option value="peso">Por peso</option>
                        <option value="camion">Por camión (viaje)</option>
                      </select>
                    </label>
                    <label>Kg por unidad<input name="kg" inputMode="decimal" placeholder="Ej. 40" />
                      <span className="ayuda-campo">Solo si es por peso.</span>
                    </label>
                  </div>
                </FormularioAccion>
              </details>
            )}
          </section>

          <section className="tarjeta">
            <h2>Aviso de tarifa alta</h2>
            {edita ? (
              <FormularioAccion accion={fijarAlertaTarifa} boton="Guardar" claseBoton="boton secundario" clase="form-respuesta">
                <label>Avisar si supera el tarifario en más de
                  <span className="campo-unidad"><input name="pct" inputMode="decimal" defaultValue={alertaPct} /><span>%</span></span>
                </label>
              </FormularioAccion>
            ) : (
              <p>Se avisa cuando la tarifa supera la del tarifario en más de {alertaPct} %.</p>
            )}
          </section>
        </>
      )}
    </>
  );
}
