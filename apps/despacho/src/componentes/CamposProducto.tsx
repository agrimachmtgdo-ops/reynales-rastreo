import { Req } from './Obligatorio';

/** Presentaciones habituales de Reynales; «Otra» permite escribir una distinta. */
export const PRESENTACIONES = ['Sacos de 50 kg', 'Sacos de 40 kg', 'Big bag de 1.200 kg', 'Granel'];
/** Valor del botón «Otra»: la acción toma entonces el texto de presentacion_otra. */
export const OTRA = '__otra';

type Fila = Record<string, unknown> & { id: string };
const v = (f: Fila | undefined, k: string) => (f?.[k] == null ? undefined : String(f[k]));

/** Campos del producto en dos secciones (Identificación; Presentación y aduana). Sirve para agregar y editar. */
export default function CamposProducto({ f }: { f?: Fila }) {
  const pres = v(f, 'presentacion');
  const otra = pres && !PRESENTACIONES.includes(pres) ? pres : undefined;
  const sufijo = f ? `-${f.id}` : '';
  return (
    <>
      <fieldset className="seccion-form" aria-labelledby={`sec-ident${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-ident${sufijo}`}>Identificación</legend>
          <p>Cómo aparece el producto en pedidos, misiones y reportes.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-2">
          <label><span className="etiqueta-campo">Nombre <Req /></span>
            <input name="nombre" required maxLength={120} placeholder="Ej. Harina Integral 50 kg" defaultValue={v(f, 'nombre')} aria-describedby={`ayuda-nombre${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-nombre${sufijo}`}>Si el producto se vende en varias presentaciones, registre una por cada una con su propio nombre.</span>
          </label>
          <label><span className="etiqueta-campo">Código interno</span>
            <input name="codigo" maxLength={30} placeholder="Ej. HI-50" autoComplete="off" defaultValue={v(f, 'codigo')} aria-describedby={`ayuda-codigo${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-codigo${sufijo}`}>Opcional: el código de la planta o de ventas. También sirve para importar pedidos desde Excel.</span>
          </label>
        </div>
      </fieldset>
      <fieldset className="seccion-form" aria-labelledby={`sec-pres${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-pres${sufijo}`}>Presentación y aduana</legend>
          <p>Cómo se despacha y con qué partida se declara al exportar.</p>
        </div>
        <div className="seccion-campos">
          <div className="grupo-pastillas" role="radiogroup" aria-labelledby={`et-pres${sufijo}`}>
            <span className="etiqueta-campo" id={`et-pres${sufijo}`}>Presentación</span>
            <div className="pastillas">
              {PRESENTACIONES.map((p) => (
                <label key={p} className="pastilla">
                  <input type="radio" name="presentacion" value={p} defaultChecked={pres === p} /><span>{p}</span>
                </label>
              ))}
              <label className="pastilla">
                <input type="radio" name="presentacion" value={OTRA} defaultChecked={!!otra} /><span>Otra</span>
              </label>
            </div>
            <input name="presentacion_otra" className="campo-otra" maxLength={60} aria-label="Otra presentación"
              placeholder="Otra presentación (ej. Sacos de 25 kg)" defaultValue={otra} />
          </div>
          <label className="campo-partida"><span className="etiqueta-campo">Partida arancelaria (NANDINA)</span>
            <input name="partida_arancelaria" inputMode="decimal" maxLength={14} placeholder="Ej. 1101.00.00" pattern="[0-9.]{4,14}" defaultValue={v(f, 'partida_arancelaria')} aria-describedby={`ayuda-partida${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-partida${sufijo}`}>Opcional: solo números y puntos. Se usa en el DEX y en la factura de exportación.</span>
          </label>
        </div>
      </fieldset>
      <fieldset className="seccion-form" aria-labelledby={`sec-lotes${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-lotes${sufijo}`}>Lotes e inventario</legend>
          <p>Para el vencimiento de cada lote y el número de lote sugerido.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-2">
          <label><span className="etiqueta-campo">Vida útil (días)</span>
            <input name="vida_util_dias" type="number" inputMode="numeric" min={1} max={3650} step={1} placeholder="Ej. 90" defaultValue={v(f, 'vida_util_dias')} aria-describedby={`ayuda-vida${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-vida${sufijo}`}>Días desde la producción hasta el vencimiento. Vacío: el lote no vence.</span>
          </label>
          <label><span className="etiqueta-campo">Prefijo del lote</span>
            <input name="prefijo_lote" maxLength={6} pattern="[A-Za-z]{1,6}" placeholder="Ej. HI" autoComplete="off" defaultValue={v(f, 'prefijo_lote')} aria-describedby={`ayuda-prefijo${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-prefijo${sufijo}`}>Letras con que empieza el número sugerido (HI-0112-01). Vacío: las iniciales del nombre.</span>
          </label>
        </div>
      </fieldset>
    </>
  );
}
