import { Tag } from '../Piezas';

/** Pantalla 6 · Qué dato llega en cada entrega (diseño aprobado), con el estado de cada entrega. */
const ENTREGAS: { e: string; titulo: string; bajada: string; estado: string; filas: [string, string, string, string][] }[] = [
  {
    e: 'E1', titulo: 'Datos al ERP', estado: 'En marcha desde el 16-dic-2026 (Extrusora 1)',
    bajada: 'Llega con el ESP32: contacto de marcha, entrada de falla y reloj.',
    filas: [
      ['Estado: en marcha, detenida, falla, sin conexión', 'Todas', 'Saber al instante qué máquina produce', 'contacto auxiliar del contactor + entrada de falla'],
      ['Tiempo en el estado actual', 'Planta, Extrusora', 'Cuánto lleva parada o andando', 'reloj del equipo'],
      ['Horas en marcha (hoy y horómetro total)', 'Planta, Extrusora', 'Disponibilidad y mantenimiento', 'conteo de marcha'],
      ['Mantenimiento: engrase cada 500 h, aceite cada 1.000 h (horas del motor)', 'Extrusora', 'Planificar el servicio; aviso al 10 % y al vencer', 'horómetro de placa + ESP32'],
      ['Arranques del día', 'Planta, Extrusora', 'Detectar arranques repetidos que dañan el motor', 'cambios de marcha por minuto'],
      ['Edad del dato', 'Todas', 'Saber si se puede confiar en el número', 'hora de llegada al ERP'],
    ],
  },
  {
    e: 'E2', titulo: 'Potencia y alimentador', estado: 'Pendiente',
    bajada: 'Medidor de energía con 3 TC y lectura del variador del alimentador (solo lectura).',
    filas: [
      ['Corriente por fase y % de carga (de 216 A o 240 A)', 'Planta, Extrusora', 'Si el motor va sobrecargado o en vacío', 'medidor de energía'],
      ['Potencia kW, kVA y factor de potencia', 'Extrusora, Tendencias', 'Consumo real y estado del motor', 'medidor de energía'],
      ['Tensión entre fases y desbalance', 'Extrusora', 'Problemas de red o de un contacto', 'medidor de energía'],
      ['Energía kWh (turno, día, total)', 'Extrusora, Turno', 'Costo de energía', 'medidor de energía'],
      ['Estabilidad (variación de kW en 5 min)', 'Planta, Extrusora', 'Ver oleadas antes de un atasco', 'cálculo en el ERP'],
      ['Alimentador: Hz real, consigna, corriente y falla', 'Planta, Extrusora, Tendencias', 'Relacionar alimentación con carga y temperatura', 'variador por Modbus, solo lectura'],
    ],
  },
  {
    e: 'E3', titulo: 'Temperatura', estado: 'Pendiente',
    bajada: 'Módulo de temperatura en la salida del producto.',
    filas: [
      ['Temperatura de salida con su banda', 'Todas', 'Si el producto sale cocido sin pasarse', 'termopar o RTD en la salida'],
      ['Tiempo con temperatura en banda', 'Planta, Turno', 'Calidad del turno', 'cálculo en el ERP'],
      ['Tiempo hasta régimen al arrancar', 'Extrusora, Turno', 'Producto fuera de punto en cada arranque', 'cálculo en el ERP'],
    ],
  },
  {
    e: 'E4', titulo: 'Turnos, paradas y reportes', estado: 'Pendiente',
    bajada: 'Lógica en el ERP con los datos de E1 a E3 y lo que ya existe en turnos y envasado.',
    filas: [
      ['Paradas con motivo propuesto y confirmación', 'Planta, Alarmas', 'Qué causa más tiempo perdido', 'patrón de carga + confirmación del operador'],
      ['Producción estimada kg/h y t', 'Planta, Extrusora, Turno', 'Ritmo de cada máquina (estimado, con ≈)', 'kW y Hz calibrados contra el envasado'],
      ['kWh por tonelada', 'Planta, Turno', 'Costo por unidad y desgaste', 'energía ÷ producción'],
      ['Disponibilidad y reporte de turno (PDF y CSV)', 'Turno', 'Revisión diaria y archivo', 'ERP'],
    ],
  },
];

const SENSORES: [string, string, string][] = [
  ['Producción medida kg/h', 'Producción real en vez de estimada', 'balanza en línea'],
  ['Humedad del grano', 'Ajustar agua y temperatura', 'medidor de humedad en la tolva'],
  ['Nivel de tolva', 'Anticipar falta de grano', 'sensor de nivel'],
  ['Presión en la matriz', 'Detectar atasco y desgaste antes', 'transmisor de presión'],
  ['Temperatura y vibración de rodamientos', 'Evitar una rotura del motor', 'sensor de vibración y temperatura'],
  ['Humedad del producto', 'Calidad final', 'medidor tras el enfriador'],
];

export default function PaginaDatos() {
  return (
    <>
      <div className="iot-titular">
        <h1>Qué dato llega en cada entrega</h1>
        <span className="iot-s">Cada dato de las pantallas, dónde aparece, para qué decisión sirve y de dónde sale.</span>
      </div>
      {ENTREGAS.map((b) => (
        <section key={b.e} className="iot-p" aria-label={`${b.e} · ${b.titulo}`}>
          <div className="iot-entre">
            <h2 className="iot-h2">{b.e} · {b.titulo}</h2>
            <span className={`iot-chip ${b.e === 'E1' ? 'iot-chip-operando' : 'iot-chip-sin-datos'}`}>{b.estado}</span>
          </div>
          <p className="iot-s">{b.bajada}</p>
          <div className="iot-tabla-envoltura">
            <table className="iot-tabla">
              <thead><tr><th scope="col">Dato</th><th scope="col">Dónde se ve</th><th scope="col">Para qué decisión</th><th scope="col">De dónde sale</th></tr></thead>
              <tbody>{b.filas.map((r) => <tr key={r[0]}>{r.map((c, i) => (i === 0 ? <th key={i} scope="row">{c}</th> : <td key={i}>{c}</td>))}</tr>)}</tbody>
            </table>
          </div>
        </section>
      ))}
      <section className="iot-p" aria-label="Sensores que faltan">
        <h2 className="iot-h2">Necesita un sensor que aún no está <Tag falta="sin sensor" /></h2>
        <p className="iot-s">Se muestran como «— sin dato» hasta que se instalen.</p>
        <div className="iot-tabla-envoltura">
          <table className="iot-tabla">
            <thead><tr><th scope="col">Dato</th><th scope="col">Para qué decisión</th><th scope="col">De dónde sale</th></tr></thead>
            <tbody>{SENSORES.map((r) => <tr key={r[0]}><th scope="row">{r[0]}</th><td>{r[1]}</td><td>{r[2]}</td></tr>)}</tbody>
          </table>
        </div>
      </section>
    </>
  );
}
