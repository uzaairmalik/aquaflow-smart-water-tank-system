"""Unit tests for the AquaFlow backend deep-audit fixes.

app.py has database, environment and model side effects on import, so
the pure helpers are extracted via AST and executed in isolation, in
the same style as test_damped_persistence.py. Source-contract checks
cover wiring that cannot be exercised without a database.
Run: python3 -m unittest discover -s tests -v
"""
import ast
import math
import os
import pathlib
import threading
import time
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "app.py"

WANTED = {
    "_env_flag", "cors_origins", "read_auth_required",
    "is_alert_allowed", "release_alert_cooldown",
    "validate_esp32_payload", "heuristic_quality_score",
}
CONSTANTS = {
    "DEFAULT_CORS_ORIGINS", "READ_AUTH_ENV_VAR",
    "ALERT_COOLDOWNS", "ALERT_COOLDOWN_SECONDS",
}


def load_helpers(path):
    tree = ast.parse(path.read_text())
    nodes = []
    for node in tree.body:
        if isinstance(node, ast.FunctionDef) and node.name in WANTED:
            nodes.append(node)
        elif isinstance(node, ast.Assign) and any(
                isinstance(t, ast.Name) and t.id in CONSTANTS
                for t in node.targets):
            nodes.append(node)
        elif (isinstance(node, ast.Assign)
              and any(isinstance(t, ast.Name) and t.id == "_ALERT_LOCK"
                      for t in node.targets)):
            nodes.append(node)
    assert {n.name for n in nodes
            if isinstance(n, ast.FunctionDef)} == WANTED
    namespace = {"math": math, "os": os, "time": time,
                 "threading": threading}
    exec(compile(ast.Module(body=nodes, type_ignores=[]),
                 str(path), "exec"), namespace)
    return namespace


VALID_PAYLOAD = {
    "device_id": "esp32_01",
    "level_pct": 68.5,
    "tds_raw": 210.0,
    "turbidity_v": 1.65,
    "temp_c": 25.0,
    "pump": 0,
}


class TestAuditFixes(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.h = load_helpers(APP)
        cls.source = APP.read_text()

    def test_cors_restricted_by_default(self):
        origins = self.h["cors_origins"]({})
        self.assertNotIn("*", origins)
        self.assertTrue(any("azurewebsites.net" in o for o in origins))
        custom = self.h["cors_origins"](
            {"AQUAFLOW_CORS_ORIGINS": "https://example.edu, https://a.b"})
        self.assertEqual(custom, ["https://example.edu", "https://a.b"])
        self.assertNotIn("CORS(app)\n", self.source)
        self.assertIn("CORS(app, origins=cors_origins())", self.source)

    def test_read_auth_flag_default_off(self):
        required = self.h["read_auth_required"]
        self.assertFalse(required({}))
        self.assertFalse(required({"AQUAFLOW_REQUIRE_READ_AUTH": "0"}))
        self.assertFalse(required({"AQUAFLOW_REQUIRE_READ_AUTH": "no"}))
        self.assertTrue(required({"AQUAFLOW_REQUIRE_READ_AUTH": "true"}))
        self.assertTrue(required({"AQUAFLOW_REQUIRE_READ_AUTH": " ON "}))
        self.assertIn('"/api/predictions"', self.source)
        self.assertIn("_guard_read_endpoints", self.source)

    def test_ingest_requires_every_sensor_field(self):
        validate = self.h["validate_esp32_payload"]
        cleaned, error = validate(dict(VALID_PAYLOAD))
        self.assertIsNone(error)
        self.assertEqual(cleaned["device_id"], "esp32_01")
        # Empty and partial payloads are rejected, never stored as
        # all-zero readings.
        for payload in ({}, {"device_id": "bad"},
                        {k: v for k, v in VALID_PAYLOAD.items()
                         if k != "temp_c"},
                        {**VALID_PAYLOAD, "level_pct": None}):
            cleaned, error = validate(payload)
            self.assertIsNone(cleaned, payload)
            self.assertIn("Missing required sensor fields", error)
        # Zero is a legitimate value, not a missing field.
        cleaned, error = validate({**VALID_PAYLOAD, "level_pct": 0,
                                   "pump": 0})
        self.assertIsNone(error)
        # Aliases remain accepted.
        cleaned, error = validate({
            "water_level": 50, "tds": 200, "turbidity": 1.0,
            "temperature": 25, "pump_status": 1})
        self.assertIsNone(error)
        self.assertEqual(cleaned["pump"], 1)

    def test_alert_cooldown_reserve_and_release(self):
        allowed = self.h["is_alert_allowed"]
        release = self.h["release_alert_cooldown"]
        reserved = allowed("TEST_CATEGORY")
        self.assertTrue(reserved)
        self.assertFalse(allowed("TEST_CATEGORY"))
        release("TEST_CATEGORY", reserved)
        reserved_again = allowed("TEST_CATEGORY")
        self.assertTrue(reserved_again)
        # Releasing a stale reservation must not clear the current one.
        release("TEST_CATEGORY", reserved)
        self.assertFalse(allowed("TEST_CATEGORY"))
        release("TEST_CATEGORY", reserved_again)

    def test_quality_score_null_on_sensor_fault(self):
        quality = self.h["heuristic_quality_score"]
        score, status = quality(0, 0.6)
        self.assertIsNone(score)
        self.assertEqual(status, "unavailable_sensor_fault_suspected")
        score, status = quality(210, 1.65)
        self.assertAlmostEqual(score, 74.0, places=1)
        self.assertEqual(status, "heuristic_uncalibrated")
        self.assertEqual(quality("bad", 1)[0], None)
        self.assertEqual(quality(float("nan"), 1)[0], None)

    def test_source_contract(self):
        s = self.source
        # FCM: honest success, consistent result shape, no hardcoded
        # credential filename, token width matches the column.
        self.assertIn('"success": sent_count > 0', s)
        self.assertNotIn("firebase-adminsdk", s)
        self.assertIn("token VARCHAR(512)", s)
        self.assertIn("len(token) > 512", s)
        self.assertNotIn("len(token) > 400", s)
        # Notifications dispatch after storage, cooldowns released
        # on ingest failure.
        self.assertLess(s.index("conn.commit()",
                                s.index("pending_notifications")),
                        s.index("_send_fcm_async(**notification)"))
        self.assertIn("release_alert_cooldown(category, reserved_at)", s)
        # device_id is stored and returned with readings.
        self.assertIn("(device_id, water_level, tds, turbidity", s)
        self.assertIn("SELECT id, device_id, timestamp", s)
        # Time windows are evaluated in database time.
        self.assertIn("NOW() - INTERVAL %s HOUR", s)
        self.assertIn("NOW() - INTERVAL 24 HOUR", s)
        # Pump arbitration lock and acknowledgement rowcount check.
        self.assertIn("_PUMP_COMMAND_LOCK = threading.Lock()", s)
        self.assertEqual(s.count("_PUMP_COMMAND_LOCK.acquire()"), 2)
        self.assertIn("updated = cur.rowcount", s)
        # Health reports deployment-verification state.
        self.assertIn('"db_session_timezone"', s)
        self.assertIn('"read_auth_required"', s)


if __name__ == "__main__":
    unittest.main()
