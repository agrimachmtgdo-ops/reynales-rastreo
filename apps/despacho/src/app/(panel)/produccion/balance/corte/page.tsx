import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import CamposFirma from '@/app/planta/CamposFirma';
import { kgTexto } from '@/lib/turnos';
import { alturaTexto, kgConSigno, pctConSigno, type FilaAltura } from '@/lib/conteoSilos';
import { ROL_SILO, factorTexto, textoQuincena, type SiloCorte, type VistaCorte } from '@/lib/corteQuincena';
import MedidaAltura from '../../silos/MedidaAltura';
import { aprobarCorte, registrarCorte } from './acciones';

export const dynamic = 'force-dynamic';

const fechaCorta = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', timeZone: 'UTC' });
const fechaHora = (f: string) => new Date(f).toLocaleString('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', timeZone: 'America/La_Paz' });
const horas = (n: number) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} h`;

/**
 * Producción → Balance oficial → corte quincenal (diseño Subframe D4 «harina: corte quincenal»).
 * Los días 15 y último del mes se miden los silos que toca la línea; producción real = envasado + aumento en los silos
 * de producto. Producción aprueba el corte (hace los ajustes con motivo) y el factor de capacidad propuesto.
 */
export default async function PaginaCorteQuincenal({ searchParams }: { searchParams: Promise<{ linea?: string; fecha?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: lin }, { data: jef }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('lineas_planta').select('id, nombre').eq('activo', true).eq('registro_produccion', 'estimado').order('orden'),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
  ]);
  if (!permisos.operaPlanta && !permisos.veBalance) redirect('/produccion');
  const lineas = (lin ?? []) as { id: string; nombre: string }[];
  const linea = lineas.find((l) => l.id === sp.linea) ?? lineas[0];
  const fecha = /^\d{4}-\d{2}-\d{2}$/.test(sp.fecha ?? '') ? sp.fecha! : null;

  const { data, error } = linea
    ? await supabase.rpc('corte_quincena', { p_linea: linea.id, ...(fecha ? { p_fecha: fecha } : {}) })
    : { data: null, error: null };
  const v = data as VistaCorte | null;

  const cabecera = (
    <div className="rp-cabecera rp-cabecera-fila">
      <div>
        <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href={`/produccion/balance${linea ? `?linea=${linea.id}` : ''}`}>Balance oficial</Link> › <span>{linea?.nombre ?? 'Corte quincenal'}</span></p>
        <h1>Corte quincenal{v ? <> · {textoQuincena(v.desde, v.hasta)}</> : null}
          {v?.corte ? <span className={`rp-pildora ${v.corte.estado === 'aprobado' ? 'verde' : 'oro'} bo-oficial`}>{v.corte.estado === 'aprobado' ? 'Aprobado' : 'Por aprobar'}</span> : null}</h1>
        <p className="rp-bajada">Se miden los silos, se ajusta el stock con motivo y se aprueba el balance oficial de la quincena.</p>
      </div>
      {lineas.length > 1 && (
        <form className="rp-acciones" action="/produccion/balance/corte">
          <label><span className="solo-lector">Línea</span>
            <select name="linea" defaultValue={linea?.id}>{lineas.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</select>
          </label>
          <button className="boton secundario boton-chico">Ver</button>
        </form>
      )}
    </div>
  );
  if (!linea) {
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<p className="vacio-catalogo">Ninguna línea registra la producción estimada por horas. Se elige en Catálogos → Planta → Líneas.</p></section></>;
  }
  if (error || !v) {
    const falta = error?.code === 'PGRST202' || error?.code === '42883';
    return <><AvisoLectura /><section className="rp-pagina">{cabecera}<div className="mensaje-error">{falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</div></section></>;
  }

  const c = v.corte;
  const p = v.previo;
  const editable = permisos.operaPlanta && v.puede_registrar;
  const silosForm: SiloCorte[] = (editable ? v.silos_hoy : null) ?? [];
  const silosVista: SiloCorte[] = c?.silos ?? p?.silos ?? [];
  const conTabla = silosForm.filter((s) => s.tabla).map((s) => s.silo_id);
  const { data: tab } = conTabla.length
    ? await supabase.from('silos_tabla_altura').select('silo_id, altura_m, kg').in('silo_id', conTabla).order('altura_m')
    : { data: [] };
  const tablas = new Map<string, FilaAltura[]>();
  for (const f of (tab ?? []) as (FilaAltura & { silo_id: string })[]) tablas.set(f.silo_id, [...(tablas.get(f.silo_id) ?? []), f]);
  const antes = new Map((c?.silos ?? []).map((s) => [s.silo_id, s]));

  const estimado = Number(c?.estimado_kg ?? p?.estimado_kg ?? 0);
  const horasExt = Number(c?.horas_extrusora ?? p?.horas_extrusora ?? 0);
  const factorAct = Number(c?.factor_actual ?? p?.factor_actual ?? v.linea.factor);
  const envasado = Number(c?.envasado_kg ?? p?.envasado_kg ?? 0);
  const negativo = c ? Number(c.diferencia_kg) < 0 : false;

  const formulario = (
          <FormularioAccion accion={registrarCorte.bind(null, linea.id, v.hasta)} boton={c ? 'Registrar de nuevo con PIN' : 'Registrar corte con PIN'} clase="cs-formulario"
            confirmar={c ? 'Se reemplaza la medida registrada. ¿Registrar de nuevo?' : undefined}>
            <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas cq-tabla">
              <thead><tr><th>Silo o insumo</th><th className="num">Según el sistema</th><th>Medida</th><th>Motivo del ajuste</th></tr></thead>
              <tbody>
                {silosForm.map((s) => {
                  const a = antes.get(s.silo_id);
                  return (
                    <tr key={s.silo_id}>
                      <td><strong>{s.codigo}</strong><small>{[s.nombre, ROL_SILO[s.rol]].filter(Boolean).join(' · ')}</small>
                        {s.rol === 'producto' && s.inicio_kg != null ? <small>Al inicio {kgTexto(Number(s.inicio_kg))}</small> : null}</td>
                      <td data-etiqueta="Sistema" className="num">{kgTexto(Number(s.sistema_kg))}</td>
                      <td data-etiqueta="Medida">
                        <input type="hidden" name="silo" value={s.silo_id} />
                        {s.tabla && tablas.get(s.silo_id)?.length ? <MedidaAltura siloId={s.silo_id} codigo={s.codigo} tabla={tablas.get(s.silo_id)!}
                          sistemaKg={Number(s.sistema_kg)} alturaAntes={a?.altura_m ?? null} sinAnotar /> : null}
                        <label><span className="solo-lector">Kg medidos de {s.codigo}</span>
                          <input name={`kg_${s.silo_id}`} inputMode="decimal" autoComplete="off" className="cs-kg"
                            placeholder={a ? Math.round(Number(a.medido_kg)).toLocaleString('es-BO') : s.tabla ? 'o kg' : 'kg'} />
                        </label>
                        <label className="casilla"><input type="checkbox" name={`vacio_${s.silo_id}`} defaultChecked={!!a?.vacio} /> Vacío</label>
                      </td>
                      <td data-etiqueta="Motivo"><input name={`motivo_${s.silo_id}`} maxLength={200} defaultValue={a?.motivo ?? ''} placeholder="Solo si hay ajuste" /></td>
                    </tr>
                  );
                })}
              </tbody>
            </table></div>
            <div className="cs-firma">
              <CamposFirma jefes={(jef ?? []) as { id: string; nombre: string }[]} />
              <label>Nota <small>(opcional)</small><input name="nota" maxLength={300} defaultValue={c?.nota ?? ''} placeholder="Ej. medido con sonda" /></label>
            </div>
          </FormularioAccion>
  );

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina cq-pagina">
      {cabecera}
      {v.pendiente_anterior && <div className="cs-aviso"><strong>Hay un corte anterior por aprobar</strong><span>Del {v.pendiente_anterior}: apruébelo antes de registrar este.</span></div>}
      {v.atrasado && !c && <div className="cs-aviso"><strong>El corte se registra con atraso</strong><span>La quincena terminó el {fechaCorta(v.hasta)}. La medida de hoy cubre la producción hasta este momento; el corte siguiente empieza ahí.</span></div>}
      {!v.puede_registrar && !c && !v.pendiente_anterior && (
        <div className="cs-aviso"><strong>Quincena en curso</strong><span>El corte se registra el {fechaCorta(v.hasta)}. Abajo, cómo va el período hasta ahora.</span></div>
      )}

      <div className="cq-cifras">
        <div className="tarjeta cq-cifra">
          <small>Producción estimada</small>
          <strong>{kgTexto(estimado)}</strong>
          <span>{horas(horasExt)} de extrusora × capacidad × {factorTexto(factorAct)}</span>
        </div>
        <div className="tarjeta cq-cifra">
          <small>Producción real</small>
          <strong>{c ? kgTexto(Number(c.real_kg)) : 'Falta medir'}</strong>
          <span>{c ? `Envasado ${kgTexto(envasado)} ${Number(c.silos_fin_kg) - Number(c.silos_inicio_kg) >= 0 ? '+ aumento' : '− baja'} en silos ${kgTexto(Math.abs(Number(c.silos_fin_kg) - Number(c.silos_inicio_kg)))}`
            : `Envasado hasta ahora ${kgTexto(envasado)}`}</span>
        </div>
        <div className={`tarjeta cq-cifra ${c ? (negativo ? 'cq-mal' : 'cq-bien') : ''}`}>
          <small>Diferencia</small>
          <strong>{c ? <>{kgConSigno(c.diferencia_kg)}{c.diferencia_pct != null ? ` · ${pctConSigno(c.diferencia_pct)}` : ''}</> : '—'}</strong>
          <span>{c ? (Number(c.diferencia_kg) === 0 ? 'Igual a lo estimado' : negativo ? 'Se estimó de más' : 'Se estimó de menos') : 'Sale al medir los silos'}</span>
        </div>
        <div className="tarjeta cq-cifra cq-factor">
          <small>Factor propuesto</small>
          <strong>{c?.factor_propuesto != null ? `${factorTexto(c.factor_actual)} → ${factorTexto(c.factor_propuesto)}` : factorTexto(factorAct)}</strong>
          <span>{c?.factor_aprobado != null ? `Aprobado: ${factorTexto(c.factor_aprobado)}`
            : c?.factor_propuesto != null ? `Real ÷ (${horas(c.horas_extrusora)} × capacidad)`
            : c ? 'Sin horas de marcha o sin producción real' : 'Se calcula con el corte'}</span>
        </div>
      </div>
      {c?.factor_fuera != null && <p className="ayuda oro">El cálculo daba {factorTexto(c.factor_fuera)}; el factor se limita entre 0,50 y 1,50. Revise las horas de marcha y las medidas.</p>}

      <div className="tarjeta cq-tabla-tarjeta">
        <div className="bl-tabla-cabeza"><h2>Silos e insumos</h2>
          <small>{editable && !c ? `Mida cada silo con su altura (si tiene tabla), en kg o márquelo vacío. Fuera de ±${Number(v.tolerancia_pct).toLocaleString('es-BO')} % escriba el motivo del ajuste.`
            : c ? `Medido el ${fechaHora(c.medido_en)}${c.jefe ? ` · firmó ${c.jefe}` : ''}${c.nota ? ` · ${c.nota}` : ''}` : 'Saldo de cada silo según el sistema; se mide el día del corte.'}</small></div>
        {silosVista.length === 0 && silosForm.length === 0 ? <p className="vacio-catalogo">La línea no tiene silos de producto. Créelos en Catálogos → Planta → Silos.</p> : null}
        {(c || !editable) && silosVista.length > 0 ? (
          <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas cq-tabla">
            <thead><tr><th>Silo o insumo</th><th>Altura medida</th><th className="num">Según el sistema</th><th className="num">Medido</th><th className="num">Ajuste</th><th>Motivo</th></tr></thead>
            <tbody>
              {silosVista.map((s) => (
                <tr key={s.silo_id}>
                  <td><strong>{s.codigo}</strong><small>{[s.nombre, ROL_SILO[s.rol]].filter(Boolean).join(' · ')}</small></td>
                  <td data-etiqueta="Altura">{s.medido_kg == null ? '—' : s.vacio ? 'Vacío' : s.altura_m != null ? alturaTexto(s.altura_m) : <span className="ayuda">En kg</span>}</td>
                  <td data-etiqueta="Sistema" className="num">{kgTexto(Number(s.sistema_kg))}</td>
                  <td data-etiqueta="Medido" className="num">{s.medido_kg == null ? '—' : kgTexto(Number(s.medido_kg))}</td>
                  <td data-etiqueta="Ajuste" className={`num ${s.ajusta && Number(s.diferencia_kg) < 0 ? 'rojo' : ''}`}>{s.medido_kg == null ? '—' : s.ajusta ? kgConSigno(s.diferencia_kg) : '0 kg'}</td>
                  <td data-etiqueta="Motivo">{s.ajusta ? s.motivo : <span className="ayuda">{s.medido_kg == null ? '' : 'Sin ajuste'}</span>}</td>
                </tr>
              ))}
            </tbody>
          </table></div>
        ) : null}
        {editable && silosForm.length > 0 ? (c ? (
          <details className="cq-corregir">
            <summary>Medir de nuevo (reemplaza la medida mientras está por aprobar)</summary>
            {formulario}
          </details>
        ) : formulario) : null}
        {!editable && !c && !permisos.operaPlanta && <p className="ayuda">La planta, producción o el administrador registran el corte.</p>}
      </div>

      {c?.estado === 'por_aprobar' && (
        <div className="tarjeta cq-aprobar">
          <div>
            <h2>Aprobar el corte {c.factor_propuesto != null ? 'y el nuevo factor' : ''}</h2>
            <p className="ayuda">Los ajustes quedan con motivo en el historial de los lotes.{c.factor_propuesto != null ? ` El factor ${factorTexto(c.factor_propuesto)} se usa en los turnos que se cierren desde la aprobación; lo ya registrado no cambia.` : ''} Lo aprueba otra persona de producción, o el administrador con motivo.
              {c.registrado_por_nombre ? ` Registró ${c.registrado_por_nombre}.` : ''}</p>
          </div>
          {permisos.apruebaTurnos ? (
            <div className="cq-botones">
              <FormularioAccion accion={aprobarCorte.bind(null, c.id, false)} boton={c.factor_propuesto != null ? `Mantener ${factorTexto(c.factor_actual)}` : 'Aprobar corte'}
                claseBoton={c.factor_propuesto != null ? 'boton secundario' : 'boton'}
                confirmar={`¿Aprobar el corte${c.factor_propuesto != null ? ` y mantener el factor ${factorTexto(c.factor_actual)}` : ''}? Los ajustes cambian el saldo de los lotes.`}>
                {c.factor_propuesto != null && Number(c.factor_propuesto) !== Number(c.factor_actual)
                  ? <label>Motivo para mantener {factorTexto(c.factor_actual)} *<input name="motivo" required minLength={5} maxLength={300} placeholder="Ej.: el conteo del silo EX-02 está en revisión" /></label>
                  : c.propio && <label>Motivo (usted registró el corte)<input name="motivo" required minLength={5} maxLength={300} /></label>}
              </FormularioAccion>
              {c.factor_propuesto != null && (
                <FormularioAccion accion={aprobarCorte.bind(null, c.id, true)} boton={`Aprobar corte y factor ${factorTexto(c.factor_propuesto)}`}
                  confirmar={`¿Aprobar el corte y cambiar el factor de ${factorTexto(c.factor_actual)} a ${factorTexto(c.factor_propuesto)}? Los ajustes cambian el saldo de los lotes.`}>
                  {c.propio && <label>Motivo (usted registró el corte)<input name="motivo" required minLength={5} maxLength={300} /></label>}
                </FormularioAccion>
              )}
            </div>
          ) : <p className="ayuda">Producción o el administrador aprueban el corte.</p>}
        </div>
      )}
      {c?.estado === 'aprobado' && (
        <p className="ayuda">Aprobado{c.aprobado_por_nombre ? ` por ${c.aprobado_por_nombre}` : ''}{c.aprobado_en ? ` el ${fechaHora(c.aprobado_en)}` : ''}{c.motivo_aprobacion ? ` · ${c.motivo_aprobacion}` : ''}.</p>
      )}

      <div className="cq-reglas">
        <strong>Reglas</strong>
        <span>Corte los días 15 y último de cada mes. Cada silo se mide con su tabla de equivalencia (altura → kg), en kg, o queda en 0 si está vacío.
          Producción real = envasado de la quincena + (silos de producto al final − al inicio). El inicio es la medida del corte anterior aprobado.
          Factor propuesto = real ÷ (horas de extrusora × capacidad nominal).</span>
      </div>

      {v.historial.length > 0 && (
        <div className="tarjeta">
          <div className="bl-tabla-cabeza"><h2>Cortes anteriores</h2></div>
          <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
            <thead><tr><th>Quincena</th><th className="num">Estimado</th><th className="num">Real</th><th className="num">Diferencia</th><th className="num">Factor</th><th>Estado</th></tr></thead>
            <tbody>
              {v.historial.map((h) => (
                <tr key={h.id}>
                  <td><Link href={`/produccion/balance/corte?linea=${linea.id}&fecha=${h.desde}`}>{fechaCorta(h.desde)} al {fechaCorta(h.hasta)}</Link></td>
                  <td data-etiqueta="Estimado" className="num">{kgTexto(Number(h.estimado_kg))}</td>
                  <td data-etiqueta="Real" className="num">{kgTexto(Number(h.real_kg))}</td>
                  <td data-etiqueta="Diferencia" className={`num ${Number(h.diferencia_kg) < 0 ? 'rojo' : ''}`}>{kgConSigno(h.diferencia_kg)}{h.diferencia_pct != null ? <small>{pctConSigno(h.diferencia_pct)}</small> : null}</td>
                  <td data-etiqueta="Factor" className="num">{h.factor_aprobado != null ? `${factorTexto(h.factor_actual)} → ${factorTexto(h.factor_aprobado)}` : factorTexto(h.factor_actual)}</td>
                  <td data-etiqueta="Estado"><span className={`rp-pildora ${h.estado === 'aprobado' ? 'verde' : 'oro'}`}>{h.estado === 'aprobado' ? 'Aprobado' : 'Por aprobar'}</span></td>
                </tr>
              ))}
            </tbody>
          </table></div>
        </div>
      )}
    </section>
    </>
  );
}
