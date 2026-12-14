import { Fragment } from 'react';

/** Una cifra, una fila o un texto del parte, ya con su formato. */
export interface CifraParte { etiqueta: string; valor: string; detalle: string; clase?: string }
export interface SeccionParte { titulo: string; total: string; clase?: string; filas: { clave: string; texto: string; kg: string }[]; vacio?: string }
export interface EquipoParte { id: string; nombre: string; horas: string; horasRojo: boolean; paradas: string; kg: string; kwh: string }

export interface DatosParte {
  /** Datos de la empresa (tabla empresa), no fijos en el código. */
  empresa: { nombre: string; logo: string | null };
  estado: { texto: string; clase: string };
  linea: string; fechaCorta: string; fechaLarga: string; turno: string; horario: string; jefe: string;
  cifras: CifraParte[];
  /** null = la línea se balancea en el Cierre del día. */
  balance: { sello: { texto: string; clase: string } | null; partes: CifraParte[]; diferencia: CifraParte; nota: string } | null;
  secciones: SeccionParte[];
  diferencia: { formula: string; valor: string };
  equipos: EquipoParte[];
  oee: { oee: string; disponibilidad: string; desempeno: string; calidad: string } | null;
  observaciones: { etiqueta: string; texto: string; clase?: string }[];
  firmas: { titulo: string; nombre: string; detalle: string }[];
  pie: string;
}

/**
 * Parte de turno impreso (diseño Subframe «Parte del turno - impresión A4 (hoja 1)», 14-dic-2026). Solo aparece al
 * imprimir (revision.css): una hoja A4 con resultado, balance, entradas y salidas, extrusoras y OEE, avisos y firmas.
 */
export default function ParteImpreso({ d }: { d: DatosParte }) {
  const conLado = d.equipos.length > 0 || !!d.oee;
  return (
    <div className="pti-hoja" aria-hidden="true">
      <header className="pti-cabeza">
        <div className="pti-marca">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          {d.empresa.logo && <img src={d.empresa.logo} alt="" />}
          <div><small>{d.empresa.nombre} · Planta</small><strong>Parte de turno de producción</strong></div>
        </div>
        <div className="pti-estado"><span className={`pti-sello ${d.estado.clase}`}>{d.estado.texto}</span><small>{d.linea} · {d.fechaCorta} · {d.turno}</small></div>
      </header>
      <div className="pti-franja">
        <div><small>Línea</small><strong>{d.linea}</strong></div>
        <div><small>Fecha</small><strong>{d.fechaLarga}</strong></div>
        <div><small>Turno y horario</small><strong>{d.turno} · {d.horario}</strong></div>
        <div><small>Jefe de turno</small><strong>{d.jefe}</strong></div>
      </div>

      <section className="pti-seccion">
        <h2>1. Resultado del turno</h2>
        <div className="pti-cifras">
          {d.cifras.map((c) => <div key={c.etiqueta}><small>{c.etiqueta}</small><strong className={c.clase}>{c.valor}</strong><span>{c.detalle}</span></div>)}
        </div>
      </section>

      <section className="pti-seccion">
        <div className="pti-titulo"><h2>2. Balance del turno (kg)</h2>
          {d.balance?.sello && <span className={`pti-sello ${d.balance.sello.clase}`}>{d.balance.sello.texto}</span>}</div>
        {!d.balance ? <p className="pti-nota">En esta línea el balance es el del Cierre del día.</p> : (<>
          <div className="pti-ecuacion">
            {d.balance.partes.map((c, i) => (
              <Fragment key={c.etiqueta}>
                {i > 0 && <b>{i === 1 ? '=' : '+'}</b>}
                <div><small>{c.etiqueta}</small><strong>{c.valor}</strong><span>{c.detalle}</span></div>
              </Fragment>
            ))}
            <b>+</b>
            <div className={`pti-dif ${d.balance.diferencia.clase ?? ''}`}><small>{d.balance.diferencia.etiqueta}</small><strong>{d.balance.diferencia.valor}</strong><span>{d.balance.diferencia.detalle}</span></div>
          </div>
          <p className="pti-nota">{d.balance.nota}</p>
        </>)}
      </section>

      <div className={`pti-dos${conLado ? '' : ' sin-lado'}`}>
        <section className="pti-seccion">
          <h2>3. Qué entró y qué salió (kg)</h2>
          <div className="pti-tabla">
            {d.secciones.map((sec) => (
              <Fragment key={sec.titulo}>
                <div className={`pti-grupo ${sec.clase ?? ''}`}><span>{sec.titulo}</span><span>{sec.total}</span></div>
                {sec.filas.map((f) => <div key={f.clave} className="pti-fila"><span>{f.texto}</span><span>{f.kg}</span></div>)}
                {sec.filas.length === 0 && <div className="pti-fila pti-vacio"><span>{sec.vacio ?? 'Nada registrado'}</span></div>}
              </Fragment>
            ))}
            <div className="pti-total"><span>{d.diferencia.formula}</span><span>{d.diferencia.valor}</span></div>
          </div>
        </section>
        {conLado && (
          <section className="pti-seccion">
            <h2>4. {d.equipos.length > 0 ? 'Extrusoras y OEE' : 'OEE del turno'}</h2>
            {d.equipos.length > 0 && (
              <div className="pti-tabla pti-equipos">
                <div className="pti-cab"><span>Equipo</span><span>Horas</span><span>Paradas</span><span>kg</span><span>kWh</span></div>
                {d.equipos.map((x) => (
                  <div key={x.id} className="pti-fila">
                    <span><strong>{x.nombre}</strong></span><span className={x.horasRojo ? 'rojo' : undefined}>{x.horas}</span>
                    <span>{x.paradas}</span><span>{x.kg}</span><span>{x.kwh}</span>
                  </div>
                ))}
              </div>
            )}
            {d.oee && (
              <div className="pti-oee">
                <div><small>OEE</small><strong>{d.oee.oee}</strong></div>
                <div><small>Disp.</small><strong>{d.oee.disponibilidad}</strong></div>
                <div><small>Desemp.</small><strong>{d.oee.desempeno}</strong></div>
                <div><small>Calidad</small><strong>{d.oee.calidad}</strong></div>
              </div>
            )}
          </section>
        )}
      </div>

      <section className="pti-seccion">
        <h2>5. Avisos, novedades y aprobación</h2>
        <div className="pti-tabla">
          {d.observaciones.map((o, i) => <div key={i} className="pti-obs"><small className={o.clase}>{o.etiqueta}</small><span>{o.texto}</span></div>)}
        </div>
      </section>

      <section className="pti-seccion">
        <h2>6. Firmas</h2>
        <div className="pti-firmas">
          {d.firmas.map((f) => (
            <div key={f.titulo}><small>{f.titulo}</small><strong>{f.nombre}</strong><span>{f.detalle}</span><i aria-hidden="true" /><span>Firma</span></div>
          ))}
        </div>
      </section>

      <footer className="pti-pie"><span>{d.pie}</span><span>Turno {d.turno} · {d.fechaCorta}</span></footer>
    </div>
  );
}
