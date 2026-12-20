# INDREY IoT · Entrega 1 (E1): estado de las extrusoras en el ERP

Primera entrega del plan «Monitoreo en vivo de la extrusora e integración con el ERP» (aprobado el 16-dic-2026).
El ESP32 de cada extrusora manda su estado (marcha, falla, horómetro) y el panel lo muestra en
**Producción → Centro de control**. **Solo lee señales: nada de esto manda órdenes a los motores.**

| Extrusora | Dispositivo | Motor |
|---|---|---|
| Extrusora - 1 | EXT-001 | WEG W22, 110 kW (150 HP) |
| Extrusora - 2 | EXT-002 | Siemens 1LG4, 132 kW |

## Qué trae

- **Migración** `supabase/migrations/20280312000100_iot_e1_telemetria.sql` (reversión en `supabase/revertir/`):
  - Tablas `iot_devices`, `iot_telemetry_raw` (7 días), `iot_telemetry_minute` (resumen por minuto) e
    `iot_latest_state` (último estado, en tiempo real). Solo lectura para el personal; nadie escribe desde el panel.
  - `iot_recibir_lote`: valida clave, formato, fechas y rangos, guarda sin repetir (`message_id`) y actualiza el
    último estado. Solo la llama la función `iot-ingesta` con la clave de servicio.
  - `iot_resumir_minutos`: corre al final de cada lote; resume por minuto y borra lo crudo de más de 7 días (sin pg_cron).
  - `iot_alta_dispositivo` / `iot_activar_dispositivo`: solo administrador. La clave se guarda como hash.
  - `iot_centro_control`: lo que muestra el panel.
  - Corrige las potencias de `equipos_planta`: Extrusora - 1 de 130 a **110 kW**, Extrusora - 2 de 130 a **132 kW**.
    No borra nada.
- **Función** `supabase/functions/iot-ingesta` (sin sesión; exige la cabecera `x-device-key`).
- **Panel**: `/produccion/centro-control` (tarjeta por extrusora, en vivo) y `/produccion/centro-control/dispositivos`
  (alta y desactivar, solo administrador).

## Contrato del ESP32 (schema_version 1)

`POST https://<proyecto>.supabase.co/functions/v1/iot-ingesta`, cabeceras `Content-Type: application/json` y
`x-device-key: <clave del alta>`. Muestra cada 5 s, envío cada 15 s, de 1 a 50 muestras por lote.

```json
{
  "device": "EXT-001",
  "schema_version": 1,
  "firmware": "1.1.0",
  "samples": [
    { "message_id": "EXT-001-000123", "sequence": 123, "captured_at": "2026-12-16T14:05:10Z",
      "state": "RUNNING", "run_seconds_total": 3600 }
  ]
}
```

- `state`: `RUNNING` (GPIO32 activo, contacto auxiliar del contactor), `FAULT` (GPIO33), `STOPPED` o `UNKNOWN`.
- `captured_at`: hora UTC del DS3231. Se rechaza si es de hace más de 48 h (desde la auditoría del 20-dic-2026) o más de 5 min en el futuro.
- `run_seconds_total`: horómetro retentivo (NVS), en segundos.
- Campos de E2/E3 (opcionales, hoy van vacíos), con estos nombres planos en la muestra: `motor_current_a`,
  `motor_voltage_v`, `motor_power_kw`, `motor_pf`, `motor_energy_kwh`, `extruder_temp_c`, `feeder_hz`,
  `feeder_setpoint_hz`. También se aceptan agrupados (`motor.current_a`, `extruder.temp_c`, `feeder.hz`…). Un valor
  fuera de rango se guarda vacío y queda marcado en `quality`.
  Los campos `motor_*` los llena el analizador CHINT PD666-2S3: ver `docs/IOT-E2-CHINT-PD666.md`.
- Respuesta 200: `{ "aceptados": [...], "repetidos": [...], "rechazados": [{ "message_id", "motivo", "definitivo" }],
  "server_time": "2026-12-16T14:05:12.345Z" }`. El ESP32 borra de su respaldo los `aceptados`, los `repetidos` y los
  `rechazados` con `definitivo: true` (no van a pasar nunca: sin `message_id`, sin hora, de hace más de 48 h o
  estado no válido). Los `rechazados` con `definitivo: false` (reloj más de 5 min adelantado) se guardan y se
  reintentan después de corregir el reloj con `server_time`.
