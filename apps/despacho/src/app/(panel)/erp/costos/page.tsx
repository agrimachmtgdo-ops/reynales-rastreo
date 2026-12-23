import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cambio, hoyLaPaz, num } from '@/lib/erp';
import { nombreMes } from '@/lib/erpCierre';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADO_LOTE } from '@/lib/lotes';
import { BASES, CARGABLES, COMPONENTES, mesValido, nombreComponente, ORIGENES, porAsignar, situacion, sumarMeses, toneladas, type Cargo, type Componentes, type CostoLote, type LineaMes, type Mes, type Opciones } from '@/lib/costoLote';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Menu } from '../Controles';
import Confirmar from '../Confirmar';
import { BotonesResumen, Fila, NotaFirma, PaginaFormulario, Seccion, Segmentado } from '../Formulario';
import { anularCargo, registrarCargo, repartirCargo } from '../acciones';

export const dynamic = 'force-dynamic';

const TITULO = 'Costo por línea y lote';
const UUID = /^[0-9a-f-]{36}$/i;
const bs = (n: number | null | undefined) => monto(num(n), 'BOB');
const porTonelada = (n: number | null) => (n === null ? '—' : `${bs(n)}/t`);
const Situacion = ({ x }: { x: { total: number; motivos: string[] } }) => { const [t, tono] = situacion(x); return <Chip tono={tono}>{t}</Chip>; };

/** Finanzas › Costos (F8): cuánto cuesta cada tonelada terminada, de qué se compone y qué falta para que la cifra sea definitiva. */
export default async function PaginaCostos({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; mes?: string; lote?: string; nuevo?: string }> }) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('fin_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo={TITULO} /></>;
  if (!(yoCrudo as { ve: boolean }).ve) return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;
  const mes = mesValido(q.mes, hoyLaPaz());
  const volver = `/erp/costos?mes=${mes}`;

  if (q.lote && UUID.test(q.lote)) {
    const { data, error } = await supabase.rpc('cos_lote', { p_lote: q.lote });
    if (error) return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
    return <><AvisoLectura />{data ? <DetalleLote l={data as CostoLote} volver={volver} /> : <><Encabezado titulo={TITULO} /><Resultado error="Ese lote no existe o no tiene acceso a su planta." /></>}</>;
  }
  const { data: opCrudas, error: eOp } = await supabase.rpc('cos_opciones', { p_mes: mes });
  if (eOp) return <><AvisoLectura /><FaltaMigracion error={eOp} titulo={TITULO} /></>;
  const op = opCrudas as Opciones;
  if (q.nuevo === '1') return <><AvisoLectura /><Nuevo op={op} mes={mes} volver={volver} error={q.error} /></>;

  const { data, error } = await supabase.rpc('cos_mes', { p_mes: mes });
  if (error) return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  const m = data as Mes;
  const falta = porAsignar(m);
  const actual = `${hoyLaPaz().slice(0, 7)}-01`;
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda={`${nombreMes(mes)}${m.cerrado ? ', mes cerrado' : ''}. Importes en bolivianos.`}>
        <nav className="erp-vistas" aria-label="Mes">
          <Link href={`/erp/costos?mes=${sumarMeses(mes, -1)}`}>← {nombreMes(sumarMeses(mes, -1))}</Link>
          {mes < actual ? <Link href={`/erp/costos?mes=${sumarMeses(mes, 1)}`}>{nombreMes(sumarMeses(mes, 1))} →</Link> : null}
        </nav>
        {m.cerrado ? null : <Link href={`${volver}&nuevo=1`} className="boton erp-boton-link">Cargar gasto</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>El costo por tonelada es lo asignado a un lote dividido entre sus toneladas terminadas. Envasar un lote no vuelve a contarlo.</p>
        <p>La materia prima sale sola: kilos consumidos en el turno por el precio aprobado de la soya. Los demás gastos se cargan aquí. El gasto de una línea se reparte entre sus lotes del mes según sus toneladas.</p>
        <p>Un gasto común, como administración o calidad, espera hasta que se distribuye entre las líneas con un criterio escrito.</p>
        <p>«Provisional» quiere decir que falta un dato. Cada lote dice cuál.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error} />
      {falta.comunes > 0 || falta.sinLote > 0 ? (
        <p className="mensaje-aviso" role="status">{[falta.comunes > 0 ? `${bs(falta.comunes)} de gastos comunes esperan distribución` : null, falta.sinLote > 0 ? `${bs(falta.sinLote)} están en una línea sin producción este mes` : null].filter(Boolean).join('; ')}. No están en el costo de ningún lote.</p>
      ) : null}
      {m.lineas.length === 0 ? <p className="erp-vacio">No hay líneas de producción en sus plantas.</p> : m.lineas.map((l) => <Linea key={l.id} l={l} volver={volver} />)}
      <Cargos filas={m.cargos} op={op} volver={volver} cerrado={m.cerrado} />
      {m.compras.length > 0 ? (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Compras recibidas que no están en el costo</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Compra</th><th>Fecha</th><th className="num">Falta cargar</th></tr></thead>
            <tbody>{m.compras.map((c) => <tr key={c.id}><td><Link href={`/erp/compras/${c.id}`}>Compra {c.numero}</Link><span className="erp-secundario">{c.proveedor}</span></td><td>{fechaCorta(c.fecha)}</td><td className="num">{monto(num(c.libre), c.moneda)}</td></tr>)}</tbody>
          </table></div>
        </section>
      ) : null}
      {m.materias.length > 0 ? (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Materia prima del mes</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Producto</th><th className="num">Inicial</th><th className="num">Ingresos</th><th className="num">Consumo</th><th className="num">Ajustes</th><th className="num">Final</th></tr></thead>
            <tbody>{m.materias.map((x) => <tr key={x.producto}><td>{x.producto}</td><td className="num">{toneladas(x.inicial)}</td><td className="num">{toneladas(x.ingresos)}</td><td className="num">{toneladas(x.consumo)}</td><td className="num">{num(x.ajustes) ? toneladas(x.ajustes) : '—'}</td><td className="num"><strong>{toneladas(x.final)}</strong></td></tr>)}</tbody>
          </table></div>
        </section>
      ) : null}
    </>
  );
}

