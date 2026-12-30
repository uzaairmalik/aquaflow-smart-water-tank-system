# AquaFlow Diagrams

Design diagrams copied from the final thesis figures, renamed for
clarity. Original thesis figure numbers are listed for cross-reference.

| File | Diagram | Thesis figure |
| --- | --- | --- |
| [architecture.png](architecture.png) | Four-tier software architecture (tier responsibilities) | Fig. 3.1 |
| [use-case.png](use-case.png) | Use case diagram | Fig. 2.1 |
| [activity.png](activity.png) | Activity diagram: sensor monitoring, alerting, and pump command workflow | Fig. 3.3 |
| [class.png](class.png) | UML class diagram | Fig. 3.4 |
| [sequence.png](sequence.png) | Sequence diagram: real-time telemetry and pump control | Fig. 3.5 |
| [circuit.png](circuit.png) | Physical hardware circuit schematic of the ESP32 node | Fig. 3.6 |
| [deployment.png](deployment.png) | UML deployment diagram: cloud and IoT infrastructure | Fig. 3.7 |
| [package.png](package.png) | UML package diagram | Fig. 3.8 |
| [er.png](er.png) | Entity-relationship diagram of the normalized database | Fig. 3.2 |

## Notes

- The architecture diagram shows the four tiers: ESP32 sensing node,
  Flask backend, TiDB Cloud database, and the presentation tier (web
  dashboard, Flutter app, and FCM) in the outer Tier 4 container.
- Firebase Cloud Messaging (FCM) is shown as part of the system
  design. Backend dispatch and delivery to a handset were
  demonstrated during the project (see
  [../testing-summary.md](../testing-summary.md)).
- The current production database is TiDB Cloud (MySQL-compatible),
  as labelled in the architecture and deployment diagrams. Aiven was
  the historical database for an earlier export only.
- Live level forecasting is damped persistence (k = 0.70, next
  step). The `PredictionEngine` in the sequence and class diagrams
  represents this live forecaster; LSTM, Linear Regression and
  Isolation Forest operate in shadow/research mode only, as
  labelled in the architecture, deployment and package diagrams.
- The activity diagram's local fail-safe step is governed in the
  implemented firmware by the same 85% upper limit as the backend
  20–85% operating envelope.
- The circuit schematic shows the ESP32 node wiring; the turbidity
  sensor (SEN0189) is connected on GPIO 35 in the implemented node.
- The `Prediction` class and `PREDICTIONS` entity are logical design
  elements; live forecasts are computed by the backend and served
  through the predictions endpoint. The implementation reference is
  [../architecture.md](../architecture.md) and
  [../api-reference.md](../api-reference.md).
