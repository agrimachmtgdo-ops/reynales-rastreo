import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaHoraBo } from '@/lib/fechas';
import { hoyLaPaz } from '@/lib/erp';
import { fechaCorta, monto } from '@/lib/tesoreria';
import {
  ESTADOS_APERTURA, EVENTOS, HOJAS, NOMBRE_RUBRO, ordenRubro, SITUACIONES,
  type AperturaVista, type DocApertura, type EstadoApertura, type LineaCuadro, type Moneda, type Situacion,
} from '@/lib/apertura';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, type Tono } from '../Controles';
import CampoFecha from '../CampoFecha';
import Confirmar from '../Confirmar';
import Imprimir from '../Imprimir';
import {
  anularApertura, cambiarCorte, crearApertura, decidirApertura, docDistinto, explicarDiferencia, presentarApertura, quitarDocApertura, revertirApertura,
} from '../acciones';
import Cargar from './Cargar';
import type { Control } from '@/lib/consolidado';

export const dynamic = 'force-dynamic';

const TITULO = 'Apertura financiera';
const UUID = /^[0-9a-f-]{36}$/i;
const TONO: Record<EstadoApertura, Tono> = { borrador: 'neutral', presentada: 'espera', validada: 'ok', anulada: 'neutral', revertida: 'error' };
const TONO_DOC: Record<Situacion, Tono> = { nuevo: 'neutral', en_sistema: 'ok', diferencia: 'error', parecido: 'espera', registrado: 'ok', retirado: 'neutral', informativo: 'neutral' };
const NOMBRE_MONEDA: Record<Moneda, string> = { BOB: 'bolivianos', USD: 'dólares' };
const cifra = (n: number | string, m: Moneda) => monto(Number(n), m);

type Fila = { id: string; numero: number; unidad_id: string; unidad: string; corte: string; estado: EstadoApertura; motivo: string | null; preparada_por: string | null; validada_por: string | null; validada_en: string | null; documentos: number };

/** ERP › Configuración financiera › Apertura financiera (F2): saldos iniciales de una planta a una fecha de corte. */
export default async function PaginaApertura({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; id?: string; rubro?: string }> }) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yo, error: eYo } = await supabase.rpc('fin_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo={TITULO} /></>;
  if (!(yo as { ve: boolean }).ve) return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;
  if (q.id && UUID.test(q.id)) {
    const { data, error } = await supabase.rpc('fin_apertura_ver', { p_id: q.id });
    if (error) return <><AvisoLectura /><Encabezado titulo={TITULO}><Link href="/erp/apertura" className="boton secundario erp-boton-link">Volver</Link></Encabezado><p className="erp-aviso error" role="alert">{mensajeError(error)}</p></>;
    const a = data as AperturaVista;
    // Los controles se miran a la fecha de corte: hoy pueden estar resueltos y a esa fecha no.
    const { data: controles } = a.edita || a.puedo_validar ? await supabase.rpc('fin_consolidado_controles', { p_corte: a.corte }) : { data: null };
    return <><AvisoLectura /><Resultado ok={q.ok} error={q.error} /><Acta a={a} rubro={q.rubro} controles={((controles ?? []) as Control[]).filter((c) => c.bloquea && Number(c.cantidad) > 0)} /></>;
  }

  const [lista, unidadesR] = await Promise.all([supabase.rpc('fin_aperturas_lista'), supabase.rpc('fin_unidades')]);
  const falla = lista.error ?? unidadesR.error;
  if (falla) return <><AvisoLectura /><FaltaMigracion error={falla} titulo={TITULO} /></>;
  const actas = (lista.data ?? []) as Fila[];
  const libres = ((unidadesR.data ?? []) as { id: string; nombre: string }[]).filter((u) => !actas.some((a) => a.unidad_id === u.id && a.estado !== 'anulada' && a.estado !== 'revertida'));
  const hoy = hoyLaPaz();
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda="Saldos iniciales de cada planta a una fecha de corte." />
      <ComoFunciona>
        <p>Administración elige la planta y la fecha de corte, descarga la plantilla y la completa con los documentos de respaldo. Al cargarla, el sistema compara cada documento con lo que ya tiene.</p>
        <p>Lo que ya está registrado no se vuelve a registrar. Las diferencias quedan escritas con su explicación y responsable.</p>
        <p>Los saldos cambian solo cuando el Gerente General aprueba. No puede aprobar quien preparó la apertura ni quien cargó documentos.</p>
        <p>Una apertura aprobada se puede revertir mientras sus documentos no tengan cobros, pagos ni conciliaciones.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error} />
      {libres.length > 0 ? (
        <section className="erp-tarjeta">
          <div className="erp-seccion-cabeza"><h2>Nueva apertura</h2></div>
          <form action={crearApertura} className="erp-filtros">
            <input type="hidden" name="volver" value="/erp/apertura" />
            <label className="erp-campo">Empresa y planta<select name="unidad" required defaultValue={libres.length === 1 ? libres[0]!.id : ''}>
              <option value="" disabled>Elija…</option>{libres.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}</select></label>
            <CampoFecha nombre="corte" etiqueta="Fecha de corte" max={hoy} />
            <button className="boton">Preparar apertura</button>
          </form>
        </section>
      ) : null}
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Aperturas</h2></div>
        {actas.length === 0 ? <p className="erp-vacio">Todavía no hay aperturas.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Número</th><th>Planta</th><th>Fecha de corte</th><th>Estado</th><th className="num">Documentos</th><th>Preparó</th><th>Aprobó</th></tr></thead>
            <tbody>{actas.map((a) => (
              <tr key={a.id}><td><Link href={`/erp/apertura?id=${a.id}`}><strong>{a.numero}</strong></Link></td><td><Link href={`/erp/apertura?id=${a.id}`}>{a.unidad}</Link></td><td>{fechaCorta(a.corte)}</td>
                <td><Chip tono={TONO[a.estado]}>{ESTADOS_APERTURA[a.estado]}</Chip></td><td className="num">{a.documentos}</td><td>{a.preparada_por ?? '—'}</td>
                <td>{a.validada_por ?? '—'}<span className="erp-secundario">{a.validada_en ? fechaHoraBo(a.validada_en) : ''}</span></td></tr>
            ))}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}

