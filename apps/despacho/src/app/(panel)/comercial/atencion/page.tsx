import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaLaPaz, horaLaPaz, horarioTexto } from '@/lib/whatsapp';
import {
  CIFRAS, ESTADO_TEXTO, INTENCION_TEXTO, MOTIVOS_PERDIDA, duracion, esCifra, esFecha, filtrarCasos, metaDe, personaDe, rangoSemana, semanaTexto, sumarDias,
  tarjetasTablero, totalEquipo, type Cifra, type EstadoSolicitud, type FilaTablero, type Intencion, type Tarjeta,
} from '@/lib/atencionComercial';
import PestanasAtencion from './Pestanas';

export const dynamic = 'force-dynamic';

type Conversion = {
  equipo: boolean; responsable_id: string | null; responsable: string; consultas: number;
  abiertas: number; vencidas: number; sin_respuesta: number; utiles: number; mediana_util: number | null;
  en_negociacion: number; convertidas: number; conversion: number | string | null;
};
const numero = { textAlign: 'right' } as const;
const porcentaje = (f: Conversion) => f.conversion == null ? '—' : Number(f.conversion).toLocaleString('es-BO', { maximumFractionDigits: 1 }) + ' %';

type Embudo = {
  producto: string; pais: string; solicitudes: number; con_prospecto: number; cotizacion_enviada: number;
  pedido: number; perdida: number; postergada: number; abiertas: number; perdidas_por_motivo: Record<string, number> | null;
};
type Caso = {
  id: string; conversacion_id: string | null; contacto: string | null; intencion: Intencion; estado: EstadoSolicitud; producto: string | null;
  responsable: string | null; abierta_en: string; primera_respuesta_en: string | null; precio_enviado_en: string | null;
  minutos_primera: number | string | null; minutos_precio: number | string | null; motivo_cierre: string | null; vencida: boolean;
  pais?: string | null;
};

const fecha = (f: string) => f.split('-').reverse().join('/');
const motivoTexto = (m: string) => (m === 'sin_motivo' ? 'sin motivo' : MOTIVOS_PERDIDA.find((x) => x.id === m)?.nombre ?? m);

/**
 * B5 · Comercial → Atención: tarjetas por responsable y semana (metas configurables en la pantalla: 80 % de respuestas
 * en 15 min y 80 % de precios en 2 h), embudo comercial y, al tocar una cifra, su lista de casos.
 */
