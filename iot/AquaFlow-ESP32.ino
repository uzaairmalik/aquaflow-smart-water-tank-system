// AquaFlow ESP32 firmware (sanitized submission copy)
// Secrets live in config.h (gitignored) - see config.example.h and ../README.md.
// Safety: pump OFF at boot, on Wi-Fi loss, on invalid level, and at >= 85%.

#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include <ArduinoJson.h>
#include <Preferences.h>
#include <OneWire.h>
#include <DallasTemperature.h>
#include <time.h>
#include <stdlib.h>
#include <math.h>

// WIFI / BACKEND CONFIGURATION
// Copy config.example.h to config.h (same folder) and fill in your
// Wi-Fi credentials and device key there. config.h is gitignored and
// must never be committed. It defines WIFI_SSID, WIFI_PASSWORD,
// SENSOR_URL, COMMAND_URL and DEVICE_KEY.
#include "config.h"

//  PIN CONFIGURATION 

#define TDS_PIN       34
#define TURBIDITY_PIN 35
#define ONE_WIRE_BUS  4

#define GREEN_LED 25
#define RED_LED   26
#define BUZZER    27

#define TRIG_PIN 5
#define ECHO_PIN 18

#define RELAY_PIN 32
#define PUMP_ON   LOW
#define PUMP_OFF  HIGH

//  WATER LEVEL CALIBRATION 

const float EMPTY_DISTANCE = 44.12;
const float FULL_DISTANCE  = 21.20;
const float TANK_HEIGHT = EMPTY_DISTANCE - FULL_DISTANCE;

const int NUM_DISTANCE_READINGS = 10;
const unsigned long ECHO_TIMEOUT = 30000UL;

//  TDS SETTINGS 

const float VREF = 3.3;
const int SCOUNT = 30;
int tdsBuffer[SCOUNT];
int tdsBufferIndex = 0;

//  TURBIDITY CALIBRATION 

#define ADC_MAX 4095.0
#define ADC_VOLTAGE 3.3

const float CLEAN_VOLTAGE = 0.755;
const float CLEAN_NTU = 0.0;

const float CLOUDY_VOLTAGE = 0.677;
const float CLOUDY_NTU = 3.0;

const float MUDDY_VOLTAGE = 0.576;
const float MUDDY_NTU = 10.0;

float displayedTurbidity = 0.0;
float temperature = 25.0;

//  TIMING 

const unsigned long SENSOR_INTERVAL = 15000UL;
const unsigned long COMMAND_INTERVAL = 15000UL;

const unsigned long COMMAND_MAX_AGE = 120UL;

unsigned long lastSensorSend = 0;
unsigned long lastCommandCheck = 0;

//  GLOBAL STATE 

OneWire oneWire(ONE_WIRE_BUS);
DallasTemperature temperatureSensor(&oneWire);

Preferences preferences;

bool pumpState = false;
bool timeIsReady = false;

uint64_t lastExecutedCommandId = 0;
bool lastExecutedPumpState = false;  // persisted, for ACK re-send
bool manualOffLock = false;          // manual OFF suppresses auto-ON until level > 20%
bool temperatureValid = false;
int wifiReconnectAttempts = 0;

float currentTDS = 0.0;
float currentTemperature = 25.0;
float currentWaterLevel = -1.0;
float currentTurbidityNTU = 0.0;
float currentTurbidityVoltage = 0.0;
float currentDistance = -1.0;

bool waterLevelValid = false;

//  FUNCTION DECLARATIONS 

void connectWiFi();
void setupTime();
bool waitForTime();
bool parseTimestamp(const char* timestamp, time_t &result);

float readDistance();
float getAverageDistance();
float readTDS();
float readTurbidity(float tdsValue);

void updateWaterLevel();
void updateWaterQualityIndicators();
void applyAutomaticPumpControl();

void sendSensorData();
void checkPumpCommands();
bool sendCommandAck(uint64_t commandId, bool state);

void setPump(bool state);
void forcePumpOff();

//  SETUP 

