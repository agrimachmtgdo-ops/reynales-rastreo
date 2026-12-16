export type DatosMotor = { horometro_placa_h: number | null; ultimo_engrase: string | null; ultimo_aceite: string | null };

/** Horómetro de placa del motor y fechas del último engrase y cambio de aceite (desde ahí cuentan las 500 h y 1.000 h). */
export default function CamposMotor({ hoy, datos }: { hoy: string; datos?: DatosMotor }) {
  return (
    <>
      <label>Horómetro de placa del motor (horas)
        <input name="horometro_h" required inputMode="decimal" placeholder="12345,5" maxLength={9}
          defaultValue={datos?.horometro_placa_h != null ? String(datos.horometro_placa_h).replace('.', ',') : ''} />
      </label>
      <label>Último engrase de motor
        <input name="ultimo_engrase" type="date" max={hoy} defaultValue={datos?.ultimo_engrase ?? ''} />
      </label>
      <label>Último cambio de aceite
        <input name="ultimo_aceite" type="date" max={hoy} defaultValue={datos?.ultimo_aceite ?? ''} />
      </label>
      <p className="cc-ayuda">Desde estas fechas el ERP cuenta las 500 h de engrase y las 1.000 h de aceite. Si no las sabe, déjelas vacías y se cuenta desde hoy.</p>
    </>
  );
}
