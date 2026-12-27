'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState, type ReactNode } from 'react';
import { useEmpresa } from '@/componentes/EmpresaContexto';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { ESCENARIOS, HORIZONTES, SUPUESTOS, calcular, calcularPrudente, difieren, dosEscenarios, liberacionDe, type Escenario, type Resultado, type Supuestos } from '@/lib/panel/escenariosInv';
import { VER_MAT, type FilaMat, type MaterialesVista, type VerMat } from '@/lib/panel/materialesInv';
import { GRUPO, sinConfirmar, textoDias, textoFaltante, textoMedido, type Grupo } from '@/lib/panel/resumenInv';
import { SIN_FILTRO, csvMat, diasDe, faltanteDe, lotesFiltrados, nombreVer, tablasMat, textoPropuesta, type CeldaM, type FiltroMat, type TablaMat } from '@/lib/panel/tablasMat';
import { Ficha } from './ComposicionInv';
import { AbrirLote, Caja, Linea, Lote, Marca, Retirado, Tabla, enUnidad, es, formato, n, useVigencia, type Kg } from './PiezasInv';

/** Materiales y abastecimiento (01.03-B): primero el producto y la decisión, después ocho vistas. Solo consulta: los supuestos viven en esta pantalla y se borran al salir. */
const ESTADOS = [['', 'Todos'], ['libre', 'Con kilos liberados'], ['restringido', 'Sin liberar'], ['comprometido', 'Con reserva']] as const;
interface Ir { (x: { id?: string; ver?: VerMat; lugar?: string }): void }

function Celda({ c, kg, t, ir }: { c: CeldaM; kg: Kg; t: boolean; ir: Ir }) {
  const de = (x: string) => (typeof c.n === 'number' ? x : enUnidad(x, t)), dato = c.t !== undefined ? de(c.t) : kg(c.kg ?? null, c.falta), va = c.material !== undefined || c.ver || c.lugar;
  const texto: ReactNode = c.lote ? <Lote id={c.lote}>{dato}</Lote> : va ? <button type="button" className="ri-ver" onClick={() => ir({ ...(c.material !== undefined ? { id: c.material } : {}), ...(c.ver ? { ver: c.ver } : {}), ...(c.lugar ? { ver: 'existencias' as const, lugar: c.lugar } : {}) })}>{dato}</button> : c.enlace ? <Link href={c.enlace}>{dato}</Link> : c.fuerte ? <strong>{dato}</strong> : dato;
  return <>{c.tono ? <Marca tono={c.tono}>{texto}</Marca> : texto}{c.baja?.map((x) => <small key={x} className="ri-bajo">{enUnidad(x, t)}</small>)}</>;
}
function Cuadro({ x, kg, t, ir, plegada }: { x: TablaMat; kg: Kg; t: boolean; ir: Ir; plegada?: boolean }) {
  const cuerpo = <Tabla titulo={x.titulo} vacio={x.vacio} cols={x.cols} filas={x.filas.map((f) => f.map((c, i) => <Celda key={i} c={c} kg={kg} t={t} ir={ir} />))} />;
  return <Caja id={`ma-${x.id}`} titulo={x.titulo} nota={x.nota && enUnidad(x.nota, t)} ver={x.enlace && <Link className="pg-detalle" href={x.enlace.href}>{x.enlace.t}</Link>}>{plegada && x.filas.length > 8 ? <details className="ma-plegada"><summary>Ver las {x.filas.length} filas</summary>{cuerpo}</details> : cuerpo}</Caja>;
}

/** Lo que se decide de un producto, siempre a la vista mientras se recorren las ocho vistas. */
function Producto({ f, v, kg, r }: { f: FilaMat; v: MaterialesVista; kg: Kg; r: Resultado | null }) {
  const d = diasDe(f), x = faltanteDe(f), baja = (y: string) => y.charAt(0).toLowerCase() + y.slice(1);
  return (
    <section className="ma-ficha" aria-label={f.nombre}>
      <div><small>{GRUPO[f.grupo]}{f.sitios.length ? `, en ${f.sitios.join(', ')}` : ''}</small><h2>{f.nombre}</h2><p>{f.accion.tono ? <Marca tono={f.accion.tono}>{f.accion.que}</Marca> : f.accion.que}<small className="ri-bajo">Responsable: {f.accion.quien}. Uso autorizado: {f.usos.join(' y ') || 'sin anotar'}</small></p></div>
      <dl><div><dt>Utilizable según libros</dt><dd>{kg(f.utilizable)}<small>{f.utilizable <= 0 ? `De ${kg(f.kg)} en libros` : f.aptitud.porValidar > 0 ? `Confirmado para producir: ${kg(f.aptitud.confirmado)}. Por validar: ${kg(f.aptitud.porValidar)}` : 'Con uso autorizado y dictamen'}</small>{f.posterior && <small>Al declarar lo pendiente, entre {kg(f.posterior.min)} y {kg(f.posterior.max)}</small>}</dd></div>
        <div><dt>Días completos</dt><dd>{d.t}{f.firme && f.historico.tipo === 'dias' && <small>Con lo confirmado para producir. Si Calidad libera lo pendiente: {baja(textoDias(f))}</small>}<small>{f.historico.tipo === 'dias' ? `A ${kg(d1(f.ritmo!.diario))} por día${f.prudente ? `, o ${kg(d1(f.prudente.diario))} si hubo consumo en ${n(f.ritmo!.inciertos, 'día sin registro', 'días sin registro')}` : ''}` : d.baja?.[0]}</small></dd></div>
        <div><dt>Primer día con faltante</dt><dd>{x.t}{f.firme && f.historico.tipo === 'dias' && <small>Con lo confirmado. Si Calidad libera: {baja(textoFaltante(f))}</small>}<small>{f.compra ? 'Al consumo registrado, sin arribos' : 'Sin contar lo que se genere'}</small></dd></div>
        <div><dt>{f.compra ? 'Medido' : 'Origen'}</dt><dd>{f.compra ? (f.medido.estado === 'sin' ? 'Sin medir' : kg(f.medido.fisico)) : 'Se genera en planta'}<small>{f.compra ? textoMedido(f.medido, kg) : f.interna ? `Generó ${kg(f.interna.generado)} en ${n(f.interna.dias, 'día', 'días')}. No se compra` : 'No se compra'}</small></dd></div></dl>
      {r?.con && <p className="ma-supuesto" role="status"><strong>Con sus supuestos</strong> ({ESCENARIOS.find((e) => e.id === r.id)?.texto.toLowerCase()}): {r.con.p.faltante ? `falta desde el ${fechaBo(r.con.p.faltante)}` : 'sin faltante en el horizonte'}. No se guarda.</p>}
    </section>
  );
}