- Toda respuesta (también las de error) trae `server_time` en UTC. 401 = clave mala, 403 = desactivado, 400 = formato,
  429 = más de 30 lotes en un minuto (pasajero: conservar las muestras y reintentar en unos segundos).

## Cómo publicarlo (después de la revisión, cuando Ronald lo pida)

1. Aplicar la migración en Yacuiba: `bash scripts/aplicar-migraciones.sh <identificador>` (muestra qué aplica y pide
   confirmación).
2. Publicar la función: `supabase functions deploy iot-ingesta --project-ref <identificador>`.
3. Publicar el panel (Netlify) como siempre.
4. En el panel, como administrador: Producción → Centro de control → Dispositivos → alta de `EXT-001` para
   Extrusora - 1. Copiar la clave (se ve una sola vez) al ESP32.
5. Comprobar en Centro de control que la tarjeta pasa de «Sin datos aún» a «Operando» o «Detenida».

Para deshacerlo: `supabase/revertir/20280312000100_iot_e1_telemetria.sql` (deja las potencias en 130 kW).

## Encargo para Claude Code del firmware (en la PC de Ronald)

> Proyecto INDREY IoT, Sprint E1. Agrega al firmware del ESP32 de EXT-001 el envío al ERP. No toques la lógica
> del horómetro que ya funciona.
> 1. Cada 5 s toma una muestra: `state` (GPIO32 = marcha por contacto auxiliar, GPIO33 = falla), `run_seconds_total`,
>    `captured_at` en UTC desde el DS3231, `message_id` único (`EXT-001-` + contador guardado en NVS) y `sequence`.
> 2. Cada 15 s envía un POST con el contrato de `docs/IOT-E1.md` (hasta 50 muestras por lote), con la clave en la
>    cabecera `x-device-key`. Guarda la URL, la clave y el Wi-Fi en NVS, no en el código.
> 3. Conexión principal por cable: módulo W5500 por SPI sobre la DevKit V1 (SCK 18, MISO 19, MOSI 23, CS 5), con
>    DHCP. No uses los GPIO32 y 33, que son de las señales.
> 4. Respaldo por Wi-Fi: si el cable no tiene enlace o no responde durante unos 30 s, pasa a Wi-Fi; mientras está en
>    Wi-Fi revisa el cable cada minuto y vuelve a él cuando se recupera. Un solo envío a la vez, nunca por las dos vías.
> 5. Si no hay ninguna red o la respuesta no es 200, guarda las muestras en un respaldo en NVS (como mínimo 2 horas)
>    y reenvía las más antiguas primero. Borra solo lo que vuelva en `aceptados` o `repetidos`.
> 6. Configuración del Wi-Fi sin computadora: si no tiene red Wi-Fi guardada (o si se mantiene presionado el botón BOOT unos segundos después de encender),
>    el ESP32 crea la red «INDREY-EXT-001» con contraseña y una página para elegir la red de 2,4 GHz y su clave
>    desde el celular. La página no muestra la clave del ERP. El cable sigue enviando mientras tanto.
> 7. Solo lectura: no agregues ninguna salida ni función que mande al motor.
> 8. Antes de cargar el firmware, identifica la placa y el puerto y muéstramelos. No declares una prueba como
>    exitosa si no la ejecutaste: dime qué probaste y qué no.
> 9. Nunca conectes 5 V, 24 V, 220 V o más directo al GPIO32: la señal entra por el módulo optoacoplado.

## Instalación de la red en planta (para Gabriel)

- Punto de red a menos de 100 m del tablero, con salida a internet y DHCP; no hace falta abrir puertos.
- Cable Cat6 blindado, en canaleta propia, separado de los cables de fuerza de los motores y del variador.
- Revisar que llegue señal de Wi-Fi de 2,4 GHz al tablero, porque es el respaldo; si es débil, poner un repetidor.
- Probar las dos vías antes de cerrar el tablero: desconectar el cable y ver en Centro de control que los datos
  siguen llegando, y volver a conectarlo.
