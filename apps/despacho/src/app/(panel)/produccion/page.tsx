import AvisoLectura from '@/componentes/AvisoLectura';
import AvisoSaldoProvisional from '@/componentes/AvisoSaldoProvisional';
import AvisoEspacioSilos from '@/componentes/AvisoEspacioSilos';
import AvisoSiloSobreCapacidad from '@/componentes/AvisoSiloSobreCapacidad';
import Link from 'next/link';
import BotonImprimir from '@/componentes/BotonImprimir';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { cargarPlan } from '@/lib/planServidor';
import { toneladas } from '@/lib/lotesProducidos';
import { celdaT, claseStock, fechaCorta, nombreDia, sumarDias, type PlanProducto } from '@/lib/planProduccion';
import { armarLibres, cargarCapacidadLineas } from '@/lib/libresServidor';
import { textoCapacidad, textoEntrega, type CapacidadLinea, type LibresProducto } from '@/lib/libres';
import type { PlanAprobado } from '@/lib/planAprobado';
import { aprobarPlan, guardarModoPlan, guardarParametrosPlan, marcarParada, quitarParada } from './acciones';
import { BloqueClases, BloqueMateriaPrima } from './BloquesMateriaPrima';

export const dynamic = 'force-dynamic';

const DIAS_LARGOS = ['domingo', 'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado'];
const t = (kg: number) => `${Math.round(kg / 1000).toLocaleString('es-BO')} t`;
const diasTexto = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} ${n === 1 ? 'día' : 'días'}`;
/** «33,6 t/día (líneas medidas)», «No se produce (capacidad 0)» o «Sin límite de capacidad». */
const capTexto = (p: PlanProducto, conFuente = true) => {
  const c = p.producto.capacidadKg;
  if (c == null) return 'Sin límite de capacidad';
  if (c <= 0) return 'No se produce (capacidad 0)';
  const kg = `${(c / 1000).toLocaleString('es-BO', { maximumFractionDigits: 1 })} t/día`;
  return conFuente && p.producto.capacidadFuente ? `${kg} (${p.producto.capacidadFuente})` : kg;
};

/** Plan de producción (P1): stock liberado proyectado contra el Programa y producción sugerida. */
export default async function PaginaPlanProduccion({ searchParams }: { searchParams: Promise<{ vista?: string }> }) {
  const { vista } = await searchParams;
  const semanal = vista === 'semanas';
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, datos, lineas] = await Promise.all([consultarPermisos(supabase), cargarPlan(supabase), cargarCapacidadLineas(supabase)]);
  const { hoy, planes, paradas, sinPlanificar, error } = datos;
  // Etapa 3: toneladas libres a 30 días y capacidad de cada línea del producto (las presentaciones suman a su base).
  const libres = armarLibres(datos, lineas);
  const baseDe = new Map(datos.productos.map((p) => [p.id, p.base]));
  const lineasDe = (id: string) => lineas.filter((l) => l.producto_id && (baseDe.get(l.producto_id) ?? l.producto_id) === id);
  const diaHoy = DIAS_LARGOS[new Date(`${hoy}T12:00:00Z`).getUTCDay()];
  const urgentes = planes.filter((p) => p.quiebre && p.quiebre.fecha <= sumarDias(hoy, 7));
  const hoyProducir = planes.filter((p) => (p.dias[0]?.producirKg ?? 0) > 0);
  const editaParadas = permisos.registraLotes || permisos.esAdmin;
  const editaPlan = permisos.editaPlanta;
  const { aprobado } = datos;
  // Kg aprobados por día de cada producto (suma de sus líneas) para la fila «Plan aprobado».
  const aprobadoDe = (productoId: string) => {
    const m = new Map<string, { kg: number; congelado: boolean }>();
    for (const d of aprobado?.dias ?? []) {
      const base = d.producto_id ? (baseDe.get(d.producto_id) ?? d.producto_id) : null;
      if (base !== productoId) continue;
      const x = m.get(d.fecha) ?? { kg: 0, congelado: false };
      m.set(d.fecha, { kg: x.kg + Number(d.kg), congelado: x.congelado || d.congelado });
    }
    return m;
  };

  return (
    <>
    <AvisoLectura /><AvisoSaldoProvisional /><AvisoSiloSobreCapacidad />
    <section className="pagina-plan">
      <div className="cabecera-plan">
        <div className="titulo-plan">
          <span className="miga-plan">Planta › Plan de producción</span>
          <h1>Plan de producción</h1>
          <p>Hoy {diaHoy} {fechaCorta(hoy)} · Stock liberado frente a los envíos del Programa y los pedidos sin programar · Las variantes suman a su producto base</p>
        </div>
        <div className="acciones-plan no-imprimir">
          <nav className="vista-plan" aria-label="Vista del plan">
            <Link href="/produccion" className={semanal ? undefined : 'activo'} aria-current={semanal ? undefined : 'page'}>14 días</Link>
            <Link href="/produccion?vista=semanas" className={semanal ? 'activo' : undefined} aria-current={semanal ? 'page' : undefined}>8 semanas</Link>
          </nav>
          {planes.length > 0 && <a className="boton secundario" href="/produccion/exportar">Excel</a>}
          <BotonImprimir texto="Imprimir" />
        </div>
      </div>

      {error && <p className="mensaje-error" role="alert">No se pudo leer todo el plan: {error}</p>}

      <AvisoEspacioSilos datos={datos} ve={permisos.veBalance} />

      {urgentes.length > 0 && (
        <div className="aviso-plan" role="status">
          <span className="icono-aviso-plan" aria-hidden="true">!</span>
          <div>
            <strong>
              {urgentes.length === 1 ? '1 producto se queda' : `${urgentes.length} productos se quedan`} sin stock esta semana.
              {hoyProducir.length > 0 ? ' Hay que producir hoy.' : ''}
            </strong>
            <span>
              {urgentes.map((p) => `${p.producto.nombre}: faltan ${t(p.quiebre!.faltaKg)} desde el ${fechaCorta(p.quiebre!.fecha)} (se libera en ${diasTexto(p.producto.diasLiberacion)})`).join('. ')}.
            </span>
          </div>
          {!semanal && <a className="boton" href={`#plan-${urgentes[0]!.producto.producto_id}`}>Ver producción sugerida</a>}
        </div>
      )}

      {planes.some((p) => p.sinFechaKg > 0 || p.sinProgramarKg > 0) && (
        <div className="aviso-plan" role="status">
          <span className="icono-aviso-plan" aria-hidden="true">!</span>
          <div>
            <strong>Hay pedidos sin fecha de carga. El plan los cuenta en su fecha límite de entrega.</strong>
            <span>
              {planes.filter((p) => p.sinFechaKg > 0 || p.sinProgramarKg > 0).map((p) => [
                `${p.producto.nombre}: ${t(p.sinFechaKg)} sin fecha de carga${p.sinFechaHasta ? ` (la última vence el ${fechaCorta(p.sinFechaHasta)})` : ''}`,
                p.sinProgramarKg > 0 ? `${t(p.sinProgramarKg)} de pedidos confirmados todavía sin envíos en el Programa` : '',
                p.sinFechaSinPlazoKg > 0 ? `${t(p.sinFechaSinPlazoKg)} sin ningún plazo (no entran al cálculo)` : '',
              ].filter(Boolean).join(', ')).join('. ')}. Ponga la fecha de carga en el Programa para que el plan sea exacto.
            </span>
          </div>
        </div>
      )}

      {planes.length > 0 && <BloqueAprobado aprobado={aprobado} editaPlan={editaPlan} />}

      {planes.length === 0 ? (
        <div className="vacio-plan">
          <strong>Todavía no hay productos para planificar.</strong>
          <span>En Catálogos → Productos, abra un producto y active «Se planifica» con su capacidad, días hasta liberar y stock de seguridad.</span>
          {permisos.esAdmin && <Link className="boton" href="/catalogos?pestana=productos">Ir a Productos</Link>}
        </div>
      ) : (
        <div className="resumen-plan">
          {planes.map((p) => <TarjetaResumen key={p.producto.producto_id} plan={p} libres={libres[p.producto.producto_id]} lineas={lineasDe(p.producto.producto_id)} />)}
        </div>
      )}

      {!semanal && planes.map((p) => <TablaDias key={p.producto.producto_id} plan={p} aprobado={aprobado ? aprobadoDe(p.producto.producto_id) : null} />)}

      {planes.length > 0 && (
        <BloqueMateriaPrima hoy={hoy} mp={datos.materiaPrima} arribos={datos.arribos} catalogo={datos.catalogo} lineas={datos.lineas} editaPlan={editaPlan} />
      )}
      <BloqueClases clases={datos.clases} />

      <div className="paradas-plan">
        <div className="titulo-paradas">
          <strong>Paradas de planta</strong>
          <span>Feriados nacionales y mantenimiento programado. Toda la planta el día entero: el plan salta el día. Una línea o unas horas: el plan baja la capacidad de ese día.</span>
        </div>
        <ul className="lista-paradas">
          {paradas.length === 0 && <li className="sin-paradas">Sin paradas marcadas: la planta trabaja todos los días.</li>}
          {paradas.map((pa) => (
            <li key={pa.id}>
              <span>
                {nombreDia(pa.fecha)} {fechaCorta(pa.fecha)} · {pa.motivo}
                {` · ${pa.linea ?? 'toda la planta'}`}{pa.horas != null ? ` · ${Number(pa.horas).toLocaleString('es-BO')} h` : ' · todo el día'}
                {pa.creado_por ? ` · marcó ${pa.creado_por}` : ''}
              </span>
              {editaParadas && (
                <FormularioAccion accion={quitarParada.bind(null, pa.id)} boton="×" claseBoton="quitar-parada" confirmar={`¿Quitar la parada del ${fechaCorta(pa.fecha)}?`}>
                  <></>
                </FormularioAccion>
              )}
            </li>
          ))}
        </ul>
        {editaParadas && (
          <details className="marcar-parada no-imprimir">
            <summary className="boton-claro-plan">+ Marcar parada</summary>
            <FormularioAccion accion={marcarParada} boton="Guardar parada" cancelar>
              <label>Día<input type="date" name="fecha" min={hoy} required /></label>
              <label>Motivo<input name="motivo" maxLength={120} placeholder="Ej. Feriado, Mantenimiento programado" required /></label>
              <label>Línea
                <select name="linea_id" defaultValue="">
                  <option value="">Toda la planta</option>
                  {datos.lineas.map((l) => <option key={l.linea_id} value={l.linea_id}>{l.linea}</option>)}
                </select>
              </label>
              <label>Horas (vacío = todo el día)<input name="horas" inputMode="decimal" placeholder="Ej. 8" /></label>
            </FormularioAccion>
          </details>
        )}
      </div>

      <div className="inferior-plan">
        <TablaSemanas planes={planes} />
        <div className="parametros-plan">
          <strong>Parámetros del cálculo</strong>
          {planes.map((p) => (
            <dl key={p.producto.producto_id}>
              <dt>{p.producto.nombre}</dt>
              <dd>
                {capTexto(p)} · libera en {diasTexto(p.producto.diasLiberacion)} · seguridad {t(p.producto.seguridadKg)}
                {` · ${p.producto.nivelado ? `plan nivelado${p.ritmoNiveladoKg ? ` (${t(p.ritmoNiveladoKg)}/día)` : ''}` : 'lo más tarde posible'}`}
                {p.producto.loteMinimoKg ? ` · lote mínimo ${t(p.producto.loteMinimoKg)}` : ''}
              </dd>
            </dl>
          ))}
          {editaPlan && planes.map((p) => (
            <details key={`editar-${p.producto.producto_id}`} className="marcar-parada no-imprimir">
              <summary className="boton-claro-plan">Cambiar parámetros de {p.producto.nombre}</summary>
              <FormularioAccion accion={guardarParametrosPlan.bind(null, p.producto.producto_id)} boton="Guardar parámetros" cancelar>
                <label>Capacidad del producto (t/día, vacío = sin límite)
                  <input name="capacidad_t" inputMode="decimal" defaultValue={p.producto.capacidadCatalogoKg != null ? String(p.producto.capacidadCatalogoKg / 1000) : ''} />
                </label>
                <label>Días hasta liberar<input name="dias_liberacion" inputMode="numeric" defaultValue={String(p.producto.diasLiberacion)} required /></label>
                <label>Stock de seguridad (t)<input name="seguridad_t" inputMode="decimal" defaultValue={String(p.producto.seguridadKg / 1000)} required /></label>
                <label>Motivo del cambio<input name="motivo" maxLength={300} placeholder="Ej. Línea medida, nueva política de stock" required /></label>
              </FormularioAccion>
            </details>
          ))}
          {editaPlan && planes.map((p) => (
            <details key={`modo-${p.producto.producto_id}`} className="marcar-parada no-imprimir">
              <summary className="boton-claro-plan">Cambiar modo del plan de {p.producto.nombre}</summary>
              <FormularioAccion accion={guardarModoPlan.bind(null, p.producto.producto_id)} boton="Guardar modo" cancelar>
                <label>Modo
                  <select name="modo" defaultValue={p.producto.nivelado ? 'nivelado' : 'tarde'}>
                    <option value="tarde">Lo más tarde posible (menos stock)</option>
                    <option value="nivelado">Nivelado (ritmo parejo desde hoy)</option>
                  </select>
                </label>
                <label>Lote mínimo por día (t, vacío = sin mínimo)
                  <input name="lote_minimo_t" inputMode="decimal" defaultValue={p.producto.loteMinimoKg ? String(p.producto.loteMinimoKg / 1000) : ''} />
                </label>
                <label>Motivo del cambio<input name="motivo" maxLength={300} placeholder="Ej. Turnos parejos, arranque de línea caro" required /></label>
              </FormularioAccion>
            </details>
          ))}
          <dl><dt>Días de trabajo</dt><dd>Todos, menos las paradas marcadas</dd></dl>
          <p className="nota-parametros">La capacidad es la menor entre la del producto y la de sus líneas (kg/h × factor × horas de los turnos; la medida si la línea ya está medida). Los valores se cambian en Catálogos → Productos y Líneas. Lo más tarde posible deja menos stock; nivelado reparte parejo desde hoy y adelanta producción, sin atrasar nada.</p>
          {permisos.esAdmin && !editaPlan && <Link href="/catalogos?pestana=productos">Editar en Productos ›</Link>}
        </div>
      </div>

      {sinPlanificar.length > 0 && (
        <p className="sin-planificar">
          Con pedidos en el Programa pero sin planificar: {sinPlanificar.map((s) => `${s.nombre} (${t(s.kg)})`).join(', ')}.
          Actívelos con «Se planifica» en Catálogos → Productos.
        </p>
      )}
    </section>
    </>
  );
}

