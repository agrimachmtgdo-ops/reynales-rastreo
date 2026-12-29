import { randomUUID } from 'node:crypto';
import FormularioAccion from '@/componentes/FormularioAccion';
import { calidadSilo, estadoOrigen, estadoSilo, motivoTexto, MOTIVOS_CAMBIO, textoAviso, type OrigenSoya, type SiloSoya } from '@/lib/origenSoya';
import { fechaHoraBo } from '@/lib/fechas';
import { horaLaPaz } from '@/lib/turnoPlanta';
import { kgTexto } from '@/lib/turnos';
import { corregirSilo, pedirOtraSoya, registrarSilo } from './accionesOrigenSoya';
import './origenSoya.css';

/** Tarjetas de los silos: se elige el que físicamente alimenta la línea. Los que no sirven quedan a la vista, con su motivo. */
function Tarjetas({ silos, elegido, omitir, oculto }: { oculto?: boolean; silos: SiloSoya[]; elegido?: string | null; omitir?: string | null }) {
  return (
    <fieldset className="os-silos"><legend className="solo-lector">Silo que alimenta la línea</legend>
      {silos.filter((s) => s.id !== omitir).map((s) => {
        const e = estadoSilo(s);
        return (
          <label key={s.id} className={`os-silo${e.elegible ? '' : ' no'}`}>
            <span className="os-silo-cabeza"><input type="radio" name="silo" value={s.id} required={e.elegible} disabled={!e.elegible} defaultChecked={e.elegible && s.id === elegido} /><strong>{s.codigo}</strong><em className={`rv-insignia ${e.clase}`}>{e.texto}</em></span>
            <span>{s.producto ?? 'Sin producto'}</span>
            {oculto ? <small>Saldo oculto por el conteo físico</small> : <><b>{kgTexto(Number(s.disponible_kg))}</b>
            <small>{s.lotes.length === 1 ? '1 lote' : `${s.lotes.length} lotes`} · {calidadSilo(s)}{s.tope_kg != null ? ` · tope ${kgTexto(Number(s.tope_kg))}` : ''}</small>
            {s.actualizado_en && <small>Último movimiento {fechaHoraBo(s.actualizado_en)}</small>}</>}
          </label>
        );
      })}
    </fieldset>
  );
}

