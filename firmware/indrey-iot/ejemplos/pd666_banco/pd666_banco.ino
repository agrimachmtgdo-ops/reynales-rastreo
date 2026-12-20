// INDREY IoT · E2 · Prueba en banco del CHINT PD666-2S3 (solo lectura).
// Muestra cada segundo en el monitor serie (115200) lo que lee el ESP32 y el fragmento que iría al ERP, para
// compararlo con la pantalla del medidor. No toca el horómetro, la NVS ni el envío al ERP: es un programa aparte.
// Conexión: conversor RS485-TTL de 3,3 V → RX GPIO16, TX GPIO17, DE/RE GPIO4; A/B del conversor a los bornes 58 (A)
// y 59 (B) del medidor. Medidor en fábrica: dirección 1, 9600, n.2, Modbus RTU.
#include <Arduino.h>

#include "CHINT_PD666.h"

ChintPD666 medidor;  // configuración por defecto: UART2 16/17, DE/RE 4, esclavo 1, 9600 8N2

void setup() {
  Serial.begin(115200);
  delay(500);
  Serial.println("\nINDREY IoT - prueba en banco CHINT PD666-2S3 (solo lectura)");
  if (!medidor.iniciar()) Serial.println("No se pudo iniciar la tarea del PD666");
}

void loop() {
  static uint32_t ultimo = 0;
  if (millis() - ultimo >= 1000) {
    ultimo = millis();
    medidor.imprimir(Serial);
    char json[512];
    if (medidor.fragmentoTelemetria(json, sizeof json)) Serial.printf("        ERP: {%s}\n", json);
  }
  delay(10);
}