function TarjetaResumen({ plan: p, libres, lineas }: { plan: PlanProducto; libres?: LibresProducto; lineas: CapacidadLinea[] }) {
  const estado = p.quiebre ? 'rojo' : p.producirKg > 0 ? 'dorado' : 'verde';
  return (
    <div className={`tarjeta-plan borde-${estado}`}>
      <div className="cabeza-tarjeta-plan">
        <strong>{p.producto.nombre}</strong>
        <span className={`pildora-plan ${estado}`}>{p.quiebre ? `Quiebre el ${fechaCorta(p.quiebre.fecha)}` : p.producirKg > 0 ? 'Reponer stock' : 'Cubierto'}</span>
      </div>
      <div className="cifras-plan">
        <div><span>Liberado hoy</span><strong>{t(p.liberadoKg)}</strong><small>{p.enProcesoKg > 0 ? `+${toneladas(p.enProcesoKg)} en proceso` : 'Nada en proceso'}</small></div>
        <div>
          <span>Pedidos 14 días</span><strong>{t(p.pedidosKg)}</strong>
          <small className={p.atrasadoKg > 0 ? 'nota-roja' : undefined}>
            {p.atrasadoKg > 0 ? `${t(p.atrasadoKg)} atrasadas` : p.sinFechaKg > 0 ? `${t(p.sinFechaKg)} sin fecha de carga` : 'Al día'}
          </small>
        </div>
        <div><span>Producir</span><strong className="cifra-verde">{t(p.producirKg)}</strong><small>{p.producirHasta ? `hasta el ${fechaCorta(p.producirHasta)}` : 'Nada por ahora'}</small></div>
        <div>
          <span>Uso de planta</span><strong>{p.diasPlanta == null ? '—' : diasTexto(Math.round(p.diasPlanta * 10) / 10)}</strong>
          <small>{p.producto.capacidadKg != null && p.producto.capacidadKg > 0 ? `a ${capTexto(p)}` : capTexto(p)}</small>
        </div>
      </div>
      {libres && (
        <div className="libres-plan">
          <div className="cifra-libres-plan">
            <span>Libres 30 d · estimación</span>
            <strong>{libres.libresKg == null ? '—' : t(libres.libresKg)}</strong>
            {libres.sinMedir && <span className="etiqueta-sin-medir">capacidad sin medir</span>}
          </div>
          <div className="detalle-libres-plan">
            <small>
              {libres.libresKg == null ? 'Sin capacidad cargada en Catálogos → Productos' : `Ya descuenta ${t(p.producto.seguridadKg)} de seguridad · Para 1 t · ${textoEntrega(libres, 1000)}`}
              {libres.limitaMateriaPrima ? ' · limitado por la materia prima que hay y la que llega' : ''}
              {libres.conAtraso ? ' · hay pedidos que salen tarde aun a capacidad; lo libre es para después de ponerse al día'
                : libres.faltaDesde ? ` · aun a capacidad baja del stock de seguridad desde el ${fechaCorta(libres.faltaDesde)}` : ''}
            </small>
            {lineas.map((l) => (
              <small key={l.linea_id}>{lineas.length > 1 ? `${l.linea}: ` : ''}{textoCapacidad(l)}{lineas.length > 1 && !l.medida ? ' · sin medir' : ''}</small>
            ))}
          </div>
        </div>
      )}
      {p.conflictosAprobado.length > 0 && (
        <p className="tarde-plan">
          El plan aprobado pide más de lo que se puede: {p.conflictosAprobado.map((c) => `${fechaCorta(c.fecha)} ${t(c.aprobadoKg)} (se puede ${t(c.posibleKg)})`).join(', ')}. Cambie esos días con motivo en el plan aprobado.
        </p>
      )}
      {p.fueraHorizonteKg > 0 && (
        <p className="nota-semanas">Hay {t(p.fueraHorizonteKg)} de pedidos que vencen después de los {p.horizonte.length} días del plan: se cuentan el último día.</p>
      )}
      {(p.ritmoNiveladoKg != null || p.extraPorLoteKg > 0) && (
        <p className="nota-parametros">
          {p.ritmoNiveladoKg != null ? `Plan nivelado: ${t(p.ritmoNiveladoKg)} por día desde hoy, sin atrasar ningún pedido.` : ''}
          {p.extraPorLoteKg > 0 ? ` El lote mínimo agrega ${t(p.extraPorLoteKg)} al stock.` : ''}
        </p>
      )}
      {p.loteMayorQueCapacidad && (
        <p className="tarde-plan">El lote mínimo de este producto es más de lo que la planta produce en algunos días: esos días quedan por debajo del mínimo. Revise el lote mínimo.</p>
      )}
      {p.tardeKg > 0 && (
        <p className="tarde-plan">
          Aun produciendo a capacidad no se llega a tiempo: desde el {fechaCorta(p.tardeDesde!)} faltan hasta {t(p.tardeKg)}. Revise el Programa con comercial.
        </p>
      )}
    </div>
  );
}

