import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { formatoFecha, INCOTERMS } from '@/lib/pedidos';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { DOCUMENTOS_ENTREGA_DEFECTO } from '@/lib/incoterms';
import {
  cerrarPrecioReferencia, guardarExigirContratoAnticipo, guardarExportador, guardarFeriado, guardarParametrosComerciales, guardarPrecioReferencia, quitarFeriado, quitarPrecioReferencia,
} from '../acciones';

export const dynamic = 'force-dynamic';

const CAMPOS: [string, string, string][] = [
  ['razon_social', 'Razón social', 'Industrias Reynales'], ['titular', 'Titular (propietario)', ''], ['nit', 'NIT', ''], ['matricula', 'Matrícula de comercio', ''],
  ['direccion', 'Dirección', ''], ['ciudad', 'Ciudad', 'Yacuiba, Tarija'], ['pais', 'País', 'Bolivia'], ['telefono', 'Teléfono', ''], ['correo', 'Correo', ''],
  ['banco', 'Banco', ''], ['banco_direccion', 'Dirección del banco', ''], ['tipo_cuenta', 'Tipo de cuenta', 'Cuenta corriente'], ['cuenta', 'Cuenta en USD', ''],
  ['swift', 'Código SWIFT', ''], ['banco_intermediario', 'Banco intermediario', ''], ['swift_intermediario', 'SWIFT del intermediario', ''],
  ['aba_intermediario', 'ABA del intermediario (routing number)', '026009593'],
  ['documentos_entrega', 'Documentos que se entregan (proforma)', DOCUMENTOS_ENTREGA_DEFECTO],
  ['firmante', 'Firma la proforma', ''], ['cargo', 'Cargo de quien firma', 'Representante Legal'], ['lugar_emision', 'Lugar de emisión', 'Yacuiba'],
  ['calidad_nombre', 'Responsable de calidad (firma el COA)', ''], ['calidad_cargo', 'Cargo del responsable de calidad', 'Control de calidad'],
];
const aTexto = (n: number | null | undefined) => (n == null ? '' : String(n).replace('.', ','));
const usd = (n: number | null | undefined) => (n == null ? '—' : `USD ${Number(n).toLocaleString('es-BO', { minimumFractionDigits: 2 })}`);

