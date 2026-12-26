# Propuesta: casos, avisos por WhatsApp y asistente

Es una propuesta. **Nada de esto está programado en el panel, ni activo, ni conectado.** La demostración está aparte, con datos inventados, y no guarda ni envía.

## 1. Gestión de casos

Flujo: abierto → asignado → en revisión → corregido → verificado. Una devolución vuelve a «asignado» y exige un motivo.

- Un caso nace de un aviso que ya existe (`alarmas`). No se copia el dato: se guarda su referencia. Varios avisos de una causa pueden unirse a un caso sin borrarse.
- Quien corrige no verifica. Si la causa del aviso sigue viva, el caso no puede quedar verificado.
- Haría falta una migración: `casos` (origen, causa, área, responsable, plazo, estado), `casos_avisos` y `casos_historial`, que solo agrega renglones. Los cambios pasarían por funciones de la base, con RLS por área.
- Reversión: apagar la llave. Los avisos siguen funcionando igual.
- Decide Gerencia: quién asigna, quién verifica por área y qué plazos valen.

## 2. Avisos por WhatsApp

- Cada regla dice asunto, destinatario por cargo, plazo, a quién escala, plantilla y horario. Todas nacen apagadas; Gerencia las enciende una por una.
- Una bandeja de salida guarda cada mensaje antes de enviarlo, con una clave que impide repetirlo, un tope por hora y un interruptor general.
- A un grupo nunca van saldos, montos, clientes, placas ni nombres. Con un conteo abierto, esos datos tampoco van a una persona.
- Se probaría primero en modo simulado: escribe qué enviaría y a quién, sin enviar.
- Decide Gerencia: número emisor, plantillas aprobadas, destinatarios y horario.

## 3. Asistente

- Hoy el panel responde con reglas fijas dentro del ERP. Eso se mantiene como alternativa siempre disponible.
- Un servicio externo recibiría solo los indicadores ya calculados que ese usuario puede ver, sin consultas libres a la base. Solo lectura: no aprueba, no registra y no envía.
- Cada respuesta diría su fuente, corte y confianza. Si falta el dato, lo dice y no estima.
- Con un conteo abierto no se le pasa ningún saldo.
- Antes de conectar: autorización de Gerencia, acuerdo de tratamiento de datos, tope de gasto y registro de preguntas. No hay ningún proveedor elegido ni conectado.

## Orden sugerido

1. Casos, porque ordena responsables y plazos, y los otros dos dependen de eso.
2. WhatsApp en modo simulado durante dos semanas.
3. Asistente, solo si las reglas fijas quedan cortas.