function Oculto({ id, volver }: { id: string; volver: string }) {
  return <><input type="hidden" name="id" value={id} /><input type="hidden" name="volver" value={volver} /></>;
}

function Acta({ a, rubro, controles }: { a: AperturaVista; rubro?: string; controles: Control[] }) {
  const volver = `/erp/apertura?id=${a.id}`;
  const abierta = a.estado === 'borrador' || a.estado === 'presentada';
  const cuadro = [...a.cuadro].sort(ordenRubro);
  const conDocs = HOJAS.filter((h) => a.docs.some((d) => d.rubro === h.rubro));
  const docs = [...a.docs].sort(ordenRubro).filter((d) => !conDocs.some((h) => h.rubro === rubro) || d.rubro === rubro);
  const nuevos = a.docs.filter((d) => d.situacion === 'nuevo').length;
  const diferencias = cuadro.filter((c) => Number(c.diferencia) !== 0);
  return (
    <>
      <Encabezado titulo={`Apertura ${a.numero} · ${a.unidad}`} ayuda={`${a.empresa ? `${a.empresa} · ` : ''}Saldos al ${fechaCorta(a.corte)}`}>
        <a href={`/erp/apertura/acta?id=${a.id}`} className="boton secundario erp-boton-link">Acta en Excel</a>
        <Imprimir />
        <Link href="/erp/apertura" className="boton secundario erp-boton-link">Volver</Link>
      </Encabezado>
      <section className="erp-cifras" aria-label="Estado de la apertura">
        <div className="erp-cifra"><span>Estado</span><strong><Chip tono={TONO[a.estado]}>{ESTADOS_APERTURA[a.estado]}</Chip></strong></div>
        <div className="erp-cifra"><span>Documentos cargados</span><strong>{a.docs.length}</strong></div>
        <div className="erp-cifra"><span>{a.estado === 'validada' ? 'Registrados' : 'Se registrarán'}</span><strong>{a.estado === 'validada' ? a.docs.filter((d) => d.situacion === 'registrado').length : nuevos}</strong></div>
        <div className={`erp-cifra${diferencias.length ? ' alerta' : ''}`}><span>Con diferencia</span><strong>{diferencias.length}</strong></div>
      </section>
      {a.motivo ? <p className={`erp-aviso ${a.estado === 'borrador' ? 'espera' : 'error'}`}>{a.estado === 'borrador' ? 'Devuelta por el Gerente General' : ESTADOS_APERTURA[a.estado]}: {a.motivo}</p> : null}

      {a.edita ? (
        <section className="erp-tarjeta erp-no-imprimir">
          <div className="erp-seccion-cabeza"><h2>Plantilla para Contabilidad</h2></div>
          <p className="ayuda">Trae lo que el sistema ya tiene al {fechaCorta(a.corte)}. Complete los importes y agregue lo que falte.</p>
          <div className="erp-filtros">
            <a href={`/erp/apertura/plantilla?id=${a.id}`} className="boton erp-boton-link">Descargar plantilla Excel</a>
            <form action={cambiarCorte}><Oculto id={a.id} volver={volver} />
              <Confirmar texto="Cambiar fecha de corte" titulo="Cambiar la fecha de corte" detalle="Los documentos cargados se conservan y se comparan otra vez con el sistema." confirmar="Cambiar" claseBoton="boton secundario">
                <CampoFecha nombre="corte" etiqueta="Fecha de corte" valor={a.corte} max={hoyLaPaz()} />
              </Confirmar></form>
          </div>
        </section>
      ) : null}
      {a.edita ? <Cargar id={a.id} /> : null}

      {abierta && a.impide.length + controles.length > 0 ? (
        <section className="erp-tarjeta">
          <div className="erp-seccion-cabeza"><h2>Falta para {a.estado === 'borrador' ? 'presentar' : 'aprobar'}</h2></div>
          <ul className="erp-lista">{a.impide.map((m) => <li key={m}>{m}</li>)}
            {controles.map((c) => <li key={c.clave}><Link href={`/erp/consolidado?corte=${a.corte}&control=${c.clave}#registros`}>{c.titulo}: {c.cantidad}</Link></li>)}</ul>
        </section>
      ) : null}

      {cuadro.length > 0 ? (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Comparación con el sistema</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta">
            <thead><tr><th>Concepto</th><th>Moneda</th><th className="num">Ya está en el sistema</th><th className="num">{a.estado === 'validada' ? 'Registrado' : 'Se registrará'}</th><th className="num">Según documentos</th><th className="num">Diferencia</th><th>Explicación</th>{a.edita ? <th /> : null}</tr></thead>
            <tbody>{cuadro.map((c) => <Linea key={`${c.rubro}|${c.moneda}`} c={c} id={a.id} edita={a.edita} volver={volver} />)}</tbody>
          </table></div>
        </section>
      ) : null}

      {a.docs.length > 0 ? (
        <section className="erp-tarjeta erp-tarjeta-tabla" id="documentos">
          <div className="erp-tarjeta-cabeza"><h2>Documentos</h2>
            <div className="segmento-estado erp-no-imprimir">
              <Link href={`${volver}#documentos`} aria-current={!conDocs.some((h) => h.rubro === rubro) ? 'page' : undefined}>Todos</Link>
              {conDocs.map((h) => <Link key={h.rubro} href={`${volver}&rubro=${h.rubro}#documentos`} aria-current={rubro === h.rubro ? 'page' : undefined}>{h.hoja}</Link>)}
            </div></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta">
            <thead><tr><th>Concepto</th><th>Titular</th><th>Documento</th><th>Fecha</th><th className="num">Importe</th><th className="num">En el sistema</th><th>Situación</th><th>Respaldo</th>{a.edita ? <th /> : null}</tr></thead>
            <tbody>{docs.map((d) => <Documento key={d.id} d={d} edita={a.edita} volver={volver} />)}</tbody>
          </table></div>
        </section>
      ) : null}

      {a.faltan.length > 0 ? (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>En el sistema y sin documento cargado</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Concepto</th><th>Titular</th><th>Documento</th><th>Fecha</th><th className="num">Saldo</th></tr></thead>
            <tbody>{[...a.faltan].sort(ordenRubro).map((f, i) => <tr key={i}><td>{NOMBRE_RUBRO[f.rubro]}</td><td>{f.titular}</td><td>{f.documento ?? '—'}</td><td>{fechaCorta(f.fecha)}</td><td className="num">{cifra(f.saldo, f.moneda)}</td></tr>)}</tbody>
          </table></div>
        </section>
      ) : null}

      <div className="erp-filtros erp-no-imprimir">
        {a.edita && a.impide.length + controles.length === 0 ? <form action={presentarApertura}><Oculto id={a.id} volver={volver} />
          <Confirmar texto="Presentar al Gerente General" claseBoton="boton" titulo="Presentar la apertura" detalle="Mientras espera la aprobación no se puede modificar. Los saldos todavía no cambian." confirmar="Presentar" /></form> : null}
        {a.puedo_validar ? <>
          {a.impide.length + controles.length === 0 ? <form action={decidirApertura}><Oculto id={a.id} volver={volver} /><input type="hidden" name="decision" value="validar" />
            <Confirmar texto="Aprobar apertura" claseBoton="boton" titulo="Aprobar la apertura" confirmar="Aprobar y registrar"
              detalle={`Se registran ${nuevos} documentos al ${fechaCorta(a.corte)}. Los que ya están en el sistema no se vuelven a registrar.`} /></form> : null}
          <form action={decidirApertura}><Oculto id={a.id} volver={volver} /><input type="hidden" name="decision" value="devolver" />
            <Confirmar texto="Devolver" claseBoton="boton secundario" titulo="Devolver la apertura" confirmar="Devolver" motivo /></form>
        </> : null}
        {a.puedo_revertir ? (a.usados.length === 0 ? <form action={revertirApertura}><Oculto id={a.id} volver={volver} />
          <Confirmar texto="Revertir apertura" titulo="Revertir la apertura" confirmar="Revertir" peligro motivo
            detalle="Se retiran solo los saldos que registró esta apertura. Quedan anulados con su historial; lo que ya estaba en el sistema no cambia." /></form> : null) : null}
        {abierta && (a.edita || a.puedo_validar) ? <form action={anularApertura}><Oculto id={a.id} volver={volver} />
          <Confirmar texto="Anular" titulo="Anular la apertura" detalle="No cambia ningún saldo. Después puede preparar otra." confirmar="Anular" peligro motivo /></form> : null}
      </div>
      {a.puedo_revertir && a.usados.length > 0 ? (
        <section className="erp-tarjeta erp-no-imprimir">
          <div className="erp-seccion-cabeza"><h2>Por qué no se puede revertir ahora</h2></div>
          <ul className="erp-lista">{a.usados.map((m) => <li key={m}>{m}</li>)}</ul>
        </section>
      ) : null}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Historial</h2></div>
        <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta">
          <thead><tr><th>Fecha y hora</th><th>Usuario</th><th>Acción</th><th>Detalle</th></tr></thead>
          <tbody>{a.eventos.map((e, i) => <tr key={i}><td>{fechaHoraBo(e.en)}</td><td>{e.quien ?? '—'}</td><td>{EVENTOS[e.accion] ?? e.accion}</td>
            <td>{e.detalle}{e.antes !== null && e.despues !== null && e.antes !== e.despues ? <span className="erp-secundario">Importe: {Number(e.antes).toLocaleString('es-BO', { minimumFractionDigits: 2 })} → {Number(e.despues).toLocaleString('es-BO', { minimumFractionDigits: 2 })}</span> : null}</td></tr>)}</tbody>
        </table></div>
      </section>
      <section className="erp-firmas-acta" aria-label="Firmas">
        {[['Preparó', a.presentada_por ?? a.preparada_por, a.presentada_en], ['Aprobó', a.validada_por, a.validada_en]].map(([q, n, f]) => (
          <p key={q}>{q}: <strong>{n ?? 'Pendiente'}</strong>{f ? ` · ${fechaHoraBo(f)}` : ''}</p>
        ))}
      </section>
    </>
  );
}