void setup() {
  Serial.begin(115200);
  delay(1000);

  Serial.println();

  Serial.println("      AQUAFLOW      ");

  setenv("TZ", "UTC0", 1);
  tzset();

  // Keep relay OFF during startup.
  pinMode(RELAY_PIN, OUTPUT);
  digitalWrite(RELAY_PIN, PUMP_OFF);
  pumpState = false;

  pinMode(GREEN_LED, OUTPUT);
  pinMode(RED_LED, OUTPUT);
  pinMode(BUZZER, OUTPUT);

  digitalWrite(GREEN_LED, LOW);
  digitalWrite(RED_LED, LOW);
  digitalWrite(BUZZER, LOW);

  pinMode(TRIG_PIN, OUTPUT);
  pinMode(ECHO_PIN, INPUT);
  digitalWrite(TRIG_PIN, LOW);

  analogReadResolution(12);
  analogSetPinAttenuation(TDS_PIN, ADC_11db);
  analogSetPinAttenuation(TURBIDITY_PIN, ADC_11db);

  pinMode(TDS_PIN, INPUT);
  pinMode(TURBIDITY_PIN, INPUT);

  temperatureSensor.begin();

  // Pre-fill TDS buffer to avoid an initial average of zeroes.
  for (int i = 0; i < SCOUNT; i++) {
    tdsBuffer[i] = analogRead(TDS_PIN);
    delay(5);
  }

  preferences.begin("aquaflow", false);
  lastExecutedCommandId = preferences.getULong64("lastCmdID", 0);
  lastExecutedPumpState = preferences.getBool("lastCmdPump", false);

  Serial.print("Last executed command ID: ");
  Serial.println((unsigned long long)lastExecutedCommandId);

  connectWiFi();

  if (WiFi.status() == WL_CONNECTED) {
    setupTime();
  }

  Serial.println("Setup complete. Relay starts OFF.");
}

//  MAIN LOOP 

void loop() {
  if (WiFi.status() != WL_CONNECTED) {
    Serial.println("Wi-Fi disconnected. Pump OFF; reconnecting.");
    forcePumpOff();
    connectWiFi();

    if (WiFi.status() == WL_CONNECTED && !timeIsReady) {
      setupTime();
    }
    delay(100);
    return;
  }

  // Read all sensors on every pass.
  temperatureSensor.requestTemperatures();
  float tempRead = temperatureSensor.getTempCByIndex(0);

  // Backend accepts temp_c in [-20, 80]. Reject DS18B20 fault values
  // (-127 disconnected, 85 power-on reset) instead of forwarding them.
  if (tempRead >= -20.0 && tempRead < 80.0) {
    temperature = tempRead;
    temperatureValid = true;
  } else {
    temperatureValid = false;  // last good value kept only for TDS compensation
  }

  currentTemperature = temperature;
  currentTDS = readTDS();
  currentTurbidityNTU = readTurbidity(currentTDS);

  updateWaterLevel();
  updateWaterQualityIndicators();

  // Local automatic control uses the latest valid water-level reading.
  applyAutomaticPumpControl();

  // Send actual sensor readings to the backend every 15 seconds.
  unsigned long now = millis();

  if (now - lastSensorSend >= SENSOR_INTERVAL) {
    lastSensorSend = now;
    sendSensorData();
  }

  // Preserve existing dashboard ON/OFF command polling.
  if (now - lastCommandCheck >= COMMAND_INTERVAL) {
    lastCommandCheck = now;
    checkPumpCommands();
  }

  Serial.println("----------------------------------");
  delay(250);
}

//  WI-FI 