function TablaComponentes({ c, total, kg }: { c: Componentes; total: number; kg: number }) {
  const hay = COMPONENTES.filter(([k]) => num(c[k]) !== 0);
  if (hay.length === 0) return <p className="erp-vacio">Todavía no tiene costos asignados.</p>;
  return (
    <div className="erp-tabla-envoltura"><table className="erp-tabla">
      <thead><tr><th>Componente</th><th className="num">Importe</th><th className="num">Por tonelada</th><th className="num">Parte</th></tr></thead>
      <tbody>{hay.map(([k, t]) => <tr key={k}><td>{t}</td><td className="num">{bs(c[k])}</td><td className="num">{num(kg) > 0 ? bs(num(c[k]) / (num(kg) / 1000)) : '—'}</td><td className="num">{num(total) > 0 ? `${Math.round((num(c[k]) / num(total)) * 100)} %` : '—'}</td></tr>)}</tbody>
      <tfoot><tr><td><strong>Total</strong></td><td className="num"><strong>{bs(total)}</strong></td><td className="num"><strong>{num(kg) > 0 ? bs(num(total) / (num(kg) / 1000)) : '—'}</strong></td><td /></tr></tfoot>
    </table></div>
  );
}

function Cifras({ x }: { x: { kg: number; liberado: number; total: number; unitario: number | null } }) {
  return (
    <section className="erp-cifras" aria-label="Costo">
      <div className="erp-cifra"><span>Costo por tonelada</span><strong>{num(x.total) > 0 ? porTonelada(x.unitario) : '—'}</strong><small>{num(x.kg) > 0 ? null : 'sin producción terminada'}</small></div>
      <div className="erp-cifra"><span>Costo asignado</span><strong>{bs(x.total)}</strong></div>
      <div className="erp-cifra"><span>Terminado</span><strong>{toneladas(x.kg)}</strong></div>
      <div className="erp-cifra"><span>Liberado</span><strong>{toneladas(x.liberado)}</strong><small>{num(x.kg) - num(x.liberado) > 0 ? `${toneladas(num(x.kg) - num(x.liberado))} sin liberar` : null}</small></div>
    </section>
  );
}

