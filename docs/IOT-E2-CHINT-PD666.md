# INDREY IoT · E2 · Analizador CHINT PD666-2S3 en el ESP32

Lectura de tensión, corriente, potencia, factor de potencia, frecuencia y energía del motor de la extrusora con el
analizador CHINT PD666-2S3 por Modbus RTU. **Solo lectura**: el módulo no tiene ninguna función que escriba en el
medidor, borre la energía, cambie protecciones o mande al motor. Fuente: manual CHINT PD666, código ZTW0.464.0120, V1.

## Qué hay en el repositorio

| Archivo | Qué es |
|---|---|
| `firmware/indrey-iot/lib/CHINT_PD666/pd666_core.*` | Núcleo sin Arduino: trama 03H, CRC, respuesta, flotante ABCD, relaciones TC/TP, conversiones, validación y fragmento para el ERP. |
| `firmware/indrey-iot/lib/CHINT_PD666/CHINT_PD666.*` | Capa ESP32: tarea propia de FreeRTOS, UART2, DE/RE, plazos, reintentos, reconexión y monitor serie. |
| `firmware/indrey-iot/test/test_pd666_core.cpp` | 69 comprobaciones en la PC (`bash firmware/indrey-iot/probar.sh`; también corre en el CI). |
| `firmware/indrey-iot/ejemplos/pd666_banco/` | Programa aparte para la prueba en banco con el medidor real (no es el firmware de EXT-001). |
| `firmware/indrey-iot/platformio.ini` | Compila el programa de banco: `pio run -e pd666_banco`. |

El firmware completo de EXT-001 (horómetro de GPIO32, NVS, W5500, Wi-Fi, envío al ERP) está en la PC de Ronald; el
módulo se copia allí como librería (ver «Encargo para Claude Code»).

## Registros y escala (contraste con el manual)

El manual (tabla 4) dice que los datos son **flotantes IEEE 754 de 32 bits, orden ABCD**, y que son **valores del lado
secundario** expresados en las unidades de la tabla (0,1 V, 0,001 A, 0,1 W…). La tabla 5 da la conversión al primario.
Por eso las dos cosas del encargo son ciertas a la vez: se lee un flotante y después se aplica la escala.

| Dato | Registro | Conversión (tabla 5) |
|---|---|---|
| Uab, Ubc, Uca | 0x2000, 0x2002, 0x2004 | V = raw × (UrAt × 0,1) × 0,1 |
| Ia, Ib, Ic | 0x200C, 0x200E, 0x2010 | A = raw × IrAt × 0,001 |
| Pt, Qt, St | 0x2012, 0x201A, 0x2022 | kW = raw × (UrAt × 0,1) × IrAt × 0,0001 |
| PFt | 0x202A | raw × 0,001 |
| Freq | 0x2044 | Hz = raw × 0,01 |
| ImpEp | 0x101E | kWh = raw × (UrAt × 0,1) × IrAt |
| IrAt, UrAt | 0x0006, 0x0007 | enteros de 16 bits; UrAt = 10 cuando la tensión va directa (nota 1 de la tabla 5) |

- Se lee en un solo pedido el bloque 0x2000..0x202B (44 registros, Uab..PFt, todos definidos), más Freq cada segundo,
  ImpEp cada 10 s e IrAt/UrAt al arrancar y cada minuto. A 9600 8N2 el bloque tarda unos 0,1 s.
- Relaciones válidas: IrAt 1..9999, UrAt 1..9999 y TP × TC ≤ 2 500 000 (nota 2 de la tabla 3). Si no son válidas o no
  se pueden leer, **no se publica ningún valor**.
- Fábrica: dirección 1, 9600, n.2 (sin paridad, 2 bits de parada), ABCD. Igual a lo que pide el encargo.

## Reglas de los datos

- Un valor ilegible, no finito o fuera de su rango físico **se omite**; nunca se manda 0 en su lugar. Los rangos son los
  mismos que ya acepta el ERP (`iot_recibir_lote`): 0..1000 V, 0..2000 A, 0..1000 kW, −1..1 FP, 45..65 Hz.
- Corriente y tensión promedio solo si las tres fases son válidas.
- Potencia activa negativa (TC al revés): no se publica y se avisa en el monitor serie y en `pd666.aviso`.
- Sin comunicación (3 ciclos seguidos fallados) o lectura de más de 3 s: no va ningún valor eléctrico, solo
  `"pd666":{"estado":"sin_comunicacion","error":"…"}`. Tras 30 s sin comunicación se reabre el puerto.
- Errores que distingue: sin respuesta, respuesta corta, CRC incorrecto, otra dirección, excepción Modbus (con su
  código), largo inesperado. Hasta 2 reintentos por pedido; una excepción no se reintenta.