/** Configuración comercial (solo el administrador; precios también gerencia): datos que salen en las proformas. */
export default async function PaginaConfiguracionComercial() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.autorizaPrecios) {
    return <section className="tarjeta"><h1>Configuración comercial</h1><p>Solo el administrador o gerencia la ven.</p><Link href="/pedidos/cotizaciones">Volver</Link></section>;
  }
  const admin = permisos.esAdmin;
  const [{ data: exigir }, { data: exp }, { data: validez }, { data: recargo }, { data: inicial }, { data: siguiente }, { data: feriados }, { data: productos }, { data: precios }, { data: fichas }] = await Promise.all([
    supabase.rpc('config_comercial', { p_clave: 'exigir_contrato_anticipo' }),
    supabase.rpc('config_comercial', { p_clave: 'exportador' }),
    supabase.rpc('config_comercial', { p_clave: 'cotizacion_validez_dias_habiles' }),
    supabase.rpc('config_comercial', { p_clave: 'recargo_recojo' }),
    supabase.rpc('config_comercial', { p_clave: 'proforma_numero_inicial' }),
    supabase.rpc('siguiente_numero_proforma'),
    supabase.from('feriados').select('fecha, nombre').gte('fecha', hoyLaPaz().slice(0, 4) + '-01-01').order('fecha'),
    supabase.from('productos').select('id, nombre, presentacion, partida_arancelaria').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
    supabase.from('precios_referencia').select('id, producto_id, incoterm, precio_lista, precio_piso, vigente_desde, vigente_hasta, nota, actualizado_en')
      .order('incoterm').order('vigente_desde', { ascending: false }),
    supabase.from('fichas_especificacion').select('producto_id, codigo, version').eq('vigente', true),
  ]);
  const exigeRequisitos = exigir === true;
  if (exp == null && validez == null) {
    return <section className="tarjeta"><h1>Configuración comercial</h1><div className="mensaje-error">Falta aplicar en Supabase la migración de cotizaciones (V1a).</div></section>;
  }
  const e = (exp ?? {}) as Record<string, string>;
  const r = (recargo ?? {}) as { pct_semana?: number; tope_pct?: number };
  const ini = (inicial ?? {}) as { anio?: number; ultimo?: number };
  type Precio = { id: string; producto_id: string; incoterm: string; precio_lista: number | null; precio_piso: number | null; vigente_desde: string; vigente_hasta: string | null; nota: string | null; actualizado_en: string };
  const preciosDe = new Map<string, Precio[]>();
  for (const p of (precios ?? []) as Precio[]) preciosDe.set(p.producto_id, [...(preciosDe.get(p.producto_id) ?? []), p]);
  const ficha = new Map(((fichas ?? []) as { producto_id: string; codigo: string; version: number }[]).map((f) => [f.producto_id, f]));
  const hoy = hoyLaPaz();
  const PRODUCTOS = ((productos ?? []) as { id: string; nombre: string; presentacion: string | null; partida_arancelaria: string | null }[]);

  return (
    <div className="pagina-config-comercial">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/pedidos">Pedidos</Link> › <Link href="/pedidos/cotizaciones">Cotizaciones</Link></p>
          <h1>Configuración comercial</h1>
          <p className="ayuda">Datos que salen en las proformas y los contratos. Se cargan una vez; cada proforma copia los vigentes al emitirse.</p>
        </div>
      </div>

      <div className="rejilla-config-comercial">
        <section className="tarjeta">
          <h2>Datos del exportador</h2>
          {!admin && <p className="ayuda">Solo el administrador los cambia.</p>}
          <FormularioAccion accion={guardarExportador} boton="Guardar datos del exportador">
            <fieldset disabled={!admin} className="rejilla rejilla-2">
              {CAMPOS.map(([k, nombre, ejemplo]) => (
                <label key={k}>{nombre}{k === 'razon_social' && <Req />}
                  <input name={k} defaultValue={e[k] ?? ''} placeholder={ejemplo ? `Ej. ${ejemplo}` : undefined} maxLength={k === 'documentos_entrega' ? 300 : 160} required={k === 'razon_social'} />
                </label>
              ))}
            </fieldset>
          </FormularioAccion>
        </section>

        <div className="columna-config">
          <section className="tarjeta">
            <h2>Validez, recargo y numeración</h2>
            <FormularioAccion accion={guardarParametrosComerciales} boton="Guardar parámetros">
              <fieldset disabled={!admin}>
                <label>Validez de las cotizaciones (días hábiles)
                  <input name="validez" inputMode="numeric" defaultValue={String(validez ?? 2)} />
                  <span className="ayuda-campo">Lunes a viernes, sin feriados.</span>
                </label>
                <div className="rejilla rejilla-2">
                  <label>Recargo por semana de retraso (%)<input name="recargo_semana" inputMode="decimal" defaultValue={aTexto(r.pct_semana ?? 1)} /></label>
                  <label>Tope del recargo (%)<input name="recargo_tope" inputMode="decimal" defaultValue={aTexto(r.tope_pct ?? 10)} /></label>
                </div>
                <p className="ayuda">Próxima proforma: <strong>{(siguiente as string | null) ?? '—'}</strong>.</p>
                <details className="ayuda-plegable">
                  <summary>Cambiar el número inicial</summary>
                  <p className="ayuda">Anote la última proforma hecha a mano para que el sistema siga desde la siguiente. Solo se puede mientras el año no tenga proformas emitidas por el sistema.</p>
                  <div className="rejilla rejilla-2">
                    <label>Año<input name="anio_numero" inputMode="numeric" defaultValue={String(ini.anio ?? hoy.slice(0, 4))} /></label>
                    <label>Última proforma a mano<input name="ultimo_numero" inputMode="numeric" defaultValue={String(ini.ultimo ?? 0)} placeholder="Ej. 137" /></label>
                  </div>
                  <label className="opcion-radio"><input type="checkbox" name="cambiar_numero" value="si" /> Cambiar el número inicial al guardar</label>
                </details>
              </fieldset>
            </FormularioAccion>
          </section>

          <section className="tarjeta">
            <h2>Requisitos para generar el pedido</h2>
            <FormularioAccion accion={guardarExigirContratoAnticipo} boton="Guardar">
              <fieldset disabled={!admin}>
                <div className="interruptor-config-cot">
                  <div>
                    <strong>Exigir contrato y anticipo para generar el pedido</strong>
                    <p className="ayuda">Apagado: solo avisa y queda anotado quién generó el pedido con requisitos pendientes. Encendido: no se genera sin el contrato firmado ni, cuando los términos llevan anticipo, sin su comprobante.</p>
                  </div>
                </div>
                <label className="opcion-radio"><input type="radio" name="activo" value="no" defaultChecked={!exigeRequisitos} /> Apagado: solo avisar</label>
                <label className="opcion-radio"><input type="radio" name="activo" value="si" defaultChecked={exigeRequisitos} /> Encendido: bloquear</label>
                {!admin && <p className="ayuda">Solo el administrador cambia esta regla.</p>}
              </fieldset>
            </FormularioAccion>
          </section>

          <section className="tarjeta">
            <h2>Feriados</h2>
            <p className="ayuda">No cuentan para la validez. Vienen cargados los nacionales; sume los departamentales o los que decrete el Gobierno.</p>
            <ul className="lista-feriados">
              {((feriados ?? []) as { fecha: string; nombre: string }[]).map((f) => (
                <li key={f.fecha} className={f.fecha < hoy ? 'pasado' : undefined}>
                  <span>{formatoFecha(f.fecha)}</span><span>{f.nombre}</span>
                  {admin && f.fecha >= hoy && (
                    <FormularioAccion accion={quitarFeriado.bind(null, f.fecha)} boton="Quitar" claseBoton="boton-enlace">{null}</FormularioAccion>
                  )}
                </li>
              ))}
            </ul>
            {admin && (
              <details className="ayuda-plegable">
                <summary>Agregar feriado</summary>
                <FormularioAccion accion={guardarFeriado} boton="Agregar" clase="rejilla rejilla-2">
                  <label>Fecha<Req /><input name="fecha" type="date" required /></label>
                  <label>Nombre<Req /><input name="nombre" maxLength={80} required placeholder="Ej. Aniversario de Santa Cruz" /></label>
                </FormularioAccion>
              </details>
            )}
          </section>
        </div>
      </div>

      <section className="tarjeta seccion-lista-precios" id="precios">
        <h2>Lista de precios</h2>
        <p className="ayuda">Precio de lista y piso en USD por tonelada, por producto e Incoterm, con su vigencia. La cotización toma el precio vigente el día que se emite; si el precio neto queda bajo el piso, espera la autorización de gerencia. Al cargar un precio nuevo, el anterior que seguía abierto se cierra solo el día antes.</p>
        <details className="ayuda-plegable nuevo-precio" open={(precios ?? []).length === 0}>
          <summary>+ Cargar precio</summary>
          <FormularioAccion accion={guardarPrecioReferencia} boton="Guardar precio" clase="form-nuevo-precio">
            <div className="rejilla rejilla-3">
              <label>Producto<Req />
                <select name="producto" required defaultValue="">
                  <option value="">Elija…</option>
                  {PRODUCTOS.map((p) => <option key={p.id} value={p.id}>{p.nombre}{p.presentacion ? ` · ${p.presentacion}` : ''}</option>)}
                </select>
              </label>
              <label>Incoterm<Req />
                <select name="incoterm" required defaultValue="FCA">{INCOTERMS.map((i) => <option key={i} value={i}>{i}</option>)}</select>
              </label>
              <label>Nota<input name="nota" maxLength={200} placeholder="Ej. lista de diciembre" /></label>
              <label>Precio de lista (USD/t)<input name="lista" inputMode="decimal" placeholder="Ej. 420" autoComplete="off" /></label>
              <label>Piso (USD/t)<input name="piso" inputMode="decimal" placeholder="Ej. 380" autoComplete="off" /></label>
              <span />
              <label>Vigente desde<Req /><input name="desde" type="date" required defaultValue={hoy} /></label>
              <label>Vigente hasta<input name="hasta" type="date" /><small className="ayuda">Vacío = sin fecha de fin</small></label>
            </div>
          </FormularioAccion>
        </details>
        <div className="lista-precios-productos">
          {PRODUCTOS.map((p) => {
            const filas = preciosDe.get(p.id) ?? [];
            return (
              <div key={p.id} className="precios-producto">
                <h3>{p.nombre}<span className="sub-celda">{[p.presentacion, p.partida_arancelaria ? `NANDINA ${p.partida_arancelaria}` : 'Sin NANDINA'].filter(Boolean).join(' · ')}</span></h3>
                {filas.length === 0 ? <p className="sub-celda">Sin precios cargados.</p> : (
                  <div className="tabla-desplazable">
                    <table className="tabla tabla-precios-ref">
                      <thead><tr><th>Incoterm</th><th>Lista</th><th>Piso</th><th>Vigencia</th><th>Estado</th><th /></tr></thead>
                      <tbody>
                        {filas.map((x) => {
                          const estado = x.vigente_desde > hoy ? 'proximo' : x.vigente_hasta && x.vigente_hasta < hoy ? 'vencido' : 'vigente';
                          return (
                            <tr key={x.id} className={estado === 'vencido' ? 'fila-vencida' : undefined}>
                              <td><strong>{x.incoterm}</strong></td>
                              <td>{usd(x.precio_lista)}</td>
                              <td>{usd(x.precio_piso)}</td>
                              <td>{formatoFecha(x.vigente_desde)} → {x.vigente_hasta ? formatoFecha(x.vigente_hasta) : 'sin fin'}{x.nota && <span className="sub-celda">{x.nota}</span>}</td>
                              <td><span className={`chip-precio chip-precio-${estado}`}>{estado === 'proximo' ? 'Próximo' : estado === 'vencido' ? 'Vencido' : 'Vigente'}</span></td>
                              <td className="acciones-precio">
                                {estado !== 'vencido' && (
                                  <details className="cerrar-precio">
                                    <summary>Fecha de fin</summary>
                                    <FormularioAccion accion={cerrarPrecioReferencia.bind(null, x.id)} boton="Guardar" claseBoton="boton secundario boton-chico" clase="form-precio-ref">
                                      <input name="hasta" type="date" aria-label="Vigente hasta" defaultValue={x.vigente_hasta ?? ''} min={x.vigente_desde} />
                                    </FormularioAccion>
                                  </details>
                                )}
                                {estado === 'proximo' && (
                                  <FormularioAccion accion={quitarPrecioReferencia.bind(null, x.id)} boton="Quitar" claseBoton="boton-enlace" confirmar="¿Quitar este precio que todavía no rige?">{null}</FormularioAccion>
                                )}
                              </td>
                            </tr>
                          );
                        })}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>
            );
          })}
        </div>
      </section>

      <section className="tarjeta">
        <div className="cabecera-comercial">
          <h2>Fichas técnicas</h2>
          <Link className="boton secundario" href="/pedidos/cotizaciones/fichas">Editar fichas técnicas</Link>
        </div>
        <p className="ayuda">Ficha propia de Reynales por producto, con versiones. La vigente va como anexo de cada proforma.</p>
        <div className="tabla-desplazable">
          <table className="tabla tabla-precios-ref">
            <thead><tr><th>Producto</th><th>Ficha técnica</th></tr></thead>
            <tbody>
              {PRODUCTOS.map((p) => {
                const f = ficha.get(p.id);
                return (
                  <tr key={p.id}>
                    <td><strong>{p.nombre}</strong><span className="sub-celda">{p.presentacion}</span></td>
                    <td>
                      {f ? <Link href={`/pedidos/cotizaciones/fichas/${p.id}`}>{f.codigo} · versión {f.version}</Link> : <span className="sub-celda">Sin ficha</span>}
                      {' '}<Link className="sub-celda" href={`/pedidos/cotizaciones/fichas?producto=${p.id}`}>{f ? 'Editar' : '+ Cargar'}</Link>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </section>
    </div>
  );
}
