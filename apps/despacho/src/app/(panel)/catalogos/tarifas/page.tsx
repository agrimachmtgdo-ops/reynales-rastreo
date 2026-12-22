import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import CabeceraCatalogo from '@/componentes/CabeceraCatalogo';
import IconoTrazo, { ICONO_LAPIZ, ICONO_MAS, ICONO_RENOVAR, ICONO_VOLVER } from '@/componentes/IconoTrazo';
import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import FormularioCatalogo, { type ConfigResumen } from '@/componentes/FormularioCatalogo';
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

export default async function PaginaTarifas({ searchParams }: { searchParams: Promise<{ editar?: string; renovar?: string; nuevo?: string; estado?: string; guardado?: string }> }) {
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
  const creando = edita && !editando && !renovando && sp.nuevo === '1';
  const ruta = (t: FilaTarifa) => `${t.origen?.nombre ?? 'Cualquier origen'} → ${t.hasta?.nombre ?? ''}`;
  const propsCampos = { origenes, destinos, transportistas, tipos, tarifas };

  // ---- Cifras de arriba ----
  const conEstado = tarifas.map((t) => ({ t, e: estado(t) }));
  const vigentes = conEstado.filter((x) => x.e.clase === 'vigente');
  const futuras = conEstado.filter((x) => x.e.clase === 'futura');
  const vencidas = conEstado.filter((x) => x.e.clase === 'vencida');
  const en30 = new Date(Date.now() + 30 * 86_400_000).toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const porVencer = vigentes.filter((x) => x.t.vigente_hasta && x.t.vigente_hasta <= en30);
  const rutasCubiertas = new Set(vigentes.map((x) => `${x.t.origen_id ?? '*'}>${x.t.hasta_id}`)).size;
  const cifras = [
    { titulo: 'Tarifas vigentes', valor: String(vigentes.length), detalle: rutasCubiertas ? `${rutasCubiertas} ${rutasCubiertas === 1 ? 'ruta cubierta' : 'rutas cubiertas'}` : 'aún sin tarifas', destacada: true },
    { titulo: 'Vencen en 30 días', valor: String(porVencer.length), detalle: porVencer.length ? 'conviene renovarlas a tiempo' : 'ninguna por vencer' },
    { titulo: 'Programadas', valor: String(futuras.length), detalle: futuras.length ? 'empiezan a valer más adelante' : 'sin precios por empezar' },
    { titulo: 'Aviso de tarifa alta', valor: `${alertaPct.toLocaleString('es-BO')} %`, detalle: 'sobre el tarifario al pedir camiones' },
  ];

  // ---- Filtro por estado ----
  const SEGMENTOS = [['todas', 'Todas'], ['vigente', 'Vigentes'], ['futura', 'Programadas'], ['vencida', 'Vencidas']] as const;
  const filtro = SEGMENTOS.some(([k]) => k === sp.estado) ? sp.estado! : 'todas';
  const visibles = filtro === 'todas' ? conEstado : conEstado.filter((x) => x.e.clase === filtro);
  const urlEstado = (k: string) => (k === 'todas' ? '/catalogos/tarifas' : `/catalogos/tarifas?estado=${k}`);

  const sinPermiso = !permisos.veCostos;
  const avisoMigracion = sinPermiso ? (
    <div className="mensaje-error">Las tarifas las ven administración, logística y gerencia.</div>
  ) : sinMigracion ? (
    <div className="mensaje-error">{mensajeLectura('esta información', error)}</div>
  ) : null;

  // ---- Nueva, editar o renovar: vista propia con tarjetas numeradas y resumen lateral ----
  if (!avisoMigracion && (editando || renovando || creando)) {
    const base = editando ?? renovando;
    const resumen: ConfigResumen = {
      nombre: 'hasta_id',
      sinNombre: 'Destino sin elegir',
      sub: ['origen_id'],
      filas: [
        { etiqueta: 'Transportista', campo: 'transportista_id', vacio: 'Cualquiera' },
        { etiqueta: 'Tarifa (Bs)', campo: 'tarifa', resaltar: true },
        { etiqueta: 'Forma de cobro', campo: 'tarifa_tipo' },
        { etiqueta: 'Vale desde', campo: 'vigente_desde', vacio: 'Hoy' },
        { etiqueta: 'Vale hasta', campo: 'vigente_hasta', vacio: 'Sin fecha de fin' },
      ],
      control: [
        { texto: 'Destino elegido', campos: ['hasta_id'] },
        { texto: 'Precio escrito', campos: ['tarifa'] },
        { texto: 'Nota del acuerdo', campos: ['nota'], opcional: true },
      ],
    };
    return (
      <>
      <AvisoLectura />
      <div className="pagina-catalogos pagina-edicion-catalogo">
        <CabeceraCatalogo
          activa="tarifas"
          paso={editando ? 'Editar' : renovando ? 'Renovar' : 'Nueva'}
          titulo={base ? ruta(base) : 'Nueva tarifa'}
          descripcion={editando ? 'Corrija un dato mal escrito. Para un precio nuevo use «Renovar»: guarda el historial.'
            : renovando ? 'Escriba el precio nuevo y desde cuándo vale. La anterior se cierra sola el día antes.'
              : 'Elija la ruta, escriba el precio y desde cuándo vale.'}
          acciones={<Link className="boton secundario" href="/catalogos/tarifas"><IconoTrazo d={ICONO_VOLVER} />Volver al tarifario</Link>}
        />
        <FormularioCatalogo
          key={base?.id ?? 'nueva'}
          accion={guardarTarifaRuta.bind(null, editando?.id ?? null)}
          boton={editando ? 'Guardar cambios' : renovando ? 'Guardar tarifa renovada' : 'Agregar al tarifario'}
          cancelar="/catalogos/tarifas"
          lateral={resumen}
          despues={editando && (
            <div className="quitar-tarifa tarjeta-quitar">
              <p className="ayuda">¿Ya no se usa? Quitarla no cambia los pedidos ya registrados. Para un precio nuevo, mejor use «Renovar»: guarda el historial.</p>
              <FormularioAccion accion={borrarTarifaRuta.bind(null, editando.id)} boton="Quitar del tarifario" claseBoton="boton-texto"
                confirmar="¿Quitar esta tarifa del tarifario? Los pedidos ya registrados no cambian."><span /></FormularioAccion>
            </div>
          )}
        >
          {!editando && <input type="hidden" name="volver" value="1" />}
          {editando ? <CamposTarifa t={editando} {...propsCampos} /> : <CamposTarifa base={renovando} {...propsCampos} />}
        </FormularioCatalogo>
      </div>
      </>
    );
  }

  return (
    <>
    <AvisoLectura />
    <div className="pagina-catalogos">
      <CabeceraCatalogo
        activa="tarifas"
        titulo="Tarifas"
        descripcion="Tarifario de flete por ruta, formas de cobro y aviso de tarifa alta al pedir camiones."
        acciones={edita && !avisoMigracion ? <Link className="boton" href="/catalogos/tarifas?nuevo=1"><IconoTrazo d={ICONO_MAS} />Nueva tarifa</Link> : undefined}
      />

      {avisoMigracion ?? (
        <>
          {sp.guardado && GUARDADO[sp.guardado] && <div role="status" className="mensaje-ok">{GUARDADO[sp.guardado]}</div>}

          <div className="franja-cifras">
            {cifras.map((c) => (
              <div key={c.titulo} className={c.destacada ? 'destacada' : undefined}>
                <span>{c.titulo}</span>
                <strong>{c.valor}</strong>
                <small>{c.detalle}</small>
              </div>
            ))}
          </div>

          <section className="tarjeta tarjeta-tabla-pedidos tarjeta-lista-catalogo">
            <div className="cabeza-tarjeta-catalogo">
              <div>
                <h2>Tarifario por ruta</h2>
                <p className="ayuda">
                  Al pedir camiones, el panel sugiere esta tarifa y avisa si la que se escribe es más de {alertaPct} % mayor.
                  Gana la del mismo transportista y la del mismo origen.
                </p>
              </div>
              {tarifas.length > 0 && (
                <nav className="segmento-estado" aria-label="Estado de la tarifa">
                  {SEGMENTOS.map(([k, nombre]) => (
                    <Link key={k} href={urlEstado(k)} className={filtro === k ? 'activo' : undefined} aria-current={filtro === k ? 'true' : undefined}>{nombre}</Link>
                  ))}
                </nav>
              )}
            </div>
            {tarifas.length === 0 ? (
              <p className="vacio-catalogo">Todavía no hay tarifas. Agregue las rutas frecuentes, por ejemplo Planta Yacuiba → El Alto La Paz.</p>
            ) : visibles.length === 0 ? (
              <p className="vacio-catalogo">No hay tarifas en este estado.</p>
            ) : (
              <div className="tabla-desplazable"><table className="tabla-catalogo tabla-catalogo-v2 tabla-tarjetas tabla-tarifario">
                <thead><tr><th>Ruta</th><th>Transportista</th><th>Tarifa</th><th>Vigencia</th>{edita && <th><span className="solo-lector">Acciones</span></th>}</tr></thead>
                <tbody>{visibles.map(({ t, e }) => (
                  <tr key={t.id} className={e.clase === 'vencida' ? 'inactivo' : porVencer.some((x) => x.t.id === t.id) ? 'fila-atencion' : undefined}>
                    <td><strong>{ruta(t)}</strong>{t.nota && <div className="ayuda-campo">{t.nota}</div>}</td>
                    <td data-etiqueta="Transportista">{t.transportista?.razon_social ?? <span className="texto-suave">Cualquiera</span>}</td>
                    <td data-etiqueta="Tarifa" className="cifra-tabla"><span><strong>{dinero(t.tarifa, t.moneda)}</strong> por {nombreTipoTarifa(t.tarifa_tipo, tipos)}</span>
                      {porCamion(t) && <div className="ayuda-campo">{porCamion(t)}</div>}</td>
                    <td data-etiqueta="Vigencia"><span className={`etiqueta vigencia-${e.clase}`}>{e.texto}</span></td>
                    {edita && (
                      <td className="acciones">
                        <span className="botones-fila">
                          <Link href={`/catalogos/tarifas?editar=${t.id}`} className="boton secundario boton-chico boton-editar" aria-label={`Editar tarifa ${ruta(t)}`}><IconoTrazo d={ICONO_LAPIZ} tamano={16} />Editar</Link>
                          {e.clase !== 'futura' && (
                            <Link href={`/catalogos/tarifas?renovar=${t.id}`} className="boton secundario boton-chico boton-editar" aria-label={`Renovar tarifa ${ruta(t)} con un precio nuevo`}><IconoTrazo d={ICONO_RENOVAR} tamano={16} />Renovar</Link>
                          )}
                        </span>
                      </td>
                    )}
                  </tr>
                ))}</tbody>
              </table></div>
            )}
            {tarifas.length > 0 && (
              <p className="pie-lista-catalogo">
                <span>{visibles.length === tarifas.length ? `${tarifas.length} ${tarifas.length === 1 ? 'tarifa' : 'tarifas'}` : `${visibles.length} de ${tarifas.length} tarifas`}</span>
                <span>{vencidas.length ? `${vencidas.length} ${vencidas.length === 1 ? 'vencida queda' : 'vencidas quedan'} como historial.` : 'Las vencidas quedan como historial.'}</span>
              </p>
            )}
          </section>

          <div className="rejilla-ajustes-catalogo">
            <section className="tarjeta tarjeta-ajuste-catalogo">
              <div className="cabeza-tarjeta-catalogo">
                <div>
                  <h2>Formas de cobro</h2>
                  <p className="ayuda">
                    Por camión (cada viaje) o por peso: tarifa × toneladas × unidades por tonelada (1.000 kg ÷ kg de cada unidad).
                    Una forma ya usada no cambia sus kg: cree otra (por ejemplo «bolsa» de 40 kg) y desactive la anterior.
                  </p>
                </div>
              </div>
              <div className="tabla-desplazable"><table className="tabla-catalogo tabla-catalogo-v2 tabla-tarjetas tabla-formas-cobro">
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
                <details className="agregar agregar-catalogo">
                  <summary><IconoTrazo d={ICONO_MAS} tamano={16} />Agregar forma de cobro</summary>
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

            <section className="tarjeta tarjeta-ajuste-catalogo">
              <div className="cabeza-tarjeta-catalogo">
                <div>
                  <h2>Aviso de tarifa alta</h2>
                  <p className="ayuda">Al pedir camiones, el panel avisa cuando la tarifa escrita supera la del tarifario en más de este porcentaje.</p>
                </div>
              </div>
              <div className="cuerpo-ajuste-catalogo">
                {edita ? (
                  <FormularioAccion accion={fijarAlertaTarifa} boton="Guardar" claseBoton="boton secundario" clase="form-respuesta">
                    <label>Avisar si supera el tarifario en más de
                      <span className="campo-unidad"><input name="pct" inputMode="decimal" defaultValue={alertaPct} /><span>%</span></span>
                    </label>
                  </FormularioAccion>
                ) : (
                  <p>Se avisa cuando la tarifa supera la del tarifario en más de {alertaPct} %.</p>
                )}
              </div>
            </section>
          </div>
        </>
      )}
    </div>
    </>
  );
}
