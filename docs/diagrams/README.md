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
- FCM appears in the diagrams as part of the system design. In the
  implemented system, FCM notification dispatch is implemented in the
  backend, but end-to-end delivery to a device has not been
  demonstrated (see [../testing-summary.md](../testing-summary.md)).
- A few restored diagrams carry older labels that predate final
  implementation changes (for example, the deployment diagram may
  still name the earlier database, and the ER/class diagrams may show
  earlier field names). The current production database is TiDB
  Cloud; treat [../architecture.md](../architecture.md) and
  [../api-reference.md](../api-reference.md) as the source of truth
  where a label disagrees.
