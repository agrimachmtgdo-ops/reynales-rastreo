'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState, type ReactNode } from 'react';
import { useEmpresa } from '@/componentes/EmpresaContexto';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { DETALLES_INV, NIVEL_ASUNTO, textoImporte, type AsuntoInv, type DetalleInv } from '@/lib/panel/inventarios';
import { EVIDENCIA, PORCION, PRECEDENCIA, autonomia, brechas, pendienteDe, proyectado, textoAutonomia, type Porcion } from '@/lib/panel/reglasInv';
import { GRUPO, PASO, type Escenario, type VistaInv } from '@/lib/panel/resumenInv';
import { Ventana } from './Capacidad';
import { Categorias, Composicion, Ficha, Terminados } from './ComposicionInv';
import { AbrirLote, Caja, Linea, Lote, Marca, Tabla, diferencia, enUnidad, es, formato, n, pct, useVigencia, type Foco, type Kg, type Propio } from './PiezasInv';
import { Actualizacion } from './Simulacion';

/** Resumen de Inventarios y Calidad (01.03-A). Dibuja la instantánea que arma el servidor; los seis detalles son parte del Resumen. Ningún botón registra, libera, reserva, cuenta ni ajusta. */
/** De dónde sale una tarjeta: cálculo, fuente, hora, método, confianza, lo que no entra y las excepciones. */
function Origen({ filas, ver, texto }: { filas: [string, ReactNode][]; ver: () => void; texto: string }) {
  return <><dl>{filas.map(([a, b]) => <Linea key={a} t={a}>{b}</Linea>)}</dl><button type="button" className="boton" onClick={(e) => { e.currentTarget.closest('dialog')?.close(); ver(); }}>{texto}</button></>;
}
function Tarjetas({ v, kg, ir }: Propio) {
  const c = v.cobertura, t = v.terminado, hora = fechaHoraBo(v.corte), sinNegativos = v.negativos === null ? 'No se pudo comprobar si hay saldos negativos' : v.negativos ? `${n(v.negativos, 'saldo negativo', 'saldos negativos')} por revisar` : 'Sin saldos negativos', sueltos = v.posiciones.filter((p) => p.sinUbicar && p.kg > 0).reduce((s, p) => s + p.lotes.length, 0);
  const tarjeta = (titulo: string, valor: string, lineas: ReactNode[], filas: [string, ReactNode][], destino: DetalleInv, texto: string, clase = '') => (
    <Ventana titulo={titulo} clase={`ri-tarjeta ${clase}`} etiqueta={`${titulo}: ${valor}. Ver de dónde sale`} abrir={<><span className="ri-nombre">{titulo}</span><strong>{valor}</strong>{lineas.map((x, i) => <small key={i}>{x}</small>)}</>}><Origen filas={filas} ver={() => ir(destino)} texto={texto} /></Ventana>
  );
  return (
    <section className="ri-tarjetas" aria-label="El inventario ahora">
      {tarjeta('Inventario contable de productos', kg(v.total), [`${v.lotes} lotes en libros. Incluye lo retenido`, 'Sin envases, repuestos ni producto en proceso'], [['Cálculo', 'Suma del saldo de cada lote, una sola vez'], ['Fuente', 'Lotes y sus movimientos'], ['Hora del dato', hora], ['Método', 'Registrado en libros'], ['Confianza', c.pctKg ? `${pct(c.pctKg)} con medición vigente` : 'Sin medición vigente'], ['No entra', 'Envases, repuestos, producto en proceso y lo ya cargado en camiones'], ['Excepciones', `${sueltos ? `${n(sueltos, 'lote sin ubicación', 'lotes sin ubicación')}. ` : ''}${sinNegativos}`]], 'composicion', 'Ver la composición', 'principal')}
      {tarjeta('Cobertura física vigente', pct(c.pctKg), [`${kg(c.cubierto)} de ${kg(c.kg)}`, `${c.verificadas} de ${n(c.universo, 'ubicación', 'ubicaciones')} con saldo`], [['Cálculo', 'Kilos en libros de lo que se midió, sobre todos los kilos'], ['Qué vale', `Un conteo de hasta ${v.vigencia} días y sin movimientos después`], ['Qué no vale', 'Declarar un silo vacío, estimar a la vista o que nadie haya anotado nada'], ['Fuente', 'Conteos de silos, conteo general y movimientos'], ['Hora del dato', hora], ['Excepciones', `${n(v.posiciones.filter((p) => p.kg > 0 && p.evidencia === 'declarado').length, 'vacío declarado que después recibió producto', 'vacíos declarados que después recibieron producto')}; ${n(c.vacias, 'ubicación sin saldo por comprobar', 'ubicaciones sin saldo por comprobar')}`]], 'corte', 'Ver las mediciones', c.pctKg !== null && c.pctKg >= 95 ? '' : 'atencion')}
      {tarjeta('Producto terminado', kg(t.total), v.productos.filter((p) => p.grupo === 'terminado').slice(0, 3).map((p) => `${p.nombre}: ${kg(p.kg)}`), [['Cálculo', 'Granel más envasado. Envasar no fabrica: pasa de un lado al otro'], ...v.productos.filter((p) => p.grupo === 'terminado').map((p): [string, ReactNode] => [p.nombre, kg(p.kg)]), ['A granel y envasado', `${kg(t.granel)} y ${kg(t.envasado)}`], ['Liberado y pendiente, en registros', `${kg(t.liberado)} y ${kg(t.pendiente)}`], ...t.unidades.map((u): [string, ReactNode] => [u.presentacion, `${es(u.unidades, 0)} unidades, ${kg(u.kg)}`]), ['Peso de los sacos', 'Nominal: el que lleva cada lote en libros'], ['Fuente', 'Lotes terminados'], ['Hora del dato', hora], ['No entra', 'Lo cargado en camiones: ya se descontó']], 'composicion', 'Ver producto por producto')}
      {tarjeta('Pendiente o restringido por Calidad', kg(v.calidad.total), [v.calidad.total ? v.calidad.matriz.filter((m) => m.restringido > 0).map((m) => `${m.nombre} ${kg(m.restringido)}`).join('; ') : 'Nada pendiente en los registros', 'Es parte del inventario contable'], [['Cálculo', 'Cada kilo una sola vez, aunque tenga varias causas'], ...PRECEDENCIA.filter((p) => p !== 'liberado').flatMap((p): [string, ReactNode][] => { const x = v.calidad.matriz.reduce((s, m) => s + (m.porEstado[p] ?? 0), 0); return x > 0 ? [[PORCION[p], kg(x)]] : []; }), ['Fuente', 'Estado de cada lote, retenciones y análisis'], ['Hora del dato', hora], ['Confianza', 'Que el ERP lo permita no es un visto bueno de Calidad']], 'calidad', 'Ver los lotes', v.calidad.total ? 'alerta' : '')}
    </section>
  );
}
/** ¿Se puede seguir descargando y despachando? Va antes que cualquier hora de autonomía. */
function Riesgo({ v, kg, ir }: Propio) {
  const s = v.silos, b = v.calidad.bloqueos[1]!, medidos = s?.lista.some((x) => x.fisico !== null);
  return (
    <ul className="ri-riesgo" aria-label="Riesgo inmediato">
      <li className={s?.limite.length ? 'alerta' : ''}><button type="button" onClick={() => ir('silos')}><strong>Descargar harina</strong><span>{!s ? 'No se pudieron leer los silos' : `${s.limite.length ? `${s.limite.join(' y ')} al límite en libros. ` : ''}Espacio en libros: ${kg(s.positivo)}${s.exceso > 0 ? `; ${kg(s.exceso)} de más` : ''}`}</span><small>{medidos ? 'Medido solo en parte: compruebe en planta' : 'Sin medición vigente: compruebe el nivel antes de descargar'}</small></button></li>
      <li className={v.calidad.lotes.length ? 'alerta' : ''}><button type="button" onClick={() => ir('calidad')}><strong>Usar o despachar</strong><span>{v.calidad.lotes.length ? `${n(v.calidad.lotes.length, 'lote', 'lotes')} sin liberar, ${kg(v.calidad.total)}` : 'Ningún lote restringido'}</span><small>{b.hoy}{b.tono === 'alerta' ? ': el camión se puede cargar igual' : ''}</small></button></li>
      <li className={s?.sinBase ? 'atencion' : ''}><button type="button" onClick={() => ir('silos')}><strong>Turno de harina</strong><span>{s?.curso ? `Falta anotar unos ${kg(s.curso.kg)}, según sus horas de marcha` : s?.sinBase ? 'Abierto, sin horas de marcha: no se estima' : 'Ninguno abierto'}</span><small>{s?.sinBase ? `${s.sinBase.motivo}. No se suma a los libros` : 'Una estimación nunca se suma a los libros'}</small></button></li>
    </ul>
  );
}
function Prioridades({ xs, t, bandeja }: { xs: AsuntoInv[]; t: boolean; bandeja: string }) {
  const [todos, setTodos] = useState(false), ver = todos ? xs : xs.slice(0, 5);
  return (
    <Caja id="asuntos" titulo="Qué resolver primero" ver={<Link className="pg-detalle" href={bandeja}>Ver todos los pendientes</Link>}>
      {!xs.length ? <p className="pg-vacio">Ningún asunto abierto en las cifras de inventario.</p> : <ol className="ri-asuntos">{ver.map((x, i) => (
        <li key={x.id}><Ventana titulo={x.titulo} clase={`pc-caso ${x.clase}`} abrir={<><b aria-hidden="true">{i + 1}</b><span className="rg-asunto"><strong>{x.titulo}</strong><small>{enUnidad(x.dato, t)}</small><small><span className={x.vencido ? 'pg-rojo' : undefined}>{x.plazo}</span> · {x.responsable}</small></span><em aria-hidden="true">›</em></>}>
          <dl><Linea t="Grupo">{NIVEL_ASUNTO[x.nivel]}</Linea><Linea t="Qué se sabe">{enUnidad(x.dato, t)}</Linea><Linea t="Si no se resuelve">{x.consecuencia}</Linea><Linea t="A quién le toca">{x.responsable}</Linea><Linea t="Plazo">{x.plazo}</Linea><Linea t="Control">{x.control}</Linea></dl><Link className="boton" href={x.enlace}>Abrir el respaldo</Link>
        </Ventana></li>
      ))}</ol>}
      {xs.length > 5 && <button type="button" className="boton secundario" onClick={() => setTodos(!todos)}>{todos ? 'Ver solo los primeros 5' : `Ver los ${xs.length}`}</button>}
    </Caja>
  );
}
const rango = (x: { min: number; max: number }, kg: Kg) => (x.max - x.min > 0.05 ? `Por validar: de ${kg(x.min)} a ${kg(x.max)}` : kg(x.min));
/** Lo mínimo para saber qué falta reponer y qué no tiene valor. El cálculo completo está en Composición. */
function Reponer({ v, kg, ver }: { v: VistaInv; kg: Kg; ver: ReactNode }) {
  const xs = v.insumos, x = v.valor, sin = xs?.every((m) => !m.plan) ? xs[0]?.sinPlan : null;
  return (
    <Caja id="reposicion" titulo="Insumos y valor" ver={ver}>{!xs ? <p className="pg-vacio">No se pudieron leer los consumos: sin dato, no es cero.</p> : <dl>{xs.map((m) => <Linea key={m.id} t={<>{m.nombre}<small className="ri-bajo">{kg(m.utilizable)} liberados</small></>} tono={m.historico.tipo === 'dias' && m.historico.dias < 7 ? 'alerta' : m.historico.tipo === 'dias' && m.historico.dias < 14 ? 'atencion' : undefined}>{m.historico.tipo === 'dias' ? `${n(Math.floor(m.historico.dias), 'día', 'días')}, hasta el ${fechaBo(m.historico.fecha)}` : m.historico.tipo === 'sin-consumo' ? 'Sin consumo registrado' : 'Sin base'}</Linea>)}
      {x?.acceso && <Linea t="Valor del inventario" tono="atencion">{!x.total ? 'No se pudo leer' : x.total.importes.length ? `${x.total.importes.map((i) => textoImporte(i)).join('; ')}, parcial` : `Pendiente de valorar: ${kg(x.total.pendiente)}`}</Linea>}</dl>}
      {xs && <p className="pg-nota">Al ritmo registrado, no al del plan{sin ? `: ${sin.charAt(0).toLowerCase()}${sin.slice(1)}` : ''}. {xs.find((m) => m.ritmo && m.ritmo.dias < m.ritmo.ventana) ? 'Promedio provisional.' : ''}</p>}</Caja>
  );
}
function General(p: Propio & { asuntos: AsuntoInv[]; bandeja: string }) {
  const { v, kg, ir } = p, ve = v.ventas, x = v.pasos, falta = v.checklist.filter((q) => q.estado === 'pendiente').length, sin = v.checklist.filter((q) => q.estado === 'sin-comprobar').length;
  const ver = (d: DetalleInv, t: string, foco?: Foco) => <button type="button" className="pg-detalle ri-ver" onClick={() => ir(d, foco)}>{t}</button>;
  return (
    <>
      <Tarjetas {...p} />
      <div className="rg-dos"><Caja id="composicion" titulo="Composición por categoría" ver={ver('composicion', 'Ver todo')}><Categorias {...p} /></Caja><Caja id="terminados" titulo="Productos terminados" ver={ver('composicion', 'Ver lotes', { grupo: 'terminado' })}><Terminados {...p} /></Caja></div>
      <Riesgo {...p} />
      <div className="rg-dos"><Prioridades xs={p.asuntos} t={p.t} bandeja={p.bandeja} /><Reponer v={v} kg={kg} ver={ver('composicion', 'Ver el cálculo')} /></div>
      <div className="rg-dos">
        <Caja id="ofrecer" titulo="Qué se puede ofrecer" ver={ver('disponibilidad', 'Ver supuestos')}>{!ve ? <p className="pg-vacio">No se pudieron leer las existencias o los pedidos: sin dato, no es cero.</p> : <dl>
          <Linea t="En sacos, liberado y sin reserva">{kg(ve.total.sacos - ve.total.restringido - ve.total.reserva)}</Linea><Linea t="Libre para ventas nuevas" tono={ve.total.libre.max > ve.total.libre.min ? 'atencion' : undefined}>{rango(ve.total.libre, kg)}</Linea>
          <Linea t="Falta producir o liberar">{kg(ve.brecha.conLiberado)} en {n(ve.conLiberado.ventas, 'venta', 'ventas')}</Linea><Linea t="Si se libera lo pendiente, falta producir">{kg(ve.brecha.condicionado)} en {n(ve.condicionado.ventas, 'venta', 'ventas')}</Linea>
          <Linea t="Entregas vencidas sin cubrir" tono={ve.conLiberado.vencidas ? 'alerta' : undefined}>{ve.conLiberado.vencidas ? `${ve.conLiberado.vencidas}, desde el ${fechaBo(ve.conLiberado.primera!)}` : 'Ninguna'}</Linea><Linea t="Próxima entrega sin cubrir">{ve.conLiberado.proxima ? fechaBo(ve.conLiberado.proxima) : 'Ninguna'}</Linea></dl>}</Caja>
        <Caja id="corte" titulo={v.previsto ? `Corte del ${fechaHoraBo(v.previsto)}` : 'Próximo conteo general'} ver={ver('corte', 'Ver la preparación')}><dl>
          <Linea t="Ubicaciones comprobadas" tono={v.cobertura.pendientes ? 'atencion' : undefined}>{v.cobertura.verificadas} de {v.cobertura.universo}</Linea><Linea t="Turnos abiertos" tono={!x || x.abiertos ? 'atencion' : undefined}>{x ? x.abiertos : 'Sin dato'}</Linea><Linea t="Documentos por aprobar" tono={!x || x.acciones ? 'atencion' : undefined}>{x ? x.acciones : 'Sin dato'}</Linea>
          <Linea t="Preparación" tono={falta || sin ? 'atencion' : undefined}>{falta} pendientes y {sin} por confirmar</Linea><Linea t="Conteo general">{v.abierto ? `Abierto, corte del ${fechaHoraBo(v.abierto)}` : 'Sin abrir'}</Linea></dl><p className="pg-nota">Esta pantalla no abre el conteo. Quien cuenta no debe verla.</p></Caja>
      </div>
    </>
  );
}
function Simulador({ v, kg }: { v: VistaInv; kg: Kg }) {
  const s = v.silos!, maquinas = s.maquinas.length ? s.maquinas : s.nominalHora ? [{ nombre: 'La línea', nominal: s.nominalHora }] : [], inicio = () => ({ horas: maquinas.map((_, i) => String(Math.round((s.curso?.equipos?.length === maquinas.length ? s.curso.equipos[i]!.horas : 0) * 100) / 100)), factor: s.factor === null ? '' : String(Math.round(s.factor * 1000) / 10), envasado: '0', sale: '0' });
  const [x, setX] = useState(inicio), num = (t: string) => (t.trim() === '' ? NaN : Number(t)), hs = x.horas.map(num), f = num(x.factor), e = num(x.envasado), sale = num(x.sale), bien = maquinas.length > 0 && hs.every((h) => h >= 0 && h <= 24) && f >= 0 && f <= 100 && e >= 0 && e <= s.contable && sale >= 0;
  const p = bien ? pendienteDe(hs.map((h, i) => ({ horas: h, nominal: maquinas[i]!.nominal })), f / 100, s.curso?.anotado ?? 0) : null, r = p && proyectado({ contable: s.contable, capacidad: s.contable + s.libre, entradas: p.pendiente, salidas: e }), entra = (maquinas.reduce((a, m) => a + m.nominal, 0) * f) / 100;
  const campo = (t: string, valor: string, poner: (y: string) => void, paso: string, max?: number) => <label key={t}>{t}<input type="number" inputMode="decimal" min="0" max={max} step={paso} value={valor} onChange={(q) => poner(q.target.value)} /></label>;
  return (
    <div className="rg-dos">
      <Caja id="simular" titulo="Probar un escenario" nota="Es una simulación: no cambia saldos ni parámetros y se borra al salir. Escriba solo horas que todavía no están en los libros.">
        <div className="rg-campos">{maquinas.map((m, i) => campo(`${m.nombre}, horas de marcha`, x.horas[i]!, (y) => setX({ ...x, horas: x.horas.map((h, k) => (k === i ? y : h)) }), '0.25', 24))}{campo('Factor, %', x.factor, (y) => setX({ ...x, factor: y }), '1', 100)}{campo('Envasado sin descontar, kg', x.envasado, (y) => setX({ ...x, envasado: y }), '50')}{campo('Envasado que sigue, kg por hora', x.sale, (y) => setX({ ...x, sale: y }), '50')}</div>
        <button type="button" className="boton secundario" onClick={() => setX(inicio())}>Restablecer</button>
      </Caja>
      <Caja id="proyeccion" titulo="Proyección de todos los silos, simulada"><div aria-live="polite">{!p || !r ? <p className="pg-vacio">{maquinas.length ? 'Revise los valores: hasta 24 horas, un factor de 0 a 100 y un envasado que no pase lo que hay en libros.' : 'Falta la capacidad de las máquinas en el catálogo.'}</p> : <>
        <p className="ri-grande">{r.margen < 0 ? 'Faltaría lugar para ' : 'Quedarían '}{kg(Math.abs(r.margen))}</p>
        <dl><Linea t="En libros">{kg(s.contable)}</Linea><Linea t="Entrada estimada sin anotar">+ {kg(p.pendiente)}</Linea>{!!s.curso?.anotado && <Linea t="Ya anotado por el turno, descontado">{kg(s.curso.anotado)}</Linea>}{p.sobra > 0 && <Linea t="El turno anotó más de lo que dan sus horas" tono="alerta">{kg(p.sobra)}</Linea>}<Linea t="Envasado sin descontar">− {kg(e)}</Linea><Linea t="Saldo proyectado">{kg(r.saldo)}</Linea><Linea t="Espacio en libros antes de esto">{kg(s.libre)}</Linea><Linea t="Ritmo supuesto">{kg(entra)} por hora</Linea><Linea t="Tiempo teórico hasta llenar">{textoAutonomia(autonomia(r.margen, entra, sale))}</Linea><Linea t="Hora de referencia">{fechaHoraBo(v.corte)}</Linea></dl><p className="ri-impreso">Simulación, no es una medición. Supuestos: {maquinas.map((m, i) => `${m.nombre} ${x.horas[i]} h`).join(', ')}; factor {x.factor} %; envasado sin descontar {x.envasado} kg; envasado que sigue {x.sale} kg por hora.</p></>}</div>
        {s.exceso > 0 && <p className="pg-nota"><span className="pg-rojo">Hay {kg(s.exceso)} por encima de la capacidad de algún silo, sin explicar. Mida antes de usar este resultado.</span></p>}
        <p className="pg-nota">No dice a qué silo descargar ni autoriza a llenar. La capacidad y el factor son del catálogo: nadie los midió.</p>
      </Caja>
    </div>
  );
}
function Silos({ v, kg, enlace }: Propio & { enlace: string }) {
  const s = v.silos; if (!s) return <p className="aviso-alerta" role="alert">No se pudieron leer los silos de harina: sin dato, no es cero.</p>;
  return (
    <>
      <Caja id="capacidad" titulo={`Harina, capacidad por silo${s.provisional ? ', provisional' : ''}`} ver={<Link className="pg-detalle" href={enlace}>Abrir Silos</Link>} nota={s.provisional ? 'Nadie comprobó la capacidad útil: se usa la del catálogo.' : undefined}>
        <ul className="ri-silos">{s.lista.map((x) => (
          <li key={x.codigo}><Ventana titulo={x.codigo} clase={`ri-silo${x.pct !== null && x.pct >= 99.95 ? ' lleno' : ''}`} etiqueta={`${x.codigo}: ${pct(x.pct)} ocupado en libros`} abrir={<><strong>{x.codigo}</strong><span className="rg-tanque" aria-hidden="true"><i className={x.pct !== null && x.pct >= 99.95 ? 'alerta' : x.pct !== null && x.pct >= 90 ? 'atencion' : ''} style={{ height: `${Math.min(100, x.pct ?? 0)}%` }} /></span><span>{pct(x.pct)}</span><small>{kg(x.kg)} en libros</small><small>{x.exceso > 0 ? `▲ ${kg(x.exceso)} de más` : `Espacio en libros ${kg(x.libre, 'sin base')}`}</small></>}>
            <dl><Linea t="En libros">{kg(x.kg)}</Linea><Linea t="Capacidad nominal">{kg(x.nominal, 'Sin cargar')}</Linea><Linea t="Capacidad útil comprobada">{kg(x.util, 'Sin comprobar')}</Linea><Linea t="Espacio teórico">{kg(x.libre, 'Sin base')}</Linea><Linea t="Espacio físico utilizable">{kg(x.utilizable, 'Sin base')}</Linea>{x.exceso > 0 && <Linea t="Sobre su capacidad" tono="alerta">{kg(x.exceso)}</Linea>}<Linea t="Nivel físico">{kg(x.fisico, 'Sin medición vigente')}</Linea><Linea t="Último control">{x.prueba}</Linea>{x.restringido > 0 && <Linea t="Sin liberar" tono="alerta">{kg(x.restringido)}</Linea>}{x.compatible && <Linea t="No suma espacio">{x.compatible}</Linea>}<Linea t="Qué hacer">{x.accion}</Linea></dl><Link className="boton secundario" href="/produccion/silos/existencias">Abrir silos</Link>
          </Ventana></li>
        ))}</ul>
        {s.exceso > 0 && <p className="aviso-alerta" role="alert">Los libros ponen {kg(s.exceso)} por encima de la capacidad de su silo. Mida antes de descargar: un exceso no pasa solo al silo de al lado.</p>}
        <dl><Linea t="Capacidad de referencia">{kg(s.nominal)}</Linea><Linea t="En libros">{kg(s.contable)}</Linea><Linea t="Espacio positivo, silo por silo">{kg(s.positivo)}</Linea><Linea t="Exceso sobre la capacidad de su silo" tono={s.exceso > 0 ? 'alerta' : undefined}>{kg(s.exceso)}</Linea><Linea t="Margen neto: espacio menos exceso">{kg(s.neto)}</Linea>{s.libre !== s.positivo && <Linea t="Espacio en silos que sirven para esta harina">{kg(s.libre)}</Linea>}<Linea t="Espacio físico utilizable" tono={s.utilizable === null ? 'atencion' : undefined}>{s.utilizable === null ? 'Sin base: falta un nivel vigente y la capacidad útil comprobada' : `${kg(s.utilizable)}${s.lista.some((x) => x.utilizable === null) ? ', solo de los silos comprobados' : ''}`}</Linea>
          <Linea t="Turno abierto" tono={s.sinBase ? 'atencion' : undefined}>{s.curso ? `${(s.curso.equipos ?? []).map((q) => `${es(q.horas, 1)} h`).join(' y ')} de marcha desde las ${fechaHoraBo(s.curso.desde).slice(11)}: unos ${kg(s.curso.kg)} sin anotar` : s.sinBase ? `Sin base. ${s.sinBase.motivo}` : 'Ninguno'}</Linea></dl>
      </Caja>
      <Simulador key={v.leido} v={v} kg={kg} />
    </>
  );
}
type Hipotesis = 'sin' | 'si' | 'no';
function Disponibilidad({ v, kg, enlace }: Propio & { enlace: string }) {
  const [h, setH] = useState<Hipotesis>('sin'), ve = v.ventas; if (!ve) return <p className="aviso-alerta" role="alert">No se pudieron leer las existencias o los pedidos: sin dato, no es cero.</p>;
  const t = ve.total, x = { demanda: ve.demanda, sacos: ve.cubierto, granel: ve.granel.asignado, pendiente: ve.pedidos.reduce((s, p) => s + p.espera, 0) }, b = brechas({ ...x, incompatible: h === 'no' ? t.condicionado : 0 }), fila = (e: Escenario) => (e.ventas ? `${kg(e.kg)} en ${n(e.ventas, 'venta', 'ventas')}` : 'Nada');
  return (
    <>
      <div className="rg-dos">
        <Caja id="recorrido" titulo="Del terminado a los sacos libres" ver={<Link className="pg-detalle" href={enlace}>Abrir Compromisos</Link>}><dl>
          <Linea t="Terminado en libros">{kg(v.terminado.total)}</Linea><Linea t="A granel: primero hay que envasarlo">− {kg(v.terminado.granel)}</Linea><Linea t="En sacos, pendiente o restringido">− {kg(t.restringido)}</Linea><Linea t="Con reserva formal">− {kg(t.reserva)}</Linea><Linea t="En sacos, liberado y sin reserva">{kg(t.sacos - t.restringido - t.reserva)}</Linea><Linea t="Asignado a pedidos definidos">− {kg(t.asignado)}</Linea><Linea t="Asignado a pedidos por validar" tono={t.condicionado > 0 ? 'atencion' : undefined}>{kg(t.condicionado)}</Linea><Linea t="Libre confirmado">{kg(t.libre.min)}</Linea>
          {t.carga > 0 && <Linea t="Cargado y sin salir, ya descontado">{kg(t.carga)}</Linea>}{t.enRiesgo > 0 && <Linea t="Reserva en riesgo" tono="alerta">{kg(t.enRiesgo)}</Linea>}</dl></Caja>
        <Caja id="hipotesis" titulo="Si los pedidos sin especificar aceptan ese producto" nota="Es una hipótesis: no cambia pedidos ni reservas. La especificación la confirma Comercial en el pedido.">
          <label className="ri-elegir">Compatibilidad<select value={h} onChange={(e) => setH(e.target.value as Hipotesis)}><option value="sin">Sin confirmar</option><option value="si">Les sirve</option><option value="no">No les sirve</option></select></label>
          <div aria-live="polite"><p className="ri-grande">{h === 'sin' ? rango(t.libre, kg) : kg(h === 'si' ? t.libre.min : t.libre.max)}</p><dl><Linea t="Libre para ventas nuevas">{h === 'sin' ? (t.condicionado > 0 ? 'No prometer hasta validar' : 'Confirmado') : 'Bajo esta hipótesis'}</Linea><Linea t="Falta producir o liberar">{kg(b.conLiberado)}</Linea><Linea t="Falta producir, si se libera lo pendiente">{kg(b.condicionado)}</Linea></dl></div></Caja>
      </div>
      <Caja id="productos" titulo="Por producto, en sacos"><Tabla titulo="Por producto, en sacos" vacio="No hay producto en sacos." cols={[{ t: 'Producto' }, { t: 'En libros', der: true }, { t: 'Restringido', der: true }, { t: 'Reserva formal', der: true }, { t: 'Asignado', der: true }, { t: 'Por validar', der: true }, { t: 'Libre', der: true }]} filas={ve.productos.map((p) => [p.producto, kg(p.sacos), kg(p.restringido), kg(p.reserva), kg(p.asignado), kg(p.condicionado), rango(p.libre, kg)])} /></Caja>
      <Caja id="clases" titulo="Por clase, en sacos" nota="Una clase no cubre a otra. Un pedido sin clase queda en su propia fila hasta que Comercial la defina."><Tabla titulo="Por clase, en sacos" vacio="Sin sacos ni pedidos." cols={[{ t: 'Producto' }, { t: 'Clase' }, { t: 'Liberado sin reserva', der: true }, { t: 'Reserva formal', der: true }, { t: 'Comprometido además', der: true }, { t: 'Restringido', der: true }, { t: 'Falta envasar', der: true }, { t: 'Espera dictamen', der: true }, { t: 'Falta producir', der: true }, { t: 'Primera entrega afectada' }]}
        filas={ve.clases.map((c) => [c.producto, c.clase === 'Sin clase definida' ? <Marca key="c" tono="atencion">{c.clase}</Marca> : c.clase, kg(c.sinAsignar), kg(c.reserva), kg(c.asignado), kg(c.restringido), kg(c.envasar), kg(c.espera), kg(c.producir), c.primera ? fechaBo(c.primera) : '—'])} /></Caja>
      <Caja id="horizontes" titulo="Demanda por fecha" nota="Acumulado: el de 30 días incluye al de 7 y lo vencido entra en todos. No se suman."><Tabla titulo="Demanda por fecha" cols={[{ t: 'Hasta' }, { t: 'Ventas', der: true }, { t: 'Por entregar', der: true }, { t: 'Falta producir o liberar', der: true }, { t: 'Falta producir, si se libera', der: true }, { t: 'Primera afectada' }, { t: 'Próxima afectada' }]} filas={ve.horizontes.map((q) => [`${q.dias} días`, q.ventas, kg(q.demanda), fila(q.conLiberado), fila(q.condicionado), q.conLiberado.primera ? `${fechaBo(q.conLiberado.primera)}${q.conLiberado.vencidas ? ', vencida' : ''}` : '—', q.conLiberado.proxima ? fechaBo(q.conLiberado.proxima) : '—'])} /></Caja>
      <Caja id="pedidos" titulo="Pedido por pedido" nota="La fecha es la carga planificada o, si no hay, la entrega acordada. El reparto lo hace el módulo de existencias: cada kilo va a una sola venta."><Tabla titulo="Pedido por pedido" vacio="Sin ventas abiertas." cols={[{ t: 'Entrega' }, { t: 'Venta' }, { t: 'Cliente' }, { t: 'Producto' }, { t: 'Por entregar', der: true }, { t: 'En sacos', der: true }, { t: 'Falta envasar', der: true }, { t: 'Espera dictamen', der: true }, { t: 'Falta producir', der: true }, { t: 'Especificación' }]}
        filas={ve.pedidos.map((p) => [p.vencida ? <Marca key="f" tono="alerta">{fechaBo(p.fecha)}, vencida</Marca> : fechaBo(p.fecha), p.enlace ? <Link key="v" href={p.enlace}>{p.venta}</Link> : p.venta, p.cliente ?? 'Sin dato', `${p.producto}${p.presentacion ? `, ${p.presentacion.toLowerCase()}` : ''}`, kg(p.demanda), `${kg(p.reserva + p.asignado)}${p.reserva ? `, ${kg(p.reserva)} con reserva` : ''}`, kg(p.envasar), kg(p.espera), kg(p.producir), p.porValidar.length ? <Marca key="e" tono="atencion">Falta {p.porValidar.join(' y ')}</Marca> : 'Definida'])} /></Caja>
    </>
  );
}
function Calidad({ v, kg, enlace }: Propio & { enlace: string }) {
  const c = v.calidad, usados = PRECEDENCIA.filter((p) => p !== 'liberado' && v.productos.some((m) => m.porEstado[p])), de = (p: Porcion) => v.productos.reduce((a, m) => a + (m.porEstado[p] ?? 0), 0), sinAnalisis = v.fichas.filter((f) => f.kg > 0 && f.hayAnalisis === false && f.restringido < f.kg);
  return (
    <>
      <Caja id="estados" titulo="Producto por estado, sin repetir kilos" ver={<Link className="pg-detalle" href={enlace}>Abrir Calidad</Link>} nota="Es el estado registrado, no una aptitud comprobada. Un kilo con dos causas aparece una vez, en «Múltiples restricciones», hasta que Calidad fije cuál va primero."><Tabla titulo="Producto por estado, sin repetir kilos" cols={[{ t: 'Producto' }, { t: 'Categoría' }, { t: 'Liberado', der: true }, { t: 'De eso, sin ningún análisis', der: true }, ...usados.map((p) => ({ t: PORCION[p], der: true })), { t: 'Pendiente o restringido', der: true }]} filas={[...v.productos.filter((m) => m.kg > 0).map((m) => [m.nombre, GRUPO[m.grupo], kg(m.porEstado.liberado ?? 0), m.sinAnalisis ? <Marca key="s" tono="atencion">{kg(m.sinAnalisis)}</Marca> : kg(m.sinAnalisis), ...usados.map((p) => kg(m.porEstado[p] ?? 0)), <strong key="r">{kg(m.restringido)}</strong>]), [<strong key="t">Total</strong>, '', kg(de('liberado')), kg(c.sinAnalisis), ...usados.map((p) => kg(de(p))), <strong key="r">{kg(c.total)}</strong>]]} /></Caja>
      <Caja id="lotes" titulo="Lotes que hay que separar"><Tabla titulo="Lotes que hay que separar" vacio="Ningún lote pendiente ni restringido en los registros." cols={[{ t: 'Lote' }, { t: 'Producto' }, { t: 'Dónde' }, { t: 'Kilos', der: true }, { t: 'Estado' }, { t: 'Alcance' }, { t: 'Análisis' }, { t: 'Última decisión' }]} filas={c.lotes.map((l) => { const f = v.fichas.find((x) => x.id === l.id), dc = f?.decision; return [<Lote key="l" id={l.id}>{l.codigo}</Lote>, l.producto, l.donde, kg(l.kg), <Marca key="e" tono={['En análisis', 'Sin análisis'].includes(l.estado) ? 'atencion' : 'alerta'}>{l.estado}{l.motivos.length ? `: ${l.motivos.join(', ').toLowerCase()}` : ''}</Marca>, l.amparo, l.analisis, dc ? `${fechaHoraBo(dc.en)}, ${dc.quien}` : 'Ninguna']; })} /></Caja>
      <Caja id="sin-analisis" titulo="Liberado sin ningún análisis propio" nota="El ERP permite usarlo. La vigencia y la cantidad que cubre un análisis no se guardan: «Sin dato».">{c.sinAnalisis === null ? <p className="pg-vacio">No se pudieron leer los análisis: sin dato, no es ninguno.</p> : <Tabla titulo="Liberado sin ningún análisis propio" vacio="Ninguno." cols={[{ t: 'Lote' }, { t: 'Producto' }, { t: 'Dónde' }, { t: 'Liberado', der: true }, { t: 'Última entrada' }, { t: 'Cantidad cubierta' }]} filas={sinAnalisis.map((f) => [<Lote key="l" id={f.id}>{f.codigo}</Lote>, f.producto, f.donde, kg(f.kg - f.restringido), f.ultimaEntrada ? fechaHoraBo(f.ultimaEntrada) : 'Sin dato', 'Sin dato'])} />}</Caja>
      <Caja id="bloqueos" titulo="Qué impide el ERP y qué solo avisa" nota="Que el sistema permita algo no es una autorización de Calidad. Desde aquí no se activa nada."><Tabla titulo="Qué impide el ERP y qué solo avisa" cols={[{ t: 'Situación' }, { t: 'Hoy' }, { t: 'Qué pasa' }]} filas={c.bloqueos.map((b) => [b.que, <Marca key="b" tono={b.tono}>{b.hoy}</Marca>, b.nota])} /></Caja>
      <Caja id="adiciones" titulo="Producto anotado después de liberar" nota="Se muestra el registro original y su anulación. Lo anulado no cuenta como producto de hoy.">{c.adiciones === null ? <p className="pg-vacio">No se pudieron leer: sin dato, no es ninguno.</p> : <Tabla titulo="Producto anotado después de liberar" vacio="Ninguno, entre los lotes con saldo." cols={[{ t: 'Lote' }, { t: 'Se anotó' }, { t: 'Kilos', der: true }, { t: 'Se anuló' }, { t: 'Vigente', der: true }, { t: 'Qué hacer' }]} filas={c.adiciones.map((a) => [v.fichas.some((f) => f.id === a.id) ? <Lote key="l" id={a.id}>{a.lote}</Lote> : a.lote, fechaHoraBo(a.en), kg(a.kg), a.anulada ? fechaHoraBo(a.anulada.en) : 'No', kg(a.vigente), a.que])} />}</Caja>
    </>
  );
}
function Corte({ v, kg, conteo, trazabilidad }: Propio & { conteo: string; trazabilidad: string }) {
  const x = v.pasos, c = v.cobertura, deVacio = v.posiciones.filter((p) => p.kg > 0 && p.evidencia === 'declarado').length, tono = { listo: 'bien', pendiente: 'alerta', 'sin-comprobar': 'atencion', 'no-aplica': 'bien' } as const;
  return (
    <>
      <p className="aviso-alerta">Vista de Gerencia: no abre conteos ni habilita ajustes. Quien cuenta trabaja con una hoja sin saldos y no debe ver esta pantalla.</p>
      <div className="rg-dos">
        <Caja id="pendientes" titulo="Turnos y cierres" nota="Un cierre del día aprueba todos sus turnos: cuenta como un solo documento.">{!x ? <p className="pg-vacio">No se pudieron leer: sin dato, no es ninguno.</p> : <dl><Linea t="Turnos abiertos" tono={x.abiertos ? 'atencion' : undefined}>{x.abiertos}</Linea><Linea t="Turnos cerrados sin aprobar">{x.turnos}{x.conCierre ? `, ${x.conCierre} con su cierre del día` : ''}</Linea><Linea t="Cierres del día sin aprobar">{x.cierres}</Linea><Linea t="Documentos por aprobar" tono={x.acciones ? 'atencion' : undefined}>{x.acciones}</Linea><Linea t="Cierres vencidos, 30 días" tono={x.vencidos ? 'alerta' : undefined}>{x.vencidos}</Linea><Linea t="Conteo general">{v.abierto ? `Abierto, corte del ${fechaHoraBo(v.abierto)}` : 'Sin abrir'}</Linea></dl>}</Caja>
        <Caja id="medicion" titulo="Cuánto se comprobó"><dl><Linea t="Ubicaciones con saldo">{c.universo}</Linea><Linea t="Con medición vigente" tono={c.pendientes ? 'atencion' : undefined}>{c.verificadas} de {c.universo}, {pct(c.pctUbicaciones)}</Linea><Linea t="Kilos cubiertos">{kg(c.cubierto)} de {kg(c.kg)}, {pct(c.pctKg)}</Linea><Linea t="Se declararon vacías y después recibieron producto">{deVacio}</Linea><Linea t="Sin saldo, por comprobar">{c.vacias}</Linea></dl></Caja>
      </div>
      <Caja id="checklist" titulo={v.previsto ? `Preparación del corte del ${fechaHoraBo(v.previsto)}` : 'Preparación del conteo general'} ver={<Link className="pg-detalle" href={conteo}>Abrir Conteo</Link>} nota="Lo que el ERP no puede ver queda «Pendiente de confirmar». Que no haya un aviso no prueba que esté hecho."><Tabla titulo="Preparación del corte" cols={[{ t: 'A quién le toca' }, { t: 'Comprobación' }, { t: 'Hoy' }, { t: 'Estado' }]} filas={v.checklist.map((q) => [q.quien, q.enlace ? <Link key="q" href={q.enlace}>{q.que}</Link> : q.que, q.hoy, <Marca key="e" tono={tono[q.estado]}>{PASO[q.estado]}</Marca>])} /></Caja>
      <Caja id="mediciones" titulo="Control de cada ubicación" nota={`Vale un conteo con fecha, método y responsable, de hasta ${v.vigencia} días y sin movimientos después. Declarar un silo vacío o estimar por horas no es medir.`}><Tabla titulo="Control de cada ubicación" cols={[{ t: 'Ubicación' }, { t: 'En libros', der: true }, { t: 'Físico vigente', der: true }, { t: 'Diferencia', der: true }, { t: 'Último control' }, { t: 'Responsable' }, { t: 'Método' }, { t: 'Movimientos después', der: true }, { t: 'Confianza' }, { t: 'Qué hacer' }]} filas={v.posiciones.map((p) => [p.codigo, kg(p.kg), p.enParte ? `${kg(p.fisico)}, en parte` : kg(p.fisico, 'Sin medición'), diferencia(p.diferencia, kg), <>{p.prueba}{p.motivo && <small className="ri-bajo">{p.motivo}</small>}</>, p.responsable ?? 'Sin dato', p.metodo ?? 'Sin dato', p.posteriores ?? 'Sin dato', p.verificada ? <Marca key="m" tono="bien">{EVIDENCIA[p.evidencia]}</Marca> : <Marca key="m" tono="atencion">{p.kg ? EVIDENCIA[p.evidencia] : 'Comprobar vacía'}</Marca>, p.accion])} /></Caja>
      <Caja id="confianza" titulo="Análisis y trazabilidad" ver={<Link className="pg-detalle" href={trazabilidad}>Abrir Trazabilidad</Link>}><Tabla titulo="Análisis y trazabilidad" cols={[{ t: 'Qué se comprobó' }, { t: 'Lotes', der: true }, { t: 'Qué quiere decir' }]} filas={v.respaldo.map((r) => [r.que, r.conformes === null || !r.de ? 'Sin base' : `${r.conformes} de ${r.de}`, r.nota])} /></Caja>
    </>
  );
}

