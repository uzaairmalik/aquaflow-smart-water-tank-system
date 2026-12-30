#pragma once
// AquaFlow ESP32 configuration template.
// Copy this file to config.h in THIS folder and fill in real values:
//   cp config.example.h config.h
// config.h is gitignored - never commit it or share it.

const char* WIFI_SSID     = "REPLACE_ME_WIFI_SSID";
const char* WIFI_PASSWORD = "REPLACE_ME_WIFI_PASSWORD";

// Backend (public URL; change if you deploy your own backend).
const char* SENSOR_URL  = "https://YOUR-BACKEND-HOST.example.com/api/sensor-data";
const char* COMMAND_URL = "https://YOUR-BACKEND-HOST.example.com/api/commands";

// Must match the backend DEVICE_API_KEY environment variable.
// Sent as the X-Device-Key header on every request.
const char* DEVICE_KEY = "REPLACE_ME_DEVICE_KEY";