/** Kilos por día: lo anotado y lo que calculó la receta. Un día sin ningún registro en la planta se marca, no se dibuja como cero. */
function Barras({ f, kg }: { f: FilaMat; kg: Kg }) {
  const xs = f.diario.slice(-30), alto = Math.max(1, ...xs.map((x) => x.kg)), w = 600 / Math.max(1, xs.length), h = 120;
  if (!xs.some((x) => x.kg > 0)) return null;
  return (
    <Caja id="ma-barras" titulo="Consumo día por día" nota={`El día más alto fue de ${kg(alto)}.`}>
      <svg className="ma-grafico" viewBox={`0 0 600 ${h + 4}`} role="img" aria-label={`Consumo diario de ${f.nombre}, del ${fechaBo(xs[0]!.fecha)} al ${fechaBo(xs.at(-1)!.fecha)}. La tabla de abajo tiene las cifras.`} preserveAspectRatio="none">
        <line x1="0" x2="600" y1={h} y2={h} className="ma-eje" />
        {xs.map((x, i) => { const total = (Math.max(0, x.kg) / alto) * h, est = (Math.max(0, Math.min(x.kg, x.estimado)) / alto) * h, a = i * w + 1; return <g key={x.fecha}><title>{`${fechaBo(x.fecha)}: ${x.registro ? kg(x.kg) : 'sin registro en la planta'}`}</title><rect x={a} y="0" width={Math.max(1, w - 2)} height={h} className={x.registro ? 'ma-nada' : 'ma-hueco'} /><rect x={a} y={h - est} width={Math.max(1, w - 2)} height={est} className="ma-receta" /><rect x={a} y={h - total} width={Math.max(1, w - 2)} height={Math.max(0, total - est)} className="ma-anotado" /></g>; })}
      </svg>
      <p className="ma-pie"><span>{fechaBo(xs[0]!.fecha)}</span><span>{fechaBo(xs.at(-1)!.fecha)}</span></p>
      <ul className="ma-leyenda"><li><i className="ma-anotado" />Anotado por el turno</li><li><i className="ma-receta" />Calculado por receta</li><li><i className="ma-hueco" />Sin registro en la planta</li></ul>
    </Caja>
  );
}
function Curva({ r, kg, nombre }: { r: Resultado; kg: Kg; nombre: string }) {
  const a = r.sin!.dias, b = r.con!.dias, valores = [r.inicial, 0, r.seguridad ?? 0, ...a.map((x) => x.saldo), ...b.map((x) => x.saldo)], max = Math.max(...valores), min = Math.min(...valores), W = 600, H = 180, x = (i: number) => (i / Math.max(1, a.length)) * W, y = (s: number) => 6 + ((max - s) / (max - min || 1)) * (H - 12), via = (ds: typeof a) => [`M0 ${y(r.inicial)}`, ...ds.map((d, i) => `L${x(i + 1)} ${y(d.saldo)}`)].join(' '), dos = r.entra > 0;
  return (
    <>
      <svg className="ma-grafico alto" viewBox={`0 0 ${W} ${H}`} role="img" aria-label={`Saldo proyectado de ${nombre}. Termina en ${kg(d1(r.con!.p.saldo))}. La tabla de abajo tiene cada día.`} preserveAspectRatio="none">
        {min < 0 && <rect x="0" y={y(0)} width={W} height={H - y(0)} className="ma-falta" />}<line x1="0" x2={W} y1={y(0)} y2={y(0)} className="ma-eje" />{r.seguridad !== null && r.seguridad > 0 && <line x1="0" x2={W} y1={y(r.seguridad)} y2={y(r.seguridad)} className="ma-seguridad" />}
        {dos && <path d={via(a)} className="ma-sin" />}<path d={via(b)} className="ma-con" />
        {b.map((d, i) => <rect key={d.fecha} x={x(i + 0.5)} y="0" width={W / b.length} height={H} className="ma-nada"><title>{`${fechaBo(d.fecha)}: quedan ${kg(d1(d.saldo))}${dos ? `; sin ingresos, ${kg(d1(a[i]!.saldo))}` : ''}`}</title></rect>)}
      </svg>
      <p className="ma-pie"><span>Hoy: {kg(r.inicial)}</span><span>{fechaBo(r.hasta!)}: {kg(d1(r.con!.p.saldo))}</span></p>
      <ul className="ma-leyenda"><li><i className="ma-con" />{dos ? 'Con los ingresos' : 'Sin ingresos: no hay ninguno supuesto'}</li>{dos && <li><i className="ma-sin" />Sin ingresos</li>}{r.seguridad ? <li><i className="ma-seguridad" />Stock de seguridad</li> : null}{min < 0 && <li><i className="ma-falta" />Faltante</li>}</ul>
    </>
  );
}
/** Lo que el ERP no sabe se escribe aquí para probar. Nada de esto se guarda ni cambia un parámetro aprobado. */
function Probar({ f, s, r, poner, kg, v }: { f: FilaMat; s: Supuestos; r: Resultado; poner: (x: Supuestos) => void; kg: Kg; v: MaterialesVista }) {
  const hay = difieren(f.base), e = dosEscenarios(f.base, s), falta = f.base.utilizable - (f.base.confirmado ?? f.base.utilizable), motivos = f.aptitud.motivos.map((y) => y.que.charAt(0).toLowerCase() + y.que.slice(1)).join('; '), pide = (y: typeof e.potencial) => { const a = d1(y.r.con!.p.comprar), b = y.alto?.con ? Math.max(a, d1(y.alto.con.p.comprar)) : a; return b > a ? `de ${kg(a)} a ${kg(b)}` : kg(a); };
  const lib = liberacionDe(f.base, s), z = lib && (lib.alto ?? lib.r), entre = (a: number, b: number) => (d1(b) > d1(a) ? `de ${kg(d1(a))} a ${kg(d1(b))}` : kg(d1(a))), minimo = lib && z ? entre(lib.r.minimo, z.minimo) : '', resta = lib ? entre(lib.parcial.r.con!.p.comprar, (lib.parcial.alto ?? lib.parcial.r).con!.p.comprar) : '', cae = lib && (lib.parcial.alto ?? lib.parcial.r).con!;
  const cifra = (t: string) => { const x = Number(t.replace(',', '.')); return t.trim() === '' || !Number.isFinite(x) ? null : Math.max(0, x); }, [crudo, setCrudo] = useState<Record<string, string>>({});
  const campo = (t: string, k: 'manual' | 'epoca' | 'horas' | 'seguridad' | 'entrega' | 'control' | 'ingreso' | 'precio' | 'libera', falta = '', paso = 'any') => <label key={k}>{t}<input type="number" inputMode="decimal" step={paso} min={k === 'epoca' ? -100 : 0} max={k === 'horas' ? 24 : undefined} placeholder={falta} value={crudo[k] ?? (s[k] === SUPUESTOS[k] ? '' : String(s[k] ?? ''))} onChange={(e) => { setCrudo({ ...crudo, [k]: e.target.value }); const x = k === 'epoca' ? (Number.isFinite(e.target.valueAsNumber) ? e.target.valueAsNumber : null) : cifra(e.target.value), entero = k === 'entrega' || k === 'control'; poner({ ...s, [k]: x === null ? SUPUESTOS[k] : entero ? Math.round(x) : x }); }} /></label>;
  const x = r.con && { ...r.con, p: { ...r.con.p, comprar: d1(r.con.p.comprar), saldo: d1(r.con.p.saldo), necesidad: d1(r.con.p.necesidad) } }, nada = f.programados.length === 0, alto = calcularPrudente(f.base, s)?.con ?? null;
  return (
    <div className="rg-dos">
      <Caja id="ma-probar" titulo="Escenario y supuestos" nota="Lo que escriba aquí es un supuesto: no se guarda, no cambia parámetros y no hace una compra.">
        <div className="rg-campos">
          {hay && <label>Con qué se empieza<select value={s.saldo} onChange={(y) => poner({ ...s, saldo: y.target.value as Supuestos['saldo'] })}><option value="confirmado">Lo confirmado para producir</option><option value="potencial">Si Calidad libera lo pendiente</option></select></label>}
          <label>Cuánto se gasta<select value={s.escenario} onChange={(e) => poner({ ...s, escenario: e.target.value as Escenario })}>{ESCENARIOS.map((e) => <option key={e.id} value={e.id}>{e.texto}{e.hipotesis ? ' (hipótesis)' : ''}</option>)}</select></label>
          <label>Días por delante<select value={s.horizonte} onChange={(e) => poner({ ...s, horizonte: Number(e.target.value) })}>{HORIZONTES.map((h) => <option key={h} value={h}>{h} días</option>)}</select></label>
          {s.escenario === 'manual' && campo('Consumo por día, kg', 'manual', 'Escriba los kilos')}{s.escenario === 'maximo' && campo('Horas por día', 'horas', '24')}
          {campo('Ajuste por época, %', 'epoca', '0')}{campo('Stock de seguridad, kg', 'seguridad', f.seguridad === null ? 'Sin fijar' : `${es(f.seguridad, 0)}, aprobado`)}{campo('Plazo de entrega, días', 'entrega', 'Sin cargar', '1')}{campo('Recepción y liberación, días', 'control', '0', '1')}
          {hay && campo('Liberación parcial de Calidad, kg', 'libera', 'La mitad del mínimo')}{campo('Ingreso supuesto, kg', 'ingreso', '0')}<label>Día del ingreso<input type="date" min={v.hoy} value={s.ingresoFecha} onChange={(e) => poner({ ...s, ingresoFecha: e.target.value })} /></label>
          {v.veCostos && campo('Precio por tonelada', 'precio', f.precio ? `${f.precio.moneda} ${es(f.precio.precio_t, 2)}` : 'Sin cargar')}{v.veCostos && <label>Moneda<select value={s.moneda} onChange={(e) => poner({ ...s, moneda: e.target.value as Supuestos['moneda'] })}><option value="USD">Dólares</option><option value="BOB">Bolivianos</option></select></label>}
          {f.base.pendiente && <label>Lo que falta declarar<select value={s.reparto} onChange={(e) => poner({ ...s, reparto: e.target.value as Supuestos['reparto'] })}><option value="max">Salió de aquí lo más posible</option><option value="min">Salió de aquí lo menos posible</option></select></label>}
        </div>
        <label className="pi-casilla"><input type="checkbox" checked={s.programados} disabled={nada} onChange={(e) => poner({ ...s, programados: e.target.checked })} /> {nada ? 'No hay arribos programados' : `Contar como seguros los ${kg(f.programados.reduce((t, p) => t + p.kg, 0))} programados`}</label>
        <button type="button" className="boton secundario" onClick={() => { setCrudo({}); poner({ ...SUPUESTOS }); }}>Volver a los datos del ERP</button>
      </Caja>
      <Caja id="ma-resultado" titulo={r.hipotesis ? 'Resultado, bajo hipótesis' : 'Resultado'}><div aria-live="polite">{!x ? <p className="aviso-alerta">Sin base: {r.causa!.charAt(0).toLowerCase()}{r.causa!.slice(1)}.</p> : <>
        {hay && e.potencial.r.con && e.confirmado.r.con ? <>
          <p className="aviso-alerta">Primero decide Calidad: {kg(falta)} pendientes, {motivos}. La diferencia entre las dos cifras no es una compra.</p>
          {lib && z && <dl><Linea t="Pendiente de liberación">{kg(falta)}</Linea><Linea t="Mínimo que debe liberar Calidad" tono={z.contingencia > 0 ? (z.alcanza ? 'atencion' : 'alerta') : undefined}><strong>{minimo}</strong><small className="ri-bajo">{z.contingencia <= 0 ? 'Lo confirmado para producir alcanza' : z.alcanza ? 'Con eso no hace falta comprar en ese tiempo' : `No alcanza ni liberando todo: faltaría comprar ${entre(lib.r.resto, z.resto)}`}</small></Linea>
            {z.fecha && <Linea t="Disponible a más tardar" tono="alerta">{fechaBo(z.fecha)}{z.pasos.length > 1 && <small className="ri-bajo">Desde ese día, {kg(d1(z.pasos[0]!.kg))}; el mínimo completo, el {fechaBo(z.pasos.at(-1)!.fecha)}</small>}</Linea>}
            {z.contingencia > 0 && cae && <Linea t="Compra si la liberación es parcial" tono={cae.p.comprar > 0 ? 'atencion' : undefined}>{resta}<small className="ri-bajo">Si libera {kg(lib.libera)}{lib.supuesta ? ', la mitad del mínimo' : ''}{cae.p.comprar > 0 && cae.compra.necesaria ? `. En planta el ${fechaBo(cae.compra.necesaria)} a más tardar` : ''}</small></Linea>}</dl>}
          <dl><Linea t="Necesidad mínima condicionada" tono={e.potencial.r.con.p.comprar > 0 ? 'atencion' : undefined}>{pide(e.potencial)}<small className="ri-bajo">Compra si Calidad libera todo lo pendiente. {e.potencial.r.con.p.faltante ? `Faltaría desde el ${fechaBo(e.potencial.r.con.p.faltante)}` : 'Sin faltante en ese tiempo'}</small></Linea><Linea t="Necesidad de contingencia" tono={e.confirmado.r.con.p.comprar > 0 ? 'alerta' : undefined}>{pide(e.confirmado)}<small className="ri-bajo">Compra si no libera nada. {e.confirmado.r.con.p.faltante ? `Faltaría desde el ${fechaBo(e.confirmado.r.con.p.faltante)}` : 'Sin faltante en ese tiempo'}</small></Linea></dl>
          <p className="pg-nota"><strong>El detalle de abajo empieza con {s.saldo === 'confirmado' ? 'lo confirmado para producir' : 'lo que habría si Calidad libera lo pendiente'}.</strong></p></>
          : <p className="ri-grande">{x.p.comprar > 0 ? <>{r.seguridad === null ? 'Mínimo para no quedar en falta: ' : 'Hay que reponer '}{kg(x.p.comprar)}</> : 'No hace falta reponer'}</p>}
        <p className="pg-nota">{enUnidad(r.como, false)}. Desde mañana y hasta el {fechaBo(r.hasta!)}{r.corto ? ', donde termina el plan: no se extiende' : ''}.</p>
        <dl><Linea t="Se empieza con">{kg(r.inicial)}</Linea><Linea t="Se gasta en total">{kg(x.p.necesidad)}</Linea><Linea t="Entra en ese tiempo">{kg(r.entra)}</Linea><Linea t="Queda al final" tono={x.p.saldo < 0 ? 'alerta' : undefined}>{kg(x.p.saldo)}</Linea>
          <Linea t="Llega al stock de seguridad">{r.seguridad === null ? 'Sin fijar' : x.p.seguridad ? fechaBo(x.p.seguridad) : 'No llega'}{r.seguridad !== null && !r.aprobada ? <small>supuesto</small> : null}</Linea><Linea t="Se agota">{x.p.agota ? fechaBo(x.p.agota) : 'No se agota'}</Linea><Linea t="Primer día con faltante" tono={x.p.faltante ? 'alerta' : undefined}>{x.p.faltante ? fechaBo(x.p.faltante) : 'Ninguno'}</Linea>{r.entra > 0 && r.sin!.p.faltante && <Linea t="Sin los ingresos, faltaría desde">{fechaBo(r.sin!.p.faltante)}</Linea>}
          {alto && <Linea t={`Si hubo consumo en ${n(f.base.inciertos ?? 0, 'día sin registro', 'días sin registro')}`} tono={alto.p.comprar > r.con!.p.comprar ? 'atencion' : undefined}>{alto.p.comprar > 0 ? `Harían falta ${kg(d1(alto.p.comprar))}` : 'No haría falta reponer'}{alto.p.faltante ? `, desde el ${fechaBo(alto.p.faltante)}` : ''}{alto.compra.limite ? `. Último día para pedir, ${fechaBo(alto.compra.limite)}` : ''}</Linea>}
          <Linea t="Último día para pedir" tono={x.compra.limite && x.compra.limite < v.hoy ? 'alerta' : undefined}>{!x.compra.necesaria ? 'No hace falta en ese tiempo' : x.compra.limite === null ? 'Falta el plazo de entrega' : `${fechaBo(x.compra.limite)}${x.compra.limite < v.hoy ? ', ya pasó' : ''}`}</Linea>{x.compra.tarde > 0 && <Linea t="Aunque se pida hoy" tono="alerta">{n(x.compra.tarde, 'día', 'días')} con faltante antes de que llegue</Linea>}<Linea t="Pedir cuando el saldo baje a">{r.punto === null ? 'Faltan el plazo o el stock de seguridad' : kg(d1(r.punto))}</Linea>
          <Linea t="Proveedores que ya lo entregaron">{f.suministro.filter((p) => p.aceptado > 0 || !p.dictaminado).map((p) => p.proveedor).join(', ') || 'Ninguno registrado'}</Linea>{v.veCostos && <Linea t="Dinero que haría falta">{r.fondos !== null ? `${s.moneda === 'BOB' ? 'Bs' : 'USD'} ${es(r.fondos, 2)}, con el precio que escribió` : f.precio ? `${f.precio.moneda === 'BOB' ? 'Bs' : f.precio.moneda} ${es((x.p.comprar / 1000) * f.precio.precio_t, 2)}, ${f.precio.tipo === 'aprobado' ? 'con su último precio aprobado' : 'con un precio de referencia'}` : 'Sin precio cargado'}</Linea>}</dl>
        <Curva r={r} kg={kg} nombre={f.nombre} /></>}</div></Caja>
      <Caja id="ma-parametros" titulo="Lo que falta fijar"><dl>
        <Linea t="Stock de seguridad aprobado" tono={f.seguridad === null ? 'atencion' : undefined}>{f.seguridad === null ? 'Sin fijar' : kg(f.seguridad)}</Linea><Linea t="Propuesta de stock de seguridad">{enUnidad(textoPropuesta(r, s), false)}</Linea><Linea t="Cuánto varía el consumo">{variacion(f)}</Linea><Linea t="Plazo de entrega" tono="atencion">El ERP no lo guarda</Linea><Linea t="Criticidad">Sin clasificar. {f.usos.length ? `Lo usa ${f.usos.join(' y ')}` : 'Sin uso anotado'}{f.suministro.length === 1 ? ', con un solo proveedor' : ''}</Linea><Linea t="Época del año">Sin historia de un año para calcularla</Linea></dl></Caja>
      <Caja id="ma-mensaje" titulo="Plan sugerido" nota="Es una propuesta para revisar, no un plan aprobado.">{hay && e.potencial.r.con && e.confirmado.r.con ? <><p><strong>1. Calidad decide sobre {kg(falta)} de {f.nombre}</strong>: {motivos}.{z?.fecha ? (z.alcanza ? ` Basta con ${minimo}, disponibles desde el ${fechaBo(z.fecha)}.` : ` Hacen falta todos, disponibles desde el ${fechaBo(z.fecha)}.`) : ''}</p><p>2. Si {z?.fecha && z.alcanza ? 'libera ese mínimo a tiempo' : 'los libera'}, {e.potencial.r.con.p.comprar > 0 ? `reponer ${pide(e.potencial)}` : 'nada que reponer en ese tiempo'}.{z?.fecha && z.alcanza ? ' Lo que falte de ese mínimo es lo que habría que comprar.' : ''} {r.seguridad === null ? 'Falta sumar el stock de seguridad que fije Gerencia.' : ''}</p><p>3. Si no libera nada, la contingencia es {pide(e.confirmado)}. No se recomienda comprar la diferencia antes de esa decisión.</p></> : x && x.p.comprar > 0 ? <p>Reponer {kg(x.p.comprar)} de {f.nombre}{x.compra.necesaria ? `, disponibles antes del ${fechaBo(x.compra.necesaria)}` : ''}. {r.seguridad === null ? 'Es el mínimo: falta sumar el stock de seguridad que fije Gerencia.' : r.aprobada ? 'Incluye el stock de seguridad aprobado.' : 'Incluye el stock de seguridad que usted supuso.'} {x.compra.limite === null && x.compra.necesaria ? 'Sin plazo de entrega no se sabe hasta cuándo se puede pedir.' : ''}</p> : <p>Nada que reponer con estos supuestos.</p>}<Link className="boton secundario" href="/finanzas/compras">Abrir compras</Link></Caja>
    </div>
  );
}
const d1 = (x: number) => Math.round(x * 10) / 10 || 0;
function variacion(f: FilaMat): string { const xs = f.base.serie.filter((x) => x > 0); if (xs.length < 7) return 'Pocos días con uso para medirlo'; const m = xs.reduce((s, x) => s + x, 0) / xs.length, d = Math.sqrt(xs.reduce((s, x) => s + (x - m) ** 2, 0) / xs.length); return `${es((d / m) * 100, 0)} % alrededor de su media, en ${xs.length} días con uso`; }

