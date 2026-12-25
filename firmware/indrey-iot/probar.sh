#!/usr/bin/env bash
# Pruebas del núcleo CHINT_PD666 en la PC (sin ESP32). No reemplaza la compilación con PlatformIO ni la prueba en banco.
set -euo pipefail
cd "$(dirname "$0")"
salida="$(mktemp -d)"
g++ -std=c++17 -Wall -Wextra -Werror -I lib/CHINT_PD666 lib/CHINT_PD666/pd666_core.cpp test/test_pd666_core.cpp \
  -o "$salida/test_pd666"
"$salida/test_pd666"
