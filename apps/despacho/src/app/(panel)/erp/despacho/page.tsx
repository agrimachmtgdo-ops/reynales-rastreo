import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ACCIONES_PESO, kilos, leerYoVentas, num } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip } from '../Controles';
import Confirmar from '../Confirmar';
import { autorizarDespacho, fijarControlDespacho } from '../acciones';
import { documentosCamion, etiquetaFaltaCarga, textoFaltaCarga } from '@/lib/documentosCarga';
import { ETIQUETA_ETAPA, type Etapa } from '@reynales/shared';
import { AVISO_CALIDAD, textoLotes } from '@/lib/porteria';
import { leerAvisosCamion } from '@/lib/porteriaServidor';
import AvisoLotes from '@/componentes/AvisoLotes';
import { comoObjecion, type Activacion } from '@/lib/calidadSalidas';
import { objecionesAntesDeSalir } from '@/lib/calidadSalidasServidor';

export const dynamic = 'force-dynamic';

type Control = {
  documentos_faltan?: string[]; documentos_requiere?: boolean; documentos_autorizado?: boolean;
  nacional: boolean; vencido_bs: number; pendiente_bs: number; limite_bs: number; credito_requiere: boolean; credito_autorizado: boolean;
  pesado: boolean; sacos: number | null; esperado_kg: number | null; neto_kg: number | null; diferencia_kg: number | null; margen_kg: number;
  peso_requiere: boolean; peso_autorizado: boolean;
};
type Despacho = { asignacion_id: string; placa: string | null; mision: string | null; cliente: string | null; etapa: string; fecha: string; control: Control; autorizaciones: string | null };
type Bascula = { asignacion_id: string; fecha: string; placa: string | null; cliente: string | null; sacos: number; esperado_kg: number; neto_kg: number; diferencia_kg: number; fuera_margen: boolean; autorizacion: string | null };