function Mapa({ v, id, kg, ir }: { v: MaterialesVista; id: string; kg: Kg; ir: Ir }) {
  const suyos = new Set(v.lotes.filter((l) => l.material === id).map((l) => l.id)), tipo = (p: MaterialesVista['posiciones'][number]) => (p.virtual ? 'Ubicaciones virtuales' : p.sinUbicar ? 'Sin ubicación' : p.sector === 'materia' ? 'Silos' : p.sector === 'ingredientes' ? 'Galpones' : 'Otros depósitos'), tipos = [...new Set(v.posiciones.map(tipo))];
  return <Caja id="ma-plano" titulo="Mapa de planta" nota="Un esquema por tipo de lugar: el ERP no tiene coordenadas. El nivel sale de los libros y de la capacidad del catálogo. Toque un lugar para ver sus lotes.">{tipos.map((g) => <div key={g} className="ma-zona"><h3>{g}</h3><ul>{v.posiciones.filter((p) => tipo(p) === g).map((p) => { const lleno = p.virtual || !p.capacidad ? null : (p.kg / p.capacidad) * 100, si = !id || p.lotes.some((l) => suyos.has(l.id)); return <li key={p.id}><button type="button" className={`pi-sitio${si ? '' : ' ma-apagado'}`} onClick={() => ir({ ver: 'existencias', lugar: p.codigo })}>{lleno === null ? <span className="pi-bulto" aria-hidden="true" /> : <span className="rg-tanque" aria-hidden="true"><i className={lleno >= 99.95 ? 'alerta' : lleno >= 90 ? 'atencion' : ''} style={{ height: `${Math.min(100, lleno)}%` }} /></span>}<strong>{p.codigo}</strong><span>{kg(p.kg)}</span><small>{p.kg ? p.productos : 'Vacío en libros'}{lleno !== null ? `. ${es(lleno, 1)} %` : ''}{p.verificada ? '. ✓ Medido' : ''}</small></button></li>; })}</ul></div>)}</Caja>;
}

