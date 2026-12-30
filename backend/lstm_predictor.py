import json
import math
import os
import pickle
import threading
from collections import deque
from datetime import datetime

import numpy as np
import onnxruntime as ort

FEATURE_COLS = ["water_level", "temperature", "tds", "turbidity", "pump_status"]
TARGET_COL = "water_level"
SEQ_LEN = 10
# Mirrors train-time session segmentation (train_lstm.py): a gap longer than
# this means a new session — never build a window across it.
SESSION_GAP_SECONDS = 60


class LSTMPredictor:
    """
    Water-level LSTM inference via ONNX Runtime (no torch dependency).

    The PyTorch model is exported once to ONNX (see export_lstm_to_onnx.py);
    the .onnx file plus scaler_lstm.pkl live in models/. ONNX Runtime is
    ~5x lighter in RAM than torch CPU, which keeps the service alive on
    small containers (e.g. Render 512MB free tier).
    """

    def __init__(self, models_dir=None):
        if models_dir is None:
            models_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "models")

        self.models_dir = models_dir
        self.onnx_path = os.path.join(models_dir, "lstm_water_level.onnx")
        self.scaler_path = os.path.join(models_dir, "scaler_lstm.pkl")
        self.metrics_path = os.path.join(models_dir, "lstm_metrics.json")

        self.sess = None
        self.scaler = None
        self.metrics = {}
        self.buffer = deque(maxlen=SEQ_LEN)
        # RLock: predict_next() holds the lock while calling prime_buffer_from_db(),
        # which also acquires it. A plain Lock deadlocks here (worker hang -> SIGKILL).
        self.lock = threading.RLock()

        self.load()

    def load(self):
        try:
            if not os.path.exists(self.onnx_path) or not os.path.exists(self.scaler_path):
                print(f"LSTM files not found in {self.models_dir}")
                return False

            opts = ort.SessionOptions()
            # Keep ORT's thread pools tiny on small containers.
            opts.intra_op_num_threads = 1
            opts.inter_op_num_threads = 1
            self.sess = ort.InferenceSession(
                self.onnx_path,
                sess_options=opts,
                providers=["CPUExecutionProvider"],
            )

            with open(self.scaler_path, "rb") as f:
                self.scaler = pickle.load(f)

            if os.path.exists(self.metrics_path):
                with open(self.metrics_path) as f:
                    self.metrics = json.load(f)

            print(f"ONNX LSTM loaded successfully. Metrics: {self.metrics}")
            return True

        except Exception as e:
            print(f"Failed to load LSTM model: {e}")
            self.sess = None
            self.scaler = None
            return False

    @property
    def is_loaded(self):
        return self.sess is not None and self.scaler is not None

    def _predict_scaled(self, scaled_seq):
        """Run one forward pass. scaled_seq: (SEQ_LEN, 5) float array -> float."""
        x = np.asarray(scaled_seq, dtype=np.float32)[None, :, :]
        out = self.sess.run(["output"], {"input": x})[0]
        return float(out.reshape(-1)[0])

    def _inverse_target(self, pred_scaled):
        arr = np.zeros((1, len(FEATURE_COLS)), dtype=np.float64)
        arr[0, FEATURE_COLS.index(TARGET_COL)] = pred_scaled
        return float(self.scaler.inverse_transform(arr)[0, FEATURE_COLS.index(TARGET_COL)])

    def _format_row(self, data):
        """Coerce a reading dict to the 5-feature vector; non-finite/None -> defaults."""
        def _f(key, default):
            try:
                v = float(data.get(key, default))
            except (TypeError, ValueError):
                return default
            return v if math.isfinite(v) else default
        # NOTE: water_level defaults to the last buffered value, NOT 0.0 —
        # a NaN level must never silently read as "empty tank".
        last_level = self.buffer[-1][0] if len(self.buffer) >= 1 else 50.0
        return [
            _f("water_level", last_level),
            _f("temperature", 25.0),
            _f("tds", 280.0),
            _f("turbidity", 1.5),
            _f("pump_status", 0.0)
        ]

    def prime_buffer_from_db(self, cur):
        """Pre-populate buffer with the most recent *contiguous* readings from MySQL."""
        if not cur:
            return
        try:
            cur.execute("""
                SELECT water_level, temperature, tds, turbidity, pump_status, timestamp
                FROM sensor_readings
                ORDER BY timestamp DESC, id DESC
                LIMIT %s
            """, (SEQ_LEN,))
            rows = cur.fetchall()
            if rows:
                with self.lock:
                    self.buffer.clear()
                    # Walk newest->oldest; stop at the first gap > 60s so the
                    # primed window never spans dead time the model never
                    # trained on (training segments sessions at 60s gaps).
                    kept = []
                    prev_ts = None
                    for r in rows:
                        ts = r["timestamp"] if isinstance(r, dict) else r[5]
                        if prev_ts is not None:
                            try:
                                gap = abs((prev_ts - ts).total_seconds())
                            except (TypeError, AttributeError):
                                gap = 0
                            if gap > SESSION_GAP_SECONDS:
                                break
                        kept.append(r)
                        prev_ts = ts
                    # Chronological order (oldest to newest)
                    for r in reversed(kept):
                        if isinstance(r, dict):
                            self.buffer.append(self._format_row(r))
                        else:
                            # tuple format
                            row_dict = {
                                "water_level": r[0], "temperature": r[1],
                                "tds": r[2], "turbidity": r[3], "pump_status": r[4]
                            }
                            self.buffer.append(self._format_row(row_dict))
                    # Pad any shortfall by replicating the oldest kept row,
                    # mirroring train-time session behavior.
                    while len(self.buffer) < SEQ_LEN and self.buffer:
                        self.buffer.appendleft(self.buffer[0])
        except Exception as e:
            print(f"Could not prime buffer from DB: {e}")

    def predict_next(self, current_data, cur=None):
        """
        Takes current sensor reading, updates sliding window, and predicts next step water level.
        Returns float predicted_level in % [0, 100].
        """
        if not self.is_loaded:
            return float(current_data.get("water_level", 0.0))

        row = self._format_row(current_data)

        with self.lock:
            # If buffer is not primed, try from DB
            if len(self.buffer) < SEQ_LEN and cur is not None:
                self.prime_buffer_from_db(cur)

            # If still short, pad with current reading
            while len(self.buffer) < SEQ_LEN - 1:
                self.buffer.append(row)

            # Append current row
            self.buffer.append(row)
            seq = np.array(list(self.buffer))

        # Scale sequence. Clip to [0,1]: the MinMaxScaler was fit on the
        # training distribution, and the prototype envelope now declares wider
        # bounds normal (e.g. 45C, TDS 0). Clipping keeps the model inside the
        # domain it was trained on instead of extrapolating silently.
        scaled_seq = np.clip(self.scaler.transform(np.asarray(seq, dtype=np.float64)), 0.0, 1.0)

        pred_scaled = self._predict_scaled(scaled_seq)
        pred_level = self._inverse_target(pred_scaled)
        if not math.isfinite(pred_level):
            pred_level = float(current_data.get("water_level", 0.0))

        return float(np.clip(pred_level, 0.0, 100.0))

    def forecast_horizon(self, latest_readings_list, pump_state, steps=6):
        """
        Autoregressively rolls out `steps` predictions using fixed pump_state.
        `latest_readings_list` should be a list of dicts with sensor values.
        """
        if not self.is_loaded:
            return []

        # Build initial sequence of length SEQ_LEN
        seq = []
        for r in latest_readings_list:
            seq.append(self._format_row(r))

        if not seq:
            return []

        # Pad if fewer than SEQ_LEN
        while len(seq) < SEQ_LEN:
            seq.insert(0, seq[0])
        seq = seq[-SEQ_LEN:]

        current_temp = seq[-1][1]
        current_tds = seq[-1][2]
        current_turb = seq[-1][3]

        current_window = np.array(seq)
        predictions = []

        for step in range(steps):
            scaled_seq = np.clip(self.scaler.transform(np.asarray(current_window, dtype=np.float64)), 0.0, 1.0)

            pred_scaled = self._predict_scaled(scaled_seq)
            pred_level = self._inverse_target(pred_scaled)
            if not math.isfinite(pred_level):
                pred_level = float(current_window[-1][0])
            pred_level = float(np.clip(pred_level, 0.0, 100.0))

            predictions.append(round(pred_level, 2))

            # Roll sequence forward: drop oldest, append simulated step
            new_step = [pred_level, current_temp, current_tds, current_turb, float(pump_state)]
            current_window = np.vstack([current_window[1:], new_step])

        return predictions