void connectWiFi() {
  Serial.println("Connecting to Wi-Fi...");

  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);

  int attempts = 0;
  while (WiFi.status() != WL_CONNECTED && attempts < 30) {
    delay(500);
    Serial.print(".");
    attempts++;
  }

  Serial.println();

  if (WiFi.status() == WL_CONNECTED) {
    wifiReconnectAttempts = 0;
    Serial.println("Wi-Fi connected.");
    Serial.print("IP address: ");
    Serial.println(WiFi.localIP());
  } else {
    Serial.println("Wi-Fi connection failed.");
    forcePumpOff();
    // Exponential backoff (1s, 2s, 4s, ... capped at 30s) so a router
    // outage does not spin the reconnect loop. Pump stays OFF throughout.
    wifiReconnectAttempts++;
    unsigned long backoffMs = 1000UL << min(wifiReconnectAttempts - 1, 5);
    if (backoffMs > 30000UL) backoffMs = 30000UL;
    Serial.print("Retrying Wi-Fi in ");
    Serial.print(backoffMs / 1000);
    Serial.println(" s.");
    delay(backoffMs);
  }
}

//  TIME SYNCHRONIZATION 

void setupTime() {
  Serial.println("Synchronizing UTC time...");
  configTime(0, 0, "pool.ntp.org", "time.nist.gov");

  timeIsReady = waitForTime();

  if (timeIsReady) {
    Serial.println("UTC time synchronized.");
  } else {
    Serial.println("UTC time unavailable. Dashboard commands cannot be validated.");
    forcePumpOff();
  }
}

bool waitForTime() {
  time_t now = time(nullptr);
  int attempts = 0;

  while (now < 1700000000 && attempts < 30) {
    delay(500);
    now = time(nullptr);
    attempts++;
  }

  return now >= 1700000000;
}

bool parseTimestamp(const char* timestamp, time_t &result) {
  if (timestamp == nullptr || strlen(timestamp) < 19) {
    return false;
  }

  struct tm timeInfo = {};
  int year, month, day, hour, minute, second;

  int parsed = sscanf(
    timestamp,
    "%d-%d-%dT%d:%d:%d",
    &year, &month, &day, &hour, &minute, &second
  );

  if (parsed != 6 ||
      month < 1 || month > 12 ||
      day < 1 || day > 31 ||
      hour < 0 || hour > 23 ||
      minute < 0 || minute > 59 ||
      second < 0 || second > 59) {
    return false;
  }

  timeInfo.tm_year = year - 1900;
  timeInfo.tm_mon = month - 1;
  timeInfo.tm_mday = day;
  timeInfo.tm_hour = hour;
  timeInfo.tm_min = minute;
  timeInfo.tm_sec = second;
  timeInfo.tm_isdst = 0;

  // TZ is UTC0, so mktime interprets this timestamp as UTC.
  result = mktime(&timeInfo);
  return result != (time_t)-1;
}

//  SENSOR READINGS 

float readTDS() {
  tdsBuffer[tdsBufferIndex] = analogRead(TDS_PIN);
  tdsBufferIndex = (tdsBufferIndex + 1) % SCOUNT;

  long sum = 0;
  for (int i = 0; i < SCOUNT; i++) {
    sum += tdsBuffer[i];
  }

  float avgADC = sum / (float)SCOUNT;
  float voltage = avgADC * VREF / 4095.0;

  float compensationCoefficient =
    1.0 + 0.02 * (temperature - 25.0);

  if (compensationCoefficient < 0.1) {
    compensationCoefficient = 1.0;
  }

  float compensationVoltage = voltage / compensationCoefficient;

  float tdsValue =
    (133.42 * compensationVoltage * compensationVoltage * compensationVoltage
     - 255.86 * compensationVoltage * compensationVoltage
     + 857.39 * compensationVoltage) * 0.5;

  if (!isfinite(tdsValue) || tdsValue < 0) {
    tdsValue = 0;
  }
  // Backend validates tds_raw in [0, 2000]; the polynomial exceeds that
  // near full-scale voltage, which would reject the entire payload.
  if (tdsValue > 2000.0) {
    tdsValue = 2000.0;
  }

  return tdsValue;
}

