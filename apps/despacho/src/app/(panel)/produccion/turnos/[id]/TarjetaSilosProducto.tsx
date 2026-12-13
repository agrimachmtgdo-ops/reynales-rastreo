import { kgTexto } from '@/lib/turnos';
import { estadoSilo, siloSiguiente, silosLlenos, type SiloProducto } from '@/lib/estimado';

/**
 * Turnos · E3b (diseño D3) y P4 (regla de planta del 13-dic-2026): silos de producto de la línea (harina integral)
 * con su harina estimada y cuál se está llenando. Se llenan solos en cascada: el operador no elige el silo.
 */
export default function TarjetaSilosProducto({ silos }: { silos: SiloProducto[] }) {
  const orden = [...silos].sort((a, b) => a.codigo.localeCompare(b.codigo));
  const enUso = orden.find((s) => s.en_uso);
  const siguiente = siloSiguiente(orden);
  const llenos = silosLlenos(orden);
  return (
    <div className="tarjeta sp-tarjeta">
      <div className="bl-tabla-cabeza"><h2>Silos de producto</h2>
        <small>Llenado automático: {orden.map((s) => s.codigo).join(' → ')}. Al llenarse uno, la harina pasa sola al siguiente (el primero vacío en orden). Lo envasado baja el silo; al vaciarlo, el cierre de lote compara lo estimado con lo real.</small></div>
      {silos.length === 0 ? <p className="ayuda oro">La línea no tiene silos de producto. Márquelos en Catálogos → Planta → Silos (campo «Silo de producto de la línea»).</p> : (
        <ul className="sp-lista">
          {orden.map((s) => {
            const est = estadoSilo(s);
            const cap = Number(s.capacidad_kg ?? 0);
            const lleno = cap > 0 ? Math.min(100, (Number(s.saldo_kg) / cap) * 100) : 0;
            return (
              <li key={s.id}>
                <div className="sp-fila">
                  <span><strong>{s.codigo}</strong>{s.lotes.length ? ` · lote ${s.lotes.map((l) => l.codigo).join(', ')}` : ''} · <em className={`sp-estado ${est.clase}`}>{est.texto}</em></span>
                  <small>{Number(s.saldo_kg) > 0 ? `${kgTexto(Number(s.saldo_kg))} estimados` : '0 kg'}{cap > 0 ? ` de ${kgTexto(cap)}` : ''}</small>
                </div>
                <div className="sp-barra" aria-hidden="true"><div className={est.clase} style={{ width: `${lleno}%` }} /></div>
                {cap > 0 && Number(s.saldo_kg) > cap && <small className="rojo">Pasa la capacidad del silo: revise el factor de ajuste o envase desde este silo.</small>}
              </li>
            );
          })}
        </ul>
      )}
      {silos.length > 0 && (
        llenos
          ? <p className="ayuda rojo">Los {silos.length} silos están llenos: envase desde silo antes de seguir llenando.</p>
          : <p className="ayuda">Se llena {enUso ? <strong>{enUso.codigo}</strong> : 'el primero con lugar'}{siguiente ? <>; al llenarse pasa a <strong>{siguiente.codigo}</strong></> : ''}.</p>
      )}
    </div>
  );
}
