import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import CabeceraCatalogo from '@/componentes/CabeceraCatalogo';
import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import FormularioCatalogo from '@/componentes/FormularioCatalogo';
import CamposTarifa from '@/componentes/CamposTarifa';
import { Req } from '@/componentes/Obligatorio';
import { montoPorCamion, nombreTipoTarifa, unidadesPorTonelada, type TipoTarifa } from '@/lib/tarifas';
import { TONELADAS_POR_CAMION } from '@/lib/pedidos';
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
const GUARDADO: Record<string, string> = {
  corregida: 'Tarifa corregida.',
  renovada: 'Tarifa renovada: la nueva quedó en el tarifario y la anterior se cerró.',
  agregada: 'Tarifa agregada al tarifario.',
  quitada: 'Tarifa quitada del tarifario.',
};

export default async function PaginaTarifas({ searchParams }: { searchParams: Promise<{ editar?: string; renovar?: string; guardado?: string }> }) {
  const sp = await searchParams;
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

  /** Para tarifas por peso: lo que cuesta un camión de 29 t. */
  const porCamion = (t: FilaTarifa) => {
    const m = montoPorCamion(Number(t.tarifa), t.tarifa_tipo, TONELADAS_POR_CAMION, tipos);
    return m != null && unidadesPorTonelada(t.tarifa_tipo, tipos) !== null ? `≈ ${dinero(m, t.moneda)} por camión de ${TONELADAS_POR_CAMION} t` : null;
  };
  const editando = edita ? tarifas.find((t) => t.id === sp.editar) : undefined;
  const renovando = edita && !editando ? tarifas.find((t) => t.id === sp.renovar) : undefined;
  const ruta = (t: FilaTarifa) => `${t.origen?.nombre ?? 'Cualquier origen'} → ${t.hasta?.nombre ?? ''}`;
  const propsCampos = { origenes, destinos, transportistas, tipos, tarifas };

  return (
    <>
      <CabeceraCatalogo activa="tarifas" titulo="Tarifas" descripcion="Tarifario de flete por ruta, formas de cobro y aviso de tarifa alta al pedir camiones." />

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
            {sp.guardado && GUARDADO[sp.guardado] && !editando && <div role="status" className="mensaje-ok">{GUARDADO[sp.guardado]}</div>}
            {editando ? (
              <div className="edicion panel-edicion" id="tarifa-form">
                <h2>Editar tarifa · {ruta(editando)}</h2>
                <FormularioCatalogo key={editando.id} accion={guardarTarifaRuta.bind(null, editando.id)} boton="Guardar cambios" cancelar="/catalogos/tarifas" secciones>
                  <CamposTarifa t={editando} {...propsCampos} />
                </FormularioCatalogo>
                <div className="quitar-tarifa">
                  <p className="ayuda">¿Ya no se usa? Quitarla no cambia los pedidos ya registrados. Para un precio nuevo, mejor use «Renovar»: guarda el historial.</p>
                  <FormularioAccion accion={borrarTarifaRuta.bind(null, editando.id)} boton="Quitar del tarifario" claseBoton="boton-texto"
                    confirmar="¿Quitar esta tarifa del tarifario? Los pedidos ya registrados no cambian."><span /></FormularioAccion>
                </div>
              </div>
            ) : edita && (
              <details className="agregar panel-nuevo" id="tarifa-form" open={tarifas.length === 0 || !!renovando} key={renovando?.id ?? 'nueva'}>
                <summary>
                  <span className="si-cerrado">+ Agregar tarifa</span>
                  <span className="si-abierto">
                    <strong>{renovando ? `Renovar tarifa · ${ruta(renovando)}` : 'Nueva tarifa'}</strong>
                    <span>{renovando ? 'Escriba el precio nuevo y desde cuándo vale. La anterior se cierra sola el día antes.' : 'Elija la ruta, escriba el precio y desde cuándo vale.'}</span>
                  </span>
                </summary>
                <FormularioCatalogo accion={guardarTarifaRuta.bind(null, null)} boton={renovando ? 'Guardar tarifa renovada' : 'Agregar al tarifario'}
                  cancelar={renovando ? '/catalogos/tarifas' : undefined} secciones>
                  {renovando && <input type="hidden" name="volver" value="1" />}
                  <CamposTarifa base={renovando} {...propsCampos} />
                </FormularioCatalogo>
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
                    <tr key={t.id} className={[e.clase === 'vencida' ? 'inactivo' : '', t.id === editando?.id || t.id === renovando?.id ? 'fila-activa' : ''].join(' ').trim() || undefined}>
                      <td><strong>{ruta(t)}</strong>{t.nota && <div className="ayuda-campo">{t.nota}</div>}</td>
                      <td data-etiqueta="Transportista">{t.transportista?.razon_social ?? 'Cualquiera'}</td>
                      <td data-etiqueta="Tarifa"><span><strong>{dinero(t.tarifa, t.moneda)}</strong> por {nombreTipoTarifa(t.tarifa_tipo, tipos)}</span>
                        {porCamion(t) && <div className="ayuda-campo">{porCamion(t)}</div>}</td>
                      <td data-etiqueta="Vigencia"><span className={`etiqueta vigencia-${e.clase}`}>{e.texto}</span></td>
                      {edita && (
                        <td className="acciones-tarifa">
                          <span className="botones-fila">
                            <Link href={`/catalogos/tarifas?editar=${t.id}#tarifa-form`} className="boton secundario boton-chico" aria-label={`Editar tarifa ${ruta(t)}`}>Editar</Link>
                            {e.clase !== 'futura' && (
                              <Link href={`/catalogos/tarifas?renovar=${t.id}#tarifa-form`} className="boton secundario boton-chico" aria-label={`Renovar tarifa ${ruta(t)} con un precio nuevo`}>Renovar</Link>
                            )}
                          </span>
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