float readTurbidity(float tdsValue) {
  // Read the real turbidity sensor connected to TURBIDITY_PIN (GPIO 35).
  (void)tdsValue;

  const int NUM_TURBIDITY_SAMPLES = 30;
  long adcTotal = 0;

  for (int i = 0; i < NUM_TURBIDITY_SAMPLES; i++) {
    adcTotal += analogRead(TURBIDITY_PIN);
    delay(5);
  }

  float averageADC = adcTotal / (float)NUM_TURBIDITY_SAMPLES;
  currentTurbidityVoltage = averageADC * ADC_VOLTAGE / ADC_MAX;

  float turbidityNTU;

  // Piecewise linear interpolation using the existing calibration points.
  if (currentTurbidityVoltage >= CLEAN_VOLTAGE) {
    turbidityNTU = CLEAN_NTU;
  } else if (currentTurbidityVoltage >= CLOUDY_VOLTAGE) {
    float ratio = (CLEAN_VOLTAGE - currentTurbidityVoltage) /
                  (CLEAN_VOLTAGE - CLOUDY_VOLTAGE);
    turbidityNTU = CLEAN_NTU + ratio * (CLOUDY_NTU - CLEAN_NTU);
  } else if (currentTurbidityVoltage >= MUDDY_VOLTAGE) {
    float ratio = (CLOUDY_VOLTAGE - currentTurbidityVoltage) /
                  (CLOUDY_VOLTAGE - MUDDY_VOLTAGE);
    turbidityNTU = CLOUDY_NTU + ratio * (MUDDY_NTU - CLOUDY_NTU);
  } else {
    // Extrapolate below the lowest calibration voltage.
    float slope = (MUDDY_NTU - CLOUDY_NTU) /
                  (CLOUDY_VOLTAGE - MUDDY_VOLTAGE);
    turbidityNTU = MUDDY_NTU +
                   (MUDDY_VOLTAGE - currentTurbidityVoltage) * slope;
  }

  if (!isfinite(turbidityNTU) || turbidityNTU < 0.0) {
    turbidityNTU = 0.0;
  }
  // Backend validates turbidity_v (NTU, despite the name) in [0, 20];
  // extrapolation below MUDDY_VOLTAGE can reach ~50 NTU and would reject
  // the entire payload. Saturate at 20 (still far above the <5 envelope).
  if (turbidityNTU > 20.0) {
    turbidityNTU = 20.0;
  }

  Serial.print("Real turbidity sensor: ");
  Serial.print(turbidityNTU, 2);
  Serial.print(" NTU | Voltage: ");
  Serial.print(currentTurbidityVoltage, 3);
  Serial.println(" V");

  return turbidityNTU;
}

float readDistance() {
  digitalWrite(TRIG_PIN, LOW);
  delayMicroseconds(2);

  digitalWrite(TRIG_PIN, HIGH);
  delayMicroseconds(10);

  digitalWrite(TRIG_PIN, LOW);

  long duration = pulseIn(ECHO_PIN, HIGH, ECHO_TIMEOUT);

  if (duration == 0) {
    return -1;
  }

  return duration * 0.0343 / 2.0;
}

float getAverageDistance() {
  float total = 0.0;
  int validReadings = 0;

  for (int i = 0; i < NUM_DISTANCE_READINGS; i++) {
    float distance = readDistance();

    if (distance >= 20.0 && distance <= 450.0) {
      total += distance;
      validReadings++;
    }

    delay(60);
  }

  if (validReadings == 0) {
    return -1;
  }

  return total / validReadings;
}

void updateWaterLevel() {
  currentDistance = getAverageDistance();

  if (currentDistance <= 0) {
    waterLevelValid = false;
    currentWaterLevel = -1.0;
    Serial.println("Water level: INVALID (no valid ultrasonic echo)");
    return;
  }

  float waterHeight = EMPTY_DISTANCE - currentDistance;
  waterHeight = constrain(waterHeight, 0.0, TANK_HEIGHT);

  currentWaterLevel = (waterHeight / TANK_HEIGHT) * 100.0;
  currentWaterLevel = constrain(currentWaterLevel, 0.0, 100.0);
  waterLevelValid = true;

  Serial.print("Distance: ");
  Serial.print(currentDistance, 2);
  Serial.print(" cm | Water level: ");
  Serial.print(currentWaterLevel, 1);
  Serial.println("%");
}

