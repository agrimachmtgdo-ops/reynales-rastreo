import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { crearClienteServidor } from '@/lib/supabase/server';
import { empresaCompleta } from '@/lib/empresa';
import { diferenciasConExportador } from '@/lib/empresaDatos';
import { consultarPermisos } from '@/lib/permisosServidor';
import { formatoFecha } from '@/lib/pedidos';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { DOCUMENTOS_ENTREGA_DEFECTO } from '@/lib/incoterms';
import {
  guardarExigirContratoAnticipo, guardarExportador, guardarFeriado, guardarParametrosComerciales, quitarFeriado,
} from '../acciones';

export const dynamic = 'force-dynamic';

const CAMPOS: [string, string, string][] = [
  ['razon_social', 'Razón social', ''], ['titular', 'Titular (propietario)', ''], ['nit', 'NIT', ''], ['matricula', 'Matrícula de comercio', ''],
  ['direccion', 'Dirección', ''], ['ciudad', 'Ciudad', 'Yacuiba, Tarija'], ['pais', 'País', 'Bolivia'], ['telefono', 'Teléfono', ''], ['correo', 'Correo', ''],
  ['banco', 'Banco', ''], ['banco_direccion', 'Dirección del banco', ''], ['tipo_cuenta', 'Tipo de cuenta', 'Cuenta corriente'], ['cuenta', 'Cuenta en USD', ''],
  ['swift', 'Código SWIFT', ''], ['banco_intermediario', 'Banco intermediario', ''], ['swift_intermediario', 'SWIFT del intermediario', ''],
  ['aba_intermediario', 'ABA del intermediario (routing number)', '026009593'],
  ['documentos_entrega', 'Documentos que se entregan (proforma)', DOCUMENTOS_ENTREGA_DEFECTO],
  ['firmante', 'Firma la proforma', ''], ['cargo', 'Cargo de quien firma', 'Representante Legal'], ['lugar_emision', 'Lugar de emisión', 'Yacuiba'],
  ['calidad_nombre', 'Responsable de calidad (firma el COA)', ''], ['calidad_cargo', 'Cargo del responsable de calidad', 'Control de calidad'],
];
const aTexto = (n: number | null | undefined) => (n == null ? '' : String(n).replace('.', ','));

