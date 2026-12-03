import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import SubirDocumentoComercial from '@/componentes/SubirDocumentoComercial';
import { Req } from '@/componentes/Obligatorio';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { formatoFecha } from '@/lib/pedidos';
import { formatoHora } from '@/lib/tipos';
import { hoyLaPaz } from '@/lib/cotizaciones';
import {
  guardarExportador, guardarFeriado, guardarParametrosComerciales, guardarPrecioReferencia, quitarFeriado, registrarFichaTecnica,
} from '../acciones';

export const dynamic = 'force-dynamic';

const CAMPOS: [string, string, string][] = [
  ['razon_social', 'Razón social', 'Industrias Reynales'], ['titular', 'Titular (propietario)', ''], ['nit', 'NIT', ''], ['matricula', 'Matrícula de comercio', ''],
  ['direccion', 'Dirección', ''], ['ciudad', 'Ciudad', 'Yacuiba, Tarija'], ['pais', 'País', 'Bolivia'], ['telefono', 'Teléfono', ''], ['correo', 'Correo', ''],
  ['banco', 'Banco', ''], ['banco_direccion', 'Dirección del banco', ''], ['tipo_cuenta', 'Tipo de cuenta', 'Cuenta corriente'], ['cuenta', 'Cuenta en USD', ''],
  ['swift', 'Código SWIFT', ''], ['banco_intermediario', 'Banco intermediario', ''], ['swift_intermediario', 'SWIFT del intermediario', ''],
  ['firmante', 'Firma la proforma', ''], ['cargo', 'Cargo de quien firma', 'Representante Legal'], ['lugar_emision', 'Lugar de emisión', 'Yacuiba'],
];
const FICHA = [{ id: 'otro', nombre: 'Ficha técnica' }] as const;
const aTexto = (n: number | null | undefined) => (n == null ? '' : String(n).replace('.', ','));

/** Configuración comercial (solo el administrador; precios también gerencia): datos que salen en las proformas. */
export default async function PaginaConfiguracionComercial() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.autorizaPrecios) {
    return <section className="tarjeta"><h1>Configuración comercial</h1><p>Solo el administrador o gerencia la ven.</p><Link href="/pedidos/cotizaciones">Volver</Link></section>;
  }
  const admin = permisos.esAdmin;
  const [{ data: exp }, { data: validez }, { data: recargo }, { data: inicial }, { data: siguiente }, { data: feriados }, { data: productos }, { data: precios }, { data: fichas }] = await Promise.all([
    supabase.rpc('config_comercial', { p_clave: 'exportador' }),
    supabase.rpc('config_comercial', { p_clave: 'cotizacion_validez_dias_habiles' }),
    supabase.rpc('config_comercial', { p_clave: 'recargo_recojo' }),
    supabase.rpc('config_comercial', { p_clave: 'proforma_numero_inicial' }),
    supabase.rpc('siguiente_numero_proforma'),
    supabase.from('feriados').select('fecha, nombre').gte('fecha', hoyLaPaz().slice(0, 4) + '-01-01').order('fecha'),
    supabase.from('productos').select('id, nombre, presentacion, partida_arancelaria').eq('activo', true).order('nombre'),
    supabase.from('precios_referencia').select('producto_id, precio_lista, precio_piso, incoterm, nota, actualizado_en'),
    supabase.from('fichas_tecnicas').select('id, producto_id, version, subida_en').eq('vigente', true),
  ]);
  if (exp == null && validez == null) {
    return <section className="tarjeta"><h1>Configuración comercial</h1><div className="mensaje-error">Falta aplicar en Supabase la migración de cotizaciones (V1a).</div></section>;
  }
  const e = (exp ?? {}) as Record<string, string>;
  const r = (recargo ?? {}) as { pct_semana?: number; tope_pct?: number };
  const ini = (inicial ?? {}) as { anio?: number; ultimo?: number };
  const precio = new Map(((precios ?? []) as { producto_id: string; precio_lista: number | null; precio_piso: number | null; incoterm: string | null; nota: string | null; actualizado_en: string }[]).map((p) => [p.producto_id, p]));
  const ficha = new Map(((fichas ?? []) as { id: string; producto_id: string; version: string; subida_en: string }[]).map((f) => [f.producto_id, f]));
  const hoy = hoyLaPaz();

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
                  <input name={k} defaultValue={e[k] ?? ''} placeholder={ejemplo ? `Ej. ${ejemplo}` : undefined} maxLength={160} required={k === 'razon_social'} />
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

      <section className="tarjeta">
        <h2>Precios de referencia y fichas técnicas</h2>
        <p className="ayuda">Precio de lista en USD por tonelada y piso por producto. Una cotización con precio neto bajo el piso espera la autorización de gerencia. La ficha técnica vigente se adjunta sola a la proforma.</p>
        <div className="tabla-desplazable">
          <table className="tabla tabla-precios-ref">
            <thead><tr><th>Producto</th><th>Precio de lista y piso (USD/t)</th><th>Ficha técnica</th></tr></thead>
            <tbody>
              {((productos ?? []) as { id: string; nombre: string; presentacion: string | null; partida_arancelaria: string | null }[]).map((p) => {
                const pr = precio.get(p.id);
                const f = ficha.get(p.id);
                return (
                  <tr key={p.id}>
                    <td><strong>{p.nombre}</strong><span className="sub-celda">{[p.presentacion, p.partida_arancelaria ? `NANDINA ${p.partida_arancelaria}` : 'Sin NANDINA'].filter(Boolean).join(' · ')}</span></td>
                    <td>
                      <FormularioAccion accion={guardarPrecioReferencia.bind(null, p.id)} boton="Guardar" claseBoton="boton secundario boton-chico" clase="form-precio-ref">
                        <input name="lista" aria-label={`Precio de lista de ${p.nombre}`} inputMode="decimal" defaultValue={aTexto(pr?.precio_lista)} placeholder="Lista" />
                        <input name="piso" aria-label={`Piso de ${p.nombre}`} inputMode="decimal" defaultValue={aTexto(pr?.precio_piso)} placeholder="Piso" />
                        <input name="incoterm" aria-label={`Incoterm de referencia de ${p.nombre}`} defaultValue={pr?.incoterm ?? ''} placeholder="Ej. FCA" maxLength={20} />
                      </FormularioAccion>
                      {pr && <span className="sub-celda">Actualizado el {formatoHora(pr.actualizado_en)}</span>}
                    </td>
                    <td>
                      {f ? <a href={`/pedidos/cotizaciones/ficha/${f.id}`} target="_blank" rel="noopener noreferrer">{f.version}</a> : <span className="sub-celda">Sin ficha</span>}
                      {admin && <SubirDocumentoComercial pedido={p.id} carpeta={`productos/${p.id}`} tipos={FICHA} registrar={registrarFichaTecnica}
                        textoBoton={f ? 'Reemplazar' : '+ Subir ficha'} etiquetaDetalle="Versión (ej. FT-HS-03 rev. 2026)" />}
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