void updateWaterQualityIndicators() {
  Serial.print("TDS: ");
  Serial.print(currentTDS, 0);
  Serial.print(" ppm | Temperature: ");
  Serial.print(currentTemperature, 1);
  Serial.print(" C | Turbidity: ");
  Serial.print(currentTurbidityNTU, 2);
  Serial.print(" NTU | Turbidity voltage: ");
  Serial.print(currentTurbidityVoltage, 3);
  Serial.println(" V");

  if (currentTDS < 300.0) {
    digitalWrite(GREEN_LED, HIGH);
    digitalWrite(RED_LED, LOW);
    digitalWrite(BUZZER, LOW);
    Serial.println("Water quality: GOOD");
  } else if (currentTDS < 500.0) {
    digitalWrite(GREEN_LED, HIGH);
    digitalWrite(RED_LED, LOW);
    digitalWrite(BUZZER, LOW);
    Serial.println("Water quality: FAIR");
  } else {
    digitalWrite(GREEN_LED, LOW);
    digitalWrite(RED_LED, HIGH);
    digitalWrite(BUZZER, HIGH);
    Serial.println("Water quality: BAD");
  }

  Serial.print("Turbidity status: ");
  Serial.println(currentTurbidityNTU < 3.0 ? "SAFE" : "UNSAFE");
}

//  AUTOMATIC PUMP CONTROL 

void applyAutomaticPumpControl() {
  if (!waterLevelValid) {
    // Fail-safe: never keep filling on an invalid/stale level reading.
    if (pumpState) {
      Serial.println("AUTO: Invalid water-level reading. Turning pump OFF (fail-safe).");
      forcePumpOff();
    }
    return;
  }

  // A manual OFF holds until the level rises above the auto-ON threshold;
  // after that, normal automatic filling resumes on the next drop to <= 20%.
  if (manualOffLock && currentWaterLevel > 20.0) {
    manualOffLock = false;
    Serial.println("AUTO: Manual-OFF lock released (level > 20%).");
  }

  if (currentWaterLevel <= 20.0) {
    if (!pumpState && !manualOffLock) {
      Serial.println("AUTO: Water level <= 20%. Turning pump ON.");
      setPump(true);
    }
  } else if (currentWaterLevel >= 85.0) {
    // Aligned with the backend envelope / pump-ON rejection limit (85%).
    // NOTE: this leaves less overflow margin than the previous 80% cutoff;
    // a hardware float switch is still recommended as an independent cutoff.
    if (pumpState) {
      Serial.println("AUTO: Water level >= 85%. Turning pump OFF.");
      setPump(false);
    }
  } else {
    Serial.println("AUTO: Water level between 20% and 85%. Maintaining pump state.");
  }
}

//  SEND SENSOR DATA 

void sendSensorData() {
  Serial.println();
  Serial.println("Sending sensor data to backend...");

  if (WiFi.status() != WL_CONNECTED) {
    Serial.println("Wi-Fi not connected; sensor POST skipped.");
    return;
  }

  if (!waterLevelValid || !temperatureValid) {
    Serial.println("Sensor fault (invalid level or temperature); POST skipped "
                   "rather than sending a fabricated value.");
    return;
  }

  WiFiClientSecure client;
  // KNOWN LIMITATION: setInsecure() disables TLS certificate verification
  // (traffic is encrypted but the server identity is not authenticated).
  // Replace with client.setCACert(...) for the backend CA before relying
  // on this beyond the prototype.
  client.setInsecure();

  HTTPClient http;
  http.setUserAgent("AquaFlow-ESP32/1.0");
  http.setTimeout(10000);
  http.setReuse(false);

  if (!http.begin(client, SENSOR_URL)) {
    Serial.println("Sensor API connection failed.");
    return;
  }

  http.addHeader("Content-Type", "application/json");
  http.addHeader("Accept", "application/json");
  http.addHeader("X-Device-Key", DEVICE_KEY);
  http.addHeader("Connection", "close");

  JsonDocument doc;

  doc["device_id"] = "esp32_01";
  doc["level_pct"] = currentWaterLevel;  // validity checked above
  doc["tds_raw"] = currentTDS;
  // Field name is historical: backend treats turbidity_v as NTU (0-20).
  doc["turbidity_v"] = currentTurbidityNTU;
  doc["temp_c"] = currentTemperature;
  doc["pump"] = pumpState ? 1 : 0;

  String requestBody;
  serializeJson(doc, requestBody);

  Serial.println("POST payload:");
  Serial.println(requestBody);

  int httpCode = http.POST(requestBody);

  Serial.print("Sensor HTTP status: ");
  Serial.println(httpCode);

  if (httpCode > 0) {
    Serial.println(http.getString());
  } else {
    Serial.print("Sensor POST error: ");
    Serial.println(http.errorToString(httpCode));
  }

  http.end();
}