/** Logística › Autorización de salida (/erp/despacho): deuda vencida o límite de crédito superado, y báscula fuera de ±100 kg, piden autorización antes de salir; contrato o anticipo faltante, antes de cargar. */
export default async function PaginaControlDespacho({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; mes?: string }> }) {
  const { ok, error, mes } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo_ventas');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Autorización de salida" /></>;
  const yo = leerYoVentas(yoCrudo);
  const { data: lista } = await supabase.rpc('erp_despachos_control', { p_dias: 7 });
  if (!yo.ve && !yo.autoriza_peso && !(lista ?? []).length) return <><AvisoLectura /><SinAcceso titulo="Autorización de salida" /></>;
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const mesSel = /^\d{4}-\d{2}$/.test(mes ?? '') ? (mes as string) : hoy.slice(0, 7);
  const basculaR = await supabase.rpc('erp_bascula_mensual', { p_mes: `${mesSel}-01` });
  const despachos = (lista ?? []) as Despacho[];
  const idsDespacho = despachos.map((d) => d.asignacion_id);
  const [avisos, objeciones, actR] = await Promise.all([leerAvisosCamion(supabase, idsDespacho), objecionesAntesDeSalir(supabase, idsDespacho), supabase.rpc('calidad_activacion')]);
  const activacion = actR.data as Activacion | null;
  const bascula = (basculaR.data ?? []) as Bascula[];
  const sobrante = bascula.reduce((s, b) => s + Math.max(num(b.diferencia_kg), 0), 0);
  const faltante = bascula.reduce((s, b) => s + Math.min(num(b.diferencia_kg), 0), 0);

  const signo = (n: number) => `${n > 0 ? '+' : ''}${n.toLocaleString('es-BO')} kg`;

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Autorización de salida" ayuda="Camiones que necesitan autorización: antes de cargar, por contrato o anticipo; antes de salir, por crédito del cliente o peso en báscula.">
        <Link className="boton secundario erp-boton-link" href="/erp/despacho/exportaciones">Control de exportaciones</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Un camión de exportación no empieza a cargar si a su pedido le falta el contrato firmado o el anticipo pactado. Comercial lo completa en la
          proforma o el Gerente General autoriza ese camión con el motivo.</p>
        <p>Un camión de venta nacional espera la autorización del Gerente General si el cliente tiene deuda vencida o si, con lo que debe,
          supera su límite de crédito.</p>
        <p>En báscula, el peso esperado es sacos × peso por saco más 100 g por cada saco vacío. Si el neto se aparta más de ±100 kg, el gerente
          encargado autoriza la salida con el motivo (recontar, repesar 10 sacos o completar los que faltan).</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      <section className="erp-tarjeta" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 16, flexWrap: 'wrap' }}>
        <div>
          <h2 style={{ fontSize: 16, margin: 0, display: 'flex', alignItems: 'center', gap: 8 }}>
            Control de crédito y peso <Chip tono={yo.control_activo ? 'ok' : 'espera'}>{yo.control_activo ? 'Encendido' : 'Solo aviso'}</Chip>
          </h2>
          <p className="ayuda" style={{ margin: '6px 0 0', maxWidth: '70ch' }}>{yo.control_activo
            ? 'Un camión que requiere autorización no puede pasar de «programado» hasta que se autorice aquí.'
            : 'Por ahora el sistema solo avisa: los camiones salen igual. Cuando lo encienda, el que requiera autorización no podrá pasar de «programado».'}</p>
        </div>
        {yo.gg && (
          <form action={fijarControlDespacho}>
            <input type="hidden" name="volver" value="/erp/despacho" />
            <input type="hidden" name="activo" value={yo.control_activo ? 'no' : 'si'} />
            {yo.control_activo ? (
              <Confirmar texto="Apagar" claseBoton="boton boton-chico secundario" titulo="Pasar el control a solo aviso"
                detalle="Los camiones volverán a salir sin esperar autorización; el sistema solo mostrará la alerta de crédito o de peso."
                confirmar="Pasar a solo aviso" />
            ) : (
              <Confirmar texto="Encender control" claseBoton="boton boton-chico" titulo="Encender el control de despacho"
                detalle="Desde ahora, el camión de un cliente con deuda vencida o que supere su límite de crédito esperará la autorización del Gerente General, y el que salga de báscula fuera de ±100 kg esperará la del gerente encargado. No podrá pasar de «programado» hasta entonces."
                confirmar="Encender control" />
            )}
          </form>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Controles antes de la salida</h2><span className="ayuda">Cada control lo resuelve su responsable. Aquí se ven juntos.</span></div>
        <div className="erp-tabla-envoltura">
          <table className="erp-tabla">
            <thead><tr><th>Control</th><th>Responsable</th><th>Qué revisa</th><th>Dónde se resuelve</th></tr></thead>
            <tbody>
              <tr><td><strong>Contrato y anticipo</strong></td><td>Gerente General</td><td>Exportación, antes de cargar</td><td>La proforma del pedido, o esta pantalla</td></tr>
              <tr><td><strong>Crédito</strong></td><td>Gerente General</td><td>Deuda vencida o límite superado, en venta nacional</td><td>{yo.ve ? <Link href="/erp/cobros/credito">Límites de crédito</Link> : 'Esta pantalla'}</td></tr>
              <tr><td><strong>Peso</strong></td><td>Gerente encargado</td><td>Diferencia mayor a 100 kg en báscula</td><td>Esta pantalla</td></tr>
              <tr><td><strong>Calidad</strong></td><td>{activacion?.puede_encender ? 'Calidad: titular y suplente' : <span className="erp-falta">Calidad, por designar</span>}</td><td>{activacion?.encendido ? 'Lote cargado sin liberar: no sale, salvo excepción de Gerencia' : 'Lote cargado sin liberar: esta pantalla y Portería lo advierten'}</td><td><Link href="/lotes">Lotes y existencias</Link>{objeciones ? <> · <Link href="/existencias/excepciones">Excepciones</Link></> : null}</td></tr>
              <tr><td><strong>Salida física</strong></td><td>Portería</td><td>Placa y conductor en la puerta</td><td><Link href="/porteria">Portería</Link></td></tr>
            </tbody>
          </table>
        </div>
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Camiones por salir y de los últimos 7 días</h2></div>
        {!avisos && <p className="erp-vacio" role="status">No se pudo comprobar si Calidad liberó los lotes de estos camiones. Consulte a Calidad antes de dar salida.</p>}
        {despachos.length === 0 ? <p className="erp-vacio">No hay camiones de planta con carga en estos días.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla erp-tabla-ajusta">
              <thead><tr><th>Camión</th><th>Cliente</th><th>Contrato y anticipo</th><th>Crédito</th><th>Báscula</th><th></th></tr></thead>
              <tbody>
                {despachos.map((d) => {
                  const c = d.control;
                  const faltaCredito = c.credito_requiere && !c.credito_autorizado;
                  const faltaPeso = c.peso_requiere && !c.peso_autorizado;
                  const docs = documentosCamion(c);
                  const faltaDocs = docs.faltan.length > 0 && !docs.autorizado && d.etapa === 'programado';
                  return (
                    <tr key={d.asignacion_id}>
                      <td><strong>{d.placa ?? '—'}</strong><span className="erp-secundario">{d.mision ?? ''} · {ETIQUETA_ETAPA[d.etapa as Etapa] ?? d.etapa} · {fechaCorta(d.fecha.slice(0, 10))}</span>
                        {objeciones?.has(d.asignacion_id) ? (
                          <AvisoLotes titulo={objeciones.get(d.asignacion_id)!.some((o) => o.impide) ? 'No puede salir: falta Calidad' : AVISO_CALIDAD} objeciones={objeciones.get(d.asignacion_id)!.map(comoObjecion)} excepcion={`/existencias/excepciones?camion=${d.asignacion_id}`} />
                        ) : !!avisos?.get(d.asignacion_id)?.calidad.length && (
                          <span role="note"><Chip tono="espera">{avisos.get(d.asignacion_id)!.puerta ? 'Salió con aviso' : 'Sin liberar'}</Chip>
                            <span className="erp-secundario">{avisos.get(d.asignacion_id)!.puerta ? 'Aviso de Calidad' : AVISO_CALIDAD}: {textoLotes(avisos.get(d.asignacion_id)!.calidad)}</span></span>
                        )}
                        {avisos?.get(d.asignacion_id)?.viaje_sin_puerta && <span className="erp-secundario">Viaje iniciado, puerta sin marcar en Portería</span>}</td>
                      <td>{d.cliente ?? '—'}</td>
                      <td>{docs.autorizado ? <Chip tono="ok">Autorizado</Chip>
                        : docs.faltan.length > 0 ? <Chip tono={faltaDocs ? 'error' : 'espera'}>{etiquetaFaltaCarga(docs.faltan)}</Chip>
                        : <span className="ayuda">Nada pendiente</span>}</td>
                      <td>{!c.nacional ? <span className="ayuda">Exportación</span> : c.credito_requiere
                        ? <><Chip tono={c.credito_autorizado ? 'ok' : 'error'}>{c.credito_autorizado ? 'Autorizado' : 'Requiere autorización'}</Chip>
                          <span className="erp-secundario">Vencido {monto(num(c.vencido_bs), 'BOB')} · debe {monto(num(c.pendiente_bs), 'BOB')}{num(c.limite_bs) > 0 ? ` de ${monto(num(c.limite_bs), 'BOB')}` : ' · sin límite fijado'}</span></>
                        : <Chip>En regla</Chip>}</td>
                      <td>{!c.pesado ? <span className="ayuda">Sin pesar</span> : c.esperado_kg === null ? <span className="ayuda">A granel</span> : (
                        <>{c.peso_requiere
                          ? <Chip tono={c.peso_autorizado ? 'ok' : 'espera'}>{signo(num(c.diferencia_kg))}, {c.peso_autorizado ? 'autorizado' : 'fuera de margen'}</Chip>
                          : <Chip>{signo(num(c.diferencia_kg))}, en margen</Chip>}
                          <span className="erp-secundario">Neto {kilos(num(c.neto_kg))} · esperado {kilos(num(c.esperado_kg))}</span></>
                      )}{d.autorizaciones ? <span className="erp-secundario">{d.autorizaciones}</span> : null}</td>
                      <td>
                        <div className="erp-acciones-fila">
                          {faltaDocs && yo.gg && (
                            <form action={autorizarDespacho}>
                              <input type="hidden" name="asignacion" value={d.asignacion_id} /><input type="hidden" name="tipo" value="documentos" />
                              <input type="hidden" name="volver" value="/erp/despacho" />
                              <Confirmar texto="Autorizar carga" claseBoton="boton boton-chico" titulo={`Autorizar la carga de ${d.placa ?? 'este camión'}`}
                                detalle={`Al pedido le falta ${textoFaltaCarga(docs.faltan)}. La autorización vale solo para este camión y queda registrado quién la dio y por qué.`}
                                confirmar="Autorizar carga" motivo />
                            </form>
                          )}
                          {faltaCredito && yo.gg && (
                            <form action={autorizarDespacho}>
                              <input type="hidden" name="asignacion" value={d.asignacion_id} /><input type="hidden" name="tipo" value="credito" />
                              <input type="hidden" name="volver" value="/erp/despacho" />
                              <Confirmar texto="Autorizar crédito" claseBoton="boton boton-chico" titulo={`Autorizar la salida de ${d.placa ?? 'este camión'}`}
                                detalle={`${d.cliente ?? 'El cliente'} tiene deuda vencida o supera su límite. Quedará registrado quién autorizó y por qué.`}
                                confirmar="Autorizar salida" motivo />
                            </form>
                          )}
                          {faltaPeso && yo.autoriza_peso && (
                            <form action={autorizarDespacho}>
                              <input type="hidden" name="asignacion" value={d.asignacion_id} /><input type="hidden" name="tipo" value="peso" />
                              <input type="hidden" name="volver" value="/erp/despacho" />
                              <Confirmar texto="Autorizar salida" claseBoton="boton boton-chico" titulo={`Autorizar el peso de ${d.placa ?? 'este camión'}`}
                                detalle={`Diferencia en báscula: ${signo(num(c.diferencia_kg))}. Indique qué se hizo y el detalle.`}
                                confirmar="Autorizar salida" motivo>
                                <label className="erp-campo">Qué se hizo
                                  <select name="accion">{Object.entries(ACCIONES_PESO).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select>
                                </label>
                              </Confirmar>
                            </form>
                          )}
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza">
          <div>
            <h2>Báscula del mes</h2>
            <span className="ayuda">Sobrante {kilos(sobrante)} · faltante {kilos(Math.abs(faltante))}</span>
          </div>
          <form className="erp-buscar">
            <input type="month" name="mes" defaultValue={mesSel} aria-label="Mes" />
            <button className="boton boton-chico secundario">Ver</button>
          </form>
        </div>
        {bascula.length === 0 ? <p className="erp-vacio">Sin camiones ensacados pesados en el mes.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla erp-tabla-ajusta">
              <thead><tr><th>Fecha</th><th>Camión</th><th>Cliente</th><th className="num">Sacos</th><th className="num">Esperado</th><th className="num">Báscula</th><th>Diferencia</th><th>Autorización</th></tr></thead>
              <tbody>
                {bascula.map((b) => (
                  <tr key={b.asignacion_id}>
                    <td>{fechaCorta(b.fecha)}</td><td>{b.placa ?? '—'}</td><td>{b.cliente ?? '—'}</td><td className="num">{b.sacos}</td>
                    <td className="num">{kilos(num(b.esperado_kg))}</td><td className="num">{kilos(num(b.neto_kg))}</td>
                    <td>{!b.fuera_margen
                      ? <Chip>{signo(num(b.diferencia_kg))}, en margen</Chip>
                      : <Chip tono={b.autorizacion ? 'ok' : 'espera'}>{signo(num(b.diferencia_kg))}, {b.autorizacion ? 'autorizado' : 'sin autorizar'}</Chip>}</td>
                    <td>{b.autorizacion ?? (b.fuera_margen ? <span className="ayuda">Sin autorización</span> : '—')}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </>
  );
}