function Linea({ l, volver }: { l: LineaMes; volver: string }) {
  const b = l.balance;
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>{l.nombre}</h2><Situacion x={l} /></div>
      <Cifras x={l} />
      {num(l.total) > 0 ? <TablaComponentes c={l.componentes} total={l.total} kg={l.kg} /> : null}
      {num(b?.turnos) > 0 ? (
        <p className="erp-corte">Balance de {b.turnos} {b.turnos === 1 ? 'turno' : 'turnos'}: entraron {toneladas(num(b.materia) + num(b.aditivo) + num(b.descarte_entra))}, salieron {toneladas(b.terminado)} terminadas y {toneladas(b.descarte_sale)} de descarte. {num(b.merma) >= 0 ? `Merma: ${toneladas(b.merma)}` : `Salió más de lo que entró: ${toneladas(-num(b.merma))}. Revise los consumos`}.{num(b.sin_aprobar) > 0 ? ` ${b.sin_aprobar} sin aprobar.` : ''}{l.kwh ? ` Medidores: ${num(l.kwh).toLocaleString('es-BO')} kWh.` : ''} Pesos tal como se registraron, sin corregir humedad.</p>
      ) : null}
      {l.lotes.length === 0 ? <p className="erp-vacio">Sin lotes terminados este mes.</p> : (
        <details className="erp-plegado" open={l.lotes.length <= 12}><summary>{l.lotes.length} {l.lotes.length === 1 ? 'lote' : 'lotes'}</summary>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Lote</th><th className="num">Terminado</th><th className="num">Liberado</th><th className="num">Costo</th><th className="num">Por tonelada</th><th>Situación</th></tr></thead>
            <tbody>{l.lotes.map((x) => (
              <tr key={x.id}><td><Link href={`${volver}&lote=${x.id}`}><strong>{x.codigo}</strong></Link><span className="erp-secundario">{x.producto}</span></td><td className="num">{toneladas(x.kg)}</td><td className="num">{num(x.liberado) > 0 ? toneladas(x.liberado) : '—'}</td>
                <td className="num">{num(x.total) > 0 ? bs(x.total) : '—'}</td><td className="num"><strong>{num(x.total) > 0 ? bs(x.unitario) : '—'}</strong></td><td><Situacion x={x} /><span className="erp-secundario">{x.motivos.filter((w) => w !== 'Mes sin cerrar').slice(0, 2).join('; ')}</span></td></tr>
            ))}</tbody>
          </table></div></details>
      )}
    </section>
  );
}

function Cargos({ filas, op, volver, cerrado }: { filas: Cargo[]; op: Opciones; volver: string; cerrado: boolean }) {
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>Gastos cargados</h2></div>
      {filas.length === 0 ? <p className="erp-vacio">No hay gastos cargados este mes.</p> : (
        <div className="erp-tabla-envoltura"><table className="erp-tabla">
          <thead><tr><th>Gasto</th><th>Va a</th><th>Origen</th><th className="num">Importe</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
          <tbody>{filas.map((c) => (
            <tr key={c.id}>
              <td><strong>{nombreComponente(c.componente)}</strong><span className="erp-secundario">{c.detalle}{c.compra ? ` · compra ${c.compra}` : ''}{c.orden ? ` · orden ${c.orden}` : ''}{c.por ? ` · ${c.por}` : ''}</span></td>
              <td>{c.lote ? `Lote ${c.lote}` : c.linea ?? (c.repartos ? c.repartos.map((r) => `${r.linea}: ${bs(r.monto_bs)}`).join(' · ') : c.estado === 'hecho' ? <Chip tono="espera">Por distribuir</Chip> : '—')}<span className="erp-secundario">{c.centro}{c.reparto_base ? ` · según ${c.reparto_base}` : ''}</span></td>
              <td><Chip tono={c.origen === 'estimado' ? 'espera' : 'neutral'}>{ORIGENES[c.origen] ?? c.origen}</Chip>{c.cantidad ? <span className="erp-secundario">{num(c.cantidad).toLocaleString('es-BO')} {c.unidad}</span> : null}</td>
              <td className="num">{c.estado === 'anulado' ? <><s>{bs(c.monto_bs)}</s><span className="erp-secundario">Anulado: {c.motivo}</span></> : <strong>{bs(c.monto_bs)}</strong>}{c.tc ? <span className="erp-secundario">{monto(num(c.monto), 'USD')} a {cambio(num(c.tc))} del {fechaCorta(c.tc_fecha)}</span> : null}</td>
              <td>{c.estado === 'hecho' && !cerrado ? <>
                {c.pendiente || c.repartos ? (
                  <form action={repartirCargo}><input type="hidden" name="id" value={c.id} /><input type="hidden" name="volver" value={volver} />
                    <Confirmar texto={c.repartos ? 'Cambiar reparto' : 'Distribuir'} titulo="Distribuir entre las líneas" detalle={`Las partes deben sumar ${bs(c.monto_bs)}.`} confirmar="Guardar">
                      {op.lineas.map((l) => <label key={l.id} className="erp-campo">{l.nombre}<input name={`parte_${l.id}`} inputMode="decimal" placeholder="0,00" defaultValue={c.repartos?.find((r) => r.linea === l.nombre)?.monto_bs.toString().replace('.', ',')} /></label>)}
                      <label className="erp-campo">Criterio<input name="base" required minLength={3} maxLength={200} placeholder="Toneladas del mes" defaultValue={c.reparto_base ?? ''} /></label>
                    </Confirmar></form>
                ) : null}
                <Menu><form action={anularCargo}><input type="hidden" name="id" value={c.id} /><input type="hidden" name="volver" value={volver} /><Confirmar texto="Anular" titulo="Anular el gasto" detalle="Deja de contar en el costo y en el presupuesto." confirmar="Anular" peligro motivo /></form></Menu>
              </> : null}</td>
            </tr>
          ))}</tbody>
        </table></div>
      )}
    </section>
  );
}