//  FETCH DASHBOARD COMMANDS 

void checkPumpCommands() {
  Serial.println();
  Serial.println("Checking dashboard pump commands...");

  if (!timeIsReady) {
    timeIsReady = waitForTime();

    if (!timeIsReady) {
      Serial.println("UTC time unavailable. Cannot validate dashboard command.");
      forcePumpOff();
      return;
    }
  }

  WiFiClientSecure client;
  client.setInsecure();  // see TLS limitation note in sendSensorData()

  HTTPClient http;
  http.setUserAgent("AquaFlow-ESP32/1.0");
  http.setTimeout(10000);

  if (!http.begin(client, COMMAND_URL)) {
    Serial.println("Command API connection failed.");
    forcePumpOff();
    return;
  }

  http.addHeader("Accept", "application/json");
  http.addHeader("X-Device-Key", DEVICE_KEY);

  int httpCode = http.GET();

  Serial.print("Command HTTP status: ");
  Serial.println(httpCode);

  if (httpCode != HTTP_CODE_OK) {
    Serial.println("Command request failed.");
    http.end();
    forcePumpOff();
    return;
  }

  String response = http.getString();
  http.end();

  Serial.println("Command API response:");
  Serial.println(response);

  JsonDocument doc;
  DeserializationError error = deserializeJson(doc, response);

  if (error || !doc.is<JsonArray>()) {
    Serial.println("Invalid command JSON response.");
    forcePumpOff();
    return;
  }

  JsonArray commands = doc.as<JsonArray>();

  if (commands.size() == 0) {
    Serial.println("No commands. Keeping current pump state.");
    return;
  }

  JsonObject newestCommand;
  time_t newestTimestamp = 0;
  bool foundCommand = false;

  for (JsonObject command : commands) {
    const char* status = command["status"] | "";
    if (strcmp(status, "accepted") != 0) {
      continue;  // only a fresh accepted command may actuate the relay
    }
    const char* timestamp = command["timestamp"];
    time_t commandTime;

    if (!parseTimestamp(timestamp, commandTime)) {
      Serial.println("Invalid command timestamp.");
      forcePumpOff();
      return;
    }

    if (!foundCommand || commandTime > newestTimestamp) {
      newestTimestamp = commandTime;
      newestCommand = command;
      foundCommand = true;
    }
  }

  if (!foundCommand) {
    Serial.println("No valid command found.");
    return;
  }

  uint64_t commandId = newestCommand["id"] | 0ULL;
  const char* commandValue = newestCommand["command"] | "";
  const char* commandStatus = newestCommand["status"] | "";

  Serial.print("Newest command ID: ");
  Serial.println((unsigned long long)commandId);
  Serial.print("Command: ");
  Serial.println(commandValue);
  Serial.print("Status: ");
  Serial.println(commandStatus);

  time_t currentTime = time(nullptr);
  long commandAge = (long)(currentTime - newestTimestamp);

  Serial.print("Command age: ");
  Serial.print(commandAge);
  Serial.println(" seconds");

  if (commandAge < 0) {
    Serial.println("Command timestamp is in the future.");
    forcePumpOff();
    return;
  }

  if (strcmp(commandStatus, "accepted") != 0) {
    Serial.println("Command not accepted. Keeping current pump state.");
    return;
  }

  if (commandAge >= (long)COMMAND_MAX_AGE) {
    Serial.println("Command expired. Keeping current pump state.");
    return;
  }

  if (commandId == 0) {
    Serial.println("Invalid command ID.");
    forcePumpOff();
    return;
  }

  if (commandId == lastExecutedCommandId) {
    Serial.println("Command already executed; re-sending ACK.");
    sendCommandAck(commandId, lastExecutedPumpState);
    return;
  }

  if (strcmp(commandValue, "ON") == 0) {
    // Local re-check at actuation time (level may have risen, or the
    // sensor may have faulted, since the backend accepted the command).
    // Executing OFF and ACKing pump_status=0 makes the backend record an
    // honest relay_mismatch instead of a false confirmation.
    if (!waterLevelValid || currentWaterLevel >= 85.0) {
      Serial.println("ON command refused locally: invalid level or tank >= 85%.");
      manualOffLock = true;
      forcePumpOff();
    } else {
      manualOffLock = false;
      setPump(true);
    }
  } else if (strcmp(commandValue, "OFF") == 0) {
    manualOffLock = true;  // auto-control must not immediately undo a manual OFF
    setPump(false);
  } else {
    Serial.println("Unknown command.");
    forcePumpOff();
    return;
  }

  lastExecutedCommandId = commandId;
  lastExecutedPumpState = pumpState;
  preferences.putULong64("lastCmdID", lastExecutedCommandId);
  preferences.putBool("lastCmdPump", lastExecutedPumpState);

  sendCommandAck(commandId, pumpState);

  Serial.println("Dashboard command executed and saved.");
}