export interface Enlaces { silos: string; calidad: string; compromisos: string; conteo: string; trazabilidad: string; pendientes: string }
export default function ResumenInv({ v: ahora, asuntos: deAhora, inicial, enlaces, planta, children }: { v: VistaInv; asuntos: AsuntoInv[]; inicial: DetalleInv; enlaces: Enlaces; planta: string; children: ReactNode }) {
  const [fijo, setFijo] = useState<{ v: VistaInv; asuntos: AsuntoInv[] } | null>(null), [t, setT] = useState(false), [d, setD] = useState<DetalleInv>(inicial), [foco, setFoco] = useState<Foco & { vez: number }>({ vez: 0 }), [lote, setLote] = useState<string | null>(null), [aviso, setAviso] = useState(''), empresa = useEmpresa().nombre_corto, { refresh } = useRouter(), v = fijo?.v ?? ahora, asuntos = fijo?.asuntos ?? deAhora, kg = formato(t), { vigencia, comprobar, reciente } = useVigencia(ahora.leido), retirado = vigencia === 'no';
  // Sin permiso se borra también lo congelado y se vuelve a pedir la página: el servidor responde lo que hoy le corresponde ver.
  useEffect(() => { if (retirado) { setFijo(null); setLote(null); refresh(); } }, [retirado, refresh]);
  // Una impresión nueva exige haber preguntado hace poco. Si no, sale una hoja sin saldos.
  useEffect(() => { const antes = () => document.documentElement.toggleAttribute('data-ri-no-imprimir', !reciente()), despues = () => document.documentElement.removeAttribute('data-ri-no-imprimir'); window.addEventListener('beforeprint', antes); window.addEventListener('afterprint', despues); return () => { despues(); window.removeEventListener('beforeprint', antes); window.removeEventListener('afterprint', despues); }; }, [reciente]);
  if (vigencia !== 'si') return <section className="aviso-alerta ri-retirado" role="alert"><strong>{retirado ? 'Los saldos se retiraron de esta pantalla' : vigencia === 'comprobando' ? 'Comprobando su acceso' : 'No se pudo comprobar su acceso'}</strong><p>{retirado ? 'Cambió su permiso o hay un conteo a ciegas abierto. Lo que tenía congelado también se borró.' : vigencia === 'comprobando' ? 'La página estaba guardada: se pregunta al servidor antes de mostrar saldos.' : 'El servidor lleva cinco minutos sin responder. Los saldos vuelven cuando conteste.'}</p><button type="button" className="boton secundario" onClick={() => { void comprobar(); refresh(); }}>Volver a intentar</button></section>;
  const elegir = (x: DetalleInv, f?: Foco) => { setFoco((y) => ({ ...f, vez: y.vez + 1 })); setD(x); }, ir = (x: DetalleInv, f?: Foco) => { elegir(x, f); document.getElementById('ri-detalles')?.scrollIntoView({ block: 'start' }); document.getElementById(`ri-ir-${x}`)?.focus({ preventScroll: true }); }, p: Propio = { v, kg, t, ir }, nombre = DETALLES_INV.find((x) => x.id === d)!.texto, imprimir = async () => { setAviso(''); if (await comprobar()) window.print(); else setAviso('No se imprimió: el servidor no confirmó su acceso.'); };
  return (
    <AbrirLote value={setLote}><div className="ri">
      <div className="ri-estado">
        <p><span className={`ri-modo${fijo ? ' fijo' : ''}`}>{fijo ? 'Consulta congelada' : 'Ahora'}</span> <strong>Libros al {fechaHoraBo(v.corte)}</strong>, hora de Bolivia. {v.pendientes.length ? <span className="pg-rojo">Fuentes sin leer: {v.pendientes.join(', ')}.</span> : 'Todas las fuentes leídas.'}{v.desfase > 60 && <span className="pg-rojo"> Las fuentes se leyeron con {es(v.desfase / 60, 0)} min de diferencia.</span>}</p>
        <div className="ri-botones"><div className="ri-unidad" role="group" aria-label="Unidad"><button type="button" aria-pressed={!t} onClick={() => setT(false)}>kg</button><button type="button" aria-pressed={t} onClick={() => setT(true)}>t</button></div><button type="button" className="boton secundario" aria-pressed={!!fijo} onClick={() => setFijo(fijo ? null : { v: ahora, asuntos: deAhora })}>{fijo ? 'Volver a ahora' : 'Congelar esta consulta'}</button><button type="button" className="boton secundario" onClick={imprimir}>Imprimir</button></div>
      </div>
      {aviso && <p className="aviso-alerta" role="alert">{aviso}</p>}
      {fijo && <p className="pg-nota" role="status">Las seis vistas conservan lo que se leyó a esa hora, solo en esta pantalla. No es el corte del inventario oficial, no abre un conteo ni lo cierra.</p>}
      <p className="ri-impreso">{empresa}, planta {planta}. Inventarios y Calidad, {nombre}. {fijo ? 'Consulta congelada de' : 'Consulta de'} los libros al {fechaHoraBo(v.corte)}, hora de Bolivia, en {t ? 'toneladas' : 'kilos'}. {v.pendientes.length ? `Fuentes sin leer: ${v.pendientes.join(', ')}. ` : ''}Es lo que dicen los libros: no reemplaza un conteo. Uso de Gerencia.</p>
      <div className="ri-guia"><div className="pc-accesos ri-detalles" id="ri-detalles" role="group" aria-label="Detalle del Resumen">{DETALLES_INV.map((x) => <button key={x.id} id={`ri-ir-${x.id}`} type="button" aria-pressed={d === x.id} onClick={() => elegir(x.id)}>{x.texto}</button>)}</div>{!fijo && <Actualizacion leido={v.leido} corte={fechaHoraBo(v.leido).slice(11)} />}</div>
      <label className="ri-elegir ri-seccion">Sección<select value={d} onChange={(e) => elegir(e.target.value as DetalleInv)}>{DETALLES_INV.map((x) => <option key={x.id} value={x.id}>{x.texto}</option>)}</select></label>
      {d === 'resumen' ? <General {...p} asuntos={asuntos} bandeja={enlaces.pendientes} /> : d === 'composicion' ? <Composicion key={foco.vez} {...p} foco={foco} extra={fijo ? null : children} /> : d === 'silos' ? <Silos {...p} enlace={enlaces.silos} /> : d === 'disponibilidad' ? <Disponibilidad {...p} enlace={enlaces.compromisos} /> : d === 'calidad' ? <Calidad {...p} enlace={enlaces.calidad} /> : <Corte {...p} conteo={enlaces.conteo} trazabilidad={enlaces.trazabilidad} />}
      <p className="pg-nota ri-historia">No se puede consultar una fecha pasada: el ERP no guarda en qué ubicación ni en qué estado de Calidad estaba cada lote ese día.</p>
      <Ficha f={v.fichas.find((x) => x.id === lote) ?? null} kg={kg} planta={planta} cerrar={() => setLote(null)} />
    </div></AbrirLote>
  );
}