function Filtros({ v, id, x, poner, kg }: { v: MaterialesVista; id: string; x: FiltroMat; poner: (x: FiltroMat) => void; kg: Kg }) {
  const base = v.lotes.filter((l) => !id || l.material === id), ls = lotesFiltrados(v, id, x), ops = (xs: string[]) => [...new Set(xs)].filter(Boolean).sort((a, b) => a.localeCompare(b, 'es', { numeric: true })), hay = Object.values(x).some(Boolean);
  const elegir = (t: string, k: 'uso' | 'proveedor' | 'lugar', os: string[]) => (os.length > 1 || x[k] ? <label className="ri-elegir">{t}<select value={x[k]} onChange={(e) => poner({ ...x, [k]: e.target.value })}><option value="">Todos</option>{ops([...os, x[k]]).map((o) => <option key={o} value={o}>{o}</option>)}</select></label> : null);
  return (
    <div className="ri-filtros">{!id && <label className="ri-elegir">Categoría<select value={x.grupo} onChange={(e) => poner({ ...x, grupo: e.target.value as Grupo | '' })}><option value="">Todas</option>{[...new Set(base.map((l) => l.grupo))].map((g) => <option key={g} value={g}>{GRUPO[g]}</option>)}</select></label>}{elegir('Uso autorizado', 'uso', ops(base.flatMap((l) => l.usos)))}{elegir('Proveedor', 'proveedor', ops(base.flatMap((l) => l.proveedor.split(', '))))}{elegir('Ubicación', 'lugar', ops(base.map((l) => l.f.donde)))}
      <label className="ri-elegir">Estado<select value={x.estado} onChange={(e) => poner({ ...x, estado: e.target.value })}>{ESTADOS.map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
      <p aria-live="polite">{hay ? 'En los lotes de este filtro' : 'En libros'}<strong>{kg(Math.round(ls.reduce((s, l) => s + l.f.kg, 0) * 1e6) / 1e6)}</strong><small>{n(ls.length, 'lote', 'lotes')}</small></p>{hay && <button type="button" className="boton secundario" onClick={() => poner(SIN_FILTRO)}>Quitar filtros</button>}</div>
  );
}

export default function MaterialesInv({ v, inicial, planta }: { v: MaterialesVista; inicial: { producto: string; ver: VerMat; lugar?: string }; planta: string }) {
  const [id, setId] = useState(inicial.producto), [ver, setVer] = useState<VerMat>(inicial.ver), [x, setX] = useState<FiltroMat>({ ...SIN_FILTRO, lugar: inicial.lugar ?? '' }), [t, setT] = useState(false), [s, setS] = useState<Record<string, Supuestos>>({}), [lote, setLote] = useState<string | null>(null), [aviso, setAviso] = useState(''), empresa = useEmpresa().nombre_corto, { refresh } = useRouter(), kg = formato(t), { vigencia, comprobar, reciente } = useVigencia(v.leido), retirado = vigencia === 'no';
  // Sin permiso, o con un conteo a ciegas, se vuelve a pedir la página: el servidor responde lo que hoy corresponde ver.
  useEffect(() => { if (retirado) { setLote(null); refresh(); } }, [retirado, refresh]);
  useEffect(() => { const antes = () => document.documentElement.toggleAttribute('data-ri-no-imprimir', !reciente()), despues = () => document.documentElement.removeAttribute('data-ri-no-imprimir'); window.addEventListener('beforeprint', antes); window.addEventListener('afterprint', despues); return () => { despues(); window.removeEventListener('beforeprint', antes); window.removeEventListener('afterprint', despues); }; }, [reciente]);
  if (vigencia !== 'si') return <Retirado vigencia={vigencia} reintentar={() => { void comprobar(); refresh(); }} />;
  const f = v.filas.find((y) => y.id === id) ?? null, sup = (f && s[f.id]) || SUPUESTOS, r = f?.compra ? calcular(f.base, sup) : null, cambiado = !!f && !!s[f.id] && JSON.stringify(s[f.id]) !== JSON.stringify(SUPUESTOS), xs = tablasMat(v, ver, f?.id ?? '', x, sup), grupos = [...new Set(v.filas.map((y) => y.grupo))];
  // La dirección guarda producto y vista: al actualizar o compartir la página se abre lo mismo.
  const ir: Ir = (y) => {
    const p = y.id ?? id, w = y.ver ?? ver; setId(p); setVer(w); if (y.id !== undefined || y.lugar) setX({ ...SIN_FILTRO, lugar: y.lugar ?? '' });
    const u = new URL(window.location.href); u.searchParams.delete('lugar'); if (p) u.searchParams.set('producto', p); else u.searchParams.delete('producto'); if (w === 'resumen') u.searchParams.delete('ver'); else u.searchParams.set('ver', w); window.history.replaceState(null, '', u);
  };
  const filtros = ver === 'existencias' ? [x.grupo && GRUPO[x.grupo], x.uso, x.proveedor, x.lugar, x.estado && ESTADOS.find(([k]) => k === x.estado)![1]].filter(Boolean).join(', ') : '', conEscenario = ver === 'abastecimiento' && !!f?.compra, escenario = conEscenario ? `${f && difieren(f.base) ? (sup.saldo === 'confirmado' ? 'Con lo confirmado para producir, ' : 'Si Calidad libera lo pendiente, ') : ''}${ESCENARIOS.find((e) => e.id === sup.escenario)!.texto}, ${sup.horizonte} días${cambiado ? ', con supuestos escritos en pantalla' : ''}` : 'Consumo registrado, 30 días';
  const conPermiso = async (que: string, hacer: () => void) => { setAviso(''); if (await comprobar()) hacer(); else setAviso(`No se ${que}: el servidor no confirmó su acceso.`); };
  const bajar = () => { const cab: [string, string][] = [['Empresa', empresa], ['Planta', planta], ['Vista', `Materiales, ${nombreVer(ver)}`], ['Producto', f?.nombre ?? 'Todos los productos'], ['Escenario', escenario], ...(conEscenario ? [['Supuestos', `Seguridad ${r?.seguridad ?? 'sin fijar'} kg; entrega ${sup.entrega ?? 'sin dato'} días; control ${sup.control} días; ingreso ${sup.ingreso} kg ${sup.ingresoFecha}; ajuste ${sup.epoca} %`] as [string, string]] : []), ['Filtros', filtros || 'Ninguno'], ['Libros al', `${fechaHoraBo(v.corte)}, hora de Bolivia`], ...(v.sinLeer.length ? [['Fuentes sin leer', v.sinLeer.join(', ')] as [string, string]] : []), ['Uso', 'Privado, de Gerencia. No reemplaza un conteo']], a = document.createElement('a'), url = URL.createObjectURL(new Blob([csvMat(xs, cab, t)], { type: 'text/csv;charset=utf-8' })); a.href = url; a.download = `materiales-${ver}-${v.hoy}.csv`; a.click(); setTimeout(() => URL.revokeObjectURL(url), 1000); };
  return (
    <AbrirLote value={setLote}><div className="ri ma">
      <div className="ri-estado">
        <p><strong>Libros al {fechaHoraBo(v.corte)}</strong>, hora de Bolivia, planta {planta}. El mismo cálculo del Resumen. {v.sinLeer.length > 0 && <span className="pg-rojo">Fuentes sin leer: {v.sinLeer.join(', ')}.</span>}</p>
        <div className="ri-botones"><div className="ri-unidad" role="group" aria-label="Unidad"><button type="button" aria-pressed={!t} onClick={() => setT(false)}>kg</button><button type="button" aria-pressed={t} onClick={() => setT(true)}>t</button></div><button type="button" className="boton secundario" onClick={() => conPermiso('bajó', bajar)}>Bajar CSV</button><button type="button" className="boton secundario" onClick={() => conPermiso('imprimió', () => window.print())}>Imprimir</button></div>
      </div>
      {aviso && <p className="aviso-alerta" role="alert">{aviso}</p>}
      <p className="ri-impreso">{empresa}, planta {planta}. Materiales, {nombreVer(ver)}. {f?.nombre ?? 'Todos los productos'}. Escenario: {escenario}. {filtros ? `Filtros: ${filtros}. ` : ''}Libros al {fechaHoraBo(v.corte)}, hora de Bolivia, en {t ? 'toneladas' : 'kilos'}. {v.sinLeer.length ? `Fuentes sin leer: ${v.sinLeer.join(', ')}. ` : ''}No reemplaza un conteo. Uso de Gerencia.</p>
      <div className="ma-elegir" role="group" aria-label="Producto"><button type="button" aria-pressed={!f} onClick={() => ir({ id: '' })}>Todos los productos</button>{grupos.map((g) => <div key={g}><small>{GRUPO[g]}</small>{v.filas.filter((y) => y.grupo === g).map((y) => <button key={y.id} type="button" aria-pressed={f?.id === y.id} onClick={() => ir({ id: y.id })}>{y.nombre}</button>)}</div>)}</div>
      <label className="ri-elegir ri-seccion">Producto<select value={f?.id ?? ''} onChange={(e) => ir({ id: e.target.value })}><option value="">Todos los productos</option>{grupos.map((g) => <optgroup key={g} label={GRUPO[g]}>{v.filas.filter((y) => y.grupo === g).map((y) => <option key={y.id} value={y.id}>{y.nombre}</option>)}</optgroup>)}</select></label>
      {f && <Producto f={f} v={v} kg={kg} r={cambiado ? r : null} />}
      <div className="ri-guia"><div className="pc-accesos ri-detalles" role="group" aria-label="Vistas de Materiales">{VER_MAT.map((y) => <button key={y.id} type="button" aria-pressed={ver === y.id} onClick={() => ir({ ver: y.id })}>{y.texto}</button>)}</div></div>
      <label className="ri-elegir ri-seccion">Vista<select value={ver} onChange={(e) => ir({ ver: e.target.value as VerMat })}>{VER_MAT.map((y) => <option key={y.id} value={y.id}>{y.texto}</option>)}</select></label>
      {ver === 'mapa' && <Mapa v={v} id={f?.id ?? ''} kg={kg} ir={ir} />}
      {ver === 'consumos' && f && <Barras f={f} kg={kg} />}
      {ver === 'abastecimiento' && f && r && <Probar key={f.id} f={f} s={sup} r={r} v={v} kg={kg} poner={(y) => setS({ ...s, [f.id]: y })} />}
      {(ver === 'abastecimiento' || ver === 'compras') && f && !f.compra && <p className="aviso-alerta">{f.nombre} no se compra: lo genera la planta. Aquí va lo que se generó, lo que se usó y lo que falta.</p>}
      {xs.map((y) => <div key={y.id} className="ma-tabla">{y.id === 'lotes' && <Filtros v={v} id={f?.id ?? ''} x={x} poner={setX} kg={kg} />}<Cuadro x={y} kg={kg} t={t} ir={ir} plegada={y.id === 'dias' || (y.id === 'turnos' && y.filas.length > 20) || y.id === 'tardios'} /></div>)}
      <Ficha f={v.lotes.find((y) => y.id === lote)?.f ?? null} kg={kg} planta={planta} cerrar={() => setLote(null)} sinCosto={!v.veCostos} />
    </div></AbrirLote>
  );
}
