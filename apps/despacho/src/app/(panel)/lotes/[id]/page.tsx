import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { navesSugeridas } from '@/lib/naves';
import { notFound, redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { formatoKg, nombrePresentacion } from '@/lib/lotes';
import { formatoHora } from '@/lib/tipos';
import {
  AVISO_VENCIMIENTO_DIAS, claseEstadoLote, MOTIVOS_AJUSTE, nombreEstadoLote, nombreMotivo, saldoTexto, situacionVencimiento,
  TIPOS_MOVIMIENTO, type LoteProducido,
} from '@/lib/lotesProducidos';
import FormularioAccion from '@/componentes/FormularioAccion';
import DatosCostoBloque from '@/componentes/DatosCosto';
import type { DatosCosto } from '@/lib/datosCosto';
import { Req } from '@/componentes/Obligatorio';
import CalidadLote, { ResumenCalidad } from '@/componentes/CalidadLote';
import NoConformeLote from '@/componentes/NoConformeLote';
import { cargarNoConforme } from '@/lib/noConformeServidor';
import { cargarCalidad } from '@/lib/calidadServidor';
import ComposicionLote, { type ClaseHermana } from '@/componentes/ComposicionLote';
import { composicionDe, evaluarComposicion, type ClaseTamano } from '@/lib/composicion';
import { ajustarLote, corregirLote, corregirMovimiento } from '../acciones';

export const dynamic = 'force-dynamic';

type Movimiento = {
  id: string; tipo: string; motivo_tipo: string | null; unidades: number | null; kg: number; motivo: string | null; creado_en: string;
  usuario: { nombre: string } | null;
  corrige_id: string | null; aprobador: { nombre: string } | null;
};
type Solicitud = {
  id: string; clase: 'ajuste' | 'correccion'; corrige_id: string | null; motivo_tipo: string | null; unidades: number | null; kg: number;
  motivo: string; limite_kg: number; solicitado_en: string; solicitante: { nombre: string } | null;
};

const fecha = (d: string | null) => (d ? `${d.slice(8)}/${d.slice(5, 7)}/${d.slice(0, 4)}` : '—');

/** Ficha del lote producido: datos, saldo, vencimiento, movimientos, ajustes y corrección. */
export default async function FichaLote({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ nuevo?: string }> }) {
  const [{ id }, { nuevo }] = await Promise.all([params, searchParams]);
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: lote }, { data: movs }, { data: config }, { data: pend }, { data: navesUsadas }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('lotes_producidos')
      .select('*, producto:productos(nombre, vida_util_dias, control_rojo_fenol, intervalo_rojo_fenol_min, control_fisico, producto_base_id, muestreo_tres_etapas, clase_tamano), registro:usuarios!lotes_producidos_registrado_por_fkey(nombre)')
      .eq('id', id).maybeSingle(),
    supabase.from('movimientos_lote')
      .select('id, tipo, motivo_tipo, unidades, kg, motivo, creado_en, corrige_id, usuario:usuarios!movimientos_lote_registrado_por_fkey(nombre), aprobador:usuarios!movimientos_lote_aprobado_por_fkey(nombre)')
      .eq('lote_id', id).order('creado_en', { ascending: false }),
    supabase.from('configuracion').select('valor').eq('clave', 'lotes_aviso_vencimiento_dias').maybeSingle(),
    // L1: ajustes y correcciones sobre el límite que esperan aprobación (no mueven el saldo).
    supabase.from('ajustes_lote_solicitudes')
      .select('id, clase, corrige_id, motivo_tipo, unidades, kg, motivo, limite_kg, solicitado_en, solicitante:usuarios!ajustes_lote_solicitudes_solicitado_por_fkey(nombre)')
      .eq('lote_id', id).eq('estado', 'pendiente').order('solicitado_en', { ascending: false }),
    // L4: naves usadas en lotes recientes, para elegir con un toque al liberar.
    supabase.from('lotes_producidos').select('nave').not('nave', 'is', null).order('creado_en', { ascending: false }).limit(60),
  ]);
  if (!lote) notFound();
  // Etapa 2: datos para el costo (solo administración y gerencia: puede_ver_costo_planta en la base). Solo si el lote salió de turnos de planta.
  const costo = permisos.veCostoPlanta ? (await supabase.rpc('lote_datos_costo', { p_lote: id })).data as DatosCosto | null : null;
  // La materia prima se ve en su recepción; los aditivos sí usan esta ficha para su análisis y liberación.
  if ((lote as { clase?: string }).clase === 'materia_prima') {
    const { data: rec } = await supabase.from('recepciones_planta').select('id').eq('lote_id', id).maybeSingle();
    if (rec) redirect(`/produccion/recepciones/${rec.id}`);
  }
  const l = lote as unknown as LoteProducido & { producto: { nombre: string; vida_util_dias: number | null; control_rojo_fenol: boolean; intervalo_rojo_fenol_min: number | null; control_fisico: boolean; producto_base_id: string | null; muestreo_tres_etapas: boolean; clase_tamano: ClaseTamano | null } | null; registro: { nombre: string } | null };
  const aviso = Number(config?.valor) > 0 ? Number(config?.valor) : AVISO_VENCIMIENTO_DIAS;
  const v = situacionVencimiento(l.vence, hoyBolivia(), aviso);
  const granel = l.presentacion === 'granel';
  const unidad = granel ? 'kg' : l.presentacion === 'big_bag_1200' ? 'big bags' : 'sacos';
  const movimientos = (movs ?? []) as unknown as Movimiento[];
  const pendientes = (pend ?? []) as unknown as Solicitud[];
  // L1: qué movimiento corrigió a cuál, y cuáles tienen una corrección esperando aprobación.
  const correccionDe = new Map(movimientos.filter((m) => m.corrige_id).map((m) => [m.corrige_id!, m]));
  const porId = new Map(movimientos.map((m) => [m.id, m]));
  const conCorreccionPendiente = new Set(pendientes.map((p) => p.corrige_id).filter(Boolean));
  const limiteKg = Math.min(1000, Math.round(0.02 * Number(l.kg_producidos) * 10) / 10);
  const cantidadTexto = (presentacion: string, unidades: number | null, kg: number) =>
    `${kg > 0 ? '+' : '−'}${saldoTexto(presentacion, unidades == null ? null : Math.abs(unidades), Math.abs(kg))}`;
  // Las variantes (C-1, C-2…) usan la plantilla y los controles de su producto base.
  const baseId = l.producto?.producto_base_id ?? null;
  const { data: base } = baseId
    ? await supabase.from('productos').select('id, nombre, control_rojo_fenol, intervalo_rojo_fenol_min, control_fisico, muestreo_tres_etapas').eq('id', baseId).maybeSingle()
    : { data: null };
  const plantilla = (base ?? l.producto) as { nombre: string; control_rojo_fenol: boolean; intervalo_rojo_fenol_min: number | null; control_fisico: boolean; muestreo_tres_etapas: boolean } | null;
  const familia = base?.id ?? l.producto_id;
  const [calidad, { data: clases }, { count: cargas }] = await Promise.all([
    cargarCalidad(supabase, l.id, familia),
    // Fase 2b: clases de tamaño de la misma familia y si el lote ya cargó algún camión.
    supabase.from('productos').select('id, nombre, clase_tamano').eq('producto_base_id', familia).eq('activo', true)
      .not('clase_tamano', 'is', null).order('nombre'),
    supabase.from('cargas_lote').select('id', { count: 'exact', head: true }).eq('lote_producido_id', l.id),
  ]);
  const noConforme = (lote as { clase?: string }).clase === 'terminado' ? await cargarNoConforme(supabase, l.id) : null;
  const separadoDe = noConforme?.casos.find((c) => c.lote_id === l.id && c.separado_de)?.separado_de ?? null;
  const claseLote = l.producto?.clase_tamano ?? null;
  const hermanas = ((clases ?? []) as { id: string; nombre: string; clase_tamano: ClaseTamano }[])
    .filter((h) => h.id !== l.producto_id).map((h): ClaseHermana => ({ id: h.id, nombre: h.nombre, clase: h.clase_tamano }));
  const conComposicion = calidad.parametros.some((p) => p.activo && p.clase_tamano);
  const composicion = composicionDe(calidad.parametros, calidad.analisis);
  const evalComp = composicion ? evaluarComposicion(composicion, claseLote) : null;
  const cargado = (cargas ?? 0) > 0;
  const destino = evalComp?.cumple === false && evalComp.sugerida && !cargado ? hermanas.find((h) => h.clase === evalComp.sugerida) : undefined;

  const producidas = granel ? Number(l.kg_producidos) : Number(l.unidades_producidas ?? 0);
  const enSaldo = granel ? Number(l.saldo_kg) : Number(l.saldo_unidades ?? 0);
  const pctSaldo = producidas > 0 ? Math.max(0, Math.min(100, Math.round((enSaldo / producidas) * 100))) : 0;
  const salio = Math.max(0, producidas - enSaldo);
  const vida = Number(l.producto?.vida_util_dias) || 0;
  const pctVida = v && vida > 0 ? Math.max(0, Math.min(100, Math.round(((vida - v.dias) / vida) * 100))) : 0;

  return (
    <>
    <AvisoLectura />
    <section className="tarjeta pagina-ficha-lote">
      <p className="migas"><Link href="/lotes">Lotes</Link> / {l.codigo}</p>
      {nuevo && <div className="mensaje-ok" role="status">Lote {l.codigo} registrado. {l.estado === 'liberado' ? 'Entró liberado como inventario inicial.' : 'Queda «En producción» hasta que calidad lo libere: registre abajo los controles y el certificado.'}</div>}
      <div className="cabecera-lote">
        <div className="titulo-lote">
          <div className="ficha-lote-cabecera">
            <h1>{l.codigo} · {l.producto?.nombre ?? '—'}</h1>
            <span className={`etiqueta-estado ${claseEstadoLote(l.estado)}`}>{nombreEstadoLote(l.estado)}</span>
          </div>
          <p className="datos-lote">
            Producido el {fecha(l.fecha_produccion)} · {nombrePresentacion(l.presentacion)}{l.nave && <> · Nave {l.nave}</>}
            {' · '}{l.origen === 'inventario_inicial' ? 'Inventario inicial' : 'Producción'}
            {' · '}Registró {l.registro?.nombre ?? '—'}, {formatoHora(l.creado_en)}
          </p>
          {base && <p className="datos-lote">Calidad con la plantilla de <Link href={`/lotes/plantillas?producto=${base.id}`}>{base.nombre}</Link></p>}
          {l.observaciones && <p className="datos-lote">Observaciones: {l.observaciones}</p>}
        </div>
        <div className="acciones-cabecera-lote no-imprimir">
          <Link className="boton secundario" href={`/lotes/${l.id}/coa`}>{l.estado === 'liberado' ? 'Certificado (COA)' : 'Certificado (borrador)'}</Link>
          {(lote as { clase?: string }).clase === 'terminado' && <Link className="boton secundario" href={`/calidad/terminado?lote=${l.id}`}>Calidad</Link>}
          <Link className="boton secundario" href={`/produccion/trazabilidad?lote=${l.id}`}>Trazabilidad</Link>
        {permisos.registraLotes && (
          <>
            <details className="agregar agregar-boton menu-accion-lote">
              <summary>Ajustar saldo</summary>
              <FormularioAccion accion={ajustarLote.bind(null, l.id, granel)} boton="Guardar ajuste" cancelar clase="form-ajuste">
                <p className="ayuda">Para pérdidas reales o un conteo físico. Si un registro quedó mal, use «Corregir» en ese movimiento.</p>
                <div className="pastillas" role="radiogroup" aria-label="Sentido del ajuste">
                  <label className="pastilla"><input type="radio" name="sentido" value="sale" defaultChecked /><span>Sale del saldo</span></label>
                  <label className="pastilla"><input type="radio" name="sentido" value="entra" /><span>Entra al saldo</span></label>
                </div>
                <label>Cantidad ({unidad}) <Req />
                  <input name="cantidad" inputMode="decimal" required autoComplete="off" placeholder={granel ? 'Ej. 120,5' : 'Ej. 3'} />
                </label>
                <label>Tipo <Req />
                  <select name="motivo_tipo" required defaultValue="">
                    <option value="" disabled>Seleccione…</option>
                    {MOTIVOS_AJUSTE.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                  </select>
                </label>
                <p className="ayuda">Para sumar al saldo solo vale Conteo físico o Reproceso.</p>
                <label>Detalle <Req />
                  <input name="motivo" required minLength={10} maxLength={300} placeholder="Ej. 3 sacos rotos al apilar en la nave 2" />
                </label>
                <p className="ayuda">Más de {formatoKg(limiteKg)} (1.000 kg o el 2 % del lote, lo que sea menor) queda pendiente hasta que lo apruebe gerencia o el administrador.</p>
              </FormularioAccion>
            </details>
            <details className="agregar agregar-boton menu-accion-lote">
              <summary>Corregir datos</summary>
              <FormularioAccion accion={corregirLote.bind(null, l.id)} boton="Guardar corrección" cancelar clase="form-ajuste">
                <label>N.º de lote <input name="codigo" maxLength={40} defaultValue={l.codigo} style={{ textTransform: 'uppercase' }} /></label>
                <label>Fecha de producción <input name="fecha_produccion" type="date" defaultValue={l.fecha_produccion} max={hoyBolivia()} /></label>
                <label>Nave <input name="nave" maxLength={40} defaultValue={l.nave ?? ''} /></label>
                <label>Observaciones <textarea name="observaciones" maxLength={500} rows={2} defaultValue={l.observaciones ?? ''} /></label>
                <p className="ayuda">La cantidad no se corrige aquí: use «Ajustar saldo», que deja el motivo registrado.</p>
              </FormularioAccion>
            </details>
          </>
        )}
        </div>
      </div>

      <div className="resumen-ficha-lote" aria-label="Resumen del lote">
        <div className="tarjeta-resumen-lote borde-verde">
          <span className="etiqueta-tarjeta-lote">Saldo en almacén</span>
          <strong>{saldoTexto(l.presentacion, l.saldo_unidades, Number(l.saldo_kg))}{!granel && <> · {formatoKg(Number(l.saldo_kg))}</>}</strong>
          <span className="barra-lote" aria-hidden="true"><span style={{ width: `${pctSaldo}%` }} /></span>
          <span className="nota-tarjeta-lote">
            {separadoDe ? `Separados de ${separadoDe} por Calidad` : <>{granel ? formatoKg(enSaldo) : enSaldo} de {saldoTexto(l.presentacion, l.unidades_producidas, Number(l.kg_producidos))} producidos</>}
            {salio > 0 ? ` · salieron ${granel ? formatoKg(salio) : saldoTexto(l.presentacion, salio, 0)}` : ' · nada cargado aún'}
          </span>
        </div>
        <div className={`tarjeta-resumen-lote${v?.tipo === 'vencido' ? ' borde-rojo' : v?.tipo === 'por_vencer' ? ' borde-dorado' : ''}`}>
          <span className="etiqueta-tarjeta-lote">Vence</span>
          <strong className={v?.tipo === 'vencido' ? 'cifra-roja' : v?.tipo === 'por_vencer' ? 'cifra-ambar' : undefined}>{fecha(l.vence)}</strong>
          {v && vida > 0 && <span className={`barra-lote${v.tipo === 'vigente' ? '' : ' barra-ambar'}`} aria-hidden="true"><span style={{ width: `${pctVida}%` }} /></span>}
          <span className="nota-tarjeta-lote">
            {!v ? <>Vida útil sin fijar. <Link href="/catalogos?pestana=productos">Fíjela en Catálogos → Productos</Link></>
              : v.dias < 0 ? `Vencido hace ${-v.dias} días` : v.dias === 0 ? 'Vence hoy' : `Faltan ${v.dias} días`}
            {v && vida > 0 && ` · vida útil ${vida} días`}
          </span>
        </div>
        <ResumenCalidad estado={l.estado} requisitos={calidad.requisitos} />
      </div>

      <CalidadLote
        loteId={l.id}
        estado={l.estado}
        registradoEn={l.creado_en}
        controlRojoFenol={Boolean(plantilla?.control_rojo_fenol)}
        intervaloMin={Number(plantilla?.intervalo_rojo_fenol_min) || 120}
        controlFisico={Boolean(plantilla?.control_fisico)}
        muestreoEtapas={Boolean(plantilla?.muestreo_tres_etapas)}
        calidad={calidad}
        puedeRegistrar={permisos.registraLotes}
        hoy={hoyBolivia()}
        claseRegistrada={claseLote}
        reclasificar={destino && claseLote ? { productoId: destino.id, clase: destino.clase, registrada: claseLote } : null}
        nave={l.nave}
        naves={granel ? null : navesSugeridas((navesUsadas ?? []).map((r) => r.nave))}
        separado={separadoDe !== null}
        noConforme={noConforme && <NoConformeLote loteId={l.id} estado={l.estado} saldoKg={Number(l.saldo_kg)} saldoUnidades={l.saldo_unidades} granel={granel}
          casos={noConforme.casos} alcance={noConforme.alcance} enlaces={noConforme.enlaces} puedeRegistrar={permisos.registraLotes} />}
        composicion={conComposicion ? (
          <ComposicionLote loteId={l.id} estado={l.estado} composicion={composicion} clase={claseLote} nombreProducto={l.producto?.nombre ?? '—'}
            hermanas={hermanas} cargado={cargado} puedeRegistrar={permisos.registraLotes} />
        ) : null}
      >
        <section className="seccion-calidad movimientos-lote" aria-label="Movimientos">
          {pendientes.length > 0 && (
            <div className="aviso-ajuste-pendiente" role="status">
              <strong>{pendientes.length === 1 ? '1 ajuste espera aprobación' : `${pendientes.length} ajustes esperan aprobación`}</strong>
              <span>El saldo no cambia hasta que lo apruebe gerencia o el administrador.{permisos.apruebaAjustesLote && <> <Link href="/lotes/ajustes">Revisar</Link></>}</span>
            </div>
          )}
          <div className="cabeza-seccion-lote">
            <h3>Movimientos</h3>
            <span className="detalle">{movimientos.length} {movimientos.length === 1 ? 'movimiento' : 'movimientos'}</span>
          </div>
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas tabla-pedidos tabla-mov-lote">
              <thead><tr><th>Fecha</th><th>Movimiento</th><th className="num">Cantidad</th><th>Motivo · quién</th><th className="no-imprimir">Acción</th></tr></thead>
              <tbody>
                {pendientes.map((p) => (
                  <tr key={p.id} className="mov-pendiente">
                    <td data-etiqueta="Fecha">{formatoHora(p.solicitado_en)}</td>
                    <td data-etiqueta="Movimiento">{p.clase === 'ajuste' ? 'Ajuste' : 'Corrección'}{p.motivo_tipo && ` · ${nombreMotivo(p.motivo_tipo)}`}<div className="detalle texto-aviso">Pendiente de aprobar</div></td>
                    <td data-etiqueta="Cantidad" className="num detalle kx-nowrap">({cantidadTexto(l.presentacion, p.unidades, Number(p.kg))})</td>
                    <td data-etiqueta="Motivo">{p.motivo}<div className="detalle">{p.solicitante?.nombre ?? '—'}</div></td>
                    <td data-etiqueta="Acción" className="detalle no-imprimir">No mueve saldo</td>
                  </tr>
                ))}
                {movimientos.map((m) => {
                  const corregido = correccionDe.get(m.id);
                  const original = m.corrige_id ? porId.get(m.corrige_id) : undefined;
                  const corregible = permisos.registraLotes && (m.tipo === 'ajuste' || m.tipo === 'inventario_inicial') && !corregido && !conCorreccionPendiente.has(m.id);
                  return (
                    <tr key={m.id} className={corregido ? 'mov-anulado' : undefined}>
                      <td data-etiqueta="Fecha">{formatoHora(m.creado_en)}</td>
                      <td data-etiqueta="Movimiento">
                        {TIPOS_MOVIMIENTO[m.tipo] ?? m.tipo}{m.motivo_tipo && <div className="detalle">{nombreMotivo(m.motivo_tipo)}</div>}
                        {original && <div className="detalle">anula el del {formatoHora(original.creado_en)}</div>}
                        {corregido && <div className="detalle">Anulado el {formatoHora(corregido.creado_en)}</div>}
                        {m.aprobador && <div className="detalle">Aprobó {m.aprobador.nombre}</div>}
                      </td>
                      <td data-etiqueta="Cantidad" className={`num kx-nowrap ${Number(m.kg) < 0 ? 'texto-rojo' : 'texto-verde'}`}>
                        {cantidadTexto(l.presentacion, m.unidades, Number(m.kg))}
                      </td>
                      <td data-etiqueta="Motivo">{m.motivo ?? '—'}<div className="detalle">{m.usuario?.nombre ?? '—'}</div></td>
                      <td data-etiqueta="Acción" className="no-imprimir">
                        {corregido ? <span className="detalle">Corregido</span>
                          : conCorreccionPendiente.has(m.id) ? <span className="detalle">Corrección pendiente</span>
                          : corregible ? (
                            <details className="agregar agregar-boton menu-corregir-mov">
                              <summary>Corregir</summary>
                              <FormularioAccion accion={corregirMovimiento.bind(null, m.id)} boton="Anular movimiento" cancelar clase="form-ajuste">
                                <p className="ayuda">Se registra el mismo movimiento en sentido contrario, enlazado a este. No se borra nada.</p>
                                <p className="mov-a-anular"><strong>{TIPOS_MOVIMIENTO[m.tipo] ?? m.tipo}{m.motivo_tipo && ` · ${nombreMotivo(m.motivo_tipo)}`} · {cantidadTexto(l.presentacion, m.unidades, Number(m.kg))}</strong><br />
                                  {formatoHora(m.creado_en)} · {m.usuario?.nombre ?? '—'}{m.motivo && ` · «${m.motivo}»`}</p>
                                <p className="ayuda">Efecto en el saldo: {cantidadTexto(l.presentacion, m.unidades == null ? null : -m.unidades, -Number(m.kg))}{Math.abs(Number(m.kg)) > limiteKg && ' · supera el límite del lote: quedará pendiente de aprobación'}</p>
                                <label>¿Por qué se corrige? <Req />
                                  <textarea name="motivo" required minLength={10} maxLength={300} rows={2} placeholder="Ej. Se registró en el lote equivocado" />
                                </label>
                              </FormularioAccion>
                            </details>
                          ) : m.tipo === 'carga' ? <span className="detalle">Se corrige en la carga</span> : null}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </section>
      </CalidadLote>
      {costo && costo.turnos.length > 0 && (
        <DatosCostoBloque d={costo} hrefCsv={`/lotes/${id}/costo`}
          nota={`Suma de ${costo.turnos.length === 1 ? 'el turno que produjo' : `los ${costo.turnos.length} turnos que produjeron`} el lote. Si esos turnos envasaron otros lotes, sus cifras van completas; la harina liberada y las bolsas son solo de este lote.`} />
      )}
    </section>
    </>
  );
}