export default async function PaginaAtencion({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Atención comercial</h1><p>Solo administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const hoy = fechaLaPaz(new Date().toISOString());
  const hasta = esFecha(sp.hasta) ? sp.hasta : hoy;
  const desde = esFecha(sp.desde) && sp.desde <= hasta ? sp.desde : sumarDias(hasta, -27);
  const meta15 = metaDe(sp.meta15);
  const meta2h = metaDe(sp.meta2h);
  const cifra: Cifra | null = esCifra(sp.cifra) ? sp.cifra : null;
  const sinRespuesta = cifra === 'abiertas' && sp.sinRespuesta === '1';
  const sem = esFecha(sp.sem) ? sp.sem : null;
  // C10: `?r=` solo como UUID o «sin»; otro valor no llega a la consulta.
  const persona = personaDe(sp.r);
  const producto = sp.prod || null;
  const pais = sp.pais || null;

  const gerencia = permisos.esAdmin || permisos.perfiles.includes('gerencia');
  const [{ data: tabData, error }, { data: embData }, { data: horarioData }, { data: reglas }, { data: conversion, error: errorConversion }] = await Promise.all([
    supabase.rpc('wa_tablero_atencion', { p_desde: desde, p_hasta: hasta }),
    supabase.rpc('wa_embudo_comercial', { p_desde: desde, p_hasta: hasta }),
    supabase.from('configuracion').select('valor').eq('clave', 'whatsapp_horario').maybeSingle(),
    supabase.rpc('wa_reglas_atencion'),
    gerencia ? supabase.rpc('wa_conversion_atencion', { p_desde: desde, p_hasta: hasta }) : { data: null, error: null },
  ]);
  if (error) {
    const falta = error.message.includes('Could not find') || error.message.includes('does not exist');
    return (
      <>
      <AvisoLectura />
      <div className="ac-pagina" style={{ gridTemplateColumns: 'minmax(0, 1fr)' }}>
        <h1>Atención comercial</h1>
        <PestanasAtencion actual="atencion" />
        <div className="mensaje-error">{falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : `No se pudo leer el tablero: ${detalleError(error)}`}</div>
      </div>
      </>
    );
  }
  const resultados = (conversion ?? []) as Conversion[];
  const total = resultados.find((f) => f.equipo);
  const filas = (tabData ?? []) as FilaTablero[];
  const tarjetas = tarjetasTablero(filas, { primera: meta15, precio: meta2h });
  const semanas = [...new Set(tarjetas.map((t) => t.semana))];
  const embudo = (embData ?? []) as Embudo[];
  const r = (reglas ?? {}) as { alerta_min?: number; plazo_precio_min?: number; atencion_util?: boolean };
  const aviso = Number(r.alerta_min ?? 15);
  const plazo = Number(r.plazo_precio_min ?? 120);
  const horario = horarioTexto(((horarioData as { valor?: Record<string, unknown> } | null)?.valor) ?? null);

  // Lista de casos de la cifra tocada (semana y persona de la tarjeta, o todo el período).
  let casos: Caso[] = [];
  if (cifra) {
    // La semana de una tarjeta se recorta al período, igual que la tarjeta.
    const semana = sem ? rangoSemana(sem) : null;
    const rango = semana ? { desde: semana.desde > desde ? semana.desde : desde, hasta: semana.hasta < hasta ? semana.hasta : hasta } : { desde, hasta };
    const { data } = await completas((d, h) => supabase.rpc('wa_tablero_casos', {
      p_desde: rango.desde, p_hasta: rango.hasta, p_responsable: persona && persona !== 'sin' ? persona : null, p_cifra: cifra,
    }).order('abierta_en', { ascending: false }).order('id').range(d, h));
    // C8: mismos filtros que la cifra del embudo (producto y país, con la misma regla de vacíos).
    casos = filtrarCasos((data ?? []) as Caso[], { persona, producto, pais });
    if (sinRespuesta) casos = casos.filter((c) => !c.primera_respuesta_en);
  }
  const base = { desde, hasta, meta15: String(meta15), meta2h: String(meta2h) };
  const enlace = (cambios: Record<string, string | null>) => {
    const p = new URLSearchParams();
    for (const [k, v] of Object.entries({ ...base, ...cambios })) if (v) p.set(k, v);
    return `/comercial/atencion?${p.toString()}#casos`;
  };
  const enlaceTarjeta = (t: Tarjeta, c: Cifra) => enlace({ cifra: c, sem: t.semana, r: t.responsable_id ?? 'sin' });
  const equipo = totalEquipo(filas);
  const cifraNombre = CIFRAS.find((c) => c.id === cifra)?.nombre;

  return (
    <>
    <AvisoLectura />
    <div className="ac-pagina" style={{ gridTemplateColumns: 'minmax(0, 1fr)' }}>
      <p className="wa-migas"><Link href="/comercial/whatsapp">WhatsApp comercial</Link> › Atención</p>
      <h1>Atención comercial</h1>
      <PestanasAtencion actual="atencion" />
      <p className="ac-corte">
        Datos al {fecha(hoy)} a las {horaLaPaz(new Date().toISOString())} (La Paz) · del {fecha(desde)} al {fecha(hasta)} · horario aplicado: {horario}.
        {' '}Primera respuesta: dentro de {aviso} min de atención. Precio: dentro de {duracion(plazo)} de atención (sin contar la pausa por un dato pedido).
        {' '}El cumplimiento de respuesta mide la primera respuesta registrada.
      </p>

      <form className="ac-filtros" action="/comercial/atencion">
        <label>Desde<input type="date" name="desde" defaultValue={desde} max={hoy} /></label>
        <label>Hasta<input type="date" name="hasta" defaultValue={hasta} max={hoy} /></label>
        <label>Meta respuesta en {aviso} min (%)<input type="number" name="meta15" min={1} max={100} defaultValue={meta15} /></label>
        <label>Meta precio en {duracion(plazo)} (%)<input type="number" name="meta2h" min={1} max={100} defaultValue={meta2h} /></label>
        <button className="boton secundario">Aplicar</button>
      </form>

      <section className="ac-equipo" aria-label="Equipo">
        <div><strong className={equipo.primera != null && equipo.primera < meta15 ? 'rojo' : 'verde'}>{equipo.primera != null ? `${equipo.primera} %` : '—'}</strong><span>Respuestas en {aviso} min · meta {meta15} %</span></div>
        <div><strong className={equipo.precio != null && equipo.precio < meta2h ? 'rojo' : 'verde'}>{equipo.precio != null ? `${equipo.precio} %` : '—'}</strong><span>Precios en {duracion(plazo)} · meta {meta2h} %</span></div>
        <div><Link href={enlace({ cifra: 'todas', sem: null, r: null })}><strong>{equipo.solicitudes}</strong></Link><span>Solicitudes del período</span></div>
        <div><Link href={enlace({ cifra: 'vencidas', sem: null, r: null })}><strong className={equipo.vencidas ? 'rojo' : undefined}>{equipo.vencidas}</strong></Link><span>Vencidas del período aún abiertas</span></div>
      </section>

      {gerencia && (
        <section className="ac-embudo tarjeta" aria-labelledby="resumen-ventas">
          <h2 id="resumen-ventas">Oportunidades y conversión a ventas</h2>
          {errorConversion || !total ? (
            <p className="mensaje-error">No se pudo consultar la conversión. Actualice la página o avise a Administración.</p>
          ) : total.consultas === 0 ? (
            <p className="wa-ayuda">Sin consultas comerciales en el período. Amplíe las fechas para ver resultados.</p>
          ) : (
            <>
              <div className="ac-equipo">
                <div><Link href={enlace({ cifra: 'abiertas' })}><strong>{total.abiertas}</strong></Link><span>Oportunidades abiertas</span></div>
                <div><strong>{total.en_negociacion}</strong><span>Con precio o pedido sin venta confirmada</span></div>
                <div><Link href={enlace({ cifra: 'abiertas', sinRespuesta: '1' })}><strong className={total.sin_respuesta ? 'rojo' : undefined}>{total.sin_respuesta}</strong></Link><span>Abiertas sin primera respuesta</span></div>
                <div><strong>{porcentaje(total)}</strong><span>{total.convertidas} de {total.consultas} consultas convertidas</span></div>
              </div>
              <p className="wa-ayuda">Consultas iniciadas en el período, sin descartadas. Se cuenta una conversión por consulta con proforma y pedido vinculados a una venta aprobada o cerrada, aunque tenga varios productos. El resultado se actualiza al consultar.</p>
              <div className="ac-tabla-envoltura tabla-desplazable">
                <table className="ac-tabla" aria-label="Resultados del período por responsable">
                  <thead><tr><th>Responsable</th>{['Consultas','Abiertas','Vencidas','Sin respuesta','Respuestas útiles','Mediana útil','Con venta','Conversión'].map((titulo) => <th key={titulo} style={numero}>{titulo}</th>)}</tr></thead>
                  <tbody>
                    {resultados.map((f) => {
                      const quien = f.equipo ? null : f.responsable_id ?? 'sin';
                      return (
                        <tr key={f.equipo ? 'equipo' : quien}>
                          <th scope="row">{f.responsable}</th>
                          <td style={numero}>{f.consultas}</td>
                          <td style={numero}><Link href={enlace({ cifra: 'abiertas', r: quien })}>{f.abiertas}</Link></td>
                          <td style={numero}><Link className={f.vencidas ? 'rojo' : undefined} href={enlace({ cifra: 'vencidas', r: quien })}>{f.vencidas}</Link></td>
                          <td style={numero}><Link href={enlace({ cifra: 'abiertas', sinRespuesta: '1', r: quien })}>{f.sin_respuesta}</Link></td>
                          <td style={numero}>{f.utiles}</td>
                          <td style={numero}>{f.mediana_util == null ? '—' : duracion(f.mediana_util)}</td>
                          <td style={numero}>{f.convertidas}</td>
                          <td style={numero}><strong>{porcentaje(f)}</strong></td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
              <p className="wa-ayuda">Seleccione abiertas, vencidas o sin respuesta para revisar los casos. La mediana mide el tiempo laboral hasta la primera respuesta útil. Una consulta ya respondida puede seguir vencida mientras espera precio o cierre.</p>
            </>
          )}
        </section>
      )}

      {tarjetas.length === 0 && <p className="wa-ayuda">Todavía no hay solicitudes, avisos ni llamadas en este período.</p>}
      {semanas.map((s) => (
        <section key={s} className="ac-semana">
          <h2>{semanaTexto(s)}</h2>
          <div className="ac-tarjetas">
            {tarjetas.filter((t) => t.semana === s).map((t) => (
              <article key={t.clave} className={`ac-tarjeta${t.responsable_id ? '' : ' sin'}`}>
                <h3>{t.responsable}</h3>
                <div className="ac-metas">
                  <Link href={enlaceTarjeta(t, 'primera_fuera')} className={t.cumplePrimera === false ? 'rojo' : t.cumplePrimera ? 'verde' : undefined}>
                    <strong>{t.pctPrimera != null ? `${t.pctPrimera} %` : '—'}</strong><small>respuesta en {aviso} min{t.primeraMediana != null ? ` · mediana ${duracion(t.primeraMediana)}` : ''}</small>
                  </Link>
                  <Link href={enlaceTarjeta(t, 'precio_fuera')} className={t.cumplePrecio === false ? 'rojo' : t.cumplePrecio ? 'verde' : undefined}>
                    <strong>{t.pctPrecio != null ? `${t.pctPrecio} %` : '—'}</strong><small>precio en {duracion(plazo)}{t.precioMediana != null ? ` · mediana ${duracion(t.precioMediana)}` : ''}</small>
                  </Link>
                </div>
                <p className="ac-cifras">
                  <Link href={enlaceTarjeta(t, 'todas')}>{t.solicitudes} solicitudes</Link>
                  <Link href={enlaceTarjeta(t, 'abiertas')}>{t.abiertas} abiertas</Link>
                  <Link href={enlaceTarjeta(t, 'vencidas')} className={t.vencidas ? 'rojo' : undefined}>{t.vencidas} vencidas</Link>
                  <Link href={enlaceTarjeta(t, 'perdidas')}>{t.perdidas} perdidas</Link>
                </p>
                <small className="ac-pie">{[t.avisos, t.salidas, t.llamadas].join(' · ')}</small>
              </article>
            ))}
          </div>
        </section>
      ))}

      <section className="ac-embudo tarjeta">
        <h2>Embudo comercial</h2>
        <p className="wa-ayuda">Solicitud → prospecto → precio o cotización enviada → pedido, perdida (por motivo) o postergada. Por producto y país.</p>
        {embudo.length === 0 ? <p className="wa-ayuda">Sin solicitudes en el período.</p> : (
          <div className="ac-tabla-envoltura">
            <table className="ac-tabla">
              <thead><tr><th>Producto</th><th>País</th><th>Solicitudes</th><th>Con prospecto</th><th>Precio enviado</th><th>Pedido</th><th>Perdida</th><th>Postergada</th><th>Abiertas</th></tr></thead>
              <tbody>
                {embudo.map((e) => (
                  <tr key={`${e.producto}-${e.pais}`}>
                    <td>{e.producto}</td><td>{e.pais}</td>
                    <td><Link href={enlace({ cifra: 'todas', prod: e.producto, pais: e.pais })}>{e.solicitudes}</Link></td>
                    <td>{e.con_prospecto}</td>
                    <td><Link href={enlace({ cifra: 'precio_enviado', prod: e.producto, pais: e.pais })}>{e.cotizacion_enviada}</Link></td>
                    <td><Link href={enlace({ cifra: 'pedido', prod: e.producto, pais: e.pais })}>{e.pedido}</Link></td>
                    <td>
                      <Link href={enlace({ cifra: 'perdidas', prod: e.producto, pais: e.pais })}>{e.perdida}</Link>
                      {e.perdida > 0 && e.perdidas_por_motivo && (
                        <small className="ac-motivos">{Object.entries(e.perdidas_por_motivo).map(([m, n]) => `${motivoTexto(m)} ${n}`).join(' · ')}</small>
                      )}
                    </td>
                    <td><Link href={enlace({ cifra: 'postergadas', prod: e.producto, pais: e.pais })}>{e.postergada}</Link></td>
                    <td><Link href={enlace({ cifra: 'abiertas', prod: e.producto, pais: e.pais })}>{e.abiertas}</Link></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {cifra && (
        <section id="casos" className="ac-casos tarjeta">
          <h2>
            {sinRespuesta ? 'Abiertas sin primera respuesta' : cifraNombre}{sem ? ` · ${semanaTexto(sem).toLowerCase()}` : ''}{persona === 'sin' ? ' · sin responsable' : ''}{producto ? ` · ${producto}` : ''}{pais ? ` · ${pais}` : ''}
            <span>{casos.length} caso{casos.length === 1 ? '' : 's'}</span>
          </h2>
          <Link href={enlace({ cifra: null, sem: null, r: null, prod: null, pais: null }).replace('#casos', '')} className="boton-texto">Cerrar la lista</Link>
          {casos.length === 0 ? <p className="wa-ayuda">No hay casos.</p> : (
            <ul className="ac-lista-casos">
              {casos.map((c) => (
                <li key={c.id}>
                  {c.conversacion_id ? <Link href={`/comercial/whatsapp?c=${c.conversacion_id}`}><strong>{c.contacto ?? 'Contacto'}</strong></Link> : <strong>{c.contacto ?? 'Llamada'}</strong>}
                  <span>{INTENCION_TEXTO[c.intencion]}{c.producto ? ` · ${c.producto}` : ''} · <em className={`ac-estado ${c.estado}`}>{ESTADO_TEXTO[c.estado]}</em>{c.vencida ? <em className="ac-estado vencida">vencida</em> : null}</span>
                  <small>
                    {[`abierta ${fecha(fechaLaPaz(c.abierta_en))} ${horaLaPaz(c.abierta_en)}`, c.responsable ?? 'sin responsable',
                      c.minutos_primera != null ? `respuesta en ${duracion(Number(c.minutos_primera))}` : 'sin respuesta',
                      c.intencion === 'precio' ? (c.minutos_precio != null ? `precio en ${duracion(Number(c.minutos_precio))}` : 'precio sin enviar') : null,
                      c.motivo_cierre && c.motivo_cierre !== 'pedido' ? motivoTexto(c.motivo_cierre) : null].filter(Boolean).join(' · ')}
                  </small>
                </li>
              ))}
            </ul>
          )}
        </section>
      )}
    </div>
    </>
  );
}