function Linea({ c, id, edita, volver }: { c: LineaCuadro; id: string; edita: boolean; volver: string }) {
  const hay = Number(c.diferencia) !== 0;
  return (
    <tr>
      <td>{NOMBRE_RUBRO[c.rubro]}</td><td>{c.moneda}</td><td className="num">{cifra(c.sistema, c.moneda)}</td><td className="num">{cifra(c.por_registrar, c.moneda)}</td><td className="num">{cifra(c.documentado, c.moneda)}</td>
      <td className="num">{hay ? <Chip tono="error">{cifra(c.diferencia, c.moneda)}</Chip> : <Chip tono="ok">Sin diferencia</Chip>}</td>
      <td>{hay ? c.explicacion ?? <Chip tono="espera">Sin explicar</Chip> : ''}<span className="erp-secundario">{hay ? c.responsable : ''}</span></td>
      {edita ? <td>{hay ? <form action={explicarDiferencia}><Oculto id={id} volver={volver} /><input type="hidden" name="rubro" value={c.rubro} /><input type="hidden" name="moneda" value={c.moneda} />
        <Confirmar texto={c.explicacion ? 'Corregir' : 'Explicar'} titulo={`Diferencia en ${NOMBRE_RUBRO[c.rubro].toLowerCase()} (${NOMBRE_MONEDA[c.moneda]})`} detalle="La explicación queda en el acta. El saldo del sistema no se modifica." confirmar="Guardar">
          <label className="erp-campo">Explicación<textarea name="explicacion" required minLength={10} maxLength={500} rows={3} defaultValue={c.explicacion ?? ''} /></label>
          <label className="erp-campo">Responsable de resolverla<input name="responsable" required minLength={3} maxLength={120} defaultValue={c.responsable ?? ''} /></label>
        </Confirmar></form> : null}</td> : null}
    </tr>
  );
}