/** Configuración comercial (solo el administrador; gerencia la ve): datos que salen en las proformas. Los precios están en /precios. */
export default async function PaginaConfiguracionComercial() {
  const supabase = await crearClienteServidor();
  const empresa = await empresaCompleta(supabase);
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.autorizaPrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Configuración comercial</h1><p>Solo el administrador o gerencia la ven.</p><Link href="/pedidos/cotizaciones">Volver</Link></section></>;
  }
  const admin = permisos.esAdmin;
  const [{ data: exigir }, { data: exp, error: eExp }, { data: validez }, { data: recargo }, { data: inicial }, { data: siguiente }, { data: feriados }, { data: productos }, { data: fichas }] = await Promise.all([
    supabase.rpc('config_comercial', { p_clave: 'exigir_contrato_anticipo' }),
    supabase.rpc('config_comercial', { p_clave: 'exportador' }),
    supabase.rpc('config_comercial', { p_clave: 'cotizacion_validez_dias_habiles' }),
    supabase.rpc('config_comercial', { p_clave: 'recargo_recojo' }),
    supabase.rpc('config_comercial', { p_clave: 'proforma_numero_inicial' }),
    supabase.rpc('siguiente_numero_proforma'),
    supabase.from('feriados').select('*').gte('fecha', hoyLaPaz().slice(0, 4) + '-01-01').order('fecha'),
    supabase.from('productos').select('id, nombre, presentacion, partida_arancelaria').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
    supabase.from('fichas_especificacion').select('producto_id, codigo, version').eq('vigente', true),
  ]);
  const exigeRequisitos = exigir === true;
  if (exp == null && validez == null) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Configuración comercial</h1><div className="mensaje-error">{mensajeLectura('la configuración comercial', eExp)}</div></section></>;
  }
  const e = (exp ?? {}) as Record<string, string>;
  // Fase 0 B · los datos que comparte con Configuración → Datos de la empresa (se copian desde allá al guardarla).
  const distintos = diferenciasConExportador(empresa, e);
  const r = (recargo ?? {}) as { pct_semana?: number; tope_pct?: number };
  const ini = (inicial ?? {}) as { anio?: number; ultimo?: number };
  const ficha = new Map(((fichas ?? []) as { producto_id: string; codigo: string; version: number }[]).map((f) => [f.producto_id, f]));
  const hoy = hoyLaPaz();
  const PRODUCTOS = ((productos ?? []) as { id: string; nombre: string; presentacion: string | null; partida_arancelaria: string | null }[]);

  return (
    <>
    <AvisoLectura />
    <div className="pagina-config-comercial">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/pedidos">Pedidos</Link> › <Link href="/pedidos/cotizaciones">Cotizaciones</Link></p>
          <h1>Configuración comercial</h1>
          <p className="ayuda">Datos que salen en las proformas y los contratos. Se cargan una vez; cada proforma copia los vigentes al emitirse.</p>
        </div>
        <div className="botones"><Link className="boton secundario" href="/pedidos/cotizaciones/firmantes">Firmantes del contrato</Link></div>
      </div>

      <div className="rejilla-config-comercial">
        <section className="tarjeta">
          <h2>Datos del exportador</h2>
          {!admin && <p className="ayuda">Solo el administrador los cambia.</p>}
          <p className="ayuda">La razón social, el NIT, la dirección, la ciudad, el país, el teléfono y el correo se copian aquí cada vez que se guardan los <Link href="/empresa">datos de la empresa</Link>.</p>
          {distintos.length > 0 && (
            <div role="status" className="mensaje-aviso">
              Hoy son distintos de los datos de la empresa: {distintos.join(', ')}. Las proformas y los contratos usan los de aquí; al guardar los datos de la empresa se reemplazan por los de allá. Para que no queden distintos, cámbielos en <Link href="/empresa">Datos de la empresa</Link>.
            </div>
          )}
          <FormularioAccion accion={guardarExportador} boton="Guardar datos del exportador">
            <fieldset disabled={!admin} className="rejilla rejilla-2">
              {CAMPOS.map(([k, nombre, ejemplo]) => (
                <label key={k}>{nombre}{k === 'razon_social' && <Req />}
                  <input name={k} defaultValue={e[k] ?? ''} placeholder={k === 'razon_social' ? `Ej. ${empresa.razon_social}` : ejemplo ? `Ej. ${ejemplo}` : undefined} maxLength={k === 'documentos_entrega' ? 300 : 160} required={k === 'razon_social'} />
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
            <h2>Requisitos antes de cargar</h2>
            <FormularioAccion accion={guardarExigirContratoAnticipo} boton="Guardar">
              <fieldset disabled={!admin}>
                <div className="interruptor-config-cot">
                  <div>
                    <strong>Exigir contrato y anticipo antes de cargar</strong>
                    <p className="ayuda">El pedido se genera al aprobar la proforma, aunque falten documentos. Encendido: un camión de <strong>exportación</strong> (cliente fuera de Bolivia) no empieza a cargar sin el contrato firmado ni, cuando los términos llevan anticipo, sin el anticipo: los comprobantes con monto y fecha deben sumar el % pactado del total (100 % si es «anticipado»). Solo el Gerente General autoriza un camión sin ellos, en «Autorización de salida». Rige para pedidos creados desde el 22/12/2026; las ventas nacionales no se controlan.</p>
                  </div>
                </div>
                <label className="opcion-radio"><input type="radio" name="activo" value="no" defaultChecked={!exigeRequisitos} /> Apagado: no revisar</label>
                <label className="opcion-radio"><input type="radio" name="activo" value="si" defaultChecked={exigeRequisitos} /> Encendido: exigir antes de cargar</label>
                {!admin && <p className="ayuda">Solo el administrador cambia esta regla.</p>}
              </fieldset>
            </FormularioAccion>
          </section>

          <section className="tarjeta">
            <h2>Feriados</h2>
            <p className="ayuda">Los de Bolivia no cuentan para la validez de las cotizaciones ni como días de carga de la planta. Los de Perú corren la llegada de los pedidos con destino en Perú. Vienen cargados los nacionales; sume los departamentales o los que decrete cada Gobierno.</p>
            <ul className="lista-feriados">
              {((feriados ?? []) as { fecha: string; nombre: string; pais?: string }[]).map((f) => (
                <li key={`${f.fecha}-${f.pais ?? 'BO'}`} className={f.fecha < hoy ? 'pasado' : undefined}>
                  <span>{formatoFecha(f.fecha)}</span><span>{f.nombre}{f.pais && <span className="sub-celda"> · {f.pais === 'BO' ? 'Bolivia' : f.pais === 'PE' ? 'Perú' : f.pais}</span>}</span>
                  {admin && f.fecha >= hoy && (
                    <FormularioAccion accion={quitarFeriado.bind(null, f.fecha, f.pais ?? 'BO')} boton="Quitar" claseBoton="boton-enlace" confirmar={{ titulo: `¿Quitar el feriado «${f.nombre}» del ${formatoFecha(f.fecha)}?`, texto: 'Ese día vuelve a contar como hábil para la validez de las cotizaciones y la carga en planta. Puede volver a agregarlo después.', accion: 'Sí, quitar' }}>{null}</FormularioAccion>
                  )}
                </li>
              ))}
            </ul>
            {admin && (
              <details className="ayuda-plegable">
                <summary>Agregar feriado</summary>
                <FormularioAccion accion={guardarFeriado} boton="Agregar" clase="rejilla rejilla-2">
                  <label>Fecha<Req /><input name="fecha" type="date" required /></label>
                  <label>País<Req />
                    <select name="pais" defaultValue="BO" required>
                      <option value="BO">Bolivia</option><option value="PE">Perú</option><option value="CL">Chile</option>
                    </select>
                  </label>
                  <label>Nombre<Req /><input name="nombre" maxLength={80} required placeholder="Ej. Aniversario de Santa Cruz" /></label>
                </FormularioAccion>
              </details>
            )}
          </section>
        </div>
      </div>

      <section className="tarjeta" id="precios">
        <div className="cabecera-comercial">
          <h2>Lista de precios</h2>
          <Link className="boton secundario" href="/precios">Ir a Precios</Link>
        </div>
        <p className="ayuda">Los precios de lista y piso por producto e Incoterm se gestionan ahora en su propio módulo, «Precios», en el menú Gestión.</p>
      </section>

      <section className="tarjeta">
        <div className="cabecera-comercial">
          <h2>Fichas técnicas</h2>
          <Link className="boton secundario" href="/pedidos/cotizaciones/fichas">Editar fichas técnicas</Link>
        </div>
        <p className="ayuda">Ficha propia de {empresa.nombre_corto} por producto, con versiones. La vigente va como anexo de cada proforma.</p>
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
    </>
  );
}
