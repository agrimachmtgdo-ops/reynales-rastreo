'use client';
import { useEffect, useState, useTransition } from 'react';
import { COMPONENTES_COSTO, sumarCosto, usdT, type ComponenteCosto } from '@/lib/costoCierre';
import { cargarCosto, leerDatosMes, type DatosMes } from './acciones';

type Opcion = { id: string; nombre: string };
export interface ValoresIniciales {
  producto: string;
  lugar: string;
  mes: string;
  componentes: Partial<Record<ComponenteCosto, number>>;
  toneladas: number | null;
  tipo_cambio: number | null;
  nota: string;
}

const leer = (v: string) => {
  const t = v.trim().replace(/\s/g, '');
  const n = Number(t.includes(',') ? t.replace(/\./g, '').replace(',', '.') : t);
  return Number.isFinite(n) && n >= 0 ? n : 0;
};
const kg = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
const t3 = (n: number) => (n / 1000).toLocaleString('es-BO', { maximumFractionDigits: 1 });

/**
 * Carga del costo de cierre de un mes (Administración Financiera): seis componentes en USD/t y, al lado, los datos del
 * mes que ya tiene el sistema (cortes quincenales y turnos aprobados). Los datos que faltan se avisan, no bloquean.
 */
export default function FormularioCostoCierre({ productos, plantas, inicial }: { productos: Opcion[]; plantas: Opcion[]; inicial: ValoresIniciales }) {
  const [producto, setProducto] = useState(inicial.producto);
  const [lugar, setLugar] = useState(inicial.lugar);
  const [mes, setMes] = useState(inicial.mes);
  const [valores, setValores] = useState<Record<string, string>>(() =>
    Object.fromEntries(COMPONENTES_COSTO.map(([k]) => [k, inicial.componentes[k] != null ? String(inicial.componentes[k]).replace('.', ',') : ''])));
  const [toneladas, setToneladas] = useState(inicial.toneladas != null ? String(inicial.toneladas).replace('.', ',') : '');
  const [datos, setDatos] = useState<DatosMes | null>(null);
  const [errorDatos, setErrorDatos] = useState<string | null>(null);
  const [mensaje, setMensaje] = useState<{ ok: boolean; texto: string } | null>(null);
  const [pendiente, iniciar] = useTransition();
  const [leyendo, iniciarLectura] = useTransition();

  useEffect(() => {
    if (!producto || !lugar || !mes) { setDatos(null); return; }
    iniciarLectura(async () => {
      const r = await leerDatosMes(producto, lugar, mes);
      if (r.ok) { setDatos(r.datos); setErrorDatos(null); } else { setDatos(null); setErrorDatos(r.mensaje); }
    });
  }, [producto, lugar, mes]);

  const total = sumarCosto(Object.fromEntries(COMPONENTES_COSTO.map(([k]) => [k, leer(valores[k] ?? '')])));
  const sugeridas = datos ? (datos.cortesKg != null ? datos.cortesKg : datos.envasadoKg) : null;
  const avisos: string[] = [];
  if (datos) {
    if (datos.lineas.length === 0) avisos.push('El producto no tiene línea de planta: no hay turnos ni cortes que mostrar.');
    if (datos.lineas.some((l) => l.registro_produccion === 'estimado') && datos.cortes === 0) avisos.push('Sin cortes quincenales aprobados en el mes: las toneladas reales aún no están.');
    if (datos.turnos === 0) avisos.push('Sin turnos aprobados en el mes.');
    if (datos.turnos > 0 && datos.kwh == null) avisos.push(datos.medidores === 0 ? 'Sin medidor de energía en la línea: no hay kWh del mes.' : 'Faltan lecturas de energía en algunos turnos: los kWh no están completos.');
  }

  const enviar = (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    const f = new FormData(e.currentTarget);
    iniciar(async () => {
      try {
        const r = await cargarCosto(null, f);
        setMensaje({ ok: r.ok, texto: r.mensaje });
      } catch {
        setMensaje({ ok: false, texto: 'No se pudo guardar. Revise la conexión e intente de nuevo.' });
      }
    });
  };

  return (
    <form className="costo-cierre-form" onSubmit={enviar}>
      <div className="costo-cierre-columnas">
        <div>
          <div className="rejilla rejilla-costo-cabecera">
            <label>Producto
              <select name="producto" value={producto} onChange={(e) => setProducto(e.target.value)} required>
                <option value="">Elija…</option>
                {productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
              </select>
            </label>
            <label>Planta
              <select name="lugar" value={lugar} onChange={(e) => setLugar(e.target.value)} required>
                <option value="">Elija…</option>
                {plantas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
              </select>
            </label>
            <label>Mes
              <input type="month" name="mes" value={mes} onChange={(e) => setMes(e.target.value)} required />
            </label>
          </div>
          <fieldset className="costo-componentes">
            <legend>Costo por tonelada (USD/t)</legend>
            {COMPONENTES_COSTO.map(([k, nombre]) => (
              <label key={k}>{nombre}
                <input name={k} inputMode="decimal" value={valores[k] ?? ''} placeholder="0"
                  onChange={(e) => setValores((v) => ({ ...v, [k]: e.target.value }))} />
              </label>
            ))}
            <p className="costo-total" role="status">Costo de cierre: <strong>{usdT(total)}</strong> por tonelada</p>
          </fieldset>
          <div className="rejilla rejilla-costo-cabecera">
            <label>Toneladas del mes
              <input name="toneladas" inputMode="decimal" value={toneladas} onChange={(e) => setToneladas(e.target.value)} placeholder={sugeridas != null ? t3(sugeridas) : 'Ej. 1.200'} />
              {sugeridas != null && sugeridas > 0 && (
                <button type="button" className="enlace-boton" onClick={() => setToneladas(t3(sugeridas))}>Usar {t3(sugeridas)} t ({datos?.cortesKg != null ? 'cortes' : 'envasado de turnos'})</button>
              )}
            </label>
            <label>Tipo de cambio usado (Bs por USD)
              <input name="tipo_cambio" inputMode="decimal" defaultValue={inicial.tipo_cambio != null ? String(inicial.tipo_cambio).replace('.', ',') : ''} placeholder="Ej. 6,96" />
            </label>
          </div>
          <label>Nota
            <textarea name="nota" maxLength={300} rows={2} defaultValue={inicial.nota} placeholder="Ej. Energía con factura de CRE; depreciación del mes según contabilidad" />
          </label>
        </div>

        <aside className="costo-datos-mes" aria-live="polite">
          <h3>Datos del mes en el sistema</h3>
          {leyendo && <p className="ayuda">Leyendo…</p>}
          {errorDatos && <p className="mensaje-error">{errorDatos}</p>}
          {!leyendo && datos && (
            <>
              <dl className="ficha-datos">
                <dt>Toneladas (cortes quincenales aprobados)</dt><dd>{datos.cortesKg != null ? `${t3(datos.cortesKg)} t · ${datos.cortes} ${datos.cortes === 1 ? 'corte' : 'cortes'}` : '—'}</dd>
                <dt>Turnos aprobados</dt><dd>{datos.turnos}</dd>
                <dt>Envasado en turnos</dt><dd>{kg(datos.envasadoKg)}</dd>
                <dt>Consumido</dt><dd>{kg(datos.consumoKg)}</dd>
                <dt>Mermas</dt><dd>{kg(datos.mermaKg)}</dd>
                <dt>Horas efectivas</dt><dd>{datos.horasEfectivas.toLocaleString('es-BO')} h</dd>
                <dt>Energía</dt><dd>{datos.kwh != null ? `${Math.round(datos.kwh).toLocaleString('es-BO')} kWh` : '—'}</dd>
              </dl>
              {datos.lineas.length > 0 && <p className="ayuda">Líneas: {datos.lineas.map((l) => `${l.nombre}${l.registro_produccion === 'estimado' ? ' (estimada por horas)' : ''}`).join(', ')}.</p>}
              {avisos.map((a) => <p key={a} className="aviso-suave">{a}</p>)}
            </>
          )}
          {!producto || !lugar ? <p className="ayuda">Elija producto, planta y mes para ver los datos.</p> : null}
        </aside>
      </div>
      <div className="botones">
        <button type="submit" className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar costo'}</button>
      </div>
      {mensaje && <p className={mensaje.ok ? 'mensaje-ok' : 'mensaje-error'} role={mensaje.ok ? 'status' : 'alert'}>{mensaje.texto}</p>}
    </form>
  );
}