function Documento({ d, edita, volver }: { d: DocApertura; edita: boolean; volver: string }) {
  const cuenta = d.rubro === 'caja' || d.rubro === 'bancos';
  return (
    <tr>
      <td>{NOMBRE_RUBRO[d.rubro]}</td><td>{d.titular}</td>
      <td>{d.documento}<span className="erp-secundario">{[d.banco, d.extracto !== null ? `Extracto: ${cifra(d.extracto, d.moneda)}` : null, d.nota].filter(Boolean).join(' · ')}</span></td>
      <td>{fechaCorta(d.fecha)}{d.vence ? <span className="erp-secundario">Vence {fechaCorta(d.vence)}</span> : null}</td><td className="num">{cifra(d.importe, d.moneda)}</td><td className="num">{d.rubro === 'por_conciliar' || (d.situacion === 'nuevo' && Number(d.sistema) === 0) ? '—' : cifra(d.sistema, d.moneda)}</td>
      <td><Chip tono={TONO_DOC[d.situacion]}>{SITUACIONES[d.situacion]}</Chip><span className="erp-secundario">{d.situacion === 'parecido' ? `Se parece a ${d.parecido_a}` : d.distinto ? 'Confirmado como otro documento' : ''}</span></td>
      <td>{d.fuente}<span className="erp-secundario">{d.responsable}</span></td>
      {edita ? <td><div className="erp-acciones-fila">
        {d.situacion === 'parecido' ? <form action={docDistinto}><input type="hidden" name="doc" value={d.id} /><input type="hidden" name="volver" value={volver} />
          <Confirmar texto="Es otro" titulo={`${d.documento} es otro documento`} detalle={`El sistema ya tiene ${d.parecido_a}, del mismo tercero y moneda, con el mismo número o importe. Si lo confirma, se registrará también este.`} confirmar="Confirmar" motivo /></form> : null}
        <form action={quitarDocApertura}><input type="hidden" name="doc" value={d.id} /><input type="hidden" name="volver" value={volver} />
          <Confirmar texto="Quitar" titulo={`Quitar ${cuenta ? `el saldo de ${d.titular}` : d.documento}`} confirmar="Quitar" peligro motivo /></form>
      </div></td> : null}
    </tr>
  );
}