//  ACKNOWLEDGE DASHBOARD COMMAND 

bool sendCommandAck(uint64_t commandId, bool state) {
  if (WiFi.status() != WL_CONNECTED) {
    Serial.println("Wi-Fi not connected; command ACK skipped.");
    return false;
  }

  char commandIdText[21];
  snprintf(commandIdText, sizeof(commandIdText), "%llu",
           (unsigned long long)commandId);
  String ackUrl = String(COMMAND_URL) + "/" + commandIdText + "/ack";

  JsonDocument doc;
  doc["pump_status"] = state ? 1 : 0;

  String requestBody;
  serializeJson(doc, requestBody);

  for (int attempt = 1; attempt <= 3; attempt++) {
    WiFiClientSecure client;
    client.setInsecure();  // see TLS limitation note in sendSensorData()

    HTTPClient http;
    http.setUserAgent("AquaFlow-ESP32/1.0");
    http.setTimeout(10000);
    http.setReuse(false);

    if (!http.begin(client, ackUrl)) {
      Serial.println("Command ACK connection failed.");
    } else {
      http.addHeader("Content-Type", "application/json");
      http.addHeader("Accept", "application/json");
      http.addHeader("X-Device-Key", DEVICE_KEY);
      http.addHeader("Connection", "close");

      int httpCode = http.POST(requestBody);

      Serial.print("Command ACK attempt ");
      Serial.print(attempt);
      Serial.print(" HTTP status: ");
      Serial.println(httpCode);

      if (httpCode > 0) {
        Serial.println(http.getString());
      } else {
        Serial.print("Command ACK error: ");
        Serial.println(http.errorToString(httpCode));
      }

      http.end();

      if (httpCode >= 200 && httpCode < 300) {
        Serial.println("Command ACK sent.");
        return true;
      }
    }

    if (attempt < 3) {
      delay(1000);
    }
  }

  Serial.println("Command ACK failed after 3 attempts.");
  return false;
}

//  RELAY CONTROL 

void setPump(bool state) {
  digitalWrite(RELAY_PIN, state ? PUMP_ON : PUMP_OFF);
  pumpState = state;
  Serial.println(state ? "PUMP ON" : "PUMP OFF");
}

void forcePumpOff() {
  digitalWrite(RELAY_PIN, PUMP_OFF);
  pumpState = false;
  Serial.println("FAIL-SAFE: PUMP OFF");
}