function BloqueAprobado({ aprobado, editaPlan }: { aprobado: PlanAprobado | null; editaPlan: boolean }) {
  return (
    <div className="paradas-plan">
      <div className="titulo-paradas">
        <strong>{aprobado ? `Plan aprobado · versión ${aprobado.version}` : 'Plan aprobado'}</strong>
        <span>
          {aprobado
            ? `Aprobado el ${fechaCorta(aprobado.aprobado_en.slice(0, 10))}${aprobado.aprobado_por ? ` por ${aprobado.aprobado_por}` : ''}. Hasta el ${fechaCorta(aprobado.congelado_hasta)} queda congelado: aprobar de nuevo no lo cambia, solo un cambio con motivo. Las metas de los turnos salen de este plan.${aprobado.nota ? ` Nota: ${aprobado.nota}` : ''}`
            : 'Todavía no hay un plan aprobado. Mientras tanto, las metas de los turnos salen del plan sugerido, que cambia con cada registro.'}
        </span>
      </div>
      <p className="no-imprimir">
        <Link href="/produccion/cumplimiento">Ver cumplimiento del plan ›</Link>
      </p>
      {editaPlan && (
        <details className="marcar-parada no-imprimir">
          <summary className="boton-claro-plan">{aprobado ? 'Aprobar el plan sugerido como versión nueva' : 'Aprobar el plan sugerido'}</summary>
          <FormularioAccion accion={aprobarPlan} boton="Aprobar plan" cancelar>
            <p>Se guarda lo sugerido de hoy en adelante, repartido por línea. {aprobado ? 'Los días congelados quedan como en la versión anterior.' : ''}</p>
            <label>Nota (opcional)<input name="nota" maxLength={300} placeholder="Ej. Plan de la semana acordado con comercial" /></label>
          </FormularioAccion>
        </details>
      )}
    </div>
  );
}