function Nuevo({ op, mes, volver, error }: { op: Opciones; mes: string; volver: string; error?: string }) {
  return (
    <>
      <Resultado error={error} />
      <PaginaFormulario volver={volver} origen="Costos" titulo="Cargar gasto" action={registrarCargo} ayuda={`Mes de ${nombreMes(mes)}.`}
        resumen={<><h2>Qué pasa después</h2><Fila k="Centro de una línea" v="Se reparte entre sus lotes" /><Fila k="Centro común" v="Espera distribución" /><Fila k="Con lote" v="Va completo a ese lote" />
          <NotaFirma>La materia prima no se carga: sale del consumo y del precio aprobado de la soya.</NotaFirma><BotonesResumen texto="Cargar gasto" volver={volver} /></>}>
        <input type="hidden" name="volver" value={volver} /><input type="hidden" name="mes" value={mes} />
        <Seccion n={1} titulo="Qué gasto es"><div className="erp-rejilla">
          <label className="erp-campo">Componente<select name="componente" required defaultValue=""><option value="" disabled>Elija…</option>{CARGABLES.map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
          <label className="erp-campo">Centro de costo<select name="centro" required defaultValue=""><option value="" disabled>Elija…</option>{op.centros.map((c) => <option key={c.id} value={c.id}>{c.nombre}{c.linea ? '' : ' (común)'}</option>)}</select></label>
          <label className="erp-campo">Lote <span className="erp-obligatorio">solo si es de uno</span><select name="lote" defaultValue=""><option value="">Todos los de la línea</option>{op.lotes.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</select></label>
        </div></Seccion>
        <Seccion n={2} titulo="De dónde sale el importe"><div className="erp-rejilla">
          <Segmentado nombre="origen" etiqueta="Origen" valor="documento" opciones={[['documento', 'Documento'], ['medido', 'Medición'], ['estimado', 'Estimación']]} />
          <label className="erp-campo ancho">Documento, o cómo se midió o estimó<input name="detalle" required minLength={3} maxLength={200} placeholder="Factura de luz de diciembre" /></label>
          <label className="erp-campo">Compra ya recibida <span className="erp-obligatorio">opcional</span><select name="compra" defaultValue=""><option value="">Ninguna</option>{op.compras.map((c) => <option key={c.id} value={c.id}>{c.nombre} · quedan {monto(num(c.libre), c.moneda)}</option>)}</select></label>
          <label className="erp-campo">Orden de mantenimiento <span className="erp-obligatorio">opcional</span><input name="orden" maxLength={60} /></label>
        </div></Seccion>
        <Seccion n={3} titulo="Importe"><div className="erp-rejilla">
          <Segmentado nombre="moneda" etiqueta="Moneda" valor="BOB" opciones={[['BOB', 'Bolivianos'], ['USD', 'Dólares']]} />
          <label className="erp-campo">Importe<input name="monto" required inputMode="decimal" placeholder="0,00" /></label>
          <label className="erp-campo">Cantidad <span className="erp-obligatorio">si es una medición</span><input name="cantidad" inputMode="decimal" placeholder="1.200" /></label>
          <label className="erp-campo">Unidad<input name="unidad" maxLength={20} placeholder="kWh" /></label>
        </div></Seccion>
      </PaginaFormulario>
    </>
  );
}

function DetalleLote({ l, volver }: { l: CostoLote; volver: string }) {
  return (
    <>
      <Encabezado titulo={`Costo del lote ${l.codigo}`} ayuda={<><Link href={volver}>Costos</Link> · {l.producto}{l.linea ? ` · ${l.linea}` : ''}</>}><Situacion x={l} /></Encabezado>
      {l.pedido ? <p className="erp-corte">El lote {l.pedido} salió de envasar {l.codigo}: tiene su mismo costo por tonelada.</p> : null}
      <Cifras x={l} />
      {l.motivos.length > 0 ? <div className="erp-aviso espera" role="status"><p>Por qué no es definitivo: {l.motivos.join('; ')}.</p></div> : null}
      <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>De qué se compone</h2></div><TablaComponentes c={l.componentes} total={l.total} kg={l.kg} /></section>
      <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>Materia prima que consumió</h2></div>
        {l.materia.length === 0 ? <p className="erp-vacio">No hay consumo registrado.</p> : <div className="erp-tabla-envoltura"><table className="erp-tabla">
          <thead><tr><th>Lote de soya</th><th className="num">Kilos</th><th className="num">Precio por tonelada</th><th className="num">Importe</th><th>Precio</th></tr></thead>
          <tbody>{l.materia.map((x) => <tr key={x.codigo}><td>{x.codigo}</td><td className="num">{num(x.kg).toLocaleString('es-BO')}</td><td className="num">{x.bs_t === null ? '—' : bs(x.bs_t)}{x.tc ? <span className="erp-secundario">compra en dólares a {cambio(num(x.tc))}</span> : null}</td><td className="num">{x.bs === null ? '—' : bs(x.bs)}</td><td><Chip tono={x.base === 'aprobado' ? 'ok' : 'espera'}>{x.base ? BASES[x.base] : 'Sin precio'}</Chip></td></tr>)}</tbody>
        </table></div>}</section>
      {l.turnos.length > 0 ? <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>Turnos que lo produjeron</h2></div>
        <div className="erp-tabla-envoltura"><table className="erp-tabla"><thead><tr><th>Turno</th><th className="num">De este lote</th><th className="num">Terminado del turno</th><th className="num">Materia prima</th><th className="num">Descarte</th><th>Estado</th></tr></thead>
          <tbody>{l.turnos.map((t) => <tr key={t.id}><td><Link href={`/produccion/turnos/${t.id}`}>{fechaCorta(t.fecha)}</Link></td><td className="num">{toneladas(t.kg)}</td><td className="num">{toneladas(t.terminado)}</td><td className="num">{toneladas(t.materia)}</td><td className="num">{toneladas(t.descarte)}</td><td><Chip tono={t.estado === 'aprobado' ? 'ok' : 'espera'}>{t.estado === 'aprobado' ? 'Aprobado' : 'Por aprobar'}</Chip></td></tr>)}</tbody></table></div></section> : null}
      {l.envasados.length > 0 ? <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>Lotes envasados</h2></div>
        <div className="erp-tabla-envoltura"><table className="erp-tabla"><thead><tr><th>Lote</th><th className="num">Kilos</th><th>Calidad</th></tr></thead><tbody>{l.envasados.map((x) => <tr key={x.id}><td><Link href={`/lotes/${x.id}`}>{x.codigo}</Link></td><td className="num">{num(x.kg).toLocaleString('es-BO')}</td><td>{ESTADO_LOTE[x.estado as keyof typeof ESTADO_LOTE] ?? x.estado}</td></tr>)}</tbody></table></div></section> : null}
    </>
  );
}
