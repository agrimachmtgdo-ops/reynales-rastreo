'use client';
import Link from 'next/link';
import { useRef, useState, type ReactNode } from 'react';
import { llenado, textoCurso, textoLlenado, textoRitmo, type Capacidad } from '@/lib/panel/capacidad';
import { cifra } from '@/lib/panel/modelo';

export function Ventana({ titulo, abrir, clase, etiqueta, children }: { titulo: string; abrir: ReactNode; clase: string; etiqueta?: string; children: ReactNode }) {
  const d = useRef<HTMLDialogElement>(null);
  return (
    <>
      <button type="button" className={clase} aria-label={etiqueta} aria-haspopup="dialog" onClick={() => d.current?.showModal()}>{abrir}</button>
      <dialog ref={d} className="rg-ventana" aria-label={titulo} onClick={(e) => { if (e.target === d.current) d.current?.close(); }}>
        <header><h3>{titulo}</h3><button type="button" className="boton secundario" onClick={() => d.current?.close()}>Cerrar</button></header>
        {children}
      </dialog>
    </>
  );
}
const Renglon = ({ t, children }: { t: string; children: ReactNode }) => <div className="rg-renglon"><dt>{t}</dt><dd>{children}</dd></div>;

/** Cuánto falta para llenar los silos si entra y sale tanta harina. Solo calcula en la pantalla: no guarda ni manda nada a planta. */
function Simulacion({ libre, estimado, ritmo, nominal }: { libre: number; estimado: boolean; ritmo: number; nominal: number | null }) {
  const [entra, setEntra] = useState(String(ritmo)), [sale, setSale] = useState('0'), n = (t: string) => (t.trim() === '' ? NaN : Number(t));
  return (
    <>
      <div className="rg-campos">
        <label>Producción, kg por hora<input type="number" inputMode="numeric" min="0" step="50" value={entra} onChange={(e) => setEntra(e.target.value)} /></label>
        <label>Envasado, kg por hora<input type="number" inputMode="numeric" min="0" step="50" value={sale} onChange={(e) => setSale(e.target.value)} /></label>
      </div>
      <p className="rg-grande" aria-live="polite">{textoLlenado(llenado(libre, n(entra), n(sale)))}</p>
      <p className="pg-nota">Empieza en {cifra(ritmo, 'kg')} por hora, {textoRitmo(ritmo, nominal)}: el ritmo con que el ERP estima cada turno. No es una medición.</p>
      <p className="pg-nota">Es una suposición con {cifra(libre, 'kg')} de espacio {estimado ? 'proyectado: ya descuenta lo que se estima que hizo el turno abierto' : 'en libros'}. No confirma a qué silo se puede descargar ni autoriza a llenar.</p>
    </>
  );
}

export default function CapacidadHarina({ c, ingrediente, destino = '/inicio?vista=inventario', sinBase }: { c: Capacidad; ingrediente: string; destino?: string; /** Por qué el turno abierto no se puede estimar. */ sinBase?: string }) {
  const horas = c.ritmo ? textoLlenado(llenado(c.proyectado, c.ritmo, 0)) : null, provisional = c.silos.some((x) => x.provisional);
  return (
    <section className="rg-oscuro" aria-labelledby="rg-capacidad">
      <header><h2 id="rg-capacidad">Capacidad de harina</h2><span className="rg-sello">{c.sinMedir === c.silos.length ? 'Sin conteo físico' : c.sinMedir ? `${c.sinMedir} de ${c.silos.length} sin medir` : 'Calculado de libros'}</span></header>
      <div className="rg-libre">
        <p><strong className="rg-grande">{cifra(c.proyectado, 'kg')}</strong><span>{c.curso?.kg ? `de espacio proyectado; en libros, ${cifra(c.libre, 'kg')}` : 'de espacio teórico'}</span></p>
        {c.ritmo && <Ventana titulo="Simular el tiempo que queda" clase="rg-boton-oscuro" etiqueta={`${horas} hasta llenar. Cambiar los supuestos`} abrir={<><strong>{/\d/.test(horas!) ? `≈ ${horas}` : horas}</strong><span>Cambiar supuestos</span></>}><Simulacion libre={c.proyectado} estimado={!!c.curso?.kg} ritmo={c.ritmo} nominal={c.nominal} /></Ventana>}
      </div>
      <ul className="rg-silos">{c.silos.map((x) => (
        <li key={x.codigo}>
          <Ventana titulo={/silo/i.test(x.codigo) ? x.codigo : `Silo ${x.codigo}`} clase="rg-boton-oscuro rg-silo" etiqueta={`Silo ${x.codigo}: ${x.pct === null ? 'sin dato de ocupación' : `${cifra(x.pct, '%')} ocupado en libros`}`}
            abrir={<><span className="rg-codigo">{x.codigo}</span><span className="rg-tanque" aria-hidden="true"><i className={x.tono} style={{ height: `${Math.min(100, x.pct ?? 0)}%` }} /></span><strong>{x.pct === null ? 'Sin dato' : cifra(x.pct, '%')}</strong><span className="rg-kg">{x.kg === null ? '—' : cifra(x.kg, 'kg')}</span></>}>
            <dl>
              <Renglon t="En libros">{x.kg === null ? 'Sin información' : cifra(x.kg, 'kg')}</Renglon>
              <Renglon t="Capacidad">{x.capacidad ? `${cifra(x.capacidad, 'kg')}, ${x.provisional ? 'provisional' : 'comprobada'}` : 'Sin cargar'}</Renglon>
              <Renglon t="Espacio en libros">{cifra(x.libre, 'kg')}</Renglon>
              {x.exceso > 0 && <Renglon t="Sobre su capacidad">{cifra(x.exceso, 'kg')}. No se descuenta de otro silo</Renglon>}
              <Renglon t="Última medición">{x.medicion}</Renglon>
              {x.excluido && <Renglon t="No se cuenta">{x.excluido}</Renglon>}
            </dl>
            <p className="pg-nota">El saldo sale de los registros. Verifíquelo en planta antes de llenar.</p>
            <Link className="boton secundario" href="/produccion/silos/existencias">Abrir silos</Link>
          </Ventana>
        </li>
      ))}</ul>
      {!!c.curso?.kg && <p className="rg-curso">{textoCurso(c.curso)}{c.curso.kg > c.libre ? ` En libros, ${cifra(c.curso.kg - c.libre, 'kg')} no tendrían lugar: verifique en planta dónde está descargando.` : ''}</p>}
      {sinBase && <p className="rg-curso">El turno abierto no se estima, sin base: {sinBase.charAt(0).toLowerCase()}{sinBase.slice(1)}. Este espacio no descuenta lo que ya haya hecho.</p>}
      {c.exceso > 0 && <p className="rg-alerta">{cifra(c.exceso, 'kg')} pasan la capacidad de su silo: están en alguna parte y no se restan del espacio.</p>}
      <p className="rg-pie">{cifra(c.registrada, 'kg')} de {cifra(c.capacidad, 'kg')} en libros.{c.ritmo ? ` Supuesto: entran ${cifra(c.ritmo, 'kg')} por hora, ${textoRitmo(c.ritmo, c.nominal)}, sin envasar.` : ' Falta la capacidad de la línea para calcular horas.'}{provisional ? ' Capacidad provisional.' : ''} <Link href={destino}>{ingrediente}</Link></p>
    </section>
  );
}