/** De qué silo sale la soya: confirmarlo al empezar y avisar cada cambio. Los kilos los calcula el sistema. */
export default function SiloAlimentacion({ turnoId, v, dentro = false }: { turnoId: string; v: OrigenSoya; /** Dentro de la operación de turno, que ya lleva el título. */ dentro?: boolean }) {
  const e = estadoOrigen(v), silos = v.silos ?? [], r = v.reparto, historial = v.historial ?? [];
  const vigentes = historial.filter((h) => !h.anulado_en), anulados = historial.filter((h) => h.anulado_en);
  const huella = v.abierto ? null : v.huella ?? null;
  const aviso = v.aviso ? textoAviso(v.aviso, !!v.abierto) : null;
  const total = Number(r?.total_kg ?? 0);
  const tramos = (r?.tramos ?? []).filter((t) => t.kg > 0 || t.silo);
  return (
    <section className="pt-seccion hx os" aria-labelledby="os-titulo" id="silo-soya">
      <h2 id="os-titulo" className={dentro && v.activo ? 'solo-lector' : undefined}>Silo de alimentación de soya{!v.activo && <span className="rv-insignia gris">Simulación</span>}</h2>
      <p className={`pt-alerta ${e.tono}`} role="status"><strong>{e.texto}</strong></p>
      {aviso && <div className="pt-alerta oro" role="status"><strong>{aviso.titulo}</strong> {aviso.detalle}</div>}

      {v.puede && !vigentes.length && (
        <FormularioAccion accion={registrarSilo.bind(null, turnoId, randomUUID(), false, huella)} boton="Confirmar silo" clase="hx-form os-form">
          <Tarjetas oculto={v.oculto} silos={silos} elegido={v.sugerido_id} />
          <label className="os-corto">Desde <small>(vacío: desde el inicio del turno)</small><input type="time" name="hora" /></label>
        </FormularioAccion>
      )}
      {vigentes.length > 0 && tramos.length > 0 && (
        <div className="os-reparto">
          <div className="os-barra" aria-hidden="true">{tramos.map((t) => <i key={t.orden} className={!t.silo ? 'sin' : t.falta_kg > 0 ? 'falta' : undefined} style={{ flexGrow: Math.max(Number(t.parte_pct ?? 0), 2) }} />)}</div>
          <ol>{tramos.map((t) => (
            <li key={t.orden}><span><strong>{t.silo ?? 'Sin silo confirmado'}</strong> {horaLaPaz(t.desde)} a {v.abierto && t.hasta === v.hasta ? 'ahora' : horaLaPaz(t.hasta)}</span>
              <span><b>{kgTexto(Number(t.kg))}</b>{t.falta_kg > 0 ? <small className="oro"> faltan {kgTexto(Number(t.falta_kg))} en libros</small> : null}</span></li>))}</ol>
          <p className="ayuda">{kgTexto(total)} de soya calculados{tramos.length > 1 ? ', repartidos por lo que produjo cada extrusora en cada rato' : ''}. {v.abierto ? 'Es una proyección: se descuenta al cerrar.' : v.activo ? 'Descontados de esos silos.' : `Simulación: en libros la soya sigue saliendo de ${v.silo_linea}.`}</p>
          {(r?.dudas ?? []).length > 0 && <ul className="os-dudas">{r!.dudas.map((d) => <li key={d}>{d}</li>)}</ul>}
        </div>
      )}

      {v.puede && vigentes.length > 0 && (
        <details className="hx-corregir os-cambiar" open={!!aviso && !!v.abierto || undefined}><summary className="boton secundario">Cambiar silo de alimentación</summary>
          <FormularioAccion accion={registrarSilo.bind(null, turnoId, randomUUID(), true, huella)} boton="Confirmar cambio" clase="hx-form os-form">
            <Tarjetas oculto={v.oculto} silos={silos} omitir={v.silo_actual_id} />
            <div className="os-campos">
              <label>Hora del cambio *<input type="time" name="hora" required /></label>
              <label>Motivo *<select name="motivo" required defaultValue=""><option value="" disabled>Elija el motivo</option>{Object.entries(MOTIVOS_CAMBIO).map(([k, x]) => <option key={k} value={k}>{x}</option>)}</select></label>
              <label className="os-ancho">Observación <small>(opcional)</small><input name="nota" maxLength={300} autoComplete="off" /></label>
            </div>
          </FormularioAccion>
        </details>
      )}
      {v.puede && silos.filter((s) => s.estado === 'requiere_autorizacion').map((s) => (
        <details key={s.id} className="hx-corregir"><summary>Pedir autorización para usar {s.codigo}</summary>
          <FormularioAccion accion={pedirOtraSoya.bind(null, turnoId, randomUUID(), s.id)} boton="Enviar a Gerencia" clase="hx-form os-form">
            <p className="ayuda">{s.codigo} guarda {s.producto}. Gerencia fija el tope de kilos y hasta cuándo vale.</p>
            <div className="os-campos"><label>Kilos como máximo *<input name="kg" inputMode="decimal" maxLength={9} autoComplete="off" required /></label>
              <label className="os-ancho">Por qué hace falta *<input name="motivo" minLength={10} maxLength={500} autoComplete="off" required /></label></div>
          </FormularioAccion>
        </details>
      ))}
      {(v.excepciones ?? []).map((x) => (
        <p key={x.id} className="ayuda">{x.silo}: {x.estado === 'pedida' ? `pidió ${kgTexto(Number(x.kg_solicitado))}, esperando a Gerencia` : x.estado === 'autorizada' ? `autorizado hasta ${kgTexto(Number(x.kg_autorizado))}${x.vigente_hasta ? `, vence ${fechaHoraBo(x.vigente_hasta)}` : ''}` : `no autorizado: ${x.nota ?? ''}`}</p>
      ))}

      {historial.length > 0 && (
        <details className="hx-corregir"><summary>Historial de silos ({vigentes.length})</summary>
          <ol className="os-historial">{vigentes.map((h) => (
            <li key={h.id}>
              <div><strong>{h.silo}</strong> desde las {horaLaPaz(h.desde)}{h.hasta ? ` hasta las ${horaLaPaz(h.hasta)}` : ''} · {motivoTexto(h.motivo)}
                <small>{h.nota ? `${h.nota} · ` : ''}Registró {h.por ?? 'planta'}, {fechaHoraBo(h.registrado_en)}</small></div>
              {v.puede && (
                <details><summary>Corregir</summary>
                  <FormularioAccion accion={corregirSilo.bind(null, turnoId, randomUUID(), h.id)} boton="Guardar corrección" claseBoton="boton secundario" clase="hx-form os-form">
                    <div className="os-campos">
                      <label>Qué corregir<select name="accion" defaultValue="cambiar"><option value="cambiar">El silo o la hora</option><option value="quitar">Quitarlo: no ocurrió</option></select></label>
                      <label>Silo<select name="silo" defaultValue={h.silo_id}>{silos.filter((s) => estadoSilo(s).elegible || s.id === h.silo_id).map((s) => <option key={s.id} value={s.id}>{s.codigo}</option>)}</select></label>
                      <label>Desde<input type="time" name="hora" defaultValue={horaLaPaz(h.desde)} /></label>
                      <label className="os-ancho">Motivo *<input name="motivo" minLength={5} maxLength={300} autoComplete="off" required /></label>
                    </div>
                  </FormularioAccion>
                </details>)}
            </li>))}
            {anulados.map((h) => <li key={h.id} className="anulado"><div><s>{h.silo} desde las {horaLaPaz(h.desde)}</s><small>Anuló {h.anulado_por ?? 'planta'}, {fechaHoraBo(h.anulado_en!)}: {h.motivo_anulacion}</small></div></li>)}
          </ol>
        </details>
      )}
    </section>
  );
}