function TablaDias({ plan: p, aprobado }: { plan: PlanProducto; aprobado: Map<string, { kg: number; congelado: boolean }> | null }) {
  const seg = p.producto.seguridadKg;
  const hayLibera = p.dias.some((d) => d.liberaKg > 0);
  const filas: { titulo: string; detalle: string; celdas: { texto: string; clase?: string }[] }[] = [
    {
      titulo: 'Pedidos', detalle: p.dias.some((d) => d.sinFechaKg > 0) ? '* sin fecha de carga, en su plazo' : 'Envíos del Programa',
      celdas: p.dias.map((d, i) => ({
        texto: d.pedidoKg > 0 ? `${celdaT(d.pedidoKg)}${d.sinFechaKg > 0 ? '*' : ''}` : '–',
        clase: d.pedidoKg > 0 ? (i === 0 && p.atrasadoKg > 0 ? 'celda-pp falta' : 'celda-pp fuerte') : 'celda-pp vacia',
      })),
    },
    {
      titulo: 'Producir (sugerido)', detalle: p.producto.capacidadKg != null && p.producto.capacidadKg > 0 ? `Hasta ${capTexto(p, false)}` : capTexto(p),
      celdas: p.dias.map((d) => (d.parada ? { texto: 'Parada', clase: 'celda-pp parada' } : d.producirKg > 0 ? { texto: celdaT(d.producirKg), clase: 'celda-pp producir' } : { texto: '–', clase: 'celda-pp vacia' })),
    },
    ...(hayLibera ? [{
      titulo: 'Se libera', detalle: `${diasTexto(p.producto.diasLiberacion)} después`,
      celdas: p.dias.map((d) => (d.liberaKg > 0 ? { texto: celdaT(d.liberaKg), clase: 'celda-pp libera' } : { texto: '–', clase: 'celda-pp vacia' })),
    }] : []),
    ...(aprobado ? [{
      titulo: 'Plan aprobado', detalle: 'Meta de las líneas · ° congelado',
      celdas: p.dias.map((d) => {
        const a = aprobado.get(d.fecha);
        return a ? { texto: `${celdaT(a.kg)}${a.congelado ? '°' : ''}`, clase: 'celda-pp fuerte' } : { texto: '–', clase: 'celda-pp vacia' };
      }),
    }] : []),
    {
      titulo: 'Stock con el plan', detalle: 'Liberado al cierre del día',
      celdas: p.dias.map((d) => ({ texto: celdaT(d.stockKg), clase: `celda-pp ${claseStock(d.stockKg, seg)}` })),
    },
    ...(p.quiebre ? [{
      titulo: 'Stock sin producir', detalle: 'Si no se produce nada',
      celdas: p.dias.map((d) => ({ texto: celdaT(d.stockSinPlanKg), clase: `celda-pp ${claseStock(d.stockSinPlanKg, seg)}` })),
    }] : []),
  ];
  return (
    <div className="proyeccion-plan" id={`plan-${p.producto.producto_id}`}>
      <div className="cabeza-proyeccion">
        <div>
          <h2>{p.producto.nombre} · próximos {p.dias.length} días</h2>
          <p>
            Se libera {diasTexto(p.producto.diasLiberacion)} después de producir · Stock de seguridad {t(seg)}
            {` · Capacidad ${capTexto(p)}`}
            {p.sinFechaKg > 0 ? ` · ${t(p.sinFechaKg)} sin fecha de carga, contadas en su fecha límite de entrega` : ''}
          </p>
        </div>
        <div className="leyenda-plan" aria-hidden="true">
          <span><i className="cubierto" />Cubierto</span><span><i className="bajo" />Bajo seguridad</span><span><i className="falta" />Falta</span>
        </div>
      </div>
      <div className="desliza-plan">
        <table className="tabla-plan">
          <thead>
            <tr>
              <th scope="col">Toneladas</th>
              {p.dias.map((d, i) => (
                <th key={d.fecha} scope="col" className={d.parada ? 'dia-parada' : i === 0 ? 'dia-hoy' : undefined}>
                  <span>{d.parada ? 'Parada' : nombreDia(d.fecha)}</span>{d.fecha.slice(8, 10)}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {filas.map((f) => (
              <tr key={f.titulo}>
                <th scope="row"><strong>{f.titulo}</strong><small>{f.detalle}</small></th>
                {f.celdas.map((c, i) => <td key={i}><span className={c.clase}>{c.texto}</span></td>)}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {/* En el celular: lista de los días con movimiento. */}
      <ul className="dias-celular-plan">
        {p.dias.filter((d) => d.pedidoKg > 0 || d.producirKg > 0 || d.liberaKg > 0).map((d) => (
          <li key={d.fecha}>
            <strong>{nombreDia(d.fecha)} {d.fecha.slice(8, 10)}</strong>
            <span>
              {[d.producirKg > 0 && `Producir ${celdaT(d.producirKg)}`, d.pedidoKg > 0 && `Pedido ${celdaT(d.pedidoKg)}`, d.liberaKg > 0 && `Se libera ${celdaT(d.liberaKg)}`]
                .filter(Boolean).join(' · ')}
            </span>
            <span className={`celda-pp ${claseStock(d.stockKg, seg)}`}>{celdaT(d.stockKg)}</span>
          </li>
        ))}
        <li className="nota-celular-plan">A la derecha: stock liberado al cierre del día (t).</li>
      </ul>
    </div>
  );
}

function TablaSemanas({ planes }: { planes: PlanProducto[] }) {
  if (planes.length === 0) return <div />;
  const semanas = planes[0]!.semanas;
  const sinPedidos = planes.filter((p) => p.semanas.every((s) => s.pedidoKg === 0)).map((p) => p.producto.nombre);
  return (
    <div className="semanas-plan">
      <div className="cabeza-semanas">
        <h2>Después: próximas {semanas.length} semanas</h2>
        <span>Toneladas a producir por semana (pedidos entre paréntesis). Mira todo el horizonte: si una semana no alcanza, adelanta producción.</span>
      </div>
      <div className="desliza-plan">
        <table className="tabla-plan tabla-semanas">
          <thead>
            <tr><th scope="col">Semana del</th>{semanas.map((s) => <th key={s.desde} scope="col">{fechaCorta(s.desde)}</th>)}</tr>
          </thead>
          <tbody>
            {planes.map((p) => (
              <tr key={p.producto.producto_id}>
                <th scope="row"><strong>{p.producto.nombre}</strong></th>
                {p.semanas.map((s) => (
                  <td key={s.desde}>
                    {s.producirKg > 0 || s.pedidoKg > 0
                      ? <><b>{celdaT(s.producirKg)}</b><small>({celdaT(s.pedidoKg)})</small></>
                      : <span className="celda-pp vacia">–</span>}
                    {(s.parada ?? 0) > 0 && <small>{s.parada} {s.parada === 1 ? 'parada' : 'paradas'}</small>}
                  </td>
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {sinPedidos.length > 0 && (
        <p className="nota-semanas">{sinPedidos.join(' y ')} no {sinPedidos.length === 1 ? 'tiene' : 'tienen'} pedidos programados en estas semanas. Cuando comercial cargue envíos, aparecerán aquí.</p>
      )}
    </div>
  );
}