## Al ERP: sin cambios en la base ni en la función

El contrato de `docs/IOT-E1.md` ya acepta estos campos en cada muestra y la base ya tiene sus columnas:

```json
{ "message_id": "EXT-001-000124", "captured_at": "…", "state": "RUNNING", "run_seconds_total": 3605,
  "motor_current_a": 270.0, "motor_voltage_v": 380.0, "motor_power_kw": 90.00, "motor_pf": 0.860,
  "motor_energy_kwh": 7407.00,
  "pd666": { "estado": "ok", "uab": 380.0, "ubc": 381.0, "uca": 379.0, "ia": 270.0, "ib": 264.0, "ic": 276.0,
             "q_kvar": 54.00, "s_kva": 105.00, "freq_hz": 50.00, "irat": 60, "urat": 10 } }
```

Los `motor_*` van a sus columnas. `pd666` (fases, Q, S, frecuencia, relaciones) queda guardado en el `payload` de la
muestra cruda; mostrar las fases o la frecuencia en la pantalla sería un cambio aparte.

## Instalación (para Gabriel)

- El PD666 se alimenta por los bornes 1 y 2 (AC/DC 85-264 V). Las tensiones del motor entran al **medidor** (bornes
  11-14), nunca al ESP32. Corrientes por los 3 TC 300/5 A a los bornes 4-9, respetando S1/S2 y P1 hacia la red.
- RS485: bornes 58 (A) y 59 (B) del medidor al conversor RS485-TTL **de 3,3 V**; el conversor a RX GPIO16, TX GPIO17
  y DE/RE GPIO4 (si el conversor cambia de dirección solo, DE/RE no se usa: `de_re = -1`). Par trenzado blindado,
  lejos de los cables de fuerza y del variador. Si hay errores de comunicación, resistencia de 120 Ω entre A y B en el
  extremo (el manual sugiere probar con 510 Ω).
- No se usan los GPIO32/33 (señales), 5/18/19/23 (W5500) ni el I2C del DS3231.
- En el medidor (menú, clave de fábrica 701): IrAt = **60** para TC 300/5; UrAt = **1.0** (tensión directa: 380 V está
  bajo los 450 V del medidor); conexión según el cableado real (0 = 3 fases 4 hilos, 1 = 3 fases 3 hilos). Estos
  valores se ponen a mano en el medidor; el ESP32 solo los lee.

## Prueba en banco (antes de declarar válida la integración)

1. Identificar la placa (ESP32 DevKit WROOM-32) y el puerto COM y confirmarlos antes de cargar.
2. Cargar `pd666_banco` (`pio run -e pd666_banco -t upload --upload-port COMx`) y abrir el monitor a 115200.
3. Con el motor en marcha, anotar lado a lado la pantalla del medidor y el monitor serie: Uab, Ubc, Uca, Ia, Ib, Ic,
   P, FP, Hz y kWh, más IrAt/UrAt. Diferencias mayores a la clase 0,5 indican escala o cableado por revisar.
4. Desconectar A/B un momento: debe pasar a «SIN COMUNICACION» sin mostrar ceros, y volver solo al reconectar.

## Encargo para Claude Code del firmware (en la PC de Ronald)

> Proyecto INDREY IoT, etapa E2. Integra el analizador CHINT PD666-2S3 al firmware de EXT-001 usando la librería
> `firmware/indrey-iot/lib/CHINT_PD666` del repositorio reynales-rastreo, sin reescribirla.
> 1. Copia la carpeta `CHINT_PD666` a `lib/` del proyecto del firmware. No toques el horómetro de GPIO32, la NVS, el
>    W5500, el Wi-Fi ni el envío al ERP salvo lo del punto 3.
> 2. En `setup()`, después de iniciar el horómetro: `static ChintPD666 medidor; medidor.iniciar();` (UART2 RX 16,
>    TX 17, DE/RE 4, 9600 8N2, esclavo 1). Si el conversor es de dirección automática, pasa un `Pd666Config` con
>    `de_re = -1`.
> 3. Al armar cada muestra del lote, después de `run_seconds_total`, agrega `,` + el texto de
>    `medidor.fragmentoTelemetria(buf, sizeof buf)` si devuelve más de 0. Nunca pongas ceros si no hay dato.
> 4. Cada 5 s imprime `medidor.imprimir(Serial)` en el monitor serie.
> 5. Compila (`pio run`) y muéstrame el resultado. Antes de cargar, identifica la placa y el puerto y muéstramelos.
> 6. Haz la prueba en banco de `docs/IOT-E2-CHINT-PD666.md` y dime qué valores coincidieron con la pantalla y cuáles
>    no. No declares una prueba exitosa si no la ejecutaste.
> 7. Solo lectura: no agregues escritura al medidor ni ninguna salida que mande al motor.
