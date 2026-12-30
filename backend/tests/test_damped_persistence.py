"""Unit tests for the AquaFlow damped-persistence live forecast.

app.py has DB/env/model side effects on import, so the pure forecast
helpers are extracted via AST and exec'd in isolation (no DB, no env,
no model files). Run: python3 -m unittest discover -s tests -v
"""
import ast
import math
import os
import pathlib
import unittest
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parent.parent
PATCHED = [ROOT / "app.py"]
WANTED = {"clamp_level", "damped_persistence_forecast",
          "forecast_is_stale", "isolation_forest_status",
          "shadow_forecast_enabled", "disabled_shadow_forecast"}
CONSTANTS = {"DAMPED_PERSISTENCE_K", "FORECAST_STEP_SECONDS",
             "FORECAST_SESSION_GAP_SECONDS", "FORECAST_STALE_AFTER_SECONDS",
             "SHADOW_FORECAST_ENV_VAR"}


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
    assert {n.name for n in nodes if isinstance(n, ast.FunctionDef)} == WANTED
    ns = {"math": math, "os": os}
    exec(compile(ast.Module(body=nodes, type_ignores=[]), str(path), "exec"), ns)
    return ns


class TestDampedPersistence(unittest.TestCase):
    def test_both_variants(self):
        for path in PATCHED:
            with self.subTest(path=path.name):
                h = load_helpers(path)
                f = h["damped_persistence_forecast"]
                self.assertEqual(h["DAMPED_PERSISTENCE_K"], 0.70)
                self.assertEqual(h["FORECAST_STEP_SECONDS"], 9)
                self.assertEqual(h["FORECAST_SESSION_GAP_SECONDS"], 60)
                self.assertEqual(h["FORECAST_STALE_AFTER_SECONDS"], 120)
                # Rising: 50 + 0.70*(50-49) = 50.7
                self.assertAlmostEqual(f(50.0, 49.0), 50.7)
                # Falling: 50 + 0.70*(50-52) = 48.6
                self.assertAlmostEqual(f(50.0, 52.0), 48.6)
                # Flat / no history / short history -> persistence
                self.assertAlmostEqual(f(50.0, 50.0), 50.0)
                self.assertAlmostEqual(f(50.0, None), 50.0)
                self.assertAlmostEqual(f(50.0), 50.0)
                # Invalid previous -> persistence, never raises
                self.assertAlmostEqual(f(50.0, "bad"), 50.0)
                self.assertAlmostEqual(f(50.0, float("nan")), 50.0)
                self.assertAlmostEqual(f(50.0, float("inf")), 50.0)
                # Clamp 0-100
                self.assertEqual(f(99.9, 90.0), 100.0)
                self.assertEqual(f(0.1, 10.0), 0.0)
                self.assertEqual(f(150.0, 140.0), 100.0)
                # Explicit k honoured
                self.assertAlmostEqual(f(50.0, 49.0, k=0.0), 50.0)
                self.assertAlmostEqual(f(50.0, 49.0, k=1.0), 51.0)
                # Stale guard: >120 stale, unknown stale, fresh not stale
                self.assertFalse(h["forecast_is_stale"](0))
                self.assertFalse(h["forecast_is_stale"](120))
                self.assertTrue(h["forecast_is_stale"](121))
                self.assertTrue(h["forecast_is_stale"](None))
                self.assertTrue(h["forecast_is_stale"]("bad"))
                # Isolation Forest status explicit, never silent
                self.assertEqual(h["isolation_forest_status"](object(), object()),
                                 "available_shadow")
                self.assertEqual(h["isolation_forest_status"](None, object()),
                                 "unavailable_model_missing")
                self.assertEqual(h["isolation_forest_status"](object(), None),
                                 "unavailable_model_missing")

    def test_shadow_forecast_gate(self):
        for path in PATCHED:
            with self.subTest(path=path.name):
                h = load_helpers(path)
                enabled = h["shadow_forecast_enabled"]
                var = h["SHADOW_FORECAST_ENV_VAR"]
                self.assertEqual(var, "AQUAFLOW_SHADOW_FORECAST")
                # Default OFF: unset / empty / anything not explicitly on
                for env in ({}, {var: ""}, {var: "0"}, {var: "false"},
                            {var: "no"}, {var: "off"}, {var: "2"},
                            {var: "enabled"}, {var: None},
                            {"OTHER_VAR": "1"}):
                    self.assertFalse(enabled(env), env)
                # Explicitly on: 1/true/yes/on, case/space-insensitive
                for value in ("1", "true", "TRUE", " True ", "yes",
                              "YES", "on", "On", " 1 "):
                    self.assertTrue(enabled({var: value}), value)
                # Default (env=None) reads os.environ, still default off
                with mock.patch.dict(os.environ, {}, clear=True):
                    self.assertFalse(enabled())
                with mock.patch.dict(os.environ, {var: "yes"}):
                    self.assertTrue(enabled())
                # Disabled shape: present, explicit, never live; fresh dict
                shape = h["disabled_shadow_forecast"]()
                self.assertEqual(shape, {"status": "disabled",
                                         "is_live_forecast": False})
                shape["status"] = "mutated"
                self.assertEqual(h["disabled_shadow_forecast"]()["status"],
                                 "disabled")

    def test_source_contract(self):
        for path in PATCHED:
            with self.subTest(path=path.name):
                s = path.read_text()
                # Primary live forecast is damped persistence
                self.assertIn('"forecast_method": "damped_persistence"', s)
                self.assertIn('"prediction_model_name": "Damped Persistence (k=0.70)"', s)
                self.assertIn("predicted_level = damped_persistence_forecast(", s)
                # No 503 solely for missing model files
                self.assertNotIn('"error": "ML model not loaded."', s)
                self.assertNotIn("LSTM Neural Network (ONNX Runtime)", s)
                # LSTM/LR only shadow-labelled
                self.assertIn("lstm_onnx_shadow_research", s)
                self.assertIn("linear_regression_shadow_research", s)
                self.assertIn('"is_live_forecast": False', s)
                # IF missing -> null score + status, not silent 0
                self.assertIn("anomaly_score = None", s)
                self.assertIn('"anomaly_score_status"', s)
                self.assertNotIn("anomaly_score = 0.0", s)
                # Stale guard wired into predictions
                self.assertIn('"forecast_status": "live" if forecast_is_live else "stale_not_live"', s)
                # Shadow LSTM/LR computation env-gated, default off:
                # both ingest and predictions blocks sit behind the gate,
                # and no shadow call exists outside a gated block.
                self.assertIn('SHADOW_FORECAST_ENV_VAR = "AQUAFLOW_SHADOW_FORECAST"', s)
                self.assertEqual(s.count("if shadow_enabled:"), 2)
                self.assertEqual(s.count("lstm_predictor.predict_next"), 1)
                self.assertEqual(s.count("lstm_predictor.forecast_horizon"), 1)
                self.assertEqual(s.count("lr_model.predict"), 2)
                gate_at = [i for i in range(len(s))
                           if s.startswith("if shadow_enabled:", i)]
                for call in ("lstm_predictor.predict_next",
                             "lstm_predictor.forecast_horizon",
                             "lr_model.predict"):
                    first = s.index(call)
                    self.assertTrue(any(g < first for g in gate_at), call)
                # shadow_forecast always present as an object, never null
                self.assertNotIn("shadow_forecast = None", s)
                self.assertIn('"status": "disabled"', s)
                self.assertIn('"status": "unavailable"', s)
                self.assertIn('"status": "available_shadow"', s)
                self.assertIn('"shadow_forecast_enabled": shadow_enabled', s)
                self.assertIn('"shadow_forecast_status": shadow_forecast["status"]', s)


if __name__ == "__main__":
    unittest.main()
